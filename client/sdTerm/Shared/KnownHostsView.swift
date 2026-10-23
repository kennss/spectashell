//
//  @file        KnownHostsView.swift
//  @description Known Hosts (design ROUND3.md §4.2): the host keys sdTerm trusts, synced to the user's devices, each
//               with its fingerprint, type, when and where it was trusted, and Forget Key; a banner for each host whose
//               key changed and was refused, with Review…; and on the Mac the user's own ~/.ssh/known_hosts, read and
//               never written.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The trusted keys are the core's known_hosts as AppSync holds it, with when and on which device each was trusted
//  (KeyTrust; keys trusted before that was kept carry none). A refused key is KeyRecords'. Forgetting a key forgets it
//  on every device (the sync deletes its record); Review… shows the changed key's dialog (ROUND3.md §7.2), whose
//  Forget Old Key… asks once more.
//

import Hosts
import SDCoreBridge
import SwiftUI
import Sync

struct KnownHostsView: View {
    let session: TerminalSession
    let connect: ConnectModel
    /// Nil in a build that does not sync (the tests' host).
    let sync: AppSync?
    let records: KeyRecords
    @Binding var search: String
    var showsHeaderSearch = true
    @State private var folder: SCSSHFolder?
    @State private var dialog: DialogContent?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                ForEach(records.refused, id: \.self) { banner($0) }
                trusted
                #if os(macOS)
                userFile
                #endif
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SD.bg)
        .task { session.readSSHFolder { folder = $0 } }
        .sheet(item: $dialog) { content in
            SDDialog(content: content, dismiss: { dialog = nil })
                .presentationBackground(SD.sheetCard)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Known Hosts").font(.system(size: 22, weight: .bold))
                Text(syncing ? "Host keys \(AppName.shown) trusts · synced to your devices" : "Host keys \(AppName.shown) trusts")
                    .font(.system(size: 12.5)).foregroundStyle(SD.sub)
            }
            Spacer(minLength: 12)
            if showsHeaderSearch {
                SDSearchField(prompt: "Search hosts", text: $search, height: 34).frame(width: 240)
            }
        }
    }

    // MARK: Refused keys

    private func banner(_ refused: RefusedKey) -> some View {
        HStack(spacing: 12) {
            Circle().fill(SD.redSoft).frame(width: 26, height: 26)
                .overlay(Text("!").font(.system(size: 13, weight: .bold)).foregroundStyle(SD.red))
            Text("\(refused.host) presented a different key at \(refused.at.formatted(date: .omitted, time: .shortened)) "
                 + "and was refused.")
                .font(.system(size: 13)).frame(maxWidth: .infinity, alignment: .leading)
            Button("Review…") { review(refused) }.buttonStyle(.sdSecondary)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SD.redSoft))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SD.redBd, lineWidth: 1))
    }

    private func review(_ refused: RefusedKey) {
        let changed = SCHostKeyChanged.with {
            $0.host = refused.host
            $0.algorithm = refused.algorithm
            $0.fingerprint = refused.presented
            $0.trustedFingerprint = refused.trusted
        }
        let confirm = Dialogs.forgetConfirm(host: refused.host) { session.forgetHostKey(refused.host) }
        dialog = Dialogs.keyChanged(changed) {
            // The first dialog closes before its action runs, so the second can take its place.
            DispatchQueue.main.async { dialog = confirm }
        }
    }

    // MARK: Trusted keys

    private var trusted: some View {
        let keys = filtered(connect.trustedKeys).sorted { first, second in
            let a = changed(first), b = changed(second)
            if a != b { return a }
            return (first.host, first.key) < (second.host, second.key)
        }
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Trusted by \(AppName.shown)", note: "\(connect.trustedKeys.count)")
            if keys.isEmpty {
                Text(search.isEmpty ? "\(AppName.shown) has not trusted a host key yet. The first connection to a host asks."
                     : "No trusted host matches.")
                    .font(.system(size: 12.5)).foregroundStyle(SD.faint).padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .sdCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(keys.enumerated()), id: \.element) { index, key in
                        if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5).padding(.leading, 54) }
                        trustedRow(key)
                    }
                }
                .sdCard()
            }
        }
    }

    private func filtered(_ keys: [TrustedKey]) -> [TrustedKey] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return keys }
        return keys.filter { $0.host.localizedCaseInsensitiveContains(query) || KeyText.fingerprint($0.key).contains(query) }
    }

    private func changed(_ key: TrustedKey) -> Bool {
        records.refused.contains { $0.host == key.host }
    }

    private func trustedRow(_ key: TrustedKey) -> some View {
        let isChanged = changed(key)
        return HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(isChanged ? SD.redSoft : SD.tintSoft)
                .frame(width: 30, height: 30)
                .overlay(Text(isChanged ? "!" : "✓").font(.system(size: 13, weight: .bold))
                    .foregroundStyle(isChanged ? SD.red : SD.tint))
            VStack(alignment: .leading, spacing: 2) {
                Text(key.host).font(.system(size: 13, weight: .medium, design: .monospaced)).lineLimit(1)
                Text(KeyText.fingerprint(key.key)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(SD.sub)
                    .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(KeyText.algorithm(key.key)).font(.system(size: 12)).foregroundStyle(SD.sub).frame(width: 90, alignment: .leading)
            Text(isChanged ? "key changed" : trustText(key)).font(.system(size: 12))
                .foregroundStyle(isChanged ? SD.red : SD.faint).lineLimit(1).frame(width: 170, alignment: .leading)
            Button("Forget Key") { forget(key) }
                .buttonStyle(.plain).font(.system(size: 12.5, weight: .medium)).foregroundStyle(SD.red)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    /// When and where it was trusted, or that it syncs.
    private var syncing: Bool { sync?.isSyncing ?? false }

    private func trustText(_ key: TrustedKey) -> String {
        guard let trust = sync?.trust[key] else { return syncing ? "synced" : "on this device" }
        let day = trust.trusted.formatted(date: .abbreviated, time: .omitted)
        return trust.device.isEmpty ? day : "\(day) · \(trust.device)"
    }

    private func forget(_ key: TrustedKey) {
        dialog = DialogContent(
            icon: .glyph("✕", .error),
            title: "Forget \(key.host)'s key?",
            paragraphs: ["The next connection to \(key.host) asks you to trust the key it presents. "
                         + (syncing ? "The key is forgotten on all your devices." : "")],
            details: [.init(key: "Fingerprint", value: KeyText.fingerprint(key.key))],
            actions: [.init(title: "Cancel") { _ in },
                      .init(title: "Forget Key", kind: .destructiveFill) { _ in
                          session.forgetHostKey(key.host, key: key.key)
                      }])
    }

    // MARK: The user's known_hosts (Mac)

    #if os(macOS)
    @ViewBuilder private var userFile: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "~/.ssh/known_hosts", note: "your file · read, never written")
            if let folder {
                if folder.knownHosts.isEmpty {
                    Text("Your known_hosts has no keys.").font(.system(size: 12.5)).foregroundStyle(SD.faint).padding(14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(folder.knownHosts.enumerated()), id: \.offset) { index, line in
                            if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5) }
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(hostsText(line)).font(.system(size: 12.5, design: .monospaced)).lineLimit(1)
                                        .truncationMode(.middle)
                                    Text(line.fingerprint).font(.system(size: 11.5, design: .monospaced))
                                        .foregroundStyle(SD.sub).lineLimit(1).truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                Text(KeyText.algorithm(line.algorithm)).font(.system(size: 12)).foregroundStyle(SD.sub)
                                Text("read-only").font(.system(size: 11.5)).foregroundStyle(SD.faint)
                            }
                            .padding(.horizontal, 14).padding(.vertical, 9)
                        }
                    }
                    .sdCard(dashed: true)
                }
            } else {
                ProgressView().controlSize(.small).padding(14)
            }
        }
    }

    /// The line's hosts; a hashed one says so, as its name cannot be read.
    private func hostsText(_ line: SCKnownHostEntry) -> String {
        let hosts = line.hosts.hasPrefix("|1|") ? "a hashed host" : line.hosts
        return line.marker.isEmpty ? hosts : "\(line.marker) \(hosts)"
    }
    #endif
}
