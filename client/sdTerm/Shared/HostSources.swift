//
//  @file        HostSources.swift
//  @description Where hosts come from besides New Host (Docs/design/06-SYNC.md §2), as Termius's menu beside New Host
//               offers them (Kennt, 2026-10-25): New Group, Import from SSH Config — ~/.ssh/config on the Mac, or a
//               file the user picks — and the clouds, DigitalOcean and AWS, each added with its credentials and kept
//               listed. The menu, the Import sheet and the cloud sheet, for the iPad's and Mac's Hosts view and the
//               iPhone's alike.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  Import copies each host resolved (ConnectModel.importable): its address, user, port and Through, not its alias; a host
//  already in the book is shown as added and left. A cloud is added only once its credentials list it (the sheet's
//  Connect lists with them first): credentials that cannot list are never kept. The credentials are typed into secure
//  fields and go to the Keychain; an inventory being edited shows none of them, and a field left empty keeps them.
//

import Cloud
import Hosts
import SDCoreBridge
import SwiftUI
import UniformTypeIdentifiers

/// What New Host's menu opens besides a host.
enum HostSource: Identifiable {
    case importConfig
    /// A cloud to add, or one to change.
    case cloud(CloudProvider, CloudInventory?)

    var id: String {
        switch self {
        case .importConfig: "import"
        case .cloud(let provider, let cloud): "cloud.\(provider.rawValue).\(cloud?.id.uuidString ?? "new")"
        }
    }
}

/// New Host's menu, after New Host itself.
struct HostSourceMenu: View {
    let newGroup: () -> Void
    let choose: (HostSource) -> Void

    var body: some View {
        Button("New Group", systemImage: "square.grid.2x2", action: newGroup)
        Button("Import from SSH Config…", systemImage: "square.and.arrow.down") { choose(.importConfig) }
        Divider()
        ForEach(CloudProvider.allCases, id: \.self) { provider in
            Button("\(provider.name)…", systemImage: "cloud") { choose(.cloud(provider, nil)) }
        }
    }
}

/// New Host with its menu beside it (the Mac and the iPad): the button adds a host, the chevron opens the rest.
struct NewHostButton: View {
    var height: CGFloat = 38
    let newHost: () -> Void
    let newGroup: () -> Void
    let choose: (HostSource) -> Void

    var body: some View {
        HStack(spacing: 2) {
            Button(action: newHost) { Label("New Host", systemImage: "plus") }
                .buttonStyle(SDButtonStyle(kind: .primary, height: height))
            Menu {
                HostSourceMenu(newGroup: newGroup, choose: choose)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(SD.onTint)
                    .frame(width: height - 6, height: height)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.tint))
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel("More Ways to Add Hosts")
            .accessibilityIdentifier("hosts.addMenu")
        }
    }
}

extension View {
    /// Shows the sheet `source` asks for: Import, or a cloud's.
    func hostSourceSheet(_ source: Binding<HostSource?>, model: ConnectModel, session: TerminalSession,
                         added: @escaping (CloudInventory) -> Void = { _ in }) -> some View {
        sheet(item: source) { item in
            switch item {
            case .importConfig:
                ImportHostsSheet(model: model, session: session, done: { source.wrappedValue = nil })
            case .cloud(let provider, let cloud):
                CloudInventorySheet(model: model, provider: provider, existing: cloud) { result in
                    source.wrappedValue = nil
                    if let result { added(result) }
                }
            }
        }
    }
}

// MARK: - Import

/// Import from SSH Config: the hosts of ~/.ssh/config (the Mac) or of a picked file, each chosen to copy.
struct ImportHostsSheet: View {
    let model: ConnectModel
    let session: TerminalSession
    let done: () -> Void

    private struct Candidate: Identifiable {
        let id: String
        let host: SavedHost
        let inBook: Bool
    }

    @State private var source = ""
    @State private var candidates: [Candidate] = []
    @State private var chosen: Set<String> = []
    @State private var group: UUID?
    @State private var reading = false
    @State private var error = ""
    @State private var picking = false

    var body: some View {
        let count = candidates.filter { chosen.contains($0.id) && !$0.inBook }.count
        SDSheet(title: "Import Hosts", confirm: count == 0 ? "Import" : "Import \(count)", canConfirm: count > 0,
                onConfirm: {
                    model.importHosts(candidates.filter { chosen.contains($0.id) && !$0.inBook }.map(\.host), into: group)
                    done()
                }, onCancel: done) {
            FormSection(footer: "Each host is copied with its address, user, port and the hosts it goes through. Its keys "
                        + "are not: this device's key logs in, as on every host.") {
                FormRow(label: "From") {
                    HStack {
                        Text(source.isEmpty ? "No file chosen" : source)
                            .font(.system(size: FormRow<EmptyView>.textSize, design: .monospaced))
                            .foregroundStyle(source.isEmpty ? SD.faint : SD.text).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 8)
                        Button("Choose File…") { picking = true }.buttonStyle(.sdSecondary)
                    }
                }
            }
            if reading {
                ProgressView().frame(maxWidth: .infinity)
            } else if !error.isEmpty {
                Text(error).font(.system(size: 12.5)).foregroundStyle(SD.red).padding(.horizontal, 4)
            } else if !source.isEmpty && candidates.isEmpty {
                Text("No hosts in this file: a Host line with a name, not a pattern, names one.")
                    .font(.system(size: 12.5)).foregroundStyle(SD.sub).padding(.horizontal, 4)
            }
            if !candidates.isEmpty {
                FormSection(title: "Hosts") {
                    ForEach(candidates) { candidate in row(candidate) }
                }
                if !model.book.groups.isEmpty {
                    FormSection {
                        FormRow(label: "Group") {
                            Picker("", selection: $group) {
                                Text("None").tag(UUID?.none)
                                ForEach(model.book.groups) { Text($0.name).tag(UUID?.some($0.id)) }
                            }
                            .labelsHidden().fixedSize()
                        }
                    }
                }
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item]) { result in
            if case .success(let url) = result { read(url) }
        }
        .onAppear(perform: showOwnConfig)
    }

    private func row(_ candidate: Candidate) -> some View {
        let isChosen = chosen.contains(candidate.id)
        return Button {
            if isChosen { chosen.remove(candidate.id) } else { chosen.insert(candidate.id) }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: candidate.inBook ? "checkmark.circle" : (isChosen ? "checkmark.circle.fill" : "circle"))
                    .font(.system(size: 17)).foregroundStyle(candidate.inBook ? SD.faint : (isChosen ? SD.tint : SD.sub))
                HostTile(host: candidate.host, size: 28, radius: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(candidate.host.label).font(.system(size: 13.5, design: .monospaced))
                    Text(detail(candidate.host)).font(.system(size: 11.5)).foregroundStyle(SD.sub).lineLimit(1)
                }
                Spacer(minLength: 8)
                if candidate.inBook {
                    Text("Added").font(.system(size: 12)).foregroundStyle(SD.faint)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(candidate.inBook)
    }

    private func detail(_ host: SavedHost) -> String {
        var parts = [host.target.isEmpty ? host.address : host.target]
        if !host.jump.isEmpty { parts.append("via " + host.jump) }
        if ConnectModel.needsUser && host.user.isEmpty { parts.append("no user: add one after") }
        return parts.joined(separator: " · ")
    }

    /// The Mac's own ~/.ssh/config, as SDCore last read it.
    private func showOwnConfig() {
        #if os(macOS)
        guard source.isEmpty else { return }
        source = "~/.ssh/config"
        show(model.configHosts)
        #endif
    }

    /// A picked file, read while the app holds access to it.
    private func read(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        source = url.lastPathComponent
        reading = true
        error = ""
        session.readConfig(url.path) { hosts in
            if scoped { url.stopAccessingSecurityScopedResource() }
            reading = false
            error = hosts.error.isEmpty ? "" : "The file could not be read: \(hosts.error)"
            show(hosts.hosts)
        }
    }

    private func show(_ hosts: [SCConfigHost]) {
        candidates = hosts.map { config in
            let host = ConnectModel.importable(config)
            return Candidate(id: config.alias, host: host, inBook: model.bookHost(like: host) != nil)
        }
        chosen = Set(candidates.filter { !$0.inBook }.map(\.id))
    }
}

// MARK: - Clouds

/// A cloud added or changed: its credentials, whether they sync, and how its machines are reached.
struct CloudInventorySheet: View {
    let model: ConnectModel
    let provider: CloudProvider
    let existing: CloudInventory?
    /// Called when the sheet ends, with the inventory added or changed (nil: cancelled or removed).
    let done: (CloudInventory?) -> Void

    @State private var name: String
    @State private var user: String
    @State private var privateAddresses: Bool
    @State private var regions: String
    @State private var token = ""
    @State private var keyID = ""
    @State private var secret = ""
    @State private var synced: Bool
    @State private var working = false
    @State private var error = ""
    @State private var removing = false

    init(model: ConnectModel, provider: CloudProvider, existing: CloudInventory?, done: @escaping (CloudInventory?) -> Void) {
        self.model = model
        self.provider = provider
        self.existing = existing
        self.done = done
        _name = State(initialValue: existing?.name ?? provider.name)
        _user = State(initialValue: existing?.user ?? "")
        _privateAddresses = State(initialValue: existing?.privateAddresses ?? false)
        _regions = State(initialValue: existing?.regions.joined(separator: ", ") ?? "")
        _synced = State(initialValue: existing.flatMap { model.clouds.isSynced($0.id) } ?? true)
    }

    var body: some View {
        SDSheet(title: existing == nil ? "Add \(provider.name)" : "Edit \(existing?.name ?? provider.name)",
                confirm: working ? "Connecting…" : (existing == nil ? "Connect" : "Save"),
                canConfirm: !working && canConfirm, onConfirm: confirm, onCancel: { done(nil) }) {
            FormSection(title: "Credentials", footer: credentialsFooter) {
                switch provider {
                case .digitalOcean:
                    FormRow(label: "Token") { SecureFormField(prompt: kept ? "Kept: type to replace" : "dop_v1_…", text: $token) }
                case .aws:
                    FormRow(label: "Access Key ID") {
                        FormField(prompt: kept ? "Kept: type to replace" : "AKIA…", text: $keyID, mono: true)
                    }
                    FormRow(label: "Secret Key") { SecureFormField(prompt: kept ? "Kept" : "Required", text: $secret) }
                }
            }
            FormSection(footer: synced
                        ? "iCloud Keychain brings the key to your other devices, so each lists \(provider.name) itself."
                        : "Only this device lists \(provider.name); your other devices show the hosts it found.") {
                FormRow(label: "On All Devices") {
                    Toggle("", isOn: $synced).labelsHidden().toggleStyle(.switch)
                }
            }
            FormSection(title: "Hosts", footer: hostsFooter) {
                FormRow(label: "Name") { FormField(prompt: provider.name, text: $name) }
                FormRow(label: "Log In As") {
                    FormField(prompt: provider == .digitalOcean ? "root" : "The image's user (ubuntu, ec2-user…)",
                              text: $user)
                }
                FormRow(label: "Address") {
                    Picker("", selection: $privateAddresses) {
                        Text("Public").tag(false)
                        Text("Private").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                if provider == .aws {
                    FormRow(label: "Regions") { FormField(prompt: "All enabled regions", text: $regions, mono: true) }
                }
            }
            if !error.isEmpty {
                Text(error).font(.system(size: 12.5)).foregroundStyle(SD.red).padding(.horizontal, 4)
                    .textSelection(.enabled)
            }
            if existing != nil {
                FormSection(footer: "Its hosts and group go on all your devices, and its key from the Keychain. Nothing "
                            + "changes in \(provider.name).") {
                    FormDestructiveRow(title: "Remove \(existing?.name ?? provider.name)") { removing = true }
                }
            }
        }
        .disabled(working)
        .confirmationDialog("Remove \(existing?.name ?? provider.name)?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove", role: .destructive) {
                if let existing { model.clouds.remove(existing.id) }
                done(nil)
            }
        }
    }

    /// Whether credentials are kept for the inventory being changed, so the fields may stay empty.
    private var kept: Bool { existing.map { model.clouds.hasCredentials($0.id) } ?? false }

    private var typed: CloudCredentials? {
        switch provider {
        case .digitalOcean:
            let token = token.trimmingCharacters(in: .whitespacesAndNewlines)
            return token.isEmpty ? nil : .token(token)
        case .aws:
            let id = keyID.trimmingCharacters(in: .whitespacesAndNewlines)
            let secret = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            return id.isEmpty && secret.isEmpty ? nil : .accessKey(id: id, secret: secret)
        }
    }

    private var canConfirm: Bool {
        if let typed { return typed.fits(provider) }
        return kept
    }

    private var regionList: [String] {
        regions.split(whereSeparator: { $0 == "," || $0 == " " }).map(String.init).filter { !$0.isEmpty }
    }

    private func confirm() {
        let name = name.trimmingCharacters(in: .whitespaces).isEmpty ? provider.name
            : name.trimmingCharacters(in: .whitespaces)
        let user = user.trimmingCharacters(in: .whitespaces)
        working = true
        error = ""
        Task {
            do {
                if var cloud = existing {
                    cloud.name = name
                    cloud.user = user
                    cloud.privateAddresses = privateAddresses
                    cloud.regions = provider == .aws ? regionList : []
                    try await model.clouds.update(cloud, credentials: typed, synced: synced)
                    done(cloud)
                } else if let typed {
                    let cloud = try await model.clouds.add(provider: provider, name: name, user: user,
                                                           privateAddresses: privateAddresses,
                                                           regions: provider == .aws ? regionList : [],
                                                           credentials: typed, synced: synced)
                    done(cloud)
                }
            } catch {
                self.error = String(describing: error)
                working = false
            }
        }
    }

    private var credentialsFooter: String {
        switch provider {
        case .digitalOcean:
            "Use a read-only token: in DigitalOcean, API › Generate New Token › Custom Scopes, with droplet:read alone. "
                + "\(AppName.shown) only lists your droplets; it never changes anything."
        case .aws:
            "Use an IAM user's access key allowed only ec2:DescribeRegions, ec2:DescribeInstances and "
                + "ec2:DescribeImages. \(AppName.shown) only lists your instances; it never changes anything."
        }
    }

    private var hostsFooter: String {
        let user = provider == .digitalOcean ? "root" : "the image's own user (ubuntu, ec2-user, admin…)"
        return "Each \(provider.machines.dropLast()) is a host in the group \(name.isEmpty ? provider.name : name). Left "
            + "empty, it logs in as \(user). Private addresses are reached through the group's Through."
    }
}

/// A secure text field in a form row.
struct SecureFormField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        SecureField(prompt, text: $text)
            .textFieldStyle(.plain)
            .font(.system(size: FormRow<EmptyView>.textSize))
            .plainEntry()
    }
}

/// Refresh on a cloud's group: lists it again now.
struct CloudRefreshButton: View {
    let clouds: CloudInventories
    let cloud: CloudInventory

    var body: some View {
        let listing = clouds.status[cloud.id]?.listing == true
        Button {
            Task { await clouds.list(cloud.id) }
        } label: {
            HStack(spacing: 6) {
                if listing { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                Text("Refresh")
            }
        }
        .buttonStyle(.sdSecondary)
        .disabled(listing || !clouds.hasCredentials(cloud.id))
    }
}

/// How a cloud's listing went on this device, under its group's name.
struct CloudStatusLine: View {
    let clouds: CloudInventories
    let cloud: CloudInventory

    var body: some View {
        let status = clouds.status[cloud.id]
        Group {
            if let error = status?.error {
                Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(SD.red)
            } else if !clouds.hasCredentials(cloud.id) {
                Label("\(cloud.provider.name)'s credentials are not on this device: it shows what your other devices "
                      + "listed. Turn on iCloud Keychain, or edit \(cloud.name) to give them here.",
                      systemImage: "key.slash").foregroundStyle(SD.sub)
            } else if status?.listing == true {
                Text("Listing your \(cloud.provider.machines)…").foregroundStyle(SD.sub)
            } else if let listed = status?.listed {
                Text("Listed from \(cloud.provider.name) \(listed, style: .relative) ago").foregroundStyle(SD.sub)
            }
        }
        .font(.system(size: 12.5))
        .textSelection(.enabled)
    }
}
