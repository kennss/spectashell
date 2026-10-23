//
//  @file        HostBook.swift
//  @description The hosts the app keeps (Docs/DESIGN.md §5.2, §6.7): each one's address, account, port, the hosts to
//               go through and whether the agent goes with it, under a name the user gave it — the only host book on
//               the iPad and iPhone, and on the Mac beside ~/.ssh/config, which SDCore reads.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-21
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/SiliconDeskSSH/HostBook.swift on 2026-10-23. Changed: the
//  fields a terminal's connection needs (jump, forward agent) in place of SiliconDesk's desktop ones (resume, last
//  shown, guests); the address may be left to ~/.ssh/config (an alias); and the book is a file of its own
//  (HostBookStore), each host a record with its id, as it will sync through iCloud record by record (§6.7).
//
//  An empty field is ssh's default or ~/.ssh/config's: no user is the local one, port 0 is 22, no jump goes directly.
//  Passwords are never kept (§5.2).
//
//  Whether a host's shells are kept running there (a keeper, §5.3) is the user's choice, asked the first time and kept
//  per host — for the app's hosts and for any other, such as ~/.ssh/config's — under the host as the app connects to
//  it ([user@]host[:port]).
//

import Foundation

/// A host the user keeps.
public struct SavedHost: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    /// The name the user gave it ("Lab GPU"); empty: the address names it.
    public var label: String
    /// A host name, an address, or an alias of ~/.ssh/config.
    public var address: String
    public var user: String
    /// 0: ~/.ssh/config's, else 22.
    public var port: Int
    /// Hosts to go through, as ProxyJump takes them ("[user@]host[:port],…"); empty: ~/.ssh/config's.
    public var jump: String
    /// Forward the SSH agent: the host's root could log in anywhere with the user's keys while connected (§5.2).
    public var forwardAgent: Bool

    public init(id: UUID = UUID(), label: String = "", address: String = "", user: String = "", port: Int = 0,
                jump: String = "", forwardAgent: Bool = false) {
        self.id = id
        self.label = label
        self.address = address
        self.user = user
        self.port = port
        self.jump = jump
        self.forwardAgent = forwardAgent
    }

    private enum CodingKeys: String, CodingKey { case id, label, address, user, port, jump, forwardAgent }

    /// A field added later is read as empty from a book saved before it.
    public init(from decoder: Decoder) throws {
        let f = try decoder.container(keyedBy: CodingKeys.self)
        id = try f.decode(UUID.self, forKey: .id)
        label = try f.decodeIfPresent(String.self, forKey: .label) ?? ""
        address = try f.decodeIfPresent(String.self, forKey: .address) ?? ""
        user = try f.decodeIfPresent(String.self, forKey: .user) ?? ""
        port = try f.decodeIfPresent(Int.self, forKey: .port) ?? 0
        jump = try f.decodeIfPresent(String.self, forKey: .jump) ?? ""
        forwardAgent = try f.decodeIfPresent(Bool.self, forKey: .forwardAgent) ?? false
    }

    /// Whether it can be connected to: an address, and a port in range.
    public var isComplete: Bool {
        !address.trimmingCharacters(in: .whitespaces).isEmpty && (0...65_535).contains(port)
    }

    /// How the app names it: the user's name for it, else user@address, else "New Host".
    public var title: String {
        let label = label.trimmingCharacters(in: .whitespaces)
        if !label.isEmpty { return label }
        return target.isEmpty ? "New Host" : target
    }

    /// Where it goes, as ssh would be told: [user@]address[:port].
    public var target: String {
        let address = address.trimmingCharacters(in: .whitespaces)
        guard !address.isEmpty else { return "" }
        let user = user.trimmingCharacters(in: .whitespaces)
        var s = user.isEmpty ? address : "\(user)@\(address)"
        if port != 0 && port != 22 { s += ":\(port)" }
        return s
    }
}

/// The hosts, in the order the user added them, and for each host connected to whether its shells are kept there.
public struct HostBook: Codable, Equatable, Sendable {
    public private(set) var hosts: [SavedHost]
    /// Keep shells running on the host (a keeper there), by host as the app connects to it; absent: not asked yet.
    public private(set) var keepShells: [String: Bool]

    public init(hosts: [SavedHost] = [], keepShells: [String: Bool] = [:]) {
        self.hosts = hosts
        self.keepShells = keepShells
    }

    private enum CodingKeys: String, CodingKey { case hosts, keepShells }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hosts = try c.decodeIfPresent([SavedHost].self, forKey: .hosts) ?? []
        keepShells = try c.decodeIfPresent([String: Bool].self, forKey: .keepShells) ?? [:]
    }

    /// Whether to keep shells running on `host` ([user@]host[:port]); nil: the user has not said.
    public func keepsShells(on host: String) -> Bool? { keepShells[host] }

    public mutating func setKeepsShells(_ keep: Bool, on host: String) {
        keepShells[host] = keep
    }

    public subscript(id: UUID) -> SavedHost? {
        hosts.first { $0.id == id }
    }

    /// Adds a host at the end.
    public mutating func add(_ host: SavedHost) {
        hosts.removeAll { $0.id == host.id }
        hosts.append(host)
    }

    /// Changes one host; nothing when there is none with that id.
    public mutating func update(_ id: UUID, _ change: (inout SavedHost) -> Void) {
        guard let index = hosts.firstIndex(where: { $0.id == id }) else { return }
        change(&hosts[index])
    }

    public mutating func remove(_ id: UUID) {
        hosts.removeAll { $0.id == id }
    }
}

/// Keeps the book in a file (mode 0600: it names the user's hosts and accounts).
public struct HostBookStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The book; empty when there is no file or it cannot be read.
    public func load() -> HostBook {
        guard let data = try? Data(contentsOf: url) else { return HostBook() }
        return (try? JSONDecoder().decode(HostBook.self, from: data)) ?? HostBook()
    }

    public func save(_ book: HostBook) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(book).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
