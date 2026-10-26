//
//  @file        LetInSheet.swift
//  @description Who may log in to a team's host with their own key (Docs/DESIGN.md §6.9): each member's device whose
//               key the team holds, on or off the host's authorized_keys, as the host says now; and a key someone sent
//               (a member the team is shared with to view only, who cannot publish one). Saving puts on and takes off
//               what changed, over this device's own login there.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-26
//
//  A member's key is offered only when iCloud says who published it (TeamMemberKey.publisher) and that person is in
//  the team now; another — its record changed by someone else, or its publisher gone from the team — is shown, not
//  offered: letting a key in lets whoever holds it do anything the host's account may. This device's own key is not
//  listed: it is not a teammate's, and the core never takes it off.
//
//  A line put on names the team and the person: "SpectaShell team GPU Lab: Robin Lee on Robin's iPad", so a look at the
//  host's authorized_keys says whose each is.
//

import Hosts
import SDCoreBridge
import SwiftUI

struct LetInSheet: View {
    let host: SavedHost
    let connect: ConnectModel
    let session: TerminalSession
    let done: () -> Void
    /// The member keys on the host now, by blob; nil while the host is asked.
    @State private var present: Set<String>?
    /// The member keys to be on it, by blob.
    @State private var wanted: Set<String> = []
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

    var body: some View {
        let account = ConnectModel.key(connect.destination(host))
        SDSheet(title: "Who May Log In", confirm: saving ? "Saving…" : "Save",
                canConfirm: present != nil && !saving && (changes || pastedLine != nil), onConfirm: save, onCancel: done) {
            FormSection(title: host.title,
                        footer: "Each person logs in to \(account) with their own device's key, and may then do whatever "
                            + "this account may. Saving changes the account's authorized_keys there.") {
                if present == nil && failure == nil {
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
                    Toggle(isOn: Binding(get: { wanted.contains(item.key.blob) },
                                         set: { on in if on { wanted.insert(item.key.blob) } else { wanted.remove(item.key.blob) } })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.person.shownName).font(.system(size: 13.5))
                            Text(item.key.deviceName).font(.system(size: 11.5)).foregroundStyle(SD.sub)
                        }
                    }
                    .disabled(present == nil || saving)
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .accessibilityIdentifier("letin.\(item.key.deviceName)")
                }
            }
            if !unoffered.isEmpty {
                FormSection(title: "Not offered",
                            footer: "iCloud cannot say these keys are their devices' own: someone else changed them, or "
                                + "who published them is no longer in \(groupName).") {
                    ForEach(unoffered, id: \.deviceID) { key in
                        Text(key.deviceName.isEmpty ? "A device" : key.deviceName)
                            .font(.system(size: 13)).foregroundStyle(SD.faint)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 6)
                    }
                }
            }
            FormSection(title: "A key someone sent you",
                        footer: "A member who may only view \(groupName) sends their key from the group's page (Send My Key…).") {
                FormField(prompt: "ecdsa-sha2-nistp256 AAAA…", text: $pasted, mono: true)
                if !pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && pastedLine == nil {
                    Text("This is not a public key.").font(.system(size: 12)).foregroundStyle(SD.amber)
                        .padding(.horizontal, 14).padding(.bottom, 8)
                }
            }
            if let failure {
                Text(failure).font(.system(size: 12.5)).foregroundStyle(SD.amber)
            }
        }
        .onAppear(perform: read)
    }

    /// Whether the switches differ from the host.
    private var changes: Bool { present.map { $0 != wanted } ?? false }

    /// The pasted key as the line to put on; nil when it is none.
    private var pastedLine: String? {
        let fields = pasted.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: " ", maxSplits: 2)
        guard fields.count >= 2, Self.keyTypes.contains(String(fields[0])), Data(base64Encoded: String(fields[1])) != nil
        else { return nil }
        let sent = fields.count == 3 ? String(fields[2]).replacingOccurrences(of: "\n", with: " ") : "a key someone sent"
        return "\(fields[0]) \(fields[1]) SpectaShell team \(groupName): \(sent)"
    }

    static let keyTypes: Set<String> = ["ssh-ed25519", "ecdsa-sha2-nistp256", "ecdsa-sha2-nistp384", "ecdsa-sha2-nistp521",
                                        "ssh-rsa", "sk-ssh-ed25519@openssh.com", "sk-ecdsa-sha2-nistp256@openssh.com"]


    private func read() {
        let blobs = offered.map(\.key.blob)
        session.hostKeys(on: connect.destination(host), check: blobs) { answer in
            if !answer.error.isEmpty {
                failure = answer.error
                return
            }
            present = Set(answer.present)
            wanted = Set(answer.present)
        }
    }

    private func save() {
        guard let present else { return }
        let byBlob = Dictionary(offered.map { ($0.key.blob, $0) }, uniquingKeysWith: { a, _ in a })
        var add = wanted.subtracting(present).compactMap {
            byBlob[$0].map { GroupTeam.line($0.key, person: $0.person, team: groupName) }
        }
        if let pastedLine { add.append(pastedLine) }
        let remove = Array(present.subtracting(wanted))
        saving = true
        failure = nil
        session.hostKeys(on: connect.destination(host), add: add, remove: remove, check: offered.map(\.key.blob)) { answer in
            saving = false
            if answer.error.isEmpty {
                done()
            } else {
                failure = answer.error
                self.present = Set(answer.present)
            }
        }
    }
}
