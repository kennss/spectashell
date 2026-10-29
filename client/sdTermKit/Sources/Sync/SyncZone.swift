//
//  @file        SyncZone.swift
//  @description The zones records sync in (Docs/design/06-SYNC.md §1, 07-TEAMS.md §1): the user's own, `sdTerm`, and
//               one per team — a group shared with other people — named after its group, in its owner's private
//               database; the people it is shared with find it in their shared database. And a team's share as the app
//               shows it (TeamShare).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-30
//
//  A zone is named by its name and its owner, as CloudKit names it: in the owner's own private database the owner is
//  CKCurrentUserDefaultName; in another user's shared database it is the owner's user record name ("_3f9a…"). A team's
//  zone is "team-<group id>", so whoever reads its records knows the group they belong to before the group's record.
//

import CloudKit
import Foundation
import Hosts

/// A zone of records.
public struct SyncZone: Hashable, Codable, Sendable, CustomStringConvertible {
    public let name: String
    /// The owner's user record name; CKCurrentUserDefaultName for this user.
    public let owner: String

    public init(name: String, owner: String = CKCurrentUserDefaultName) {
        self.name = name
        self.owner = owner
    }

    public init(_ id: CKRecordZone.ID) {
        self.init(name: id.zoneName, owner: id.ownerName)
    }

    /// The user's own zone, in their private database.
    public static let personal = SyncZone(name: "sdTerm")

    /// The zone of a team: group `group`, shared by `owner` (this user when it is CKCurrentUserDefaultName).
    public static func team(_ group: UUID, owner: String = CKCurrentUserDefaultName) -> SyncZone {
        SyncZone(name: teamPrefix + group.uuidString, owner: owner)
    }

    static let teamPrefix = "team-"

    public var zoneID: CKRecordZone.ID { CKRecordZone.ID(zoneName: name, ownerName: owner) }

    /// Another user owns it: it is in this user's shared database.
    public var isShared: Bool { owner != CKCurrentUserDefaultName }

    /// The group a team's zone holds; nil for the user's own zone, or a zone sdTerm did not make.
    public var teamGroup: UUID? {
        guard name.hasPrefix(Self.teamPrefix) else { return nil }
        return UUID(uuidString: String(name.dropFirst(Self.teamPrefix.count)))
    }

    /// Whether sdTerm syncs records in it: the user's own zone and teams'.
    public var isSynced: Bool { self == .personal || teamGroup != nil }

    public var description: String { owner == CKCurrentUserDefaultName ? name : "\(name)@\(owner)" }
}

extension TeamShare {
    /// A team's share as the app shows it: what this user may do, and everyone in it — the owner, then those who
    /// accepted, then those invited.
    public init(_ share: CKShare) {
        func role(_ participant: CKShare.Participant) -> Role {
            if participant.role == .owner { return .owner }
            return participant.permission == .readWrite ? .editor : .viewer
        }
        func name(_ participant: CKShare.Participant) -> String {
            guard let components = participant.userIdentity.nameComponents else { return "" }
            return PersonNameComponentsFormatter.localizedString(from: components, style: .default)
        }
        // As a record's creator names them: this user as CKCurrentUserDefaultName, as iCloud names the records this
        // user made; anyone else by their user record.
        func userID(_ participant: CKShare.Participant) -> String {
            if participant == share.currentUserParticipant { return CKCurrentUserDefaultName }
            return participant.userIdentity.userRecordID?.recordName ?? ""
        }
        func contact(_ participant: CKShare.Participant) -> String {
            let lookup = participant.userIdentity.lookupInfo
            return lookup?.emailAddress ?? lookup?.phoneNumber ?? ""
        }
        let people = share.participants
            .filter { $0.acceptanceStatus != .removed }
            // The owner, then those who accepted, then those invited, each by name.
            .sorted { a, b in
                func rank(_ p: CKShare.Participant) -> Int { p.role == .owner ? 0 : p.acceptanceStatus == .accepted ? 1 : 2 }
                return (rank(a), name(a)) < (rank(b), name(b))
            }
            .map { Person(name: name($0), contact: contact($0), role: role($0), accepted: $0.acceptanceStatus == .accepted,
                          userID: userID($0)) }
        self.init(role: share.currentUserParticipant.map(role) ?? .viewer, people: people,
                  openLink: share.publicPermission != .none)
    }
}
