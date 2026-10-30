//
//  @file        PaneZoomTests.swift
//  @description Zoom Pane (Docs/design/05-WINDOWS.md §1): the pane in use drawn alone over its desk and back, the
//               desk's tree unchanged; nothing to zoom in a desk of one pane; the zoom follows the tabs of its pane and
//               ends when another pane takes the keyboard; the iPhone's layout zooms nothing.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  Kennt, 2026-10-30: a pane zoomed by hand, rather than one zoomed by itself when the window is narrow, which would
//  hide a page or a server's pane the user was working beside.
//

import Foundation
import Hosts
import Layout
import Testing
@testable import sdTerm

@MainActor
struct PaneZoomTests {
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

    private let a = PaneID.terminal(1), b = PaneID.terminal(2), c = PaneID.terminal(3)

    private func desk() -> TabModel {
        TabModel(tree: .split(axis: .horizontal, children: [.leaf(a), .leaf(b)], fractions: [0.5, 0.5]), focus: a)
    }

    @Test func thePaneInUseIsDrawnAloneAndBack() {
        let tab = desk()
        let tree = tab.tree
        tab.toggleZoom()
        #expect(tab.isZoomed && tab.shownTree == .leaf(a))
        #expect(tab.tree == tree, "the desk itself is not changed")
        tab.toggleZoom()
        #expect(!tab.isZoomed && tab.shownTree == tree)
    }

    @Test func aDeskOfOnePaneHasNothingToZoom() {
        let tab = TabModel(tree: .leaf(a), focus: a)
        #expect(!tab.canZoom)
        tab.toggleZoom()
        #expect(!tab.isZoomed && tab.shownTree == .leaf(a))
    }

    @Test func anotherPaneInUseEndsTheZoom() {
        let tab = desk()
        tab.toggleZoom()
        tab.requestFocus(a)
        #expect(tab.isZoomed, "the same pane again keeps it")
        tab.requestFocus(b)
        #expect(!tab.isZoomed && tab.shownTree == tab.tree)
    }

    @Test func theZoomFollowsTheTabsOfItsPane() {
        let tab = desk()
        tab.toggleZoom()
        tab.addTab(c, to: a)
        #expect(tab.isZoomed && tab.shownTree == .leaf(c))
        tab.showTab(a)
        #expect(tab.isZoomed && tab.shownTree == .leaf(a))
        // The tab shown closed: the pane shows the next, still zoomed.
        #expect(tab.removeTab(a) == .replacedBy(c))
        #expect(tab.isZoomed && tab.shownTree == .leaf(c))
    }

    @Test func thePaneZoomedTakenOutEndsTheZoom() {
        let tab = desk()
        tab.toggleZoom()
        #expect(tab.lift(a) != nil)
        #expect(!tab.isZoomed && tab.shownTree == .leaf(b))
    }

    @Test func theIPhonesLayoutZoomsNothing() {
        let services = Services()
        let window = WindowModel(id: "w", services: services)
        window.add(WindowTab(tree: desk().tree, focus: a, handles: [:]))
        #expect(window.canZoom)
        window.showsPanesOneAtATime = true
        #expect(!window.canZoom)
        window.toggleZoom()
        #expect(window.currentTab?.tab.isZoomed == false)
    }
}
