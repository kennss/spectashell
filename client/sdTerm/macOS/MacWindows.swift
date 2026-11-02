//
//  @file        MacWindows.swift
//  @description The Mac's windows (Docs/design/05-WINDOWS.md §1, 04-APP.md §6): opens them (a new shell, a page of the
//               sidebar, the windows saved last time rebuilt from the shells still in their keepers), keeps their
//               controllers while they are open, answers for every window what a window needs of the app
//               (WindowServices), and saves the layout at every change.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-02
//
//  Was TerminalWindows, which kept a window per tab in the system's tab groups; since 2026-10-25 a window holds its
//  tabs (MacWindowController, WindowModel), as the iPad's does.
//
//  A saved window is a window: its tabs in order, the one in front, its frame. A saved pane is named by its shell's
//  keeper; on the next launch each pane whose keeper is still there is attached to it again, and the panes, splits and
//  tabs whose shells are gone fold away (Layout's SavedTab.restore). A shell left in a keeper that no saved window
//  names — the app was quit before its layout was saved — gets a tab in the window in front, so no shell is left
//  without one.
//
//  A shell on a host in a keeper there is saved with its host and keeper (02-CONNECTIONS.md §3): the next launch
//  connects and attaches to it again — asking only what the login needs — and a pane whose keeper is gone says so, with
//  Reopen when the host restarted. A shell on a host without a keeper is not saved: like a local shell that is gone,
//  its pane folds away.
//
//  Saving waits `saveDelay` after the last change, so a divider being dragged is written once it stops; the app
//  saves at once when it quits.
//
//  After a restart of the Mac, which no shell survives, the windows saved in the earlier boot are offered: the app
//  asks, then opens each again — its tabs and splits, a new shell in each pane's last folder, and where Claude Code or
//  Codex ran, the command that resumes its conversation typed at the first prompt, run only when the user presses
//  Return (sdterm.md §2.3; Kennt, 2026-10-22: ask, then reopen; a coding agent must not start working on its own).
//  Not Now keeps them saved and asks again at the next launch; Don't Reopen forgets them.
//
//  The app opens on Hosts (Kennt, 2026-10-24): the window in front shows its Hosts page, with its sidebar open; with
//  no shell to restore it is the only window, and a new shell is a ⌘T away.
//

import AppKit
import Hosts
import Layout
import SDCoreBridge
import TerminalKit

@MainActor
final class MacWindows: WindowServices {
    let session: TerminalSession
    /// Tells each desk of several shells to its keepers with every save (05-WINDOWS.md §1).
    private let desks: DeskSharing
    private let settings: TerminalSettingsStore
    private let store: LayoutStore
    /// Told when a pane is looked at; given to every window.
    var attention: Attention?
    private var controllers: [MacWindowController] = []
    /// Every window's model.
    var models: [WindowModel] { controllers.map(\.model) }
    private var pendingSave: DispatchWorkItem?
    /// Windows a restart took, kept until the user answers.
    private var pending: [SavedWindow] = []
    private let saveDelay: TimeInterval = 0.3
    /// What every window's sidebar and pages ask of the app.
    private let context: MacContext
    /// The window last in front: its pane in use is the one History's Run Again types into.
    private weak var lastFront: MacWindowController?

    init(session: TerminalSession, settings: TerminalSettingsStore, context: MacContext) {
        self.session = session
        desks = DeskSharing(session: session)
        self.settings = settings
        self.context = context
        self.store = LayoutStore(url: AppFolders.support.appendingPathComponent("layout.json"))
    }

    // MARK: WindowServices

    var connect: ConnectModel { context.connect }
    var pages: WebPages { context.pages }

    func paneSeen(_ handle: TerminalHandle) { attention?.seen(handle) }

    /// A window open now, for a pane or desk dragged from it to another (05-WINDOWS.md §1).
    func openWindow(_ id: String) -> WindowModel? { controllers.first { $0.model.id == id }?.model }

    // MARK: Windows

    var isEmpty: Bool { controllers.isEmpty }

    /// A window came to the front.
    func becameKey(_ controller: MacWindowController) {
        lastFront = controller
    }

    /// The pane in use of the window last in front, when it shows a terminal tab; nil when none does.
    var paneInUse: TerminalHandle? {
        guard let lastFront, controllers.contains(where: { $0 === lastFront }) else { return nil }
        return lastFront.focused
    }

    /// A new window, its model empty: it shows Hosts until a tab is added.
    private func makeWindow() -> MacWindowController {
        let model = WindowModel(id: UUID().uuidString, services: self)
        let controller = MacWindowController(model: model, windows: self, context: context, settings: settings,
                                             attention: attention)
        controllers.append(controller)
        attention?.refreshBadge()
        return controller
    }

    /// The window of `window`, else the key window's, else a new one, shown.
    private func target(_ window: NSWindow?) -> MacWindowController {
        let wanted = window ?? NSApp.keyWindow
        if let found = controllers.first(where: { $0.window === wanted }) ?? lastFront.flatMap({ last in
            controllers.contains { $0 === last } ? last : nil
        }) {
            return found
        }
        let new = makeWindow()
        new.window?.center()
        return new
    }

    private func front(_ controller: MacWindowController) {
        NSApp.activate()
        controller.window?.makeKeyAndOrderFront(nil)
    }

    /// Shows a page of the sidebar in the window of `window` (the key window's, else a new one).
    func show(_ page: SidebarDestination, besides window: NSWindow?) {
        session.listHosts()
        let controller = target(window)
        controller.model.showPage(page)
        front(controller)
    }

    /// A new window with a local shell in `directory` (nil: home).
    func openNew(directory: String? = nil) {
        let controller = makeWindow()
        controller.model.openLocal(directory: directory)
        controller.window?.center()
        front(controller)
    }

    /// A shell on a host, in a new tab of the window of `window`.
    func openHost(_ destination: SCDestination, besides window: NSWindow? = nil) {
        let controller = target(window)
        controller.model.open(destination)
        front(controller)
    }

    /// A console (02-CONNECTIONS.md §6), in a new tab of the window of `window`; why it could not open, if it could
    /// not.
    func openConsole(_ host: SavedHost, besides window: NSWindow? = nil) -> String? {
        let controller = target(window)
        let problem = controller.model.openConsole(host)
        front(controller)
        return problem
    }

    /// A shell kept on a host, taken over from whoever holds it, in a new tab of the window of `window`.
    func adoptHost(_ destination: SCDestination, _ kept: TKKeptTerminal, hostBoot: String, join: Bool = false,
                   besides window: NSWindow?) {
        let controller = target(window)
        controller.model.adopt(destination, kept, hostBoot: hostBoot, join: join)
        front(controller)
    }

    /// A shell kept on this Mac, taken over from whoever holds it (another device, through a host of the book that is
    /// this Mac), in a new tab of the window of `window`.
    func adoptLocal(_ kept: TKKeptTerminal, join: Bool = false, besides window: NSWindow?) {
        let controller = target(window)
        controller.model.adoptLocal(kept, join: join)
        front(controller)
    }

    /// Another device's desk of several shells, opened whole in a new desk of the window of `window`, fitted to `room`
    /// (05-WINDOWS.md §1).
    func openDesk(_ desk: ArrangedDesk, shells: [String: RunningShell], room: DeskRoom?, besides window: NSWindow?) {
        let controller = target(window)
        controller.model.openDesk(desk, shells: shells, room: room)
        front(controller)
    }

    // MARK: Attention

    /// Every pane of every window.
    var allHandles: [TerminalHandle] { controllers.flatMap(\.model.allHandles) }

    /// The host of the pane `handle` as the user names it, for its notices; "This Mac" for a local shell.
    func hostName(of handle: TerminalHandle) -> String {
        guard handle.isRemote else { return "This Mac" }
        return controller(of: handle)?.model.hostName(of: handle) ?? handle.hostLabel
    }

    /// The window of the pane `handle`, for a question its connection asks.
    func window(of handle: TerminalHandle?) -> NSWindow? {
        guard let handle else { return nil }
        return controller(of: handle)?.window
    }

    private func controller(of handle: TerminalHandle) -> MacWindowController? {
        controllers.first { $0.model.holds(handle) }
    }

    /// The user is looking at the pane: the one in use of the tab in front of the key window, and sdTerm is active.
    func isInView(_ handle: TerminalHandle) -> Bool {
        guard NSApp.isActive, let controller = controller(of: handle), controller.window?.isKeyWindow == true else {
            return false
        }
        return controller.model.shows(handle)
    }

    /// Each condition of `isInView` for `handle`, for Attention's log: whether the app is active, which window holds it
    /// and whether that is key, Hosts in front, the pane in use of the tab in front, and whether that tab holds this
    /// very handle.
    func whyInView(_ handle: TerminalHandle) -> String {
        guard let controller = controller(of: handle) else { return "active=\(NSApp.isActive) window=none" }
        let model = controller.model
        let tab = model.currentTab
        let same = tab.map { $0.handles[handle.id] === handle } ?? false
        return "active=\(NSApp.isActive) key=\(controller.window?.isKeyWindow == true) hosts=\(model.hostsInFront) "
            + "focus=\(tab.map { String(describing: $0.tab.focus) } ?? "none") same=\(same) shows=\(model.shows(handle))"
    }

    /// The window and tab holding terminal `id`.
    func place(of id: UInt64) -> (WindowModel, WindowTab)? {
        for controller in controllers {
            if let tab = controller.model.tab(holding: id) { return (controller.model, tab) }
        }
        return nil
    }

    /// Brings the pane's tab to the front and gives the pane the keyboard.
    func show(_ handle: TerminalHandle) {
        guard let controller = controller(of: handle) else { return }
        controller.model.show(handle)
        front(controller)
    }

    /// Opens `local`, another port of `page`'s host, in `page`'s place, in the window holding it (WebPage.onLocal).
    func openPort(_ local: LocalPage, inPlaceOf page: WebPage) {
        controllers.first { $0.model.holds(page) }?.model.openPort(local, inPlaceOf: page)
    }

    /// Connects `handle`'s pane again, whose link is lost, as its Reconnect does, and shows it.
    func reconnect(_ handle: TerminalHandle) { takeBack(handle) }

    /// Takes `handle`'s shell back in its pane, which another device took it over from — or watches it there, `joining`
    /// (07-TEAMS.md §1) — as the pane's Take Back and Watch do; or connects a lost link again. Shows the pane.
    func takeBack(_ handle: TerminalHandle, joining: Bool = false) {
        guard let controller = controller(of: handle) else { return }
        // Its tab first: the new pane takes the old one's place.
        controller.model.show(handle)
        if joining { controller.model.watch(handle.id) } else { controller.model.takeBack(handle.id) }
        front(controller)
    }

    /// The pane in use of the key window, now seen.
    func keyPaneSeen(by attention: Attention) {
        guard let controller = controllers.first(where: { $0.window?.isKeyWindow == true }),
              let handle = controller.model.focusedInView else { return }
        attention.seen(handle)
    }

    // MARK: Restoring

    /// Rebuilds the windows saved last time from the shells still in their keepers (`kept`, by keeper id); every other
    /// kept shell gets a tab in the window in front. That window then shows Hosts, with its sidebar open (Kennt,
    /// 2026-10-24: the app opens on Hosts, as the iPad's does).
    func restore(kept: [TKKeptTerminal]) {
        let saved = store.load()
        var waiting = Set(kept.filter { !$0.exited }.map(\.keeperID))
        let boot = BootID.current
        var first: MacWindowController?
        for window in saved.windows {
            if window.takenByRestart(current: boot, alive: waiting) {
                pending.append(window)
                continue
            }
            let controller = rebuild(window) { pane in
                if pane.host != nil {
                    return session.reopen(pane)
                }
                guard waiting.contains(pane.keeper) else { return nil }
                waiting.remove(pane.keeper)
                return session.openLocal(adopt: pane.keeper, join: pane.watching)
            }
            if let controller { first = first ?? controller }
        }
        let leftover = kept.map(\.keeperID).filter { waiting.contains($0) }
        if !leftover.isEmpty {
            let controller = first ?? makeWindow()
            for keeper in leftover {
                controller.model.add(WindowTab(shell: session.openLocal(adopt: keeper)), inFront: false)
            }
            first = controller
        }
        if !pending.isEmpty {
            offerReopen()
        }
        let front = first ?? makeWindow()
        if front.window?.frame.origin == .zero { front.window?.center() }
        front.model.showPage(.hosts)
        front.openSidebar()
        self.front(front)
        changed()
    }

    /// A saved window rebuilt, its shells from `shell` (nil: gone) and its pages opened again beside them; nil when
    /// none of its tabs came back.
    private func rebuild(_ window: SavedWindow, shell: (SavedPane) -> TerminalHandle?) -> MacWindowController? {
        var tabs: [WindowTab] = []
        for tab in window.tabs {
            var back: [String: PaneID] = [:]
            var handles: [UInt64: TerminalHandle] = [:]
            let members = tab.root.tree?.leaves.flatMap(\.members) ?? []
            for pane in members where pane.page == nil {
                guard let handle = shell(pane) else { continue }
                back[pane.keeper] = .terminal(handle.id)
                handles[handle.id] = handle
            }
            guard let (restored, pages, named) = restore(tab, shells: back) else { continue }
            let rebuilt = WindowTab(tree: restored.tree, focus: restored.focus, handles: handles, pages: pages,
                                    stacks: restored.stacks)
            rebuilt.tab.name = restored.name
            for member in members where !member.tabName.isEmpty {
                if let pane = named[member.name] { rebuilt.tab.tabNames[pane] = member.tabName }
            }
            tabs.append(rebuilt)
        }
        guard !tabs.isEmpty else { return nil }
        let controller = makeWindow()
        for tab in tabs { controller.model.add(tab, inFront: false) }
        controller.model.selectTab(min(window.selected, tabs.count - 1))
        if let frame = window.frame, frame.count == 4 {
            controller.window?.setFrame(NSRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]),
                                        display: false)
        } else {
            controller.window?.center()
        }
        controller.window?.orderFront(nil)
        return controller
    }

    /// A saved tab rebuilt from its shells that came back (`shells`: keeper → pane) and its pages, opened again; nil
    /// when none of its shells came back, its pages then not opened (a page keeps no tab, 05-WINDOWS.md §2).
    private func restore(_ tab: SavedTab, shells: [String: PaneID])
        -> (tab: RestoredTab<PaneID>, pages: [UInt64: WebPage], back: [String: PaneID])? {
        guard !shells.isEmpty else { return nil }
        var back = shells
        var pages: [UInt64: WebPage] = [:]
        for pane in tab.root.tree?.leaves.flatMap(\.members) ?? [] {
            guard let saved = pane.page else { continue }
            let page = context.pages.restore(saved)
            back[saved.id] = .page(page.id)
            pages[page.id] = page
        }
        guard let restored = tab.restore(back, isShell: { $0.terminal != nil }) else {
            for page in pages.values { context.pages.close(page) }
            return nil
        }
        return (restored, pages, back)
    }

    // MARK: After a restart

    /// Asks whether to open again the windows a restart took.
    private func offerReopen() {
        let shells = pending.flatMap(\.panes)
        let agents = shells.filter { !$0.resume.isEmpty }.count
        let alert = NSAlert()
        alert.messageText = "Your Mac restarted"
        var text = "Before it did, \(AppName.shown) had \(Self.count(pending.count, "window")) with "
            + "\(Self.count(shells.count, "shell")) open. Reopen them, each shell in the folder it was in?"
        if agents > 0 {
            text += " A coding agent ran in \(agents == 1 ? "one of them" : "\(agents) of them"): the command that "
                + "resumes its conversation will be typed in, ready to run with Return."
        }
        alert.informativeText = text
        alert.addButton(withTitle: "Reopen")
        alert.addButton(withTitle: "Don't Reopen")
        alert.addButton(withTitle: "Not Now")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let windows = pending
            pending = []
            for window in windows {
                // A new shell for each pane, in its folder, its resume command typed in.
                _ = rebuild(window) { [session] pane in
                    let handle = session.openLocal(directory: pane.directory.isEmpty ? nil : pane.directory)
                    session.typeAtFirstPrompt(handle, pane.resume)
                    return handle
                }
            }
        case .alertSecondButtonReturn:
            pending = []
        default:
            break // kept, and asked again at the next launch
        }
        changed()
    }

    /// "1 window", "3 shells".
    private static func count(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : "s")" }

    // MARK: Panes that ended

    /// A pane whose program exited normally closes (sdterm.md §1).
    func finished(_ handle: TerminalHandle) {
        controller(of: handle)?.model.closePane(handle.id)
    }

    func closed(_ controller: MacWindowController) {
        controllers.removeAll { $0 === controller }
        attention?.refreshBadge()
        changed()
    }

    // MARK: Saving

    /// Something the layout holds changed: it is saved once changes stop for `saveDelay`.
    func changed() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.save() }
        }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay, execute: work)
    }

    /// Saves the layout now (the app is quitting).
    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        save()
    }

    private func save() {
        var layout = SavedLayout()
        let boot = BootID.current
        // In the windows' order on screen, front first, then any not on screen.
        let ordered = NSApp.orderedWindows + controllers.compactMap(\.window)
        var done = Set<ObjectIdentifier>()
        for window in ordered {
            guard !done.contains(ObjectIdentifier(window)),
                  let controller = controllers.first(where: { $0.window === window }),
                  var saved = controller.model.saved() else { continue }
            done.insert(ObjectIdentifier(window))
            let frame = window.frame
            saved.id = ""
            saved.frame = [frame.minX, frame.minY, frame.width, frame.height]
            saved.boot = boot
            layout.windows.append(saved)
        }
        layout.windows += pending // not answered yet: kept with their own boot
        desks.share(controllers.map(\.model))
        do {
            try store.save(layout)
        } catch {
            NSLog("sdTerm: the layout could not be saved: %@", String(describing: error))
        }
    }
}
