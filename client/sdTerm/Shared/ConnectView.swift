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
//  The app's hosts are kept in Application Support/sdTerm/hosts.json (Hosts' HostBookStore) until iCloud keeps them
//  (DESIGN.md §6.7, M4). ~/.ssh/config is the Mac's file: read through SDCore, never written.
//
//  Whether a host's shells are kept running there (a keeper, §5.3) is asked the first time the host is connected to
//  (keepShells) and kept in the book; a row's menu changes it.
//

import Hosts
import SDCoreBridge
import SwiftUI

/// The hosts New Connection shows, and the app's book.
@MainActor @Observable
final class ConnectModel {
    var configHosts: [SCConfigHost] = []
    var configError = ""
    private(set) var book: HostBook
    @ObservationIgnored private let store: HostBookStore

    init(store: HostBookStore) {
        self.store = store
        self.book = store.load()
    }

    func save(_ host: SavedHost) {
        book.add(host)
        persist()
    }

    func remove(_ id: UUID) {
        book.remove(id)
        persist()
    }

    /// The user's choice of keeping shells running on the host `destination` goes to, nil when not made yet.
    func keepsShells(_ destination: SCDestination) -> Bool? {
        book.keepsShells(on: Self.key(destination))
    }

    func setKeepsShells(_ keep: Bool, _ destination: SCDestination) {
        book.setKeepsShells(keep, on: Self.key(destination))
        persist()
    }

    /// A host as the choice is kept under: [user@]host[:port].
    static func key(_ d: SCDestination) -> String {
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

    /// Where `text` goes: "[user@]host[:port]" or a name from ~/.ssh/config; nil when it names nothing.
    static func destination(_ text: String) -> SCDestination? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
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
        return SCDestination.with { $0.host = host; $0.port = port }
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
                                    if let destination = ConnectModel.destination(host.alias) { keepToggle(destination) }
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
                TextField("user@host, or a name from ~/.ssh/config", text: $text)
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
        .sheet(item: $editing) { host in
            HostEditor(host: host) { saved in
                model.save(saved)
                editing = nil
            } cancel: {
                editing = nil
            }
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

extension SavedHost {
    /// " via gate" for a host reached through others.
    var jumpNote: String { jump.isEmpty ? "" : " via \(jump)" }
}

/// Adding or changing one of the app's hosts.
private struct HostEditor: View {
    @State var host: SavedHost
    let save: (SavedHost) -> Void
    let cancel: () -> Void

    var body: some View {
        Form {
            TextField("Name", text: $host.label, prompt: Text("Optional"))
            TextField("Address", text: $host.address, prompt: Text("Host name, address, or ~/.ssh/config name"))
            TextField("User", text: $host.user, prompt: Text("Default: ~/.ssh/config's or yours"))
            TextField("Port", value: $host.port, format: .number.grouping(.never), prompt: Text("22"))
            TextField("Through", text: $host.jump, prompt: Text("Jump hosts: [user@]host[:port],…"))
            Toggle("Forward the SSH agent", isOn: $host.forwardAgent)
            if host.forwardAgent {
                Text("While connected, anyone with root on this host can log in to other hosts with your keys.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
            ToolbarItem(placement: .confirmationAction) {
                Button("Save") { save(host) }.disabled(!host.isComplete)
            }
        }
    }
}
