//
//  @file        TeamControls.swift
//  @description Sharing a group with a team (Docs/DESIGN.md §6.9), as a group's page offers it: Share… — the system's
//               sheet, which invites people by email or phone number through Messages, Mail or a link — and, once
//               shared, Manage Sharing… (the same sheet, on the group's share) and Stop Sharing…; for a group someone
//               else shares, Leave Team…, and Send My Key… to one shared to view only, whose key cannot be published in
//               it. And the line that says who a group is shared with.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-26
//
//  Only the people invited can open an invitation (CKAllowedSharingOptions.specifiedRecipientsOnly); the owner chooses,
//  for each, whether they may change the group or only view it. The share is made when the user picks how to send it
//  (prepareShare), so a sheet dismissed before that shares nothing.
//
//  A cloud's group is not offered: its hosts are its account's listing, made again on each listing by whoever holds
//  the account's credentials, which a team never has.
//

import CloudKit
import CoreTransferable
import Hosts
import SwiftUI
import Sync

/// A group's invitation, as the system's sharing sheet takes it: its share once made, or how to make it.
struct TeamInvite: Transferable {
    let group: HostGroup
    /// The group's share, when it is shared already: the sheet then manages it.
    let share: CKShare?
    let sync: AppSync

    /// Invited people only; each may be let to change the group, or only view it.
    static let options = CKAllowedSharingOptions(allowedParticipantPermissionOptions: .any,
                                                 allowedParticipantAccessOptions: .specifiedRecipientsOnly)

    static var transferRepresentation: some TransferRepresentation {
        CKShareTransferRepresentation { invite in
            let container = CKContainer(identifier: AppSync.containerID)
            if let share = invite.share {
                return .existing(share, container: container, allowedSharingOptions: options)
            }
            let sync = invite.sync, group = invite.group
            return .prepareShare(container: container, allowedSharingOptions: options) {
                try await sync.share(group)
            }
        }
    }
}

/// What a group's page offers for its team: Share…, Manage Sharing… and Stop Sharing… to its owner, Leave Team… to the
/// people it is shared with. Nothing without iCloud, or for a cloud's group.
struct TeamActions: View {
    let group: HostGroup
    @Bindable var connect: ConnectModel
    @Environment(AppSync.self) private var sync: AppSync?
    @State private var share: CKShare?
    @State private var confirming: Confirmation?
    @State private var failure: String?

    private enum Confirmation: Identifiable {
        case stop, leave
        var id: Self { self }
    }

    var body: some View {
        let team = connect.book.teams[group.id]
        Group {
            if let sync, sync.isSyncing, connect.book.cloud(ofGroup: group.id) == nil {
                if team?.isMine ?? true {
                    ShareLink(item: TeamInvite(group: group, share: share, sync: sync), preview: SharePreview(group.name)) {
                        Label(team == nil ? "Share…" : "Manage Sharing…", systemImage: "person.2")
                    }
                    .accessibilityIdentifier("group.share")
                    if team != nil {
                        Button("Stop Sharing…", systemImage: "person.2.slash", role: .destructive) { confirming = .stop }
                    }
                } else {
                    // Viewing only, this device cannot publish its key in the team: it is sent instead (§6.9).
                    if team?.canEdit == false, let line = sync.deviceKeyLine {
                        ShareLink(item: line, subject: Text("My key for \(group.name)"),
                                  message: Text("This is my device's key for \(group.name) in \(AppName.shown). In "
                                                + "\(AppName.shown), open a host's Who May Log In… and paste it there.")) {
                            Label("Send My Key…", systemImage: "key")
                        }
                    }
                    Button("Leave Team…", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                        confirming = .leave
                    }
                }
            }
        }
        .task(id: team?.isMine) {
            if team?.isMine == true, let sync { share = await sync.existingShare(of: group.id) }
        }
        .confirmationDialog(confirming == .stop ? "Stop sharing \(group.name)?" : "Leave \(group.name)?",
                            isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }),
                            titleVisibility: .visible, presenting: confirming) { which in
            switch which {
            case .stop:
                Button("Stop Sharing", role: .destructive) { sync?.endTeam(group.id) }
            case .leave:
                Button("Leave", role: .destructive) { leave() }
            }
        } message: { which in
            switch which {
            case .stop: Text("The people it is shared with lose the group and its hosts. It stays yours.")
            case .leave: Text("The group and its hosts leave your devices. Whoever shares it can invite you again.")
            }
        }
        .alert("The team could not be left", isPresented: Binding(get: { failure != nil }, set: { if !$0 { failure = nil } })) {
            Button("OK") {}
        } message: {
            Text(failure ?? "")
        }
    }

    private func leave() {
        guard let sync else { return }
        Task {
            do {
                try await sync.leave(group.id)
            } catch {
                failure = error.localizedDescription
            }
        }
    }
}

/// Says why an invitation to a team could not be taken, over the window (AppSync.acceptFailure).
struct TeamInvitationAlert: ViewModifier {
    @Environment(AppSync.self) private var sync: AppSync?

    func body(content: Content) -> some View {
        content.alert("The invitation could not be opened",
                      isPresented: Binding(get: { sync?.acceptFailure != nil }, set: { if !$0 { sync?.acceptFailure = nil } })) {
            Button("OK") {}
        } message: {
            Text(sync?.acceptFailure ?? "")
        }
    }
}

/// A warning for the owner of a team's group whose link anyone may open — the system's Copy Link offers that, though
/// the app shares with the people invited only (DESIGN.md §6.9); nil otherwise.
@MainActor
func teamWarning(_ team: GroupTeam?) -> String? {
    guard let team, team.isMine, team.share?.openLink == true else { return nil }
    return "Anyone with the link can join this group and see its hosts. Manage Sharing… sets it back to the people "
        + "you invite."
}

/// Who a team's group is shared with, for its page: "Shared with Robin, Mina" to its owner; "Kennt Kim's team · view
/// only" to the people it is shared with. Nil for a group of the user's own.
@MainActor
func teamLine(_ team: GroupTeam?) -> String? {
    guard let team else { return nil }
    let people = team.share?.people ?? []
    if team.isMine {
        let others = people.filter { $0.role != .owner }
        guard !others.isEmpty else { return "Shared · no one has joined yet" }
        let names = others.map { $0.shownName + ($0.accepted ? "" : " (invited)") }
        return "Shared with " + names.joined(separator: ", ")
    }
    let owner = people.first { $0.role == .owner }?.name ?? ""
    let whose = owner.isEmpty ? "A team" : "\(owner)'s team"
    switch team.share?.role {
    case .viewer: return whose + " · view only"
    case .editor, .owner: return whose
    case nil: return whose
    }
}
