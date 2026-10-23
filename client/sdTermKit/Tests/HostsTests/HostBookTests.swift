//
//  @file        HostBookTests.swift
//  @description The app's hosts (HostBook.swift): what a host is called and where it goes, with ssh's defaults left
//               out; a host saved before a field existed read with it empty; adding, changing and removing; and the
//               book surviving its file, private to the user.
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
