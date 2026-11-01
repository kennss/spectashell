//
//  @file        WindowModel.swift
//  @description One window of the app — a Mac window, an iPad or iPhone scene: its tabs, each a tree of panes, the tab
//               in front, the page shown (the sidebar's; on the iPhone its tab bar's, and the page pushed in Settings),
//               and what the window's commands do — a new tab or split on the host of the pane in use (on the Mac,
//               in its folder for a local shell), closing a pane or a tab, taking a shell back, reconnecting,
//               reopening after a host restarted (Docs/design/05-WINDOWS.md §1, 04-APP.md §4).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-02
//
//  The Mac and the iPad share it (Kennt, 2026-10-25: the Mac's tabs as the iPad's, in a strip of the app's own): a
//  split goes beside the pane in use and opens on its host, over the same connection, or for a local shell on the Mac
//  in its folder; the pane that closes gives the keyboard to the one before it; a tab closes with its last pane; a
//  shell that exits with 0 closes its pane. What it needs of the app is `WindowServices`: the iPad's AppModel, the
//  Mac's MacWindows.
//
//  A pane may be a page beside a shell (05-WINDOWS.md §2): a link to a loopback address in a pane's output opens it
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
    /// The pages beside shells (05-WINDOWS.md §2).
    var pages: WebPages { get }
    /// The user looked at a pane (Attention).
    func paneSeen(_ handle: TerminalHandle)
    /// Something the saved layout holds changed.
    func changed()
    /// The app's open window of `id`, where a pane or desk dragged from it is taken (05-WINDOWS.md §1); nil when none
    /// is open.
    func openWindow(_ id: String) -> WindowModel?
}

extension WindowServices {
    func openWindow(_ id: String) -> WindowModel? { nil }
}

/// One tab of a window: its panes and their terminals.
@MainActor @Observable
final class WindowTab: Identifiable {
    let id = UUID()
    let tab: TabModel
    var handles: [UInt64: TerminalHandle]

    init(tree: PaneTree<PaneID>, focus: PaneID, handles: [UInt64: TerminalHandle], pages: [UInt64: WebPage] = [:],
         stacks: [PaneID: [PaneID]] = [:]) {
        tab = TabModel(tree: tree, focus: focus, pages: pages, stacks: stacks)
        self.handles = handles
    }

    /// The shell a desk is named after (2026-10-29): its first in reading order, so its name stays as the pane in use
    /// moves; nil when it holds none.
    var anchor: TerminalHandle? { tab.terminals.first.flatMap { handles[$0] } }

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
    /// The room a desk of this window has, which a desk merged into another is fitted to (DeskRoom): the iPad's window
    /// sets it as its size or text changes; nil on the Mac, whose splits keep no minimum, and on the iPhone, which shows
    /// a desk's panes one at a time.
    @ObservationIgnored var deskRoom: DeskRoom?
    /// Whether the window shows a desk's panes one at a time (the iPhone's layout; the iPad's window sets it): no pane
    /// is zoomed there, as each is shown whole already.
    var showsPanesOneAtATime = false
    /// Raised when a desk was merged into the desk in front, which then wants the iPad's sidebar out of its way, as a
    /// desk of several panes brought to the front does.
    private(set) var deskRearranged = 0
    /// The sidebar's page that tab shows: Hosts (Running is its section), or Snippets. Another page starts with an empty
    /// search: what was typed to find a host is no folder's filter (2026-10-27: SFTP listed none of a host's files on
    /// the Mac, filtered by the address typed in Hosts).
    var page = SidebarDestination.hosts {
        didSet { if page != oldValue { search = "" } }
    }
    /// The page's search: the Hosts, Snippets, SFTP, Known Hosts, History and Help pages' field.
    var search = ""
    /// Where the Help page is (04-APP.md §7): kept with the window, so it is where it was left.
    let help = HelpNavigation()
    /// The find bar's state, the window's: one search over its tabs' terminals, so All Tabs finds in every tab, as
    /// SiliconDesk's window-wide group did (SDTERM-2.md §9.3). Until 2026-10-29 each tab kept its own, and All Tabs
    /// searched that tab's panes only.
    @ObservationIgnored let find = TerminalFind()
    /// The terminal's right-hand panel is open (the iPad in landscape, the Mac), and its segment.
    var panelOpen = false
    var panelSegment = SidePanelSegment.snippets
    /// The window's file manager (the SFTP page, 03-FILES.md §2): one pane or two (03-FILES.md §2.1).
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
    /// A desk is in front, for the commands that change it (split, close, rename): with Hosts in front they would
    /// change the desk hidden behind it. The Mac's menu asked this of each command; the iPad's did not (2026-11-02).
    var deskInFront: Bool { !hostsInFront && currentTab != nil }
    @ObservationIgnored private unowned let app: WindowServices

    init(id: String, services: WindowServices) {
        self.id = id
        self.app = services
        filesPanes = FilesPanes(session: services.session)
        // Every tab's terminals, in the strip's order, each tab's in its panes' order.
        find.terminals = { [weak self] in
            guard let self else { return [] }
            return tabs.flatMap { tab in tab.tab.terminals.compactMap { tab.handles[$0]?.model } }
        }
        // A match in another tab shows that tab, its pane in use, as picking it would.
        find.showTerminal = { [weak self] id in
            guard let self, let index = tabs.firstIndex(where: { $0.handles[id.rawValue] != nil }) else { return }
            if index != selected || showsHosts { selectTab(index) }
            tabs[index].tab.requestFocus(.terminal(id.rawValue))
        }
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
            return tab.tab.title(focused: tab.anchor, hostName: hostName(of: tab.anchor))
        }
        return titles[index]
    }

    /// Every tab's title, those on a host shared by several made unique (TabModel.titles).
    var titles: [String] {
        TabModel.titles(tabs.map { ($0.tab, $0.anchor, hostName(of: $0.anchor)) })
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
        TabModel.automaticTitle(tab?.anchor, hostName: hostName(of: tab?.anchor))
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
    /// (07-TEAMS.md §1). It is named after the host it was opened from (KeptTerminal.origin), whichever address
    /// `destination` reaches it by.
    func adopt(_ destination: SCDestination, _ kept: TKKeptTerminal, hostBoot: String, join: Bool = false) {
        add(WindowTab(shell: adopted(destination, kept, hostBoot: hostBoot, join: join)))
    }

    /// A terminal attached to a shell kept on a host, as `adopt` opens one, for a tab of the caller's.
    func adopted(_ destination: SCDestination, _ kept: TKKeptTerminal, hostBoot: String,
                 join: Bool = false) -> TerminalHandle {
        let origin = kept.origin.isEmpty ? app.connect.origin(of: destination) : kept.origin
        let handle = session.openHost(destination, adopt: kept.keeperID, hostBoot: hostBoot, join: join, origin: origin)
        handle.savedDirectory = kept.workingDirectory
        return handle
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

    /// Opens `host`, a console (02-CONNECTIONS.md §6), in a new tab: in the keeper of the machine it runs on, or,
    /// telnet on an iPad or iPhone with no host to go through, connected by the app. Returns why it could not, if it
    /// could not.
    @discardableResult
    func openConsole(_ host: SavedHost) -> String? {
        guard let console = ConnectModel.console(host) else { return ConnectModel.ConsoleProblem.notAConsole.sentence }
        #if os(macOS)
        let isMac = true
        #else
        let isMac = false
        #endif
        let origin = host.id.uuidString
        switch app.connect.consoleRoute(host, thisMachine: session.thisMachine, isMac: isMac) {
        case .failure(let problem):
            return problem.sentence
        case .success(.thisMac):
            add(WindowTab(shell: session.openLocal(argv: console.argv, origin: origin)))
        case .success(.host(let destination)):
            add(WindowTab(shell: session.openHost(destination, origin: origin, argv: console.argv)))
        case .success(.direct(let target)):
            add(WindowTab(shell: session.openTelnet(target, origin: origin)))
        }
        return nil
    }

    /// The serial console of the pane in use, running: what Release Port, Reopen Port and Send Break act on.
    var serialConsoleInUse: TerminalHandle? {
        guard !hostsInFront, let focused, focused.state == .running, focused.console?.kind == .serial else { return nil }
        return focused
    }

    /// A new tab with a local shell in `directory` (nil: home), in front (the Mac).
    func openLocal(directory: String? = nil) {
        add(WindowTab(shell: session.openLocal(directory: directory)))
    }

    /// A new tab attached to a shell kept on this Mac, taking it over from whoever holds it — or, with `join`, watching
    /// it (the Mac).
    func adoptLocal(_ kept: TKKeptTerminal, join: Bool = false) {
        add(WindowTab(shell: adoptedLocal(kept, join: join)))
    }

    /// A terminal attached to a shell kept on this Mac, as `adoptLocal` opens one, for a tab of the caller's.
    func adoptedLocal(_ kept: TKKeptTerminal, join: Bool = false) -> TerminalHandle {
        let handle = session.openLocal(adopt: kept.keeperID, join: join)
        handle.savedDirectory = kept.workingDirectory
        return handle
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

    // MARK: Tabs inside panes (2026-10-29)

    /// A new shell as a tab of the pane in use (New Tab): on the host of its shell — the one in use, or the one last in
    /// use while a page is — or (the Mac) a local one in its folder.
    func newTabInPane() {
        guard !hostsInFront, let tab = currentTab, let shell = tab.focused else { return }
        let new = newShell(beside: shell)
        tab.handles[new.id] = new
        tab.tab.addTab(.terminal(new.id), to: tab.tab.focus)
        app.changed()
    }

    /// A new shell where `shell` is: on its host, or (the Mac) a local one in its folder.
    private func newShell(beside shell: TerminalHandle) -> TerminalHandle {
        if let destination = shell.destination {
            return session.openHost(destination, origin: originBeside(shell) ?? app.connect.origin(of: destination))
        }
        return session.openLocal(directory: shell.directory.isEmpty ? nil : shell.directory)
    }

    /// Shows the tab after (1) or before (-1) the one shown in the pane in use (Select Next Tab, Control-Tab).
    func showNeighbourTab(_ by: Int) {
        guard !hostsInFront, let tab = currentTab else { return }
        tab.tab.showNeighbourTab(by)
        app.changed()
    }

    /// Shows tab `pane` of its pane in `tab`, with the keyboard.
    func showTab(_ pane: PaneID, in tab: WindowTab) {
        tab.tab.showTab(pane)
        app.changed()
    }

    /// Names tab `pane` of `tab`; an empty name gives it back its automatic one (`tabTitle`).
    func renameTab(_ pane: PaneID, in tab: WindowTab, to name: String) {
        let name = name.trimmingCharacters(in: .whitespaces)
        tab.tab.tabNames[pane] = name.isEmpty ? nil : name
        app.changed()
    }

    /// A tab's name in its pane (Kennt, 2026-10-29): the user's; else a console by its port or server, a shell by the
    /// program in front, at its prompt by its folder's name; a page by its title, else its address. The host is said
    /// first only where the pane's tabs are on more than one: within one host it says nothing the others do not.
    func tabTitle(_ pane: PaneID, in tab: WindowTab) -> String {
        if let name = tab.tab.tabNames[pane] { return name }
        switch pane {
        case .page(let id):
            guard let page = tab.tab.pages[id] else { return "Page" }
            return page.title.isEmpty ? page.addressText : page.title
        case .terminal(let id):
            guard let handle = tab.handles[id] else { return "Shell" }
            let program = handle.info.program
            let folder = (handle.info.directory.isEmpty ? handle.directory : handle.info.directory)
            var title = if handle.console != nil, !handle.title.isEmpty {
                handle.title
            } else if !program.isEmpty && !RunningShells.isShell(program) {
                program
            } else {
                (handle.tilde(folder) as NSString).lastPathComponent
            }
            if title.isEmpty { title = handle.title.isEmpty ? "shell" : handle.title }
            let hosts = Set(tab.tab.tabs(of: tab.tab.shown(of: pane) ?? pane).compactMap { $0.terminal }
                .compactMap { tab.handles[$0].map { hostName(of: $0) } })
            return hosts.count > 1 ? "\(hostName(of: handle)) · \(title)" : title
        }
    }

    /// A new shell beside the pane in use: on its host, or (the Mac) a local one in its folder.
    func split(along axis: SplitAxis) {
        guard deskInFront, let tab = currentTab, let focused = tab.focused else { return }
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

    /// Closes terminal `id`, as Close does.
    func closePane(_ id: UInt64) { close(.terminal(id)) }

    /// Closes terminal `id` and ends its shell, wherever it was started (End Shell, 05-WINDOWS.md §1).
    func endShell(_ id: UInt64) { close(.terminal(id), ending: true) }

    /// Whether End Shell is offered for `handle`: Close would leave its shell running, as another device started it,
    /// and this device holds it — a watcher's hangup only leaves (KEEPER.md §2.1), and an ended shell has nothing to end.
    static func offersEnd(_ handle: TerminalHandle?) -> Bool {
        guard let handle else { return false }
        return !handle.startedHere && !handle.joined && !handle.hasEnded
    }

    /// The shell of the pane in use, when End Shell is offered for it (offersEnd).
    var shellToEndInUse: TerminalHandle? {
        guard !hostsInFront, let tab = currentTab, let id = tab.tab.focus.terminal, let handle = tab.handles[id],
              Self.offersEnd(handle) else { return nil }
        return handle
    }

    /// End Shell for the pane in use.
    func endShellInUse() {
        if let handle = shellToEndInUse { endShell(handle.id) }
    }

    /// Whether desk `tab` holds a shell End Shell is offered for: its menu then ends them all (End Shells).
    func offersEnd(_ tab: WindowTab) -> Bool { tab.handles.values.contains { Self.offersEnd($0) } }

    /// Closes desk `tab`, ending every shell of it (End Shells).
    func endShells(of tab: WindowTab) {
        if let index = tabs.firstIndex(where: { $0 === tab }) { closeTab(at: index, ending: true) }
    }

    /// Closes a pane, or a tab of a pane of several (2026-10-29): a terminal ends its shell when this device started it,
    /// else leaves it to its keeper (TerminalSession.dismiss) — `ending`, it ends it either way; a page lets its forward
    /// go; the pane shows its next tab, or leaves the tree; the desk closes with its last shell.
    func close(_ pane: PaneID, ending: Bool = false) {
        guard let index = tabs.firstIndex(where: { $0.tab.panes.contains(pane) }) else { return }
        let tab = tabs[index]
        guard tab.tab.panes.contains(where: { $0 != pane && $0.terminal != nil }) else {
            closeTab(at: index, ending: ending)
            return
        }
        switch tab.tab.removeTab(pane) {
        case .behind, .replacedBy:
            break
        case .notATab:
            guard let (rest, neighbour) = tab.tab.without(pane) else {
                closeTab(at: index, ending: ending)
                return
            }
            tab.tab.tree = rest
            if tab.tab.focus == pane { tab.tab.requestFocus(neighbour) }
        }
        switch pane {
        case .terminal(let id):
            if let handle = tab.handles[id] { ending ? session.close(handle) : session.dismiss(handle) }
            tab.handles[id] = nil
        case .page(let id):
            if let page = tab.tab.pages[id] { app.pages.close(page) }
            tab.tab.pages[id] = nil
        }
        app.changed()
    }

    /// A page of `port` beside terminal `handle` of `tab` — on its host, or this Mac — at `path` (05-WINDOWS.md §2);
    /// the tab's page of that port, when there is one, goes to `path` instead. `focus`: the page takes the keyboard —
    /// not when an agent opens it (05-WINDOWS.md §3), as the user may be typing in its shell meanwhile.
    @discardableResult
    func openPage(port: Int, path: String, beside handle: TerminalHandle, in tab: WindowTab, focus: Bool = true,
                  asTab: Bool = false) -> WebPage {
        if let page = tab.tab.page(port: port, hostKey: handle.destination.map(ConnectModel.key) ?? "") {
            page.go(to: path)
            if focus { tab.tab.showTab(.page(page.id)) }
            app.changed()
            return page
        }
        let page = app.pages.open(on: handle.destination, port: port, path: path)
        tab.tab.pages[page.id] = page
        place(.page(page.id), beside: .terminal(handle.id), in: tab, focus: focus, asTab: asTab)
        app.changed()
        return page
    }

    /// Puts a new page beside `pane`: on the iPad and iPhone a tab of `pane`'s own pane, so the shell and its page take
    /// the whole width in turn (Kennt, 2026-10-29); on the Mac, wide enough for both, a pane beside it. With `focus`,
    /// the page takes the keyboard.
    /// `asTab`: a tab of `pane`'s pane on the Mac too — asked for from that pane's own bar.
    private func place(_ page: PaneID, beside pane: PaneID, in tab: WindowTab, focus: Bool, asTab: Bool = false) {
        guard let shown = tab.tab.shown(of: pane) else { return }
        #if os(macOS)
        if !asTab {
            tab.tab.tree = tab.tab.tree.splitting(shown, with: page, along: .horizontal)
            if focus { tab.tab.requestFocus(page) }
            return
        }
        #endif
        let previous = tab.tab.focus
        tab.tab.addTab(page, to: shown)
        if !focus { tab.tab.showTab(shown == previous ? shown : previous) }
    }

    /// A blank page of the web as a tab of the pane showing `shown` in `tab`, its address field ready: the pane bar's
    /// globe (2026-10-29).
    @discardableResult
    func openWebTab(in tab: WindowTab, pane shown: PaneID) -> WebPage {
        let shell = tab.tab.tabs(of: shown).compactMap(\.terminal).compactMap { tab.handles[$0] }.first ?? tab.focused
        let page = app.pages.openWeb(nil, near: shell?.destination)
        tab.tab.pages[page.id] = page
        place(.page(page.id), beside: shown, in: tab, focus: true, asTab: true)
        app.changed()
        return page
    }

    /// Makes the pane showing `shown` the pane in use, as a click in it does: what its bar's buttons act on.
    func usePane(_ shown: PaneID, in tab: WindowTab) {
        if tab.tab.focus != shown { tab.tab.requestFocus(shown) }
    }

    /// Whether a page of the web can be opened: a tab is in front.
    var canOpenWeb: Bool { !hostsInFront && currentTab != nil }

    /// A page of the web beside the pane in use of the tab in front, at `url`, or blank with its address field ready
    /// (05-WINDOWS.md §2): the pane is a browser, so on the iPad the shell and the web are used side by side.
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
        place(.page(page.id), beside: pane, in: tab, focus: true)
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
            tab.tab.showTab(.page(open.id))
            app.changed()
            return
        }
        let new = app.pages.open(on: page.destination, port: local.port, path: local.path)
        tab.tab.pages[new.id] = new
        tab.tab.replacePane(.page(page.id), with: .page(new.id))
        tab.tab.pages[page.id] = nil
        app.pages.close(page)
        tab.tab.showTab(.page(new.id))
        app.changed()
    }

    /// The tab holding terminal `id`.
    func tab(holding id: UInt64) -> WindowTab? { tabs.first { $0.handles[id] != nil } }

    /// Closes the pane in use; nothing with Hosts in front.
    func closePaneInUse() {
        guard deskInFront, let focus = currentTab?.tab.focus else { return }
        close(focus)
    }

    /// Closes a tab: its shells end when this device started them, else are left to their keepers
    /// (TerminalSession.dismiss); `ending`, they end either way.
    func closeTab(at index: Int, ending: Bool = false) {
        guard tabs.indices.contains(index) else { return }
        for handle in tabs[index].handles.values { ending ? session.close(handle) : session.dismiss(handle) }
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

    /// Closes every tab's shells as Close does (TerminalSession.dismiss) and lets their pages go: the window closed (not
    /// the app quitting, which leaves them all to their keepers).
    func closeAll() {
        for tab in tabs {
            for handle in tab.handles.values { session.dismiss(handle) }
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

    /// Whether Zoom Pane has something to do: a desk in front with several panes.
    var canZoom: Bool {
        guard !hostsInFront, !showsPanesOneAtATime, let tab = currentTab else { return false }
        return tab.tab.canZoom
    }

    /// Whether the desk in front has a pane zoomed (Zoom Pane's title says Show All Panes then).
    var isZoomed: Bool {
        guard !hostsInFront, let tab = currentTab else { return false }
        return tab.tab.isZoomed
    }

    /// Zoom Pane (05-WINDOWS.md §1): the pane in use of the desk in front drawn alone, or the desk's panes again.
    /// Only the drawing changes; the desk is not changed, nor saved.
    func toggleZoom() {
        guard canZoom, let tab = currentTab else { return }
        tab.tab.toggleZoom()
    }

    /// Whether Equalize Splits has something to do: a tab in front with its panes split.
    var canEqualize: Bool {
        guard !hostsInFront, let tab = currentTab else { return false }
        return tab.tab.tree.hasSplit
    }

    /// Equalize Splits: every split of the tab in front gives its children equal shares, level by level (05-WINDOWS.md
    /// §1). Each pane is then drawn at its new size, which goes to its program as a drag's does; the layout is saved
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

    /// Watches pane `id`'s shell, which another device took over, without taking it back (07-TEAMS.md §1).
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
        let wasFocus = tab.tab.focus == .terminal(id)
        tab.tab.replacePane(.terminal(id), with: .terminal(fresh.id))
        if wasFocus { tab.tab.requestFocus(.terminal(fresh.id)) }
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
            let members = savedTab.root.tree?.leaves.flatMap(\.members) ?? []
            for pane in members where pane.page == nil {
                guard let handle = session.reopen(pane) else { continue }
                back[pane.keeper] = .terminal(handle.id)
                handles[handle.id] = handle
            }
            // A page comes back only beside a shell that did (05-WINDOWS.md §2).
            if !handles.isEmpty {
                for saved in members.compactMap(\.page) {
                    let page = app.pages.restore(saved)
                    back[saved.id] = .page(page.id)
                    pages[page.id] = page
                }
            }
            guard let restored = savedTab.restore(back, isShell: { $0.terminal != nil }) else {
                for page in pages.values { app.pages.close(page) }
                continue
            }
            let tab = WindowTab(tree: restored.tree, focus: restored.focus, handles: handles, pages: pages,
                                stacks: restored.stacks)
            tab.tab.name = restored.name
            for member in members where !member.tabName.isEmpty { if let pane = back[member.name] { tab.tab.tabNames[pane] = member.tabName } }
            tabs.append(tab)
        }
        selected = min(window.selected, max(tabs.count - 1, 0))
        showPage(.hosts)
    }

    // MARK: Moving panes and desks

    /// The app's open window of `id`: this one, or another a drag came from.
    func window(_ id: String) -> WindowModel? { id == self.id ? self : app.openWindow(id) }

    /// Moves `pane` of desk `source`, in window `origin` (this one or another), to `place` in this window's desk
    /// `target`, alive (05-WINDOWS.md §1): it takes the keyboard there, and its desk comes to the front. A desk it leaves
    /// with no shell closes, its pages with it; a desk it leaves empty goes. Dropped where it already is, nothing moves.
    func movePane(_ pane: PaneID, from source: WindowTab, of origin: WindowModel, to target: WindowTab,
                  at place: PanePlace) {
        guard origin.tabs.contains(where: { $0 === source }), tabs.contains(where: { $0 === target }),
              source.tab.panes.contains(pane) else { return }
        let (shown, before): (PaneID, PaneID?) = switch place {
        case .tab(let of, let before): (of, before)
        case .beside(let of, _): (of, nil)
        }
        if before == pane { return }
        // The place by a pane that stays where it is when `pane` is lifted: another tab of the pane it names.
        guard let anchor = target.tab.tabs(of: shown).first(where: { $0 != pane }) else { return }
        let lifted: TabModel.Lifted
        if let taken = source.tab.lift(pane) {
            lifted = taken
        } else if source !== target {
            // Its desk's only pane: the desk goes, nothing in it closing.
            lifted = TabModel.Lifted(name: source.tab.tabNames[pane])
            origin.release(source)
        } else {
            return
        }
        if source !== target { carry(pane, from: source, to: target) }
        guard let shownNow = target.tab.shown(of: anchor) else { return }
        let resolved: PanePlace = switch place {
        case .tab: .tab(of: shownNow, before: before)
        case .beside(_, let edge): .beside(shownNow, edge)
        }
        target.tab.put(pane, at: resolved, name: lifted.name)
        if source !== target, let index = origin.tabs.firstIndex(where: { $0 === source }),
           !source.tab.panes.contains(where: { $0.terminal != nil }) {
            origin.closeTab(at: index)
        }
        bringForward(target)
        if origin !== self { origin.app.changed() }
    }

    /// Moves `pane` of desk `tab` into a desk of its own just after it, alive: the pane bar's Move to New Desk
    /// (05-WINDOWS.md §1, Kennt 2026-10-30), when the desk holds another pane.
    func moveToNewDesk(_ pane: PaneID, of tab: WindowTab) {
        guard tab.tab.panes.count > 1, let index = tabs.firstIndex(where: { $0 === tab }) else { return }
        movePaneToNewDesk(pane, from: tab, of: self, before: tabs.indices.contains(index + 1) ? tabs[index + 1] : nil)
    }

    /// The desks of this window `desk` can be merged into (Merge Into): the others, those whose first shell is on the
    /// same host as `desk`'s first first, else in the strip's order.
    func mergeTargets(for desk: WindowTab) -> [WindowTab] {
        let host = Self.hostKey(desk.anchor)
        let others = tabs.filter { $0 !== desk && $0.anchor != nil }
        return others.filter { Self.hostKey($0.anchor) == host } + others.filter { Self.hostKey($0.anchor) != host }
    }

    /// The host a shell is on, to tell desks of one host from others: its destination's key, or this device's.
    private static func hostKey(_ handle: TerminalHandle?) -> String {
        handle?.destination.map(ConnectModel.key) ?? ""
    }

    /// Merges desk `desk` into desk `target` of this window, alive (Merge Into, 05-WINDOWS.md §1, Kennt 2026-10-30): its
    /// panes go beside `target`'s on the right, each column keeping its width (RestoredTab.merging), then fitted to the
    /// window's room (deskRoom) — the panes that do not fit becoming tabs of their neighbours; its pane in use takes
    /// the keyboard, and `target` comes to the front. Nothing is hung up.
    func merge(_ desk: WindowTab, into target: WindowTab) {
        guard desk !== target, tabs.contains(where: { $0 === desk }), tabs.contains(where: { $0 === target }) else {
            return
        }
        let into = RestoredTab(tree: target.tab.tree, focus: target.tab.focus, stacks: target.tab.stacks,
                               name: target.tab.name)
        let other = RestoredTab(tree: desk.tab.tree, focus: desk.tab.focus, stacks: desk.tab.stacks, name: "")
        let merged = into.merging(other).fitted(in: deskRoom.map { ($0.width, $0.height, $0.minimum) })
        target.handles.merge(desk.handles) { mine, _ in mine }
        target.tab.pages.merge(desk.tab.pages) { mine, _ in mine }
        target.tab.tabNames.merge(desk.tab.tabNames) { mine, _ in mine }
        target.tab.tree = merged.tree
        target.tab.stacks = merged.stacks
        release(desk)
        target.tab.requestFocus(merged.focus)
        bringForward(target)
        deskRearranged += 1
    }

    /// Moves `pane` of desk `source`, in window `origin`, into a desk of its own before this window's desk `before`, or
    /// at the end of its strip; its desk's only pane moves with its desk.
    func movePaneToNewDesk(_ pane: PaneID, from source: WindowTab, of origin: WindowModel, before: WindowTab? = nil) {
        guard origin.tabs.contains(where: { $0 === source }), source.tab.panes.contains(pane) else { return }
        guard let lifted = source.tab.lift(pane) else {
            moveDesk(source, of: origin, before: before)
            return
        }
        let tab = WindowTab(tree: .leaf(pane), focus: pane, handles: [:])
        carry(pane, from: source, to: tab)
        if let name = lifted.name { tab.tab.tabNames[pane] = name }
        tabs.insert(tab, at: before.flatMap { b in tabs.firstIndex { $0 === b } } ?? tabs.count)
        if let index = origin.tabs.firstIndex(where: { $0 === source }),
           !source.tab.panes.contains(where: { $0.terminal != nil }) {
            origin.closeTab(at: index)
        }
        bringForward(tab)
        if origin !== self { origin.app.changed() }
    }

    // MARK: Moving a pane whole

    /// Moves the pane showing `shown` in desk `source` of window `origin` — all its tabs, in their order, the one it
    /// shows still shown — to `place` in desk `target` here: beside a pane, or as tabs of one (before tab `before`,
    /// else last). Each tab moves as a dragged tab does (`movePane`), alive. Nothing when it is dropped on itself.
    func movePaneWhole(_ shown: PaneID, from source: WindowTab, of origin: WindowModel, to target: WindowTab,
                       at place: PanePlace) {
        guard origin.tabs.contains(where: { $0 === source }), tabs.contains(where: { $0 === target }),
              source.tab.tree.contains(shown) else { return }
        let members = source.tab.tabs(of: shown)
        let (anchor, before): (PaneID, PaneID?) = switch place {
        case .tab(let of, let before): (of, before)
        case .beside(let of, _): (of, nil)
        }
        if source === target, members.contains(anchor) { return }
        guard let first = members.first else { return }
        movePane(first, from: source, of: origin, to: target, at: place)
        for member in members.dropFirst() {
            // Where the first went, now: the rest join it as its tabs, in order.
            guard let now = target.tab.shown(of: first) else { return }
            let next: PanePlace = if case .tab = place { .tab(of: now, before: before) } else { .tab(of: now, before: nil) }
            movePane(member, from: source, of: origin, to: target, at: next)
        }
        target.tab.showTab(shown)
    }

    /// Moves the pane showing `shown` in desk `source` of window `origin`, all its tabs, into a desk of its own at the
    /// end of this window's strip; the desk's only pane moves with its desk.
    func movePaneWholeToNewDesk(_ shown: PaneID, from source: WindowTab, of origin: WindowModel) {
        guard origin.tabs.contains(where: { $0 === source }), source.tab.tree.contains(shown) else { return }
        if source.tab.tree.leaves.count == 1 {
            moveDesk(source, of: origin, before: nil)
            return
        }
        let members = source.tab.tabs(of: shown)
        guard let first = members.first else { return }
        movePaneToNewDesk(first, from: source, of: origin)
        guard let desk = tabs.first(where: { $0.tab.panes.contains(first) }) else { return }
        for member in members.dropFirst() {
            guard let now = desk.tab.shown(of: first) else { return }
            movePane(member, from: source, of: origin, to: desk, at: .tab(of: now, before: nil))
        }
        desk.tab.showTab(shown)
    }

    /// Puts the panes showing `a` and `b` of desk `tab` in each other's places, each with its tabs (Kennt, 2026-10-30:
    /// "sometimes I want a new pane, sometimes only to move one"). The pane in use stays in use.
    func swapPanes(_ a: PaneID, _ b: PaneID, in tab: WindowTab) {
        guard tabs.contains(where: { $0 === tab }) else { return }
        tab.tab.swap(a, b)
        tab.tab.requestFocus(tab.tab.focus)
        app.changed()
    }

    /// The pane in use of the desk in front swapped with the pane before it (-1) or after it (1) in reading order:
    /// left and right in a desk split side by side.
    func swapPaneInUse(_ by: Int) {
        guard !hostsInFront, let tab = currentTab, let shown = tab.tab.shown(of: tab.tab.focus),
              let other = tab.tab.paneBeside(shown, by: by) else { return }
        swapPanes(shown, other, in: tab)
    }

    /// Whether the pane in use has a pane before it (-1) or after it (1) to swap with.
    func canSwapPaneInUse(_ by: Int) -> Bool {
        guard !hostsInFront, let tab = currentTab, let shown = tab.tab.shown(of: tab.tab.focus) else { return false }
        return tab.tab.paneBeside(shown, by: by) != nil
    }

    /// Moves desk `desk` of window `origin` (this one or another) before this window's desk `before`, or last.
    func moveDesk(_ desk: WindowTab, of origin: WindowModel, before: WindowTab?) {
        guard desk !== before, origin.tabs.contains(where: { $0 === desk }) else { return }
        origin.release(desk)
        tabs.insert(desk, at: before.flatMap { b in tabs.firstIndex { $0 === b } } ?? tabs.count)
        bringForward(desk)
        if origin !== self { origin.app.changed() }
    }

    /// Takes `desk` out of the strip with nothing in it closing, the desk in front kept in front.
    private func release(_ desk: WindowTab) {
        let front = currentTab
        tabs.removeAll { $0 === desk }
        selected = front.flatMap { f in tabs.firstIndex { $0 === f } } ?? min(selected, max(tabs.count - 1, 0))
        app.changed()
    }

    /// Moves what `pane` is — its terminal's handle, or its page — from desk `source` to desk `target`.
    private func carry(_ pane: PaneID, from source: WindowTab, to target: WindowTab) {
        switch pane {
        case .terminal(let id):
            target.handles[id] = source.handles.removeValue(forKey: id)
        case .page(let id):
            target.tab.pages[id] = source.tab.pages.removeValue(forKey: id)
        }
    }

    /// Shows `desk` in front, its pane in use with the keyboard.
    private func bringForward(_ desk: WindowTab) {
        if let index = tabs.firstIndex(where: { $0 === desk }) { selectTab(index) }
    }

    /// The window as saved; nil when no pane of it can come back.
    func saved() -> SavedWindow? {
        let saved = tabs.compactMap { tab in SavedTab(tab.tab) { tab.handles[$0] } }
        guard !saved.isEmpty else { return nil }
        return SavedWindow(id: id, tabs: saved, selected: min(selected, saved.count - 1))
    }
}
