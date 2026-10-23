//
//  @file        HostBookTests.swift
//  @description The app's hosts (HostBook.swift): what a host is called and where it goes, with ssh's defaults left
//               out; a host saved before a field existed read with it empty, and a choice saved before choices were
//               dated; adding, changing and removing; changes from another device in their order and with their dates;
//               and the book surviving its file, private to the user.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//

import Foundation
import Testing
@testable import Hosts

struct HostBookTests {
    @Test func aHostIsCalledAndGoesWhereItShould() {
        #expect(SavedHost().title == "New Host")
        #expect(!SavedHost().isComplete)
        let nas = SavedHost(address: " nas.local ", user: "me", port: 22)
        #expect(nas.target == "me@nas.local" && nas.title == "me@nas.local" && nas.isComplete)
        #expect(SavedHost(label: "Lab GPU", address: "10.0.0.2", port: 2222).title == "Lab GPU")
        #expect(SavedHost(address: "10.0.0.2", port: 2222).target == "10.0.0.2:2222")
        #expect(!SavedHost(address: "x", port: 70_000).isComplete)
    }

    @Test func anOlderHostIsReadWithItsNewFieldsEmpty() throws {
        let json = #"{"hosts":[{"id":"5D2B7C4E-5B8A-4E57-9A35-2E4C1C0F2A11","address":"box"}]}"#
        let book = try JSONDecoder().decode(HostBook.self, from: Data(json.utf8))
        #expect(book.hosts.count == 1 && book.hosts[0].address == "box" && book.hosts[0].port == 0
                && book.hosts[0].jump.isEmpty && !book.hosts[0].forwardAgent)
        #expect(book.hosts[0].created == Date(timeIntervalSince1970: 0) && book.hosts[0].modified == book.hosts[0].created)
        let choices = #"{"keepShells":{"gpu":true,"nas":false}}"#
        let older = try JSONDecoder().decode(HostBook.self, from: Data(choices.utf8))
        #expect(older.keepsShells(on: "gpu") == true && older.keepsShells(on: "nas") == false)
        #expect(older.keepShells["gpu"]?.modified == Date(timeIntervalSince1970: 0))
    }

    /// Hosts are in the order they were created on any device; a change here is dated now and stays in its place; one
    /// from another device keeps its dates.
    @Test func changesFromAnotherDeviceKeepTheirOrderAndDates() {
        let day = Date(timeIntervalSince1970: 1_700_000_000)  // 2023: before any "now" the test runs at
        var book = HostBook()
        let a = SavedHost(address: "a", created: day, modified: day)
        let c = SavedHost(address: "c", created: day + 20, modified: day + 20)
        book.receive(a)
        book.receive(c)
        let b = SavedHost(address: "b", created: day + 10, modified: day + 10)
        book.receive(b)
        #expect(book.hosts.map(\.address) == ["a", "b", "c"])
        #expect(book[b.id]?.modified == day + 10)

        var changed = a
        changed.label = "Box A"
        book.add(changed)
        #expect(book.hosts.map(\.address) == ["a", "b", "c"] && book[a.id]?.label == "Box A")
        #expect(book[a.id]!.modified > day + 3600 && book[a.id]?.created == day)
        book.update(c.id) { $0.port = 2222 }
        #expect(book[c.id]!.modified > day + 3600)

        book.receiveKeepsShells(KeepChoice(keep: true, modified: day), on: "gpu")
        #expect(book.keepsShells(on: "gpu") == true && book.keepShells["gpu"]?.modified == day)
        book.receiveKeepsShells(nil, on: "gpu")
        #expect(book.keepsShells(on: "gpu") == nil)
    }

    @Test func theBookChangesAndSurvivesItsFile() throws {
        var book = HostBook()
        let a = SavedHost(address: "a"), b = SavedHost(address: "b")
        book.add(a)
        book.add(b)
        book.update(a.id) { $0.jump = "gate"; $0.forwardAgent = true }
        book.remove(b.id)
        #expect(book.hosts.map(\.address) == ["a"] && book[a.id]?.jump == "gate" && book[a.id]?.forwardAgent == true)
        #expect(book.keepsShells(on: "me@a") == nil)
        book.setKeepsShells(true, on: "me@a")
        book.setKeepsShells(false, on: "nas")

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = HostBookStore(url: url)
        #expect(store.load() == HostBook())
        try store.save(book)
        #expect(store.load() == book)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}
