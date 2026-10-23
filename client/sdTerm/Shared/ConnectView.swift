//
//  @file        ConnectView.swift
//  @description New Connection (Docs/DESIGN.md §5.2): the hosts to connect to — the app's own and, on the Mac, those of
//               ~/.ssh/config — and a field for any other ("me@10.0.0.2:2222", or a name from ~/.ssh/config); with the
//               app's hosts added, changed and removed here.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The app's hosts are kept in Application Support/sdTerm/hosts.json (Hosts' HostBookStore) and sync through iCloud
//  (DESIGN.md §6.7, AppSync): a change made here is told to `onChange`; one from another device comes to `receive`.
//  ~/.ssh/config is the Mac's file: read through SDCore, never written, never synced.
//
//  Whether a host's shells are kept running there (a keeper, §5.3) is asked the first time the host is connected to
//  (keepShells) and kept in the book; a row's menu changes it.
//

import Hosts
import SDCoreBridge
import SwiftUI
import TerminalKit

/// The hosts New Connection shows, and the app's book.
@MainActor @Observable
final class ConnectModel {
    var configHosts: [SCConfigHost] = []
    var configError = ""
    private(set) var book: HostBook
    /// The user changed the book here (not another device): for the sync to send.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let store: HostBookStore

    init(store: HostBookStore) {
        self.store = store
        self.book = store.load()
    }

    func save(_ host: SavedHost) {
        book.add(host)
        persist()
        onChange?()
    }

    func remove(_ id: UUID) {
        book.remove(id)
        persist()
        onChange?()
    }

    /// Hosts and choices another device added, changed or removed.
    func receive(hosts: [SavedHost], removing removedHosts: [UUID], choices: [String: KeepChoice?]) {
        for host in hosts { book.receive(host) }
        for id in removedHosts { book.remove(id) }
        for (host, choice) in choices { book.receiveKeepsShells(choice, on: host) }
        persist()
    }

    /// The user's choice of keeping shells running on the host `destination` goes to, nil when not made yet.
    func keepsShells(_ destination: SCDestination) -> Bool? {
        book.keepsShells(on: Self.key(destination))
    }

    func setKeepsShells(_ keep: Bool, _ destination: SCDestination) {
        book.setKeepsShells(keep, on: Self.key(destination))
        persist()
        onChange?()
    }

    /// A host as the choice is kept under: [user@]host[:port].
    nonisolated static func key(_ d: SCDestination) -> String {
        var s = d.user.isEmpty ? d.host : "\(d.user)@\(d.host)"
        if d.port != 0 && d.port != 22 { s += ":\(d.port)" }
        return s
    }

    private func persist() {
        do {
            try store.save(book)
        } catch {
            NSLog("sdTerm: the hosts could not be saved: %@", String(describing: error))
        }
    }

    /// Whether a host needs its user given: on the iPad and iPhone, where there is no ~/.ssh/config to name it and the
    /// app's own user ("mobile") is no one's on a host.
    nonisolated static var needsUser: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    /// Where `text` goes: "[user@]host[:port]" or a name from ~/.ssh/config; nil when it names nothing (or, where a
    /// user is needed, names no user).
    static func destination(_ text: String) -> SCDestination? {
        var text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        var user = ""
        if let at = text.lastIndex(of: "@") {
            user = String(text[..<at])
            text = String(text[text.index(after: at)...])
        }
        if needsUser && user.isEmpty { return nil }
        var host = text
        var port: UInt32 = 0
        // A port after the last colon, unless the host is an IPv6 address (more than one colon, or in brackets).
        if let colon = text.lastIndex(of: ":"), text.filter({ $0 == ":" }).count == 1,
           let p = UInt32(text[text.index(after: colon)...]), (1...65_535).contains(p) {
            host = String(text[..<colon])
            port = p
        } else if text.hasPrefix("["), let close = text.lastIndex(of: "]") {
            host = String(text[text.index(after: text.startIndex)..<close])
            if let p = UInt32(text[text.index(after: close)...].dropFirst()), (1...65_535).contains(p) { port = p }
        }
        guard !host.isEmpty else { return nil }
        return SCDestination.with { $0.host = host; $0.user = user; $0.port = port }
    }

    static func destination(_ host: SavedHost) -> SCDestination {
        SCDestination.with {
            $0.host = host.address.trimmingCharacters(in: .whitespaces)
            $0.user = host.user.trimmingCharacters(in: .whitespaces)
            $0.port = UInt32(host.port)
            $0.jump = host.jump.trimmingCharacters(in: .whitespaces)
            $0.forwardAgent = host.forwardAgent
        }
    }
}

struct ConnectView: View {
    @Bindable var model: ConnectModel
    let connect: (SCDestination) -> Void
    let cancel: () -> Void
    /// Lists a host's running shells and opens one (KeptShellsView); nil: not offered.
    var session: TerminalSession?
    var openKept: (SCDestination, TKKeptTerminal, String) -> Void = { _, _, _ in }
    @State private var listing: SCDestination?
    @State private var text = ""
    @State private var editing: SavedHost?
    @State private var selection: String?

    var body: some View {
        VStack(spacing: 0) {
            List(selection: $selection) {
                Section("Hosts") {
                    if model.book.hosts.isEmpty {
                        Text("Hosts you add are kept here.").foregroundStyle(.secondary)
                    }
                    ForEach(model.book.hosts) { host in
                        row(host.title, host.label.isEmpty ? host.jumpNote : host.target + host.jumpNote)
                            .tag("saved:" + host.id.uuidString)
                            .contextMenu {
                                Button("Edit…") { editing = host }
                                keepToggle(ConnectModel.destination(host))
                                runningShells(ConnectModel.destination(host))
                                Button("Remove", role: .destructive) { model.remove(host.id) }
                            }
                    }
                }
                if !model.configHosts.isEmpty || !model.configError.isEmpty {
                    Section("~/.ssh/config") {
                        if !model.configError.isEmpty {
                            Text(model.configError).foregroundStyle(.secondary)
                        }
                        ForEach(model.configHosts, id: \.alias) { host in
                            row(host.alias, configDetail(host)).tag("config:" + host.alias)
                                .contextMenu {
                                    if let destination = ConnectModel.destination(host.alias) {
                                        keepToggle(destination)
                                        runningShells(destination)
                                    }
                                }
                        }
                    }
                }
            }
            .contextMenu(forSelectionType: String.self) { _ in
            } primaryAction: { tags in
                if let tag = tags.first, let destination = destination(tag) { connect(destination) }
            }
            .onChange(of: selection) { _, tag in
                if let tag, tag.hasPrefix("config:") { text = String(tag.dropFirst("config:".count)) }
                if let tag, tag.hasPrefix("saved:"),
                   let host = model.book.hosts.first(where: { "saved:" + $0.id.uuidString == tag }) { text = host.target }
            }
            Divider()
            HStack(spacing: 8) {
                Button {
                    editing = SavedHost()
                } label: {
                    Image(systemName: "plus")
                }
                .help("Add a host")
                TextField(ConnectModel.needsUser ? "user@host" : "user@host, or a name from ~/.ssh/config", text: $text)
                    .plainEntry()
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(connectToText)
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button("Connect", action: connectToText)
                    .keyboardShortcut(.defaultAction)
                    .disabled(currentDestination == nil)
            }
            .padding(12)
        }
        .frame(minWidth: 460, minHeight: 340)
        .sheet(item: Binding(get: { listing.map(ListedHost.init) }, set: { listing = $0?.destination })) { listed in
            if let session {
                NavigationStack {
                    KeptShellsView(destination: listed.destination, session: session) { destination, kept, boot in
                        listing = nil
                        openKept(destination, kept, boot)
                    } done: {
                        listing = nil
                    }
                    .navigationTitle("Shells on \(ConnectModel.key(listed.destination))")
                }
            }
        }
        .sheet(item: $editing) { host in
            HostEditor(host: host, isNew: model.book[host.id] == nil) { saved in
                model.save(saved)
                editing = nil
            } cancel: {
                editing = nil
            }
        }
    }

    /// Running Shells…: the shells kept on a host whose shells are kept.
    @ViewBuilder private func runningShells(_ destination: SCDestination) -> some View {
        if session != nil && model.keepsShells(destination) == true {
            Button("Running Shells…") { listing = destination }
        }
    }

    /// Keep Shells Running on a host: on, off, or not asked yet (then off here, and asked at the next connection).
    private func keepToggle(_ destination: SCDestination) -> some View {
        Toggle("Keep Shells Running", isOn: Binding(
            get: { model.keepsShells(destination) == true },
            set: { model.setKeepsShells($0, destination) }))
    }

    private func row(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            if !detail.isEmpty {
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func configDetail(_ host: SCConfigHost) -> String {
        var s = host.hostName.isEmpty ? "" : host.hostName
        if !host.user.isEmpty { s = host.user + "@" + (s.isEmpty ? host.alias : s) }
        if !host.port.isEmpty && host.port != "22" { s += ":" + host.port }
        return s
    }

    /// The selected row's host when the field still shows it, else what the field names.
    private var currentDestination: SCDestination? {
        if let selection, let host = model.book.hosts.first(where: { "saved:" + $0.id.uuidString == selection }),
           host.target == text {
            return ConnectModel.destination(host)
        }
        return ConnectModel.destination(text)
    }

    private func destination(_ tag: String) -> SCDestination? {
        if tag.hasPrefix("config:") { return ConnectModel.destination(String(tag.dropFirst("config:".count))) }
        if let host = model.book.hosts.first(where: { "saved:" + $0.id.uuidString == tag }) {
            return ConnectModel.destination(host)
        }
        return nil
    }

    private func connectToText() {
        if let destination = currentDestination { connect(destination) }
    }
}

/// A host whose running shells are listed, as a sheet's item.
private struct ListedHost: Identifiable {
    let destination: SCDestination
    var id: String { ConnectModel.key(destination) }
}

extension SavedHost {
    /// " via gate" for a host reached through others.
    var jumpNote: String { jump.isEmpty ? "" : " via \(jump)" }
}

/// Adding or changing one of the app's hosts.
private struct HostEditor: View {
    @State var host: SavedHost
    let isNew: Bool
    let save: (SavedHost) -> Void
    let cancel: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    row("Name") { TextField("Name", text: $host.label, prompt: Text("Optional")) }
                    row("Address") {
                        TextField("Address", text: $host.address,
                                  prompt: Text(ConnectModel.needsUser ? "Host name or address"
                                               : "Host name, address, or ~/.ssh/config name"))
                            .plainEntry()
                    }
                    row("User") {
                        TextField("User", text: $host.user,
                                  prompt: Text(ConnectModel.needsUser ? "Your user name there" : "Optional"))
                            .plainEntry()
                    }
                    row("Port") {
                        TextField("Port", text: portText, prompt: Text("22"))
                            .plainEntry()
                            #if os(iOS)
                            .keyboardType(.numberPad)
                            #endif
                    }
                }
                Section {
                    row("Through") {
                        TextField("Through", text: $host.jump, prompt: Text("Optional")).plainEntry()
                    }
                } footer: {
                    Text("Hosts to go through on the way, as ssh's ProxyJump takes them: [user@]host[:port], …")
                }
                Section {
                    Toggle("Forward the SSH agent", isOn: $host.forwardAgent)
                } footer: {
                    if host.forwardAgent {
                        Text("While connected, anyone with root on this host can log in to other hosts with your keys.")
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(isNew ? "New Host" : "Edit Host")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save(host) }.disabled(!canSave)
                }
            }
        }
        #if os(macOS)
        .frame(width: 460, height: 440)
        #endif
    }

    /// A field with its name beside it, once, on every platform: the iPad's form shows a text field's title nowhere and
    /// the Mac's shows it beside the field, so the row names it and the field's own title is hidden (2026-10-23: the
    /// Mac showed "Name Name").
    private func row<Field: View>(_ name: String, @ViewBuilder _ field: () -> Field) -> some View {
        LabeledContent(name) { field().labelsHidden().multilineTextAlignment(.trailing) }
    }

    /// The port as typed: empty for the default (22, or ~/.ssh/config's), and only digits kept.
    private var portText: Binding<String> {
        Binding(get: { host.port == 0 ? "" : String(host.port) },
                set: { host.port = Int(String($0.filter(\.isNumber).prefix(5))) ?? 0 })
    }

    private var canSave: Bool {
        host.isComplete && (!ConnectModel.needsUser || !host.user.trimmingCharacters(in: .whitespaces).isEmpty)
    }
}

extension View {
    /// A field for a name, an address or a number: no capitals, corrections or smart punctuation.
    @ViewBuilder func plainEntry() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.none)
        #else
        autocorrectionDisabled()
        #endif
    }
}
