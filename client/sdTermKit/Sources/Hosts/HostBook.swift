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
//  Syncing (§6.7): each host and each choice carries when it was last changed (`modified`), so that of two devices
//  changing one host the later change wins; a change made here stamps it (`add`, `setKeepsShells`), one from another
//  device keeps its own (`receive`). Hosts are in the order they were created (`created`), the same on every device.
//  A book saved before these were kept reads them as the start of 1970, its order kept.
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
    /// When it was added, on whichever device: the book's order.
    public var created: Date
    /// When it was last changed, on whichever device: of two changes, the later wins (§6.7).
    public var modified: Date

    public init(id: UUID = UUID(), label: String = "", address: String = "", user: String = "", port: Int = 0,
                jump: String = "", forwardAgent: Bool = false, created: Date = .now, modified: Date = .now) {
        self.id = id
        self.label = label
        self.address = address
        self.user = user
        self.port = port
        self.jump = jump
        self.forwardAgent = forwardAgent
        self.created = created
        self.modified = modified
    }

    private enum CodingKeys: String, CodingKey { case id, label, address, user, port, jump, forwardAgent, created, modified }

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
        created = try f.decodeIfPresent(Date.self, forKey: .created) ?? Date(timeIntervalSince1970: 0)
        modified = try f.decodeIfPresent(Date.self, forKey: .modified) ?? Date(timeIntervalSince1970: 0)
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

/// The user's choice of keeping shells running on a host, and when it was made.
public struct KeepChoice: Codable, Hashable, Sendable {
    public var keep: Bool
    public var modified: Date

    public init(keep: Bool, modified: Date = .now) {
        self.keep = keep
        self.modified = modified
    }

    private enum CodingKeys: String, CodingKey { case keep, modified }

    /// A book saved before choices were dated kept a bare true or false.
    public init(from decoder: Decoder) throws {
        if let bare = try? decoder.singleValueContainer().decode(Bool.self) {
            keep = bare
            modified = Date(timeIntervalSince1970: 0)
        } else {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            keep = try c.decode(Bool.self, forKey: .keep)
            modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? Date(timeIntervalSince1970: 0)
        }
    }
}

/// The hosts, in the order they were added, and for each host connected to whether its shells are kept there.
public struct HostBook: Codable, Equatable, Sendable {
    public private(set) var hosts: [SavedHost]
    /// Keep shells running on the host (a keeper there), by host as the app connects to it; absent: not asked yet.
    public private(set) var keepShells: [String: KeepChoice]

    public init(hosts: [SavedHost] = [], keepShells: [String: KeepChoice] = [:]) {
        self.hosts = hosts
        self.keepShells = keepShells
    }

    private enum CodingKeys: String, CodingKey { case hosts, keepShells }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hosts = try c.decodeIfPresent([SavedHost].self, forKey: .hosts) ?? []
        keepShells = try c.decodeIfPresent([String: KeepChoice].self, forKey: .keepShells) ?? [:]
    }

    /// Whether to keep shells running on `host` ([user@]host[:port]); nil: the user has not said.
    public func keepsShells(on host: String) -> Bool? { keepShells[host]?.keep }

    /// The user's choice, made now.
    public mutating func setKeepsShells(_ keep: Bool, on host: String) {
        keepShells[host] = KeepChoice(keep: keep)
    }

    /// Another device's choice, as it was made there; nil: it was taken back there.
    public mutating func receiveKeepsShells(_ choice: KeepChoice?, on host: String) {
        keepShells[host] = choice
    }

    public subscript(id: UUID) -> SavedHost? {
        hosts.first { $0.id == id }
    }

    /// Adds a host, or puts a changed one in its place, changed now.
    public mutating func add(_ host: SavedHost) {
        var host = host
        host.modified = .now
        receive(host)
    }

    /// Adds or changes a host as another device did, keeping its dates: a new one goes after every host created
    /// before it.
    public mutating func receive(_ host: SavedHost) {
        if let index = hosts.firstIndex(where: { $0.id == host.id }) {
            hosts[index] = host
            return
        }
        let index = hosts.lastIndex { $0.created <= host.created }.map { $0 + 1 } ?? 0
        hosts.insert(host, at: index)
    }

    /// Changes one host, now; nothing when there is none with that id.
    public mutating func update(_ id: UUID, _ change: (inout SavedHost) -> Void) {
        guard let index = hosts.firstIndex(where: { $0.id == id }) else { return }
        change(&hosts[index])
        hosts[index].modified = .now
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
