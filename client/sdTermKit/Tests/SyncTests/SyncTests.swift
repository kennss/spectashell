//
//  @file        SyncTests.swift
//  @description What syncs and how it is weighed (SyncedItem.swift, SyncLedger.swift), without CloudKit's servers:
//               each kind (snippets, a key's trust and clouds among them) written to its record and read back under the same
//               name on every device; what is sent; a
//               record from another device taken, or this device's later change kept; deletions both ways; a read of
//               the whole zone catching up on a missed change and a deletion while leaving alone what changed during
//               it; and the ledger surviving its file, private to the user. Teams' zones (SyncZone, DESIGN.md §6.9):
//               named after their group and their owner, a record of one under the same name as in the user's own,
//               and a team's ledger kept in a file of its own that names its zone, found again at the next start.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-26
//
//  Records "from the server" carry a change tag, which only CloudKit's server sets: `serverRecord` writes one into a
//  record's system fields as CKRecord archives them (under "ETag", read back as recordChangeTag).
//

import CloudKit
import Foundation
import Testing
@testable import Hosts
@testable import Snippets
@testable import Triggers
@testable import Sync

/// Writes `tag` as the change tag of the records it archives.
private final class TaggingArchiver: NSKeyedArchiver {
    var tag = ""

    override func encode(_ object: Any?, forKey key: String) {
        super.encode(key == "ETag" ? tag as NSString : object, forKey: key)
    }
}

/// `item`'s record as the server would send it, at change tag `tag`.
private func serverRecord(_ item: SyncedItem, tag: String) -> CKRecord {
    let archiver = TaggingArchiver(requiringSecureCoding: true)
    archiver.tag = tag
    item.record(on: nil).encodeSystemFields(with: archiver)
    archiver.finishEncoding()
    return item.record(on: SyncedItem.record(systemFields: archiver.encodedData))
}

private let day = Date(timeIntervalSince1970: 1_700_000_000)   // 2023: before any "now" the tests run at

private func host(_ address: String, modified: Date = day, id: UUID = UUID()) -> SavedHost {
    SavedHost(id: id, label: "L", address: address, user: "me", port: 2222, jump: "gate", forwardAgent: true,
              created: day, modified: modified)
}

struct SyncTests {
    @Test func eachKindIsItsRecordAndBackUnderOneName() {
        let items: [SyncedItem] = [
            .host(host("nas")),
            .keepShells(host: "me@[fe80::1]:2222", choice: KeepChoice(keep: true, modified: day)),
            .hostKey(TrustedKey(host: "[nas]:2222", key: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA"), trust: nil),
            // With what it was seen to be beyond its system: a record without it brought the NAS back as Linux
            // (2026-10-25).
            .host(SavedHost(label: "nas", address: "nas.local", created: day, modified: day, kind: .nas, system: "Linux",
                            platform: "nas", os: "synology", colour: .gray, groupID: UUID())),
            // With the machine it was seen to be, so another device knows it by another address (2026-10-25).
            .host(SavedHost(label: "CalidaLab", address: "203.0.113.10", user: "root", created: day, modified: day,
                            system: "Linux", platform: "cloud", os: "ubuntu", machine: "9dcc4a10669d8125b1b4a8fcfdc683ee")),
            .group(HostGroup(name: "Work", colour: .hue(250), jump: "bastion", created: day, modified: day)),
            .hostKey(TrustedKey(host: "gpu", key: "ssh-ed25519 AAAAB"), trust: KeyTrust(trusted: day, device: "Kennt's iPad")),
            .snippet(Snippet(name: "Watch GPU", text: "watch -n1 \\\n  nvidia-smi", pressReturn: false,
                             hosts: [.saved(UUID()), .named("lab")], group: "GPU", order: 2.5, created: day, modified: day)),
            .trigger(Trigger.defaults[0]),
            .forward(SavedForward(hostID: UUID(), remotePort: 8188, localPort: 18188, label: "ComfyUI",
                                  startsWithConnection: false, created: day, modified: day)),
            .trigger(Trigger(name: "Disk full", pattern: "No space left", highlight: false, notify: true, created: day,
                             modified: day)),
            .favourite(SavedFavourite(hostID: UUID(), path: "/home/kennt/ComfyUI/output", created: day, modified: day)),
            .listingKey(DeviceListingKey(deviceID: "6F9619FF-8B86-D011", deviceName: "iPad Pro 11-inch (M5)",
                                         key: "ecdsa-sha2-nistp256 AAAAE2 SpectaShell listing on iPad", modified: day)),
            // A cloud and one of its machines; its credentials are never a record (DESIGN.md §6.8).
            .cloud(CloudInventory(provider: .aws, name: "AWS work", groupID: UUID(), user: "ubuntu", privateAddresses: true,
                                  regions: ["eu-west-1", "us-east-1"], removed: ["i-0abc"], created: day, modified: day)),
            .host(SavedHost(label: "web-1", address: "203.0.113.7", user: "root", created: day, modified: day,
                            platform: "cloud", os: "ubuntu", groupID: UUID(),
                            cloud: CloudOrigin(inventory: UUID(), machine: "556355773", name: "web-1", user: "root", adopted: true))),
        ]
        for item in items {
            let record = serverRecord(item, tag: "t1")
            #expect(SyncedItem(record) == item)
            #expect(record.recordID.zoneID == SyncZone.personal.zoneID && record.recordID.recordName == item.name)
            #expect(item.name.utf8.count <= 255 && item.name.allSatisfy(\.isASCII))
        }
        // An empty list is no field, which CloudKit could not make from it; read back, it is empty.
        let bare = SyncedItem.cloud(CloudInventory(provider: .digitalOcean, name: "DO", groupID: UUID(), created: day,
                                                   modified: day))
        let bareRecord = serverRecord(bare, tag: "t1")
        #expect(bareRecord["regions"] == nil && bareRecord["removed"] == nil && SyncedItem(bareRecord) == bare)
        // The same key, or choice, is the same record on every device.
        #expect(items[2].name == SyncedItem.hostKey(TrustedKey(host: "[nas]:2222",
                                                               key: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA"),
                                                               trust: KeyTrust(trusted: day, device: "Mac")).name)
        #expect(items[2].name != SyncedItem.hostKey(TrustedKey(host: "nas", key: "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIA"),
                                                               trust: nil).name)
        // A kind this build does not know, or a record under another item's name, is not taken.
        #expect(SyncedItem(CKRecord(recordType: "Trigger", recordID: CKRecord.ID(recordName: "trigger-1",
                                                                                 zoneID: SyncZone.personal.zoneID))) == nil)
        let misnamed = items[1].record(on: CKRecord(recordType: "KeepShells",
                                                     recordID: CKRecord.ID(recordName: "keep-x", zoneID: SyncZone.personal.zoneID)))
        #expect(SyncedItem(misnamed) == nil)
    }

    @Test func whatDiffersFromTheLedgerIsSent() {
        var ledger = SyncLedger()
        let a = SyncedItem.host(host("a")), b = SyncedItem.host(host("b"))
        var out = ledger.outgoing([a, b])
        #expect(out.saves == [a.name, b.name] && out.deletes.isEmpty)
        ledger.saved(serverRecord(a, tag: "1"), item: a)
        ledger.saved(serverRecord(b, tag: "1"), item: b)
        #expect(ledger.outgoing([a, b]) == ([], []))
        guard case .host(var changed) = a else { return }
        changed.label = "A"
        out = ledger.outgoing([.host(changed)])
        #expect(out.saves == [a.name] && out.deletes == [b.name])
        // A record goes on the server's copy, carrying its change tag.
        #expect(ledger.base(a.name)?.recordChangeTag == "1" && ledger.base("host-none") == nil)
    }

    @Test func ofTwoChangesTheLaterWins() {
        let id = UUID()
        let synced = SyncedItem.host(host("box", modified: day, id: id))
        let there = SyncedItem.host(host("box-there", modified: day + 60, id: id))
        let hereEarlier = SyncedItem.host(host("box-here", modified: day + 30, id: id))
        let hereLater = SyncedItem.host(host("box-here", modified: day + 90, id: id))
        var ledger = SyncLedger()
        ledger.saved(serverRecord(synced, tag: "1"), item: synced)

        // Not changed here: taken.
        var copy = ledger
        #expect(copy.receive(serverRecord(there, tag: "2"), current: synced) == .take(there))
        #expect(copy.outgoing([there]) == ([], []))
        // Changed here, earlier: theirs is taken.
        copy = ledger
        #expect(copy.receive(serverRecord(there, tag: "2"), current: hereEarlier) == .take(there))
        // Changed here, later: ours stays, and goes again on their change tag.
        copy = ledger
        #expect(copy.receive(serverRecord(there, tag: "2"), current: hereLater) == .keepLocal)
        #expect(copy.outgoing([hereLater]).saves == [synced.name] && copy.base(synced.name)?.recordChangeTag == "2")
        // Removed here: the deletion still goes.
        copy = ledger
        #expect(copy.receive(serverRecord(there, tag: "2"), current: nil) == .keepLocal)
        #expect(copy.outgoing([]).deletes == [synced.name])
        // The same on both: nothing to do. A record never seen: taken.
        copy = ledger
        #expect(copy.receive(serverRecord(there, tag: "2"), current: there) == .nothing)
        let key = SyncedItem.hostKey(TrustedKey(host: "nas", key: "ssh-ed25519 AAAA"), trust: nil)
        #expect(copy.receive(serverRecord(key, tag: "1"), current: nil) == .take(key))
    }

    @Test func aDeletionThereRemovesUnlessChangedHere() {
        let id = UUID()
        let synced = SyncedItem.host(host("box", id: id))
        let changed = SyncedItem.host(host("box-2", modified: day + 60, id: id))
        var ledger = SyncLedger()
        ledger.saved(serverRecord(synced, tag: "1"), item: synced)
        var copy = ledger
        #expect(copy.receiveDeletion(synced.name, current: synced) == .remove(synced))
        #expect(copy.outgoing([]) == ([], []))
        copy = ledger
        #expect(copy.receiveDeletion(synced.name, current: changed) == .keepLocal)
        #expect(copy.outgoing([changed]).saves == [synced.name] && copy.base(synced.name) == nil)   // sent as new
        copy = ledger
        #expect(copy.receiveDeletion(synced.name, current: nil) == .nothing)
    }

    @Test func readingTheZoneCatchesUpButLeavesWhatChangedDuringIt() {
        let a = SyncedItem.host(host("a")), b = SyncedItem.host(host("b")), c = SyncedItem.host(host("c"))
        let key = SyncedItem.hostKey(TrustedKey(host: "nas", key: "ssh-ed25519 AAAA"), trust: nil)
        guard case .host(var a2) = a, case .host(var c2) = c else { return }
        a2.label = "changed there"
        a2.modified = day + 60
        c2.label = "changed here, during the read"
        c2.modified = day + 120
        var ledger = SyncLedger()
        for item in [a, b, c] { ledger.saved(serverRecord(item, tag: "1"), item: item) }
        let current: [String: SyncedItem] = [a.name: a, b.name: b, c.name: .host(c2)]
        let before = ledger.changeTags
        // While the read is under way, this device saves c.
        ledger.saved(serverRecord(.host(c2), tag: "2"), item: .host(c2))
        // The read saw: a changed there, b deleted there, c before this device's save, and a key new there.
        let read = [serverRecord(.host(a2), tag: "2"), serverRecord(c, tag: "1"), serverRecord(key, tag: "1")]
        let (incoming, deletions) = ledger.catchUp(read, before: before, current: { current[$0] })
        #expect(incoming == [.take(.host(a2)), .take(key)])
        #expect(deletions == [.remove(b)])
        #expect(ledger.entries[c.name]?.changeTag == "2" && ledger.entries[b.name] == nil)
        // Read again with nothing new: nothing.
        let again = ledger.changeTags
        let quiet = ledger.catchUp([serverRecord(.host(a2), tag: "2"), serverRecord(.host(c2), tag: "2"),
                                    serverRecord(key, tag: "1")], before: again, current: { _ in nil })
        #expect(quiet.incoming.isEmpty && quiet.deletions.isEmpty)
    }

    @Test func aRecordAnEarlierBuildReadIsTakenAgainWithItsNewFields() {
        // An earlier build read the host without the field it did not know (its cloud machine), at change tag 1; this
        // build reads the whole zone, the record still at tag 1: it takes the record again, the field with it
        // (2026-10-25: the M5 iPad's CalidaLab kept no cloud until the record changed again).
        guard case .host(var full) = SyncedItem.host(host("203.0.113.10")) else { return }
        full.cloud = CloudOrigin(inventory: UUID(), machine: "556355773", name: "web-1", user: "root", adopted: true)
        var bare = full
        bare.cloud = nil
        var ledger = SyncLedger()
        ledger.saved(serverRecord(.host(full), tag: "1"), item: .host(bare), schema: SyncedItem.schema - 1)
        let before = ledger.changeTags
        let (incoming, _) = ledger.catchUp([serverRecord(.host(full), tag: "1")], before: before,
                                           current: { _ in .host(bare) })
        #expect(incoming == [.take(.host(full))])
        // Read by this build now: the next read leaves it.
        let again = ledger.catchUp([serverRecord(.host(full), tag: "1")], before: ledger.changeTags,
                                   current: { _ in .host(full) })
        #expect(again.incoming.isEmpty)
    }

    @Test func aTeamsZoneIsNamedAfterItsGroupAndOwner() {
        let group = UUID()
        let mine = SyncZone.team(group)
        #expect(mine.name == "team-" + group.uuidString && mine.owner == CKCurrentUserDefaultName)
        #expect(!mine.isShared && mine.teamGroup == group && mine.isSynced)
        let theirs = SyncZone(CKRecordZone.ID(zoneName: mine.name, ownerName: "_0a1b2c"))
        #expect(theirs.isShared && theirs.teamGroup == group && theirs != mine)
        #expect(SyncZone.personal.isSynced && SyncZone.personal.teamGroup == nil && !SyncZone.personal.isShared)
        #expect(!SyncZone(name: "com.apple.coredata.cloudkit.zone").isSynced)
        // A host's record in a team's zone has the name it has in the user's own.
        let item = SyncedItem.host(host("gpu"))
        let record = item.record(on: nil, in: theirs)
        #expect(record.recordID.zoneID == theirs.zoneID && record.recordID.recordName == item.name)
        #expect(SyncedItem(record) == item)
    }

    @Test func aMembersKeyIsItsRecordAndWhoPublishedItIsICloudsToSay() {
        let key = TeamMemberKey(deviceID: "robin-ipad", deviceName: "Robin's iPad", key: "ecdsa-sha2-nistp256 AAAA",
                                listingKey: "ecdsa-sha2-nistp256 BBBB", modified: day)
        let item = SyncedItem.memberKey(key)
        let zone = SyncZone.team(UUID(), owner: "_0a1b")
        let record = item.record(on: nil, in: zone)
        #expect(record.recordType == "MemberKey" && record.recordID.recordName.hasPrefix("member-"))
        #expect(record.recordID.zoneID == zone.zoneID)
        // A record no server saved has no creator: no publisher is read from it, whatever it says of itself.
        guard case .memberKey(let read)? = SyncedItem(record) else { Issue.record("not read back"); return }
        #expect(read == key && read.publisher == nil && read.listingKey == "ecdsa-sha2-nistp256 BBBB")
        // The ledger weighs what a device publishes, not who iCloud says published it.
        var withPublisher = key
        withPublisher.publisher = "_robin"
        var ledger = SyncLedger(zone: zone)
        ledger.saved(serverRecord(.memberKey(withPublisher), tag: "1"), item: .memberKey(withPublisher))
        #expect(ledger.outgoing([item]) == ([], []))
        // Not a key: a record whose key is not two fields is not taken.
        record["key"] = "AAAA"
        #expect(SyncedItem(record) == nil)
    }

    @MainActor @Test func aTeamsLedgerIsFoundAgainAtTheNextStart() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zone = SyncZone.team(UUID(), owner: "_0a1b2c")
        var ledger = SyncLedger(zone: zone)
        let item = SyncedItem.host(host("gpu"))
        ledger.saved(serverRecord(item, tag: "3"), item: item)
        let url = CloudSync.ledgerURL(of: zone, in: folder)
        #expect(url.lastPathComponent.hasPrefix(CloudSync.zoneFilePrefix))
        #expect(url == CloudSync.ledgerURL(of: zone, in: folder), "the same file every time")
        try SyncLedgerStore(url: url).save(ledger)
        // A ledger that names no zone, or the user's own, is not a team's.
        try SyncLedgerStore(url: folder.appendingPathComponent(CloudSync.zoneFilePrefix + "stray.plist")).save(SyncLedger())
        let sync = CloudSync(containerID: "iCloud.test", ledgerURL: folder.appendingPathComponent("sync.plist"))
        #expect(sync.knownZones == [.personal, zone])
        #expect(SyncLedgerStore(url: url).load().zone == zone)
    }

    @Test func theLedgerSurvivesItsFile() throws {
        var ledger = SyncLedger()
        let item = SyncedItem.keepShells(host: "gpu", choice: KeepChoice(keep: true, modified: day))
        ledger.saved(serverRecord(item, tag: "9"), item: item)
        ledger.engineState = Data([1, 2, 3])
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString).plist")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SyncLedgerStore(url: url)
        #expect(store.load().entries.isEmpty)
        try store.save(ledger)
        let loaded = store.load()
        #expect(loaded.entries[item.name]?.item == item && loaded.entries[item.name]?.changeTag == "9")
        #expect(loaded.engineState == Data([1, 2, 3]))
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}
