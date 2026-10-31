//
//  @file        SyncLedger.swift
//  @description What iCloud holds, as this device last knew it (Docs/design/06-SYNC.md §1): each record's item and
//               system fields. Comparing it with what the device holds now says what to send; a record from iCloud is
//               weighed against it to say whether the device takes it or keeps its own change. No CloudKit calls:
//               CloudSync makes them and asks here.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-31
//
//  Why a ledger, not a list of changes to send: whatever changed the device's items — an edit while sync was off, the
//  core trusting a key, a crash before a send — the difference from the ledger is what has to go, so nothing is lost
//  and nothing is sent twice (`outgoing`).
//
//  The rules, when this device and iCloud both changed one record (`receive`, `receiveDeletion`):
//    - of two changes to a host or a choice, the later (`modified`) wins; the one kept here is sent again, on iCloud's
//      change tag.
//    - a deletion here wins over a change there: it is still sent. A deletion there wins over this device's copy,
//      unless this device changed it since it last synced — then it is sent again as new.
//    - a host key is never changed: one device's copy is the other's.
//    - the looks (Docs/design/09-LOOKS.md §6) are merged field by field, each the later: the merge is taken here and
//      sent again when it differs from iCloud's (`merge`).
//
//  Each entry says which fields its item was read with (`schema`, SyncedItem.schema then): a build that did not know a
//  field reads a record without it, and the record's change tag alone would tell a later build it holds that record
//  already — so the field stayed out until the record changed again, and a change made then would have cleared it on
//  every device (2026-10-25, a host's cloud machine). A read of the whole zone takes such a record again (`catchUp`).
//
//  A ledger is one zone's (SyncZone, Docs/design/07-TEAMS.md §1): the user's own, whose file is sync.plist and keeps
//  the private database's engine state too, or a team's, in a file of its own that names its zone (`zone`).
//
//  A kind of record taken out — the devices' "ListingKey", which became "Device" on 2026-10-27 — is deleted from iCloud
//  wherever it is found: an entry this ledger kept of it, or a record of it fetched or read with the zone. It is kept by
//  its name alone (`retired`) and deleted as an item removed here is. Only the kinds named in SyncedItem.retiredKinds:
//  any other entry or record this build cannot read may be a later build's — a device run on an earlier build again —
//  and is left alone in iCloud, the entry dropped from the ledger. Read with the rest, such an entry once made the whole
//  file unreadable: the device lost its engine state and sent everything again.
//
//  Its file holds hosts and accounts, as hosts.json does: mode 0600.
//

import CloudKit
import Foundation

public struct SyncLedger: Codable, Sendable {
    /// One record as iCloud last had it.
    public struct Entry: Codable, Sendable {
        public var item: SyncedItem
        /// The server's system fields: its change tag, which a save must carry.
        public var systemFields: Data
        /// The fields the item was read with (SyncedItem.schema at the time); nil: kept before this was, the oldest.
        public var schema: Int?

        /// The record's change tag on the server.
        public var changeTag: String? { SyncedItem.record(systemFields: systemFields)?.recordChangeTag }
    }

    /// By record name.
    public private(set) var entries: [String: Entry] = [:]
    /// CKSyncEngine's state (State.Serialization, as a property list), kept with the ledger so the two never part: the
    /// private database's, in the user's own zone's ledger; nil in a team's.
    public var engineState: Data?
    /// The zone it is of; nil: the user's own (a ledger kept before teams names none).
    public var zone: SyncZone?
    /// Records of a kind taken out (SyncedItem.retiredKinds), by name: deleted from iCloud, and forgotten once the server
    /// has none.
    public private(set) var retired: Set<String> = []

    public init(zone: SyncZone? = nil) {
        self.zone = zone
    }

    private enum CodingKeys: String, CodingKey {
        case entries, engineState, zone, retired
    }

    /// An entry as kept: nil when its item is of a kind this build does not read, and whether that kind was taken out.
    private struct Kept: Decodable {
        let entry: Entry?
        let retired: Bool

        private enum Keys: String, CodingKey { case item }

        /// The name an item's kind is kept under.
        private struct Kind: CodingKey {
            let stringValue: String
            var intValue: Int? { nil }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }

        init(from decoder: Decoder) throws {
            if let entry = try? Entry(from: decoder) {
                self.entry = entry
                retired = false
                return
            }
            entry = nil
            let kinds = (try? decoder.container(keyedBy: Keys.self).nestedContainer(keyedBy: Kind.self, forKey: .item))?
                .allKeys.map(\.stringValue) ?? []
            retired = kinds.contains { kind in SyncedItem.retiredKinds.contains { $0.ledgerName == kind } }
        }
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kept = try container.decodeIfPresent([String: Kept].self, forKey: .entries) ?? [:]
        entries = kept.compactMapValues(\.entry)
        retired = (try container.decodeIfPresent(Set<String>.self, forKey: .retired) ?? [])
            .union(kept.filter(\.value.retired).keys)
        engineState = try container.decodeIfPresent(Data.self, forKey: .engineState)
        zone = try container.decodeIfPresent(SyncZone.self, forKey: .zone)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(entries, forKey: .entries)
        try container.encodeIfPresent(engineState, forKey: .engineState)
        try container.encodeIfPresent(zone, forKey: .zone)
        if !retired.isEmpty { try container.encode(retired, forKey: .retired) }
    }

    /// What iCloud holds that this device does not hold the same: saves (new or changed here) and deletions (removed
    /// here, or of a kind taken out), by record name.
    public func outgoing(_ current: [SyncedItem]) -> (saves: Set<String>, deletes: Set<String>) {
        var saves: Set<String> = []
        var names: Set<String> = []
        for item in current {
            names.insert(item.name)
            if entries[item.name]?.item != item { saves.insert(item.name) }
        }
        return (saves, Set(entries.keys).union(retired).subtracting(names))
    }

    /// The system fields to build `name`'s record on; nil: a new record.
    public func base(_ name: String) -> CKRecord? {
        entries[name].flatMap { SyncedItem.record(systemFields: $0.systemFields) }
    }

    /// What to do with a record from iCloud.
    public enum Incoming: Equatable, Sendable {
        /// Take the item: it is newer than this device's, or this device had not changed it.
        case take(SyncedItem)
        /// This device's change is newer: it stays and is sent again.
        case keepLocal
        /// Both changed it and their changes were merged (the looks, field by field): take the merge, and send it.
        case merge(SyncedItem)
        /// Nothing to do: this device holds it already, or it is a record this build does not know.
        case nothing
    }

    /// A record from iCloud — fetched, or the server's copy when a save met a newer one — against `current`, this
    /// device's item of that name. The ledger takes the record as what iCloud now has.
    public mutating func receive(_ record: CKRecord, current: SyncedItem?) -> Incoming {
        if SyncedItem.retiredKinds.contains(where: { $0.recordType == record.recordType }) {
            retired.insert(record.recordID.recordName)
            return .nothing
        }
        guard let remote = SyncedItem(record) else { return .nothing }
        let name = record.recordID.recordName
        let synced = entries[name]?.item
        entries[name] = Entry(item: remote, systemFields: SyncedItem.systemFields(of: record), schema: SyncedItem.schema)
        if current == remote { return .nothing }
        let changedHere = current != synced
        if changedHere {
            guard let current else { return .keepLocal }   // removed here since: the deletion still goes
            if case .looks(let here) = current, case .looks(let there) = remote {
                let merged = here.merged(with: there)
                if merged == here { return .keepLocal }
                return merged == there ? .take(remote) : .merge(.looks(merged))
            }
            if let here = current.modified, let there = remote.modified, here > there { return .keepLocal }
        }
        return .take(remote)
    }

    /// What to do with a record deleted in iCloud.
    public enum Deletion: Equatable, Sendable {
        /// Remove the item here.
        case remove(SyncedItem)
        /// This device changed it since it last synced: it stays, and is sent again as new.
        case keepLocal
        case nothing
    }

    /// A record deleted in iCloud, against `current`, this device's item of that name.
    public mutating func receiveDeletion(_ name: String, current: SyncedItem?) -> Deletion {
        retired.remove(name)
        let synced = entries.removeValue(forKey: name)?.item
        guard let current else { return .nothing }
        if synced != nil && current != synced { return .keepLocal }
        return .remove(current)
    }

    /// The server saved `item` as `record`.
    public mutating func saved(_ record: CKRecord, item: SyncedItem) {
        saved(record, item: item, schema: SyncedItem.schema)
    }

    /// As an earlier build kept it, for the tests.
    mutating func saved(_ record: CKRecord, item: SyncedItem, schema: Int) {
        entries[record.recordID.recordName] = Entry(item: item, systemFields: SyncedItem.systemFields(of: record),
                                                    schema: schema)
    }

    /// The server deleted `name`, or never had it.
    public mutating func deleted(_ name: String) {
        entries[name] = nil
        retired.remove(name)
    }

    /// The server would not let this device delete `name`, of a kind taken out (a team's record,
    /// another's to change): it is left in iCloud and not asked about again.
    public mutating func leave(_ name: String) {
        retired.remove(name)
    }

    /// The server does not have `name`, though its change tag was kept (its copy was deleted, or the device moved
    /// between the development and production environments): it is sent again as new.
    public mutating func forgetServerCopy(_ name: String) {
        entries[name] = nil
        retired.remove(name)
    }

    /// iCloud's copy is gone, or the account changed: everything here is sent again. The engine's state is the
    /// engine's, which starts over by itself on an account change.
    public mutating func startOver() {
        entries = [:]
    }

    /// The change tags now, to tell later which records changed meanwhile (`catchUp`).
    public var changeTags: [String: String] {
        entries.compactMapValues(\.changeTag)
    }

    /// A read of the whole zone (`records`), begun when the ledger's change tags were `before`: what changed in
    /// iCloud since the ledger last heard, with what to do about each — a missed change is taken, a record gone is a
    /// deletion. A record this device saved or heard of while the read was under way is left out: what the read saw
    /// of it is older.
    public mutating func catchUp(_ records: [CKRecord], before: [String: String],
                                 current: (String) -> SyncedItem?) -> (incoming: [Incoming], deletions: [Deletion]) {
        var incoming: [Incoming] = []
        var seen: Set<String> = []
        for record in records {
            let name = record.recordID.recordName
            seen.insert(name)
            guard entries[name]?.changeTag == before[name] else { continue }   // changed during the read
            // Already known, unless an earlier build read it without fields this one knows.
            if let tag = before[name], tag == record.recordChangeTag,
               (entries[name]?.schema ?? 0) >= SyncedItem.schema { continue }
            incoming.append(receive(record, current: current(name)))
        }
        var deletions: [Deletion] = []
        for (name, tag) in before where !seen.contains(name) && entries[name]?.changeTag == tag {
            deletions.append(receiveDeletion(name, current: current(name)))
        }
        return (incoming, deletions)
    }
}

/// Keeps the ledger in a file of its own.
public struct SyncLedgerStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The ledger; empty when there is no file or it cannot be read — then everything is sent again, and what iCloud
    /// holds already comes back as conflicts, settled by the same rules.
    public func load() -> SyncLedger {
        guard let data = try? Data(contentsOf: url) else { return SyncLedger() }
        return (try? PropertyListDecoder().decode(SyncLedger.self, from: data)) ?? SyncLedger()
    }

    public func save(_ ledger: SyncLedger) throws {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(ledger).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
