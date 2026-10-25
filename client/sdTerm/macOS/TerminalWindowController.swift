//
//  @file        TerminalWindowController.swift
//  @description One terminal tab on the Mac — an AppKit window in the system's window tabs — holding a tree of panes
//               split side by side or stacked, each a shell (Docs/DESIGN.md §6.1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
//
//  Windows are AppKit's, not SwiftUI's WindowGroup: they give sdTerm the first responder, tabbing and restoration
//  directly (DESIGN.md §6.1). Every window shares one tabbing identifier, so New Tab and the tab bar's + put a new shell
//  beside it.
//
//  sdterm's rules (sdterm.md §2.3), with the tree's own in Layout's PaneTree: New Tab and a split start in the folder of
//  the pane in use (its shell's last OSC 7) — or, from a shell on a host, on the same host, over the same connection
//  (Docs/DESIGN.md §5.2); a split goes beside that pane; the pane that closes gives the keyboard to
//  the one before it; a shell that exits with 0 closes its pane, the tab with its last pane; any other end keeps the
//  pane, with a line saying why. The window is titled after the pane in use.
//
//  A pane may be a page beside a shell (DESIGN.md §6.1.1, PagePane): a link to a loopback address in a pane's output,
//  or a port's Open Page Beside, opens it to the right of that pane, over a forward of the host's port; a page of the
//  same port already in the tab is shown at the new path instead. The tab is still its shells': titled after the one
//  last in use, closed with the last of them.
//
//  Closing a pane or a tab hangs its shells up, as closing a Terminal window does; quitting the app does not — the
//  shells stay in their keepers for the next launch (DESIGN.md §5.1). AppDelegate.isTerminating tells the two apart.
//
//  Every change — a split, a closed pane, the pane in use, a divider, the window's frame — asks TerminalWindows to
//  save the layout (Layout's SavedLayout).
//
//  Around the panes (design ROUND3.md §1.1, MacChrome.swift): the sidebar, collapsed at first; the right-hand panel
//  (TerminalSidePanel: snippets, history and info of the pane in use) as the window's inspector, closed at first; and
//  the toolbar with the tab's title and a subtitle saying where the pane in use runs ("keeper on gpu-box · ~/comfy"),
//  "+" (New Tab) and the panel's toggle. The tab shows the host's tile before its title.
//

import AppKit
import Hosts
import Layout
import Observation
import SwiftUI
import TerminalKit

@MainActor
final class TerminalWindowController: NSWindowController, NSWindowDelegate {
    let tab: TabModel
    private(set) var handles: [UInt64: TerminalHandle]
    let session: TerminalSession
    /// Find's state for this tab's panes.
    let find = TerminalFind()
    private unowned let windows: TerminalWindows
    /// Told when a pane is looked at.
    weak var attention: Attention?
    /// The marks on this window's tab (TabMarks): the dot, the progress, the spinner while a program works.
    private let mark = NSHostingView(rootView: TabMarkView(marks: TabMarks()))
    let context: MacContext
    private var toolbarDelegate: WindowToolbar?

    init(tree: PaneTree<PaneID>, focus: PaneID, handles: [UInt64: TerminalHandle], pages: [UInt64: WebPage] = [:],
         session: TerminalSession, settings: TerminalSettingsStore, windows: TerminalWindows, context: MacContext) {
        self.tab = TabModel(tree: tree, focus: focus, pages: pages)
        self.handles = handles
        self.session = session
        self.windows = windows
        self.context = context
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 480),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.toolbarStyle = .unified
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "sdTerm.terminal"
        window.minSize = NSSize(width: 280, height: 160)
        window.title = AppName.shown
        super.init(window: window)
        window.delegate = self
        find.terminals = { [weak self] in
            guard let self else { return [] }
            return self.tab.terminals.compactMap { self.handles[$0]?.model }
        }
        find.showTerminal = { [weak self] id in self?.tab.requestFocus(.terminal(id.rawValue)) }
        let panes = NSHostingController(rootView: TabContent(controller: self).environment(settings).tint(SD.tint))
        let panel = NSHostingController(rootView: SidePanelContent(controller: self, context: context).tint(SD.tint))
        MacChrome.install(MacChrome.split(sidebar: MacSidebar(context: context, window: window), content: panes,
                                          collapsed: true, inspector: panel),
                          in: window, size: NSSize(width: 740, height: 480))
        // No "+" of its own: the tab bar's makes a new tab, as ⌘T and Shell › New Tab do (a review of 2026-10-25: two
        // "+" side by side did the same).
        let toolbar = WindowToolbar(id: "sdTerm.terminal", showsSearch: false, showsAdd: false, showsInspector: true,
                                    addHelp: "", onAdd: {})
        toolbarDelegate = toolbar
        window.toolbar = toolbar.toolbar
        window.tab.accessoryView = mark
        followTitle()
        followMarks()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// The terminal in use: the pane in use, or the terminal last in use while a page is (TabModel.terminalInUse).
    var focused: TerminalHandle? { tab.terminalInUse.flatMap { handles[$0] } }

    // MARK: Panes

    func handle(_ id: UInt64) -> TerminalHandle? { handles[id] }

    /// A new shell beside the pane in use: in its folder, or on its host.
    func split(along axis: SplitAxis) {
        let new = if let destination = focused?.destination {
            session.openHost(destination)
        } else {
            session.openLocal(directory: focused.flatMap { $0.directory.isEmpty ? nil : $0.directory })
        }
        handles[new.id] = new
        tab.tree = tab.tree.splitting(tab.focus, with: .terminal(new.id), along: axis)
        tab.requestFocus(.terminal(new.id))
        changed()
    }

    /// Closes terminal `id`, hanging its shell up.
    func closePane(_ id: UInt64) { close(.terminal(id)) }

    /// Closes a pane: a terminal hangs its shell up, a page lets its forward go; the tab closes with its last shell.
    func close(_ pane: PaneID) {
        guard tab.tree.contains(pane) else { return }
        guard let (rest, neighbour) = tab.without(pane) else {
            window?.performClose(nil)
            return
        }
        switch pane {
        case .terminal(let id):
            if let handle = handles[id] { session.close(handle) }
            handles[id] = nil
        case .page(let id):
            if let page = tab.pages[id] { context.pages.close(page) }
            tab.pages[id] = nil
        }
        tab.tree = rest
        if tab.focus == pane { tab.requestFocus(neighbour) }
        changed()
    }

    /// A page of `port` beside terminal `handle` — on its host, or this Mac — at `path` (DESIGN.md §6.1.1); the tab's
    /// page of that port, when there is one, goes to `path` instead.
    func openPage(port: Int, path: String, beside handle: TerminalHandle) {
        let key = handle.destination.map(ConnectModel.key) ?? ""
        if let page = tab.page(port: port, hostKey: key) {
            page.go(to: path)
            tab.requestFocus(.page(page.id))
            changed()
            return
        }
        let page = context.pages.open(on: handle.destination, port: port, path: path)
        tab.pages[page.id] = page
        tab.tree = tab.tree.splitting(.terminal(handle.id), with: .page(page.id), along: .horizontal)
        tab.requestFocus(.page(page.id))
        changed()
    }

    /// The divider of the split at `path` moved.
    func resize(at path: [Int], to fractions: [Double]) {
        tab.tree = tab.tree.resizing(at: path, to: fractions)
        changed()
    }

    /// The pane `pane` took the keyboard.
    func paneTookKeyboard(_ pane: PaneID) {
        if window?.isKeyWindow == true, let id = pane.terminal, let handle = handles[id] { attention?.seen(handle) }
        guard tab.focus != pane else { return }
        tab.focus = pane
        followTitle()
        changed()
    }

    /// Forgets the key trusted for the host of pane `id`, which presented another, after the user agrees; then
    /// connects again, so the new key is asked about.
    func forgetHostKey(_ id: UInt64) {
        guard let handle = handles[id], let changed = handle.hostKeyChanged, let window else { return }
        let confirm = Dialogs.forgetConfirm(host: changed.host) { [weak self] in
            self?.session.forgetHostKey(changed.host)
            self?.takeBack(id)
        }
        MacDialog.show(Dialogs.keyChanged(changed) { [weak window] in
            // The first sheet closes before its action runs, so the second can take its place.
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = MacDialog.show(confirm, on: window) } }
        }, on: window)
    }

    /// Opens pane `id` again on its host, which restarted: a new shell in its saved folder, with what resumes its
    /// coding agent typed in, run only with Return (sdterm.md §2.3).
    func reopen(_ id: UInt64) {
        guard let old = handles[id], let destination = old.destination else { return }
        let directory = old.savedDirectory.isEmpty ? old.directory : old.savedDirectory
        let fresh = session.openHost(destination, directory: directory.isEmpty ? nil : directory)
        session.typeAtFirstPrompt(fresh, old.savedResume)
        session.close(old)
        handles[id] = nil
        handles[fresh.id] = fresh
        tab.tree = tab.tree.replacing(.terminal(id), with: .terminal(fresh.id))
        if tab.focus == .terminal(id) { tab.requestFocus(.terminal(fresh.id)) }
        changed()
    }

    /// Attaches pane `id` again to its shell, which another device took over — or connects again to its host.
    func takeBack(_ id: UInt64) {
        guard let old = handles[id], let fresh = session.reattach(old) else { return }
        handles[id] = nil
        handles[fresh.id] = fresh
        tab.tree = tab.tree.replacing(.terminal(id), with: .terminal(fresh.id))
        if tab.focus == .terminal(id) { tab.requestFocus(.terminal(fresh.id)) }
        changed()
    }

    /// Asks for the layout to be saved, and keeps the title the pane in use's.
    func changed() {
        followTitle()
        windows.changed()
    }

    /// The title again, when another tab came or went (TerminalWindows.refreshTitles).
    func refreshTitle() { followTitle() }

    /// Keeps the window's title the tab's — the user's name for it, else its pane in use's, unique among the app's tabs
    /// (TerminalWindows.title) — with the host's tile on the tab, and the subtitle saying where the pane in use runs.
    private func followTitle() {
        guard let handle = focused else { return }
        withObservationTracking {
            let title = windows.title(of: self)
            let waiting = TabMarks.of(tab.terminals.compactMap { handles[$0] }).waiting
            window?.title = waiting ? "● " + title : title
            window?.tab.attributedTitle = TabTitle.attributed(title, look: tile(of: handle))
            window?.subtitle = subtitle(of: handle)
            _ = handle.keeperID // a shell's keeper becomes known after it opens, and the layout names it
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.focused === handle else { return }
                    self.changed()
                }
            }
        }
    }

    /// The pane's host as the user names it: a saved host's name, else as it was connected to.
    func hostName(of handle: TerminalHandle) -> String {
        handle.destination.flatMap { context.connect.savedHost($0)?.title } ?? handle.hostLabel
    }

    /// The tile of the pane's host: a saved host's kind and colour; the Mac's for a local shell.
    private func tile(of handle: TerminalHandle) -> TileLook {
        context.connect.look(of: handle.destination, seen: handle.seen)
    }

    /// "keeper on gpu-box · ~/comfy", "gpu-box · ~/comfy", "this Mac · ~/sdTerm".
    private func subtitle(of handle: TerminalHandle) -> String {
        var place = "this Mac"
        if let destination = handle.destination {
            let name = context.connect.savedHost(destination)?.title ?? handle.hostLabel
            place = handle.keeperID.isEmpty ? name : "keeper on \(name)"
        }
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        if !folder.isEmpty { place += " · " + handle.tilde(folder) }
        return place
    }

    /// Keeps the tab's marks (TabMarks, DESIGN.md §6.5): the amber dot while a pane waits for the user, else its
    /// progress, a spinner while a program works, and with none of them round 3's dot (ROUND3.md §1.1) — tint while a
    /// shell runs in a keeper, faint for an idle local shell. A window whose pane waits says so in its title too
    /// (followTitle), for the Window menu and Mission Control, where the tab is not seen.
    private func followMarks() {
        withObservationTracking {
            let panes = tab.terminals.compactMap { handles[$0] }
            mark.rootView = TabMarkView(marks: TabMarks.of(panes))
            mark.isHidden = panes.isEmpty
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followMarks() } }
        }
    }

    // MARK: Menu actions (through the responder chain)

    @objc func splitLeftAndRight(_ sender: Any?) { split(along: .horizontal) }

    @objc func splitTopAndBottom(_ sender: Any?) { split(along: .vertical) }

    @objc func closePaneInUse(_ sender: Any?) { close(tab.focus) }

    /// Rename Tab…: the user's name for this tab, kept whatever runs in it; Clear Name names it after its pane again.
    @objc func renameTab(_ sender: Any?) {
        guard let window else { return }
        let automatic = TabModel.automaticTitle(focused, hostName: focused.map(hostName(of:)) ?? "")
        MacDialog.show(Dialogs.renameTab(name: tab.name, automatic: automatic) { [weak self] name in
            guard let self else { return }
            self.tab.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.changed()
        }, on: window)
    }

    /// Closes every tab of this window (Close Window); the window's close button closes one.
    @objc func closeWindowGroup(_ sender: Any?) {
        for window in window?.tabbedWindows ?? [window].compactMap({ $0 }) {
            window.performClose(nil)
        }
    }

    /// New Tab, and the tab bar's +: a new shell in the folder of the pane in use — or on its host — in a tab beside
    /// this one.
    override func newWindowForTab(_ sender: Any?) {
        if let destination = focused?.destination {
            windows.openHost(destination, besides: window)
            return
        }
        let directory = focused.flatMap { $0.directory.isEmpty ? nil : $0.directory }
        windows.openNew(directory: directory, besides: window)
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        if !AppDelegate.isTerminating {
            for handle in handles.values { session.close(handle) }
        }
        for page in tab.pages.values { context.pages.close(page) }
        windows.closed(self)
    }

    func windowDidMove(_ notification: Notification) { windows.changed() }

    func windowDidResize(_ notification: Notification) { windows.changed() }

    func windowDidBecomeKey(_ notification: Notification) {
        if let focused { attention?.seen(focused) }
        windows.becameKey(self)
        windows.changed()
    }
}

/// The right-hand panel, about the pane in use.
private struct SidePanelContent: View {
    let controller: TerminalWindowController
    let context: MacContext
    @State private var segment = SidePanelSegment.snippets

    var body: some View {
        let handle = controller.focused
        TerminalSidePanel(handle: handle, session: controller.session, snippets: context.snippets,
                          connect: context.connect, history: context.history, segment: $segment,
                          forwardPort: { port in
                              guard let handle else { return }
                              context.forwardPort(port, of: handle, window: controller.window)
                          })
    }
}

/// A tab's content: its panes, each wired to the controller.
private struct TabContent: View {
    let controller: TerminalWindowController

    var body: some View {
        let tab = controller.tab
        PaneSplitView(tree: tab.tree, resize: { controller.resize(at: $0, to: $1) }) { pane in
            switch pane {
            case .terminal(let id):
                if let handle = controller.handle(id) {
                    PaneContent(handle: handle, session: controller.session, find: controller.find,
                                focusRequest: tab.focusRequests[pane] ?? 0,
                                focusChanged: { took in if took { controller.paneTookKeyboard(pane) } },
                                takeBack: { controller.takeBack(id) },
                                forgetHostKey: { controller.forgetHostKey(id) },
                                reopen: { controller.reopen(id) },
                                hostName: controller.hostName(of: handle),
                                forwardPort: { port in
                                    controller.context.forwardPort(port, of: handle, window: controller.window)
                                },
                                openPage: { port, path in controller.openPage(port: port, path: path, beside: handle) })
                }
            case .page(let id):
                if let page = tab.pages[id] {
                    PagePane(page: page, focusRequest: tab.focusRequests[pane] ?? 0,
                             tookFocus: { controller.paneTookKeyboard(pane) },
                             retry: { controller.context.pages.retry(page) },
                             openInBrowser: { NSWorkspace.shared.open($0) },
                             close: { controller.close(pane) })
                }
            }
        }
    }
}
