//
//  @file        WindowModel.swift
//  @description One window of the app — a Mac window, an iPad or iPhone scene: its tabs, each a tree of panes, the tab
//               in front, the page shown (the sidebar's; on the iPhone its tab bar's, and the page pushed in Settings),
//               and what the window's commands do — a new tab or split on the host of the pane in use (on the Mac,
//               in its folder for a local shell), closing a pane or a tab, taking a shell back, reconnecting,
//               reopening after a host restarted (Docs/DESIGN.md §6.1, §6.4).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-27
//
//  The Mac and the iPad share it (Kennt, 2026-10-25: the Mac's tabs as the iPad's, in a strip of the app's own): a
//  split goes beside the pane in use and opens on its host, over the same connection, or for a local shell on the Mac
//  in its folder; the pane that closes gives the keyboard to the one before it; a tab closes with its last pane; a
//  shell that exits with 0 closes its pane. What it needs of the app is `WindowServices`: the iPad's AppModel, the
//  Mac's MacWindows.
//
//  A pane may be a page beside a shell (DESIGN.md §6.1.1): a link to a loopback address in a pane's output opens it
//  to the right of that pane, over a forward of the host's port (`openPage`); the tab is still its shells'.
//
//  The strip's tabs (WindowTabStrip) are the page first, then the terminal tabs; the next and previous tab go round them
//  in that order, on the Mac and the iPad alike.
//
//  The iPad has no local shells: every pane is on a host. A tab with no pane yet does not exist — New Tab with no pane
//  in use asks where to connect (WindowView); on the Mac it opens a local shell.
//
//  The iPhone shows the same window another way (PhoneWindow.swift): a tab bar of Hosts, Snippets and Settings, whose
//  Settings pushes Keys, Known Hosts, Port Forwarding and History; the terminal over it, one pane at a time. A page is
//  always shown with `showPage`, which sets both ways at once, so what opens a page (a port forwarded, Edit Snippets…)
//  lands on the right screen whichever layout the window has.
//

import Foundation
import Hosts
import Layout
import Observation
import SDCoreBridge
import TerminalKit

/// What a window needs of the app.
@MainActor
protocol WindowServices: AnyObject {
    var session: TerminalSession { get }
    var connect: ConnectModel { get }
    /// The pages beside shells (DESIGN.md §6.1.1).
    var pages: WebPages { get }
    /// The user looked at a pane (Attention).
    func paneSeen(_ handle: TerminalHandle)
    /// Something the saved layout holds changed.
    func changed()
}

/// One tab of a window: its panes, their terminals, and its find bar's state.
@MainActor @Observable
final class WindowTab: Identifiable {
    let id = UUID()
    let tab: TabModel
    var handles: [UInt64: TerminalHandle]
    @ObservationIgnored let find = TerminalFind()

    init(tree: PaneTree<PaneID>, focus: PaneID, handles: [UInt64: TerminalHandle], pages: [UInt64: WebPage] = [:]) {
        tab = TabModel(tree: tree, focus: focus, pages: pages)
        self.handles = handles
        find.terminals = { [weak self] in
            guard let self else { return [] }
            return self.tab.terminals.compactMap { self.handles[$0]?.model }
        }
        find.showTerminal = { [weak self] id in self?.tab.requestFocus(.terminal(id.rawValue)) }
    }

    /// A tab of one shell.
    convenience init(shell handle: TerminalHandle) {
        self.init(tree: .leaf(.terminal(handle.id)), focus: .terminal(handle.id), handles: [handle.id: handle])
    }

    /// The terminal in use: the pane in use, or the terminal last in use while a page is (TabModel.terminalInUse).
    var focused: TerminalHandle? { tab.terminalInUse.flatMap { handles[$0] } }
}

@MainActor @Observable
final class WindowModel {
    let id: String
    private(set) var tabs: [WindowTab] = []
    var selected = 0
    /// The Hosts tab is in front (design round 2: the iPad's first tab, always there); with no tab open it always is.
    var showsHosts = false
    /// The sidebar's page that tab shows: Hosts (Running is its section), or Snippets. Another page starts with an empty
    /// search: what was typed to find a host is no folder's filter (2026-10-27: SFTP listed none of a host's files on
    /// the Mac, filtered by the address typed in Hosts).
    var page = SidebarDestination.hosts {
        didSet { if page != oldValue { search = "" } }
    }
    /// The page's search: the Hosts, Snippets, SFTP, Known Hosts, History and Help pages' field.
    var search = ""
    /// Where the Help page is (DESIGN.md §6.10): kept with the window, so it is where it was left.
    let help = HelpNavigation()
    /// The terminal's right-hand panel is open (the iPad in landscape, the Mac), and its segment.
    var panelOpen = false
    var panelSegment = SidePanelSegment.snippets
    /// The window's file manager (the SFTP page, DESIGN.md §5.6): one pane or two (§5.6.1).
    let filesPanes: FilesPanes
    /// The pane in focus, which the sidebar's places and Open Folder in SFTP act on.
    var files: FilesModel { filesPanes.focused }
    #if os(iOS)
    /// The iPhone's tab bar: its tab in front, the pages pushed in its Settings tab, and the tab switcher.
    var phoneTab = PhoneTab.hosts
    var settingsPath: [SidebarDestination] = []
    var showsSwitcher = false
    #endif

    /// Whether the window shows Hosts rather than a terminal tab.
    var hostsInFront: Bool { showsHosts || tabs.isEmpty }
    @ObservationIgnored private unowned let app: WindowServices

    init(id: String, services: WindowServices) {
        self.id = id
        self.app = services
        filesPanes = FilesPanes(session: services.session)
    }

    /// Opens the SFTP page on a pane's host, in the pane's folder (the ⋯ menu's Open Folder in SFTP).
    func openFolder(of handle: TerminalHandle) {
        guard let destination = handle.destination else { return }
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        files.open(destination, hostName: hostName(of: handle),
                   hostID: app.connect.savedHost(destination, origin: handle.origin)?.id,
                   path: folder.isEmpty ? "~" : folder)
        showPage(.files)
    }

    var session: TerminalSession { app.session }

    var currentTab: WindowTab? { tabs.indices.contains(selected) ? tabs[selected] : nil }

    /// The pane in use of the tab in front.
    var focused: TerminalHandle? { currentTab?.focused }

    /// The pane the window shows in use: the tab in front's, unless a page (Hosts, Snippets, SFTP…) is in front of it.
    var focusedInView: TerminalHandle? { hostsInFront ? nil : focused }

    /// Whether the window shows `handle` with the keyboard: its tab in front, no page over it, the pane in focus. This is
    /// Attention's "in view" less the app's and the window's being active, which each platform adds. Without the page's
    /// check, a notice for a shell left behind Hosts on the iPad was never kept (2026-10-27, Docs/USERS.md §2.4 on the
    /// M5 iPad).
    func shows(_ handle: TerminalHandle) -> Bool {
        guard !hostsInFront, let tab = currentTab else { return false }
        return tab.tab.focus == .terminal(handle.id) && tab.handles[handle.id] === handle
    }

    var allHandles: [TerminalHandle] { tabs.flatMap { Array($0.handles.values) } }

    func holds(_ handle: TerminalHandle) -> Bool { tabs.contains { $0.handles[handle.id] === handle } }

    /// A tab's title: the user's name for it, else its pane in use's (TabModel.title).
    func title(of tab: WindowTab) -> String {
        guard let index = tabs.firstIndex(where: { $0 === tab }) else {
            return tab.tab.title(focused: tab.focused, hostName: hostName(of: tab.focused))
        }
        return titles[index]
    }

    /// Every tab's title, those on a host shared by several made unique (TabModel.titles).
    var titles: [String] {
        TabModel.titles(tabs.map { ($0.tab, $0.focused, hostName(of: $0.focused)) })
    }

    /// The host of a pane as the user names it: the saved host its shell was opened from, on every device alike, else
    /// the one its address is, else as it was connected to.
    func hostName(of handle: TerminalHandle?) -> String {
        guard let handle else { return "" }
        return app.connect.savedHost(handle.destination, origin: handle.origin)?.title ?? handle.hostLabel
    }

    /// A tab's host tile: its pane in use's saved host, else the kind its system tells; this Mac's for a local shell.
    func tile(of tab: WindowTab) -> TileLook {
        guard let handle = tab.focused else { return .glyph("?", .gray) }
        return look(of: handle)
    }

    /// A pane's host tile: its book entry's, or what its host was seen to be.
    func look(of handle: TerminalHandle) -> TileLook {
        app.connect.look(of: handle.destination, seen: handle.seen, origin: handle.origin)
    }

    /// A tab's marks: waiting, progress, working (TabMarks).
    func marks(of tab: WindowTab) -> TabMarks { TabMarks.of(Array(tab.handles.values)) }
    func isWaiting(_ tab: WindowTab) -> Bool { marks(of: tab).waiting }

    /// The tab Rename Tab… asks a name for (WindowView shows the question); nil: none is asked.
    var renaming: WindowTab?

    /// What `tab`'s pane in use names it, shown in Rename Tab…'s empty field.
    func automaticTitle(_ tab: WindowTab?) -> String {
        TabModel.automaticTitle(tab?.focused, hostName: hostName(of: tab?.focused))
    }

    /// Names `tab` as the user typed it; an empty name names it after its pane in use again.
    func rename(_ tab: WindowTab, to name: String) {
        tab.tab.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        app.changed()
    }

    /// Shows a page with Hosts in front: on the iPad, the sidebar's page; on the iPhone, its tab, with a page of
    /// Settings' Connections pushed there.
    func showPage(_ destination: SidebarDestination) {
        page = destination.page
        showsHosts = true
        #if os(iOS)
        showsSwitcher = false
        phoneTab = PhoneTab(destination)
        settingsPath = phoneTab == .settings ? [destination.page] : []
        #endif
    }

    // MARK: Opening and closing

    /// A new tab with a shell on `destination`, in front, opened from the saved host `origin` names — by default the one
    /// `destination` is.
    func open(_ destination: SCDestination, origin: String? = nil) {
        add(WindowTab(shell: session.openHost(destination, origin: origin ?? app.connect.origin(of: destination))))
    }

    /// A new tab attached to a shell kept on a host, taking it over from whoever holds it — or, with `join`, watching it
    /// (DESIGN.md §6.9). It is named after the host it was opened from (KeptTerminal.origin), whichever address
    /// `destination` reaches it by.
    func adopt(_ destination: SCDestination, _ kept: TKKeptTerminal, hostBoot: String, join: Bool = false) {
        let origin = kept.origin.isEmpty ? app.connect.origin(of: destination) : kept.origin
        let handle = session.openHost(destination, adopt: kept.keeperID, hostBoot: hostBoot, join: join, origin: origin)
        handle.savedDirectory = kept.workingDirectory
        add(WindowTab(shell: handle))
    }

    /// The origin of a new shell beside `handle`, on its host: the saved host `handle`'s was opened from, so both are
    /// named alike; nil when it has none.
    private func originBeside(_ handle: TerminalHandle?) -> String? {
        guard let origin = handle?.origin, !origin.isEmpty else { return nil }
        return origin
    }

    /// New Tab on the host of the pane in use; false when there is none (then the window asks where to connect).
    func newTabOnSameHost() -> Bool {
        guard let destination = focused?.destination else { return false }
        open(destination, origin: originBeside(focused))
        return true
    }

    /// A new tab with a local shell in `directory` (nil: home), in front (the Mac).
    func openLocal(directory: String? = nil) {
        add(WindowTab(shell: session.openLocal(directory: directory)))
    }

    /// A new tab attached to a shell kept on this Mac, taking it over from whoever holds it — or, with `join`, watching
    /// it (the Mac).
    func adoptLocal(_ kept: TKKeptTerminal, join: Bool = false) {
        let handle = session.openLocal(adopt: kept.keeperID, join: join)
        handle.savedDirectory = kept.workingDirectory
        add(WindowTab(shell: handle))
    }

    /// New Tab on the Mac: on the host of the pane in use, else a local shell in its folder.
    func newTab() {
        if newTabOnSameHost() { return }
        openLocal(directory: focused.flatMap { $0.directory.isEmpty ? nil : $0.directory })
    }

    /// A tab, in front: one opened, or one the Mac's windows rebuilt from the saved layout.
    func add(_ tab: WindowTab, inFront: Bool = true) {
        tabs.append(tab)
        if inFront {
            selected = tabs.count - 1
            showsHosts = false
        }
        app.changed()
    }

    /// A split can open beside the pane in use: on its host, or on the Mac a local shell beside a local one.
    var canSplit: Bool {
        guard !hostsInFront, let focused else { return false }
        #if os(macOS)
        return true
        #else
        return focused.destination != nil
        #endif
    }

    /// Files can be sent to the host of the pane in use: it is on a host and connected.
    var canSend: Bool {
        guard !hostsInFront, let focused, focused.isRemote else { return false }
        return focused.state == .running
    }

    /// A new shell beside the pane in use: on its host, or (the Mac) a local one in its folder.
    func split(along axis: SplitAxis) {
        guard let tab = currentTab, let focused = tab.focused else { return }
        let new = if let destination = focused.destination {
            session.openHost(destination, origin: originBeside(focused) ?? app.connect.origin(of: destination))
        } else {
            session.openLocal(directory: focused.directory.isEmpty ? nil : focused.directory)
        }
        tab.handles[new.id] = new
        tab.tab.tree = tab.tab.tree.splitting(tab.tab.focus, with: .terminal(new.id), along: axis)
        tab.tab.requestFocus(.terminal(new.id))
        app.changed()
    }

    /// Closes terminal `id`, hanging its shell up.
    func closePane(_ id: UInt64) { close(.terminal(id)) }

    /// Closes a pane: a terminal hangs its shell up, a page lets its forward go; its tab closes with its last shell.
    func close(_ pane: PaneID) {
        guard let index = tabs.firstIndex(where: { $0.tab.tree.contains(pane) }) else { return }
        let tab = tabs[index]
        guard let (rest, neighbour) = tab.tab.without(pane) else {
            closeTab(at: index)
            return
        }
        switch pane {
        case .terminal(let id):
            if let handle = tab.handles[id] { session.close(handle) }
            tab.handles[id] = nil
        case .page(let id):
            if let page = tab.tab.pages[id] { app.pages.close(page) }
            tab.tab.pages[id] = nil
        }
        tab.tab.tree = rest
        if tab.tab.focus == pane { tab.tab.requestFocus(neighbour) }
        app.changed()
    }

    /// A page of `port` beside terminal `handle` of `tab` — on its host, or this Mac — at `path` (DESIGN.md §6.1.1); the
    /// tab's page of that port, when there is one, goes to `path` instead. `focus`: the page takes the keyboard — not
    /// when an agent opens it (§6.1.2), as the user may be typing in its shell meanwhile.
    @discardableResult
    func openPage(port: Int, path: String, beside handle: TerminalHandle, in tab: WindowTab, focus: Bool = true) -> WebPage {
        if let page = tab.tab.page(port: port, hostKey: handle.destination.map(ConnectModel.key) ?? "") {
            page.go(to: path)
            if focus { tab.tab.requestFocus(.page(page.id)) }
            app.changed()
            return page
        }
        let page = app.pages.open(on: handle.destination, port: port, path: path)
        tab.tab.pages[page.id] = page
        tab.tab.tree = tab.tab.tree.splitting(.terminal(handle.id), with: .page(page.id), along: .horizontal)
        if focus { tab.tab.requestFocus(.page(page.id)) }
        app.changed()
        return page
    }

    /// Whether a page of the web can be opened: a tab is in front.
    var canOpenWeb: Bool { !hostsInFront && currentTab != nil }

    /// A page of the web beside the pane in use of the tab in front, at `url`, or blank with its address field ready
    /// (DESIGN.md §6.1.1): the pane is a browser, so on the iPad the shell and the web are used side by side.
    @discardableResult
    func openWeb(_ url: URL? = nil) -> WebPage? {
        guard canOpenWeb, let tab = currentTab else { return nil }
        return openWeb(url, beside: tab.tab.focus, of: tab.focused, in: tab)
    }

    /// A page of the web beside terminal `handle` of `tab`: a link of the web it printed.
    @discardableResult
    func openWeb(_ url: URL, beside handle: TerminalHandle, in tab: WindowTab) -> WebPage {
        openWeb(url, beside: .terminal(handle.id), of: handle, in: tab)
    }

    /// A page of the web beside `pane`, its loopback addresses meaning `shell`'s host.
    private func openWeb(_ url: URL?, beside pane: PaneID, of shell: TerminalHandle?, in tab: WindowTab) -> WebPage {
        let page = app.pages.openWeb(url, near: shell?.destination)
        tab.tab.pages[page.id] = page
        tab.tab.tree = tab.tab.tree.splitting(pane, with: .page(page.id), along: .horizontal)
        tab.tab.requestFocus(.page(page.id))
        app.changed()
        return page
    }

    /// Open Location (Command-L): the address field of the page in use, else a page of the web beside the pane in use.
    func openLocation() {
        guard canOpenWeb, let tab = currentTab else { return }
        if case .page(let id) = tab.tab.focus, let page = tab.tab.pages[id] {
            page.wantsAddress = true
        } else {
            openWeb()
        }
    }

    /// Whether the window holds `page`.
    func holds(_ page: WebPage) -> Bool { tabs.contains { $0.tab.pages[page.id] === page } }

    /// Opens `local` — a port of `page`'s host, at a path — in `page`'s place: a loopback address the page went to
    /// (WebPage.onLocal). The tab's page of that port, when there is one, goes to the path instead.
    func openPort(_ local: LocalPage, inPlaceOf page: WebPage) {
        guard let tab = tabs.first(where: { $0.tab.pages[page.id] === page }) else { return }
        let hostKey = page.destination.map(ConnectModel.key) ?? ""
        if let open = tab.tab.page(port: local.port, hostKey: hostKey), open !== page {
            open.go(to: local.path)
            tab.tab.requestFocus(.page(open.id))
            app.changed()
            return
        }
        let new = app.pages.open(on: page.destination, port: local.port, path: local.path)
        tab.tab.pages[new.id] = new
        tab.tab.tree = tab.tab.tree.replacing(.page(page.id), with: .page(new.id))
        tab.tab.pages[page.id] = nil
        app.pages.close(page)
        tab.tab.requestFocus(.page(new.id))
        app.changed()
    }

    /// The tab holding terminal `id`.
    func tab(holding id: UInt64) -> WindowTab? { tabs.first { $0.handles[id] != nil } }

    /// Closes the pane in use.
    func closePaneInUse() {
        if let focus = currentTab?.tab.focus { close(focus) }
    }

    /// Closes a tab and hangs up its shells.
    func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        for handle in tabs[index].handles.values { session.close(handle) }
        for page in tabs[index].tab.pages.values { app.pages.close(page) }
        tabs.remove(at: index)
        selected = min(selected, max(tabs.count - 1, 0))
        app.changed()
    }

    /// The tabs whose every shell has ended (TerminalHandle.hasEnded): what is left of shells closed on another device,
    /// or of a host that restarted, which nothing brings back by itself.
    var endedTabs: [WindowTab] {
        tabs.filter { !$0.handles.isEmpty && $0.handles.values.allSatisfy(\.hasEnded) }
    }

    /// Closes the tabs whose every shell has ended (Close Ended Tabs).
    func closeEndedTabs() {
        for tab in endedTabs {
            if let index = tabs.firstIndex(where: { $0 === tab }) { closeTab(at: index) }
        }
    }

    /// Hangs up every tab's shells and lets their pages go: the window closed (not the app quitting, which leaves them
    /// to their keepers).
    func closeAll() {
        for tab in tabs {
            for handle in tab.handles.values { session.close(handle) }
            for page in tab.tab.pages.values { app.pages.close(page) }
        }
        tabs.removeAll()
        selected = 0
    }

    /// Lets every tab's shells go to their keepers and its pages go, and empties the window: the system closed the
    /// window for good (an iPad scene), which ends no shell, as quitting the app ends none.
    func leaveAll() {
        for tab in tabs {
            for handle in tab.handles.values { session.leave(handle) }
            for page in tab.tab.pages.values { app.pages.close(page) }
        }
        tabs.removeAll()
        selected = 0
    }

    /// Lets every tab's pages go, its shells left to their keepers: the app quits.
    func leavePages() {
        for tab in tabs {
            for page in tab.tab.pages.values { app.pages.close(page) }
        }
    }

    func selectTab(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        selected = index
        showsHosts = false
        if let handle = focused { app.paneSeen(handle) }
        app.changed()
    }

    /// The tab `step` along the strip, round from its end: the page is the strip's first, then the terminal tabs
    /// (Select Next Tab, Shift-Command-]; Select Previous Tab, Shift-Command-[).
    func selectNextTab(_ step: Int) {
        let count = tabs.count + 1
        let now = hostsInFront ? 0 : selected + 1
        let next = ((now + step) % count + count) % count
        if next == 0 { showsHosts = true } else { selectTab(next - 1) }
    }

    /// Brings the pane's tab to the front and gives it the keyboard.
    func show(_ handle: TerminalHandle) {
        guard let index = tabs.firstIndex(where: { $0.handles[handle.id] === handle }) else { return }
        selected = index
        showsHosts = false
        tabs[index].tab.requestFocus(.terminal(handle.id))
    }

    /// The pane `pane` took the keyboard.
    func paneTookKeyboard(_ pane: PaneID, in tab: WindowTab) {
        if let id = pane.terminal, let handle = tab.handles[id] { app.paneSeen(handle) }
        guard tab.tab.focus != pane else { return }
        tab.tab.focus = pane
        app.changed()
    }

    func resize(_ tab: WindowTab, at path: [Int], to fractions: [Double]) {
        tab.tab.tree = tab.tab.tree.resizing(at: path, to: fractions)
        app.changed()
    }

    /// Whether Equalize Splits has something to do: a tab in front with its panes split.
    var canEqualize: Bool {
        guard !hostsInFront, let tab = currentTab else { return false }
        return tab.tab.tree.hasSplit
    }

    /// Equalize Splits: every split of the tab in front gives its children equal shares, level by level (DESIGN.md
    /// §6.1). Each pane is then drawn at its new size, which goes to its program as a drag's does; the layout is saved
    /// with the tab.
    func equalizeSplits() {
        guard canEqualize, let tab = currentTab else { return }
        let even = tab.tab.tree.equalized
        guard even != tab.tab.tree else { return }
        tab.tab.tree = even
        app.changed()
    }

    // MARK: Panes that ended

    /// Takes a shell back from another device, or connects again to its host.
    func takeBack(_ id: UInt64) {
        replace(id) { old in session.reattach(old, join: false) }
    }

    /// Watches pane `id`'s shell, which another device took over, without taking it back (DESIGN.md §6.9).
    func watch(_ id: UInt64) {
        replace(id) { old in session.reattach(old, join: true) }
    }

    /// Opens a pane again on its host, which restarted: a new shell in its saved folder, with what resumes its coding
    /// agent typed in, run only with Return (sdterm.md §2.3).
    func reopen(_ id: UInt64) {
        replace(id) { old in
            guard let destination = old.destination else { return nil }
            let directory = old.savedDirectory.isEmpty ? old.directory : old.savedDirectory
            let fresh = session.openHost(destination, directory: directory.isEmpty ? nil : directory,
                                         origin: originBeside(old) ?? app.connect.origin(of: destination))
            session.typeAtFirstPrompt(fresh, old.savedResume)
            session.close(old)
            return fresh
        }
    }

    /// Forgets the key trusted for pane `id`'s host, then connects again (the user agreed in WindowView).
    func forgetHostKeyAndReconnect(_ id: UInt64) {
        guard let handle = tabs.lazy.compactMap({ $0.handles[id] }).first, let changed = handle.hostKeyChanged else { return }
        session.forgetHostKey(changed.host)
        takeBack(id)
    }

    private func replace(_ id: UInt64, with make: (TerminalHandle) -> TerminalHandle?) {
        guard let tab = tabs.first(where: { $0.handles[id] != nil }), let old = tab.handles[id],
              let fresh = make(old) else { return }
        tab.handles[id] = nil
        tab.handles[fresh.id] = fresh
        tab.tab.tree = tab.tab.tree.replacing(.terminal(id), with: .terminal(fresh.id))
        if tab.tab.focus == .terminal(id) { tab.tab.requestFocus(.terminal(fresh.id)) }
        app.changed()
    }

    // MARK: Saving

    /// Rebuilds the window from what was saved — each pane on a host attached again to its keeper there — with Hosts in
    /// front of its tabs: the app opens on Hosts, as the Mac does (Kennt, 2026-10-24; the iPad and iPhone opened on the
    /// last tab, 2026-10-25).
    func restore(_ window: SavedWindow) {
        for savedTab in window.tabs {
            var back: [String: PaneID] = [:]
            var handles: [UInt64: TerminalHandle] = [:]
            var pages: [UInt64: WebPage] = [:]
            for pane in savedTab.root.tree?.leaves ?? [] where pane.page == nil {
                guard let handle = session.reopen(pane) else { continue }
                back[pane.keeper] = .terminal(handle.id)
                handles[handle.id] = handle
            }
            // A page comes back only beside a shell that did (DESIGN.md §6.1.1).
            if !handles.isEmpty {
                for saved in (savedTab.root.tree?.leaves ?? []).compactMap(\.page) {
                    let page = app.pages.restore(saved)
                    back[saved.id] = .page(page.id)
                    pages[page.id] = page
                }
            }
            guard let restored = savedTab.restore(back, isShell: { $0.terminal != nil }) else {
                for page in pages.values { app.pages.close(page) }
                continue
            }
            let tab = WindowTab(tree: restored.tree, focus: restored.focus, handles: handles, pages: pages)
            tab.tab.name = restored.name
            tabs.append(tab)
        }
        selected = min(window.selected, max(tabs.count - 1, 0))
        showPage(.hosts)
    }

    /// The window as saved; nil when no pane of it can come back.
    func saved() -> SavedWindow? {
        let saved = tabs.compactMap { tab in SavedTab(tab.tab) { tab.handles[$0] } }
        guard !saved.isEmpty else { return nil }
        return SavedWindow(id: id, tabs: saved, selected: min(selected, saved.count - 1))
    }
}
