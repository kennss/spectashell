//
//  @file        LayoutTests.swift
//  @description The rules of a tab's panes (PaneTree.swift) and of the saved layout (SavedLayout.swift): a split goes
//               after the pane in use, inside its split when the axis matches; a closed pane's split dissolves and its
//               share goes to its neighbours; the pane before a closed one takes the keyboard; a dragged divider keeps
//               its place; a saved layout comes back without the shells that are gone, its splits and tabs folding
//               away, a tab with the name the user gave it, and survives the file; a window of a scene the system
//               closed for good is forgotten; a pane that watched its shell is saved so, and one saved before reads as
//               holding it; a pane on a host keeps the saved host it was opened from; a pane dropped before another goes
//               before it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The splitting and closing cases follow SiliconDesk's host/internal/apps/terminal/layout_test.go.
//

import Foundation
import Testing
@testable import Layout

struct PaneTreeTests {
    typealias Tree = PaneTree<Int>

    @Test func aPaneDroppedBeforeAnotherGoesBeforeIt() {
        // Alone: a new split with it first.
        #expect(Tree.leaf(1).splitting(1, with: 2, along: .horizontal, before: true)
            == .split(axis: .horizontal, children: [.leaf(2), .leaf(1)], fractions: [0.5, 0.5]))
        // In a split of its axis: before it, taking half of its share.
        let row = Tree.split(axis: .horizontal, children: [.leaf(1), .leaf(3)], fractions: [0.6, 0.4])
        #expect(row.splitting(3, with: 2, along: .horizontal, before: true)
            == .split(axis: .horizontal, children: [.leaf(1), .leaf(2), .leaf(3)], fractions: [0.6, 0.2, 0.2]))
        // Across the axis: a split of its own in its place, it below the new one.
        #expect(row.splitting(1, with: 2, along: .vertical, before: true)
            == .split(axis: .horizontal, children: [.split(axis: .vertical, children: [.leaf(2), .leaf(1)],
                                                          fractions: [0.5, 0.5]), .leaf(3)], fractions: [0.6, 0.4]))
    }

    @Test func aSplitGoesAfterThePaneAndNestsAcrossAxes() {
        var tree = Tree.leaf(1)
        tree = tree.splitting(1, with: 2, along: .horizontal)
        #expect(tree == .split(axis: .horizontal, children: [.leaf(1), .leaf(2)], fractions: [0.5, 0.5]))
        // The same axis: in the split, after the pane, taking half of its share.
        tree = tree.splitting(1, with: 3, along: .horizontal)
        #expect(tree == .split(axis: .horizontal, children: [.leaf(1), .leaf(3), .leaf(2)], fractions: [0.25, 0.25, 0.5]))
        // The other axis: a new split in the pane's place.
        tree = tree.splitting(2, with: 4, along: .vertical)
        #expect(tree.leaves == [1, 3, 2, 4])
        guard case .split(_, let children, _) = tree, case .split(.vertical, let inner, _) = children[2] else {
            Issue.record("the vertical split is missing: \(tree)")
            return
        }
        #expect(inner == [.leaf(2), .leaf(4)])
        // A pane that is not there changes nothing.
        #expect(tree.splitting(9, with: 5, along: .vertical) == tree)
    }

    @Test func closingAPaneDissolvesItsSplitAndGivesAwayItsShare() {
        let tree = Tree.split(axis: .horizontal, children: [
            .leaf(1),
            .split(axis: .vertical, children: [.leaf(2), .leaf(3)], fractions: [0.5, 0.5]),
            .leaf(4),
        ], fractions: [0.2, 0.4, 0.4])
        let without3 = tree.removing(3)
        #expect(without3 == .split(axis: .horizontal, children: [.leaf(1), .leaf(2), .leaf(4)], fractions: [0.2, 0.4, 0.4]))
        let without4 = without3?.removing(4)
        #expect(without4 == .split(axis: .horizontal, children: [.leaf(1), .leaf(2)], fractions: [1.0 / 3, 2.0 / 3]))
        #expect(Tree.leaf(1).removing(1) == nil)
    }

    @Test func thePaneBeforeTheClosedOneTakesTheKeyboard() {
        let tree = Tree.split(axis: .horizontal, children: [.leaf(1), .leaf(2), .leaf(3)], fractions: [1, 1, 1])
        #expect(tree.neighbour(of: 2) == 1)
        #expect(tree.neighbour(of: 1) == 2)
        #expect(Tree.leaf(1).neighbour(of: 1) == nil)
    }

    @Test func aDraggedDividerKeepsItsPlace() {
        let tree = Tree.split(axis: .horizontal, children: [
            .leaf(1),
            .split(axis: .vertical, children: [.leaf(2), .leaf(3)], fractions: [0.5, 0.5]),
        ], fractions: [0.5, 0.5])
        let resized = tree.resizing(at: [1], to: [0.3, 0.7]).resizing(at: [], to: [3, 1])
        #expect(resized == .split(axis: .horizontal, children: [
            .leaf(1),
            .split(axis: .vertical, children: [.leaf(2), .leaf(3)], fractions: [0.3, 0.7]),
        ], fractions: [0.75, 0.25]))
        // A path to no split, or the wrong count of shares, changes nothing.
        #expect(tree.resizing(at: [0], to: [0.5]) == tree)
        #expect(tree.resizing(at: [], to: [1, 2, 3]) == tree)
    }
}

struct SavedLayoutTests {
    private func leaf(_ keeper: String) -> PaneTree<SavedPane> {
        .leaf(SavedPane(keeper: keeper, directory: "/tmp/\(keeper)"))
    }

    @Test func aWindowComesBackWithoutTheShellsThatAreGone() {
        let tree = PaneTree<SavedPane>.split(axis: .horizontal, children: [
            leaf("a"),
            .split(axis: .vertical, children: [leaf("b"), leaf("c")], fractions: [0.6, 0.4]),
        ], fractions: [0.3, 0.7])
        let tab = SavedTab(root: SavedPane(tree), focus: "c", name: "Build server")
        let gone = SavedTab(root: SavedPane(leaf("x")), focus: "x")
        let window = SavedWindow(tabs: [tab, gone], selected: 0, frame: [10, 20, 700, 400], boot: "boot-1")
        let layout = SavedLayout(windows: [window])
        #expect(layout.keepers == ["a", "b", "c", "x"])
        // A restart took it only when it is another boot's and none of its shells is still there.
        #expect(window.takenByRestart(current: "boot-2", alive: []))
        #expect(!window.takenByRestart(current: "boot-2", alive: ["b"]))
        #expect(!window.takenByRestart(current: "boot-1", alive: []))
        #expect(!SavedWindow(tabs: [tab], selected: 0).takenByRestart(current: "boot-2", alive: []))

        // "c" did not come back: its split folds into "b", which keeps the split's share; the focus falls to the first.
        let back = ["a": 1, "b": 2]
        let restored = tab.restore(back)
        #expect(restored?.tree == .split(axis: .horizontal, children: [.leaf(1), .leaf(2)], fractions: [0.3, 0.7]))
        #expect(restored?.focus == 1 && restored?.name == "Build server")
        #expect(gone.restore(back) == nil)
        // With "c" back, the focus is where it was.
        #expect(tab.restore(["a": 1, "b": 2, "c": 3])?.focus == 3)
    }

    @Test func aPaneOnAHostIsSavedWithItsHostAndKeepsItsWindowFromARestart() throws {
        let remote = SavedPane(keeper: "0123456789abcdef", host: SavedDestination(host: "box", port: 2222, jump: "gate"),
                               hostBoot: "boot-a", origin: "5CF6D74D-F57A-456C-B898-5CAC083998F9", directory: "/home/me")
        let window = SavedWindow(tabs: [SavedTab(root: remote, focus: remote.keeper)], selected: 0, boot: "mac-1")
        // This Mac restarted, but the host's shell does not end with it.
        #expect(!window.takenByRestart(current: "mac-2", alive: []))
        let data = try JSONEncoder().encode(window)
        let back = try JSONDecoder().decode(SavedWindow.self, from: data)
        #expect(back == window && back.panes.first?.host?.jump == "gate" && back.panes.first?.hostBoot == "boot-a")
        // With the saved host it was opened from, which names it before it is reached again (2026-10-27).
        #expect(back.panes.first?.origin == "5CF6D74D-F57A-456C-B898-5CAC083998F9")
        // A tab saved before tabs had names reads with none.
        let unnamed = try JSONDecoder().decode(SavedTab.self, from: Data(#"{"root":{"keeper":"k"},"focus":"k"}"#.utf8))
        #expect(unnamed.name.isEmpty)
        // A pane saved before hosts existed reads as this Mac's.
        let old = try JSONDecoder().decode(SavedPane.self, from: Data(#"{"keeper":"k"}"#.utf8))
        #expect(old.host == nil && old.hostBoot.isEmpty && old.origin.isEmpty)
    }

    /// A page beside a shell (05-WINDOWS.md §2) is saved with its host, port and path, and comes back with its tab,
    /// which only a shell brings back.
    @Test func aPageComesBackBesideItsShellAndNeverAlone() throws {
        let page = SavedPage(id: "page-1", host: SavedDestination(host: "box"), port: 8188, path: "/lab?x=1")
        let tree = PaneTree<SavedPane>.split(axis: .horizontal, children: [leaf("a"), .leaf(SavedPane(page: page))],
                                             fractions: [0.4, 0.6])
        let tab = SavedTab(root: SavedPane(tree), focus: "page-1")
        let window = SavedWindow(tabs: [tab], selected: 0, boot: "boot-1")
        let decoded = try JSONDecoder().decode(SavedWindow.self, from: JSONEncoder().encode(window))
        #expect(decoded == window)
        // Pages are not shells: not counted, not keepers, and they keep no window from a restart.
        #expect(window.panes.map(\.keeper) == ["a"] && SavedLayout(windows: [window]).keepers == ["a"])
        #expect(window.takenByRestart(current: "boot-2", alive: []))

        let isShell: (Int) -> Bool = { $0 < 100 }
        let restored = tab.restore(["a": 1, "page-1": 100], isShell: isShell)
        #expect(restored?.tree == .split(axis: .horizontal, children: [.leaf(1), .leaf(100)], fractions: [0.4, 0.6]))
        #expect(restored?.focus == 100)
        // Its shell gone, the page does not come back alone.
        #expect(tab.restore(["page-1": 100], isShell: isShell) == nil)
        // The page not back, the focus falls to a shell.
        #expect(tab.restore(["a": 1], isShell: isShell)?.focus == 1)
    }

    /// An iPad window keeps its scene, and is forgotten when the system closes that scene for good (Kennt, 2026-10-26:
    /// the window's shells are left to their keepers); windows of no scene, and of others, stay.
    @Test func aWindowOfAClosedSceneIsForgotten() throws {
        let tab = SavedTab(root: SavedPane(leaf("a")), focus: "a")
        let closed = SavedWindow(id: "w1", tabs: [tab], selected: 0, scene: "scene-1")
        let open = SavedWindow(id: "w2", tabs: [tab], selected: 0, scene: "scene-2")
        let unknown = SavedWindow(id: "w3", tabs: [tab], selected: 0)
        let (layout, forgotten) = SavedLayout(windows: [closed, open, unknown]).forgettingScenes(["scene-1", ""])
        #expect(forgotten == ["w1"])
        #expect(layout.windows.map(\.id) == ["w2", "w3"])
        #expect(try JSONDecoder().decode(SavedWindow.self, from: JSONEncoder().encode(closed)).scene == "scene-1")
        // A window saved before scenes were kept reads with none.
        let old = try JSONDecoder().decode(SavedWindow.self, from: Data(#"{"tabs":[],"selected":0}"#.utf8))
        #expect(old.scene.isEmpty)
    }

    @Test func aPaneThatWatchedItsShellIsSavedSo() throws {
        let watching = SavedPane(keeper: "k1", host: SavedDestination(host: "box"), watching: true)
        let read = try JSONDecoder().decode(SavedPane.self, from: JSONEncoder().encode(watching))
        #expect(read.watching && read == watching)
        // A pane that held its shell writes no such key, and one saved before watching reads as holding it.
        let holding = SavedPane(keeper: "k2")
        #expect(!String(decoding: try JSONEncoder().encode(holding), as: UTF8.self).contains("watching"))
        #expect(try !JSONDecoder().decode(SavedPane.self, from: Data(#"{"keeper":"k3"}"#.utf8)).watching)
    }

    @Test func theLayoutSurvivesTheFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("layout-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = LayoutStore(url: url)
        #expect(store.load() == SavedLayout())
        let tree = PaneTree<SavedPane>.split(axis: .vertical, children: [leaf("a"), leaf("b")], fractions: [0.25, 0.75])
        let layout = SavedLayout(windows: [SavedWindow(tabs: [SavedTab(root: SavedPane(tree), focus: "b", name: "Logs")],
                                                       selected: 0, frame: [1, 2, 3, 4], boot: "boot-2")])
        try store.save(layout)
        #expect(store.load() == layout)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        try Data("not json".utf8).write(to: url)
        #expect(store.load() == SavedLayout())
    }

    /// Equalize Splits gives every split's children equal shares, level by level: a pane beside a split of two keeps
    /// half, the two share the other half (a review of 2026-10-27).
    @Test func equalizingGivesEachSplitsChildrenEqualShares() {
        let tree: PaneTree<Int> = .split(axis: .horizontal, children: [
            .leaf(1),
            .split(axis: .vertical, children: [.leaf(2), .leaf(3), .leaf(4)], fractions: [0.6, 0.3, 0.1]),
        ], fractions: [0.8, 0.2])
        let even = tree.equalized
        let third = 1.0 / 3
        let inner: PaneTree<Int> = .split(axis: .vertical, children: [.leaf(2), .leaf(3), .leaf(4)],
                                          fractions: [third, third, third])
        let expected: PaneTree<Int> = .split(axis: .horizontal, children: [.leaf(1), inner], fractions: [0.5, 0.5])
        #expect(even == expected)
        #expect(even.leaves == tree.leaves, "no pane moves")
        #expect(even.equalized == even)
        #expect(tree.hasSplit && !PaneTree<Int>.leaf(1).hasSplit)
        #expect(PaneTree<Int>.leaf(1).equalized == .leaf(1))
    }

    /// A divider double-clicked gives the two panes beside it half of their length each; the others stay.
    @Test func aDividerDoubleClickedEvensTheTwoBesideIt() {
        #expect(SplitShares.evened([0.2, 0.5, 0.3], at: 1) == [0.2, 0.4, 0.4])
        #expect(SplitShares.evened([0.7, 0.3], at: 0) == [0.5, 0.5])
        #expect(SplitShares.evened([0.7, 0.3], at: 1) == [0.7, 0.3], "no divider after the last")
    }

    // MARK: Panes of several tabs (2026-10-29)

    /// A pane of tabs is saved with its tabs and the one shown, and comes back with those of its tabs that did; a
    /// layout from before reads as one tab a pane.
    @Test func aPaneOfTabsComesBackWithTheTabsThatDid() throws {
        let shell = SavedPane(keeper: "k1"), page = SavedPane(page: SavedPage(id: "p1", host: nil, port: 3000, path: "/"))
        let other = SavedPane(keeper: "k2"), right = SavedPane(keeper: "k3")
        let stack = SavedPane(tabs: [shell, page, other], selected: 1)
        let tab = SavedTab(root: SavedPane(axis: .horizontal, children: [stack, right], fractions: [0.5, 0.5]), focus: "k3")
        let read = try JSONDecoder().decode(SavedTab.self, from: JSONEncoder().encode(tab))
        #expect(read == tab)
        #expect(SavedWindow(tabs: [read], selected: 0).panes.map(\.keeper) == ["k1", "k2", "k3"])

        // All came back: the page shown, as it was.
        let all = try #require(read.restore(["k1": 1, "p1": 2, "k2": 3, "k3": 4]))
        #expect(all.tree.leaves == [2, 4] && all.stacks == [2: [1, 2, 3]] && all.focus == 4)
        // The page did not: the first that did is shown, and a pane of one tab is no pane of tabs.
        let some = try #require(read.restore(["k2": 3, "k3": 4]))
        #expect(some.tree.leaves == [3, 4] && some.stacks.isEmpty)
        // The pane in use was a hidden tab: it is shown.
        let hidden = SavedTab(root: read.root, focus: "k2")
        let shown = try #require(hidden.restore(["k1": 1, "p1": 2, "k2": 3, "k3": 4]))
        #expect(shown.tree.leaves == [3, 4] && shown.stacks == [3: [1, 2, 3]] && shown.focus == 3)

        let old = try JSONDecoder().decode(SavedPane.self, from: Data(#"{"keeper":"k9"}"#.utf8))
        #expect(old.tabs.isEmpty && old.members == [old])
    }
}
