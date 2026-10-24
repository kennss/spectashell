//
//  @file        ConnectModel.swift
//  @description The app's hosts and how to reach them (Docs/DESIGN.md §5.2, §6): the host book with its groups, the
//               hosts of ~/.ssh/config on the Mac, the choice of keeping shells on each host, and where a host or a
//               typed "user@host" goes — for the Hosts view, the host editor and every connection.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-24
//
//  Taken out of ConnectView.swift on 2026-10-23, when the Hosts view (HostsView.swift, design round 3) replaced New
//  Connection.
//
//  The app's hosts are kept in Application Support/sdTerm/hosts.json (Hosts' HostBookStore) and sync through iCloud
//  (DESIGN.md §6.7, AppSync): a change made here is told to `onChange`; one from another device comes to `receive`.
//  ~/.ssh/config is the Mac's file: read through SDCore, never written, never synced.
//
//  Whether a host's shells are kept running there (a keeper, §5.3) is asked the first time the host is connected to
//  (keepShells) and kept in the book; the host's menu and editor change it.
//

import Hosts
import SDCoreBridge
import Sync
import SwiftUI

/// The app's hosts, and those of ~/.ssh/config.
@MainActor @Observable
final class ConnectModel {
    var configHosts: [SCConfigHost] = []
    var configError = ""
    private(set) var book: HostBook
    /// The host keys sdTerm trusts (the core's known_hosts, AppSync keeps it current), for the host editor.
    var trustedKeys: [TrustedKey] = []
    /// The user changed the book here (not another device): for the sync to send.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Hosts left the book, here or on another device: what names them (snippets) forgets them.
    @ObservationIgnored var onHostsRemoved: (([UUID]) -> Void)?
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
        onHostsRemoved?([id])
    }

    /// Saves a port forward of one of the app's hosts (Port Forwarding).
    func save(_ forward: SavedForward) {
        book.add(forward)
        persist()
        onChange?()
    }

    func removeForward(_ id: UUID) {
        book.removeForward(id)
        persist()
        onChange?()
    }

    /// Saves a favourite folder of one of the app's hosts (the file manager's sidebar).
    func save(_ favourite: SavedFavourite) {
        book.add(favourite)
        persist()
        onChange?()
    }

    func removeFavourite(_ id: UUID) {
        book.removeFavourite(id)
        persist()
        onChange?()
    }

    /// Hosts, groups, choices, forwards and favourites another device added, changed or removed.
    func receive(hosts: [SavedHost], removing removedHosts: [UUID], groups: [HostGroup] = [],
                 removingGroups removedGroups: [UUID] = [], choices: [String: KeepChoice?],
                 forwards: [SavedForward] = [], removingForwards removedForwards: [UUID] = [],
                 favourites: [SavedFavourite] = [], removingFavourites removedFavourites: [UUID] = []) {
        for forward in forwards { book.receive(forward) }
        for id in removedForwards { book.removeForward(id) }
        for favourite in favourites { book.receive(favourite) }
        for id in removedFavourites { book.removeFavourite(id) }
        for group in groups { book.receive(group) }
        for host in hosts { book.receive(host) }
        for id in removedHosts { book.remove(id) }
        for id in removedGroups { book.receiveGroupRemoval(id) }
        for (host, choice) in choices { book.receiveKeepsShells(choice, on: host) }
        persist()
        if !removedHosts.isEmpty { onHostsRemoved?(removedHosts) }
    }

    /// The user's choice of keeping shells running on the host `destination` goes to, nil when not made yet.
    func keepsShells(_ destination: SCDestination) -> Bool? {
        book.keepsShells(on: Self.key(destination))
    }

    /// Sets the choice of keeping shells on `destination`'s host: keep, plain shells, or nil to ask again.
    func setKeepChoice(_ keep: Bool?, _ destination: SCDestination) {
        let key = Self.key(destination)
        if let keep { book.setKeepsShells(keep, on: key) } else { book.forgetKeepsShells(on: key) }
        persist()
        onChange?()
    }

    /// A host's address, user or port changed: its choice follows it.
    func moveKeepChoice(from old: SCDestination, to new: SCDestination) {
        let from = Self.key(old), to = Self.key(new)
        guard from != to, let keep = book.keepsShells(on: from) else { return }
        book.forgetKeepsShells(on: from)
        book.setKeepsShells(keep, on: to)
        persist()
        onChange?()
    }

    /// The keys trusted for a host, as known_hosts names it: the address, or "[address]:port" off port 22.
    func trustedKeys(of host: SavedHost) -> [TrustedKey] {
        let address = host.address.trimmingCharacters(in: .whitespaces)
        let name = host.port == 0 || host.port == 22 ? address : "[\(address)]:\(host.port)"
        return trustedKeys.filter { $0.host == name }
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

    /// Where a saved host goes: its own Through, else its group's (HostBook.jump(for:)).
    func destination(_ host: SavedHost) -> SCDestination {
        SCDestination.with {
            $0.host = host.address.trimmingCharacters(in: .whitespaces)
            $0.user = host.user.trimmingCharacters(in: .whitespaces)
            $0.port = UInt32(host.port)
            $0.jump = book.jump(for: host)
            $0.forwardAgent = host.forwardAgent
        }
    }

    /// The saved host `destination` goes to, if it is one.
    func savedHost(_ destination: SCDestination) -> SavedHost? {
        book.hosts.first { host in
            host.address.trimmingCharacters(in: .whitespaces) == destination.host
                && host.user.trimmingCharacters(in: .whitespaces) == destination.user && UInt32(host.port) == destination.port
        }
    }

    /// The system a saved host runs, seen on connecting to it: its kind follows when left automatic.
    func noteSystem(_ system: String, of destination: SCDestination) {
        guard let host = savedHost(destination), host.system != system else { return }
        book.noteSystem(system, of: host.id)
        persist()
        onChange?()
    }

    func save(_ group: HostGroup) {
        book.add(group)
        persist()
        onChange?()
    }

    func removeGroup(_ id: UUID) {
        book.removeGroup(id)
        persist()
        onChange?()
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
