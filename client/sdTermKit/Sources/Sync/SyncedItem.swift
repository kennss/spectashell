//
//  @file        SyncedItem.swift
//  @description What syncs through iCloud (Docs/design/06-SYNC.md §1) — the app's hosts and their groups, the choices
//               of keeping shells on a host, the trusted host keys with when and where each was trusted, the snippets,
//               triggers, saved port forwards, the file manager's favourite folders, the user's devices' public keys,
//               their approvals and the keys taken off the hosts, the cloud inventories, a team's members' device
//               keys, the rules and host keys of notifications from hosts, and the terminal's looks, imported themes
//               and fonts (09-LOOKS.md §6) — one CloudKit record each, and how
//               each is written to its record and read back. A cloud's credentials are never one: they sync through
//               iCloud Keychain (06-SYNC.md §2).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-31
//
//  Records live in the user's own zone of the private database (SyncZone.personal), so CKSyncEngine follows its
//  changes — or, for a group shared with a team and its hosts, in the team's zone (SyncZone.team, 07-TEAMS.md §1),
//  under the same names. A record's name says what it is, the same on every device: a host, a group and a snippet by its id ("host-<uuid>"), a choice and a
//  key by a SHA-256 of
//  what they are about ("keep-<hex>", "key-<hex>"), since a host as ssh names it ("[nas]:2222") or a key can hold
//  characters a record name cannot, and a name has 255 bytes at most.
//
//  A host key is never changed, only added or forgotten: its record's name is made from its host and key together,
//  so the same key trusted on two devices is one record. It records when and on which device it was first trusted
//  (KeyTrust; 04-APP.md §1, round 3), which a known_hosts line has no room for; a key trusted before that carries
//  neither. A device's approval and a revoked key are the same: added, never changed ("approval-", "revoked-" and a
//  SHA-256 of the device and key, or of the key). Hosts, groups, choices and snippets carry `modified`, and of two devices' changes the later wins
//  (SyncLedger).
//
//  A list field is left out when the list is empty: CloudKit cannot make a new field from an empty list ("cannot use an
//  empty list to initialize a new field", 2026-10-25, the first cloud inventory), and a list read back missing is
//  empty.
//
//  A field this build does not know (one a later build adds) is left alone: a record is written on the server's copy
//  (its system fields), and only the fields set here are sent.
//

import CloudKit
import CryptoKit
import Foundation
import Hosts
import Snippets
import Triggers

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

/// When and on which device a host key was first trusted.
public struct KeyTrust: Codable, Hashable, Sendable {
    public var trusted: Date
    /// The device's name ("Kennt's iPad").
    public var device: String

    public init(trusted: Date, device: String) {
        self.trusted = trusted
        self.device = device
    }
}

/// One thing that syncs.
public enum SyncedItem: Codable, Hashable, Sendable {
    case host(SavedHost)
    case group(HostGroup)
    /// The user's choice of keeping shells running on a host, by the host as the app connects to it.
    case keepShells(host: String, choice: KeepChoice)
    /// A trusted host key, with when and where it was trusted when that is known.
    case hostKey(TrustedKey, trust: KeyTrust?)
    case snippet(Snippet)
    case trigger(Trigger)
    /// A saved port forward, with its host's id.
    case forward(SavedForward)
    /// A favourite folder of the file manager, with its host's id.
    case favourite(SavedFavourite)
    /// One of the user's devices, as its public keys: its listing key, restricted on hosts to listing their keepers, and
    /// its login key, so a lost device can be taken off every host from another (06-SYNC.md §1). Its record was a
    /// "ListingKey" until 2026-10-27 — before CloudKit's production schema was deployed, so the name could be put right.
    case device(UserDevice)
    /// A device's listing key approved by an approved device (Devices.swift): never changed, only added.
    case approval(DeviceApproval)
    /// A key of a device taken off the user's hosts (Devices.swift): never changed, only added.
    case revokedKey(RevokedKey)
    /// A cloud whose machines are hosts (06-SYNC.md §2), without its credentials.
    case cloud(CloudInventory)
    /// A team member's device key, in the team's zone (07-TEAMS.md §1); who published it is read from the record's
    /// creator and last changer, which iCloud sets.
    case memberKey(TeamMemberKey)
    /// The user's rules for notifications from hosts (08-PUSH.md §3.3): one record.
    case pushRules(PushRules)
    /// A host key a device wrote a host's file with, for a receiving device (08-PUSH.md §3.2).
    case pushHostKey(PushHostKey)
    /// The terminal's looks chosen, field by field (09-LOOKS.md §6): one record.
    case looks(Looks)
    /// An imported theme (09-LOOKS.md §4.6).
    case theme(SyncedTheme)
    /// An imported font file, its file the record's asset (09-LOOKS.md §3.8, §6).
    case font(SyncedFont)

    /// The fields this build reads, as a number: raised whenever a record gains a field, so a record an earlier build
    /// read without it is read again (SyncLedger.catchUp). 1: up to 2026-10-24; 2: a host's platform, os and cloud
    /// machine, listing keys and clouds (2026-10-25); 3: devices, with their login keys (2026-10-27); 4: a host's
    /// connection, serial port and the machine it runs on (2026-10-29, 02-CONNECTIONS.md §6); 5: a device's seal key for
    /// notifications (2026-10-30, 08-PUSH.md §3.1). A kind of record
    /// added needs no raise: an earlier build keeps no record of a kind it does not know, so a later one takes it as new.
    public static let schema = 5

    /// The kinds of record taken out, by their record type and the name the ledger kept their items under: deleted
    /// from iCloud wherever they are found (SyncLedger.retired). Only these: a record of a kind this build does not know
    /// may be a later build's, and is left alone.
    public static let retiredKinds: [(recordType: String, ledgerName: String)] = [("ListingKey", "listingKey")]

    /// Its record's name.
    public var name: String {
        switch self {
        case .host(let host): "host-" + host.id.uuidString
        case .group(let group): "group-" + group.id.uuidString
        case .keepShells(let host, _): "keep-" + Self.digest(host)
        case .hostKey(let key, _): "key-" + Self.digest(key.host + "\n" + key.key)
        case .snippet(let snippet): "snippet-" + snippet.id.uuidString
        case .trigger(let trigger): "trigger-" + trigger.id
        case .forward(let forward): "forward-" + forward.id.uuidString
        case .favourite(let favourite): "favourite-" + favourite.id.uuidString
        case .device(let device): "device-" + Self.digest(device.deviceID)
        case .approval(let approval): "approval-" + Self.digest(approval.deviceID + "\n" + approval.listingKey)
        case .revokedKey(let revoked): "revoked-" + Self.digest(revoked.key)
        case .cloud(let cloud): "cloud-" + cloud.id.uuidString
        case .memberKey(let key): "member-" + Self.digest(key.deviceID)
        case .pushRules: "push-rules"
        case .pushHostKey(let key): "pushkey-" + Self.digest(key.keyID)
        case .looks: "looks"
        case .theme(let theme): "theme-" + Self.digest(theme.id)
        case .font(let font): "font-" + font.hash
        }
    }

    /// Its record's id in `zone`.
    public func recordID(in zone: SyncZone) -> CKRecord.ID { CKRecord.ID(recordName: name, zoneID: zone.zoneID) }

    /// When it last changed, on whichever device; nil for what is never changed, only added and removed (a host key).
    public var modified: Date? {
        switch self {
        case .host(let host): host.modified
        case .group(let group): group.modified
        case .keepShells(_, let choice): choice.modified
        case .hostKey: nil
        case .snippet(let snippet): snippet.modified
        case .trigger(let trigger): trigger.modified
        case .forward(let forward): forward.modified
        case .favourite(let favourite): favourite.modified
        case .device(let device): device.modified
        case .approval(let approval): approval.approved
        case .revokedKey(let revoked): revoked.revoked
        case .cloud(let cloud): cloud.modified
        case .memberKey(let key): key.modified
        case .pushRules(let rules): rules.modified
        case .pushHostKey(let key): key.written
        case .looks(let looks): looks.modified
        case .theme(let theme): theme.modified
        case .font(let font): font.added
        }
    }

    private static func digest(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Records

    private enum Kind: String {
        case host = "Host", group = "HostGroup", keepShells = "KeepShells", hostKey = "HostKey", snippet = "Snippet",
             trigger = "Trigger", forward = "Forward", favourite = "Favourite", device = "Device",
             cloud = "CloudInventory", memberKey = "MemberKey", approval = "DeviceApproval", revokedKey = "RevokedKey",
             pushRules = "PushRules", pushHostKey = "PushHostKey", looks = "Looks", theme = "Theme", font = "Font"
    }

    /// The fields a font record's file is sent in, and which a read of the whole zone leaves out (`readKeys`).
    public static let fileKey = "file"

    /// Every field of every kind of record but a font's file, for a read of the whole zone: it never downloads every
    /// font again (09-LOOKS.md §6). A test holds that each record's fields are among them.
    public static let readKeys: [String] = [
        // Host
        "label", "address", "user", "port", "jump", "forwardAgent", "created", "modified", "kind", "system", "platform",
        "os", "machine", "colour", "group", "cloud", "cloudMachine", "cloudName", "cloudUser", "cloudAdopted",
        "connection", "serialDevice", "serialSpeed", "serialData", "serialParity", "serialStop", "serialFlow",
        "through", "throughMachine",
        // HostGroup, KeepShells, HostKey, Snippet, Trigger, Forward, Favourite
        "name", "host", "keep", "key", "trusted", "device", "text", "pressReturn", "hosts", "order", "pattern",
        "highlight", "notify", "remotePort", "localPort", "startsWithConnection", "path",
        // Device, DeviceApproval, RevokedKey, CloudInventory, MemberKey
        "deviceName", "listingKey", "loginKey", "loginKeyMade", "pushSealKey", "approvedBy", "approver", "approved",
        "revokedBy", "revoker", "revoked", "provider", "privateAddresses", "regions", "removed",
        // PushRules, PushHostKey
        "needsYou", "finished", "fromPrograms", "commandSeconds", "holdWhileLooking", "macAwayMinutes", "keyID",
        "signPublic", "digest", "writer", "written",
        // Looks, Theme, Font
        "font", "fontSet", "chineseFont", "chineseFontSet", "ligatures", "ligaturesSet", "lineSpacing", "lineSpacingSet",
        "minimumContrast", "minimumContrastSet", "themeMode", "themeModeSet", "lightTheme", "lightThemeSet",
        "darkTheme", "darkThemeSet", "id", "themeFile", "family", "postScriptName", "fileName", "size", "hash", "added",
    ]

    /// Its record in `zone`, written on `base` — the server's copy, rebuilt from its system fields — or new.
    public func record(on base: CKRecord?, in zone: SyncZone = .personal) -> CKRecord {
        let record = base ?? CKRecord(recordType: kind.rawValue, recordID: recordID(in: zone))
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
            record["kind"] = host.kind?.rawValue
            record["system"] = host.system
            record["platform"] = host.platform
            record["os"] = host.os
            record["machine"] = host.machine
            record["colour"] = host.colour.map(Self.colourField)
            record["group"] = host.groupID?.uuidString
            record["cloud"] = host.cloud?.inventory.uuidString
            record["cloudMachine"] = host.cloud?.machine
            record["cloudName"] = host.cloud?.name
            record["cloudUser"] = host.cloud?.user
            record["cloudAdopted"] = host.cloud?.adopted
            // A console (02-CONNECTIONS.md §6): how it is reached, its port's settings and the machine it runs on.
            record["connection"] = host.connection == .ssh ? nil : host.connection.rawValue
            record["serialDevice"] = host.serial?.device
            record["serialSpeed"] = host.serial?.speed
            record["serialData"] = host.serial?.dataBits
            record["serialParity"] = host.serial?.parity
            record["serialStop"] = host.serial?.stopBits
            record["serialFlow"] = host.serial?.flow
            record["through"] = host.through?.uuidString
            record["throughMachine"] = host.throughMachine.isEmpty ? nil : host.throughMachine
        case .group(let group):
            record["name"] = group.name
            record["colour"] = Self.colourField(group.colour)
            record["jump"] = group.jump
            record["created"] = group.created
            record["modified"] = group.modified
        case .keepShells(let host, let choice):
            record["host"] = host
            record["keep"] = choice.keep
            record["modified"] = choice.modified
        case .hostKey(let key, let trust):
            record["host"] = key.host
            record["key"] = key.key
            record["trusted"] = trust?.trusted
            record["device"] = trust?.device
        case .snippet(let snippet):
            record["name"] = snippet.name
            record["text"] = snippet.text
            record["pressReturn"] = snippet.pressReturn
            record["hosts"] = snippet.hosts.isEmpty ? nil : snippet.hosts.map(\.field)  // no field from an empty list
            record["group"] = snippet.group
            record["order"] = snippet.order
            record["created"] = snippet.created
            record["modified"] = snippet.modified
        case .trigger(let trigger):
            record["name"] = trigger.name
            record["pattern"] = trigger.pattern
            record["highlight"] = trigger.highlight
            record["notify"] = trigger.notify
            record["created"] = trigger.created
            record["modified"] = trigger.modified
        case .forward(let forward):
            record["host"] = forward.hostID.uuidString
            record["remotePort"] = forward.remotePort
            record["localPort"] = forward.localPort
            record["label"] = forward.label
            record["startsWithConnection"] = forward.startsWithConnection
            record["created"] = forward.created
            record["modified"] = forward.modified
        case .favourite(let favourite):
            record["host"] = favourite.hostID.uuidString
            record["path"] = favourite.path
            record["created"] = favourite.created
            record["modified"] = favourite.modified
        case .device(let device):
            record["device"] = device.deviceID
            record["deviceName"] = device.deviceName
            record["listingKey"] = device.listingKey.isEmpty ? nil : device.listingKey
            record["loginKey"] = device.loginKey.isEmpty ? nil : device.loginKey
            record["loginKeyMade"] = device.loginKeyMade
            record["pushSealKey"] = device.pushSealKey.isEmpty ? nil : device.pushSealKey
            record["modified"] = device.modified
        case .approval(let approval):
            record["device"] = approval.deviceID
            record["listingKey"] = approval.listingKey
            record["approvedBy"] = approval.approvedBy
            record["approver"] = approval.approverID
            record["approved"] = approval.approved
        case .revokedKey(let revoked):
            record["key"] = revoked.key
            record["device"] = revoked.deviceID
            record["deviceName"] = revoked.deviceName
            record["revokedBy"] = revoked.revokedBy
            record["revoker"] = revoked.revokerID
            record["revoked"] = revoked.revoked
        case .cloud(let cloud):
            record["provider"] = cloud.provider.rawValue
            record["name"] = cloud.name
            record["group"] = cloud.groupID.uuidString
            record["user"] = cloud.user
            record["privateAddresses"] = cloud.privateAddresses
            // An empty list is no field: CloudKit cannot make a new field from one ("cannot use an empty list to
            // initialize a new field", 2026-10-25), and a list read back missing is empty.
            record["regions"] = cloud.regions.isEmpty ? nil : cloud.regions
            record["removed"] = cloud.removed.isEmpty ? nil : cloud.removed
            record["created"] = cloud.created
            record["modified"] = cloud.modified
        case .memberKey(let key):
            record["device"] = key.deviceID
            record["deviceName"] = key.deviceName
            record["key"] = key.key
            record["listingKey"] = key.listingKey.isEmpty ? nil : key.listingKey
            record["modified"] = key.modified
        case .pushRules(let rules):
            record["needsYou"] = rules.needsYou
            record["finished"] = rules.finished
            record["fromPrograms"] = rules.fromPrograms
            record["commandSeconds"] = rules.commandSeconds
            record["holdWhileLooking"] = rules.holdWhileLooking
            record["macAwayMinutes"] = rules.macAwayMinutes
            record["modified"] = rules.modified
        case .looks(let looks):
            func put<V: CKRecordValueProtocol>(_ field: Looks.Field<V>?, _ key: String) {
                record[key] = field?.value
                record[key + "Set"] = field?.set
            }
            put(looks.font, "font")
            put(looks.chineseFont, "chineseFont")
            put(looks.ligatures, "ligatures")
            put(looks.lineSpacing, "lineSpacing")
            put(looks.minimumContrast, "minimumContrast")
            put(looks.themeMode, "themeMode")
            put(looks.lightTheme, "lightTheme")
            put(looks.darkTheme, "darkTheme")
        case .theme(let theme):
            record["id"] = theme.id
            record["themeFile"] = theme.file
            record["modified"] = theme.modified
        case .font(let font):
            // The file is put by CloudSync, which asks the source for it (SyncSource.file).
            record["hash"] = font.hash
            record["family"] = font.family
            record["postScriptName"] = font.postScriptName
            record["fileName"] = font.fileName
            record["size"] = font.size
            record["added"] = font.added
        case .pushHostKey(let key):
            record["keyID"] = key.keyID
            record["signPublic"] = key.signPublic
            record["device"] = key.deviceID
            record["host"] = key.hostRef
            record["digest"] = key.digest
            record["writer"] = key.writerID
            record["written"] = key.written
        }
        return record
    }

    private var kind: Kind {
        switch self {
        case .host: .host
        case .group: .group
        case .keepShells: .keepShells
        case .hostKey: .hostKey
        case .snippet: .snippet
        case .trigger: .trigger
        case .forward: .forward
        case .favourite: .favourite
        case .device: .device
        case .approval: .approval
        case .revokedKey: .revokedKey
        case .cloud: .cloud
        case .memberKey: .memberKey
        case .pushRules: .pushRules
        case .pushHostKey: .pushHostKey
        case .looks: .looks
        case .theme: .theme
        case .font: .font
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
                                   created: created, modified: modified,
                                   kind: (record["kind"] as? String).flatMap(HostKind.init(rawValue:)),
                                   system: record["system"] as? String ?? "",
                                   platform: record["platform"] as? String ?? "",
                                   os: record["os"] as? String ?? "",
                                   machine: record["machine"] as? String ?? "",
                                   colour: (record["colour"] as? String).flatMap(Self.colour),
                                   groupID: (record["group"] as? String).flatMap(UUID.init(uuidString:)),
                                   cloud: Self.cloudOrigin(record),
                                   connection: (record["connection"] as? String).flatMap(HostConnection.init(rawValue:))
                                       ?? .ssh,
                                   serial: Self.serialSettings(record),
                                   through: (record["through"] as? String).flatMap(UUID.init(uuidString:)),
                                   throughMachine: record["throughMachine"] as? String ?? ""))
        case .group:
            let prefix = "group-"
            guard record.recordID.recordName.hasPrefix(prefix),
                  let id = UUID(uuidString: String(record.recordID.recordName.dropFirst(prefix.count))),
                  let name = record["name"] as? String,
                  let created = record["created"] as? Date, let modified = record["modified"] as? Date
            else { return nil }
            self = .group(HostGroup(id: id, name: name,
                                    colour: (record["colour"] as? String).flatMap(Self.colour) ?? .hue(160),
                                    jump: record["jump"] as? String ?? "", created: created, modified: modified))
        case .keepShells:
            guard let host = record["host"] as? String, let keep = record["keep"] as? Bool,
                  let modified = record["modified"] as? Date else { return nil }
            self = .keepShells(host: host, choice: KeepChoice(keep: keep, modified: modified))
        case .hostKey:
            guard let host = record["host"] as? String, let key = record["key"] as? String else { return nil }
            let trust = (record["trusted"] as? Date).map { KeyTrust(trusted: $0, device: record["device"] as? String ?? "") }
            self = .hostKey(TrustedKey(host: host, key: key), trust: trust)
        case .snippet:
            let prefix = "snippet-"
            guard record.recordID.recordName.hasPrefix(prefix),
                  let id = UUID(uuidString: String(record.recordID.recordName.dropFirst(prefix.count))),
                  let text = record["text"] as? String,
                  let created = record["created"] as? Date, let modified = record["modified"] as? Date
            else { return nil }
            self = .snippet(Snippet(id: id, name: record["name"] as? String ?? "", text: text,
                                    pressReturn: record["pressReturn"] as? Bool ?? true,
                                    hosts: (record["hosts"] as? [String] ?? []).compactMap(SnippetHost.init(field:)),
                                    group: record["group"] as? String ?? "", order: record["order"] as? Double ?? 0,
                                    created: created, modified: modified))
        case .trigger:
            let prefix = "trigger-"
            let name = record.recordID.recordName
            guard name.hasPrefix(prefix), name.count > prefix.count, let pattern = record["pattern"] as? String,
                  let created = record["created"] as? Date, let modified = record["modified"] as? Date
            else { return nil }
            self = .trigger(Trigger(id: String(name.dropFirst(prefix.count)), name: record["name"] as? String ?? "",
                                    pattern: pattern, highlight: record["highlight"] as? Bool ?? true,
                                    notify: record["notify"] as? Bool ?? true, created: created, modified: modified))
        case .forward:
            let prefix = "forward-"
            guard record.recordID.recordName.hasPrefix(prefix),
                  let id = UUID(uuidString: String(record.recordID.recordName.dropFirst(prefix.count))),
                  let host = (record["host"] as? String).flatMap(UUID.init(uuidString:)),
                  let remotePort = record["remotePort"] as? Int,
                  let created = record["created"] as? Date, let modified = record["modified"] as? Date
            else { return nil }
            self = .forward(SavedForward(id: id, hostID: host, remotePort: remotePort,
                                         localPort: record["localPort"] as? Int ?? 0,
                                         label: record["label"] as? String ?? "",
                                         startsWithConnection: record["startsWithConnection"] as? Bool ?? true,
                                         created: created, modified: modified))
        case .favourite:
            let prefix = "favourite-"
            guard record.recordID.recordName.hasPrefix(prefix),
                  let id = UUID(uuidString: String(record.recordID.recordName.dropFirst(prefix.count))),
                  let host = (record["host"] as? String).flatMap(UUID.init(uuidString:)),
                  let path = record["path"] as? String, path.hasPrefix("/"),
                  let created = record["created"] as? Date, let modified = record["modified"] as? Date
            else { return nil }
            self = .favourite(SavedFavourite(id: id, hostID: host, path: path, created: created, modified: modified))
        case .device:
            guard let device = record["device"] as? String, !device.isEmpty, let modified = record["modified"] as? Date
            else { return nil }
            // A key is a type and a key, and a comment: anything else is no key, and goes on no host.
            func key(_ field: String) -> String {
                let line = record[field] as? String ?? ""
                return line.split(separator: " ").count >= 2 ? line : ""
            }
            self = .device(UserDevice(deviceID: device, deviceName: record["deviceName"] as? String ?? "",
                                      listingKey: key("listingKey"), loginKey: key("loginKey"),
                                      loginKeyMade: record["loginKeyMade"] as? Date,
                                      pushSealKey: record["pushSealKey"] as? String ?? "", modified: modified))
        case .approval:
            guard let device = record["device"] as? String, !device.isEmpty,
                  let listing = record["listingKey"] as? String, !listing.isEmpty,
                  let approved = record["approved"] as? Date else { return nil }
            self = .approval(DeviceApproval(deviceID: device, listingKey: listing,
                                            approvedBy: record["approvedBy"] as? String ?? "",
                                            approverID: record["approver"] as? String ?? "", approved: approved))
        case .revokedKey:
            guard let key = record["key"] as? String, !key.isEmpty, let revoked = record["revoked"] as? Date
            else { return nil }
            self = .revokedKey(RevokedKey(key: key, deviceID: record["device"] as? String ?? "",
                                          deviceName: record["deviceName"] as? String ?? "",
                                          revokedBy: record["revokedBy"] as? String ?? "",
                                          revokerID: record["revoker"] as? String ?? "", revoked: revoked))
        case .cloud:
            let prefix = "cloud-"
            guard record.recordID.recordName.hasPrefix(prefix),
                  let id = UUID(uuidString: String(record.recordID.recordName.dropFirst(prefix.count))),
                  let provider = (record["provider"] as? String).flatMap(CloudProvider.init(rawValue:)),
                  let group = (record["group"] as? String).flatMap(UUID.init(uuidString:)),
                  let created = record["created"] as? Date, let modified = record["modified"] as? Date
            else { return nil }
            self = .cloud(CloudInventory(id: id, provider: provider, name: record["name"] as? String ?? provider.name,
                                         groupID: group, user: record["user"] as? String ?? "",
                                         privateAddresses: record["privateAddresses"] as? Bool ?? false,
                                         regions: record["regions"] as? [String] ?? [],
                                         removed: record["removed"] as? [String] ?? [],
                                         created: created, modified: modified))
        case .memberKey:
            guard let device = record["device"] as? String, !device.isEmpty,
                  let key = record["key"] as? String, key.split(separator: " ").count == 2,
                  let modified = record["modified"] as? Date else { return nil }
            // Who published it is who iCloud says made it — only when they last changed it too.
            let creator = record.creatorUserRecordID?.recordName
            let publisher = creator != nil && creator == record.lastModifiedUserRecordID?.recordName ? creator : nil
            let listing = record["listingKey"] as? String ?? ""
            self = .memberKey(TeamMemberKey(deviceID: device, deviceName: record["deviceName"] as? String ?? "",
                                            key: key, listingKey: listing.split(separator: " ").count == 2 ? listing : "",
                                            modified: modified, publisher: publisher))
        case .pushRules:
            guard let modified = record["modified"] as? Date else { return nil }
            let standard = PushRules.standard
            self = .pushRules(PushRules(needsYou: record["needsYou"] as? Bool ?? standard.needsYou,
                                        finished: record["finished"] as? Bool ?? standard.finished,
                                        fromPrograms: record["fromPrograms"] as? Bool ?? standard.fromPrograms,
                                        commandSeconds: record["commandSeconds"] as? Int ?? standard.commandSeconds,
                                        holdWhileLooking: record["holdWhileLooking"] as? Bool ?? standard.holdWhileLooking,
                                        macAwayMinutes: record["macAwayMinutes"] as? Int ?? standard.macAwayMinutes,
                                        modified: modified))
        case .pushHostKey:
            guard let keyID = record["keyID"] as? String, !keyID.isEmpty,
                  let signPublic = record["signPublic"] as? String, !signPublic.isEmpty,
                  let device = record["device"] as? String, !device.isEmpty,
                  let host = record["host"] as? String, !host.isEmpty,
                  let written = record["written"] as? Date else { return nil }
            self = .pushHostKey(PushHostKey(keyID: keyID, signPublic: signPublic, deviceID: device, hostRef: host,
                                            digest: record["digest"] as? String ?? "",
                                            writerID: record["writer"] as? String ?? "", written: written))
        case .looks:
            func field<V>(_ key: String, _ type: V.Type) -> Looks.Field<V>? {
                guard let value = record[key] as? V, let set = record[key + "Set"] as? Date else { return nil }
                return Looks.Field(value, set: set)
            }
            self = .looks(Looks(font: field("font", String.self), chineseFont: field("chineseFont", String.self),
                                ligatures: field("ligatures", Bool.self), lineSpacing: field("lineSpacing", Double.self),
                                minimumContrast: field("minimumContrast", Double.self),
                                themeMode: field("themeMode", String.self), lightTheme: field("lightTheme", String.self),
                                darkTheme: field("darkTheme", String.self)))
        case .theme:
            guard let id = record["id"] as? String, !id.isEmpty, let file = record["themeFile"] as? String,
                  let modified = record["modified"] as? Date else { return nil }
            self = .theme(SyncedTheme(id: id, file: file, modified: modified))
        case .font:
            guard let hash = record["hash"] as? String, hash.count == 64, let family = record["family"] as? String,
                  let added = record["added"] as? Date else { return nil }
            self = .font(SyncedFont(hash: hash, family: family, postScriptName: record["postScriptName"] as? String ?? "",
                                    fileName: record["fileName"] as? String ?? "", size: record["size"] as? Int ?? 0,
                                    added: added))
        case nil:
            return nil
        }
        // A record under another item's name (written by hand, or by a build with a bug) is not taken.
        guard name == record.recordID.recordName else { return nil }
    }

    /// A host record's serial port; nil without its device.
    private static func serialSettings(_ record: CKRecord) -> SerialSettings? {
        guard let device = record["serialDevice"] as? String else { return nil }
        let defaults = SerialSettings()
        return SerialSettings(device: device, speed: record["serialSpeed"] as? Int ?? defaults.speed,
                              dataBits: record["serialData"] as? Int ?? defaults.dataBits,
                              parity: record["serialParity"] as? String ?? defaults.parity,
                              stopBits: record["serialStop"] as? Int ?? defaults.stopBits,
                              flow: record["serialFlow"] as? String ?? defaults.flow)
    }

    /// A host record's cloud machine, when it is one.
    private static func cloudOrigin(_ record: CKRecord) -> CloudOrigin? {
        guard let inventory = (record["cloud"] as? String).flatMap(UUID.init(uuidString:)),
              let machine = record["cloudMachine"] as? String else { return nil }
        return CloudOrigin(inventory: inventory, machine: machine, name: record["cloudName"] as? String ?? "",
                           user: record["cloudUser"] as? String ?? "", adopted: record["cloudAdopted"] as? Bool ?? false)
    }

    /// A colour as a record field: the hue's number, or "gray".
    static func colourField(_ colour: TileColour) -> String {
        switch colour {
        case .hue(let hue): String(hue)
        case .gray: "gray"
        }
    }

    static func colour(_ field: String) -> TileColour? {
        if field == "gray" { return .gray }
        return Int(field).map { .hue($0) }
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
