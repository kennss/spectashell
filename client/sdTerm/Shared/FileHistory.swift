//
//  @file        FileHistory.swift
//  @description The file manager's undo history (Docs/design/03-FILES.md §2, after SiliconDesk's sdfile
//               `fileops.History`): every change to a host's files the user made — new folders, renames, copies, moves
//               and drops, duplicates, Move to Trash, Put Back, permissions, Compress and Extract — kept with what each
//               item became, and the FileOps that undo and redo it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  One history for the app, shared by every window's file manager, as the Finder's Edit menu is (sdfile.md §2 "One
//  undo history"), at most `limit` changes. A step remembers its host, so it is undone there whichever host a window
//  shows now.
//
//  How each item is undone, as sdfile does it: an item the change made (a copy, a new folder, an archive, what an
//  archive held, an item put back) goes to the Trash, so a redo can put it back; a moved item moves back; an item
//  moved to the Trash is put back; permissions are set back. An item that held a name before a Replace put it in the
//  Trash comes back once the item that took its place is undone, and goes to the Trash again before a redo.
//
//  The work is done one FileOp at a time (`nextUndo`, `nextRedo`), from the step's state, which each op's changes
//  update item by item: an undo that fails part way (an item gone, a place taken) keeps what it did and stays to be
//  tried again, and a second try does only what is left. An op without an error did all its items.
//

import Foundation
import Observation
import SDCoreBridge

/// One item of a change, as the history keeps it.
struct FileStepItem: Equatable {
    enum Kind: Equatable {
        /// An item the change made, at `at`; while undone, it waits in the Trash at `trash`.
        case made(at: String, trash: String)
        /// An item moved or renamed.
        case moved(from: String, to: String)
        /// An item the change put in the Trash, where it is at `trash` while the change stands.
        case trashed(from: String, trash: String)
        /// An item whose permissions changed.
        case mode(path: String, old: UInt32, new: UInt32)
    }

    var kind: Kind
    /// Where a Replace put the item that held this one's place: in the Trash while the change stands; empty when the
    /// change replaced nothing.
    var replacedTrash = ""
    /// The item is back as it was before the change; and the item it replaced is back in its place.
    var undone = false
    var replacedBack = false

    /// Where the item is while the change stands: the place an item it replaced held.
    var place: String {
        switch kind {
        case .made(let at, _): at
        case .moved(_, let to): to
        case .trashed(_, let trash): trash
        case .mode(let path, _, _): path
        }
    }
}

/// One change, with its host, its name in the Edit menu ("Move") and its items.
struct FileStep: Identifiable {
    let id = UUID()
    let title: String
    let destination: SCDestination
    var items: [FileStepItem]

    /// The step for a change done, from the changes the core said it made; nil when it changed nothing. `modes` are
    /// SET_MODE's bits before and after.
    init?(title: String, kind: SCFileOp.Kind, destination: SCDestination, changes: [SCFileChange],
          modes: (old: UInt32, new: UInt32)? = nil) {
        var items: [FileStepItem] = []
        for change in changes {
            let item: FileStepItem.Kind
            switch kind {
            case .trash:
                item = .trashed(from: change.from, trash: change.to)
            case .move, .rename:
                item = .moved(from: change.from, to: change.to)
            case .place:
                item = change.moved ? .moved(from: change.from, to: change.to) : .made(at: change.to, trash: "")
            case .setMode:
                guard let modes else { continue }
                item = .mode(path: change.to, old: modes.old, new: modes.new)
            case .newFolder, .copy, .compress, .extract, .putBack:
                item = .made(at: change.to, trash: "")
            default:
                continue // Delete Immediately and Empty Trash are asked first, and cannot be undone
            }
            items.append(FileStepItem(kind: item, replacedTrash: change.replaced))
        }
        guard !items.isEmpty else { return nil }
        self.title = title
        self.destination = destination
        self.items = items
    }

    /// One FileOp of an undo or a redo: what it sends, and the step's items it is for, in the order of its paths.
    struct Op: Equatable {
        enum Part: Equatable { case main, replaced }
        let kind: SCFileOp.Kind
        let paths: [String]
        let exact: [String]
        let mode: UInt32
        let items: [Int]
        let part: Part
    }

    /// The next FileOp of its undo; nil when it is undone.
    func nextUndo() -> Op? {
        let left = items.indices.filter { !items[$0].undone }
        if let op = Self.op(.trash, left.filter { if case .made = items[$0].kind { true } else { false } }, items,
                            paths: { $0.place }) {
            return op
        }
        let moved = left.filter { if case .moved = items[$0].kind { true } else { false } }
        if !moved.isEmpty {
            return Op(kind: .move, paths: moved.map { items[$0].place }, exact: moved.map { Self.from(items[$0]) },
                      mode: 0, items: moved, part: .main)
        }
        let trashed = left.filter { if case .trashed = items[$0].kind { true } else { false } }
        if !trashed.isEmpty {
            return Op(kind: .putBack, paths: trashed.map { items[$0].place }, exact: trashed.map { Self.from(items[$0]) },
                      mode: 0, items: trashed, part: .main)
        }
        if let index = left.first(where: { if case .mode = items[$0].kind { true } else { false } }),
           case .mode(let path, let old, _) = items[index].kind {
            return Op(kind: .setMode, paths: [path], exact: [], mode: old, items: [index], part: .main)
        }
        let replaced = items.indices.filter {
            items[$0].undone && !items[$0].replacedTrash.isEmpty && !items[$0].replacedBack
        }
        if !replaced.isEmpty {
            return Op(kind: .putBack, paths: replaced.map { items[$0].replacedTrash },
                      exact: replaced.map { items[$0].place }, mode: 0, items: replaced, part: .replaced)
        }
        return nil
    }

    /// The next FileOp of its redo; nil when it is done again.
    func nextRedo() -> Op? {
        let undone = items.indices.filter { items[$0].undone }
        let replaced = undone.filter { !items[$0].replacedTrash.isEmpty && items[$0].replacedBack }
        if let op = Self.op(.trash, replaced, items, paths: { $0.place }, part: .replaced) {
            return op
        }
        let made = undone.filter { if case .made = items[$0].kind { true } else { false } }
        if !made.isEmpty {
            return Op(kind: .putBack, paths: made.map { Self.trash(items[$0]) }, exact: made.map { items[$0].place },
                      mode: 0, items: made, part: .main)
        }
        let moved = undone.filter { if case .moved = items[$0].kind { true } else { false } }
        if !moved.isEmpty {
            return Op(kind: .move, paths: moved.map { Self.from(items[$0]) }, exact: moved.map { items[$0].place },
                      mode: 0, items: moved, part: .main)
        }
        if let op = Self.op(.trash, undone.filter { if case .trashed = items[$0].kind { true } else { false } }, items,
                            paths: { Self.from($0) }) {
            return op
        }
        if let index = undone.first(where: { if case .mode = items[$0].kind { true } else { false } }),
           case .mode(let path, _, let new) = items[index].kind {
            return Op(kind: .setMode, paths: [path], exact: [], mode: new, items: [index], part: .main)
        }
        return nil
    }

    /// Takes what an op of an undo (`undoing`) or a redo did: an op without an error did every item; one with an error
    /// those its changes name.
    mutating func apply(_ op: Op, undoing: Bool, changes: [SCFileChange], failed: Bool) {
        var done: [Int: String] = [:] // item → where it went
        for change in changes {
            if let at = op.paths.firstIndex(of: change.from) { done[op.items[at]] = change.to }
        }
        if !failed {
            for index in op.items where done[index] == nil { done[index] = "" }
        }
        for (index, went) in done {
            switch op.part {
            case .replaced:
                if undoing {
                    items[index].replacedBack = true
                } else {
                    items[index].replacedTrash = went.isEmpty ? items[index].replacedTrash : went
                    items[index].replacedBack = false
                }
            case .main:
                items[index].undone = undoing
                // A trip to the Trash names where the item now waits there.
                switch items[index].kind {
                case .made(let at, let trash) where undoing:
                    items[index].kind = .made(at: at, trash: went.isEmpty ? trash : went)
                case .trashed(let from, let trash) where !undoing:
                    items[index].kind = .trashed(from: from, trash: went.isEmpty ? trash : went)
                default:
                    break
                }
            }
        }
    }

    /// Undone whole: every item back, and every item it replaced back in its place.
    var isUndone: Bool { items.allSatisfy { $0.undone && ($0.replacedTrash.isEmpty || $0.replacedBack) } }

    /// Done whole again.
    var isDone: Bool { items.allSatisfy { !$0.undone && ($0.replacedTrash.isEmpty || !$0.replacedBack) } }

    private static func op(_ kind: SCFileOp.Kind, _ indices: [Int], _ items: [FileStepItem],
                           paths: (FileStepItem) -> String, part: Op.Part = .main) -> Op? {
        guard !indices.isEmpty else { return nil }
        return Op(kind: kind, paths: indices.map { paths(items[$0]) }, exact: [], mode: 0, items: indices, part: part)
    }

    private static func from(_ item: FileStepItem) -> String {
        switch item.kind {
        case .moved(let from, _), .trashed(let from, _): from
        case .made(let at, _): at
        case .mode(let path, _, _): path
        }
    }

    private static func trash(_ item: FileStepItem) -> String {
        if case .made(_, let trash) = item.kind { return trash }
        return ""
    }
}

/// The app's file changes to undo and redo.
@MainActor @Observable
final class FileHistory {
    static let shared = FileHistory()

    /// How many changes it keeps (sdfile's).
    static let limit = 100

    /// The changes to undo, the last first, and to redo.
    private(set) var undoSteps: [FileStep] = []
    private(set) var redoSteps: [FileStep] = []
    /// An undo or a redo is running (in one window; the others wait for it).
    var busy = false

    /// A change was made: it can be undone, and what was undone can no longer be redone.
    func record(_ step: FileStep) {
        undoSteps.append(step)
        if undoSteps.count > Self.limit { undoSteps.removeFirst(undoSteps.count - Self.limit) }
        redoSteps = []
    }

    /// The Edit menu's words: "Undo Move", "Redo Copy".
    var undoTitle: String? { undoSteps.last.map { "Undo " + $0.title } }
    var redoTitle: String? { redoSteps.last.map { "Redo " + $0.title } }

    var canUndo: Bool { !busy && !undoSteps.isEmpty }
    var canRedo: Bool { !busy && !redoSteps.isEmpty }

    /// The step an undo works on, updated as its ops end; it goes to the redo list once undone whole.
    func updateUndo(_ step: FileStep) {
        guard let index = undoSteps.lastIndex(where: { $0.id == step.id }) else { return }
        if step.isUndone {
            undoSteps.remove(at: index)
            redoSteps.append(step)
        } else {
            undoSteps[index] = step
        }
    }

    /// The step a redo works on: back on the undo list once done whole.
    func updateRedo(_ step: FileStep) {
        guard let index = redoSteps.lastIndex(where: { $0.id == step.id }) else { return }
        if step.isDone {
            redoSteps.remove(at: index)
            undoSteps.append(step)
        } else {
            redoSteps[index] = step
        }
    }
}
