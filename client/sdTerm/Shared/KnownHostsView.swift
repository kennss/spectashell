//
//  @file        KnownHostsView.swift
//  @description Known Hosts (design ROUND3.md §4.2): the host keys sdTerm trusts, synced to the user's devices, each
//               with its fingerprint, type, when and where it was trusted, and Forget Key; a banner for each host whose
//               key changed and was refused, with Review…; and on the Mac the user's own ~/.ssh/known_hosts, read and
//               never written.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
//
//  The trusted keys are the core's known_hosts as AppSync holds it, with when and on which device each was trusted
//  (KeyTrust; keys trusted before that was kept carry none). A refused key is KeyRecords'. Forgetting a key forgets it
//  on every device (the sync deletes its record); Review… shows the changed key's dialog (ROUND3.md §7.2), whose
//  Forget Old Key… asks once more.
//
//  A trusted key shows the names of the book's hosts it is trusted for beside the name known_hosts gives it (an
//  address); the user's known_hosts shows each host once, with a line per key it has (one per algorithm), rather than a
//  row per line (a review of 2026-10-25).
//
//  On the iPhone (a compact width) the page is pushed from Settings: the navigation bar holds its title and search, the
//  keys are an inset grouped list whose rows carry a chevron to a key's details and Forget as their swipe action, and a
//  changed host's row says when its new key was refused (ROUND3.md §4.2). KnownHostDetail is that pushed page.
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
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    var body: some View {
        page
            .task { session.readSSHFolder { folder = $0 } }
            .dialogSheet(item: $dialog)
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
    }

    private var subtitle: String {
        syncing ? "Host keys \(AppName.shown) trusts · synced to your devices" : "Host keys \(AppName.shown) trusts"
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            PageHeading(title: "Known Hosts", subtitle: subtitle)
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
        dialog = Self.reviewDialog(refused, session: session) { dialog = $0 }
    }

    /// The changed key's dialog; its Forget Old Key… shows the confirmation through `show`.
    static func reviewDialog(_ refused: RefusedKey, session: TerminalSession,
                             show: @escaping @MainActor (DialogContent) -> Void) -> DialogContent {
        let changed = SCHostKeyChanged.with {
            $0.host = refused.host
            $0.algorithm = refused.algorithm
            $0.fingerprint = refused.presented
            $0.trustedFingerprint = refused.trusted
        }
        let confirm = Dialogs.forgetConfirm(host: refused.host) { session.forgetHostKey(refused.host) }
        return Dialogs.keyChanged(changed) {
            // The first dialog closes before its action runs, so the second can take its place.
            DispatchQueue.main.async { show(confirm) }
        }
    }

    // MARK: Trusted keys

    /// The keys the search finds, a changed host's first.
    private var shownKeys: [TrustedKey] {
        filtered(connect.trustedKeys).sorted { first, second in
            let a = changed(first), b = changed(second)
            if a != b { return a }
            return (first.host, first.key) < (second.host, second.key)
        }
    }

    private var emptyText: String {
        search.isEmpty ? "\(AppName.shown) has not trusted a host key yet. The first connection to a host asks."
            : "No trusted host matches."
    }

    private var trusted: some View {
        let keys = shownKeys
        return VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Trusted by \(AppName.shown)", note: "\(connect.trustedKeys.count)")
            if keys.isEmpty {
                Text(emptyText)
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
        return keys.filter {
            $0.host.localizedCaseInsensitiveContains(query) || KeyText.fingerprint($0.key).contains(query)
                || names(of: $0).localizedCaseInsensitiveContains(query)
        }
    }

    /// The names of the book's hosts `key` is trusted for ("GPU Box"), or nothing.
    private func names(of key: TrustedKey) -> String {
        var seen: Set<String> = []
        return connect.savedHosts(knownAs: key.host).map(\.title).filter { seen.insert($0).inserted }
            .joined(separator: ", ")
    }

    private func changed(_ key: TrustedKey) -> Bool {
        records.refused.contains { $0.host == key.host }
    }

    private func trustedRow(_ key: TrustedKey) -> some View {
        let isChanged = changed(key)
        return HStack(spacing: 12) {
            KnownHostTile(changed: isChanged)
            VStack(alignment: .leading, spacing: 2) {
                let names = names(of: key)
                HStack(spacing: 8) {
                    if !names.isEmpty { Text(names).font(.system(size: 13.5, weight: .semibold)).lineLimit(1) }
                    Text(key.host).font(.system(size: names.isEmpty ? 13 : 12, weight: names.isEmpty ? .medium : .regular,
                                                design: .monospaced))
                        .foregroundStyle(names.isEmpty ? SD.text : SD.sub).lineLimit(1)
                }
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
        Self.trustText(key, sync: sync)
    }

    static func trustText(_ key: TrustedKey, sync: AppSync?) -> String {
        let syncing = sync?.isSyncing ?? false
        guard let trust = sync?.trust[key] else { return syncing ? "synced" : "on this device" }
        let day = trust.trusted.formatted(date: .abbreviated, time: .omitted)
        return trust.device.isEmpty ? day : "\(day) · \(trust.device)"
    }

    private func forget(_ key: TrustedKey) {
        dialog = Self.forgetDialog(key, session: session, syncing: syncing)
    }

    /// Forget Key's confirmation, the same from a row's button, its swipe action and its details.
    static func forgetDialog(_ key: TrustedKey, session: TerminalSession, syncing: Bool) -> DialogContent {
        DialogContent(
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

    // MARK: Compact (iPhone)

    #if os(iOS)
    private var compact: some View {
        let keys = shownKeys
        return List {
            Section {
                ForEach(records.refused, id: \.self) { compactBanner($0) }
            } header: {
                Text(subtitle).font(.system(size: 13)).foregroundStyle(SD.sub).textCase(nil)
            }
            Section {
                if keys.isEmpty {
                    Text(emptyText).font(.system(size: 14)).foregroundStyle(SD.faint)
                        .listRowBackground(SD.card)
                } else {
                    ForEach(keys, id: \.self) { key in
                        NavigationLink {
                            KnownHostDetail(key: key, session: session, connect: connect, sync: sync, records: records)
                        } label: {
                            compactRow(key)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button { forget(key) } label: { Label("Forget", systemImage: "trash") }
                                .tint(SD.red)
                        }
                        .listRowBackground(SD.card)
                    }
                }
            } header: {
                SectionHeading(title: "Trusted by \(AppName.shown)", note: "\(connect.trustedKeys.count)").textCase(nil)
            }
        }
        .listStyle(.insetGrouped)
        .listRowSeparatorTint(SD.sep)
        .scrollContentBackground(.hidden)
        .background(SD.bg)
        .navigationTitle("Known Hosts")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $search, prompt: "Search hosts")
    }

    /// A refused key, as the regular layout's banner says it; the whole row opens Review….
    private func compactBanner(_ refused: RefusedKey) -> some View {
        Button { review(refused) } label: {
            HStack(spacing: 12) {
                Text("!").font(.system(size: 13, weight: .bold)).foregroundStyle(SD.red).frame(width: 24, height: 24)
                Text("\(refused.host) presented a different key at "
                     + "\(refused.at.formatted(date: .omitted, time: .shortened)) and was refused.")
                    .font(.system(size: 14)).foregroundStyle(SD.text).frame(maxWidth: .infinity, alignment: .leading)
                Text("Review…").font(.system(size: 14, weight: .semibold)).foregroundStyle(SD.red)
            }
        }
        .listRowBackground(SD.redSoft)
    }

    /// A trusted key: its tile, the host, and the algorithm and fingerprint, or when a changed host's new key was
    /// refused.
    private func compactRow(_ key: TrustedKey) -> some View {
        let refused = records.refused.first { $0.host == key.host }
        return HStack(spacing: 12) {
            KnownHostTile(changed: refused != nil)
            VStack(alignment: .leading, spacing: 2) {
                let names = names(of: key)
                Text(names.isEmpty ? key.host : names)
                    .font(.system(size: 15.5, weight: .medium, design: names.isEmpty ? .monospaced : .default)).lineLimit(1)
                    .truncationMode(.middle)
                if !names.isEmpty {
                    Text(key.host).font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(1)
                }
                if let refused {
                    Text("Key changed · refused at \(refused.at.formatted(date: .omitted, time: .shortened))")
                        .font(.system(size: 12.5)).foregroundStyle(SD.red).lineLimit(1)
                } else {
                    Text("\(KeyText.algorithm(key.key)) · \(KeyText.fingerprint(key.key))")
                        .font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(1)
                }
            }
        }
        .padding(.vertical, 3)
    }
    #endif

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
                        ForEach(Array(Self.byHost(folder.knownHosts).enumerated()), id: \.offset) { index, host in
                            if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5) }
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(hostsText(host.lines[0])).font(.system(size: 12.5, design: .monospaced))
                                        .lineLimit(1).truncationMode(.middle)
                                    ForEach(Array(host.lines.enumerated()), id: \.offset) { _, line in
                                        HStack(spacing: 8) {
                                            Text(KeyText.algorithm(line.algorithm)).font(.system(size: 11.5))
                                                .foregroundStyle(SD.sub).lineLimit(1).fixedSize()
                                                .frame(minWidth: 90, alignment: .leading)
                                            Text(line.fingerprint).font(.system(size: 11.5, design: .monospaced))
                                                .foregroundStyle(SD.sub).lineLimit(1).truncationMode(.middle)
                                        }
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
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

extension KnownHostsView {
    /// known_hosts' lines by the hosts they name, in the file's order: one host with a key per algorithm is one entry.
    /// Hashed lines are each their own, as two hashes of one name differ.
    static func byHost(_ lines: [SCKnownHostEntry]) -> [(hosts: String, lines: [SCKnownHostEntry])] {
        var out: [(hosts: String, lines: [SCKnownHostEntry])] = []
        var index: [String: Int] = [:]
        for line in lines {
            let key = line.marker + " " + line.hosts
            if !line.hosts.hasPrefix("|1|"), let at = index[key] {
                out[at].lines.append(line)
            } else {
                index[key] = out.count
                out.append((line.hosts, [line]))
            }
        }
        return out
    }
}

/// A trusted key's tile: ✓ on `tintSoft`, or a red ! for a host whose key changed.
private struct KnownHostTile: View {
    let changed: Bool
    /// The row's 30 pt tile by default; the details' is 44 pt, as the Keys card's.
    var size: CGFloat = 30
    var radius: CGFloat = 8
    var glyphSize: CGFloat = 13

    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(changed ? SD.redSoft : SD.tintSoft)
            .frame(width: size, height: size)
            .overlay(Text(changed ? "!" : "✓").font(.system(size: glyphSize, weight: .bold))
                .foregroundStyle(changed ? SD.red : SD.tint))
    }
}

#if os(iOS)
/// A trusted key's details on the iPhone, pushed from its row: everything the regular layout's row shows, the
/// fingerprints whole, Review… for a changed host, and Forget Key. It goes back by itself once the key is gone —
/// forgotten here, from Review…, or on another device.
private struct KnownHostDetail: View {
    let key: TrustedKey
    let session: TerminalSession
    let connect: ConnectModel
    let sync: AppSync?
    let records: KeyRecords
    @State private var dialog: DialogContent?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let refused = records.refused.first { $0.host == key.host }
        return List {
            Section {
                HStack(spacing: 12) {
                    KnownHostTile(changed: refused != nil, size: 44, radius: 12, glyphSize: 19)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(key.host).font(.system(size: 16, weight: .semibold, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(refused == nil ? "Trusted by \(AppName.shown)" : "Key changed")
                            .font(.system(size: 12.5)).foregroundStyle(refused == nil ? SD.sub : SD.red)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(SD.card)
            }
            if let refused {
                Section {
                    item("Refused", refused.at.formatted(date: .abbreviated, time: .shortened), red: true)
                    item("Presented", refused.presented, mono: true, red: true)
                    item("Trusted", refused.trusted, mono: true)
                    Button("Review…") {
                        dialog = KnownHostsView.reviewDialog(refused, session: session) { dialog = $0 }
                    }
                    .foregroundStyle(SD.red)
                    .listRowBackground(SD.card)
                } header: {
                    SectionHeading(title: "Presented a different key").textCase(nil)
                }
            }
            Section {
                item("Algorithm", KeyText.algorithm(key.key))
                item("Fingerprint", KeyText.fingerprint(key.key), mono: true)
                item("Trusted", KnownHostsView.trustText(key, sync: sync))
            } header: {
                SectionHeading(title: "Key").textCase(nil)
            }
            Section {
                Button("Forget Key") {
                    dialog = KnownHostsView.forgetDialog(key, session: session, syncing: sync?.isSyncing ?? false)
                }
                .foregroundStyle(SD.red)
                .listRowBackground(SD.card)
            }
        }
        .listStyle(.insetGrouped)
        .listRowSeparatorTint(SD.sep)
        .scrollContentBackground(.hidden)
        .background(SD.bg)
        .navigationTitle(key.host)
        .navigationBarTitleDisplayMode(.inline)
        .dialogSheet(item: $dialog)
        .onChange(of: connect.trustedKeys.contains(key)) { _, trusted in
            if !trusted { dismiss() }
        }
    }

    /// A labelled value, whole: a fingerprint wraps rather than being cut.
    private func item(_ label: String, _ value: String, mono: Bool = false, red: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.system(size: 12.5)).foregroundStyle(SD.sub)
            Text(value).font(mono ? .system(size: 13, design: .monospaced) : .system(size: 15))
                .foregroundStyle(red ? SD.red : SD.text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 2)
        .listRowBackground(SD.card)
    }
}
#endif
