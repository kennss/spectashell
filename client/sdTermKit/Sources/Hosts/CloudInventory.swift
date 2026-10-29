//
//  @file        CloudInventory.swift
//  @description A cloud's machines as hosts of the book (Docs/design/06-SYNC.md §2): an inventory names a provider's
//               account (DigitalOcean, AWS), the group its machines go in and how to log in to them; a listing of the
//               account becomes hosts, each with an id made from the inventory's and the machine's, kept current by
//               later listings without undoing what the user changed.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  The account's credentials are not here: they are in the Keychain (the Cloud module's CloudKeychain), and the book,
//  which syncs through CloudKit, never holds them.
//
//  A machine's host id is a SHA-256 of the inventory's id and the machine's, as a UUID (`hostID`), so two devices
//  listing one account make the same hosts, and a sync of one meets the other as the same record. A listing changes a
//  host only where it differs, so a listing that finds nothing new changes nothing and syncs nothing:
//    - the address follows the machine (a stopped one has none; a started one may get another);
//    - the label and the user follow the listing until the user changes them (`CloudOrigin.name`, `.user` keep what
//      the listing last set, to tell);
//    - the system's logo is taken while none is known (the probe on connecting knows better);
//    - the kind, colour, group and Through are the user's.
//  A machine no longer listed takes its host away, with its forwards and favourites. A host the user removes is put in
//  the inventory's `removed` and not listed again.
//
//  A machine whose address is a host the user already keeps adopts that host rather than making a second one beside
//  it (2026-10-25: the Mac's "CalidaLab" and the droplet it is were two cards). The adopted host keeps its id, name,
//  user and group (one in no group joins the cloud's); and being the user's own, it is never removed by a listing or by
//  removing the inventory, only let go of (`CloudOrigin.adopted`). Hosts are found by their origin first, so a host
//  adopted on one device and made on another before the sync are one host after the next listing.
//

import CryptoKit
import Foundation

/// A cloud whose machines can be listed.
public enum CloudProvider: String, Codable, CaseIterable, Sendable {
    case digitalOcean, aws

    public var name: String {
        switch self {
        case .digitalOcean: "DigitalOcean"
        case .aws: "AWS"
        }
    }

    /// What its machines are called.
    public var machines: String {
        switch self {
        case .digitalOcean: "droplets"
        case .aws: "instances"
        }
    }

    /// The colour of its group: its brand's hue.
    public var colour: TileColour {
        switch self {
        case .digitalOcean: .hue(215)
        case .aws: .hue(35)
        }
    }
}

/// A provider's account whose machines are hosts here.
public struct CloudInventory: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var provider: CloudProvider
    /// As the user names it ("DigitalOcean", "AWS work").
    public var name: String
    /// The group its machines go in.
    public var groupID: UUID
    /// The user to log in as; empty: the provider's custom for each machine's image.
    public var user: String
    /// Connect to the machines' private addresses (through the group's Through), not their public ones.
    public var privateAddresses: Bool
    /// AWS's regions to list ("eu-west-1"); empty: every region the account has enabled.
    public var regions: [String]
    /// Machines the user removed, by the provider's id: not listed again.
    public var removed: [String]
    public var created: Date
    public var modified: Date

    public init(id: UUID = UUID(), provider: CloudProvider, name: String, groupID: UUID, user: String = "",
                privateAddresses: Bool = false, regions: [String] = [], removed: [String] = [], created: Date = .now,
                modified: Date = .now) {
        self.id = id
        self.provider = provider
        self.name = name
        self.groupID = groupID
        self.user = user
        self.privateAddresses = privateAddresses
        self.regions = regions
        self.removed = removed
        self.created = created
        self.modified = modified
    }
}

/// Which cloud machine a host is, and what the listing last set on it.
public struct CloudOrigin: Codable, Hashable, Sendable {
    public var inventory: UUID
    /// The provider's id for the machine (a droplet's number, an instance's "i-0abc…").
    public var machine: String
    /// The machine's name as last listed: the host's label follows it while they are the same.
    public var name: String
    /// The user the listing last set: the host's user follows the inventory while they are the same.
    public var user: String
    /// A host the user kept before the listing found it: let go of, never removed, when the machine goes.
    public var adopted: Bool

    public init(inventory: UUID, machine: String, name: String, user: String, adopted: Bool = false) {
        self.inventory = inventory
        self.machine = machine
        self.name = name
        self.user = user
        self.adopted = adopted
    }

    private enum CodingKeys: String, CodingKey { case inventory, machine, name, user, adopted }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        inventory = try c.decode(UUID.self, forKey: .inventory)
        machine = try c.decode(String.self, forKey: .machine)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        user = try c.decodeIfPresent(String.self, forKey: .user) ?? ""
        adopted = try c.decodeIfPresent(Bool.self, forKey: .adopted) ?? false
    }
}

/// One machine as a listing gives it, ready for the book.
public struct ListedMachine: Hashable, Sendable {
    public var id: String
    public var name: String
    /// The address to connect to; empty: none now (a stopped machine).
    public var address: String
    /// The user to log in as.
    public var user: String
    /// Its operating system as the probe names one ("ubuntu"); empty: not known.
    public var os: String

    public init(id: String, name: String, address: String, user: String, os: String) {
        self.id = id
        self.name = name
        self.address = address
        self.user = user
        self.os = os
    }
}

extension HostBook {
    /// The id of the host a machine of `inventory` is.
    public static func hostID(inventory: UUID, machine: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data("cloud\n\(inventory.uuidString)\n\(machine)".utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80  // version 8: a UUID made by its own rule (RFC 9562 §5.8)
        bytes[8] = (bytes[8] & 0x3F) | 0x80  // the RFC's variant
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }

    public func cloud(_ id: UUID) -> CloudInventory? {
        clouds.first { $0.id == id }
    }

    /// The inventory whose group `group` is, if any.
    public func cloud(ofGroup group: UUID) -> CloudInventory? {
        clouds.first { $0.groupID == group }
    }

    /// The hosts an inventory's listing made.
    public func hosts(ofCloud id: UUID) -> [SavedHost] {
        hosts.filter { $0.cloud?.inventory == id }
    }

    /// Adds an inventory, or puts a changed one in its place, changed now.
    public mutating func add(_ cloud: CloudInventory) {
        var cloud = cloud
        cloud.modified = .now
        receive(cloud)
    }

    /// Adds or changes an inventory as another device did, keeping its dates.
    public mutating func receive(_ cloud: CloudInventory) {
        if let index = clouds.firstIndex(where: { $0.id == cloud.id }) {
            clouds[index] = cloud
            return
        }
        let index = clouds.lastIndex { $0.created <= cloud.created }.map { $0 + 1 } ?? 0
        clouds.insert(cloud, at: index)
    }

    /// Removes an inventory with its hosts — those it adopted are let go of — and its group; the hosts removed.
    @discardableResult
    public mutating func removeCloud(_ id: UUID) -> [UUID] {
        guard let cloud = cloud(id) else { return [] }
        let gone = letGo(hosts(ofCloud: id).map(\.id))
        clouds.removeAll { $0.id == id }
        removeGroup(cloud.groupID)
        return gone
    }

    /// Removes cloud hosts, letting go of those adopted instead (no longer a machine, kept as the user's); those
    /// removed.
    private mutating func letGo(_ ids: [UUID]) -> [UUID] {
        var removed: [UUID] = []
        for id in ids {
            guard let index = hosts.firstIndex(where: { $0.id == id }) else { continue }
            if hosts[index].cloud?.adopted == true {
                hosts[index].cloud = nil
                hosts[index].modified = .now
            } else {
                remove(id)
                removed.append(id)
            }
        }
        return removed
    }

    /// An inventory removed on another device: forgotten here; its hosts and group come with their own removals.
    public mutating func receiveCloudRemoval(_ id: UUID) {
        clouds.removeAll { $0.id == id }
    }

    /// Removes a cloud's host and keeps its machine from being listed again.
    public mutating func removeFromCloud(_ hostID: UUID) {
        guard let origin = self[hostID]?.cloud, let index = clouds.firstIndex(where: { $0.id == origin.inventory })
        else { return }
        if !clouds[index].removed.contains(origin.machine) {
            clouds[index].removed.append(origin.machine)
            clouds[index].modified = .now
        }
        remove(hostID)
    }

    /// Takes a listing of an inventory's machines in: hosts made, kept current or removed (see the header). Returns
    /// whether the book changed, and the hosts removed.
    @discardableResult
    public mutating func merge(_ machines: [ListedMachine], into inventory: UUID) -> (changed: Bool, removed: [UUID]) {
        guard let cloud = cloud(inventory) else { return (false, []) }
        var changed = false
        var listed = Set<UUID>()
        let group = group(cloud.groupID) == nil ? nil : cloud.groupID
        for machine in machines where !cloud.removed.contains(machine.id) {
            let id = Self.hostID(inventory: inventory, machine: machine.id)
            // An adopted host first: of two hosts one device adopted and another made, the user's stays.
            let ofMachine = { (host: SavedHost) in host.cloud?.inventory == inventory && host.cloud?.machine == machine.id }
            let mine = hosts.firstIndex { ofMachine($0) && $0.cloud?.adopted == true }
                ?? hosts.firstIndex(where: ofMachine) ?? hosts.firstIndex { $0.id == id }
            if mine == nil, let index = adoptable(machine) {
                // The user's own host for this machine: it becomes the machine, keeping what the user set.
                var host = hosts[index]
                host.cloud = CloudOrigin(inventory: inventory, machine: machine.id, name: machine.name,
                                         user: machine.user, adopted: true)
                if host.groupID == nil { host.groupID = group }
                if host.os.isEmpty { host.os = machine.os }
                if host.platform.isEmpty { host.platform = "cloud" }
                host.modified = .now
                hosts[index] = host
                listed.insert(host.id)
                changed = true
                continue
            }
            guard let index = mine else {
                listed.insert(id)
                receive(SavedHost(id: id, label: machine.name, address: machine.address, user: machine.user,
                                  platform: "cloud", os: machine.os, groupID: group,
                                  cloud: CloudOrigin(inventory: inventory, machine: machine.id, name: machine.name,
                                                     user: machine.user)))
                changed = true
                continue
            }
            listed.insert(hosts[index].id)
            let before = hosts[index]
            var host = before
            var origin = before.cloud ?? CloudOrigin(inventory: inventory, machine: machine.id, name: before.label,
                                                     user: before.user)
            host.address = machine.address
            if host.label == origin.name { host.label = machine.name }
            if host.user == origin.user { host.user = machine.user }
            if host.os.isEmpty { host.os = machine.os }
            if host.platform.isEmpty { host.platform = "cloud" }
            origin.name = machine.name
            origin.user = machine.user
            host.cloud = origin
            if host != before {
                host.modified = .now
                hosts[index] = host
                changed = true
            }
        }
        let unlisted = hosts(ofCloud: inventory).map(\.id).filter { !listed.contains($0) }
        let gone = letGo(unlisted)
        return (changed || !unlisted.isEmpty, gone)
    }

    /// The user's own host (no cloud's) going to `machine`'s address, if it has one.
    private func adoptable(_ machine: ListedMachine) -> Int? {
        let address = machine.address.trimmingCharacters(in: .whitespaces).lowercased()
        guard !address.isEmpty else { return nil }
        return hosts.firstIndex {
            $0.cloud == nil && $0.address.trimmingCharacters(in: .whitespaces).lowercased() == address
        }
    }
}
