//
//  @file        TriggerBookTests.swift
//  @description The user's triggers (TriggerBook.swift): a new book holds sdterm's four defaults, the same on every
//               device; the user's are added after them in the order made; a default is turned off, not removed, here
//               or by another device; a book from before a default existed gains it; and the book survives its file,
//               private to the user.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//

import Foundation
import Testing
@testable import Triggers

struct TriggerBookTests {
    @Test func aNewBookHoldsTheDefaultsTheSameEverywhere() {
        let book = TriggerBook()
        #expect(book.triggers.map(\.name) == ["CUDA out of memory", "Python traceback", "Killed", "Segmentation fault"])
        #expect(book.triggers.allSatisfy { $0.isDefault && $0.isOn && $0.modified == Trigger.unchanged })
        #expect(TriggerBook() == book, "another device makes the same ones")
        #expect(book.active.count == 4)
    }

    @Test func theUsersComeAfterAndDefaultsAreTurnedOffNotRemoved() {
        var book = TriggerBook()
        let mine = Trigger(name: "", pattern: "ERROR")
        book.add(mine)
        #expect(book.triggers.last?.id == mine.id && book[mine.id]?.title == "ERROR")
        book.remove("default-killed")
        #expect(book["default-killed"]?.isOn == false && book.triggers.count == 5)
        #expect(book["default-killed"]!.modified > Trigger.unchanged, "turning it off is a change that syncs")
        #expect(!book.active.contains { $0.id == "default-killed" })
        book.receiveRemoval("default-cuda")
        #expect(book["default-cuda"] != nil)
        book.receiveRemoval(mine.id)
        #expect(book[mine.id] == nil)
        book.remove(mine.id)
        #expect(book.triggers.count == 4)
    }

    @Test func theBookSurvivesItsFileAndGainsNewDefaults() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = TriggerBookStore(url: folder.appendingPathComponent("triggers.json"))
        #expect(store.load() == TriggerBook())
        var book = TriggerBook()
        book.add(Trigger(name: "Disk full", pattern: "No space left on device", highlight: true, notify: false))
        try store.save(book)
        #expect(store.load() == book)
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let older = #"{"triggers":[{"id":"default-cuda","name":"CUDA","pattern":"OOM","highlight":false,"notify":true,"created":0,"modified":5}]}"#
        let read = try JSONDecoder().decode(TriggerBook.self, from: Data(older.utf8))
        #expect(read.triggers.count == 4 && read["default-cuda"]?.pattern == "OOM", "the user's change kept, the rest added")
    }
}
