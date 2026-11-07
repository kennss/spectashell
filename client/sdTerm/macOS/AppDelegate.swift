//
//  @file        AppDelegate.swift
//  @description The Mac app: starts the terminal session, opens a window for each shell left in its keeper (or a new
//               shell when there is none), builds the menu bar, tells the core the colours the terminals are drawn in,
//               shows New Connection and what connections ask, and leaves every shell to its keeper when the app quits
//               (Docs/design/02-CONNECTIONS.md §1, §2; 01-DESIGN.md §6).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-07
//
//  At launch the windows saved last time come back from the shells still in their keepers (MacWindows.restore).
//  Quitting asks first (Settings ▸ Terminal ▸ Ask Before Quitting, on by default; Kennt, 2026-11-07), with a "Don't
//  ask again" that turns it off. It does not ask when macOS logs out, restarts or shuts down (the quit event's reason),
//  when Sparkle quits to install an update the user chose (Updater.isRelaunching), or in the unit tests' host.
//  isTerminating is set once the app has agreed to quit, so the windows it closes on the way out do not hang their
//  shells up (MacWindowController.windowWillClose); the layout is saved before the core stops.
//
//  Connections are checked (TerminalSession.checkConnections) when the app becomes active, the Mac wakes and the network
//  path changes, so a dead one is found in seconds and its shells in keepers come back (02-CONNECTIONS.md §4).
//
//  The host book and the trusted host keys sync through iCloud (AppSync, 06-SYNC.md §1): another device's change
//  arrives as a remote notification, which the app registers for when the build is signed with iCloud; and the app
//  asks iCloud whenever it becomes active, pushes being best effort.
//
//  Whether the user is at the Mac (MacPresence) is told to the keepers attached, so they push to the phone only while
//  the user is away from every device (08-PUSH.md §4.2).
//
//  Colours: the pane draws the Automatic scheme as Basic Light or Dark with the system's appearance (TerminalKit's
//  TerminalTheme), so the core is told those colours at start and again whenever the appearance changes — what a
//  program's colour query answers must be what is on the screen; so is a scheme chosen in Settings.
//

import AppKit
import CloudKit
import Hosts
import Network
import Observation
import SDCoreBridge
import Snippets
import Triggers
import SwiftUI
import TerminalKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    static private(set) var isTerminating = false

    private let session = TerminalSession()
    private let settings = TerminalSettingsStore()
    /// The app's windows; read by the tests too (MacWindowsTests).
    private(set) lazy var windows = MacWindows(session: session, settings: settings, context: context)
    private lazy var running: RunningShells = {
        let running = RunningShells(session: session, connect: connectModel)
        running.desksHere = { [unowned self] in DeskSharing.arrangements(windows.models) }
        // What each listing says of a shell's status settles the bell's waits (Notices.swift).
        running.onListed = { [unowned self] kept, hostRef in attention.listed(kept, hostRef: hostRef) }
        running.thisMacHost = { [unowned self] in push.thisMacHost }
        attention.refreshShells = { [unowned running] in running.refresh() }
        return running
    }()
    private lazy var history = CommandHistory(url: AppFolders.support.appendingPathComponent("history.json"))
    private lazy var keyRecords = KeyRecords(url: AppFolders.support.appendingPathComponent("key-records.json"))
    /// Notifications from hosts (08-PUSH.md): the Mac receives them, and writes its own machine's files and every host's
    /// it reaches for the user's receiving devices.
    private lazy var push = PushModel(session: session, connect: connectModel)
    /// Whether the user is at the Mac, told to the keepers attached, which push only while no device of the user's is
    /// in front (08-PUSH.md §4.2); how long without input is away is the user's rule (§3.3).
    private lazy var presence = MacPresence(idleLimit: { [unowned self] in
        let minutes = connectModel.book.rules.macAwayMinutes
        return minutes > 0 ? TimeInterval(minutes * 60) : nil
    }) { [unowned self] here in session.setFront(here) }
    private lazy var forwards = ForwardsModel(session: session, connect: connectModel)
    private lazy var snippetsMenu = SnippetsMenu(snippets: snippets, connect: connectModel, session: session) {
        [unowned self] in windows.show(.snippets, besides: NSApp.keyWindow)
    }
    private lazy var context = makeContext()
    private var appearanceObservation: NSKeyValueObservation?
    private var settingsWindow: NSWindow?
    private let attention = Attention()
    private let questions = HostQuestions()
    private let network = NWPathMonitor()
    private lazy var connectModel = ConnectModel(
        store: HostBookStore(url: AppFolders.support.appendingPathComponent("hosts.json")))
    private lazy var snippets: SnippetsModel = {
        let snippets = SnippetsModel(store: SnippetBookStore(url: AppFolders.support.appendingPathComponent("snippets.json")))
        connectModel.onHostsRemoved = { [unowned self] ids in
            for id in ids { snippets.forgetHost(.saved(id)) }
            push.hostsRemoved(ids)
        }
        return snippets
    }()
    private lazy var triggers = TriggersModel(
        store: TriggerBookStore(url: AppFolders.support.appendingPathComponent("triggers.json")), session: session)
    private lazy var sync = AppSync(connect: connectModel, snippets: snippets, triggers: triggers, session: session,
                                    folder: AppFolders.support, looks: settings, allowed: !AppDelegate.isTestHost)

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    /// The app is the host of its unit tests: it must not open, attach to or save anything of the user's.
    static var isTestHost: Bool { AppFolders.isTestHost }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // The website's recordings run the app apart from its user's (DemoMode), set before anything starts.
        DemoMode.prepare()
        guard !AppDelegate.isTestHost else { return }
        // Before the menu, whose Check for Updates… it answers (Updater.swift; a Release build only).
        Updater.start()
        NSApp.mainMenu = MainMenu.build(snippets: snippetsMenu.menu)
        session.onReady = { [weak self] kept, localUnavailable in
            guard let self else { return }
            connectModel.thisMachine = session.thisMachine
            ready(kept: kept, localUnavailable: localUnavailable)
        }
        session.onFinished = { [weak self] handle in self?.windows.finished(handle) }
        session.follow(shellIntegrationOf: settings)
        followAppearance()
        attention.isInView = { [unowned self] in windows.isInView($0) }
        attention.whyInView = { [unowned self] in windows.whyInView($0) }
        attention.show = { [unowned self] in windows.show($0) }
        attention.handles = { [unowned self] in windows.allHandles }
        attention.rules = { [unowned self] in connectModel.book.rules }
        // Once away, a keeper that pushes is the one sender of its pane's notifications (08-PUSH.md §4.3).
        attention.leftToKeeper = { [unowned self] handle in !presence.isHere && push.keeperSends(handle) }
        attention.openKept = { [unowned self] hostRef, keeper in openKept(hostRef, keeper) }
        attention.placeOf = { [unowned self] in windows.hostName(of: $0) }
        session.attention = attention
        windows.attention = attention
        attention.followBadge()
        questions.window = { [unowned self] in windows.window(of: $0) }
        questions.tile = { [unowned self] handle in
            connectModel.look(of: handle?.destination, seen: handle?.seen)
        }
        questions.answer = { [unowned self] id, fill in session.answer(id, fill) }
        session.onQuestion = { [unowned self] question, handle in questions.ask(question, for: handle) }
        session.onQuestionWithdrawn = { [unowned self] id in questions.withdraw(id) }
        session.onOpened = { [unowned self] handle in
            guard let destination = handle.destination else {
                // A shell kept on this Mac: its machine's files, for the user's receiving devices (08-PUSH.md §3.2).
                if handle.keeperPushes { push.reachedHere() }
                return
            }
            connectModel.noteLogin(of: handle)
            connectModel.noteSystem(of: handle)
            keyRecords.opened(ConnectModel.key(destination))
            forwards.hostOpened(destination)
            if handle.keeperPushes, let host = connectModel.savedHost(destination, origin: handle.origin) {
                push.reached(host, at: destination)
            }
        }
        session.onHostKeyChanged = { [unowned self] changed, handle in
            keyRecords.refusedKey(changed, destination: handle?.destination.map(ConnectModel.key) ?? "")
        }
        session.onHostKeyForgotten = { [unowned self] host in keyRecords.forgot(host) }
        session.consoleOf = { [unowned self] origin in connectModel.console(origin: origin) }
        connectModel.listSerialPorts = { [unowned self] destination, answer in
            session.listSerialPorts(on: destination, answer)
        }
        session.onDeviceKeyInstalled = { [unowned self] installed, handle in
            guard installed.error.isEmpty else {
                keyRecords.installFailure = (installed.host, installed.error)
                return
            }
            guard let identity = session.identity else { return }
            keyRecords.installed(identity.keyBlob, retired: identity.retired, on: installed.host,
                                 hostID: handle?.destination.flatMap { connectModel.savedHost($0)?.id })
        }
        session.onCommandFinished = { [unowned self] command, handle in
            // Named as its pane is: after the host it was opened from (WindowModel.hostName).
            let saved = connectModel.savedHost(handle.destination, origin: handle.origin)
            let host = handle.destination == nil ? "this Mac" : saved?.title ?? handle.hostLabel
            history.add(command, in: handle, host: host, hostID: saved?.id)
        }
        session.onHosts = { [unowned self] hosts in
            connectModel.configHosts = hosts.hosts
            connectModel.configError = hosts.error
        }
        // Before the core starts: its first list of trusted keys goes to the sync.
        if sync.cloud != nil { NSApp.registerForRemoteNotifications() }
        connectModel.onPushChanged = { [unowned self] in push.bookChanged() }
        push.start()
        session.start()
        // Whole at once when nothing syncs; else once iCloud is read (AppSync.everythingRead).
        connectModel.shareTeamHosts(session, known: !sync.isSyncing)
        connectModel.shareDeviceKeys(session)
        sendColors()
        presence.start()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil,
                                                          queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.session.checkConnections() }
        }
        network.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.session.checkConnections() } }
        }
        network.start(queue: .global(qos: .utility))
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.sendColors() } }
        }
        NSApp.activate()
    }

    private func ready(kept: [TKKeptTerminal], localUnavailable: String) {
        if !localUnavailable.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Local shells cannot run"
            alert.informativeText = localUnavailable
            alert.runModal()
            return
        }
        windows.restore(kept: kept)
    }

    /// Keeps the app's appearance the user's choice (Settings ▸ Colours): nil follows the system. The panes, and the
    /// colours the core is told (sendColors, which watches the effective appearance), follow it.
    private func followAppearance() {
        withObservationTracking {
            switch settings.appearance {
            case .system: NSApp.appearance = nil
            case .light: NSApp.appearance = NSAppearance(named: .aqua)
            case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
            }
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followAppearance() } }
        }
    }

    /// Tells the core the colours the panes draw with, now and whenever the scheme or the appearance changes.
    private func sendColors() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        withObservationTracking {
            session.setColors(settings.themePair.theme(dark: dark).reported)
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.sendColors() } }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !AppDelegate.isTestHost else { return }
        // What hosts pushed while the app was in the background, under the bell (08-PUSH.md §6); a pane seen below
        // takes in its own before removing them.
        attention.takeInDelivered()
        windows.keyPaneSeen(by: attention)
        session.checkConnections()
        sync.cameForward()
    }

    /// A silent push: the relay's challenge is push's (08-PUSH.md §3.1); every other is iCloud's.
    func application(_ application: NSApplication, didReceiveRemoteNotification userInfo: [String: Any]) {
        if userInfo["challenge"] != nil {
            Task { await push.pushArrived(userInfo) }
        } else {
            sync.receivedPush(userInfo)
        }
    }

    func application(_ application: NSApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        push.tokenArrived(deviceToken)
    }

    /// An invitation to a team the user accepted, from Messages, Mail or a link (07-TEAMS.md §1).
    func application(_ application: NSApplication, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        sync.accept(metadata)
    }

    func application(_ application: NSApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Then another device's changes arrive only when the app becomes active or launches, and no host's
        // notification reaches this Mac.
        NSLog("sdTerm: no remote notifications (iCloud sync, notifications from hosts): %@", String(describing: error))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // The Dock's icon with no window open shows Hosts, as a launch does.
        if !AppDelegate.isTestHost && !flag && windows.isEmpty { windows.show(.hosts, besides: nil) }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if settings.askBeforeQuitting && !AppDelegate.isTestHost && !Updater.isRelaunching && !systemIsQuitting() {
            let alert = NSAlert()
            alert.messageText = "Quit \(AppName.shown)?"
            alert.informativeText = "Your shells keep running in their keepers, and come back when you open "
                + "\(AppName.shown) again."
            alert.addButton(withTitle: "Quit")
            alert.addButton(withTitle: "Cancel")
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = "Don't ask again"
            let answer = alert.runModal()
            guard answer == .alertFirstButtonReturn else { return .terminateCancel }
            if alert.suppressionButton?.state == .on { settings.askBeforeQuitting = false }
        }
        AppDelegate.isTerminating = true
        return .terminateNow
    }

    /// The quit comes from macOS logging out, restarting or shutting down: its quit event names a reason, which a quit
    /// the user asks for (⌘Q, the Dock) does not.
    private func systemIsQuitting() -> Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent, event.eventClass == kCoreEventClass,
              event.eventID == kAEQuitApplication else { return false }
        return event.attributeDescriptor(forKeyword: kAEQuitReason) != nil
    }

    func applicationWillTerminate(_ notification: Notification) {
        presence.stop()
        guard !AppDelegate.isTestHost else { return }
        windows.saveNow()
        history.saveNow()
        session.stop()
    }

    // MARK: Menu actions

    @objc func newWindow(_ sender: Any?) {
        windows.openNew()
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            settingsWindow = MacSettings.window(store: settings, sync: AppDelegate.isTestHost ? nil : sync, triggers: triggers,
                                                push: AppDelegate.isTestHost ? nil : push)
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// SpectaShell Help (⌘?): the Help page, in the window in front (04-APP.md §7).
    @objc func showHelp(_ sender: Any?) {
        windows.show(.help, besides: NSApp.keyWindow)
    }

    /// New Connection (⇧⌘K): Hosts, in the window in front.
    @objc func newConnection(_ sender: Any?) {
        windows.show(.hosts, besides: NSApp.keyWindow)
    }

    /// A tapped notification whose shell no pane here holds (08-PUSH.md §6): the keeper's shell, from this Mac's own
    /// keepers when the host is this Mac, else from its host — watched when another device holds it; Running when it is
    /// gone.
    private func openKept(_ hostRef: String, _ keeper: String) {
        guard let host = connectModel.book.hosts.first(where: { $0.id.uuidString == hostRef }) else { return }
        let window = NSApp.keyWindow
        if host.id == push.thisMacHost?.id {
            session.listKeptHere { [weak self] answer in
                guard let self else { return }
                guard let kept = answer.kept.first(where: { $0.keeperID == keeper && !$0.exited }) else {
                    windows.show(.running, besides: window)
                    return
                }
                windows.adoptLocal(kept, join: kept.attached && kept.heldByID != TerminalSession.deviceID, besides: window)
            }
            return
        }
        var destination = connectModel.destination(host)
        destination.keeper = true
        session.listKept(destination) { [weak self] answer in
            guard let self else { return }
            guard answer.error.isEmpty, let kept = answer.kept.first(where: { $0.keeperID == keeper && !$0.exited }) else {
                windows.show(.running, besides: window)
                return
            }
            windows.adoptHost(destination, kept, hostBoot: answer.hostBoot,
                              join: kept.attached && kept.heldByID != TerminalSession.deviceID, besides: window)
        }
    }

    /// What the windows' sidebar and the Hosts tab ask of the app.
    private func makeContext() -> MacContext {
        let context = MacContext(connect: connectModel, running: running, session: session,
                                 sync: AppDelegate.isTestHost ? nil : sync, settings: settings, snippets: snippets,
                                 history: history, records: keyRecords, forwards: forwards)
        context.push = push
        context.connectTo = { [unowned self] destination, window in
            keepsShells(on: destination, window: window) { [unowned self] keep in
                var destination = destination
                destination.keeper = keep
                windows.openHost(destination, besides: window)
            }
        }
        context.openRunning = { [unowned self] shell, window in
            if let handle = shell.handle {
                windows.show(handle)
            } else if let pane = shell.takenFrom {
                windows.takeBack(pane, joining: shell.joins)
            } else if let destination = shell.destination, let kept = shell.kept {
                var destination = destination
                destination.keeper = true
                windows.adoptHost(destination, kept, hostBoot: shell.hostBoot, join: shell.joins, besides: window)
            } else if let kept = shell.kept {
                windows.adoptLocal(kept, join: shell.joins, besides: window)
            }
        }
        // A page that went to another port of its host: that port in its place, in the window holding it.
        context.pages.onLocal = { [unowned self] page, local in windows.openPort(local, inPlaceOf: page) }
        context.openConsole = { [unowned self] host, window in
            if let problem = windows.openConsole(host, besides: window) {
                MacDialog.show(Dialogs.consoleUnavailable(host: host.title, reason: problem), on: window ?? NSApp.keyWindow)
            }
        }
        context.openDesk = { [unowned self] desk, room, window in
            windows.openDesk(desk, shells: running.byKeeper, room: room, besides: window)
        }
        context.reconnectRunning = { [unowned self] shell in
            if let handle = shell.handle { windows.reconnect(handle) }
        }
        context.show = { [unowned self] page, window in windows.show(page, besides: window) }
        context.openSettings = { [unowned self] in showSettings(nil) }
        context.paneInUse = { [unowned self] in windows.paneInUse }
        context.showPane = { [unowned self] handle in windows.show(handle) }
        context.pageAgents.place = { [unowned self] id in windows.place(of: id) }
        return context
    }

    /// Whether to keep shells running on the host: the user's choice, asked the first time (02-CONNECTIONS.md §3) in
    /// sdTerm's dialog on `window`; `then` gets it, and is not called when the user cancels.
    private func keepsShells(on destination: SCDestination, window: NSWindow?, then: @escaping (Bool) -> Void) {
        if let keep = connectModel.keepsShells(destination) {
            then(keep)
            return
        }
        let saved = connectModel.savedHost(destination)
        let tile = connectModel.look(of: destination)
        let content = Dialogs.keepShells(host: saved?.title ?? destination.host, account: ConnectModel.key(destination),
                                         tile: tile) { [unowned self] keep in
            guard let keep else { return }
            connectModel.setKeepsShells(keep, destination)
            then(keep)
        }
        MacDialog.show(content, on: window ?? NSApp.keyWindow)
    }

    @objc func goToNextWaiting(_ sender: Any?) { attention.goToNextWaiting() }

    @objc func toggleStatusLine(_ sender: Any?) { settings.showStatusLine.toggle() }

    @objc func makeTextBigger(_ sender: Any?) { settings.makeBigger() }

    @objc func makeTextSmaller(_ sender: Any?) { settings.makeSmaller() }

    @objc func makeTextActualSize(_ sender: Any?) { settings.actualSize() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(makeTextBigger(_:)): settings.canMakeBigger
        case #selector(makeTextSmaller(_:)): settings.canMakeSmaller
        case #selector(makeTextActualSize(_:)): settings.fontSize != TerminalSettingsStore.defaultFontSize
        case #selector(goToNextWaiting(_:)): attention.anyWaiting
        case #selector(toggleStatusLine(_:)):
            {
                menuItem.state = settings.showStatusLine ? .on : .off
                return true
            }()
        default: true
        }
    }
}
