//
//  @file        TabModel.swift
//  @description One tab's panes, which a window draws on the Mac and on the iPad (Docs/DESIGN.md §6.1): the tree of
//               panes split side by side or stacked, the pane in use, the requests that give a pane the keyboard, and
//               the tab's name — the user's, or its pane in use's.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Moved out of the Mac's TerminalWindowController.swift on 2026-10-23, so the iPad's windows hold their tabs alike.
//
//  A tab is named after its pane in use — the title its program set (OSC 0/2), else its folder's name, else its host —
//  unless the user named it (Rename Tab…, as cmux renames a tab; Kennt, 2026-10-23): then it keeps that name whatever
//  runs in it, until the user clears it. The name is the tab's, saved with the layout; it stays on this device.
//

import Foundation
import Layout
import Observation

/// One tab's panes, which the window draws.
@MainActor @Observable
final class TabModel {
    var tree: PaneTree<UInt64>
    /// The pane in use: it holds the keyboard when the tab is in front.
    var focus: UInt64
    /// Each pane's focus request (PaneContent.focusRequest): raised to give it the keyboard.
    var focusRequests: [UInt64: Int] = [:]
    /// The name the user gave the tab; empty: it is named after its pane in use.
    var name = ""

    init(tree: PaneTree<UInt64>, focus: UInt64) {
        self.tree = tree
        self.focus = focus
        self.focusRequests[focus] = 1
    }

    /// Gives pane `id` the keyboard.
    func requestFocus(_ id: UInt64) {
        focus = id
        focusRequests[id, default: 0] += 1
    }

    /// The tab's title, with `focused` its pane in use: the user's name, else the pane's (see the header).
    func title(focused: TerminalHandle?) -> String {
        name.isEmpty ? Self.automaticTitle(focused) : name
    }

    /// What the pane in use names the tab, which an empty name goes back to.
    static func automaticTitle(_ focused: TerminalHandle?) -> String {
        guard let handle = focused else { return "sdTerm" }
        var title = handle.title.isEmpty ? (handle.directory as NSString).lastPathComponent : handle.title
        if title.isEmpty { title = handle.hostLabel }
        return title.isEmpty ? "sdTerm" : title
    }
}

