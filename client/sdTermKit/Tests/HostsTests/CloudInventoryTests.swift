//
//  @file        CloudInventoryTests.swift
//  @description A cloud's machines as hosts (CloudInventory.swift, DESIGN.md §6.8): each machine one host, the same on
//               every device; a listing that finds nothing new changes nothing; the address, name and user follow the
//               listing until the user changes them; a machine gone takes its host away; a host the user removed is
//               not listed again; and removing the inventory takes its hosts and group.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//

import Foundation
import Testing
@testable import Hosts

struct CloudInventoryTests {
    private func book() -> (HostBook, CloudInventory) {
        var book = HostBook()
        let group = HostGroup(name: "DigitalOcean", colour: CloudProvider.digitalOcean.colour)
        book.add(group)
        let cloud = CloudInventory(provider: .digitalOcean, name: "DigitalOcean", groupID: group.id)
        book.add(cloud)
        return (book, cloud)
    }

    private let web = ListedMachine(id: "556355773", name: "web-1", address: "203.0.113.10", user: "root", os: "ubuntu")

    @Test func eachMachineIsOneHostTheSameOnEveryDevice() {
        var (book, cloud) = book()
        let (changed, removed) = book.merge([web], into: cloud.id)
        #expect(changed && removed.isEmpty)
        let id = HostBook.hostID(inventory: cloud.id, machine: web.id)
        #expect(id == HostBook.hostID(inventory: cloud.id, machine: web.id), "made the same way on another device")
        #expect(id != HostBook.hostID(inventory: UUID(), machine: web.id), "another account's machine is another host")
        let host = book[id]
        #expect(host?.title == "web-1" && host?.address == "203.0.113.10" && host?.user == "root")
        #expect(host?.os == "ubuntu" && host?.platform == "cloud" && host?.groupID == cloud.groupID)
        #expect(host?.shownKind == .cloud)
        let modified = host?.modified
        #expect(!book.merge([web], into: cloud.id).changed, "a listing that finds nothing new changes nothing")
        #expect(book[id]?.modified == modified)
    }

    @Test func theListingKeepsAHostCurrentWithoutUndoingTheUser() {
        var (book, cloud) = book()
        book.merge([web], into: cloud.id)
        let id = HostBook.hostID(inventory: cloud.id, machine: web.id)
        // The machine renamed and given a new address: the host follows.
        var moved = web
        moved.name = "web-main"
        moved.address = "203.0.113.7"
        book.merge([moved], into: cloud.id)
        #expect(book[id]?.label == "web-main" && book[id]?.address == "203.0.113.7")
        // The user names the host, logs in as someone else and moves it out of the group: that stays.
        book.update(id) {
            $0.label = "Production"
            $0.user = "deploy"
            $0.groupID = nil
            $0.os = "debian"
        }
        moved.name = "web-renamed"
        moved.user = "admin"
        moved.os = "ubuntu"
        book.merge([moved], into: cloud.id)
        #expect(book[id]?.label == "Production" && book[id]?.user == "deploy" && book[id]?.groupID == nil)
        #expect(book[id]?.os == "debian", "what the probe saw stands over what the image says")
        #expect(book[id]?.cloud?.name == "web-renamed")
        // Stopped: no address until it runs again.
        moved.address = ""
        book.merge([moved], into: cloud.id)
        #expect(book[id]?.address == "" && book[id]?.title == "Production")
    }

    @Test func aMachineGoneTakesItsHostAndARemovedHostStaysRemoved() {
        var (book, cloud) = book()
        let db = ListedMachine(id: "777", name: "db", address: "10.0.0.5", user: "root", os: "debian")
        book.merge([web, db], into: cloud.id)
        let dbID = HostBook.hostID(inventory: cloud.id, machine: db.id)
        book.add(SavedForward(hostID: dbID, remotePort: 5432))
        let (_, removed) = book.merge([web], into: cloud.id)
        #expect(removed == [dbID] && book[dbID] == nil && book.forwards.isEmpty)

        let webID = HostBook.hostID(inventory: cloud.id, machine: web.id)
        book.removeFromCloud(webID)
        #expect(book[webID] == nil && book.cloud(cloud.id)?.removed == [web.id])
        #expect(!book.merge([web], into: cloud.id).changed && book[webID] == nil, "not listed again")
    }

    @Test func removingTheInventoryTakesItsHostsAndGroup() throws {
        var (book, cloud) = book()
        let mine = SavedHost(label: "nas", address: "nas.local", groupID: cloud.groupID)
        book.add(mine)
        book.merge([web], into: cloud.id)
        let removed = book.removeCloud(cloud.id)
        #expect(removed == [HostBook.hostID(inventory: cloud.id, machine: web.id)])
        #expect(book.clouds.isEmpty && book.groups.isEmpty)
        #expect(book.hosts.map(\.id) == [mine.id] && book[mine.id]?.groupID == nil, "a host the user put there stays")
        // The book survives its file with its clouds and their hosts.
        var again = self.book()
        again.0.merge([web], into: again.1.id)
        let read = try JSONDecoder().decode(HostBook.self, from: JSONEncoder().encode(again.0))
        #expect(read == again.0 && read.hosts.first?.cloud?.machine == web.id)
    }
}

extension CloudInventoryTests {
    @Test func aMachineAdoptsTheHostTheUserKeepsForIt() {
        var (book, cloud) = book()
        let mine = SavedHost(label: "CalidaLab", address: "203.0.113.10", user: "deploy")
        book.add(mine)
        book.merge([web], into: cloud.id)
        #expect(book.hosts.count == 1, "no second card for the same machine")
        let host = book[mine.id]
        #expect(host?.label == "CalidaLab" && host?.user == "deploy" && host?.groupID == cloud.groupID)
        #expect(host?.cloud?.adopted == true && host?.cloud?.machine == web.id)
        // Listed again: the user's name and user stay, though the listing's differ.
        var renamed = web
        renamed.name = "web-renamed"
        #expect(!book.merge([web], into: cloud.id).changed)
        book.merge([renamed], into: cloud.id)
        #expect(book[mine.id]?.label == "CalidaLab" && book[mine.id]?.user == "deploy")
        // Another device made the machine's own host before it heard of the adoption: one host stays, the user's.
        book.receive(SavedHost(id: HostBook.hostID(inventory: cloud.id, machine: web.id), label: "web-1",
                               address: web.address, user: "root", groupID: cloud.groupID,
                               cloud: CloudOrigin(inventory: cloud.id, machine: web.id, name: "web-1", user: "root")))
        book.merge([web], into: cloud.id)
        #expect(book.hosts.map(\.id) == [mine.id])
        // The droplet destroyed, or the cloud removed: the user's host is let go of, never removed.
        let (_, removed) = book.merge([], into: cloud.id)
        #expect(removed.isEmpty && book[mine.id]?.cloud == nil && book[mine.id]?.label == "CalidaLab")
        book.merge([web], into: cloud.id)
        #expect(book.removeCloud(cloud.id).isEmpty && book[mine.id] != nil && book[mine.id]?.cloud == nil)
    }
}
