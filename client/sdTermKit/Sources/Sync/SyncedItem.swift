//
//  @file        SyncedItem.swift
//  @description What syncs through iCloud (Docs/DESIGN.md §6.7) — the app's hosts, the choices of keeping shells on a
//               host, the trusted host keys — one CloudKit record each, and how each is written to its record and read
//               back.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Records live in one zone of the private database (`zoneID`), so CKSyncEngine follows its changes. A record's name
//  says what it is, the same on every device: a host by its id ("host-<uuid>"), a choice and a key by a SHA-256 of
//  what they are about ("keep-<hex>", "key-<hex>"), since a host as ssh names it ("[nas]:2222") or a key can hold
//  characters a record name cannot, and a name has 255 bytes at most.
//
//  A host key is never changed, only added or forgotten: its record's name is made from its host and key together,
//  so the same key trusted on two devices is one record. Hosts and choices carry `modified`, and of two devices'
//  changes the later wins (SyncLedger).
//
//  A field this build does not know (one a later build adds) is left alone: a record is written on the server's copy
//  (its system fields), and only the fields set here are sent.
//

import CloudKit
import CryptoKit
import Foundation
import Hosts

/// A host key sdTerm trusts, as the core lists it (TrustedHostKey): one line of its known_hosts.
public struct TrustedKey: Codable, Hashable, Sendable {
    /// As known_hosts names it: "nas", or "[nas]:2222".
    public var host: String
    /// As authorized_keys writes it, without a comment: "ssh-ed25519 AAAA…".
    public var key: String

    public init(host: String, key: String) {
        self.host = host
        self.key = key
    }
}

/// One thing that syncs.
public enum SyncedItem: Codable, Hashable, Sendable {
    case host(SavedHost)
    /// The user's choice of keeping shells running on a host, by the host as the app connects to it.
    case keepShells(host: String, choice: KeepChoice)
    case hostKey(TrustedKey)

    /// The zone every record is in.
    public static let zoneID = CKRecordZone.ID(zoneName: "sdTerm", ownerName: CKCurrentUserDefaultName)

    /// Its record's name.
    public var name: String {
        switch self {
        case .host(let host): "host-" + host.id.uuidString
        case .keepShells(let host, _): "keep-" + Self.digest(host)
        case .hostKey(let key): "key-" + Self.digest(key.host + "\n" + key.key)
        }
    }

    public var recordID: CKRecord.ID { CKRecord.ID(recordName: name, zoneID: Self.zoneID) }

    /// When it last changed, on whichever device; nil for what is never changed, only added and removed (a host key).
    public var modified: Date? {
        switch self {
        case .host(let host): host.modified
        case .keepShells(_, let choice): choice.modified
        case .hostKey: nil
        }
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Records

    private enum Kind: String {
        case host = "Host", keepShells = "KeepShells", hostKey = "HostKey"
    }

    /// Its record, written on `base` — the server's copy, rebuilt from its system fields — or new.
    public func record(on base: CKRecord?) -> CKRecord {
        let record = base ?? CKRecord(recordType: kind.rawValue, recordID: recordID)
        switch self {
        case .host(let host):
            record["label"] = host.label
            record["address"] = host.address
            record["user"] = host.user
            record["port"] = host.port
            record["jump"] = host.jump
            record["forwardAgent"] = host.forwardAgent
            record["created"] = host.created
            record["modified"] = host.modified
        case .keepShells(let host, let choice):
            record["host"] = host
            record["keep"] = choice.keep
            record["modified"] = choice.modified
        case .hostKey(let key):
            record["host"] = key.host
            record["key"] = key.key
        }
        return record
    }

    private var kind: Kind {
        switch self {
        case .host: .host
        case .keepShells: .keepShells
        case .hostKey: .hostKey
        }
    }

    /// The item a record holds; nil for a record of a kind this build does not know, or one that is not whole.
    public init?(_ record: CKRecord) {
        switch Kind(rawValue: record.recordType) {
        case .host:
            let prefix = "host-"
            guard record.recordID.recordName.hasPrefix(prefix),
                  let id = UUID(uuidString: String(record.recordID.recordName.dropFirst(prefix.count))),
                  let created = record["created"] as? Date, let modified = record["modified"] as? Date
            else { return nil }
            self = .host(SavedHost(id: id, label: record["label"] as? String ?? "",
                                   address: record["address"] as? String ?? "", user: record["user"] as? String ?? "",
                                   port: record["port"] as? Int ?? 0, jump: record["jump"] as? String ?? "",
                                   forwardAgent: record["forwardAgent"] as? Bool ?? false,
                                   created: created, modified: modified))
        case .keepShells:
            guard let host = record["host"] as? String, let keep = record["keep"] as? Bool,
                  let modified = record["modified"] as? Date else { return nil }
            self = .keepShells(host: host, choice: KeepChoice(keep: keep, modified: modified))
        case .hostKey:
            guard let host = record["host"] as? String, let key = record["key"] as? String else { return nil }
            self = .hostKey(TrustedKey(host: host, key: key))
        case nil:
            return nil
        }
        // A record under another item's name (written by hand, or by a build with a bug) is not taken.
        guard name == record.recordID.recordName else { return nil }
    }

    // MARK: System fields

    /// A record's system fields (its id, change tag, and the rest the server keeps), for building on later.
    public static func systemFields(of record: CKRecord) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true)
        record.encodeSystemFields(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    /// The record kept system fields describe, with no fields of its own.
    public static func record(systemFields: Data) -> CKRecord? {
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: systemFields) else { return nil }
        coder.requiresSecureCoding = true
        defer { coder.finishDecoding() }
        return CKRecord(coder: coder)
    }
}
