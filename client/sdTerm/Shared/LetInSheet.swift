//
//  @file        LetInSheet.swift
//  @description Who may log in to a team's host with their own key (Docs/design/07-TEAMS.md §1), as the host says: each
//               member's device whose key the team holds, on or off the host's authorized_keys; the team's other lines
//               there (someone no longer in the team, a device no longer theirs, a key someone sent); and a key someone
//               sent (a member the team is shared with to view only, who cannot publish one). Saving puts on and takes
//               off what changed, each listed first with its key's fingerprint, over this device's own login there.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-11-27
//
//  What is on the host is read from the host: every line the app puts there is tagged with its team, member, device and
//  kind (GroupTeam.line, HostLine), and the core reads them back (Kennt's review, 2026-10-26). So a device replaced, or a
//  key made anew, is seen as the line it left behind and goes at the save; a member who left the team, whose records are
//  gone, is still seen there, and goes unless kept; and only the team's tagged lines can be taken off from here — never
//  the owner's own keys, or one put on by hand.
//
//  A member's key is offered only when iCloud says who published it (TeamMemberKey.publisher) and that person is in
//  the team now; another — its record changed by someone else, or its publisher gone from the team — is shown, not
//  offered: letting a key in lets whoever holds it do anything the host's account may. A device whose line on the host
//  holds another key than it publishes now is marked so, with both fingerprints, before its new key replaces the old. A
//  device whose key is on the host in a line not its own is left as it is. This device's own key is not listed: it is
//  not a teammate's, and the core never takes it off.
//
//  A member let in logs in as the host's account, so they can see and control every shell of it, the owner's too: this
//  release trusts them with all of it, and the sheet says so at its top (teamTrustNote; a review of 2026-10-26).
//
//  A member let in gets their listing key too, restricted by the host to listing its kept shells, so their device shows
//  them in Running with no connection of its own (02-CONNECTIONS.md §3); one let in before their device published it
//  gets it at the next save, which the sheet offers.
//

import Hosts
import SDCoreBridge
import SwiftUI

struct LetInSheet: View {
    let host: SavedHost
    let connect: ConnectModel
    let session: TerminalSession
    let done: () -> Void
    /// The team's lines on the host; nil while the host is asked.
    @State private var tagged: [HostLine]?
    /// The members' keys and listing keys on the host under any line, by blob.
    @State private var present: Set<String> = []
    /// The devices to let in (HostLine.id).
    @State private var wanted: Set<String> = []
    /// The team's other lines to keep (HostLine.id).
    @State private var keep: Set<String> = []
    @State private var pasted = ""
    @State private var failure: String?
    @State private var saving = false

    private var team: GroupTeam? { connect.book.team(of: host) }
    private var groupName: String { host.groupID.flatMap { connect.book.group($0)?.name } ?? "" }

    /// The keys offered: published by someone in the team now, not this device's.
    private var offered: [(key: TeamMemberKey, person: TeamShare.Person)] {
        team?.keysToLetIn(excluding: TerminalSession.deviceID).offered ?? []
    }

    /// The keys shown but not offered (see the file notes).
    private var unoffered: [TeamMemberKey] {
        team?.keysToLetIn(excluding: TerminalSession.deviceID).unoffered ?? []
    }

    /// The team's lines on the host that are no device offered, by device.
    private var others: [[HostLine]] { GroupTeam.otherLines(tagged ?? [], offered: offered) }

    var body: some View {
        let account = ConnectModel.key(connect.destination(host))
        SDSheet(title: "Who May Log In", confirm: saving ? "Saving…" : "Save",
                canConfirm: tagged != nil && !saving && (!plan.isEmpty || sentLine != nil), onConfirm: save,
                onCancel: done) {
            Text(teamTrustNote.replacingOccurrences(of: "that host's account", with: account))
                .font(.system(size: 13)).foregroundStyle(SD.amber).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("letin.trust")
            FormSection(title: host.title,
                        footer: "Each person logs in with their own device's key. Saving changes \(account)'s "
                            + "authorized_keys there.") {
                if tagged == nil && failure == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Asking \(host.title) whose keys it holds…").font(.system(size: 13)).foregroundStyle(SD.sub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                } else if offered.isEmpty {
                    Text("No one in \(groupName) has a device key here yet. A member who may change the group sends theirs "
                         + "when they open it; one who may only view it sends it to you, for the field below.")
                        .font(.system(size: 13)).foregroundStyle(SD.sub)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                ForEach(offered, id: \.key.deviceID) { item in
                    deviceRow(item.key, item.person)
                }
            }
            if !others.isEmpty {
                FormSection(title: "Also on the host",
                            footer: "Lines put on for \(groupName) that are no device above. Those switched off go when "
                                + "you save.") {
                    ForEach(others, id: \.[0].id) { lines in
                        otherRow(lines)
                    }
                }
            }
            if !unoffered.isEmpty {
                FormSection(title: "Not offered",
                            footer: "iCloud cannot say these keys are their devices' own: someone else changed them, or "
                                + "who published them is no longer in \(groupName).") {
                    ForEach(unoffered, id: \.deviceID) { key in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(key.deviceName.isEmpty ? "A device" : key.deviceName).font(.system(size: 13))
                            Text(keyFingerprint(key.blob)).font(.system(size: 10.5, design: .monospaced))
                        }
                        .foregroundStyle(SD.faint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 6)
                    }
                }
            }
            FormSection(title: "A key someone sent you",
                        footer: "A member who may only view \(groupName) sends their key from the group's page (Send My Key…).") {
                FormField(prompt: "ecdsa-sha2-nistp256 AAAA…", text: $pasted, mono: true)
                if !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && sentLine == nil {
                    Text("This is not a public key.").font(.system(size: 12)).foregroundStyle(SD.amber)
                        .padding(.horizontal, 14).padding(.bottom, 8)
                }
            }
            if tagged != nil && !changes.isEmpty {
                FormSection(title: "When you save",
                            footer: "Before you let a key in, compare its fingerprint with the one on the person's "
                                + "device, on its Keys page.") {
                    ForEach(changes, id: \.self) { change in
                        VStack(alignment: .leading, spacing: 1) {
                            Text((change.adds ? "Adds " : "Removes ") + change.name).font(.system(size: 13))
                            Text(change.fingerprint).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SD.sub)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 5)
                    }
                }
            }
            if let failure {
                Text(failure).font(.system(size: 12.5)).foregroundStyle(SD.amber)
            }
        }
        .onAppear {
            // The members' keys as iCloud has them now: a teammate's new key can reach this device minutes late.
            connect.lookedAtTeam(host.groupID)
            read()
        }
    }

    /// A member's device: its switch, its key's fingerprint, and what the host says of it.
    private func deviceRow(_ key: TeamMemberKey, _ person: TeamShare.Person) -> some View {
        let id = HostLine.id(person.userID, key.deviceID)
        let standing = GroupTeam.standing(of: key, person: person, tagged: tagged ?? [], present: present)
        let held = (tagged ?? []).filter { $0.member == person.userID && $0.device == key.deviceID
            && $0.kind == HostLine.login && $0.blob != key.blob }
        return Toggle(isOn: Binding(get: { wanted.contains(id) },
                                    set: { on in if on { wanted.insert(id) } else { wanted.remove(id) } })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(person.shownName).font(.system(size: 13.5))
                Text(key.deviceName).font(.system(size: 11.5)).foregroundStyle(SD.sub)
                Text(keyFingerprint(key.blob)).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SD.sub)
                    .textSelection(.enabled)
                switch standing {
                case .changed:
                    Text("Its key changed since it was let in: the host holds "
                         + held.map { keyFingerprint($0.blob) }.joined(separator: ", ")
                         + ". Make sure \(person.shownName) made it anew before you save.")
                        .font(.system(size: 11.5)).foregroundStyle(SD.amber)
                case .elsewhere:
                    Text("Its key is on the host already, in a line not put on for \(groupName). Nothing here changes it.")
                        .font(.system(size: 11.5)).foregroundStyle(SD.amber)
                case .on, .off:
                    EmptyView()
                }
            }
        }
        .disabled(tagged == nil || saving || standing == .elsewhere)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .accessibilityIdentifier("letin.\(key.deviceName)")
    }

    /// One of the team's other lines on the host, by device: whom it names, why it is no device offered, and whether it
    /// stays.
    private func otherRow(_ lines: [HostLine]) -> some View {
        let line = lines[0]
        let id = line.id
        let named = line.comment.replacingOccurrences(of: "SpectaShell team \(groupName): ", with: "")
        let why: String
        if line.member == HostLine.sent {
            why = "A key someone sent"
        } else if team?.share?.people.contains(where: { $0.userID == line.member }) == true {
            why = "No longer one of their devices, or its key is not offered"
        } else {
            why = "No longer in \(groupName)"
        }
        return Toggle(isOn: Binding(get: { keep.contains(id) },
                                    set: { on in if on { keep.insert(id) } else { keep.remove(id) } })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(named.isEmpty ? "A key" : named).font(.system(size: 13.5))
                Text(why).font(.system(size: 11.5)).foregroundStyle(SD.sub)
                ForEach(lines, id: \.self) { held in
                    Text(keyFingerprint(held.blob) + (held.kind == HostLine.listing ? " (listing)" : ""))
                        .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SD.sub)
                }
            }
        }
        .disabled(tagged == nil || saving)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 6)
    }

    /// What saving would do on the host (GroupTeam.letIn), the key someone sent apart.
    private var plan: GroupTeam.LetIn {
        guard let tagged, let group = host.groupID else { return GroupTeam.LetIn() }
        return GroupTeam.letIn(offered, tagged: tagged, present: present, wanted: wanted, keep: keep, team: group,
                               teamName: groupName)
    }

    /// Each key saving puts on or takes off, the key someone sent among them.
    private var changes: [GroupTeam.Change] {
        var changes = plan.changes
        if let sentLine, let blob = sentLine.split(separator: " ").dropFirst().first {
            changes.insert(GroupTeam.Change(adds: true, name: "the key someone sent",
                                            fingerprint: keyFingerprint(String(blob))), at: 0)
        }
        return changes
    }

    /// The pasted key as the line to put on; nil when it is none.
    private var sentLine: String? {
        host.groupID.flatMap { GroupTeam.sentLine(pasted, team: $0, teamName: groupName) }
    }

    /// Every key of the members offered, and their listing keys, by blob: which are on the host under any line.
    private var blobs: [String] {
        offered.flatMap { [$0.key.blob, $0.key.listingBlob] }.filter { !$0.isEmpty }
    }

    private func read() {
        guard let group = host.groupID else { return }
        session.hostKeys(on: connect.destination(host), team: group, check: blobs) { answer in
            if !answer.error.isEmpty {
                failure = answer.error
                return
            }
            show(answer)
            // As the host has it: a device in when its line is there, its key now or one before; the other lines kept
            // when they are keys someone sent, and let go otherwise (the file notes).
            let lines = tagged ?? []
            wanted = Set(offered.filter { item in
                [.on, .changed].contains(GroupTeam.standing(of: item.key, person: item.person, tagged: lines,
                                                            present: present))
            }.map { HostLine.id($0.person.userID, $0.key.deviceID) })
            keep = Set(others.map(\.[0]).filter { $0.member == HostLine.sent }.map(\.id))
        }
    }

    /// Takes what the host says it holds.
    private func show(_ answer: SCHostKeysDone) {
        present = Set(answer.present)
        tagged = answer.tagged.map {
            HostLine(member: $0.member, device: $0.device, kind: $0.kind, blob: $0.blob, comment: $0.comment)
        }
    }

    private func save() {
        guard tagged != nil, let group = host.groupID else { return }
        var plan = plan
        if let sentLine { plan.add.append(sentLine) }
        saving = true
        failure = nil
        session.hostKeys(on: connect.destination(host), team: group, add: plan.add, addListing: plan.addListing,
                         removeMembers: plan.removeMembers, removeTagged: plan.removeTagged, check: blobs) { answer in
            saving = false
            if answer.error.isEmpty {
                done()
            } else {
                // Part may be done: what the host holds now is read again, the switches as they were.
                failure = answer.error
                session.hostKeys(on: connect.destination(host), team: group, check: blobs) { now in
                    if now.error.isEmpty { show(now) }
                }
            }
        }
    }
}
