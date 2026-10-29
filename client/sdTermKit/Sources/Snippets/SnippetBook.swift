//
//  @file        SnippetBook.swift
//  @description The user's snippets (Docs/design/04-APP.md §3, design ROUND3.md §3): saved commands, each with a name,
//               its text, whether Run presses Return after it, the hosts it shows on and a group — sent to a pane as
//               one paste, from the library, the terminal's side panel or the key row. They sync through iCloud, one
//               record each (06-SYNC.md §1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  sdterm's snippets (SiliconDesk host/internal/apps/terminal/snippets.go) were a TOML file with name, text, enter and
//  hosts; these keep those fields and are edited in the app, since an iPhone has no file to open (04-APP.md §3).
//
//  A snippet's hosts name the app's hosts by id, so renaming a host keeps its snippets; a host from ~/.ssh/config,
//  which has no id, is named by its alias. No hosts: every host.
//
//  The library's order is the user's, by dragging: each snippet has an `order`, and one moved between two takes a
//  number between theirs, so a move changes one record and two devices moving different snippets do not collide.
//  Groups are names only; the library shows one section per group, in the order of its first snippet, and the
//  snippets with no group last.
//

import Foundation

/// A host a snippet shows on.
public enum SnippetHost: Hashable, Sendable, Codable {
    /// One of the app's hosts, by its id.
    case saved(UUID)
    /// A host with no id (one of ~/.ssh/config's), by its name.
    case named(String)

    /// As a record or file writes it: "id:<uuid>" or "name:<name>".
    public var field: String {
        switch self {
        case .saved(let id): "id:" + id.uuidString
        case .named(let name): "name:" + name
        }
    }

    public init?(field: String) {
        if field.hasPrefix("id:"), let id = UUID(uuidString: String(field.dropFirst(3))) {
            self = .saved(id)
        } else if field.hasPrefix("name:"), field.count > 5 {
            self = .named(String(field.dropFirst(5)))
        } else {
            return nil
        }
    }

    public init(from decoder: Decoder) throws {
        let field = try decoder.singleValueContainer().decode(String.self)
        guard let host = SnippetHost(field: field) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "host \(field)"))
        }
        self = host
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(field)
    }
}

/// A saved command.
public struct Snippet: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    /// Sent as one paste; may hold several lines.
    public var text: String
    /// Run sends the text and Return; Paste sends only the text. Off: both send only the text.
    public var pressReturn: Bool
    /// The hosts it shows on; empty: every host.
    public var hosts: [SnippetHost]
    /// Its group's name; empty: none.
    public var group: String
    /// Its place in the library: smaller first.
    public var order: Double
    /// When it was added and last changed, on whichever device: of two changes, the later wins (06-SYNC.md §1).
    public var created: Date
    public var modified: Date

    public init(id: UUID = UUID(), name: String = "", text: String = "", pressReturn: Bool = true,
                hosts: [SnippetHost] = [], group: String = "", order: Double = 0, created: Date = .now,
                modified: Date = .now) {
        self.id = id
        self.name = name
        self.text = text
        self.pressReturn = pressReturn
        self.hosts = hosts
        self.group = group
        self.order = order
        self.created = created
        self.modified = modified
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, text, pressReturn, hosts, group, order, created, modified
    }

    /// A field added later is read as empty from a book saved before it; a host this build cannot read is dropped.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        pressReturn = try c.decodeIfPresent(Bool.self, forKey: .pressReturn) ?? true
        hosts = (try c.decodeIfPresent([String].self, forKey: .hosts) ?? []).compactMap(SnippetHost.init(field:))
        group = try c.decodeIfPresent(String.self, forKey: .group) ?? ""
        order = try c.decodeIfPresent(Double.self, forKey: .order) ?? 0
        created = try c.decodeIfPresent(Date.self, forKey: .created) ?? Date(timeIntervalSince1970: 0)
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? Date(timeIntervalSince1970: 0)
    }

    /// The name shown: the user's, else the text's first line.
    public var title: String {
        let name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? firstLine : name
    }

    /// What a list shows under its title: the text's first line, or, when the first line is the title (the snippet has
    /// no name), its group only.
    public var subtitle: String {
        name.trimmingCharacters(in: .whitespaces).isEmpty ? "" : firstLine
    }

    /// The text's first line that is not blank.
    public var firstLine: String {
        text.split(separator: "\n", omittingEmptySubsequences: true)
            .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
    }

    /// Whether it can be saved: some text to send.
    public var isComplete: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Whether it shows in a pane on `host` (one of the app's hosts, or nil) named `name`; a pane on this Mac has
    /// neither, and shows the snippets for every host.
    public func shows(on host: UUID?, named name: String) -> Bool {
        guard !hosts.isEmpty else { return true }
        return hosts.contains { place in
            switch place {
            case .saved(let id): id == host
            case .named(let named): !name.isEmpty && named == name
            }
        }
    }
}

/// The snippets, in the library's order.
public struct SnippetBook: Codable, Equatable, Sendable {
    public private(set) var snippets: [Snippet]

    public init(snippets: [Snippet] = []) {
        self.snippets = Self.sorted(snippets)
    }

    private enum CodingKeys: String, CodingKey { case snippets }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        snippets = Self.sorted(try c.decodeIfPresent([Snippet].self, forKey: .snippets) ?? [])
    }

    private static func sorted(_ snippets: [Snippet]) -> [Snippet] {
        snippets.sorted { ($0.order, $0.created, $0.id.uuidString) < ($1.order, $1.created, $1.id.uuidString) }
    }

    public subscript(id: UUID) -> Snippet? {
        snippets.first { $0.id == id }
    }

    /// The groups' names, in the order of their first snippets; the snippets with no group are not one.
    public var groups: [String] {
        var seen: Set<String> = []
        return snippets.compactMap { snippet in
            guard !snippet.group.isEmpty, seen.insert(snippet.group).inserted else { return nil }
            return snippet.group
        }
    }

    /// The library's sections: each group with its snippets, then those with no group (named "").
    public var sections: [(group: String, snippets: [Snippet])] {
        var out = groups.map { group in (group: group, snippets: snippets.filter { $0.group == group }) }
        let loose = snippets.filter { $0.group.isEmpty }
        if !loose.isEmpty { out.append((group: "", snippets: loose)) }
        return out
    }

    /// The snippets shown in a pane on `host` named `name` (Snippet.shows), in the library's order.
    public func shown(on host: UUID?, named name: String) -> [Snippet] {
        snippets.filter { $0.shows(on: host, named: name) }
    }

    /// Adds a snippet at the end of the library, or puts a changed one in its place; changed now.
    public mutating func add(_ snippet: Snippet) {
        var snippet = snippet
        snippet.modified = .now
        if self[snippet.id] == nil { snippet.order = (snippets.map(\.order).max() ?? 0) + 1 }
        receive(snippet)
    }

    /// Adds or changes a snippet as another device did, keeping its dates and order.
    public mutating func receive(_ snippet: Snippet) {
        snippets.removeAll { $0.id == snippet.id }
        snippets = Self.sorted(snippets + [snippet])
    }

    public mutating func remove(_ id: UUID) {
        snippets.removeAll { $0.id == id }
    }

    /// Moves snippet `id` to just before `before` (nil: the end) and into `group` — the section it was dropped in;
    /// changed now. It takes an order between its new neighbours' — when they are too close for one between, every
    /// snippet is numbered again (and so changed).
    public mutating func move(_ id: UUID, before: UUID?, group: String) {
        guard var moving = self[id], before != id else { return }
        var rest = snippets.filter { $0.id != id }
        let index = before.flatMap { b in rest.firstIndex { $0.id == b } } ?? rest.count
        moving.group = group
        let low = index > 0 ? rest[index - 1].order : (rest.first?.order ?? 1) - 1
        let high = index < rest.count ? rest[index].order : low + 2
        let middle = (low + high) / 2
        if middle > low && middle < high {
            moving.order = middle
            moving.modified = .now
            receive(moving)
            return
        }
        rest.insert(moving, at: index)
        let now = Date.now
        for i in rest.indices {
            rest[i].order = Double(i + 1)
            rest[i].modified = now
        }
        snippets = rest
    }

    /// Takes a host out of every snippet that names it (the host was removed); changed now.
    public mutating func forgetHost(_ host: SnippetHost) {
        for i in snippets.indices where snippets[i].hosts.contains(host) {
            snippets[i].hosts.removeAll { $0 == host }
            snippets[i].modified = .now
        }
    }
}

/// Keeps the snippets in a file (mode 0600: a command line can hold a secret).
public struct SnippetBookStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The book; empty when there is no file or it cannot be read.
    public func load() -> SnippetBook {
        guard let data = try? Data(contentsOf: url) else { return SnippetBook() }
        return (try? JSONDecoder().decode(SnippetBook.self, from: data)) ?? SnippetBook()
    }

    public func save(_ book: SnippetBook) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(book).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
