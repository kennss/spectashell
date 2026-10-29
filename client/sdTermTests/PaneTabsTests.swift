//
//  @file        PaneTabsTests.swift
//  @description Tabs inside panes (Docs/design/05-WINDOWS.md §1, 2026-10-29): a tab added to a pane is shown in its
//               place in the tree with the keyboard, the others kept behind; showing one, going round them, taking one
//               out — the next shown in its place, the pane a plain pane again with one left; a shell opened again in
//               place of a tab behind; a desk saved with its panes of tabs and the tab each shows, and their names; and
//               a desk named "host · folder" after its first shell.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-29
//  @lastUpdated 2026-10-30
//
//  The core is not started: tabs are TabModel's alone, and a saved pane needs only its handle's keeper id.
//

import Foundation
import Layout
import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct PaneTabsTests {
    private let one = PaneID.terminal(1), two = PaneID.terminal(2), page = PaneID.page(9), right = PaneID.terminal(3)

    /// A desk of two panes side by side: shell 1 and shell 3.
    private func desk() -> TabModel {
        TabModel(tree: .split(axis: .horizontal, children: [.leaf(one), .leaf(right)], fractions: [0.5, 0.5]), focus: one)
    }

    @Test func aTabAddedIsShownInItsPaneWithTheKeyboard() {
        let tab = desk()
        tab.addTab(two, to: one)
        #expect(tab.tree.leaves == [two, right] && tab.focus == two)
        #expect(tab.tabs(of: two) == [one, two] && tab.panes == [one, two, right])
        #expect(tab.terminals == [1, 2, 3] && tab.shown(of: one) == two)
        // A page as a third tab, after the one shown.
        tab.showTab(one)
        tab.addTab(page, to: one)
        #expect(tab.tabs(of: page) == [one, page, two] && tab.tree.leaves == [page, right])
    }

    @Test func tabsAreGoneRoundAndShown() {
        let tab = desk()
        tab.addTab(two, to: one)
        tab.addTab(page, to: two)
        #expect(tab.focus == page)
        tab.showNeighbourTab(1)
        #expect(tab.focus == one && tab.tree.leaves == [one, right])
        tab.showNeighbourTab(-1)
        #expect(tab.focus == page)
        tab.showTab(two)
        #expect(tab.tree.leaves == [two, right] && tab.tabs(of: two) == [one, two, page])
        // A pane of one tab has nothing to go round.
        tab.requestFocus(right)
        tab.showNeighbourTab(1)
        #expect(tab.focus == right)
    }

    @Test func aTabTakenOutLeavesTheNextShownAndOneLeftIsAPlainPane() {
        let tab = desk()
        tab.addTab(two, to: one)
        tab.addTab(page, to: two)
        tab.tabNames[page] = "docs"
        // The one shown: the next takes its place, the one before when it was the last.
        #expect(tab.removeTab(page) == .replacedBy(two))
        #expect(tab.tree.leaves == [two, right] && tab.focus == two && tab.tabNames[page] == nil)
        // One behind: the pane shows what it showed; with one left it is a plain pane.
        #expect(tab.removeTab(one) == .behind)
        #expect(tab.stacks.isEmpty && tab.tree.leaves == [two, right])
        #expect(tab.removeTab(two) == .notATab)
    }

    @Test func aShellOpenedAgainTakesItsTabsPlaceShownOrBehind() {
        let tab = desk()
        tab.addTab(two, to: one)
        tab.tabNames[one] = "server"
        tab.replacePane(one, with: .terminal(11))
        #expect(tab.tabs(of: two) == [.terminal(11), two] && tab.tabNames[.terminal(11)] == "server")
        tab.replacePane(two, with: .terminal(12))
        #expect(tab.tree.leaves == [.terminal(12), right] && tab.tabs(of: .terminal(12)) == [.terminal(11), .terminal(12)])
    }

    /// A desk is saved with its pane of tabs, the tab it shows and the names given, and comes back as it was.
    @Test func aDeskIsSavedWithItsPanesOfTabs() throws {
        let tab = desk()
        tab.addTab(two, to: one)
        tab.tabNames[one] = "server"
        let handles = ([1: "k1", 2: "k2", 3: "k3"] as [UInt64: String]).reduce(into: [UInt64: TerminalHandle]()) { out, entry in
            let handle = TerminalHandle(id: entry.key)
            handle.keeperID = entry.value
            out[entry.key] = handle
        }
        let saved = try #require(SavedTab(tab, handle: { handles[$0] }))
        let stack = try #require(saved.root.children.first)
        #expect(stack.tabs.map(\.keeper) == ["k1", "k2"] && stack.selected == 1 && stack.tabs[0].tabName == "server")
        let back = try #require(saved.restore(["k1": one, "k2": two, "k3": right]))
        #expect(back.tree.leaves == [two, right] && back.stacks == [two: [one, two]] && back.focus == two)
    }

    /// A desk is named after its first shell — "host · folder", the host's home not said — whatever pane is in use.
    @Test func aDeskIsNamedAfterItsFirstShellsHostAndFolder() {
        let shell = TerminalHandle(id: 1, destination: SCDestination.with { $0.host = "100.88.12.4" })
        shell.hostHome = "/home/stan"
        shell.info.directory = "/home/stan/sdTerm"
        #expect(TabModel.automaticTitle(shell, hostName: "GPU Box") == "GPU Box · sdTerm")
        shell.info.directory = "/home/stan"
        #expect(TabModel.automaticTitle(shell, hostName: "GPU Box") == "GPU Box")
    }
}
