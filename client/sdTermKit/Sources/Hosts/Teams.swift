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
//  user's own. Removing a team (it ended, or this user left it) takes its group and hosts off this device; their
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

        public init(name: String, contact: String = "", role: Role, accepted: Bool) {
            self.name = name
            self.contact = contact
            self.role = role
            self.accepted = accepted
        }

        private enum CodingKeys: String, CodingKey { case name, contact, role, accepted }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
            contact = try c.decodeIfPresent(String.self, forKey: .contact) ?? ""
            role = try c.decode(Role.self, forKey: .role)
            accepted = try c.decodeIfPresent(Bool.self, forKey: .accepted) ?? false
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

/// A group shared with a team, as this device knows it.
public struct GroupTeam: Codable, Hashable, Sendable {
    /// Who owns the team: empty when this user shared the group; else the owner, as iCloud names the user.
    public var owner: String
    /// Who it is shared with, as its share last said; nil until read.
    public var share: TeamShare?

    public init(owner: String = "", share: TeamShare? = nil) {
        self.owner = owner
        self.share = share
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
