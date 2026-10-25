//
//  @file        HostBookTests.swift
//  @description The app's hosts (HostBook.swift): what a host is called and where it goes, with ssh's defaults left
//               out; a host saved before a field existed read with it empty, and a choice saved before choices were
//               dated; adding, changing and removing; changes from another device in their order and with their dates;
//               kinds, colours and groups (a group's Through for its hosts, a removed group leaving its hosts); the
//               devices' listing keys, one per device, the later winning; and the book surviving its file, private to
//               the user.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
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

    @Test func kindsColoursAndGroups() {
        var host = SavedHost(label: "box", address: "10.0.0.2")
        #expect(host.shownKind == .other && host.shownColour == .hue(311))
        host.system = "Linux"
        #expect(host.shownKind == .linux && host.shownColour == .hue(242))
        host.kind = .nas
        host.colour = .gray
        #expect(host.shownKind == .nas && host.shownColour == .gray)
        #expect(Set(HostKind.allCases.map(\.colour)).count == HostKind.allCases.count, "no two kinds share a colour")

        var book = HostBook()
        let work = HostGroup(name: "Work", colour: .hue(250), jump: "bastion")
        book.add(work)
        host.groupID = work.id
        book.add(host)
        var own = SavedHost(address: "db", jump: "gate", groupID: work.id)
        book.add(own)
        #expect(book.jump(for: book[host.id]!) == "bastion" && book.jump(for: own) == "gate")
        #expect(book.hosts(in: work.id).count == 2)
        book.noteSystem(SeenSystem(system: "Darwin", platform: ""), of: own.id)
        own = book[own.id]!
        #expect(own.system == "Darwin" && own.shownKind == .macOS)
        // A NAS says only "Linux" of its system; its platform says what it is (2026-10-24: its tile said L).
        book.noteSystem(SeenSystem(system: "Linux", platform: "nas", os: "synology"), of: own.id)
        own = book[own.id]!
        #expect(own.platform == "nas" && own.os == "synology" && own.shownKind == .nas)
        // A probe that did not run (no os) leaves what was seen before.
        book.noteSystem(SeenSystem(system: "Linux", platform: ""), of: own.id)
        #expect(book[own.id]!.platform == "nas" && book[own.id]!.os == "synology")
        // The machine it is is kept, and one not read leaves it.
        book.noteSystem(SeenSystem(system: "Linux", platform: "nas", os: "synology", machine: "m1"), of: own.id)
        book.noteSystem(SeenSystem(system: "Linux", platform: "nas", os: "synology"), of: own.id)
        #expect(book[own.id]!.machine == "m1")
        #expect(HostKind(system: "Linux", platform: "") == .linux && HostKind(system: "Linux", platform: "gpu") == .gpu)
        #expect(HostKind(system: "Linux", platform: "other") == .linux, "only the probe's words name a platform")
        #expect(HostKind(system: "FreeBSD", platform: "") == nil)

        // A removed group leaves its hosts, without one.
        book.removeGroup(work.id)
        #expect(book.groups.isEmpty && book.hosts.allSatisfy { $0.groupID == nil } && book.jump(for: book[host.id]!) == "")
    }

    @Test func aHostNotInTheBookIsRememberedAsSeenAndAKindNotKnownReadsAsAutomatic() throws {
        var book = HostBook()
        let first = book.noteSeen(SeenSystem(system: "Linux", platform: "gpu"), of: "kennt@gpu")
        let again = book.noteSeen(SeenSystem(system: "Linux", platform: "gpu"), of: "kennt@gpu")
        let empty = book.noteSeen(SeenSystem(system: "", platform: ""), of: "nas")
        #expect(first && !again && !empty, "noted once; unchanged and nothing read are not")
        book.noteSeen(SeenSystem(system: "Linux", platform: "gpu", os: "ubuntu", machine: "m2"), of: "kennt@gpu")
        book.noteSeen(SeenSystem(system: "Linux", platform: ""), of: "kennt@gpu")
        #expect(book.seen["kennt@gpu"]?.machine == "m2", "a machine not read leaves the one seen")
        let data = try JSONEncoder().encode(book)
        #expect(try JSONDecoder().decode(HostBook.self, from: data).seen["kennt@gpu"]?.kind == .gpu)

        // A later build's kind, synced here, is automatic rather than the host lost.
        let later = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","address":"x","kind":"mainframe","system":"Linux"}"#
        let host = try JSONDecoder().decode(SavedHost.self, from: Data(later.utf8))
        #expect(host.kind == nil && host.shownKind == .linux)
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

    @Test func forwardsBelongToTheirHost() {
        var book = HostBook()
        let gpu = SavedHost(label: "gpu", address: "10.0.0.2")
        let nas = SavedHost(label: "nas", address: "nas.local")
        book.add(gpu)
        book.add(nas)
        let comfy = SavedForward(hostID: gpu.id, remotePort: 8188, label: "ComfyUI")
        let board = SavedForward(hostID: gpu.id, remotePort: 6006, localPort: 16006)
        book.add(comfy)
        book.add(board)
        book.add(SavedForward(hostID: nas.id, remotePort: 5000))
        #expect(book.forwards(of: gpu.id).map(\.remotePort) == [8188, 6006])
        #expect(comfy.wantedHere == 8188 && board.wantedHere == 16006)
        #expect(!SavedForward(hostID: gpu.id, remotePort: 0).isComplete && comfy.isComplete)
        book.removeForward(board.id)
        #expect(book.forwards(of: gpu.id).map(\.id) == [comfy.id])
        book.remove(gpu.id)
        #expect(book.forwards.map(\.remotePort) == [5000], "a removed host takes its forwards")
        let json = #"{"hosts":[]}"#
        #expect((try? JSONDecoder().decode(HostBook.self, from: Data(json.utf8)))?.forwards == [])
    }

    @Test func favouritesBelongToTheirHostOnce() {
        var book = HostBook()
        let gpu = SavedHost(label: "gpu", address: "10.0.0.2")
        let nas = SavedHost(label: "nas", address: "nas.local")
        book.add(gpu)
        book.add(nas)
        let outputs = SavedFavourite(hostID: gpu.id, path: "/home/kennt/ComfyUI/output")
        book.add(outputs)
        book.add(SavedFavourite(hostID: gpu.id, path: "/home/kennt/ComfyUI/output"))
        book.add(SavedFavourite(hostID: gpu.id, path: "/"))
        book.add(SavedFavourite(hostID: nas.id, path: "/volume1/photo"))
        #expect(book.favourites(of: gpu.id).map(\.name) == ["output", "/"], "a folder is a favourite once")
        book.removeFavourite(outputs.id)
        #expect(book.favourites(of: gpu.id).map(\.path) == ["/"])
        book.remove(gpu.id)
        #expect(book.favourites.map(\.path) == ["/volume1/photo"], "a removed host takes its favourites")
        let json = #"{"hosts":[]}"#
        #expect((try? JSONDecoder().decode(HostBook.self, from: Data(json.utf8)))?.favourites == [])
    }

    @Test func eachDeviceHasOneListingKeyTheLaterWinning() throws {
        var book = HostBook()
        let added = book.setListingKey(deviceID: "mac", deviceName: "MacBook Pro", key: "ecdsa-sha2-nistp256 AAAAmac one")
        let again = book.setListingKey(deviceID: "mac", deviceName: "MacBook Pro", key: "ecdsa-sha2-nistp256 AAAAmac one")
        let renamed = book.setListingKey(deviceID: "mac", deviceName: "Studio", key: "ecdsa-sha2-nistp256 AAAAmac one")
        #expect(added && !again, "the same key under the same name is no change")
        #expect(renamed, "a renamed device is a change")
        let ipad = DeviceListingKey(deviceID: "ipad", deviceName: "iPad Pro", key: "ecdsa-sha2-nistp256 AAAAipad",
                                    modified: Date(timeIntervalSince1970: 2000))
        book.receive(ipad)
        book.receive(DeviceListingKey(deviceID: "ipad", deviceName: "iPad Pro", key: "ecdsa-sha2-nistp256 AAAAold",
                                      modified: Date(timeIntervalSince1970: 1000)))
        #expect(book.listingKeys.map(\.key) == ["ecdsa-sha2-nistp256 AAAAipad", "ecdsa-sha2-nistp256 AAAAmac one"],
                "an earlier key does not replace a later one, and each device has one")
        #expect(book.listingKeys.first { $0.deviceID == "mac" }?.deviceName == "Studio")
        let read = try JSONDecoder().decode(HostBook.self, from: JSONEncoder().encode(book))
        #expect(read.listingKeys == book.listingKeys)
        book.removeListingKey("ipad")
        #expect(book.listingKeys.map(\.deviceID) == ["mac"])
        #expect((try? JSONDecoder().decode(HostBook.self, from: Data(#"{"hosts":[]}"#.utf8)))?.listingKeys == [])
    }
}
