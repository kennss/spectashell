//
//  @file        WindowModel.swift
//  @description One iPad or iPhone window (a scene): its tabs, each a tree of panes, the tab in front, the page shown
//               (the sidebar's on the iPad; on the iPhone its tab bar's, and the page pushed in Settings), and what the
//               window's commands do — a new tab or split on the host of the pane in use, closing a pane or a tab,
//               taking a shell back, reconnecting, reopening after a host restarted (Docs/DESIGN.md §6.1, §6.4).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
//
//  The rules are the Mac's (TerminalWindowController), on a window of the app's own since iPadOS has no window tabs: a
//  split goes beside the pane in use and opens on its host, over the same connection; the pane that closes gives the
//  keyboard to the one before it; a tab closes with its last pane; a shell that exits with 0 closes its pane.
//
//  The iPad has no local shells: every pane is on a host. A tab with no pane yet does not exist — New Tab with no pane
//  in use asks where to connect (WindowView).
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

/// One tab of a window: its panes, their terminals, and its find bar's state.
@MainActor @Observable
final class WindowTab: Identifiable {
    let id = UUID()
    let tab: TabModel
    var handles: [UInt64: TerminalHandle]
    @ObservationIgnored let find = TerminalFind()

    init(tree: PaneTree<UInt64>, focus: UInt64, handles: [UInt64: TerminalHandle]) {
        tab = TabModel(tree: tree, focus: focus)
        self.handles = handles
        find.terminals = { [weak self] in
            guard let self else { return [] }
            return self.tab.tree.leaves.compactMap { self.handles[$0]?.model }
        }
        find.showTerminal = { [weak self] id in self?.tab.requestFocus(id.rawValue) }
    }

    var focused: TerminalHandle? { handles[tab.focus] }
}

@MainActor @Observable
final class WindowModel {
    let id: String
    private(set) var tabs: [WindowTab] = []
    var selected = 0
    /// The Hosts tab is in front (design round 2: the iPad's first tab, always there); with no tab open it always is.
    var showsHosts = false
    /// The sidebar's page that tab shows: Hosts (Running is its section), or Snippets.
    var page = SidebarDestination.hosts
    /// The terminal's right-hand panel is open (landscape), and its segment.
    var panelOpen = false
    var panelSegment = SidePanelSegment.snippets
    /// The iPhone's tab bar: its tab in front, the pages pushed in its Settings tab, and the tab switcher.
    var phoneTab = PhoneTab.hosts
    /// The window's file manager (the SFTP page, DESIGN.md §5.6): one pane or two (§5.6.1).
    let filesPanes: FilesPanes
    /// The pane in focus, which the sidebar's places and Open Folder in SFTP act on.
    var files: FilesModel { filesPanes.focused }
    var settingsPath: [SidebarDestination] = []
    var showsSwitcher = false

    /// Whether the window shows Hosts rather than a terminal tab.
    var hostsInFront: Bool { showsHosts || tabs.isEmpty }
    @ObservationIgnored private unowned let app: AppModel

    init(id: String, app: AppModel) {
        self.id = id
        self.app = app
        filesPanes = FilesPanes(session: app.session)
    }

    /// Opens the SFTP page on a pane's host, in the pane's folder (the ⋯ menu's Open Folder in SFTP).
    func openFolder(of handle: TerminalHandle) {
        guard let destination = handle.destination else { return }
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        files.open(destination, hostName: hostName(of: handle), hostID: app.connect.savedHost(destination)?.id,
                   path: folder.isEmpty ? "~" : folder)
        showPage(.files)
    }

    var session: TerminalSession { app.session }

    var currentTab: WindowTab? { tabs.indices.contains(selected) ? tabs[selected] : nil }

    /// The pane in use of the tab in front.
    var focused: TerminalHandle? { currentTab?.focused }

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

    /// The host of a pane as the user names it: a saved host's name, else as it was connected to.
    func hostName(of handle: TerminalHandle?) -> String {
        guard let handle else { return "" }
        return handle.destination.flatMap { app.connect.savedHost($0)?.title } ?? handle.hostLabel
    }

    /// A tab's host tile: its pane in use's saved host, else the kind its system tells.
    func tile(of tab: WindowTab) -> TileLook {
        guard let handle = tab.focused, let destination = handle.destination else { return .glyph("?", .gray) }
        return app.connect.look(of: destination, seen: handle.seen)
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
        showsSwitcher = false
        phoneTab = PhoneTab(destination)
        settingsPath = phoneTab == .settings ? [destination.page] : []
    }

    // MARK: Opening and closing

    /// A new tab with a shell on `destination`, in front.
    func open(_ destination: SCDestination) {
        let handle = session.openHost(destination)
        tabs.append(WindowTab(tree: .leaf(handle.id), focus: handle.id, handles: [handle.id: handle]))
        selected = tabs.count - 1
        showsHosts = false
        app.changed()
    }

    /// A new tab attached to a shell kept on a host, taking it over from whoever holds it.
    func adopt(_ destination: SCDestination, _ kept: TKKeptTerminal, hostBoot: String) {
        let handle = session.openHost(destination, adopt: kept.keeperID, hostBoot: hostBoot)
        handle.savedDirectory = kept.workingDirectory
        tabs.append(WindowTab(tree: .leaf(handle.id), focus: handle.id, handles: [handle.id: handle]))
        selected = tabs.count - 1
        showsHosts = false
        app.changed()
    }

    /// New Tab on the host of the pane in use; false when there is none (then the window asks where to connect).
    func newTabOnSameHost() -> Bool {
        guard let destination = focused?.destination else { return false }
        open(destination)
        return true
    }

    /// A new shell beside the pane in use, on its host.
    func split(along axis: SplitAxis) {
        guard let tab = currentTab, let destination = tab.focused?.destination else { return }
        let new = session.openHost(destination)
        tab.handles[new.id] = new
        tab.tab.tree = tab.tab.tree.splitting(tab.tab.focus, with: new.id, along: axis)
        tab.tab.requestFocus(new.id)
        app.changed()
    }

    /// Closes pane `id`, hanging its shell up; its tab closes with its last pane.
    func closePane(_ id: UInt64) {
        guard let index = tabs.firstIndex(where: { $0.handles[id] != nil }) else { return }
        let tab = tabs[index]
        guard let handle = tab.handles[id] else { return }
        session.close(handle)
        tab.handles[id] = nil
        guard let rest = tab.tab.tree.removing(id), let neighbour = tab.tab.tree.neighbour(of: id) else {
            closeTab(at: index)
            return
        }
        tab.tab.tree = rest
        if tab.tab.focus == id { tab.tab.requestFocus(neighbour) }
        app.changed()
    }

    /// Closes the pane in use.
    func closePaneInUse() {
        if let focus = currentTab?.tab.focus { closePane(focus) }
    }

    /// Closes a tab and hangs up its shells.
    func closeTab(at index: Int) {
        guard tabs.indices.contains(index) else { return }
        for handle in tabs[index].handles.values { session.close(handle) }
        tabs.remove(at: index)
        selected = min(selected, max(tabs.count - 1, 0))
        app.changed()
    }

    func selectTab(_ index: Int) {
        guard tabs.indices.contains(index) else { return }
        selected = index
        showsHosts = false
        if let handle = focused { app.attention.seen(handle) }
        app.changed()
    }

    func selectNextTab(_ step: Int) {
        guard !tabs.isEmpty else { return }
        selectTab((selected + step + tabs.count) % tabs.count)
    }

    /// Brings the pane's tab to the front and gives it the keyboard.
    func show(_ handle: TerminalHandle) {
        guard let index = tabs.firstIndex(where: { $0.handles[handle.id] === handle }) else { return }
        selected = index
        showsHosts = false
        tabs[index].tab.requestFocus(handle.id)
    }

    /// The pane `id` took the keyboard.
    func paneTookKeyboard(_ id: UInt64, in tab: WindowTab) {
        if let handle = tab.handles[id] { app.attention.seen(handle) }
        guard tab.tab.focus != id else { return }
        tab.tab.focus = id
        app.changed()
    }

    func resize(_ tab: WindowTab, at path: [Int], to fractions: [Double]) {
        tab.tab.tree = tab.tab.tree.resizing(at: path, to: fractions)
        app.changed()
    }

    // MARK: Panes that ended

    /// Takes a shell back from another device, or connects again to its host.
    func takeBack(_ id: UInt64) {
        replace(id) { old in session.reattach(old) }
    }

    /// Opens a pane again on its host, which restarted: a new shell in its saved folder, with what resumes its coding
    /// agent typed in, run only with Return (sdterm.md §2.3).
    func reopen(_ id: UInt64) {
        replace(id) { old in
            guard let destination = old.destination else { return nil }
            let directory = old.savedDirectory.isEmpty ? old.directory : old.savedDirectory
            let fresh = session.openHost(destination, directory: directory.isEmpty ? nil : directory)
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
        tab.tab.tree = tab.tab.tree.replacing(id, with: fresh.id)
        if tab.tab.focus == id { tab.tab.requestFocus(fresh.id) }
        app.changed()
    }

    // MARK: Saving

    /// Rebuilds the window from what was saved — each pane on a host attached again to its keeper there — with Hosts in
    /// front of its tabs: the app opens on Hosts, as the Mac does (Kennt, 2026-10-24; the iPad and iPhone opened on the
    /// last tab, 2026-10-25).
    func restore(_ window: SavedWindow) {
        for savedTab in window.tabs {
            var back: [String: UInt64] = [:]
            var handles: [UInt64: TerminalHandle] = [:]
            for pane in savedTab.root.tree?.leaves ?? [] {
                guard let handle = session.reopen(pane) else { continue }
                back[pane.keeper] = handle.id
                handles[handle.id] = handle
            }
            guard let restored = savedTab.restore(back) else { continue }
            let tab = WindowTab(tree: restored.tree, focus: restored.focus, handles: handles)
            tab.tab.name = restored.name
            tabs.append(tab)
        }
        selected = min(window.selected, max(tabs.count - 1, 0))
        showPage(.hosts)
    }

    /// The window as saved; nil when no pane of it can come back.
    func saved() -> SavedWindow? {
        let saved = tabs.compactMap { tab -> SavedTab? in
            guard let tree = tab.tab.tree.compactMap({ id in tab.handles[id].flatMap(SavedPane.init) }) else { return nil }
            return SavedTab(root: SavedPane(tree), focus: tab.focused?.keeperID ?? "", name: tab.tab.name)
        }
        guard !saved.isEmpty else { return nil }
        return SavedWindow(id: id, tabs: saved, selected: min(selected, saved.count - 1))
    }
}

/// The iPhone's tab bar (design README §6, ROUND3.md §9): Hosts (Running is its section), SFTP (the file manager),
/// Snippets, and Settings, whose Connections section holds Keys, Known Hosts, Port Forwarding and History.
enum PhoneTab: Hashable {
    case hosts, files, snippets, settings

    /// The tab that shows a sidebar page.
    init(_ destination: SidebarDestination) {
        switch destination {
        case .hosts, .running: self = .hosts
        case .files: self = .files
        case .snippets: self = .snippets
        case .forwarding, .keys, .knownHosts, .history: self = .settings
        }
    }

    var title: String {
        switch self {
        case .hosts: "Hosts"
        case .files: "SFTP"
        case .snippets: "Snippets"
        case .settings: "Settings"
        }
    }
}
