//
//  @file        DeskCommandsTests.swift
//  @description The commands that change the desk in front (Docs/design/05-WINDOWS.md §1) — split, Close Tab, Close
//               Desk, Rename Desk — do nothing with Hosts in front: the desk is hidden behind it, and changing it
//               there is changing what the user cannot see.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-02
//  @lastUpdated 2026-11-02
//
//  The Mac's menu asked this of each command; the iPad's did not, and the model's split and Close Tab did not either,
//  so Command-W or Command-D with Hosts in front changed the desk behind it. The shells are never opened here.
//

import Foundation
import Hosts
import Layout
import SDCoreBridge
import TerminalKit
import Testing
@testable import sdTerm

@MainActor
@Suite(.serialized)
struct DeskCommandsTests {
    /// What a window needs of the app, with nothing started.
    private final class Services: WindowServices {
        let session = TerminalSession()
        let connect: ConnectModel
        let pages: WebPages
        private let store: URL

        init() {
            store = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
            connect = ConnectModel(store: HostBookStore(url: store))
            pages = WebPages(forwards: ForwardsModel(session: session, connect: connect), connect: connect) { _ in
                .nonPersistent()
            }
        }

        deinit { try? FileManager.default.removeItem(at: store) }

        func paneSeen(_ handle: TerminalHandle) {}
        func changed() {}
        func openWindow(_ id: String) -> WindowModel? { nil }
    }

    private static let box = SCDestination.with { $0.host = "box.example.com"; $0.user = "sam" }

    @Test func hostsInFrontLeavesTheDeskBehindItAlone() {
        let services = Services()
        let window = WindowModel(id: "w", services: services)
        let tab = WindowTab(tree: .split(axis: .horizontal, children: [.leaf(.terminal(1)), .leaf(.terminal(2))],
                                         fractions: [0.5, 0.5]),
                            focus: .terminal(1),
                            handles: [1: TerminalHandle(id: 1, destination: Self.box),
                                      2: TerminalHandle(id: 2, destination: Self.box)])
        window.add(tab)
        #expect(window.deskInFront)

        window.showsHosts = true
        #expect(!window.deskInFront)
        let tree = tab.tab.tree
        window.closePaneInUse()
        window.split(along: .vertical)
        #expect(tab.tab.tree == tree, "the desk behind Hosts keeps its panes")
        #expect(window.tabs.count == 1)
    }

    @Test func noDeskIsInFrontOfAnEmptyWindow() {
        let window = WindowModel(id: "w", services: Services())
        #expect(!window.deskInFront)
        window.closePaneInUse()
        #expect(window.tabs.isEmpty)
    }
}
