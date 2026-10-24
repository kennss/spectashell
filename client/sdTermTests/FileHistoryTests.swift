//
//  @file        FileHistoryTests.swift
//  @description The file manager's undo history (FileHistory.swift): each kind of change kept with what its items
//               became; the FileOps that undo and redo it, in their order (an item that replaced another undone before
//               that one is put back, and that one trashed again before the redo); an undo that fails part way doing
//               only what is left when tried again; the history's lists and limit.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-24
//

import Foundation
import Testing
import SDCoreBridge
@testable import sdTerm

@MainActor
struct FileHistoryTests {
    private let box = SCDestination.with { $0.host = "box" }

    private func change(_ from: String, _ to: String, moved: Bool = false, replaced: String = "") -> SCFileChange {
        SCFileChange.with {
            $0.from = from
            $0.to = to
            $0.moved = moved
            $0.replaced = replaced
        }
    }

    @Test func aMoveIsUndoneBackAndWhatItReplacedComesBackAfter() throws {
        var step = try #require(FileStep(title: "Move", kind: .move, destination: box, changes: [
            change("/out/a.png", "/sorted/a.png", moved: true, replaced: "/trash/a.png"),
            change("/out/b.png", "/sorted/b.png", moved: true),
        ]))
        // Undo: the items move back, then the item a.png replaced comes back to its place.
        let back = try #require(step.nextUndo())
        #expect(back == FileStep.Op(kind: .move, paths: ["/sorted/a.png", "/sorted/b.png"],
                                    exact: ["/out/a.png", "/out/b.png"], mode: 0, items: [0, 1], part: .main))
        step.apply(back, undoing: true, changes: [change("/sorted/a.png", "/out/a.png", moved: true),
                                                  change("/sorted/b.png", "/out/b.png", moved: true)], failed: false)
        let restore = try #require(step.nextUndo())
        #expect(restore == FileStep.Op(kind: .putBack, paths: ["/trash/a.png"], exact: ["/sorted/a.png"], mode: 0,
                                       items: [0], part: .replaced))
        step.apply(restore, undoing: true, changes: [change("/trash/a.png", "/sorted/a.png", moved: true)], failed: false)
        #expect(step.nextUndo() == nil && step.isUndone)
        // Redo: the item put back goes to the Trash again first, then the items move.
        let again = try #require(step.nextRedo())
        #expect(again == FileStep.Op(kind: .trash, paths: ["/sorted/a.png"], exact: [], mode: 0, items: [0], part: .replaced))
        step.apply(again, undoing: false, changes: [change("/sorted/a.png", "/trash/a.png 2", moved: true)], failed: false)
        #expect(step.items[0].replacedTrash == "/trash/a.png 2")
        let forth = try #require(step.nextRedo())
        #expect(forth.kind == .move && forth.paths == ["/out/a.png", "/out/b.png"] && forth.exact == ["/sorted/a.png", "/sorted/b.png"])
        step.apply(forth, undoing: false, changes: [], failed: false)
        #expect(step.nextRedo() == nil && step.isDone)
    }

    @Test func aCopyIsUndoneToTheTrashAndRedoneFromThere() throws {
        var step = try #require(FileStep(title: "Copy", kind: .copy, destination: box, changes: [
            change("/out/a.png", "/keep/a 2.png"),
        ]))
        let undo = try #require(step.nextUndo())
        #expect(undo.kind == .trash && undo.paths == ["/keep/a 2.png"])
        step.apply(undo, undoing: true, changes: [change("/keep/a 2.png", "/trash/a 2.png", moved: true)], failed: false)
        #expect(step.isUndone && step.items[0].kind == .made(at: "/keep/a 2.png", trash: "/trash/a 2.png"))
        let redo = try #require(step.nextRedo())
        #expect(redo == FileStep.Op(kind: .putBack, paths: ["/trash/a 2.png"], exact: ["/keep/a 2.png"], mode: 0,
                                    items: [0], part: .main))
    }

    @Test func aDropKeepsWhichItemsMovedAndWhichWereCopied() throws {
        let step = try #require(FileStep(title: "Move", kind: .place, destination: box, changes: [
            change("/here/a.png", "/to/a.png", moved: true),
            change("/disk/b.png", "/to/b.png"),
        ]))
        #expect(step.items.map(\.kind) == [.moved(from: "/here/a.png", to: "/to/a.png"), .made(at: "/to/b.png", trash: "")])
        // The copy goes to the Trash first, then the moved item moves back.
        #expect(step.nextUndo()?.kind == .trash && step.nextUndo()?.paths == ["/to/b.png"])
    }

    @Test func anUndoThatFailsPartWayDoesWhatIsLeftWhenTriedAgain() throws {
        var step = try #require(FileStep(title: "Move to Trash", kind: .trash, destination: box, changes: [
            change("/out/1.png", "/trash/1.png", moved: true),
            change("/out/2.png", "/trash/2.png", moved: true),
            change("/out/3.png", "/trash/3.png", moved: true),
        ]))
        let first = try #require(step.nextUndo())
        #expect(first.kind == .putBack && first.exact == ["/out/1.png", "/out/2.png", "/out/3.png"])
        // 1.png came back; 2.png's place was taken, and the op stopped.
        step.apply(first, undoing: true, changes: [change("/trash/1.png", "/out/1.png", moved: true)], failed: true)
        #expect(!step.isUndone)
        let again = try #require(step.nextUndo())
        #expect(again.paths == ["/trash/2.png", "/trash/3.png"] && again.items == [1, 2])
    }

    @Test func permissionsAreSetBackAndAgain() throws {
        var step = try #require(FileStep(title: "Change Permissions", kind: .setMode, destination: box,
                                         changes: [change("/run.sh", "/run.sh")], modes: (0o644, 0o755)))
        let undo = try #require(step.nextUndo())
        #expect(undo.kind == .setMode && undo.mode == 0o644)
        step.apply(undo, undoing: true, changes: [], failed: false)
        #expect(step.nextRedo()?.mode == 0o755)
    }

    @Test func nothingChangedIsNoStepAndDeletingIsNeverOne() {
        #expect(FileStep(title: "Copy", kind: .copy, destination: box, changes: []) == nil)
        #expect(FileStep(title: "Delete", kind: .delete, destination: box, changes: [change("/trash/a", "")]) == nil)
    }

    @Test func theHistoryKeepsItsLimitAndARedoGoesWithANewChange() throws {
        let history = FileHistory()
        for n in 0..<(FileHistory.limit + 5) {
            history.record(try #require(FileStep(title: "Copy \(n)", kind: .copy, destination: box,
                                                 changes: [change("/a", "/b \(n)")])))
        }
        #expect(history.undoSteps.count == FileHistory.limit && history.undoTitle == "Undo Copy \(FileHistory.limit + 4)")
        var step = try #require(history.undoSteps.last)
        let op = try #require(step.nextUndo())
        step.apply(op, undoing: true, changes: [], failed: false)
        history.updateUndo(step)
        #expect(history.redoTitle == "Redo Copy \(FileHistory.limit + 4)" && history.canRedo)
        history.record(try #require(FileStep(title: "Rename", kind: .rename, destination: box,
                                             changes: [change("/x", "/y", moved: true)])))
        #expect(!history.canRedo && history.undoTitle == "Undo Rename")
    }
}
