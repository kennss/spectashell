//
//  @file        Teams.swift
//  @description Groups shared with a team (Docs/DESIGN.md §6.9), as this device knows them: which groups are shared,
//               who owns each, who it is shared with and what this user may do in it. A shared group and its hosts sync
//               in the team's zone instead of the user's own; what is here is this device's knowledge of that, never a
//               record of its own.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-26
//
//  A group's hosts are its team's: a host moved into a shared group goes to the team's zone, and out of it back to the
//  user's own. So are its members' device keys (TeamMemberKey): each member who may change the team publishes their
//  device's public key there, for whoever logs in to a team's host to let them in (DESIGN.md §6.9). Who published a key
//  is what iCloud says made and last changed its record — never what the record says of itself: anyone allowed to change
//  the team could write another's name, or put their own key in another's record. Removing a team (it ended, or this user left it) takes its group and hosts off this device; their
//  forwards, favourites and snippets' hosts are this user's own, and stay (`dropTeam`).
//

import Foundation

/// How a team's group is shared, as its share says.
public struct TeamShare: Codable, Hashable, Sendable {
    /// What a person may do in it.
    public enum Role: String, Codable, Sendable {
        /// Shared it: adds and removes people, changes everything.
        case owner
        /// May change what it holds.
        case editor
        /// May read it and connect, change nothing.
        case viewer
    }

    /// One person it is shared with.
    public struct Person: Codable, Hashable, Sendable {
        /// Their name as their Apple ID gives it; empty when iCloud does not say — as for someone invited who has not
        /// accepted yet.
        public var name: String
        /// The email address or phone number they were invited at; empty when iCloud does not say.
        public var contact: String
        public var role: Role
        /// They accepted the invitation.
        public var accepted: Bool

        /// Their iCloud user, as a record's creator names it; empty when iCloud does not say.
        public var userID: String

        public init(name: String, contact: String = "", role: Role, accepted: Bool, userID: String = "") {
            self.name = name
            self.contact = contact
            self.role = role
            self.accepted = accepted
            self.userID = userID
        }

        private enum CodingKeys: String, CodingKey { case name, contact, role, accepted, userID }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            contact = try c.decodeIfPresent(String.self, forKey: .contact) ?? ""
            role = try c.decode(Role.self, forKey: .role)
            accepted = try c.decodeIfPresent(Bool.self, forKey: .accepted) ?? false
            userID = try c.decodeIfPresent(String.self, forKey: .userID) ?? ""
        }

        /// How the app names them: their name, else where they were invited, else "someone".
        public var shownName: String {
            if !name.isEmpty { return name }
            return contact.isEmpty ? "someone" : contact
        }
    }

    /// What this user may do.
    public var role: Role
    /// Everyone it is shared with, the owner first.
    public var people: [Person]
    /// Anyone with its link may join it, not only the people invited: the app shares with those only, but the
    /// system's Copy Link offers its owner to open it (DESIGN.md §6.9).
    public var openLink: Bool

    public init(role: Role, people: [Person], openLink: Bool = false) {
        self.role = role
        self.people = people
        self.openLink = openLink
    }

    private enum CodingKeys: String, CodingKey { case role, people, openLink }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        role = try c.decode(Role.self, forKey: .role)
        people = try c.decodeIfPresent([Person].self, forKey: .people) ?? []
        openLink = try c.decodeIfPresent(Bool.self, forKey: .openLink) ?? false
    }

    /// Whether this user may change what it holds.
    public var canEdit: Bool { role != .viewer }
}

/// A team member's device key, published in the team's zone (see the file notes).
public struct TeamMemberKey: Codable, Sendable {
    /// The device it is the key of (the app's device id), and its name ("Robin's iPad").
    public var deviceID: String
    public var deviceName: String
    /// As authorized_keys writes a key, without a comment: "ecdsa-sha2-nistp256 AAAA…".
    public var key: String
    public var modified: Date
    /// Who published it: their iCloud user, when iCloud says the same user made its record and last changed it; nil
    /// when that is not known (this device's own, before iCloud has it) or not so — then it is not offered to let in.
    /// Not part of the item: iCloud sets it, no device writes it.
    public var publisher: String?

    public init(deviceID: String, deviceName: String, key: String, modified: Date = .now, publisher: String? = nil) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.key = key
        self.modified = modified
        self.publisher = publisher
    }

    /// The key's base64 blob, as a host's authorized_keys holds it.
    public var blob: String {
        let fields = key.split(separator: " ")
        return fields.count >= 2 ? String(fields[1]) : ""
    }
}

extension TeamMemberKey: Hashable {
    /// What a device publishes, without who iCloud says published it.
    public static func == (a: TeamMemberKey, b: TeamMemberKey) -> Bool {
        a.deviceID == b.deviceID && a.deviceName == b.deviceName && a.key == b.key && a.modified == b.modified
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(deviceID)
        hasher.combine(key)
    }
}

/// A group shared with a team, as this device knows it.
public struct GroupTeam: Codable, Hashable, Sendable {
    /// Who owns the team: empty when this user shared the group; else the owner, as iCloud names the user.
    public var owner: String
    /// Who it is shared with, as its share last said; nil until read.
    public var share: TeamShare?
    /// Its members' device keys, as its zone holds them, this device's own among them once published.
    public var memberKeys: [TeamMemberKey]

    public init(owner: String = "", share: TeamShare? = nil, memberKeys: [TeamMemberKey] = []) {
        self.owner = owner
        self.share = share
        self.memberKeys = memberKeys
    }

    private enum CodingKeys: String, CodingKey { case owner, share, memberKeys }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        owner = try c.decodeIfPresent(String.self, forKey: .owner) ?? ""
        share = try c.decodeIfPresent(TeamShare.self, forKey: .share)
        memberKeys = try c.decodeIfPresent([TeamMemberKey].self, forKey: .memberKeys) ?? []
    }

    /// The person who published `key`, among those it is shared with now; nil when not known, or no longer in it.
    public func publisher(of key: TeamMemberKey) -> TeamShare.Person? {
        guard let publisher = key.publisher, !publisher.isEmpty else { return nil }
        return share?.people.first { $0.userID == publisher }
    }

    /// The members' keys a device may let in on a host — each published by someone in the team now — and those it
    /// shows without offering (their record changed by someone else, or their publisher gone); `device`'s own is
    /// neither, as it is no teammate's.
    public func keysToLetIn(excluding device: String) -> (offered: [(key: TeamMemberKey, person: TeamShare.Person)],
                                                          unoffered: [TeamMemberKey]) {
        var offered: [(TeamMemberKey, TeamShare.Person)] = []
        var unoffered: [TeamMemberKey] = []
        for key in memberKeys where key.deviceID != device {
            if let person = publisher(of: key) { offered.append((key, person)) } else { unoffered.append(key) }
        }
        return (offered, unoffered)
    }

    /// A member's key as the line put on a host: the key, and a comment naming the team, the person and the device.
    public static func line(_ key: TeamMemberKey, person: TeamShare.Person, team: String) -> String {
        "\(key.key) SpectaShell team \(team): \(person.shownName) on \(key.deviceName)".replacingOccurrences(of: "\n", with: " ")
    }

    /// This user shared it.
    public var isMine: Bool { owner.isEmpty }

    /// Whether this user may change the group and its hosts: its owner, or someone it is shared with to edit.
    public var canEdit: Bool { isMine || (share?.canEdit ?? false) }
}

extension HostBook {
    /// The team a host belongs to through its group, if any.
    public func team(of host: SavedHost) -> GroupTeam? {
        host.groupID.flatMap { teams[$0] }
    }

    /// Whether this user may change `host` (a host of a team shared with them to view only may not be).
    public func canEdit(_ host: SavedHost) -> Bool {
        team(of: host)?.canEdit ?? true
    }

    /// Whether this user may change group `id` and its hosts.
    public func canEdit(group id: UUID) -> Bool {
        teams[id]?.canEdit ?? true
    }

    /// Makes group `group` a team's, or (nil) the user's own again.
    public mutating func setTeam(_ team: GroupTeam?, for group: UUID) {
        teams[group] = team
    }

    /// A host removed on another device, or in a team: forgotten here. Its forwards and favourites stay: the device
    /// that removed it removes them too, and their removals come of their own; a host that moved into a team's zone
    /// looks removed from the user's own, and must not take them along.
    public mutating func receiveRemoval(_ id: UUID) {
        hosts.removeAll { $0.id == id }
    }

    /// A member's device key, published, changed or removed in the team's zone.
    public mutating func receive(_ key: TeamMemberKey?, deviceID: String, in group: UUID) {
        guard var team = teams[group] else { return }
        team.memberKeys.removeAll { $0.deviceID == deviceID }
        if let key {
            let index = team.memberKeys.firstIndex { $0.deviceName > key.deviceName } ?? team.memberKeys.endIndex
            team.memberKeys.insert(key, at: index)
        }
        teams[group] = team
    }

    /// A team that ended, or that this user left: its group and its hosts leave this device, and the team with them.
    /// Returns the hosts that left.
    @discardableResult
    public mutating func dropTeam(_ group: UUID) -> [UUID] {
        let gone = hosts.filter { $0.groupID == group }.map(\.id)
        hosts.removeAll { $0.groupID == group }
        receiveGroupRemoval(group)
        teams[group] = nil
        return gone
    }
}
