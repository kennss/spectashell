//
//  @file        HostRemovalTests.swift
//  @description Removing a host as the user asks to, from its card's menu or its editor (ConnectModel.removeHost): a
//               cloud's host stays removed when its cloud is listed again, and its confirmation says so; a host the
//               user added is removed, with the plain confirmation.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-29
//  @lastUpdated 2026-10-29
//
//  Until 2026-10-28 the editors removed a cloud's host with ConnectModel.remove, and its cloud's next listing brought
//  it back; only the card's menu kept it removed.
//

import Foundation
import Hosts
import Testing
@testable import sdTerm

@MainActor
struct HostRemovalTests {
    @Test func aCloudsHostStaysRemovedWhenItsCloudIsListedAgain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        var book = HostBook()
        let group = HostGroup(name: "DigitalOcean", colour: CloudProvider.digitalOcean.colour)
        book.add(group)
        let cloud = CloudInventory(provider: .digitalOcean, name: "DigitalOcean", groupID: group.id)
        book.add(cloud)
        let web = ListedMachine(id: "556355773", name: "web-1", address: "203.0.113.10", user: "root", os: "ubuntu")
        book.merge([web], into: cloud.id)
        let mine = SavedHost(label: "NAS", address: "192.168.1.105", user: "kennt")
        book.add(mine)
        try HostBookStore(url: url).save(book)

        let connect = ConnectModel(store: HostBookStore(url: url))
        let host = try #require(connect.book[HostBook.hostID(inventory: cloud.id, machine: web.id)])
        #expect(connect.removalNote(host).contains("not listed from DigitalOcean again"))
        connect.removeHost(host)
        connect.merge([web], into: cloud.id)
        #expect(connect.book[host.id] == nil, "the cloud's listing brought the removed host back")

        #expect(connect.removalNote(mine) == "It is removed on all your devices. Shells running there keep running.")
        connect.removeHost(mine)
        #expect(connect.book[mine.id] == nil)
    }
}
