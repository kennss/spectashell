//
//  @file        AppModel.swift
//  @description The iPad and iPhone app's state shared by its windows (Docs/design/05-WINDOWS.md §1, 04-APP.md §4): the
//               terminal session and its core, the settings, attention, the host book, what connections ask, the
//               windows by id, and the saved layout they come back from.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  One core serves every window: a pane moved between windows, or two windows on one host, share its connections.
//
//  Windows are scenes, which iPadOS brings back by itself after a relaunch; each keeps its id in its scene storage
//  (WindowView), and asks for its content by that id here (window(_:)), which rebuilds it from the saved layout. The
//  layout is saved `saveDelay` after the last change, with every window's tabs and panes, and right away when the app
//  leaves the front.
//
//  Connections are checked (TerminalSession.checkConnections) when a window becomes active and when the network path
//  changes: a suspended app's connections can look alive for minutes after they died, and a keeper's pane must be back
//  within 3 seconds of returning (02-CONNECTIONS.md §4).
//
//  The host book and the trusted host keys sync through iCloud (AppSync, 06-SYNC.md §1): another device's change
//  arrives as a remote notification (AppDelegate, sdTermApp.swift), and iCloud is asked whenever a window becomes
//  active.
//
//  A window closed for good — its scene removed in the app switcher, or with Close Window — leaves its shells to their
//  keepers, as quitting the app does, and is forgotten, here and in the saved layout (Kennt, 2026-10-26). The system
//  names the scene session, not the window, and may do so at a later launch: each window keeps the scene it lives in
//  (`scenes`, saved with it).
//

import Foundation
import Hosts
import Layout
import Network
import Observation
import SDCoreBridge
import Snippets
import Triggers
import SwiftUI
import TerminalKit

@MainActor @Observable
final class AppModel: WindowServices {
    @ObservationIgnored let session = TerminalSession()
    let settings = TerminalSettingsStore()
    @ObservationIgnored let attention = Attention()
    let connect: ConnectModel
    let snippets: SnippetsModel
    let triggers: TriggersModel
    let sync: AppSync
    /// The Hosts view's Running section, shared by the windows.
    @ObservationIgnored private(set) lazy var running: RunningShells = {
        let running = RunningShells(session: session, connect: connect)
        running.desksHere = { [unowned self] in DeskSharing.arrangements(Array(windows.values)) }
        return running
    }()
    /// The commands run in this device's panes (local only, 30 days).
    let history = CommandHistory(url: AppFolders.support.appendingPathComponent("history.json"))
    /// The hosts the device key went on, and the host keys refused (local only).
    let keyRecords = KeyRecords(url: AppFolders.support.appendingPathComponent("key-records.json"))
    /// The ports of hosts open here; stopped while the app is away (iOS suspends it), started again when it is back.
    @ObservationIgnored private(set) lazy var forwards = ForwardsModel(session: session, connect: connect)
    /// The pages beside shells (05-WINDOWS.md §2), each holding its forward.
    @ObservationIgnored private(set) lazy var pages = WebPages(forwards: forwards, connect: connect)
    /// Agents' commands to those pages (05-WINDOWS.md §3).
    @ObservationIgnored private(set) lazy var pageAgents = PageAgents(session: session, connect: connect)
    let questions = QuestionCenter()
    /// Open windows, by id.
    private(set) var windows: [String: WindowModel] = [:]
    /// The scene session each open window lives in, by window id (WindowView); saved with the window.
    @ObservationIgnored private var scenes: [String: String] = [:]
    /// The window last brought to the front: what a question with no pane of its own is asked in.
    var activeWindow = ""
    /// The windows whose scenes are active now: in front, taking touches and keys. A pane is in view only in one of
    /// them, as on the Mac only in the key window of the active app (Attention).
    @ObservationIgnored private var activeScenes: Set<String> = []
    @ObservationIgnored private let store: LayoutStore
    @ObservationIgnored private var saved: SavedLayout
    @ObservationIgnored private var pendingSave: DispatchWorkItem?
    /// Tells each desk of several shells to its keepers with every save (05-WINDOWS.md §1).
    @ObservationIgnored private lazy var desks = DeskSharing(session: session)
    @ObservationIgnored private let network = NWPathMonitor()
    private let saveDelay: TimeInterval = 0.3

    init() {
        let support = AppFolders.support
        connect = ConnectModel(store: HostBookStore(url: support.appendingPathComponent("hosts.json")))
        snippets = SnippetsModel(store: SnippetBookStore(url: support.appendingPathComponent("snippets.json")))
        triggers = TriggersModel(store: TriggerBookStore(url: support.appendingPathComponent("triggers.json")),
                                 session: session)
        sync = AppSync(connect: connect, snippets: snippets, triggers: triggers, session: session, folder: support)
        connect.onHostsRemoved = { [snippets] ids in for id in ids { snippets.forgetHost(.saved(id)) } }
        store = LayoutStore(url: support.appendingPathComponent("layout.json"))
        saved = store.load()
        // In view: in the window in front, while its scene is active, and shown there with no page over it. Neither
        // was asked before 2026-10-27, so a program's notice for a shell behind Hosts, or while the app was in the
        // background, was never kept or posted.
        attention.isInView = { [unowned self] handle in
            guard activeScenes.contains(activeWindow), let window = windows[activeWindow] else { return false }
            return window.shows(handle)
        }
        attention.show = { [unowned self] handle in
            windows.values.first { $0.holds(handle) }?.show(handle)
        }
        attention.handles = { [unowned self] in windows.values.flatMap(\.allHandles) }
        // A page that went to another port of its host: that port in its place, in the window holding it.
        pages.onLocal = { [unowned self] page, local in
            windows.values.first { $0.holds(page) }?.openPort(local, inPlaceOf: page)
        }
        pageAgents.place = { [unowned self] id in
            for window in windows.values {
                if let tab = window.tab(holding: id) { return (window, tab) }
            }
            return nil
        }
        attention.commandNotice = { [unowned self] in settings.commandNotice }
        attention.placeOf = { [unowned self] handle in
            guard handle.isRemote else { return "This device" }
            return windows.values.first { $0.holds(handle) }?.hostName(of: handle) ?? handle.hostLabel
        }
        session.attention = attention
        session.follow(shellIntegrationOf: settings)
        attention.followBadge()
        session.onQuestion = { [unowned self] question, handle in questions.ask(question, for: handle) }
        session.onQuestionWithdrawn = { [unowned self] id in questions.withdraw(id) }
        session.onFinished = { [unowned self] handle in
            windows.values.first { $0.holds(handle) }?.closePane(handle.id)
        }
        questions.answer = { [unowned self] id, fill in session.answer(id, fill) }
        session.onOpened = { [unowned self] handle in
            guard let destination = handle.destination else { return }
            connect.noteLogin(of: handle)
            connect.noteSystem(of: handle)
            keyRecords.opened(ConnectModel.key(destination))
            forwards.hostOpened(destination)
        }
        session.onHostKeyChanged = { [unowned self] changed, handle in
            keyRecords.refusedKey(changed, destination: handle?.destination.map(ConnectModel.key) ?? "")
        }
        session.onHostKeyForgotten = { [unowned self] host in keyRecords.forgot(host) }
        session.consoleOf = { [unowned self] origin in connect.console(origin: origin) }
        connect.listSerialPorts = { [unowned self] destination, answer in session.listSerialPorts(on: destination, answer) }
        session.onDeviceKeyInstalled = { [unowned self] installed, handle in
            guard installed.error.isEmpty else {
                keyRecords.installFailure = (installed.host, installed.error)
                return
            }
            guard let identity = session.identity else { return }
            keyRecords.installed(identity.keyBlob, retired: identity.retired, on: installed.host,
                                 hostID: handle?.destination.flatMap { connect.savedHost($0)?.id })
        }
        session.onCommandFinished = { [unowned self] command, handle in
            // Named as its pane is: after the host it was opened from (WindowModel.hostName).
            let saved = connect.savedHost(handle.destination, origin: handle.origin)
            history.add(command, in: handle, host: saved?.title ?? handle.hostLabel, hostID: saved?.id)
        }
        AppDelegate.onPush = { [unowned self] userInfo in sync.receivedPush(userInfo) }
        AppDelegate.onScenesDiscarded = { [unowned self] scenes in scenesClosed(scenes) }
        AppDelegate.onShareAccepted = { [unowned self] metadata in sync.accept(metadata) }
        // After the sync is made: the core's first list of trusted keys goes to it.
        session.start()
        // Whole at once when nothing syncs; else once iCloud is read (AppSync.everythingRead).
        connect.shareTeamHosts(session, known: !sync.isSyncing)
        connect.shareDeviceKeys(session)
        network.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.session.checkConnections() } }
        }
        network.start(queue: .global(qos: .utility))
    }

    /// The window `id`, rebuilt from the saved layout the first time it is asked for.
    func window(_ id: String) -> WindowModel {
        if let window = windows[id] { return window }
        let window = WindowModel(id: id, services: self)
        windows[id] = window
        if let savedWindow = saved.windows.first(where: { $0.id == id }) {
            window.restore(savedWindow)
        }
        return window
    }

    /// Window `id` lives in scene session `scene` (its persistent identifier).
    func window(_ id: String, livesIn scene: String) {
        guard !scene.isEmpty, scenes[id] != scene else { return }
        scenes[id] = scene
        changed()
    }

    /// The system closed these scene sessions for good: their windows' shells are left to their keepers, and the
    /// windows are forgotten.
    func scenesClosed(_ closed: Set<String>) {
        for (id, scene) in scenes where closed.contains(scene) {
            windows.removeValue(forKey: id)?.leaveAll()
            scenes[id] = nil
            saved.windows.removeAll { $0.id == id }
        }
        // Windows not open now: closed while the app was not running, or not brought back yet.
        saved = saved.forgettingScenes(closed).layout
        saveNow()
    }

    func becameActive(_ id: String) {
        activeWindow = id
        activeScenes.insert(id)
        forwards.resume()
        session.checkConnections()
        sync.cameForward()
        // A pane behind a page is not seen by the window coming forward; it is when its tab is chosen.
        if let handle = windows[id]?.focusedInView { attention.seen(handle) }
    }

    /// The window's scene is no longer active: covered by the system (Face ID, Control Centre), switched away from, or
    /// in the background. Another window still active is then the one in front.
    func becameInactive(_ id: String) {
        activeScenes.remove(id)
        if activeWindow == id, let other = activeScenes.first { activeWindow = other }
    }

    // MARK: Saving

    /// Something a window holds changed: the layout is saved once changes stop for `saveDelay`.
    /// The user looked at a pane (WindowServices).
    func paneSeen(_ handle: TerminalHandle) { attention.seen(handle) }

    /// A window open now, for a pane or desk dragged from it to another (05-WINDOWS.md §1).
    func openWindow(_ id: String) -> WindowModel? { windows[id] }

    func changed() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.save() } }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    /// The app went to the background: its forwards stop (iOS would suspend their ports) and what it holds is saved.
    func wentAway() {
        forwards.suspend()
        saveNow()
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        save()
        history.saveNow()
    }

    private func save() {
        // Windows not open now (their scenes are in the background) keep what was saved for them.
        var layout = SavedLayout(windows: saved.windows.filter { windows[$0.id] == nil })
        layout.windows += windows.values.compactMap { window in
            var kept = window.saved()
            kept?.scene = scenes[window.id] ?? ""
            return kept
        }
        saved = layout
        desks.share(Array(windows.values))
        do {
            try store.save(layout)
        } catch {
            NSLog("sdTerm: the layout could not be saved: %@", String(describing: error))
        }
    }
}
