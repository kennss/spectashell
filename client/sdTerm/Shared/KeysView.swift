//
//  @file        KeysView.swift
//  @description Keys (design ROUND3.md §4.1): this device's key — its type, fingerprint, when it was made and the hosts
//               sdTerm put it on — with Copy and Share Public Key; the device's earlier keys, kept for reference, with
//               when each was replaced and how many of its hosts it was taken out of; its listing key, which hosts take
//               only to list their shells for Running; the user's other devices, each with Approve… for one waiting
//               and Remove from Every Host… for one lost or sold (DeviceRemovalViews.swift), and this device's own
//               standing when it waits or was taken off, with Start Over… and Make New Keys…; and on
//               the Mac the user's own keys in ~/.ssh and the SSH agent, which sdTerm uses and never changes.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  There is no import and no vault (ROUND3.md §4.1): the device key is made on the device and never leaves it, and the
//  user's own keys stay where they are. The hosts a key is on are those sdTerm put it on since it began recording
//  (KeyRecords); a host the key reached before that is not listed.
//
//  On the iPhone (a compact width) the page is pushed from Settings: the navigation bar holds its title, and the card
//  becomes an inset grouped list — the key and its details, Copy and Share Public Key, the hosts it is on one per
//  row, then the earlier keys.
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
    /// What is asked before a device is approved or taken off the hosts, and a removal's run once asked
    /// (DeviceRemoval).
    @State private var asking: DialogContent?
    @State private var removal: DeviceRemoval?
    /// This device's key as made here just now (Make New Keys…), until the page is shown again with the session's.
    @State private var made: DeviceIdentity?
    /// Why the last thing asked for could not be done.
    @State private var failure: String?
    /// Its notifications from hosts go with it (Docs/design/08-PUSH.md §8).
    @Environment(PushModel.self) private var push: PushModel?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    private static let subtitle = "This device's key is made here and never leaves it."
    private static let note = "A host learns this key after one password login; \(AppName.shown) then offers to add "
        + "it to the host's authorized_keys."

    var body: some View {
        page.task { session.readSSHFolder { folder = $0 } }
            .dialogSheet(item: $asking)
            .sheet(item: $removal) { removal in
                DeviceRemovalSheet(removal: removal) { self.removal = nil }
            }
    }

    /// The device key shown: the one made here just now, else the session's.
    private var shownIdentity: DeviceIdentity? { made ?? identity }

    /// Asks about taking `device` off every host, checks with the owner, then does it.
    private func askToRemove(_ device: UserDevice) {
        let hosts = connect.book.hosts
        asking = DeviceRemovalText.askToRemove(device, hosts: hosts.count) {
            owner("take \(device.deviceName) off your hosts") {
                guard connect.revoke(device) else { return }
                // Its registration at the relay first, which stops every host's notifications to it at once; then each
                // host's file for it, as its keys are taken off there.
                let push = push
                Task { await push?.withdrawLost(device.deviceID) }
                let run = DeviceRemoval(device: device, hosts: hosts.map {
                    DeviceRemoval.Host(id: $0.id, name: $0.title, destination: connect.destination($0))
                }) { [session] blobs, destination in
                    let answer = await withCheckedContinuation { done in
                        session.removeKeys(blobs, on: destination) { done.resume(returning: $0) }
                    }
                    if answer.error.isEmpty { await push?.removeLost(device.deviceID, on: destination) }
                    return answer
                }
                removal = run
                Task { await run.run() }
            }
        }
    }

    /// Asks about approving `device`, checks with the owner, then approves it.
    private func askToApprove(_ device: UserDevice) {
        asking = DeviceRemovalText.askToApprove(device) {
            owner("approve \(device.deviceName) for your hosts") { connect.approve(device) }
        }
    }

    private func askToStartOver() {
        asking = DeviceRemovalText.askToStartOver {
            owner("start over from this device") { connect.startOver() }
        }
    }

    /// Makes this device new keys, its old ones revoked, once the owner says so; it waits for approval then.
    private func askForNewKeys() {
        asking = DeviceRemovalText.askForNewKeys {
            owner("make new keys for this device") {
                do {
                    try session.makeNewKeys()
                    made = session.identity
                    connect.keysChanged(session)
                } catch {
                    failure = "New keys could not be made: \(error)"
                }
            }
        }
    }

    /// Does `action` once the device's owner says so (DeviceOwner): Face ID, Touch ID or the device's password.
    private func owner(_ reason: String, _ action: @escaping @MainActor () -> Void) {
        Task {
            // nil: the device has no passcode, and cannot ask; a cancelled check throws.
            do { _ = try await DeviceOwner.ask(reason: reason) } catch { return }
            action()
        }
    }

    /// This device's standing when it is not approved: waiting, or taken off the hosts.
    private var unapproved: DeviceStanding? {
        guard let standing = connect.thisStanding else { return nil }
        if case .approved = standing { return nil }
        return standing
    }

    @ViewBuilder private var thisDeviceStanding: some View {
        if let standing = unapproved {
            ThisDeviceStandingCard(standing: standing, startOver: askToStartOver, makeNewKeys: askForNewKeys)
        }
        if let failure {
            Text(failure).font(.system(size: 12.5)).foregroundStyle(SD.red)
        }
    }

    private func row(_ device: UserDevice) -> OtherDeviceRow {
        OtherDeviceRow(device: device, standing: connect.standing(of: device), mayApprove: connect.mayApprove,
                       approve: { askToApprove(device) }, remove: { askToRemove(device) })
    }

    @ViewBuilder private var otherDevices: some View {
        if !connect.otherDevices.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionHeading(title: DeviceRemovalText.heading)
                Text(DeviceRemovalText.note).font(.system(size: 12)).foregroundStyle(SD.faint)
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(connect.otherDevices) { device in row(device) }
                }
                .padding(.horizontal, 18).padding(.vertical, 16)
                .sdCard(radius: 14)
            }
        }
    }

    @ViewBuilder private var page: some View {
        #if os(iOS)
        if sizeClass == .compact { compact } else { regular }
        #else
        regular
        #endif
    }

    private var regular: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                PageHeading(title: "Keys", subtitle: Self.subtitle)
                thisDeviceStanding
                if let identity = shownIdentity {
                    deviceCard(identity)
                    if let listing = session.listingIdentity { listingCard(listing) }
                    earlier(identity)
                    otherDevices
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
    }

    // MARK: This device's key

    private func deviceCard(_ identity: DeviceIdentity) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            deviceHeader(identity)
            VStack(alignment: .leading, spacing: 8) {
                detail("Fingerprint", identity.fingerprint, mono: true)
                detail("Made", madeText(identity))
                detail("On hosts", hostsText(records.hosts(of: identity.keyBlob)))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.field))
            HStack(spacing: 10) {
                Button(copied ? "Copied" : "Copy Public Key") { copy(identity) }
                    .buttonStyle(.sdPrimary)
                ShareLink(item: identity.authorizedKeysLine) { Text("Share Public Key") }
                    .buttonStyle(.sdSecondary)
            }
            Text(Self.note)
                .font(.system(size: 12)).foregroundStyle(SD.faint)
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .sdCard(radius: 14)
    }

    // MARK: The listing key

    static let listingNote = "Lists the shells kept on a host, for Running, with no Face ID. \(AppName.shown) puts it on "
        + "a host beside this device's key, and the host lets it do nothing else: its line in authorized_keys runs only "
        + "the keeper's list and allows no shell, no forwarding and no files."

    private func listingCard(_ listing: DeviceIdentity) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.field).frame(width: 40, height: 40)
                    .overlay(Image(systemName: "list.bullet").font(.system(size: 16)).foregroundStyle(SD.sub))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listing key").font(.system(size: 15, weight: .semibold))
                    Text(kindText(listing)).font(.system(size: 12)).foregroundStyle(SD.sub)
                }
            }
            detail("Fingerprint", listing.fingerprint, mono: true)
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.field))
            Text(Self.listingNote).font(.system(size: 12)).foregroundStyle(SD.faint)
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .sdCard(radius: 14)
    }

    /// The key's tile, its name and kind, and the "This device" tag.
    private func deviceHeader(_ identity: DeviceIdentity) -> some View {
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
    }

    private func copy(_ identity: DeviceIdentity) {
        Clipboard.copy(identity.authorizedKeysLine)
        copied = true
    }

    private func madeText(_ identity: DeviceIdentity) -> String {
        identity.made.map { $0.formatted(date: .abbreviated, time: .omitted) } ?? "Not known"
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
        return hosts.map(hostName).joined(separator: ", ")
    }

    private func hostName(_ place: KeyPlacement) -> String {
        place.hostID.flatMap { connect.book[$0]?.title } ?? place.host
    }

    private func replacedText(_ identity: DeviceIdentity, _ blob: String) -> String {
        identity.replaced[blob].map { "Replaced " + $0.formatted(date: .abbreviated, time: .omitted) } ?? "Replaced"
    }

    private func removalText(_ removal: (removed: Int, of: Int)) -> String {
        "removed from \(removal.removed) of \(removal.of) host\(removal.of == 1 ? "" : "s")"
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
                                Text(replacedText(identity, blob))
                                    .font(.system(size: 12)).foregroundStyle(SD.sub)
                                if removal.of > 0 {
                                    Text(removalText(removal))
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

    // MARK: Compact (iPhone)

    #if os(iOS)
    private var compact: some View {
        List {
            if unapproved != nil || failure != nil {
                Section { thisDeviceStanding }.listRowBackground(SD.bg)
            }
            if let identity = shownIdentity {
                Section {
                    deviceHeader(identity).padding(.vertical, 4).listRowBackground(SD.card)
                    compactDetail("Fingerprint", identity.fingerprint, mono: true)
                    compactDetail("Made", madeText(identity))
                } header: {
                    Text(Self.subtitle).font(.system(size: 13)).foregroundStyle(SD.sub).textCase(nil)
                }
                Section {
                    Button(copied ? "Copied" : "Copy Public Key") { copy(identity) }
                        .foregroundStyle(SD.tint).listRowBackground(SD.card)
                    ShareLink(item: identity.authorizedKeysLine) { Text("Share Public Key") }
                        .foregroundStyle(SD.tint).listRowBackground(SD.card)
                } footer: {
                    Text(Self.note).font(.system(size: 12.5)).foregroundStyle(SD.faint)
                }
                onHosts(identity)
                if let listing = session.listingIdentity {
                    Section {
                        compactDetail("Fingerprint", listing.fingerprint, mono: true)
                    } header: {
                        SectionHeading(title: "Listing key", note: kindText(listing)).textCase(nil)
                    } footer: {
                        Text(Self.listingNote).font(.system(size: 12.5)).foregroundStyle(SD.faint)
                    }
                }
                compactEarlier(identity)
                if !connect.otherDevices.isEmpty {
                    Section {
                        ForEach(connect.otherDevices) { device in row(device).listRowBackground(SD.card) }
                    } header: {
                        Text(DeviceRemovalText.heading).textCase(nil)
                    } footer: {
                        Text(DeviceRemovalText.note).font(.system(size: 12.5)).foregroundStyle(SD.faint)
                    }
                }
            } else {
                Section {
                    Text("This device's key could not be loaded.").font(.system(size: 15)).foregroundStyle(SD.red)
                        .listRowBackground(SD.card)
                } header: {
                    Text(Self.subtitle).font(.system(size: 13)).foregroundStyle(SD.sub).textCase(nil)
                }
            }
        }
        .listStyle(.insetGrouped)
        .listRowSeparatorTint(SD.sep)
        .scrollContentBackground(.hidden)
        .background(SD.bg)
        .navigationTitle("Keys")
        .navigationBarTitleDisplayMode(.large)
    }

    /// A labelled value, whole: the fingerprint wraps rather than being cut.
    private func compactDetail(_ key: String, _ value: String, mono: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(key).font(.system(size: 12.5)).foregroundStyle(SD.sub)
            Text(value).font(mono ? .system(size: 13, design: .monospaced) : .system(size: 15))
                .foregroundStyle(SD.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .listRowBackground(SD.card)
    }

    /// The regular layout's "On hosts", one host per row: the name the user gave it, and the connection it was put on
    /// through when that says more.
    private func onHosts(_ identity: DeviceIdentity) -> some View {
        let hosts = records.hosts(of: identity.keyBlob)
        return Section {
            if hosts.isEmpty {
                Text("None yet").font(.system(size: 15)).foregroundStyle(SD.faint).listRowBackground(SD.card)
            }
            ForEach(hosts, id: \.self) { place in
                let name = hostName(place)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.system(size: 15.5)).lineLimit(1)
                    Text(((name == place.host ? [] : [place.host])
                          + ["added " + place.added.formatted(date: .abbreviated, time: .omitted)])
                         .joined(separator: " · "))
                        .font(.system(size: 12.5)).foregroundStyle(SD.sub).lineLimit(1).truncationMode(.middle)
                }
                .padding(.vertical, 2)
                .listRowBackground(SD.card)
            }
        } header: {
            SectionHeading(title: "On hosts", note: hosts.isEmpty ? "" : "\(hosts.count)").textCase(nil)
        }
    }

    @ViewBuilder private func compactEarlier(_ identity: DeviceIdentity) -> some View {
        if !identity.retired.isEmpty {
            Section {
                ForEach(Array(identity.retired.reversed().enumerated()), id: \.offset) { _, blob in
                    let line = KeyText.line(blob: blob)
                    let removal = records.removal(of: blob)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(KeyText.algorithm(line)).font(.system(size: 15.5, weight: .medium))
                        Text(KeyText.fingerprint(line)).font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(SD.sub).lineLimit(1).truncationMode(.middle)
                        Text(removal.of > 0 ? "\(replacedText(identity, blob)) · \(removalText(removal))"
                             : replacedText(identity, blob))
                            .font(.system(size: 12.5)).foregroundStyle(SD.faint).lineLimit(2)
                    }
                    .padding(.vertical, 2)
                    .listRowBackground(SD.card)
                }
            } header: {
                SectionHeading(title: "Earlier keys of this device", note: "kept for reference").textCase(nil)
            }
        }
    }
    #endif

    // MARK: The user's own keys (Mac)

    #if os(macOS)
    @ViewBuilder private var userKeys: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "In ~/.ssh and the SSH agent", note: "used by \(AppName.shown), owned by you")
            if let folder {
                let keys = Self.merged(files: folder.keys, agent: folder.agentKeys)
                if keys.isEmpty {
                    Text("No keys in ~/.ssh or the SSH agent.").font(.system(size: 12.5)).foregroundStyle(SD.faint)
                        .padding(14)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(keys.enumerated()), id: \.offset) { index, item in
                            if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5) }
                            userKeyRow(item.key, places: item.places)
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

    private func userKeyRow(_ key: SCLocalKey, places: [String]) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(key.path.isEmpty ? (key.comment.isEmpty ? "Agent key" : key.comment) : key.path)
                    .font(.system(size: 12.5, design: .monospaced)).lineLimit(1)
                Text(key.fingerprint).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(SD.sub)
                    .lineLimit(1).truncationMode(.middle)
            }
            Spacer(minLength: 10)
            Text(KeyText.algorithm(key.algorithm)).font(.system(size: 12)).foregroundStyle(SD.sub)
            Text(places.joined(separator: " · ")).font(.system(size: 12)).foregroundStyle(SD.faint)
                .frame(width: 100, alignment: .leading)
            Text("read-only").font(.system(size: 11.5)).foregroundStyle(SD.faint)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
    }
    #endif
}

extension KeysView {
    /// The user's keys once each: a key in ~/.ssh and in the agent (the same fingerprint) is one, with both places, its
    /// file named (a review of 2026-10-25: the same key was two rows).
    static func merged(files: [SCLocalKey], agent: [SCLocalKey]) -> [(key: SCLocalKey, places: [String])] {
        var out = files.map { (key: $0, places: ["~/.ssh"]) }
        for key in agent {
            if let at = out.firstIndex(where: { !key.fingerprint.isEmpty && $0.key.fingerprint == key.fingerprint }) {
                if !out[at].places.contains("agent") { out[at].places.append("agent") }
            } else {
                out.append((key, ["agent"]))
            }
        }
        return out
    }
}
