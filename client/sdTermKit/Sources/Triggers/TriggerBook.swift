//
//  @file        TriggerBook.swift
//  @description The user's triggers (Docs/design/04-APP.md §3, design ROUND3.md §9.2): patterns looked for in each line
//               a shell prints — "CUDA out of memory", a Python traceback — whose text is highlighted and which can
//               notify, synced through iCloud (06-SYNC.md §1) one record each; with sdterm's four out of the box.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  sdterm's triggers (SiliconDesk host/internal/apps/terminal/triggers.go) were a TOML file with name, pattern,
//  highlight and notify, and four defaults while there was none; these keep those fields and are edited in the app.
//  Patterns are RE2 (Go's regexp, which the session matches with): the app checks one with the core before keeping it,
//  since a pattern RE2 cannot read fails every terminal it is given to.
//
//  The defaults are records like any other, under fixed ids ("default-cuda") and dated the start of 1970: every
//  device makes the same ones, so they never come twice, and any change made to one on any device is later and wins.
//  They can be changed and turned off (neither highlight nor notify), not removed: a removed default would come back
//  with the next new device.
//

import Foundation

public struct Trigger: Codable, Hashable, Identifiable, Sendable {
    /// A UUID's text for the user's; "default-…" for the four defaults.
    public let id: String
    public var name: String
    /// RE2, matched against each line's text.
    public var pattern: String
    /// The text it matches is drawn highlighted.
    public var highlight: Bool
    /// A line it matches is told as a program's notification is.
    public var notify: Bool
    public var created: Date
    public var modified: Date

    public init(id: String = UUID().uuidString, name: String = "", pattern: String = "", highlight: Bool = true,
                notify: Bool = true, created: Date = .now, modified: Date = .now) {
        self.id = id
        self.name = name
        self.pattern = pattern
        self.highlight = highlight
        self.notify = notify
        self.created = created
        self.modified = modified
    }

    /// One of the four out of the box: changed and turned off, never removed.
    public var isDefault: Bool { id.hasPrefix("default-") }

    /// Whether it does anything.
    public var isOn: Bool { highlight || notify }

    /// The name shown: the user's, else the pattern.
    public var title: String {
        let name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? pattern : name
    }

    /// sdterm's defaults: what goes wrong in a long run on a box.
    public static let defaults: [Trigger] = [
        ("default-cuda", "CUDA out of memory", #"CUDA out of memory|torch\.OutOfMemoryError|CUDA error: out of memory"#),
        ("default-traceback", "Python traceback", #"^Traceback \(most recent call last\):"#),
        ("default-killed", "Killed", #"^Killed$|Out of memory: Killed process"#),
        ("default-segfault", "Segmentation fault", #"Segmentation fault|core dumped"#),
    ].enumerated().map { index, item in
        // Made a second apart, in sdterm's order: the book lists by when each was made.
        Trigger(id: item.0, name: item.1, pattern: item.2, created: Date(timeIntervalSince1970: TimeInterval(index)),
                modified: unchanged)
    }

    /// The start of 1970: the date of a default no one changed.
    public static let unchanged = Date(timeIntervalSince1970: 0)
}

/// The triggers, in the order they were made (the defaults first).
public struct TriggerBook: Codable, Equatable, Sendable {
    public private(set) var triggers: [Trigger]

    /// A new book holds the defaults.
    public init(triggers: [Trigger] = Trigger.defaults) {
        self.triggers = Self.sorted(triggers)
    }

    private enum CodingKeys: String, CodingKey { case triggers }

    /// A book read from a file gets any default it lacks (one made before it existed).
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var triggers = try c.decodeIfPresent([Trigger].self, forKey: .triggers) ?? []
        for missing in Trigger.defaults where !triggers.contains(where: { $0.id == missing.id }) { triggers.append(missing) }
        self.triggers = Self.sorted(triggers)
    }

    private static func sorted(_ triggers: [Trigger]) -> [Trigger] {
        triggers.sorted { ($0.created, $0.id) < ($1.created, $1.id) }
    }

    public subscript(id: String) -> Trigger? {
        triggers.first { $0.id == id }
    }

    /// The triggers that do something, for the terminals.
    public var active: [Trigger] { triggers.filter(\.isOn) }

    /// Adds a trigger, or puts a changed one in its place; changed now.
    public mutating func add(_ trigger: Trigger) {
        var trigger = trigger
        trigger.modified = .now
        receive(trigger)
    }

    /// Adds or changes a trigger as another device did, keeping its dates.
    public mutating func receive(_ trigger: Trigger) {
        triggers.removeAll { $0.id == trigger.id }
        triggers = Self.sorted(triggers + [trigger])
    }

    /// Removes one of the user's triggers; a default is turned off instead (see the header).
    public mutating func remove(_ id: String) {
        guard var trigger = self[id] else { return }
        if trigger.isDefault {
            trigger.highlight = false
            trigger.notify = false
            add(trigger)
        } else {
            triggers.removeAll { $0.id == id }
        }
    }

    /// Another device removed a trigger; a default stays (another device never removes one).
    public mutating func receiveRemoval(_ id: String) {
        guard self[id]?.isDefault == false else { return }
        triggers.removeAll { $0.id == id }
    }
}

/// Keeps the triggers in a file (mode 0600).
public struct TriggerBookStore: Sendable {
    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// The book; the defaults when there is no file or it cannot be read.
    public func load() -> TriggerBook {
        guard let data = try? Data(contentsOf: url) else { return TriggerBook() }
        return (try? JSONDecoder().decode(TriggerBook.self, from: data)) ?? TriggerBook()
    }

    public func save(_ book: TriggerBook) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(book).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
