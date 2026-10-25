//
//  @file        TerminalWindows.swift
//  @description The Mac's terminal windows: opens them (a new shell, or the windows saved last time rebuilt from the
//               shells still in their keepers), keeps their controllers while they are open, and saves the layout at
//               every change (Docs/DESIGN.md §6.1, §6.6).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
//
//  A saved window is a tab group: its tabs in the group's order, the one in front, and the group's frame. A saved pane
//  is named by its shell's keeper; on the next launch each pane whose keeper is still there is attached to it again,
//  and the panes, splits and tabs whose shells are gone fold away (Layout's SavedTab.restore). A shell left in a
//  keeper that no saved window names — the app was quit before its layout was saved — gets a window of its own, so no
//  shell is left without one.
//
//  A shell on a host in a keeper there is saved with its host and keeper (DESIGN.md §5.3): the next launch connects
//  and attaches to it again — asking only what the login needs — and a pane whose keeper is gone says so, with Reopen
//  when the host restarted. A shell on a host without a keeper is not saved: like a local shell that is gone, its pane
//  folds away.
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
//  The app opens on Hosts (Kennt, 2026-10-24): the Hosts tab is the first of the window in front, and in front; with no
//  shell to restore it is the only tab, and a new shell is a ⌘T away.
//

import AppKit
import Layout
import SDCoreBridge
import TerminalKit

@MainActor
final class TerminalWindows {
    private let session: TerminalSession
    private let settings: TerminalSettingsStore
    private let store: LayoutStore
    /// Told when a pane is looked at; given to every window.
    var attention: Attention?
    private var controllers: [TerminalWindowController] = []
    private var pendingSave: DispatchWorkItem?
    /// Windows a restart took, kept until the user answers.
    private var pending: [SavedWindow] = []
    private let saveDelay: TimeInterval = 0.3
    /// What every window's sidebar and the Hosts tab ask of the app.
    private let context: MacContext
    /// The Hosts tab, while it is open.
    private var hosts: HostsWindowController?
    /// The terminal tab last in front: its pane in use is the one History's Run Again types into.
    private weak var lastTerminal: TerminalWindowController?

    /// A terminal tab came to the front.
    func becameKey(_ controller: TerminalWindowController) {
        lastTerminal = controller
    }

    /// The pane in use of the terminal tab last in front; nil when none is open.
    var paneInUse: TerminalHandle? {
        guard let lastTerminal, controllers.contains(where: { $0 === lastTerminal }) else { return nil }
        return lastTerminal.focused
    }

    init(session: TerminalSession, settings: TerminalSettingsStore, context: MacContext) {
        self.session = session
        self.settings = settings
        self.context = context
        self.store = LayoutStore(url: AppFolders.support.appendingPathComponent("layout.json"))
    }

    /// Shows the Hosts tab on `page`: brought to the front where it is, else added beside `window` — its first tab when
    /// `first`, as at launch — or in a window of its own.
    func show(_ page: SidebarDestination, besides window: NSWindow?, first: Bool = false) {
        session.listHosts()
        if let existing = hosts, let existingWindow = existing.window {
            existing.show(page)
            NSApp.activate()
            existingWindow.makeKeyAndOrderFront(nil)
            return
        }
        let controller = HostsWindowController(context: context)
        controller.show(page)
        controller.onClose = { [weak self] in self?.hosts = nil }
        hosts = controller
        guard let new = controller.window else { return }
        if let window = window ?? NSApp.keyWindow, window.tabbingIdentifier == new.tabbingIdentifier {
            if first, let leftmost = window.tabGroup?.windows.first {
                leftmost.addTabbedWindow(new, ordered: .below)
            } else {
                window.addTabbedWindow(new, ordered: .above)
            }
            new.makeKeyAndOrderFront(nil)
            if first { controller.openSidebar() } // the app opens on Hosts with its sidebar
        } else {
            new.center()
            controller.showWindow(nil)
        }
        NSApp.activate()
    }

    var isEmpty: Bool { controllers.isEmpty }

    // MARK: Attention

    /// Every pane of every window.
    var allHandles: [TerminalHandle] {
        controllers.flatMap { controller in controller.tab.terminals.compactMap { controller.handle($0) } }
    }

    /// The window of the pane `handle`, for a question its connection asks.
    func window(of handle: TerminalHandle?) -> NSWindow? {
        guard let handle else { return nil }
        return controller(of: handle)?.window
    }

    private func controller(of handle: TerminalHandle) -> TerminalWindowController? {
        controllers.first { $0.handle(handle.id) === handle }
    }

    /// The user is looking at the pane: it is the one in use in the key window, and sdTerm is the active app.
    func isInView(_ handle: TerminalHandle) -> Bool {
        guard NSApp.isActive, let controller = controller(of: handle) else { return false }
        return controller.window?.isKeyWindow == true && controller.tab.focus == .terminal(handle.id)
    }

    /// Brings the pane's tab to the front and gives the pane the keyboard.
    func show(_ handle: TerminalHandle) {
        guard let controller = controller(of: handle) else { return }
        NSApp.activate()
        controller.window?.makeKeyAndOrderFront(nil)
        controller.tab.requestFocus(.terminal(handle.id))
        controller.changed()
    }

    /// The pane in use of the key window, now seen.
    func keyPaneSeen(by attention: Attention) {
        guard let controller = controllers.first(where: { $0.window?.isKeyWindow == true }),
              let handle = controller.focused else { return }
        attention.seen(handle)
    }

    // MARK: Opening

    /// A window for a new local shell in `directory` (nil: home), as a tab beside `window` when given.
    func openNew(directory: String? = nil, besides window: NSWindow? = nil) {
        let handle = session.openLocal(directory: directory)
        let controller = add(shell: handle)
        show(controller, besides: window)
        changed()
    }

    /// A window for a shell on a host, as a tab beside `window` when given.
    func openHost(_ destination: SCDestination, besides window: NSWindow? = nil) {
        let handle = session.openHost(destination)
        let controller = add(shell: handle)
        show(controller, besides: window)
        changed()
    }

    /// A window attached to a shell kept on a host, taking it over from whoever holds it, as a tab beside `window`.
    func adoptHost(_ destination: SCDestination, _ kept: TKKeptTerminal, hostBoot: String, besides window: NSWindow?) {
        let handle = session.openHost(destination, adopt: kept.keeperID, hostBoot: hostBoot)
        handle.savedDirectory = kept.workingDirectory
        let controller = add(shell: handle)
        show(controller, besides: window)
        changed()
    }

    /// A window attached to a shell kept on this Mac, taking it over from whoever holds it (another device, through a
    /// host of the book that is this Mac), as a tab beside `window`.
    func adoptLocal(_ kept: TKKeptTerminal, besides window: NSWindow?) {
        let handle = session.openLocal(adopt: kept.keeperID)
        handle.savedDirectory = kept.workingDirectory
        let controller = add(shell: handle)
        show(controller, besides: window)
        changed()
    }

    /// Rebuilds the windows saved last time from the shells still in their keepers (`kept`, by keeper id); every other
    /// kept shell gets a window of its own. Then the Hosts tab comes first and in front (Kennt, 2026-10-24: the app
    /// opens on Hosts, as the iPad's first tab is), beside the shells, or alone when there are none.
    func restore(kept: [TKKeptTerminal]) {
        let saved = store.load()
        var lastFront: NSWindow?
        var waiting = Set(kept.filter { !$0.exited }.map(\.keeperID))
        let boot = BootID.current
        for window in saved.windows {
            if window.takenByRestart(current: boot, alive: waiting) {
                pending.append(window)
                continue
            }
            var first: NSWindow?
            var front: NSWindow?
            for (index, tab) in window.tabs.enumerated() {
                var back: [String: PaneID] = [:]
                var handles: [UInt64: TerminalHandle] = [:]
                for pane in tab.root.tree?.leaves ?? [] where pane.page == nil {
                    if pane.host != nil, let handle = session.reopen(pane) {
                        back[pane.keeper] = .terminal(handle.id)
                        handles[handle.id] = handle
                    } else if waiting.contains(pane.keeper) {
                        let handle = session.openLocal(adopt: pane.keeper)
                        back[pane.keeper] = .terminal(handle.id)
                        handles[handle.id] = handle
                        waiting.remove(pane.keeper)
                    }
                }
                guard let (restored, pages) = restore(tab, shells: back) else { continue }
                let controller = add(tree: restored.tree, focus: restored.focus, handles: handles, pages: pages)
                controller.tab.name = restored.name
                guard let new = controller.window else { continue }
                if let first {
                    first.addTabbedWindow(new, ordered: .above)
                } else {
                    if let frame = window.frame, frame.count == 4 {
                        new.setFrame(NSRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]), display: false)
                    } else {
                        new.center()
                    }
                    first = new
                }
                if index <= window.selected { front = new }
            }
            (front ?? first)?.makeKeyAndOrderFront(nil)
            lastFront = front ?? first ?? lastFront
        }
        for keeper in kept.map(\.keeperID) where waiting.contains(keeper) {
            let handle = session.openLocal(adopt: keeper)
            let controller = add(shell: handle)
            show(controller, besides: nil)
            lastFront = lastFront ?? controller.window
        }
        if !pending.isEmpty {
            offerReopen()
        }
        show(.hosts, besides: lastFront, first: true)
        changed()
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
            windows.forEach(reopen)
        case .alertSecondButtonReturn:
            pending = []
        default:
            break // kept, and asked again at the next launch
        }
        changed()
    }

    /// "1 window", "3 shells".
    private static func count(_ n: Int, _ what: String) -> String { "\(n) \(what)\(n == 1 ? "" : "s")" }

    /// Opens a window a restart took: a new shell for each pane, in its folder, its resume command typed in.
    private func reopen(_ window: SavedWindow) {
        var first: NSWindow?
        var front: NSWindow?
        for (index, tab) in window.tabs.enumerated() {
            var back: [String: PaneID] = [:]
            var handles: [UInt64: TerminalHandle] = [:]
            for pane in tab.root.tree?.leaves ?? [] where pane.page == nil {
                let handle = session.openLocal(directory: pane.directory.isEmpty ? nil : pane.directory)
                session.typeAtFirstPrompt(handle, pane.resume)
                back[pane.keeper] = .terminal(handle.id)
                handles[handle.id] = handle
            }
            guard let (restored, pages) = restore(tab, shells: back) else { continue }
            let controller = add(tree: restored.tree, focus: restored.focus, handles: handles, pages: pages)
            controller.tab.name = restored.name
            guard let new = controller.window else { continue }
            if let first {
                first.addTabbedWindow(new, ordered: .above)
            } else {
                if let frame = window.frame, frame.count == 4 {
                    new.setFrame(NSRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3]), display: false)
                } else {
                    new.center()
                }
                first = new
            }
            if index <= window.selected { front = new }
        }
        (front ?? first)?.makeKeyAndOrderFront(nil)
    }

    /// A saved tab rebuilt from its shells that came back (`shells`: keeper → pane) and its pages, opened again; nil
    /// when none of its shells came back, its pages then not opened (a page keeps no tab, DESIGN.md §6.1.1).
    private func restore(_ tab: SavedTab, shells: [String: PaneID])
        -> (tab: RestoredTab<PaneID>, pages: [UInt64: WebPage])? {
        guard !shells.isEmpty else { return nil }
        var back = shells
        var pages: [UInt64: WebPage] = [:]
        for pane in tab.root.tree?.leaves ?? [] {
            guard let saved = pane.page else { continue }
            let page = context.pages.restore(saved)
            back[saved.id] = .page(page.id)
            pages[page.id] = page
        }
        guard let restored = tab.restore(back, isShell: { $0.terminal != nil }) else {
            for page in pages.values { context.pages.close(page) }
            return nil
        }
        return (restored, pages)
    }

    /// A tab of one shell.
    private func add(shell handle: TerminalHandle) -> TerminalWindowController {
        add(tree: .leaf(.terminal(handle.id)), focus: .terminal(handle.id), handles: [handle.id: handle])
    }

    private func add(tree: PaneTree<PaneID>, focus: PaneID, handles: [UInt64: TerminalHandle],
                     pages: [UInt64: WebPage] = [:]) -> TerminalWindowController {
        let controller = TerminalWindowController(tree: tree, focus: focus, handles: handles, pages: pages,
                                                  session: session, settings: settings, windows: self, context: context)
        controller.attention = attention
        controllers.append(controller)
        refreshTitles()
        attention?.refreshBadge()
        return controller
    }

    private func show(_ controller: TerminalWindowController, besides window: NSWindow?) {
        guard let new = controller.window else { return }
        if let window {
            window.addTabbedWindow(new, ordered: .above)
            new.makeKeyAndOrderFront(nil)
        } else {
            new.center()
            controller.showWindow(nil)
        }
    }

    // MARK: Panes that ended

    /// A pane whose program exited normally closes (sdterm.md §1).
    func finished(_ handle: TerminalHandle) {
        for controller in controllers where controller.handle(handle.id) === handle {
            controller.closePane(handle.id)
        }
    }

    func closed(_ controller: TerminalWindowController) {
        controllers.removeAll { $0 === controller }
        refreshTitles()
        attention?.refreshBadge()
        changed()
    }

    /// A tab's title among all the app's terminal tabs: unique where several share a host (TabModel.titles), as a tab
    /// can be dragged to any window.
    func title(of controller: TerminalWindowController) -> String {
        let tabs = controllers.map { ($0.tab, $0.focused, $0.focused.map($0.hostName(of:)) ?? "") }
        guard let index = controllers.firstIndex(where: { $0 === controller }) else {
            return controller.tab.title(focused: controller.focused,
                                        hostName: controller.focused.map(controller.hostName(of:)) ?? "")
        }
        return TabModel.titles(tabs)[index]
    }

    /// A tab came or went: the others' titles may need to say more, or less.
    private func refreshTitles() {
        for controller in controllers { controller.refreshTitle() }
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
        var done = Set<ObjectIdentifier>()
        // Tab groups in the windows' order on screen, front first, then any not on screen.
        let ordered = NSApp.orderedWindows + controllers.compactMap(\.window)
        for window in ordered {
            guard let group = window.tabGroup, !done.contains(ObjectIdentifier(group)) else { continue }
            done.insert(ObjectIdentifier(group))
            let tabs = group.windows.compactMap { window in controllers.first { $0.window === window } }
            let saved = tabs.compactMap(savedTab)
            guard !saved.isEmpty else { continue }
            let selected = tabs.firstIndex { $0.window === group.selectedWindow } ?? 0
            let frame = (group.selectedWindow ?? window).frame
            layout.windows.append(SavedWindow(tabs: saved, selected: min(selected, saved.count - 1),
                                              frame: [frame.minX, frame.minY, frame.width, frame.height], boot: boot))
        }
        layout.windows += pending // not answered yet: kept with their own boot
        do {
            try store.save(layout)
        } catch {
            NSLog("sdTerm: the layout could not be saved: %@", String(describing: error))
        }
    }

    /// A tab as saved: each pane named by its shell's keeper — a pane on a host with its host — with its folder, and
    /// its pages; panes whose keeper is not known yet, or that have none, are left out.
    private func savedTab(_ controller: TerminalWindowController) -> SavedTab? {
        SavedTab(controller.tab) { controller.handle($0) }
    }
}
