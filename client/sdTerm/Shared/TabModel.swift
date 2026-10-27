//
//  @file        TabModel.swift
//  @description One tab's panes, which a window draws on the Mac and on the iPad (Docs/DESIGN.md §6.1): the tree of
//               panes split side by side or stacked, the pane in use, the requests that give a pane the keyboard, and
//               the tab's name — the user's, or its pane in use's. A pane is a terminal or a page beside one
//               (DESIGN.md §6.1.1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-27
//
//  Moved out of the Mac's TerminalWindowController.swift on 2026-10-23, so the iPad's windows hold their tabs alike.
//
//  A tab is named after its pane in use: a pane on a host by the host as the user named it (a saved host's name: "GPU
//  Box", not "stan@100.88.12.4"); a local shell by the title its program set (OSC 0/2), else its folder's name. What a
//  program on a host calls itself ("kennt@kennt-Ubuntu: ~", "Claude Code") is said beside the name, not as it: cut to
//  fit a tab or the iPhone's header, it said little, and the host not at all (Kennt, 2026-10-24). The user's own name
//  (Rename Tab…, as cmux renames a tab; Kennt, 2026-10-23) comes before both, whatever runs in it, until it is cleared.
//  The name is the tab's, saved with the layout; it stays on this device.
//
//  Tabs on one host share its name, so where several do, each says what runs in it ("GPU Box · claude"), and where that
//  is the same too, its folder ("GPU Box · bash · app"), and where even that is, its number among them, from the second
//  on ("GPU Box · zsh · ~ 2": three shells at the same prompt) (`titles`; Kennt, 2026-10-24): on the iPad among a
//  window's tabs, on the Mac among the app's, as a tab can be dragged to any window. Local tabs alike are told apart the
//  same way: two shells in the home folder were both "kennt" (a review of 2026-10-27). A word the title says already is
//  not said again ("kennt · zsh · ~", not "kennt · zsh · kennt").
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

/// One tab's panes, which the window draws.
@MainActor @Observable
final class TabModel {
    var tree: PaneTree<PaneID>
    /// The pane in use: it holds the keyboard when the tab is in front.
    var focus: PaneID {
        didSet { if let id = focus.terminal { lastTerminal = id } }
    }
    /// Each pane's focus request (PaneContent.focusRequest): raised to give it the keyboard.
    var focusRequests: [PaneID: Int] = [:]
    /// The name the user gave the tab; empty: it is named after its pane in use.
    var name = ""
    /// The pages beside the tab's shells (DESIGN.md §6.1.1), by id.
    var pages: [UInt64: WebPage] = [:]
    /// The terminal last in use, which stays the tab's while a page is in use.
    private var lastTerminal: UInt64?

    init(tree: PaneTree<PaneID>, focus: PaneID, pages: [UInt64: WebPage] = [:]) {
        self.tree = tree
        self.focus = focus
        self.pages = pages
        self.focusRequests[focus] = 1
        lastTerminal = focus.terminal ?? tree.leaves.lazy.compactMap(\.terminal).first
    }

    /// Gives pane `pane` the keyboard.
    func requestFocus(_ pane: PaneID) {
        focus = pane
        focusRequests[pane, default: 0] += 1
    }

    /// The tab's terminals, in reading order.
    var terminals: [UInt64] { tree.leaves.compactMap(\.terminal) }

    /// The terminal the tab is about — the pane in use, or, while a page is, the terminal last in use: the tab is
    /// named after it, and New Tab and a split open on its host.
    var terminalInUse: UInt64? {
        if let id = focus.terminal { return id }
        let all = terminals
        if let lastTerminal, all.contains(lastTerminal) { return lastTerminal }
        return all.first
    }

    /// The tree without `pane`, and the pane that takes the keyboard if it held it; nil when no terminal would be left —
    /// the tab closes with its last shell, its pages with it (DESIGN.md §6.1.1).
    func without(_ pane: PaneID) -> (tree: PaneTree<PaneID>, neighbour: PaneID)? {
        guard let rest = tree.removing(pane), rest.leaves.contains(where: { $0.terminal != nil }),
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
        if handle.isRemote {
            let host = hostName.isEmpty ? handle.hostLabel : hostName
            return host.isEmpty ? AppName.shown : host
        }
        let title = handle.title.isEmpty ? (handle.directory as NSString).lastPathComponent : handle.title
        return title.isEmpty ? AppName.shown : title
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

