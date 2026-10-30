//
//  @file        PaneMovesTests.swift
//  @description Panes and desks moved by dragging (WindowModel.movePane, movePaneToNewDesk, moveDesk; PaneDrag.swift;
//               Docs/design/05-WINDOWS.md §1): a tab goes before the tab it is dropped on, or last; into another pane;
//               beside a pane on any side; out of a desk whose only pane it was, which goes, nothing hung up; out of a
//               desk left with pages alone, which closes; dropped on its own pane alone, it stays; on its own pane's
//               side with another tab there, it splits it; as a desk of its own; and a desk goes before another, in
//               this window or from another. Where in a pane a drop goes: a quarter from a side, beside it there. Move
//               to New Desk puts a tab in a desk just after its own; Merge Into puts a desk beside another, alive, and
//               lists the desks of its host first. A pane dragged is no data, which a remote shell's pane would take.
//               A pane whole, with its tabs, changes places with another, moves beside one, joins another desk's as
//               tabs, or becomes a desk; dropped on itself it stays; the mark over a pane says what a drop there does.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  The shells are never opened (WindowTabsTests): a move hangs up nothing, and a desk closed asks the session to hang up
//  terminals it does not hold, which it ignores. Each test keeps its `Services`, which a window holds unowned.
//

import Foundation
import Hosts
import Layout
import SDCoreBridge
import TerminalKit
import Testing
import UniformTypeIdentifiers
@testable import sdTerm

@MainActor
@Suite(.serialized)
struct PaneMovesTests {
    /// What a window needs of the app, with nothing started; it finds the test's windows by id.
    private final class Services: WindowServices {
        let session = TerminalSession()
        let connect: ConnectModel
        let pages: WebPages
        private let store: URL
        var windows: [WindowModel] = []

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
        func openWindow(_ id: String) -> WindowModel? { windows.first { $0.id == id } }

        func window(_ id: String) -> WindowModel {
            let model = WindowModel(id: id, services: self)
            windows.append(model)
            return model
        }
    }

    private static let box = SCDestination.with { $0.host = "box.example.com"; $0.user = "sam" }

    private func shell(_ id: UInt64) -> TerminalHandle { TerminalHandle(id: id, destination: Self.box) }

    private func t(_ id: UInt64) -> PaneID { .terminal(id) }

    /// A desk of `tree`, its shells `ids`, the pane in use `focus`, and its panes' tabs.
    private func desk(_ tree: PaneTree<PaneID>, _ ids: [UInt64], focus: UInt64,
                      stacks: [PaneID: [PaneID]] = [:]) -> WindowTab {
        WindowTab(tree: tree, focus: t(focus), handles: Dictionary(uniqueKeysWithValues: ids.map { ($0, shell($0)) }),
                  stacks: stacks)
    }

    private func row(_ ids: UInt64...) -> PaneTree<PaneID> {
        .split(axis: .horizontal, children: ids.map { .leaf(t($0)) },
               fractions: ids.map { _ in 1 / Double(ids.count) })
    }

    /// Kennt, 2026-10-30: a pane dropped on a remote shell's pane, which takes any data to upload, went to it and not
    /// to the desk, so panes could not be moved: the type was declared as data (client/project.yml). The app's own
    /// declaration is read, not Launch Services', which may hold another copy's of the app (one installed, say).
    @Test func aPaneDraggedIsNoDataAFilesDropTakes() throws {
        let declared = Bundle.main.object(forInfoDictionaryKey: "UTExportedTypeDeclarations") as? [[String: Any]] ?? []
        let pane = try #require(declared.first { $0["UTTypeIdentifier"] as? String == UTType.sdTermPane.identifier })
        let parents = (pane["UTTypeConformsTo"] as? [String] ?? []).compactMap(UTType.init)
        #expect(!parents.isEmpty)
        #expect(!parents.contains { $0.conforms(to: .data) || $0.conforms(to: .fileURL) },
                "declared as \(parents.map(\.identifier))")
    }

    @Test func aTabGoesBeforeTheTabItIsDroppedOnOrLast() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(.leaf(t(1)), [1, 2, 3], focus: 1, stacks: [t(1): [t(1), t(2), t(3)]])
        window.add(tab)
        window.movePane(t(3), from: tab, of: window, to: tab, at: .tab(of: t(1), before: t(1)))
        #expect(tab.tab.tabs(of: t(3)) == [t(3), t(1), t(2)])
        #expect(tab.tab.tree == .leaf(t(3)) && tab.tab.focus == t(3))
        window.movePane(t(3), from: tab, of: window, to: tab, at: .tab(of: t(3), before: nil))
        #expect(tab.tab.tabs(of: t(3)) == [t(1), t(2), t(3)])
        // Before itself: where it is.
        window.movePane(t(3), from: tab, of: window, to: tab, at: .tab(of: t(3), before: t(3)))
        #expect(tab.tab.tabs(of: t(3)) == [t(1), t(2), t(3)])
    }

    @Test func aTabGoesIntoAnotherPaneKeepingItsName() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(row(1, 3), [1, 2, 3], focus: 1, stacks: [t(1): [t(1), t(2)]])
        tab.tab.tabNames[t(2)] = "build"
        window.add(tab)
        window.movePane(t(2), from: tab, of: window, to: tab, at: .tab(of: t(3), before: nil))
        #expect(tab.tab.tree == row(1, 2))
        #expect(tab.tab.tabs(of: t(1)) == [t(1)] && tab.tab.tabs(of: t(2)) == [t(3), t(2)])
        #expect(tab.tab.tabNames[t(2)] == "build" && tab.tab.focus == t(2))
    }

    @Test func aPaneGoesBesideAnotherOnAnySide() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(row(1, 2, 3), [1, 2, 3], focus: 1)
        window.add(tab)
        window.movePane(t(3), from: tab, of: window, to: tab, at: .beside(t(1), .left))
        #expect(tab.tab.tree.leaves == [t(3), t(1), t(2)])
        window.movePane(t(2), from: tab, of: window, to: tab, at: .beside(t(1), .bottom))
        guard case .split(.horizontal, let children, _) = tab.tab.tree else {
            Issue.record("the row is gone: \(tab.tab.tree)")
            return
        }
        #expect(children[1] == .split(axis: .vertical, children: [.leaf(t(1)), .leaf(t(2))], fractions: [0.5, 0.5]))
        #expect(tab.tab.focus == t(2))
    }

    @Test func aDesksOnlyPaneMovesAndTheDeskGoesWithNothingHungUp() {
        let services = Services()
        let window = services.window("w")
        let first = desk(row(1, 2), [1, 2], focus: 1)
        let second = desk(.leaf(t(3)), [3], focus: 3)
        window.add(first)
        window.add(second)
        let moved = second.handles[3]
        window.movePane(t(3), from: second, of: window, to: first, at: .beside(t(2), .right))
        #expect(window.tabs.count == 1 && window.tabs[0] === first)
        #expect(first.tab.tree.leaves == [t(1), t(2), t(3)])
        // The same terminal, alive: not reopened, not hung up.
        #expect(first.handles[3] === moved && !(moved?.hasEnded ?? true))
        #expect(window.selected == 0 && window.focused === moved)
    }

    @Test func aPaneDroppedOnItsOwnPaneAloneStays() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(row(1, 2), [1, 2], focus: 1)
        window.add(tab)
        window.movePane(t(1), from: tab, of: window, to: tab, at: .beside(t(1), .right))
        window.movePane(t(1), from: tab, of: window, to: tab, at: .tab(of: t(1), before: nil))
        #expect(tab.tab.tree == row(1, 2))
        #expect(tab.tab.stacks.isEmpty)
    }

    @Test func aTabDroppedOnItsOwnPanesSideSplitsIt() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(.leaf(t(2)), [1, 2], focus: 2, stacks: [t(2): [t(1), t(2)]])
        window.add(tab)
        window.movePane(t(2), from: tab, of: window, to: tab, at: .beside(t(2), .right))
        #expect(tab.tab.tree == row(1, 2))
        #expect(tab.tab.stacks.isEmpty && tab.tab.focus == t(2))
    }

    @Test func aDeskLeftWithPagesAloneCloses() {
        let services = Services()
        let window = services.window("w")
        let page = services.pages.openWeb(nil, near: Self.box)
        let source = WindowTab(tree: row(1).splitting(t(1), with: .page(page.id), along: .horizontal), focus: t(1),
                               handles: [1: shell(1)], pages: [page.id: page])
        let target = desk(.leaf(t(2)), [2], focus: 2)
        window.add(source)
        window.add(target)
        window.movePane(t(1), from: source, of: window, to: target, at: .tab(of: t(2), before: nil))
        #expect(window.tabs.count == 1 && window.tabs[0] === target)
        #expect(target.tab.tabs(of: t(1)) == [t(2), t(1)])
    }

    @Test func aPaneBecomesADeskOfItsOwn() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(row(1, 2), [1, 2], focus: 1)
        window.add(tab)
        window.movePaneToNewDesk(t(2), from: tab, of: window)
        #expect(window.tabs.count == 2)
        #expect(tab.tab.tree == .leaf(t(1)) && tab.handles.keys.sorted() == [1])
        #expect(window.tabs[1].tab.tree == .leaf(t(2)) && window.tabs[1].handles[2] != nil)
        #expect(window.selected == 1)
        // A desk's only pane takes its desk with it, last.
        window.movePaneToNewDesk(t(1), from: tab, of: window)
        #expect(window.tabs.map(\.tab.tree) == [.leaf(t(2)), .leaf(t(1))])
    }

    @Test func aDeskGoesBeforeAnotherHereOrFromAnotherWindow() {
        let services = Services()
        let left = services.window("left")
        let right = services.window("right")
        let a = desk(.leaf(t(1)), [1], focus: 1)
        let b = desk(.leaf(t(2)), [2], focus: 2)
        let c = desk(.leaf(t(3)), [3], focus: 3)
        left.add(a)
        left.add(b)
        right.add(c)
        left.moveDesk(b, of: left, before: a)
        #expect(left.tabs.map(\.id) == [b.id, a.id])
        right.moveDesk(a, of: left, before: c)
        #expect(left.tabs.map(\.id) == [b.id] && right.tabs.map(\.id) == [a.id, c.id])
        #expect(right.selected == 0 && left.selected == 0)
        // A pane dragged from another window's desk.
        left.movePane(t(3), from: c, of: right, to: b, at: .beside(t(2), .right))
        #expect(right.tabs.map(\.id) == [a.id] && b.tab.tree == row(2, 3) && b.handles[3] != nil)
    }

    @Test func aDropNearASideSplitsThereElseItIsATab() {
        let size = CGSize(width: 800, height: 400)
        #expect(PaneDropZone.of(CGPoint(x: 100, y: 200), in: size) == .edge(.left))
        #expect(PaneDropZone.of(CGPoint(x: 790, y: 200), in: size) == .edge(.right))
        #expect(PaneDropZone.of(CGPoint(x: 400, y: 20), in: size) == .edge(.top))
        #expect(PaneDropZone.of(CGPoint(x: 400, y: 380), in: size) == .edge(.bottom))
        #expect(PaneDropZone.of(CGPoint(x: 400, y: 200), in: size) == .middle)
        // Nearest side by its share of the pane: 15 % from the top beats 20 % from the left.
        #expect(PaneDropZone.of(CGPoint(x: 160, y: 60), in: size) == .edge(.top))
    }

    @Test func moveToNewDeskPutsTheTabInADeskJustAfterItsOwn() {
        let services = Services()
        let window = services.window("w")
        let a = desk(row(1, 2), [1, 2], focus: 1)
        let b = desk(.leaf(t(3)), [3], focus: 3)
        window.add(a)
        window.add(b)
        window.moveToNewDesk(t(2), of: a)
        #expect(window.tabs.count == 3 && window.tabs[0] === a && window.tabs[2] === b)
        let new = window.tabs[1]
        #expect(new.tab.tree == .leaf(t(2)) && new.handles[2] != nil && a.handles[2] == nil)
        #expect(a.tab.tree == .leaf(t(1)) && window.selected == 1)
        // A desk of one pane is a desk of its own already.
        window.moveToNewDesk(t(3), of: b)
        #expect(window.tabs.count == 3 && window.tabs[2] === b)
    }

    @Test func mergeIntoPutsTheDeskBesideTheOtherAlive() {
        let services = Services()
        let window = services.window("w")
        let a = desk(row(1, 2), [1, 2], focus: 1)
        let b = desk(.leaf(t(3)), [3], focus: 3, stacks: [t(3): [t(3), t(4)]])
        b.handles[4] = shell(4)
        b.tab.tabNames[t(4)] = "logs"
        window.add(a)
        window.add(b)
        window.merge(b, into: a)
        #expect(window.tabs.count == 1 && window.tabs[0] === a && window.selected == 0)
        #expect(a.tab.tree == .split(axis: .horizontal, children: [.leaf(t(1)), .leaf(t(2)), .leaf(t(3))],
                                     fractions: [0.5 * (2.0 / 3), 0.5 * (2.0 / 3), 1 * (1.0 / 3)]))
        #expect(a.tab.stacks == [t(3): [t(3), t(4)]] && a.tab.tabNames[t(4)] == "logs")
        #expect(Set(a.handles.keys) == [1, 2, 3, 4] && a.tab.focus == t(3))
    }

    // MARK: A pane whole (Kennt, 2026-10-30: "sometimes I want a new pane, sometimes only to move one")

    @Test func twoPanesChangePlacesEachWithItsTabs() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(row(2, 3, 4), [1, 2, 3, 4], focus: 3, stacks: [t(2): [t(1), t(2)]])
        window.add(tab)
        window.swapPanes(t(2), t(4), in: tab)
        #expect(tab.tab.tree == row(4, 3, 2), "no pane made or lost")
        #expect(tab.tab.tabs(of: t(2)) == [t(1), t(2)] && tab.tab.focus == t(3))
        // The menu's: the pane in use and its neighbour in reading order.
        window.swapPaneInUse(1)
        #expect(tab.tab.tree == row(4, 2, 3))
        #expect(window.canSwapPaneInUse(-1) && !window.canSwapPaneInUse(1), "the last has no pane after it")
    }

    @Test func aPaneMovesWholeBesideAnotherWithItsTabsInOrder() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(row(2, 3, 4), [1, 2, 3, 4], focus: 3, stacks: [t(2): [t(1), t(2)]])
        tab.tab.tabNames[t(1)] = "build"
        window.add(tab)
        window.movePaneWhole(t(2), from: tab, of: window, to: tab, at: .beside(t(4), .right))
        #expect(tab.tab.tree.leaves == [t(3), t(4), t(2)], "three panes still")
        #expect(tab.tab.tabs(of: t(2)) == [t(1), t(2)], "its tabs in their order, the one shown still shown")
        #expect(tab.tab.tabNames[t(1)] == "build")
    }

    @Test func aPaneWholeJoinsAnotherDesksPaneAsTabs() {
        let services = Services()
        let window = services.window("w")
        let first = desk(row(2, 3), [1, 2, 3], focus: 3, stacks: [t(2): [t(1), t(2)]])
        let second = desk(.leaf(t(4)), [4], focus: 4)
        window.add(first)
        window.add(second)
        window.movePaneWhole(t(2), from: first, of: window, to: second, at: .tab(of: t(4), before: nil))
        #expect(first.tab.tree == .leaf(t(3)))
        #expect(second.tab.panes == [t(4), t(1), t(2)] && second.tab.tree == .leaf(t(2)))
    }

    @Test func aPaneWholeDroppedOnItselfStays() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(row(1, 2), [1, 2], focus: 1)
        window.add(tab)
        window.movePaneWhole(t(1), from: tab, of: window, to: tab, at: .beside(t(1), .right))
        #expect(tab.tab.tree == row(1, 2))
    }

    @Test func aPaneWholeBecomesADeskOfItsOwn() {
        let services = Services()
        let window = services.window("w")
        let tab = desk(row(2, 3), [1, 2, 3], focus: 3, stacks: [t(2): [t(1), t(2)]])
        window.add(tab)
        window.movePaneWholeToNewDesk(t(2), from: tab, of: window)
        #expect(window.tabs.count == 2 && tab.tab.tree == .leaf(t(3)))
        #expect(window.tabs[1].tab.panes == [t(1), t(2)])
    }

    @MainActor @Test func theMarkSaysWhatADropDoes() {
        let tab = desk(row(2, 3), [1, 2, 3], focus: 3, stacks: [t(2): [t(1), t(2)]])
        let other = desk(.leaf(t(4)), [4], focus: 4)
        func item(_ kind: PaneDragItem.Kind, from desk: WindowTab = tab) -> PaneDragItem {
            PaneDragItem(window: "w", desk: desk.id, kind: kind)
        }
        // A tab: a new split on a side, a tab in the middle.
        #expect(PaneDropResult.of(item(.pane(t(1))), zone: .edge(.left), shown: t(3), desk: tab) == .split)
        #expect(PaneDropResult.of(item(.pane(t(1))), zone: .middle, shown: t(3), desk: tab) == .addTab)
        #expect(PaneDropResult.of(item(.pane(t(1))), zone: .middle, shown: t(2), desk: tab) == nil, "its own pane")
        #expect(PaneDropResult.of(item(.pane(t(3))), zone: .edge(.left), shown: t(3), desk: tab) == nil,
                "its own pane's only tab")
        // A pane whole: moved beside, swapped in its desk, its tabs joined from another.
        #expect(PaneDropResult.of(item(.whole(t(2))), zone: .edge(.right), shown: t(3), desk: tab) == .moveHere)
        #expect(PaneDropResult.of(item(.whole(t(2))), zone: .middle, shown: t(3), desk: tab) == .swap)
        #expect(PaneDropResult.of(item(.whole(t(2))), zone: .middle, shown: t(4), desk: other) == .addTabs)
        #expect(PaneDropResult.of(item(.whole(t(2))), zone: .edge(.left), shown: t(2), desk: tab) == nil, "itself")
    }

    @Test func aDeskIsMergedIntoThoseOfItsHostFirst() {
        let services = Services()
        let window = services.window("w")
        let other = SCDestination.with { $0.host = "gpu.example.com"; $0.user = "sam" }
        let onGPU = WindowTab(shell: TerminalHandle(id: 1, destination: other))
        let onBox = desk(.leaf(t(2)), [2], focus: 2)
        let moving = desk(.leaf(t(3)), [3], focus: 3)
        let alsoOnBox = desk(.leaf(t(4)), [4], focus: 4)
        for tab in [onGPU, onBox, moving, alsoOnBox] { window.add(tab) }
        #expect(window.mergeTargets(for: moving).map(\.id) == [onBox.id, alsoOnBox.id, onGPU.id])
    }
}

