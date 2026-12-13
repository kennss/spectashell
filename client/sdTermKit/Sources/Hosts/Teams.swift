//
//  @file        Teams.swift
//  @description Groups shared with a team (Docs/design/07-TEAMS.md §1), as this device knows them: which groups are
//               shared, who owns each, who it is shared with and what this user may do in it. A shared group and its
//               hosts sync in the team's zone instead of the user's own; what is here is this device's knowledge of
//               that, never a record of its own.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-12-13
//
//  A group's hosts are its team's: a host moved into a shared group goes to the team's zone, and out of it back to the
//  user's own. So are its members' device keys (TeamMemberKey): each member who may change the team publishes their
//  device's public key there, for whoever logs in to a team's host to let them in (07-TEAMS.md §1). Who published a key
//  is what iCloud says made and last changed its record — never what the record says of itself: anyone allowed to change
//  the team could write another's name, or put their own key in another's record. Removing a team (it ended, or this
//  user left it) takes its group and hosts off this device; their forwards, favourites and snippets' hosts are this
//  user's own, and stay (`dropTeam`).
//
//  Who may log in to a team's host is what the host holds, not what a record says (Kennt's review, 2026-10-26): each line
//  put on is tagged with its team, member, device and kind (HostLine), and the sheet that lets members in reads them
//  back. So a device replaced, or a key made anew, leaves no line behind — its old line is seen on the host and goes at
//  the next save — and a member who left the team, whose records are gone, is still seen there until let out.
//

import CryptoKit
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
    /// system's Copy Link offers its owner to open it (07-TEAMS.md §1).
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

    /// The share with its owner's name and contact as `name` and `contact`, where it said none: iCloud leaves the owner
    /// unnamed in the share a member reads, and names them in the share's metadata (07-TEAMS.md §1).
    public func namingOwner(_ name: String, contact: String) -> TeamShare {
        var share = self
        for i in share.people.indices where share.people[i].role == .owner {
            if share.people[i].name.isEmpty { share.people[i].name = name }
            if share.people[i].contact.isEmpty { share.people[i].contact = contact }
        }
        return share
    }

    /// The share with what `known` said of each person — the same iCloud user — where it says nothing itself: a share
    /// read again before its owner's name is, at the next launch, would otherwise take the name away until it is.
    public func keepingNames(from known: TeamShare?) -> TeamShare {
        guard let known else { return self }
        var share = self
        for i in share.people.indices where !share.people[i].userID.isEmpty {
            guard let before = known.people.first(where: { $0.userID == share.people[i].userID }) else { continue }
            if share.people[i].name.isEmpty { share.people[i].name = before.name }
            if share.people[i].contact.isEmpty { share.people[i].contact = before.contact }
        }
        return share
    }
}

/// A team member's device key, published in the team's zone (see the file notes).
public struct TeamMemberKey: Codable, Sendable {
    /// The device it is the key of (the app's device id), and its name ("Robin's iPad").
    public var deviceID: String
    public var deviceName: String
    /// As authorized_keys writes a key, without a comment: "ecdsa-sha2-nistp256 AAAA…".
    public var key: String
    /// The device's listing key, the same way: put on a host beside the key, restricted to listing its kept shells
    /// (02-CONNECTIONS.md §3), so the device lists them with no login of its own; empty from a device before
    /// 2026-10-26.
    public var listingKey: String
    public var modified: Date
    /// Who published it: their iCloud user, when iCloud says the same user made its record and last changed it; nil
    /// when that is not known (this device's own, before iCloud has it) or not so — then it is not offered to let in.
    /// Not part of the item: iCloud sets it, no device writes it.
    public var publisher: String?

    public init(deviceID: String, deviceName: String, key: String, listingKey: String = "", modified: Date = .now,
                publisher: String? = nil) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.key = key
        self.listingKey = listingKey
        self.modified = modified
        self.publisher = publisher
    }

    private enum CodingKeys: String, CodingKey { case deviceID, deviceName, key, listingKey, modified, publisher }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        key = try c.decode(String.self, forKey: .key)
        listingKey = try c.decodeIfPresent(String.self, forKey: .listingKey) ?? ""
        modified = try c.decode(Date.self, forKey: .modified)
        publisher = try c.decodeIfPresent(String.self, forKey: .publisher)
    }

    /// The key's base64 blob, as a host's authorized_keys holds it.
    public var blob: String { Self.blob(of: key) }

    /// The listing key's blob; empty without one.
    public var listingBlob: String { Self.blob(of: listingKey) }

    private static func blob(of key: String) -> String {
        let fields = key.split(separator: " ")
        return fields.count >= 2 ? String(fields[1]) : ""
    }
}

extension TeamMemberKey: Hashable {
    /// What a device publishes, without who iCloud says published it.
    public static func == (a: TeamMemberKey, b: TeamMemberKey) -> Bool {
        a.deviceID == b.deviceID && a.deviceName == b.deviceName && a.key == b.key && a.listingKey == b.listingKey
            && a.modified == b.modified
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
        // A member's id is a tag of their lines on hosts (HostLine), one field.
        guard let publisher = key.publisher, !publisher.isEmpty, !publisher.contains(where: \.isWhitespace),
              !key.deviceID.isEmpty, !key.deviceID.contains(where: \.isWhitespace) else { return nil }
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

    /// A member's key as the line put on a host: the key, a comment naming the team, the person and the device, and the
    /// tags the host reads it back by (HostLine).
    public static func line(_ key: TeamMemberKey, person: TeamShare.Person, team: UUID, teamName: String) -> String {
        tagged(key.key, "SpectaShell team \(teamName): \(person.shownName) on \(key.deviceName)", team: team,
               member: person.userID, device: key.deviceID, kind: HostLine.login)
    }

    /// A member's listing key as the line handed to the host, which restricts it to listing; nil without one.
    public static func listingLine(_ key: TeamMemberKey, person: TeamShare.Person, team: UUID, teamName: String) -> String? {
        guard !key.listingKey.isEmpty else { return nil }
        return tagged(key.listingKey, "SpectaShell team \(teamName): \(person.shownName)'s listing on \(key.deviceName)",
                      team: team, member: person.userID, device: key.deviceID, kind: HostLine.listing)
    }

    /// A key someone sent (an authorized_keys line, pasted) as the line put on a host — tagged as sent, by its
    /// fingerprint, so it can be taken off again here; nil when it is no public key.
    public static func sentLine(_ pasted: String, team: UUID, teamName: String) -> String? {
        let fields = pasted.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: \.isWhitespace)
        guard fields.count >= 2, keyTypes.contains(String(fields[0])), Data(base64Encoded: String(fields[1])) != nil
        else { return nil }
        let comment = fields.count > 2 ? fields[2...].joined(separator: " ") : "a key someone sent"
        let fingerprint = keyFingerprint(String(fields[1])).replacingOccurrences(of: "SHA256:", with: "")
        return tagged("\(fields[0]) \(fields[1])", "SpectaShell team \(teamName): \(comment)", team: team,
                      member: HostLine.sent, device: fingerprint, kind: HostLine.login)
    }

    /// The key types a key someone sent may be.
    public static let keyTypes: Set<String> = [
        "ssh-ed25519", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521", "ssh-rsa",
        "sk-ssh-ed25519@openssh.com", "sk-ecdsa-sha2-nistp256@openssh.com"]

    /// `key`'s type and blob alone, then `text` cleaned and the tags. A name is a member's own to choose, so what in it
    /// reads as a tag, or would break the line, is taken out: the tags are the comment's last fields, and only they.
    private static func tagged(_ key: String, _ text: String, team: UUID, member: String, device: String,
                               kind: String) -> String {
        let keyFields = key.split(whereSeparator: \.isWhitespace).prefix(2)
        let words = text.split(whereSeparator: \.isWhitespace).filter { !$0.hasPrefix("sdterm-") }
        let tags = ["sdterm-team=\(team.uuidString)", "sdterm-member=\(member)", "sdterm-device=\(device)",
                    "sdterm-kind=\(kind)"]
        return (keyFields + words + tags.map { Substring($0) }).joined(separator: " ")
    }

    /// Where a member's device stands on a host, as the host says.
    public enum Standing: Hashable, Sendable {
        /// None of its lines are there.
        case off
        /// Its line holds its key.
        case on
        /// Its line holds another key: the device made its key anew, or was set up again. Saving puts its key now in
        /// place of the one there.
        case changed
        /// Its key is there in a line not its own — put on by hand, or as someone else's: nothing here changes it.
        case elsewhere
    }

    /// Where `key`'s device stands on a host whose tagged lines are `tagged` and which holds `present` (blobs) under
    /// any line.
    public static func standing(of key: TeamMemberKey, person: TeamShare.Person, tagged: [HostLine],
                                present: Set<String>) -> Standing {
        let own = tagged.filter { $0.isOf(person, key) && $0.kind == HostLine.login }
        if own.contains(where: { $0.blob == key.blob }) { return .on }
        if present.contains(key.blob) { return .elsewhere }
        return own.isEmpty ? .off : .changed
    }

    /// The team's lines on a host that are no device offered — someone no longer in the team, a device no longer
    /// theirs, a key whose record someone else changed, a key someone sent — by device, the login line first.
    public static func otherLines(_ tagged: [HostLine],
                                  offered: [(key: TeamMemberKey, person: TeamShare.Person)]) -> [[HostLine]] {
        var groups: [[HostLine]] = []
        for line in tagged where !offered.contains(where: { line.isOf($0.person, $0.key) }) {
            if let i = groups.firstIndex(where: { $0[0].member == line.member && $0[0].device == line.device }) {
                if line.kind == HostLine.login { groups[i].insert(line, at: 0) } else { groups[i].append(line) }
            } else {
                groups.append([line])
            }
        }
        return groups
    }

    /// What saving Who May Log In… does on a host: the lines to put on — keys, and listing keys the host restricts —
    /// the members all of whose lines go, and the keys (blobs) whose tagged lines go; and each change, for the sheet.
    public struct LetIn: Equatable, Sendable {
        public var add: [String] = []
        public var addListing: [String] = []
        public var removeMembers: [String] = []
        public var removeTagged: [String] = []
        /// Each key put on or taken off, as the sheet lists it before saving.
        public var changes: [Change] = []

        public init() {}

        public var isEmpty: Bool { add.isEmpty && addListing.isEmpty && removeMembers.isEmpty && removeTagged.isEmpty }
    }

    /// One key a save puts on or takes off.
    public struct Change: Hashable, Sendable {
        public var adds: Bool
        /// Whose and which: "Robin Lee on Robin's iPad", "Robin Lee's listing on Robin's iPad".
        public var name: String
        public var fingerprint: String

        public init(adds: Bool, name: String, fingerprint: String) {
            self.adds = adds
            self.name = name
            self.fingerprint = fingerprint
        }
    }

    /// What to do on a host whose team's lines are `tagged`, and which holds `present` (blobs) under any line, so that
    /// exactly the devices in `wanted` (DeviceRow ids) may log in, and of the other lines exactly those in `keep`
    /// (DeviceRow ids of otherLines) stay. A device let in has its key and its listing key, and no other line of its
    /// own — one it held before, from a key it made anew, goes; one let out has none. A member none of whose lines stay
    /// is taken off by member, so a line put on since the host was read goes too. A device whose key is there in
    /// another line is left as it is.
    public static func letIn(_ offered: [(key: TeamMemberKey, person: TeamShare.Person)], tagged: [HostLine],
                             present: Set<String>, wanted: Set<String>, keep: Set<String>, team: UUID,
                             teamName: String) -> LetIn {
        var plan = LetIn()
        var going: [HostLine] = []
        var staying: [HostLine] = []
        var adding: Set<String> = []
        func name(_ line: HostLine) -> String { line.comment.replacingOccurrences(of: "SpectaShell team \(teamName): ", with: "") }
        for (key, person) in offered {
            let own = tagged.filter { $0.isOf(person, key) }
            if standing(of: key, person: person, tagged: tagged, present: present) == .elsewhere {
                staying += own
                continue
            }
            guard wanted.contains(HostLine.id(person.userID, key.deviceID)) else {
                going += own
                continue
            }
            for line in own {
                let current = line.kind == HostLine.login ? key.blob : line.kind == HostLine.listing ? key.listingBlob : ""
                if line.blob == current { staying.append(line) } else { going.append(line) }
            }
            let shown = "\(person.shownName) on \(key.deviceName)"
            if !own.contains(where: { $0.kind == HostLine.login && $0.blob == key.blob }) {
                plan.add.append(line(key, person: person, team: team, teamName: teamName))
                adding.insert(person.userID)
                plan.changes.append(Change(adds: true, name: shown, fingerprint: keyFingerprint(key.blob)))
            }
            if !key.listingBlob.isEmpty, !present.contains(key.listingBlob),
               let listing = listingLine(key, person: person, team: team, teamName: teamName) {
                plan.addListing.append(listing)
                adding.insert(person.userID)
                plan.changes.append(Change(adds: true, name: "\(person.shownName)'s listing on \(key.deviceName)",
                                           fingerprint: keyFingerprint(key.listingBlob)))
            }
        }
        for group in otherLines(tagged, offered: offered) {
            if keep.contains(group[0].id) { staying += group } else { going += group }
        }
        for line in going {
            plan.changes.append(Change(adds: false, name: name(line), fingerprint: keyFingerprint(line.blob)))
        }
        // A member none of whose lines stay, and none put on: taken off by member.
        for member in Set(going.map(\.member)).sorted()
        where member != HostLine.sent && !staying.contains(where: { $0.member == member }) && !adding.contains(member) {
            plan.removeMembers.append(member)
        }
        for line in going where !plan.removeMembers.contains(line.member) && !plan.removeTagged.contains(line.blob) {
            plan.removeTagged.append(line.blob)
        }
        return plan
    }

    /// This user shared it.
    public var isMine: Bool { owner.isEmpty }

    /// Whether this user may change the group and its hosts: its owner, or someone it is shared with to edit.
    public var canEdit: Bool { isMine || (share?.canEdit ?? false) }
}

/// A line of a host's authorized_keys tagged as a team member's (GroupTeam.line), as the host says.
public struct HostLine: Hashable, Sendable {
    /// Its tags: the member (an iCloud user, or `sent`), their device's id (a sent key's: its fingerprint), and its kind.
    public var member: String
    public var device: String
    public var kind: String
    /// Its key's base64 blob.
    public var blob: String
    /// Its comment before the tags: "SpectaShell team GPU Lab: Robin Lee on Robin's iPad".
    public var comment: String

    public static let login = "login"
    public static let listing = "listing"
    /// The member of a key someone sent, pasted in Who May Log In….
    public static let sent = "sent"

    public init(member: String, device: String, kind: String, blob: String, comment: String) {
        self.member = member
        self.device = device
        self.kind = kind
        self.blob = blob
        self.comment = comment
    }

    /// Its device's id among the sheet's rows.
    public var id: String { Self.id(member, device) }

    /// A device's id among the sheet's rows: its member's and its own.
    public static func id(_ member: String, _ device: String) -> String { "\(member)/\(device)" }

    /// Whether it is `key`'s device's line, as `person` published it.
    func isOf(_ person: TeamShare.Person, _ key: TeamMemberKey) -> Bool {
        member == person.userID && device == key.deviceID
    }
}

/// A key's fingerprint as OpenSSH prints it ("SHA256:…", base64 without padding), from its blob; empty when the blob is
/// no base64.
public func keyFingerprint(_ blob: String) -> String {
    guard let data = Data(base64Encoded: blob) else { return "" }
    return "SHA256:" + Data(SHA256.hash(data: data)).base64EncodedString().replacingOccurrences(of: "=", with: "")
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
