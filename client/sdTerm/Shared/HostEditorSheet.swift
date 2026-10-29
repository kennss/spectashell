//
//  @file        HostEditorSheet.swift
//  @description New Host and Edit Host in a sheet (design ROUND3.md §2.1) — on the iPhone and an iPad at a compact
//               width; the Mac and the iPad beside the hosts use HostEditorPanel, with the same fields — and New Group
//               and the group editor (§2.4): grouped forms in sdTerm's sheet surfaces.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Replaces ConnectView's HostEditor. Keep running is the host's keep-shells choice (HostBook.keepShells, by the host
//  as the app connects to it): Ask First removes it, so the next connection asks; when the address, user or port
//  changes the choice follows the host. Kind and colour left at their first entries (Automatic, the kind's colour)
//  follow the host's system and kind.
//

import CryptoKit
import Hosts
import SDCoreBridge
import SwiftUI
import Sync

// MARK: - Form pieces

/// A sheet's frame: title, content, Cancel and the confirming button — at the bottom on the Mac, in a navigation bar on
/// iOS.
struct SDSheet<Content: View>: View {
    let title: String
    let confirm: String
    let canConfirm: Bool
    let onConfirm: () -> Void
    let onCancel: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            Text(title).font(.system(size: 15, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 6)
            ScrollView { VStack(alignment: .leading, spacing: 20) { content() }.padding(.horizontal, 22).padding(.vertical, 10) }
            HStack {
                Spacer()
                Button("Cancel", action: onCancel).buttonStyle(.sdSecondary).keyboardShortcut(.cancelAction)
                Button(confirm, action: onConfirm).buttonStyle(.sdPrimary).disabled(!canConfirm)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 560)
        .frame(minHeight: 420, idealHeight: 620)
        .background(SD.sheetBg)
        // A sheet is a window of its own on the Mac, which does not take its parent's tint: its switches were gray.
        .tint(SD.tint)
        #else
        NavigationStack {
            ScrollView { VStack(alignment: .leading, spacing: 20) { content() }.padding(.horizontal, 18).padding(.vertical, 14) }
                .background(SD.sheetBg)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: onCancel) }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(confirm, action: onConfirm).fontWeight(.semibold).disabled(!canConfirm)
                    }
                }
        }
        #endif
    }
}

/// A form section: an optional heading, rows in a card, and an optional footer.
struct FormSection<Rows: View>: View {
    var title = ""
    var footer = ""
    @ViewBuilder var rows: () -> Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !title.isEmpty {
                Text(title.uppercased()).font(.system(size: 12, weight: .semibold)).tracking(0.5).foregroundStyle(SD.sub)
                    .padding(.leading, 4)
            }
            VStack(spacing: 0) {
                Group(subviews: rows()) { subviews in
                    ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                        if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5).padding(.leading, 14) }
                        subview
                    }
                }
            }
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SD.sheetCard))
            if !footer.isEmpty {
                Text(footer).font(.system(size: 12)).foregroundStyle(SD.faint).padding(.horizontal, 4)
            }
        }
    }
}

/// A form row: a label in its column, then the control.
struct FormRow<Control: View>: View {
    let label: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(.system(size: Self.textSize)).frame(width: Self.labelWidth, alignment: .leading)
            control().frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: Self.rowHeight)
    }

    #if os(macOS)
    static var labelWidth: CGFloat { 124 }
    static var textSize: CGFloat { 13.5 }
    static var rowHeight: CGFloat { 38 }
    #else
    static var labelWidth: CGFloat { UIDevice.current.userInterfaceIdiom == .phone ? 98 : 124 }
    static var textSize: CGFloat { UIDevice.current.userInterfaceIdiom == .phone ? 16 : 15 }
    static var rowHeight: CGFloat { 46 }
    #endif
}

/// A text field in a form row.
struct FormField: View {
    let prompt: String
    @Binding var text: String
    var mono = false

    var body: some View {
        TextField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(mono ? .system(size: FormRow<EmptyView>.textSize - 1, design: .monospaced)
                  : .system(size: FormRow<EmptyView>.textSize))
            .plainEntry()
    }
}

/// The colour swatches (§2.1): eight, the chosen one ringed.
struct ColourSwatches: View {
    @Binding var colour: TileColour

    var body: some View {
        HStack(spacing: 9) {
            ForEach(TileColour.swatches, id: \.self) { swatch in
                Button { colour = swatch } label: {
                    Circle().fill(SD.swatch(swatch)).frame(width: 24, height: 24)
                        .padding(2)
                        .overlay(Circle().stroke(colour == swatch ? SD.swatch(swatch) : .clear, lineWidth: 2))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A centred destructive row ("Remove Host", "Delete Group").
struct FormDestructiveRow: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: FormRow<EmptyView>.textSize)).foregroundStyle(SD.red)
                .frame(maxWidth: .infinity).frame(minHeight: FormRow<EmptyView>.rowHeight)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Host editor

struct HostEditorSheet: View {
    let model: ConnectModel
    let isNew: Bool
    let done: () -> Void
    @State private var host: SavedHost
    @State private var keep: KeepSetting
    @State private var removing = false
    private let original: SavedHost

    /// Keep running, as the editor offers it.
    enum KeepSetting: String, CaseIterable { case ask = "Ask First", keep = "Keep Running", plain = "Plain Shells" }

    init(model: ConnectModel, host: SavedHost, isNew: Bool, done: @escaping () -> Void) {
        self.model = model
        self.isNew = isNew
        self.done = done
        self.original = host
        _host = State(initialValue: host)
        _keep = State(initialValue: Self.keepSetting(model, host))
    }

    var body: some View {
        SDSheet(title: isNew ? "New Host" : "Edit Host", confirm: "Save", canConfirm: Self.canSave(host),
                onConfirm: { _ = Self.store(host, original: original, isNew: isNew, keep: keep, model: model); done() },
                onCancel: done) {
            HostEditorFields(model: model, host: $host, keep: $keep, original: original, isNew: isNew, removing: $removing)
        }
        .confirmationDialog("Remove \(original.title)?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove Host", role: .destructive) {
                model.removeHost(original)
                done()
            }
        } message: {
            Text(model.removalNote(original))
        }
    }

    /// The host's keep-shells choice, as the editor offers it.
    static func keepSetting(_ model: ConnectModel, _ host: SavedHost) -> KeepSetting {
        switch model.keepsShells(model.destination(host)) {
        case nil: .ask
        case true?: .keep
        case false?: .plain
        }
    }

    /// Whether the host can be saved: an address, a port in range, and a user where one is needed.
    static func canSave(_ host: SavedHost) -> Bool {
        host.isComplete && (host.connection != .ssh || !ConnectModel.needsUser
                            || !host.user.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    /// Saves the host and its keep-shells choice, which follows it when its address, user or port changed; returns
    /// where it is reached.
    static func store(_ host: SavedHost, original: SavedHost, isNew: Bool, keep: KeepSetting,
                      model: ConnectModel) -> SCDestination {
        if !isNew { model.moveHostChoices(from: model.destination(original), to: model.destination(host)) }
        model.save(host)
        let destination = model.destination(host)
        // Keeping shells is SSH's: a console always runs in a keeper (02-CONNECTIONS.md §6).
        guard host.connection == .ssh else { return destination }
        switch keep {
        case .ask: if model.keepsShells(destination) != nil { model.setKeepChoice(nil, destination) }
        case .keep: if model.keepsShells(destination) != true { model.setKeepChoice(true, destination) }
        case .plain: if model.keepsShells(destination) != false { model.setKeepChoice(false, destination) }
        }
        return destination
    }
}

// MARK: - Group editor

struct GroupEditorSheet: View {
    let model: ConnectModel
    let isNew: Bool
    let done: () -> Void
    @State private var group: HostGroup
    @State private var deleting = false

    init(model: ConnectModel, group: HostGroup, isNew: Bool, done: @escaping () -> Void) {
        self.model = model
        self.isNew = isNew
        self.done = done
        _group = State(initialValue: group)
    }

    var body: some View {
        SDSheet(title: isNew ? "New Group" : "Edit Group", confirm: isNew ? "Create" : "Save",
                canConfirm: !group.name.trimmingCharacters(in: .whitespaces).isEmpty,
                onConfirm: { model.save(group); done() }, onCancel: done) {
            FormSection(footer: "Hosts in the group go through this host unless their own Through says otherwise.") {
                FormRow(label: "Name") { FormField(prompt: "Required", text: $group.name) }
                FormRow(label: "Colour") { ColourSwatches(colour: $group.colour) }
                FormRow(label: "Through") { FormField(prompt: "Optional, for all its hosts", text: $group.jump, mono: true) }
            }
            if !isNew {
                let hosts = model.book.hosts(in: group.id)
                FormSection(title: "Hosts", footer: "Move hosts in from the host editor, or drag a host onto the group.") {
                    if hosts.isEmpty {
                        Text("No hosts yet.").font(.system(size: 13)).foregroundStyle(SD.faint)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    }
                    ForEach(hosts) { host in
                        HStack(spacing: 10) {
                            HostTile(host: host, size: 28, radius: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(host.title).font(.system(size: 13.5))
                                let jump = model.book.jump(for: host)
                                Text([host.user, jump.isEmpty ? "" : "via " + jump].filter { !$0.isEmpty }
                                    .joined(separator: " · "))
                                    .font(.system(size: 11.5)).foregroundStyle(SD.sub)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 14).padding(.vertical, 8)
                    }
                }
                // A team's group someone else shares is theirs to delete (07-TEAMS.md §1).
                if model.book.teams[group.id]?.isMine ?? true {
                    FormSection(footer: model.book.teams[group.id] == nil ? "Its hosts stay, without a group."
                                : "Its hosts stay yours, without a group. The people it is shared with lose it.") {
                        FormDestructiveRow(title: "Delete Group") { deleting = true }
                    }
                }
            }
        }
        .confirmationDialog("Delete \(group.name)?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Group", role: .destructive) {
                model.removeGroup(group.id)
                done()
            }
        }
    }
}

// MARK: - Keys as text

enum KeyText {
    /// "ssh-ed25519 AAAA…" (or the type alone) → "ED25519"; an ECDSA key by its curve as people name it ("ECDSA
    /// P-256"), not as SSH spells it ("nistp256").
    static func algorithm(_ line: String) -> String {
        let type = line.split(separator: " ").first.map(String.init) ?? ""
        switch type {
        case "ssh-ed25519": return "ED25519"
        case "ssh-rsa": return "RSA"
        case let t where t.hasPrefix("ecdsa-sha2-nistp"): return "ECDSA P-" + t.dropFirst("ecdsa-sha2-nistp".count)
        case let t where t.hasPrefix("ecdsa-sha2-"): return "ECDSA " + t.dropFirst("ecdsa-sha2-".count).uppercased()
        default: return type
        }
    }

    /// A key line ("ssh-ed25519 AAAA…") from a key's base64 blob, its type read from the blob's first field (RFC 4253
    /// §6.6); "" when the blob cannot be read.
    static func line(blob: String) -> String {
        guard let data = Data(base64Encoded: blob), data.count >= 4 else { return "" }
        let length = data.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard length > 0, data.count >= 4 + length,
              let type = String(data: data.dropFirst(4).prefix(length), encoding: .utf8) else { return "" }
        return type + " " + blob
    }

    /// OpenSSH's fingerprint: "SHA256:" and the unpadded base64 of the key blob's SHA-256.
    static func fingerprint(_ line: String) -> String {
        let parts = line.split(separator: " ")
        guard parts.count >= 2, let blob = Data(base64Encoded: String(parts[1])) else { return "" }
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        return "SHA256:" + digest
    }
}
