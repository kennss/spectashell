//
//  @file        TeamControls.swift
//  @description Sharing a group with a team (Docs/design/07-TEAMS.md §1), as a group's page offers it: Share… — the
//               system's sheet, which invites people by email or phone number through Messages, Mail or a link — and,
//               once shared, Manage Sharing… (the same sheet, on the group's share) and Stop Sharing…; for a group
//               someone else shares, Leave Team…, and Send My Key… to one shared to view only, whose key cannot be
//               published in it. And the line that says who a group is shared with.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-30
//
//  Only the people invited can open an invitation (CKAllowedSharingOptions.specifiedRecipientsOnly); the owner chooses,
//  for each, whether they may change the group or only view it. The share is made when the user picks how to send it
//  (prepareShare), so a sheet dismissed before that shares nothing.
//
//  Share… and Manage Sharing… open the app's own sheet first (TeamShareSheet), which says what a member let in on a
//  host may do there — every shell of its account, this release trusting them with all of it (a review of 2026-10-26) —
//  and from which the system's sheet invites people. What the actions present is attached to the group's page
//  (TeamPresentations), not to them: on the iPhone they are a menu's items, and a menu's item presents nothing.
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

/// What a group's page shows over itself for its team: the sheet that shares it, and the questions before stopping or
/// leaving. Attached to the page, not to the actions: on the iPhone they are a menu's items, and what a menu's item
/// presents is never shown.
enum TeamPresentation: Identifiable {
    case share, stop, leave
    var id: Self { self }
}

/// What a group's page offers for its team: Share…, Manage Sharing… and Stop Sharing… to its owner, Leave Team… to the
/// people it is shared with. Nothing without iCloud, or for a cloud's group. What they present is TeamPresentations'.
struct TeamActions: View {
    let group: HostGroup
    @Bindable var connect: ConnectModel
    @Binding var presenting: TeamPresentation?
    @Environment(AppSync.self) private var sync: AppSync?

    var body: some View {
        // The team as iCloud has it now, its page opened: who it is shared with, its hosts and keys (CloudSync.read).
        Group { actions }.onAppear { connect.lookedAtTeam(group.id) }
    }

    @ViewBuilder private var actions: some View {
        let team = connect.book.teams[group.id]
        if let sync, sync.isSyncing, connect.book.cloud(ofGroup: group.id) == nil {
            if team?.isMine ?? true {
                Button(team == nil ? "Share…" : "Manage Sharing…", systemImage: "person.2") { presenting = .share }
                    .accessibilityIdentifier("group.share")
                if team != nil {
                    Button("Stop Sharing…", systemImage: "person.2.slash", role: .destructive) { presenting = .stop }
                }
            } else {
                // Viewing only, this device cannot publish its key in the team: it is sent instead (07-TEAMS.md §1).
                if team?.canEdit == false, let line = sync.deviceKeyLine {
                    ShareLink(item: line, subject: Text("My key for \(group.name)"),
                              message: Text("This is my device's key for \(group.name) in \(AppName.shown). In "
                                            + "\(AppName.shown), open a host's Who May Log In… and paste it there.")) {
                        Label("Send My Key…", systemImage: "key")
                    }
                }
                Button("Leave Team…", systemImage: "rectangle.portrait.and.arrow.right", role: .destructive) {
                    presenting = .leave
                }
            }
        }
    }
}

/// Presents what TeamActions asks for, over a group's page.
struct TeamPresentations: ViewModifier {
    let group: HostGroup
    let connect: ConnectModel
    @Binding var presenting: TeamPresentation?
    @Environment(AppSync.self) private var sync: AppSync?
    @State private var failure: String?

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: Binding(get: { presenting == .share }, set: { if !$0 { presenting = nil } })) {
                if let sync {
                    TeamShareSheet(group: group, team: connect.book.teams[group.id], sync: sync) { presenting = nil }
                }
            }
            .confirmationDialog(presenting == .stop ? "Stop sharing \(group.name)?" : "Leave \(group.name)?",
                                isPresented: Binding(get: { presenting == .stop || presenting == .leave },
                                                     set: { if !$0 { presenting = nil } }),
                                titleVisibility: .visible, presenting: presenting) { which in
                switch which {
                case .stop:
                    Button("Stop Sharing", role: .destructive) { sync?.endTeam(group.id) }
                case .leave:
                    Button("Leave", role: .destructive) { leave() }
                case .share:
                    EmptyView()
                }
            } message: { which in
                switch which {
                case .stop: Text("The people it is shared with lose the group and its hosts. It stays yours.")
                case .leave: Text("The group and its hosts leave your devices. Whoever shares it can invite you again.")
                case .share: EmptyView()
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

/// What sharing a group with a team lets people do, said before the system's sheet invites them or changes who is in
/// it (Share…, Manage Sharing…): a member let in on a host logs in as its account, so this release trusts them with
/// all of it (07-TEAMS.md §1).
struct TeamShareSheet: View {
    let group: HostGroup
    let team: GroupTeam?
    let sync: AppSync
    let done: () -> Void
    @State private var share: CKShare?
    @State private var shareRead = false

    var body: some View {
        SDSheet(title: team == nil ? "Share \(group.name)" : "Sharing \(group.name)", confirm: "Done", canConfirm: true,
                onConfirm: done, onCancel: done) {
            FormSection(title: "What the team gets") {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Everyone you invite sees \(group.name) and its hosts. For each, you choose whether they may "
                         + "change them or only view them.")
                    Text(teamTrustNote).foregroundStyle(SD.amber)
                    Text("Give each person an account of their own on a host to keep them apart.")
                        .foregroundStyle(SD.sub)
                }
                .font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
            if team == nil || shareRead {
                ShareLink(item: TeamInvite(group: group, share: share, sync: sync), preview: SharePreview(group.name)) {
                    Label(team == nil ? "Invite People…" : "Manage People…", systemImage: "person.2")
                }
                .buttonStyle(.sdPrimary)
                .accessibilityIdentifier("team.invite")
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task {
            if team?.isMine == true { share = await sync.existingShare(of: group.id) }
            shareRead = true
        }
    }
}

/// What a member let in on a team's host may do there: this release trusts them with all of its account (07-TEAMS.md
/// §1), and the sheets that share a group and let people in say so.
let teamTrustNote = "A member you let in on a host logs in as that host's account: they can see and control every "
    + "shell of that account there, yours too, and do anything the account may."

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
/// the app shares with the people invited only (07-TEAMS.md §1); nil otherwise.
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
    // The owner by name, else where iCloud says they can be reached; iCloud names them to a member through the share's
    // metadata (CloudSync.askOwner).
    let person = people.first { $0.role == .owner }
    let owner = person.map { $0.name.isEmpty ? $0.contact : $0.name } ?? ""
    let whose = owner.isEmpty ? "A team" : "\(owner)'s team"
    switch team.share?.role {
    case .viewer: return whose + " · view only"
    case .editor, .owner: return whose
    case nil: return whose
    }
}
