//
//  @file        HostBookTests.swift
//  @description The app's hosts (HostBook.swift): what a host is called and where it goes, with ssh's defaults left
//               out; a host saved before a field existed read with it empty, and a choice saved before choices were
//               dated; adding, changing and removing; changes from another device in their order and with their dates;
//               kinds, colours and groups (a group's Through for its hosts, a removed group leaving its hosts); the
//               devices' public keys, one record per device, the later winning; which devices are approved — the
//               first of all and those before it, then by an approved one — and the keys taken off the hosts, revoked
//               for good whatever the device writes; a device installed again under a new id, one device still approved;
//               and the book surviving its file, private to the user.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-27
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

    @Test func eachDeviceIsOneRecordTheLaterWinning() throws {
        var book = HostBook()
        let made = Date(timeIntervalSince1970: 500)
        func own(_ name: String) -> Bool {
            book.setOwnDevice(deviceID: "mac", deviceName: name, listingKey: "ecdsa-sha2-nistp256 AAAAmac listing",
                              loginKey: "ecdsa-sha2-nistp256 AAAAmac login", loginKeyMade: made)
        }
        let added = own("MacBook Pro"), again = own("MacBook Pro"), renamed = own("Studio")
        #expect(added && !again, "the same keys under the same name are no change")
        #expect(renamed, "a renamed device is a change")
        book.receive(UserDevice(deviceID: "ipad", deviceName: "iPad Pro", listingKey: "ecdsa-sha2-nistp256 AAAAipad",
                                modified: Date(timeIntervalSince1970: 2000)))
        book.receive(UserDevice(deviceID: "ipad", deviceName: "iPad Pro", listingKey: "ecdsa-sha2-nistp256 AAAAold",
                                modified: Date(timeIntervalSince1970: 1000)))
        #expect(book.devices.map(\.listingKey) == ["ecdsa-sha2-nistp256 AAAAipad", "ecdsa-sha2-nistp256 AAAAmac listing"],
                "an earlier record does not replace a later one, and each device has one")
        #expect(book.devices.first { $0.deviceID == "mac" }?.deviceName == "Studio")
        #expect(book.devices.first { $0.deviceID == "mac" }?.loginKey == "ecdsa-sha2-nistp256 AAAAmac login")
        let read = try JSONDecoder().decode(HostBook.self, from: JSONEncoder().encode(book))
        #expect(read.devices == book.devices)
        book.removeDevice("ipad")
        #expect(book.devices.map(\.deviceID) == ["mac"])
        #expect((try? JSONDecoder().decode(HostBook.self, from: Data(#"{"hosts":[]}"#.utf8)))?.devices == [])
    }

    /// A book saved before 2026-10-27 named the devices "listingKeys", each listing key "key": read as devices.
    @Test func aBookOfListingKeysReadsAsDevices() throws {
        let json = #"{"hosts":[],"listingKeys":[{"deviceID":"ipad","deviceName":"iPad","key":"ecdsa-sha2-nistp256 AAAAi","#
            + #""modified":800000000}]}"#
        let book = try JSONDecoder().decode(HostBook.self, from: Data(json.utf8))
        #expect(book.devices.map(\.listingKey) == ["ecdsa-sha2-nistp256 AAAAi"] && book.devices.first?.loginKey == "")
    }

    private func device(_ id: String, _ key: String) -> UserDevice {
        UserDevice(deviceID: id, deviceName: id, listingKey: "ecdsa-sha2-nistp256 \(key)listing \(id)",
                   loginKey: "ecdsa-sha2-nistp256 \(key)login \(id)")
    }

    /// The first device of all approves itself and every device already in the book, whose listing keys went on hosts
    /// before approvals were kept (06-SYNC.md §1); once any device is approved, none is approved that way again.
    @Test func theFirstDeviceApprovesItselfAndTheDevicesThatCameBefore() {
        var book = HostBook()
        for (id, key) in [("mac", "M"), ("ipad", "I")] { book.receive(device(id, key)) }
        #expect(book.listingKeyLines.isEmpty, "no device is approved yet")
        let first = book.approveAsFirst("mac", named: "Mac")
        #expect(first)
        #expect(book.listingKeyLines.count == 2)
        book.receive(device("iphone", "P"))
        let again = book.approveAsFirst("iphone", named: "iPhone")
        #expect(!again, "a device that comes after waits")
        #expect(book.standing(of: device("iphone", "P")) == .waiting)
    }

    /// A device waits until an approved one approves it, and its listing key goes on hosts from then on; approval is of
    /// its keys, so keys made anew wait again.
    @Test func aNewDeviceWaitsUntilApprovedAndNewKeysWaitAgain() {
        var book = HostBook()
        book.receive(device("mac", "M"))
        book.approveAsFirst("mac", named: "Mac")
        book.receive(device("ipad", "I"))
        let approved = book.approve("ipad", by: "mac", named: "Mac")
        #expect(approved)
        #expect(book.listingKeyLines.contains(device("ipad", "I").listingKey))
        guard case .approved(let approval) = book.standing(of: device("ipad", "I")) else {
            Issue.record("not approved")
            return
        }
        #expect(approval.approvedBy == "Mac")
        book.setOwnDevice(deviceID: "ipad", deviceName: "ipad", listingKey: "ecdsa-sha2-nistp256 Jlisting ipad",
                          loginKey: "ecdsa-sha2-nistp256 Jlogin ipad", loginKeyMade: nil)
        #expect(book.standing(of: book.devices.first { $0.deviceID == "ipad" }!) == .waiting)
    }

    /// A device taken off the hosts has its keys revoked for good: renamed, or back under a new id with the same keys —
    /// the app installed again keeps its Keychain — it stays so, and is not approved; with new keys it waits. (Its
    /// record held "taken off" at first, and a rename written after the removal undid it.)
    @Test func aRevokedKeyStaysRevokedWhateverTheDeviceWritesAndNewKeysWait() {
        var book = HostBook()
        book.receive(device("mac", "M"))
        book.approveAsFirst("mac", named: "Mac")
        book.receive(device("ipad", "I"))
        book.approve("ipad", by: "mac", named: "Mac")
        let revoked = book.revoke("ipad", by: "mac", named: "Mac"), again = book.revoke("ipad", by: "mac", named: "Mac")
        #expect(revoked && !again)
        #expect(book.revokedBlobs.sorted() == ["Ilisting", "Ilogin"])
        #expect(book.listingKeyLines == [device("mac", "M").listingKey])
        book.setOwnDevice(deviceID: "ipad", deviceName: "renamed", listingKey: device("ipad", "I").listingKey,
                          loginKey: device("ipad", "I").loginKey, loginKeyMade: nil)
        guard case .revoked(let key) = book.standing(of: book.devices.first { $0.deviceID == "ipad" }!) else {
            Issue.record("a rename undid the removal")
            return
        }
        #expect(key.revokedBy == "Mac")
        let reinstalled = device("ipad-again", "I")
        book.receive(reinstalled)
        let approvedAgain = book.approve("ipad-again", by: "mac", named: "Mac")
        #expect(!approvedAgain, "revoked keys are never approved")
        book.receive(device("ipad-new", "N"))
        #expect(book.standing(of: device("ipad-new", "N")) == .waiting)
    }

    /// A device installed again by a build that kept its id in the app's defaults came back with its Keychain keys under
    /// a new id (2026-11-27: the M5 iPad, approved under its old id and waiting under its new one). Its keys stay
    /// approved under the new id, and its record drops the old one, here and when the old one comes from iCloud after;
    /// another device's record, with keys of its own, stays.
    @Test func aDeviceInstalledAgainIsOneDeviceStillApproved() {
        var book = HostBook()
        book.receive(device("mac", "M"))
        book.approveAsFirst("mac", named: "Mac")
        book.receive(device("ipad-old", "I"))
        book.approve("ipad-old", by: "mac", named: "Mac")
        let again = device("ipad-new", "I")
        #expect(book.standing(of: again) != .waiting, "its keys were approved, under whatever id")
        let changed = book.setOwnDevice(deviceID: "ipad-new", deviceName: "iPad", listingKey: again.listingKey,
                                        loginKey: again.loginKey, loginKeyMade: nil)
        #expect(changed)
        #expect(book.devices.map(\.deviceID) == ["ipad-new", "mac"], "its former self went; the Mac stayed")
        #expect(book.listingKeyLines.sorted() == [device("mac", "M").listingKey, again.listingKey].sorted())
        let approved = book.approve("ipad-new", by: "mac", named: "Mac")
        #expect(!approved, "nothing waits to be approved")
        book.receive(device("ipad-old", "I"))
        let dropped = book.dropFormerSelves(of: "ipad-new"), none = book.dropFormerSelves(of: "ipad-new")
        #expect(dropped && !none)
        #expect(book.devices.map(\.deviceID) == ["ipad-new", "mac"])
        let unchanged = book.setOwnDevice(deviceID: "ipad-new", deviceName: "iPad", listingKey: again.listingKey,
                                          loginKey: again.loginKey, loginKeyMade: nil)
        #expect(!unchanged, "the same record, with no former self, is no change")
    }

    /// Starting over, for a user with no approved device at hand, revokes every other device's keys and approves this
    /// one; a device whose own keys are revoked cannot start over until it has new ones.
    @Test func startingOverRevokesTheOthersAndApprovesThisOne() {
        var book = HostBook()
        book.receive(device("lost", "L"))
        book.approveAsFirst("lost", named: "Lost")
        book.receive(device("new", "N"))
        let started = book.startOver("new", named: "New")
        #expect(started)
        #expect(book.listingKeyLines == [device("new", "N").listingKey])
        if case .revoked = book.standing(of: device("lost", "L")) {} else { Issue.record("the lost device stays") }
        let back = book.startOver("lost", named: "Lost")
        #expect(!back, "a device whose keys are revoked does not start over")
    }

    /// A book saved before consoles reads every host as SSH; a console's fields come back as written, and a telnet
    /// host and a serial port are named and found complete by their own fields (02-CONNECTIONS.md §6).
    @Test func consolesAreHostsOfTheirOwnConnection() throws {
        let old = try JSONDecoder().decode(SavedHost.self, from: Data(#"{"id":"\#(UUID().uuidString)","address":"nas"}"#.utf8))
        #expect(old.connection == .ssh && old.serial == nil && old.through == nil && old.throughMachine.isEmpty)

        let port = SavedHost(connection: .serial, serial: SerialSettings(device: "/dev/cu.usbserial-110", speed: 921_600),
                             throughMachine: "9f3c")
        let back = try JSONDecoder().decode(SavedHost.self, from: JSONEncoder().encode(port))
        #expect(back == port && back.isComplete && back.title == "/dev/cu.usbserial-110")
        #expect(back.serial?.framing == "8N1")
        #expect(back.serial?.arguments == ["serial", "--speed", "921600", "--data", "8", "--parity", "none", "--stop", "1",
                                           "--flow", "none", "/dev/cu.usbserial-110"])
        #expect(!SavedHost(connection: .serial, serial: SerialSettings()).isComplete)

        let telnet = SavedHost(address: "10.0.0.5", connection: .telnet)
        #expect(telnet.title == "10.0.0.5" && telnet.telnetPort == 23 && telnet.isComplete)
        var other = telnet
        other.port = 2003
        #expect(other.title == "10.0.0.5:2003" && other.telnetPort == 2003)
    }
}
