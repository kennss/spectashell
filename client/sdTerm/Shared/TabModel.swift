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
//  A tab is named after its pane in use — the title its program set (OSC 0/2), else its folder's name, else its host as
//  the user named it (a saved host's name: "GPU Box", not "stan@100.88.12.4") —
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

    /// The tab's title, with `focused` its pane in use and `hostName` its host's name: the user's name for the tab,
    /// else the pane's (see the header).
    func title(focused: TerminalHandle?, hostName: String) -> String {
        name.isEmpty ? Self.automaticTitle(focused, hostName: hostName) : name
    }

    /// What the pane in use names the tab, which an empty name goes back to; `hostName` is its host's name, a saved
    /// host's or as it was connected to.
    static func automaticTitle(_ focused: TerminalHandle?, hostName: String) -> String {
        guard let handle = focused else { return AppName.shown }
        var title = handle.title.isEmpty ? (handle.directory as NSString).lastPathComponent : handle.title
        if title.isEmpty { title = hostName.isEmpty ? handle.hostLabel : hostName }
        return title.isEmpty ? AppName.shown : title
    }
}

