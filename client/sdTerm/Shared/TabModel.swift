//
//  @file        TabModel.swift
//  @description One tab's panes, which a window draws on the Mac and on the iPad (Docs/design/05-WINDOWS.md §1): the
//               tree of panes split side by side or stacked, the pane in use, the requests that give a pane the
//               keyboard, and the tab's name — the user's, or its pane in use's. A pane is a terminal or a page beside
//               one (05-WINDOWS.md §2).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Moved out of the Mac's TerminalWindowController.swift on 2026-10-23, so the iPad's windows hold their tabs alike.
//
//  A tab — a desk, as the window's strip holds it (2026-10-29) — is named after its first shell, so its name stays as the
//  pane in use moves: a shell on a host by the host as the user named it (a saved host's name: "GPU Box", not
//  "stan@100.88.12.4") and the folder it is in ("GPU Box · sdTerm"; the host's home not said); a local shell by its
//  folder's name. Until 2026-10-29 it was the pane in use's, a host's by the host alone and a local one by its program's
//  title. What a
//  program on a host calls itself ("kennt@kennt-Ubuntu: ~", "Claude Code") is said beside the name, not as it: cut to
//  fit a tab or the iPhone's header, it said little, and the host not at all (Kennt, 2026-10-24). The user's own name
//  (Rename Tab…, as cmux renames a tab; Kennt, 2026-10-23) comes before both, whatever runs in it, until it is cleared.
//  The name is the tab's, saved with the layout; it stays on this device.
//
//  Tabs on one host share its name, so where several do, each says what runs in it ("GPU Box · claude"), and where that
//  is the same too, its folder ("GPU Box · bash · app"), and where even that is, its number among them, from the second
//  on ("GPU Box · zsh · ~ 2": three shells at the same prompt) (`titles`; Kennt, 2026-10-24): on the iPad among a
//  window's tabs, on the Mac among the app's, as a desk can be dragged to any window. Local tabs alike are told apart the
//  same way: two shells in the home folder were both "kennt" (a review of 2026-10-27). A word the title says already is
//  not said again ("kennt · zsh · ~", not "kennt · zsh · kennt").
//
//  A pane moves by dragging (05-WINDOWS.md §1, 2026-10-30): `lift` takes it out alive, as Close takes it out but
//  without ending it, and `put` places it — a tab of a pane, or beside one on any side. Two panes, each with its tabs,
//  change places with `swap`.
//
//  A pane can be zoomed to the whole desk (Zoom Pane, 05-WINDOWS.md §1, Kennt 2026-10-30, as iTerm2's Maximize Pane and
//  tmux's zoom): the desk is drawn as that pane alone (`shownTree`) while its tree stays as it is — so the desk its
//  shells tell their keepers, Merge Into and Move to New Desk are unchanged — and the zoom ends when another pane takes
//  the keyboard, as tmux's does. It is followed through the tabs of its pane (`zoomedPane` is the tab the pane shows,
//  which changes as they do), and it is not saved: a desk restored or opened elsewhere is split.
//

import Foundation
import Layout
import Observation
import SDCoreBridge

/// A pane of a tab: a terminal (by its id, TerminalHandle.id) or a page beside one (by its id, WebPage.id).
enum PaneID: Hashable, Sendable {
    case terminal(UInt64)
    case page(UInt64)

    var terminal: UInt64? {
        if case .terminal(let id) = self { id } else { nil }
    }

    var page: UInt64? {
        if case .page(let id) = self { id } else { nil }
    }
}

/// A side of a pane, where a pane dropped on it goes (05-WINDOWS.md §1).
enum PaneEdge: CaseIterable, Sendable {
    case left, right, top, bottom

    /// The split it makes: side by side for left and right, stacked for top and bottom.
    var axis: SplitAxis { self == .left || self == .right ? .horizontal : .vertical }
    /// Whether the pane dropped goes before the one it is dropped on.
    var before: Bool { self == .left || self == .top }
}

/// Where a pane dropped in a desk goes.
enum PanePlace: Equatable, Sendable {
    /// A tab of the pane showing `of`, before its tab `before`; last when nil.
    case tab(of: PaneID, before: PaneID?)
    /// Beside the pane showing `of`, on `edge`.
    case beside(PaneID, PaneEdge)
}

/// One tab's panes, which the window draws.
@MainActor @Observable
final class TabModel {
    var tree: PaneTree<PaneID>
    /// The pane in use: it holds the keyboard when the tab is in front.
    var focus: PaneID {
        didSet {
            if let id = focus.terminal { lastTerminal = id }
            // Another pane in use ends the zoom: the pane asked for is shown, with its neighbours.
            if let zoomedPane, shown(of: focus) != zoomedPane { self.zoomedPane = nil }
        }
    }
    /// Each pane's focus request (PaneContent.focusRequest): raised to give it the keyboard.
    var focusRequests: [PaneID: Int] = [:]
    /// The name the user gave the tab; empty: it is named after its pane in use.
    var name = ""
    /// The pages beside the tab's shells (05-WINDOWS.md §2), by id.
    var pages: [UInt64: WebPage] = [:]
    /// The panes holding several tabs (Kennt, 2026-10-29: tabs in each pane, as cmux has them), by the tab each shows
    /// in the tree: all their tabs, in order. A pane of one tab has no entry.
    var stacks: [PaneID: [PaneID]] = [:]
    /// The names the user gave tabs inside panes; a tab without one is named after what it shows (`tabTitle`).
    var tabNames: [PaneID: String] = [:]
    /// The terminal last in use, which stays the tab's while a page is in use.
    private var lastTerminal: UInt64?
    /// The pane zoomed to the whole desk, as the tree has it (the tab it shows); nil: none (see the file notes).
    private(set) var zoomedPane: PaneID?

    init(tree: PaneTree<PaneID>, focus: PaneID, pages: [UInt64: WebPage] = [:], stacks: [PaneID: [PaneID]] = [:]) {
        self.tree = tree
        self.focus = focus
        self.pages = pages
        self.stacks = stacks
        self.focusRequests[focus] = 1
        lastTerminal = focus.terminal ?? tree.leaves.lazy.compactMap(\.terminal).first
    }

    // MARK: Zoom

    /// Whether a pane is drawn alone, the desk's others hidden: one is zoomed, and the desk has others.
    var isZoomed: Bool {
        guard let zoomedPane, tree.contains(zoomedPane) else { return false }
        return tree.leaves.count > 1
    }

    /// Whether the pane in use can be zoomed: the desk has several panes.
    var canZoom: Bool { tree.leaves.count > 1 }

    /// The tree the desk is drawn as: the zoomed pane alone, else the whole tree.
    var shownTree: PaneTree<PaneID> {
        guard isZoomed, let zoomedPane else { return tree }
        return .leaf(zoomedPane)
    }

    /// Zooms the pane in use to the whole desk, or, zoomed, shows the desk's panes again; it keeps the keyboard.
    func toggleZoom() {
        if isZoomed {
            zoomedPane = nil
        } else if canZoom, let pane = shown(of: focus) {
            zoomedPane = pane
        }
        requestFocus(focus)
    }

    /// Puts `new` in the tree in `shown`'s place, the zoom following the pane.
    private func replaceShown(_ shown: PaneID, with new: PaneID) {
        tree = tree.replacing(shown, with: new)
        if zoomedPane == shown { zoomedPane = new }
    }

    // MARK: Tabs inside panes

    /// The tabs of the pane showing `shown`: several, or itself.
    func tabs(of shown: PaneID) -> [PaneID] { stacks[shown] ?? [shown] }

    /// Every pane of the tab, shown or not, in reading order: each pane's tabs in their order.
    var panes: [PaneID] { tree.leaves.flatMap(tabs(of:)) }

    /// The pane `pane` is a tab of, as the tree has it: the tab it shows.
    func shown(of pane: PaneID) -> PaneID? {
        if tree.contains(pane) { return pane }
        return stacks.first { $0.value.contains(pane) }?.key
    }

    /// Adds `new` as a tab of the pane showing `shown`, after the tab it shows, and shows it with the keyboard.
    func addTab(_ new: PaneID, to shown: PaneID) {
        var members = tabs(of: shown)
        members.insert(new, at: (members.firstIndex(of: shown) ?? members.count - 1) + 1)
        stacks[shown] = nil
        stacks[new] = members
        replaceShown(shown, with: new)
        requestFocus(new)
    }

    /// Shows the tab `pane` in its pane, with the keyboard.
    func showTab(_ pane: PaneID) {
        guard let shown = shown(of: pane) else { return }
        if shown != pane, let members = stacks.removeValue(forKey: shown) {
            stacks[pane] = members
            replaceShown(shown, with: pane)
        }
        requestFocus(pane)
    }

    /// The tab after (`by` 1) or before (-1) the one shown in the pane in use, round its pane's tabs.
    func showNeighbourTab(_ by: Int) {
        let members = tabs(of: focus)
        guard members.count > 1, let index = members.firstIndex(of: focus) else { return }
        showTab(members[(index + by + members.count) % members.count])
    }

    /// What taking a tab out of its pane did (`removeTab`).
    enum TabRemoval: Equatable {
        /// It was no tab of a pane of several: the tree loses it as a pane (`without`).
        case notATab
        /// It was a tab behind: the pane shows what it showed.
        case behind
        /// It was the tab shown: this one shows in its place — the next, else the one before.
        case replacedBy(PaneID)
    }

    /// Takes `pane` out of a pane of several tabs.
    func removeTab(_ pane: PaneID) -> TabRemoval {
        guard let shown = shown(of: pane), var members = stacks[shown], let index = members.firstIndex(of: pane) else {
            return .notATab
        }
        members.remove(at: index)
        tabNames[pane] = nil
        stacks[shown] = nil
        let next = shown == pane ? members[min(index, members.count - 1)] : shown
        if members.count > 1 { stacks[next] = members }
        guard shown == pane else { return .behind }
        replaceShown(pane, with: next)
        if focus == pane { requestFocus(next) }
        return .replacedBy(next)
    }

    // MARK: Moving panes

    /// A pane lifted out of a desk (`lift`): the name the user gave it as a tab, if any, for where it goes.
    struct Lifted: Equatable {
        let name: String?
    }

    /// Takes `pane` out of the desk alive — out of its pane's tabs, or out of the tree, the keyboard going to its
    /// neighbour; nil, with nothing changed, when it is the desk's only pane, or not the desk's.
    func lift(_ pane: PaneID) -> Lifted? {
        guard panes.contains(pane) else { return nil }
        let name = tabNames[pane]
        if removeTab(pane) == .notATab {
            guard let rest = tree.removing(pane) else { return nil }
            let neighbour = tree.neighbour(of: pane)
            tree = rest
            if focus == pane, let neighbour { requestFocus(neighbour) }
        }
        tabNames[pane] = nil
        return Lifted(name: name)
    }

    /// Puts `pane`, lifted from this desk or another, at `place`, named `name` as a tab when given, with the keyboard;
    /// nothing when `place` names a pane the desk does not show.
    func put(_ pane: PaneID, at place: PanePlace, name: String? = nil) {
        switch place {
        case .tab(let shown, let before):
            guard tree.contains(shown) else { return }
            var members = tabs(of: shown)
            members.insert(pane, at: before.flatMap { members.firstIndex(of: $0) } ?? members.count)
            stacks[shown] = nil
            stacks[pane] = members
            replaceShown(shown, with: pane)
        case .beside(let shown, let edge):
            guard tree.contains(shown) else { return }
            tree = tree.splitting(shown, with: pane, along: edge.axis, before: edge.before)
        }
        if let name { tabNames[pane] = name }
        requestFocus(pane)
    }

    /// Puts the panes showing `a` and `b` in each other's places, each with its tabs (Kennt, 2026-10-30: panes could
    /// be split off and joined, never just put elsewhere); nothing when either is not shown in the desk, or both are one.
    func swap(_ a: PaneID, _ b: PaneID) {
        guard a != b, tree.contains(a), tree.contains(b) else { return }
        tree = tree.map { $0 == a ? b : $0 == b ? a : $0 }
    }

    /// The pane shown `by` panes from the one showing `pane` in reading order (-1 the one before, 1 after); nil at an end.
    func paneBeside(_ pane: PaneID, by: Int) -> PaneID? {
        let leaves = tree.leaves
        guard let index = leaves.firstIndex(of: pane), leaves.indices.contains(index + by) else { return nil }
        return leaves[index + by]
    }

    /// Puts `new` in `old`'s place, shown or a tab behind (a shell opened again, a page that went to another port).
    func replacePane(_ old: PaneID, with new: PaneID) {
        if tree.contains(old) {
            replaceShown(old, with: new)
            if let members = stacks.removeValue(forKey: old) { stacks[new] = members.map { $0 == old ? new : $0 } }
        } else if let shown = shown(of: old), let members = stacks[shown] {
            stacks[shown] = members.map { $0 == old ? new : $0 }
        }
        if let name = tabNames.removeValue(forKey: old) { tabNames[new] = name }
    }

    /// Gives pane `pane` the keyboard.
    func requestFocus(_ pane: PaneID) {
        focus = pane
        focusRequests[pane, default: 0] += 1
    }

    /// The tab's terminals, in reading order, those in tabs behind included.
    var terminals: [UInt64] { panes.compactMap(\.terminal) }

    /// The terminal the tab is about — the pane in use, or, while a page is, the terminal last in use: the tab is
    /// named after it, and New Tab and a split open on its host.
    var terminalInUse: UInt64? {
        if let id = focus.terminal { return id }
        let all = terminals
        if let lastTerminal, all.contains(lastTerminal) { return lastTerminal }
        return all.first
    }

    /// The tree without `pane`, and the pane that takes the keyboard if it held it; nil when no terminal would be left —
    /// the tab closes with its last shell, its pages with it (05-WINDOWS.md §2).
    func without(_ pane: PaneID) -> (tree: PaneTree<PaneID>, neighbour: PaneID)? {
        guard let rest = tree.removing(pane), rest.leaves.flatMap(tabs(of:)).contains(where: { $0.terminal != nil }),
              let neighbour = tree.neighbour(of: pane) else { return nil }
        return (rest, neighbour)
    }

    /// The page of this tab showing `port` of the host at `key` (ConnectModel.key; empty: this device).
    func page(port: Int, hostKey: String) -> WebPage? {
        pages.values.first { !$0.isWeb && $0.port == port && ($0.destination.map(ConnectModel.key) ?? "") == hostKey }
    }

    /// The tab's title, with `focused` its pane in use and `hostName` its host's name: the user's name for the tab,
    /// else the pane's (see the header).
    func title(focused: TerminalHandle?, hostName: String) -> String {
        name.isEmpty ? Self.automaticTitle(focused, hostName: hostName) : name
    }

    /// What the pane in use names the tab, which an empty name goes back to; `hostName` is its host's name, a saved
    /// host's or as it was connected to.
    static func automaticTitle(_ focused: TerminalHandle?, hostName: String) -> String {
        guard let handle = focused else { return AppName.shown }
        // A desk is where a project is worked on (Kennt, 2026-10-29): named "host · folder", the folder its first shell
        // is in — a host's home not named, as the host says it; this device's shells by their folder, home's too.
        let directory = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        if handle.isRemote {
            let host = hostName.isEmpty ? handle.hostLabel : hostName
            guard !host.isEmpty else { return AppName.shown }
            let shortened = handle.tilde(directory)
            let folder = shortened == "~" || shortened.isEmpty ? "" : (shortened as NSString).lastPathComponent
            return folder.isEmpty ? host : "\(host) · \(folder)"
        }
        let folder = (directory as NSString).lastPathComponent
        if !folder.isEmpty && folder != "/" { return folder }
        return handle.title.isEmpty ? AppName.shown : handle.title
    }

    /// The titles of `tabs`, in order, automatic ones alike — on one host, or this device's — made unique: by what runs
    /// in each, then by its folder's last name, then by its number among those still alike; a word a title says already
    /// is not added. A name the user gave stays as given.
    static func titles(_ tabs: [(tab: TabModel, focused: TerminalHandle?, hostName: String)]) -> [String] {
        var titles = tabs.map { $0.tab.title(focused: $0.focused, hostName: $0.hostName) }
        let extras: [(TerminalHandle) -> String] = [
            { $0.info.program.isEmpty ? $0.title : $0.info.program },
            { handle in
                let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
                return folder.isEmpty ? "" : (handle.tilde(folder) as NSString).lastPathComponent
            },
        ]
        for extra in extras {
            let named = titles.indices.filter { tabs[$0].tab.name.isEmpty && tabs[$0].focused != nil }
            for (_, same) in Dictionary(grouping: named, by: { titles[$0] }) where same.count > 1 {
                for index in same {
                    guard let handle = tabs[index].focused else { continue }
                    let more = extra(handle)
                    if !more.isEmpty && !titles[index].components(separatedBy: " · ").contains(more) {
                        titles[index] += " · " + more
                    }
                }
            }
        }
        let named = titles.indices.filter { tabs[$0].tab.name.isEmpty && tabs[$0].focused != nil }
        for (_, same) in Dictionary(grouping: named, by: { titles[$0] }) where same.count > 1 {
            for (number, index) in same.sorted().enumerated() where number > 0 {
                titles[index] += " \(number + 1)"
            }
        }
        return titles
    }

    /// What is said beside the name (the iPhone's header), without what the name says already: on a host, the host
    /// when the user named the tab, then what the program calls itself; on this device, that title when the user
    /// named the tab; then the folder, unless the program's title says it ("kennt@kennt-Ubuntu: ~").
    func detail(focused: TerminalHandle?, hostName: String, folder: String) -> String {
        guard let handle = focused else { return "" }
        let renamed = !name.isEmpty
        let program = handle.title.isEmpty ? handle.info.program : handle.title
        var parts: [String] = []
        if handle.isRemote {
            if renamed { parts.append(hostName.isEmpty ? handle.hostLabel : hostName) }
            parts.append(program)
        } else if renamed {
            parts.append(program)
        }
        if !folder.isEmpty && !program.contains(folder) { parts.append(folder) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }
}

