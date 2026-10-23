//
//  @file        KeysView.swift
//  @description Keys (design ROUND3.md §4.1): this device's key — its type, fingerprint, when it was made and the hosts
//               sdTerm put it on — with Copy and Share Public Key; the device's earlier keys, kept for reference, with
//               when each was replaced and how many of its hosts it was taken out of; and on the Mac the user's own keys
//               in ~/.ssh and the SSH agent, which sdTerm uses and never changes.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  There is no import and no vault (ROUND3.md §4.1): the device key is made on the device and never leaves it, and the
//  user's own keys stay where they are. The hosts a key is on are those sdTerm put it on since it began recording
//  (KeyRecords); a host the key reached before that is not listed.
//

import Hosts
import Identity
import SDCoreBridge
import SwiftUI

struct KeysView: View {
    /// This device's key, as the session loaded it; nil when it could not be.
    let identity: DeviceIdentity?
    let session: TerminalSession
    let records: KeyRecords
    let connect: ConnectModel
    @State private var folder: SCSSHFolder?
    @State private var copied = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Keys").font(.system(size: 22, weight: .bold))
                    Text("This device's key is made here and never leaves it.").font(.system(size: 12.5))
                        .foregroundStyle(SD.sub)
                }
                if let identity {
                    deviceCard(identity)
                    earlier(identity)
                } else {
                    Text("This device's key could not be loaded.").font(.system(size: 13.5)).foregroundStyle(SD.red)
                }
                #if os(macOS)
                userKeys
                #endif
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SD.bg)
        .task { session.readSSHFolder { folder = $0 } }
    }

    // MARK: This device's key

    private func deviceCard(_ identity: DeviceIdentity) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SD.tintSoft).frame(width: 44, height: 44)
                    .overlay(Text("⚷").font(.system(size: 20, weight: .bold)).foregroundStyle(SD.tint))
                VStack(alignment: .leading, spacing: 2) {
                    Text(identity.comment.isEmpty ? TerminalSession.deviceName : identity.comment)
                        .font(.system(size: 16, weight: .semibold))
                    Text(kindText(identity)).font(.system(size: 12.5)).foregroundStyle(SD.sub)
                }
                Spacer(minLength: 8)
                Text("This device").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(SD.tint)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(SD.tintSoft))
            }
            VStack(alignment: .leading, spacing: 8) {
                detail("Fingerprint", identity.fingerprint, mono: true)
                detail("Made", identity.made.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Not known")
                detail("On hosts", hostsText(records.hosts(of: identity.keyBlob)))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.field))
            HStack(spacing: 10) {
                Button(copied ? "Copied" : "Copy Public Key") {
                    Clipboard.copy(identity.authorizedKeysLine)
                    copied = true
                }
                .buttonStyle(.sdPrimary)
                ShareLink(item: identity.authorizedKeysLine) { Text("Share Public Key") }
                    .buttonStyle(.sdSecondary)
            }
            Text("A host learns this key after one password login; \(AppName.shown) then offers to add it to the host's "
                 + "authorized_keys.")
                .font(.system(size: 12)).foregroundStyle(SD.faint)
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .sdCard(radius: 14)
    }

    private func kindText(_ identity: DeviceIdentity) -> String {
        switch identity.kind {
        case .secureEnclaveP256: "ECDSA P-256 · Secure Enclave"
        case .ed25519: "Ed25519 · this device's Keychain"
        }
    }

    private func detail(_ key: String, _ value: String, mono: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(key).font(.system(size: 12.5)).foregroundStyle(SD.sub).frame(width: 88, alignment: .leading)
            Text(value).font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12.5))
                .foregroundStyle(SD.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The hosts by the names the user gave them.
    private func hostsText(_ hosts: [KeyPlacement]) -> String {
        guard !hosts.isEmpty else { return "None yet" }
        return hosts.map { place in place.hostID.flatMap { connect.book[$0]?.title } ?? place.host }
            .joined(separator: ", ")
    }

    // MARK: Earlier keys

    @ViewBuilder private func earlier(_ identity: DeviceIdentity) -> some View {
        if !identity.retired.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionHeading(title: "Earlier keys of this device", note: "kept for reference")
                VStack(spacing: 0) {
                    ForEach(Array(identity.retired.reversed().enumerated()), id: \.offset) { index, blob in
                        if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5) }
                        let line = KeyText.line(blob: blob)
                        let removal = records.removal(of: blob)
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(KeyText.algorithm(line)).font(.system(size: 13, weight: .medium))
                                Text(KeyText.fingerprint(line)).font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(SD.sub).lineLimit(1).truncationMode(.middle)
                            }
                            Spacer(minLength: 10)
                            VStack(alignment: .trailing, spacing: 2) {
                                Text(identity.replaced[blob].map { "Replaced " + $0.formatted(date: .abbreviated, time: .omitted) }
                                     ?? "Replaced")
                                    .font(.system(size: 12)).foregroundStyle(SD.sub)
                                if removal.of > 0 {
                                    Text("removed from \(removal.removed) of \(removal.of) host\(removal.of == 1 ? "" : "s")")
                                        .font(.system(size: 12)).foregroundStyle(SD.faint)
                                }
                            }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10)
                    }
                }
                .sdCard()
            }
        }
    }

    // MARK: The user's own keys (Mac)

    #if os(macOS)
    @ViewBuilder private var userKeys: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "In ~/.ssh and the SSH agent", note: "used by \(AppName.shown), owned by you")
            if let folder {
                let keys = folder.keys.map { ($0, "~/.ssh") } + folder.agentKeys.map { ($0, "agent") }
                if keys.isEmpty {
                    Text("No keys in ~/.ssh or the SSH agent.").font(.system(size: 12.5)).foregroundStyle(SD.faint)
                        .padding(14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(keys.enumerated()), id: \.offset) { index, item in
                            if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5) }
                            userKeyRow(item.0, place: item.1)
                        }
                    }
                    .sdCard(dashed: true)
                }
                if !folder.error.isEmpty {
                    Text(folder.error).font(.system(size: 12)).foregroundStyle(SD.amber)
                }
            } else {
                ProgressView().controlSize(.small).padding(14)
            }
        }
    }

    private func userKeyRow(_ key: SCLocalKey, place: String) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(key.path.isEmpty ? (key.comment.isEmpty ? "Agent key" : key.comment) : key.path)
                    .font(.system(size: 12.5, design: .monospaced)).lineLimit(1)
                Text(key.fingerprint).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(SD.sub)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 10)
            Text(KeyText.algorithm(key.algorithm)).font(.system(size: 12)).foregroundStyle(SD.sub)
            Text(place).font(.system(size: 12)).foregroundStyle(SD.faint).frame(width: 56, alignment: .leading)
            Text("read-only").font(.system(size: 11.5)).foregroundStyle(SD.faint)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
    #endif
}
