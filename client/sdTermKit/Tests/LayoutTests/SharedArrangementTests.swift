//
//  @file        SharedArrangementTests.swift
//  @description A desk told to its shells' keepers (SharedArrangement.swift, Docs/design/05-WINDOWS.md §1): it keeps
//               its shells by keeper id in their splits and pane tabs, without pages or hosts, and a desk of one shell
//               is not told; its time changes only when it does; the desks read back from listed shells keep those the
//               newest copy names, so a shell moved out of a desk leaves it; and a desk fitted to a smaller window
//               gives up its smallest panes, in reading order, the iPhone's width keeping one; and a desk restored
//               keeps what fits, each pane given up a tab of its neighbour with its own tabs, or is whole with no
//               room to fit (the iPhone); and two desks merged side by side by their columns, each column keeping its
//               width, then fitted.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//

import Foundation
import Testing
@testable import Layout

struct SharedArrangementTests {
    /// A Mac's desk as the layout saves it: a shell on the left; on the right a pane of two tabs (a shell, a page) above
    /// a shell on a host.
    private var macDesk: SavedTab {
        let left = SavedPane(keeper: "k1", directory: "/Users/sam/dev", resume: "claude --resume")
        let tabs = SavedPane(tabs: [SavedPane(keeper: "k2", tabName: "build"),
                                    SavedPane(page: SavedPage(id: "p1", host: nil, port: 3000, path: "/"))],
                             selected: 1)
        let below = SavedPane(keeper: "k3", host: SavedDestination(host: "gpu.example.com", user: "sam"), hostBoot: "b1",
                              origin: "host-1")
        let right = SavedPane(axis: .vertical, children: [tabs, below], fractions: [0.6, 0.4])
        return SavedTab(root: SavedPane(axis: .horizontal, children: [left, right], fractions: [0.5, 0.5]), focus: "p1",
                        name: "developments")
    }

    @Test func aDeskKeepsItsShellsByKeeperOnlyWithoutPages() throws {
        let desk = try #require(SharedArrangement(id: "d1", device: "MacBook Pro", tab: macDesk))
        #expect(desk.keepers == ["k1", "k2", "k3"])
        #expect(desk.tab.name == "developments")
        // The page in use is not told; the first shell is in use instead.
        #expect(desk.tab.focus == "k1")
        let tree = try #require(desk.tab.root.tree)
        guard case .split(.horizontal, let children, let fractions) = tree else {
            Issue.record("the desk lost its split: \(tree)")
            return
        }
        #expect(fractions == [0.5, 0.5])
        // The pane of a shell and a page is the shell alone, with its tab's name; nothing of the host is told.
        guard case .split(.vertical, let right, let shares) = children[1] else {
            Issue.record("the right-hand split is gone: \(children[1])")
            return
        }
        #expect(shares == [0.6, 0.4])
        #expect(right[0] == .leaf(SavedPane(keeper: "k2", tabName: "build")))
        #expect(right[1] == .leaf(SavedPane(keeper: "k3")))
        #expect(!desk.encoded.contains("gpu.example.com") && !desk.encoded.contains("claude"))
    }

    @Test func aPaneOfSeveralShellsKeepsItsTabsAndTheOneShown() throws {
        let tabs = SavedPane(tabs: [SavedPane(keeper: "a"), SavedPane(page: SavedPage(id: "p", host: nil, port: 1, path: "")),
                                    SavedPane(keeper: "b")], selected: 2)
        let desk = try #require(SharedArrangement(id: "d", device: "Mac", tab: SavedTab(root: tabs, focus: "b")))
        #expect(desk.tab.root.tree == .leaf(SavedPane(tabs: [SavedPane(keeper: "a"), SavedPane(keeper: "b")], selected: 1)))
        #expect(desk.keepers == ["a", "b"])
    }

    @Test func aDeskOfOneShellIsNotTold() {
        let one = SavedTab(root: SavedPane(axis: .horizontal, children: [
            SavedPane(keeper: "k1"), SavedPane(page: SavedPage(id: "p", host: nil, port: 8000, path: "/"))],
                                           fractions: [0.5, 0.5]), focus: "k1")
        #expect(SharedArrangement(id: "d", device: "Mac", tab: one) == nil)
    }

    @Test func itReadsBackAsItWasWritten() throws {
        let desk = try #require(SharedArrangement(id: "d1", device: "MacBook Pro", tab: macDesk))
        #expect(SharedArrangement.decoded(desk.encoded) == desk)
        #expect(SharedArrangement.decoded("") == nil)
        #expect(SharedArrangement.decoded("{\"other\":1}") == nil)
    }

    @Test func itsTimeChangesOnlyWhenTheDeskDoes() throws {
        var clock = ArrangementClock()
        let desk = try #require(SharedArrangement(id: "d1", device: "Mac", tab: macDesk))
        let first = clock.stamp(desk, now: 100)
        #expect(first.at == 100)
        // Saved again unchanged: the same time, the same JSON, so no keeper is written again.
        #expect(clock.stamp(desk, now: 200).encoded == first.encoded)
        var moved = desk
        moved.tab.focus = "k3"
        #expect(clock.stamp(moved, now: 300).at == 300)
        clock.keep(only: [])
        #expect(clock.stamp(moved, now: 400).at == 400)
    }

    private func desk(_ id: String, at: Double, _ keepers: [String]) -> SharedArrangement {
        let panes = keepers.map { SavedPane(keeper: $0) }
        return SharedArrangement(id: id, device: "Mac", at: at,
                                 tab: SavedTab(root: SavedPane(axis: .horizontal, children: panes,
                                                               fractions: panes.map { _ in 1 / Double(panes.count) }),
                                               focus: keepers[0]))
    }

    @Test func theDesksOfListedShellsAreTheirNewestCopies() {
        let old = desk("d1", at: 1, ["a", "b", "c"]).encoded
        // c was moved out of d1 to a desk of its own (which tells nothing), and d1 was told again without it.
        let new = desk("d1", at: 2, ["a", "b"]).encoded
        let other = desk("d2", at: 5, ["x", "y"]).encoded
        let desks = SharedDesks.desks([("a", new), ("b", new), ("c", old), ("x", other), ("y", other), ("z", "")])
        #expect(desks.map(\.id) == ["d2", "d1"])
        #expect(desks[1].members == ["a", "b"])
        #expect(desks[1].arrangement.at == 2)
    }

    @Test func aDeskWithOneShellLeftListedIsNone() {
        let d = desk("d1", at: 1, ["a", "b"]).encoded
        #expect(SharedDesks.desks([("a", d)]).isEmpty)
        // One shell of a desk ended and is no longer listed: the rest are still its desk.
        let three = desk("d1", at: 1, ["a", "b", "c"]).encoded
        #expect(SharedDesks.desks([("a", three), ("c", three)]).first?.members == ["a", "c"])
    }

    @Test func aShellMovedToAnotherDeskLeavesTheFirst() {
        let first = desk("d1", at: 1, ["a", "b", "c"]).encoded
        let second = desk("d2", at: 3, ["c", "d"]).encoded
        let desks = SharedDesks.desks([("a", first), ("b", first), ("c", second), ("d", second)])
        #expect(desks.first { $0.id == "d1" }?.members == ["a", "b"])
        #expect(desks.first { $0.id == "d2" }?.members == ["c", "d"])
    }
}

struct DeskFitTests {
    typealias Tree = PaneTree<Int>
    private let minimum = (width: 400.0, height: 200.0)

    @Test func aDeskThatFitsIsKept() {
        let tree = Tree.split(axis: .horizontal, children: [.leaf(1), .leaf(2), .leaf(3)], fractions: [1 / 3, 1 / 3, 1 / 3])
        let fitted = DeskFit.fit(tree, width: 1300, height: 800, minimum: minimum)
        #expect(fitted.tree == tree)
        #expect(fitted.apart.isEmpty)
    }

    @Test func theSmallestPanesLeaveUntilTheRestFit() {
        // Three side by side, the middle one smallest, in a window with room for two.
        let tree = Tree.split(axis: .horizontal, children: [.leaf(1), .leaf(2), .leaf(3)], fractions: [0.4, 0.2, 0.4])
        let fitted = DeskFit.fit(tree, width: 1000, height: 800, minimum: minimum)
        #expect(fitted.tree == .split(axis: .horizontal, children: [.leaf(1), .leaf(3)], fractions: [0.5, 0.5]))
        #expect(fitted.apart == [2])
    }

    @Test func ofPanesAlikeTheLaterLeavesAndApartKeepsReadingOrder() {
        // Mac's three equal panes, the right one split; an iPad in portrait, room for one across.
        let right = Tree.split(axis: .vertical, children: [.leaf(3), .leaf(4)], fractions: [0.5, 0.5])
        let tree = Tree.split(axis: .horizontal, children: [.leaf(1), .leaf(2), right], fractions: [1 / 3, 1 / 3, 1 / 3])
        let fitted = DeskFit.fit(tree, width: 700, height: 1000, minimum: minimum)
        #expect(fitted.tree == .leaf(1))
        #expect(fitted.apart == [2, 3, 4])
    }

    @Test func aStackedSplitIsFittedByHeight() {
        let tree = Tree.split(axis: .vertical, children: [.leaf(1), .leaf(2), .leaf(3)], fractions: [0.5, 0.25, 0.25])
        let fitted = DeskFit.fit(tree, width: 800, height: 620, minimum: minimum)
        // Room for two of 200 points and a divider: the later of the two smallest leaves.
        #expect(fitted.tree == .split(axis: .vertical, children: [.leaf(1), .leaf(2)], fractions: [2 / 3, 1 / 3]))
        #expect(fitted.apart == [3])
    }

    @Test func aNestedSplitIsFittedInItsOwnShare() {
        // Two halves side by side fit at 1000 points; the right half's stacked pair does not fit in 300 points high.
        let right = Tree.split(axis: .vertical, children: [.leaf(2), .leaf(3)], fractions: [0.5, 0.5])
        let tree = Tree.split(axis: .horizontal, children: [.leaf(1), right], fractions: [0.5, 0.5])
        let fitted = DeskFit.fit(tree, width: 1000, height: 300, minimum: minimum)
        #expect(fitted.tree == .split(axis: .horizontal, children: [.leaf(1), .leaf(2)], fractions: [0.5, 0.5]))
        #expect(fitted.apart == [3])
    }

    @Test func onePaneIsKeptWhateverItsSize() {
        let fitted = DeskFit.fit(Tree.leaf(1), width: 100, height: 100, minimum: minimum)
        #expect(fitted.tree == .leaf(1))
        #expect(fitted.apart.isEmpty)
    }
}

struct DeskOpeningTests {
    /// The Mac's desk of three panes side by side, the middle one a pane of two tabs (2 shown, 5 behind), 3 in use.
    private var restored: RestoredTab<Int> {
        RestoredTab(tree: .split(axis: .horizontal, children: [.leaf(1), .leaf(2), .leaf(3)], fractions: [0.3, 0.3, 0.4]),
                    focus: 3, stacks: [2: [2, 5]], name: "developments")
    }
    private let least = (width: 400.0, height: 200.0)

    @Test func whatFitsIsTheDeskAsItWas() {
        let desk = restored.fitted(in: (width: 1500, height: 900, minimum: least))
        #expect(desk.tree == restored.tree && desk.focus == 3 && desk.stacks == [2: [2, 5]])
        #expect(desk.name == "developments")
    }

    @Test func whatDoesNotFitBecomesATabOfThePaneBeforeIt() {
        // Room for two: the later of the two smallest (2, with its tab 5) leaves, into 1's tabs.
        let desk = restored.fitted(in: (width: 1000, height: 900, minimum: least))
        #expect(desk.tree == .split(axis: .horizontal, children: [.leaf(1), .leaf(3)], fractions: [0.3 / 0.7, 0.4 / 0.7]))
        #expect(desk.stacks == [1: [1, 2, 5]])
        #expect(desk.focus == 3 && desk.name == "developments")
    }

    @Test func theFirstPaneLeftGoesToThePaneAfterIt() {
        // An iPad upright: room for one across; 3, the largest, stays; 1 and 2 (with 5) go before it, in order.
        let desk = restored.fitted(in: (width: 700, height: 1000, minimum: least))
        #expect(desk.tree == .leaf(3))
        #expect(desk.stacks == [3: [3, 1, 2, 5]])
        #expect(desk.focus == 3)
    }

    @Test func thePaneInUseThatLeavesIsTheTabItsPaneShows() {
        var desk = restored
        desk.focus = 2
        let fitted = desk.fitted(in: (width: 1000, height: 900, minimum: least))
        #expect(fitted.tree == .split(axis: .horizontal, children: [.leaf(2), .leaf(3)], fractions: [0.3 / 0.7, 0.4 / 0.7]))
        #expect(fitted.stacks == [2: [1, 2, 5]] && fitted.focus == 2)
    }

    @Test func withNoRoomToFitItIsAsItWas() {
        // The iPhone, which shows a desk's panes one at a time.
        let desk = restored.fitted(in: nil)
        #expect(desk.tree == restored.tree && desk.focus == 3 && desk.stacks == [2: [2, 5]])
    }
}

struct DeskMergingTests {
    private let least = (width: 400.0, height: 200.0)

    @Test func theDesksColumnsGoSideBySideEachKeepingItsWidth() {
        // Three columns of a third each, and a desk of one pane of two tabs in use at 7.
        let three = RestoredTab(tree: .split(axis: .horizontal, children: [.leaf(1), .leaf(2), .leaf(3)],
                                             fractions: [0.5, 0.25, 0.25]), focus: 1, stacks: [2: [2, 5]],
                                name: "developments")
        let one = RestoredTab(tree: .leaf(7), focus: 7, stacks: [7: [7, 8]], name: "logs")
        let merged = three.merging(one)
        #expect(merged.tree == .split(axis: .horizontal, children: [.leaf(1), .leaf(2), .leaf(3), .leaf(7)],
                                      fractions: [0.375, 0.1875, 0.1875, 0.25]))
        #expect(merged.stacks == [2: [2, 5], 7: [7, 8]])
        #expect(merged.focus == 7 && merged.name == "developments")
    }

    @Test func aDeskStackedIsOneColumn() {
        let stacked = RestoredTab(tree: .split(axis: .vertical, children: [.leaf(1), .leaf(2)], fractions: [0.5, 0.5]),
                                  focus: 1, name: "")
        let side = RestoredTab(tree: .split(axis: .horizontal, children: [.leaf(3), .leaf(4)], fractions: [0.5, 0.5]),
                               focus: 4, name: "")
        let merged = stacked.merging(side)
        #expect(merged.tree == .split(axis: .horizontal, children: [
            .split(axis: .vertical, children: [.leaf(1), .leaf(2)], fractions: [0.5, 0.5]), .leaf(3), .leaf(4),
        ], fractions: [1 * (1.0 / 3), 0.5 * (2.0 / 3), 0.5 * (2.0 / 3)]))
    }

    @Test func whatDoesNotFitThenBecomesATab() {
        // Two desks of two side by side, on 1200 points at 400 a pane: three fit, the last smallest goes into a tab.
        let a = RestoredTab(tree: .split(axis: .horizontal, children: [.leaf(1), .leaf(2)], fractions: [0.5, 0.5]),
                            focus: 1, name: "")
        let b = RestoredTab(tree: .split(axis: .horizontal, children: [.leaf(3), .leaf(4)], fractions: [0.5, 0.5]),
                            focus: 3, name: "")
        let fitted = a.merging(b).fitted(in: (width: 1210, height: 800, minimum: least))
        #expect(fitted.tree.leaves == [1, 2, 3])
        #expect(fitted.stacks == [3: [3, 4]] && fitted.focus == 3)
    }
}
