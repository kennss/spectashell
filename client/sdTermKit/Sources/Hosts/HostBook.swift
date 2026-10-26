//
//  @file        HostBook.swift
//  @description The hosts the app keeps (Docs/DESIGN.md §5.2, §6.7): each one's address, account, port, the hosts to
//               go through and whether the agent goes with it, under a name the user gave it — the only host book on
//               the iPad and iPhone, and on the Mac beside ~/.ssh/config, which SDCore reads.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-21
//  @lastUpdated 2026-10-26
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
//  Saved port forwards (DESIGN.md §5.7) belong to a host and sync with it: a host's port opened on a device, by its
//  number there and the one wanted here, started with the host's first connection when the user says so. A host
//  removed takes its forwards with it. The file manager's favourite folders (DESIGN.md §5.6) do the same: a folder of
//  a host, by its path there, in the order they were added.
//
//  Clouds (DESIGN.md §6.8, CloudInventory.swift): an inventory of a provider's machines, synced like a group, whose
//  machines are hosts of the book with ids made from the inventory's and the machine's (`cloud` on each).
//
//  Kinds, colours and groups (round 3 of the design, DESIGN.md §6): a host's kind gives its tile's icon and default
//  hue; left automatic, it follows what the host was last seen to be (set after a connection): its platform beyond its
//  system — a NAS, a router, a container, a Raspberry Pi, a GPU server, a cloud machine (`platform`, SDCore's probe) —
//  else its system (`system`, `uname -s`); its operating system (`os`: "ubuntu", "synology", "macos"…) gives its
//  logo. Hosts not in the book, ~/.ssh/config's, are remembered as seen on this
//  device (`seen`, by the host as the app connects to it), never synced. A kind this build does not know, written by a
//  later one, reads as automatic. A
//  colour is a hue or gray; none: the kind's. A group names hosts together, with a colour and a host to go through,
//  which its hosts use when their own Through is empty (`jump(for:)`).
//

import Foundation

/// What a host is, for its tile's icon and default colour.
public enum HostKind: String, Codable, CaseIterable, Sendable {
    case linux, macOS, gpu, nas, router, container, raspberryPi, database, cloud, windows, other

    public var name: String {
        switch self {
        case .linux: "Linux"
        case .macOS: "macOS"
        case .gpu: "GPU Server"
        case .nas: "NAS"
        case .router: "Router"
        case .container: "Container"
        case .raspberryPi: "Raspberry Pi"
        case .database: "Database"
        case .cloud: "Cloud"
        case .windows: "Windows"
        case .other: "Other"
        }
    }

    /// The kind's own colour, chosen with its icon (scripts/make-host-icons.py, 2026-10-25): no two kinds share one,
    /// each at least 36° from the tint's green (160, the keeper badge and the running dot) and clear of the amber of a
    /// waiting shell (75) and the brand's yellow; Linux, NAS and Database, the likeliest to be confused, 46° apart.
    public var colour: TileColour {
        switch self {
        case .linux: .hue(242)
        case .macOS: .gray
        case .gpu: .hue(30)
        case .nas: .hue(288)
        case .router: .hue(56)
        case .container: .hue(196)
        case .raspberryPi: .hue(0)
        case .database: .hue(334)
        case .cloud: .hue(219)
        case .windows: .hue(265)
        case .other: .hue(311)
        }
    }

    /// The kind a host's system names (`uname -s`), when it names one.
    public init?(system: String) {
        switch system {
        case "Linux": self = .linux
        case "Darwin": self = .macOS
        default: return nil
        }
    }

    /// The kind a host was seen to be: its platform (SDCore's probe: "nas", "router", "container", "raspberryPi",
    /// "gpu", "cloud"), else its system; nil when neither names one.
    public init?(system: String, platform: String) {
        if let kind = HostKind(rawValue: platform), Self.platforms.contains(kind) {
            self = kind
        } else if let kind = HostKind(system: system) {
            self = kind
        } else {
            return nil
        }
    }

    /// The kinds SDCore's probe recognises beyond a system.
    static let platforms: Set<HostKind> = [.nas, .router, .container, .raspberryPi, .gpu, .cloud]
}

/// What a host was seen to be on connecting to it (`uname -s` and SDCore's platform probe).
public struct SeenSystem: Codable, Hashable, Sendable {
    public var system: String
    public var platform: String
    /// Its operating system ("ubuntu", "synology", "macos"…); empty: the probe did not run.
    public var os: String
    /// The machine it is, the same by any address (a digest of its machine id, SDCore's); empty: not read.
    public var machine: String

    public init(system: String, platform: String, os: String = "", machine: String = "") {
        self.system = system
        self.platform = platform
        self.os = os
        self.machine = machine
    }

    private enum CodingKeys: String, CodingKey { case system, platform, os, machine }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        system = try c.decodeIfPresent(String.self, forKey: .system) ?? ""
        platform = try c.decodeIfPresent(String.self, forKey: .platform) ?? ""
        os = try c.decodeIfPresent(String.self, forKey: .os) ?? ""
        machine = try c.decodeIfPresent(String.self, forKey: .machine) ?? ""
    }

    public var kind: HostKind? { HostKind(system: system, platform: platform) }
}

/// A tile's colour: a hue (0–359, drawn with the design's oklch formula) or gray.
public enum TileColour: Codable, Hashable, Sendable {
    case hue(Int)
    case gray

    /// The swatches offered (round 3 §2.1).
    public static let swatches: [TileColour] = [.hue(160), .hue(250), .hue(300), .hue(30), .hue(75), .hue(200), .hue(340), .gray]

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if let hue = try? c.decode(Int.self) { self = .hue(hue) } else { self = .gray }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .hue(let hue): try c.encode(hue)
        case .gray: try c.encode("gray")
        }
    }
}

/// Hosts named together, with a colour and a host to go through (round 3 §2.4).
public struct HostGroup: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var colour: TileColour
    /// Hosts to go through for the group's hosts whose own Through is empty; empty: none.
    public var jump: String
    public var created: Date
    public var modified: Date

    public init(id: UUID = UUID(), name: String, colour: TileColour = .hue(160), jump: String = "",
                created: Date = .now, modified: Date = .now) {
        self.id = id
        self.name = name
        self.colour = colour
        self.jump = jump
        self.created = created
        self.modified = modified
    }
}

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
    /// The kind the user chose; nil: automatic, from `system`.
    public var kind: HostKind?
    /// The host's system as last seen (`uname -s`: "Linux", "Darwin"); empty: not connected yet.
    public var system: String
    /// What it was last seen to be beyond its system (SDCore's probe: "nas", "gpu"…); empty: nothing more.
    public var platform: String
    /// Its operating system as last seen ("ubuntu", "synology", "macos"…), for its logo; empty: not known.
    public var os: String
    /// The machine it was last seen to be (SeenSystem.machine), so the same machine by another address — its
    /// Tailscale address — is this host; empty: not known.
    public var machine: String
    /// The tile's colour the user chose; nil: the kind's.
    public var colour: TileColour?
    /// The group it is in; nil: none.
    public var groupID: UUID?
    /// The cloud machine it is (DESIGN.md §6.8); nil: a host the user added.
    public var cloud: CloudOrigin?

    public init(id: UUID = UUID(), label: String = "", address: String = "", user: String = "", port: Int = 0,
                jump: String = "", forwardAgent: Bool = false, created: Date = .now, modified: Date = .now,
                kind: HostKind? = nil, system: String = "", platform: String = "", os: String = "", machine: String = "",
                colour: TileColour? = nil, groupID: UUID? = nil, cloud: CloudOrigin? = nil) {
        self.id = id
        self.label = label
        self.address = address
        self.user = user
        self.port = port
        self.jump = jump
        self.forwardAgent = forwardAgent
        self.created = created
        self.modified = modified
        self.kind = kind
        self.system = system
        self.platform = platform
        self.os = os
        self.machine = machine
        self.colour = colour
        self.groupID = groupID
        self.cloud = cloud
    }

    private enum CodingKeys: String, CodingKey {
        case id, label, address, user, port, jump, forwardAgent, created, modified, kind, system, platform, os, machine, colour
        case groupID, cloud
    }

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
        kind = try f.decodeIfPresent(String.self, forKey: .kind).flatMap(HostKind.init(rawValue:))
        system = try f.decodeIfPresent(String.self, forKey: .system) ?? ""
        platform = try f.decodeIfPresent(String.self, forKey: .platform) ?? ""
        os = try f.decodeIfPresent(String.self, forKey: .os) ?? ""
        machine = try f.decodeIfPresent(String.self, forKey: .machine) ?? ""
        colour = try f.decodeIfPresent(TileColour.self, forKey: .colour)
        groupID = try f.decodeIfPresent(UUID.self, forKey: .groupID)
        cloud = try f.decodeIfPresent(CloudOrigin.self, forKey: .cloud)
    }

    /// The kind shown: the user's, else what it was seen to be, else Other.
    public var shownKind: HostKind {
        kind ?? HostKind(system: system, platform: platform) ?? .other
    }

    /// The tile's colour: the user's, else the kind's.
    public var shownColour: TileColour {
        colour ?? shownKind.colour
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

/// A port of one of the app's hosts, kept to be opened on a device (Port Forwarding, DESIGN.md §5.7).
public struct SavedForward: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var hostID: UUID
    public var remotePort: Int
    /// The port wanted here; 0: the remote one's number (or the next free one).
    public var localPort: Int
    /// What listens there, as the user knows it ("ComfyUI"); empty: not named.
    public var label: String
    /// Opened with the host's first connection on each device.
    public var startsWithConnection: Bool
    public var created: Date
    public var modified: Date

    public init(id: UUID = UUID(), hostID: UUID, remotePort: Int, localPort: Int = 0, label: String = "",
                startsWithConnection: Bool = true, created: Date = .now, modified: Date = .now) {
        self.id = id
        self.hostID = hostID
        self.remotePort = remotePort
        self.localPort = localPort
        self.label = label
        self.startsWithConnection = startsWithConnection
        self.created = created
        self.modified = modified
    }

    /// The port opened here: the one wanted, else the remote one's number.
    public var wantedHere: Int { localPort == 0 ? remotePort : localPort }

    /// Ports are 1 to 65535; a local port of 0 is "the same".
    public var isComplete: Bool { (1...65_535).contains(remotePort) && (0...65_535).contains(localPort) }
}

/// A favourite folder of a host, in the file manager's sidebar.
public struct SavedFavourite: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var hostID: UUID
    /// Its absolute path on the host.
    public var path: String
    public var created: Date
    public var modified: Date

    public init(id: UUID = UUID(), hostID: UUID, path: String, created: Date = .now, modified: Date = .now) {
        self.id = id
        self.hostID = hostID
        self.path = path
        self.created = created
        self.modified = modified
    }

    /// The name shown: the folder's own.
    public var name: String {
        let last = path.split(separator: "/").last.map(String.init) ?? ""
        return last.isEmpty ? "/" : last
    }
}

/// One of the user's devices' listing key (DESIGN.md §5.3), as an authorized_keys line: synced, so a device logging in to
/// a host puts every device's on it, and a shell started on the Mac is listed on the iPad (Kennt, 2026-10-25). A public
/// key, restricted on the host to listing the keepers: nothing secret leaves the device.
public struct DeviceListingKey: Codable, Hashable, Identifiable, Sendable {
    /// The device's own id (TerminalSession.deviceID).
    public let deviceID: String
    /// Its name, for the user reading authorized_keys or the book.
    public var deviceName: String
    /// "ecdsa-sha2-nistp256 AAAA… SpectaShell listing on iPad-Pro-11-inch-(M5)".
    public var key: String
    public var modified: Date

    public var id: String { deviceID }

    public init(deviceID: String, deviceName: String, key: String, modified: Date = .now) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.key = key
        self.modified = modified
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
    public internal(set) var hosts: [SavedHost]
    /// Keep shells running on the host (a keeper there), by host as the app connects to it; absent: not asked yet.
    public private(set) var keepShells: [String: KeepChoice]
    /// The groups, in the order they were created.
    public private(set) var groups: [HostGroup]
    /// The saved port forwards, in the order they were created.
    public private(set) var forwards: [SavedForward]
    /// The file manager's favourite folders, in the order they were added.
    public private(set) var favourites: [SavedFavourite]
    /// What hosts not in the book were seen to be, by host as the app connects to it; this device's only.
    public private(set) var seen: [String: SeenSystem]
    /// The listing keys of the user's devices, this one's among them, by device.
    public private(set) var listingKeys: [DeviceListingKey]
    /// The clouds whose machines are hosts here (CloudInventory.swift), in the order they were added.
    public internal(set) var clouds: [CloudInventory]
    /// The groups shared with a team, by group (Teams.swift); this device's knowledge, never synced as a record.
    public internal(set) var teams: [UUID: GroupTeam]

    public init(hosts: [SavedHost] = [], keepShells: [String: KeepChoice] = [:], groups: [HostGroup] = [],
                forwards: [SavedForward] = [], favourites: [SavedFavourite] = [], seen: [String: SeenSystem] = [:],
                listingKeys: [DeviceListingKey] = [], clouds: [CloudInventory] = [], teams: [UUID: GroupTeam] = [:]) {
        self.hosts = hosts
        self.keepShells = keepShells
        self.groups = groups
        self.forwards = forwards
        self.favourites = favourites
        self.seen = seen
        self.listingKeys = listingKeys
        self.clouds = clouds
        self.teams = teams
    }

    private enum CodingKeys: String, CodingKey {
        case hosts, keepShells, groups, forwards, favourites, seen, listingKeys, clouds, teams
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        hosts = try c.decodeIfPresent([SavedHost].self, forKey: .hosts) ?? []
        keepShells = try c.decodeIfPresent([String: KeepChoice].self, forKey: .keepShells) ?? [:]
        groups = try c.decodeIfPresent([HostGroup].self, forKey: .groups) ?? []
        forwards = try c.decodeIfPresent([SavedForward].self, forKey: .forwards) ?? []
        favourites = try c.decodeIfPresent([SavedFavourite].self, forKey: .favourites) ?? []
        seen = try c.decodeIfPresent([String: SeenSystem].self, forKey: .seen) ?? [:]
        listingKeys = try c.decodeIfPresent([DeviceListingKey].self, forKey: .listingKeys) ?? []
        clouds = try c.decodeIfPresent([CloudInventory].self, forKey: .clouds) ?? []
        teams = try c.decodeIfPresent([UUID: GroupTeam].self, forKey: .teams) ?? [:]
    }

    // MARK: Listing keys

    /// This device's listing key, changed now when it differs from the one kept; whether it changed.
    @discardableResult
    public mutating func setListingKey(deviceID: String, deviceName: String, key: String) -> Bool {
        if let kept = listingKeys.first(where: { $0.deviceID == deviceID }), kept.key == key, kept.deviceName == deviceName {
            return false
        }
        receive(DeviceListingKey(deviceID: deviceID, deviceName: deviceName, key: key))
        return true
    }

    /// Another device's listing key, as synced: the later of two wins.
    public mutating func receive(_ listingKey: DeviceListingKey) {
        if let kept = listingKeys.first(where: { $0.deviceID == listingKey.deviceID }), kept.modified > listingKey.modified {
            return
        }
        listingKeys.removeAll { $0.deviceID == listingKey.deviceID }
        listingKeys.append(listingKey)
        listingKeys.sort { $0.deviceID < $1.deviceID }
    }

    public mutating func removeListingKey(_ deviceID: String) {
        listingKeys.removeAll { $0.deviceID == deviceID }
    }

    // MARK: Forwards

    /// A host's saved forwards.
    public func forwards(of host: UUID) -> [SavedForward] {
        forwards.filter { $0.hostID == host }
    }

    /// Adds a forward, or puts a changed one in its place, changed now.
    public mutating func add(_ forward: SavedForward) {
        var forward = forward
        forward.modified = .now
        receive(forward)
    }

    /// Adds or changes a forward as another device did, keeping its dates.
    public mutating func receive(_ forward: SavedForward) {
        forwards.removeAll { $0.id == forward.id }
        let index = forwards.lastIndex { $0.created <= forward.created }.map { $0 + 1 } ?? 0
        forwards.insert(forward, at: index)
    }

    public mutating func removeForward(_ id: UUID) {
        forwards.removeAll { $0.id == id }
    }

    // MARK: Favourites

    /// A host's favourite folders.
    public func favourites(of host: UUID) -> [SavedFavourite] {
        favourites.filter { $0.hostID == host }
    }

    /// Adds a favourite, or puts a changed one in its place, changed now; a folder already a favourite of its host is
    /// not added twice.
    public mutating func add(_ favourite: SavedFavourite) {
        guard !favourites.contains(where: { $0.id != favourite.id && $0.hostID == favourite.hostID && $0.path == favourite.path })
        else { return }
        var favourite = favourite
        favourite.modified = .now
        receive(favourite)
    }

    /// Adds or changes a favourite as another device did, keeping its dates.
    public mutating func receive(_ favourite: SavedFavourite) {
        favourites.removeAll { $0.id == favourite.id }
        let index = favourites.lastIndex { $0.created <= favourite.created }.map { $0 + 1 } ?? 0
        favourites.insert(favourite, at: index)
    }

    public mutating func removeFavourite(_ id: UUID) {
        favourites.removeAll { $0.id == id }
    }

    /// The hosts to go through for `host`: its own, else its group's.
    public func jump(for host: SavedHost) -> String {
        let own = host.jump.trimmingCharacters(in: .whitespaces)
        guard own.isEmpty, let id = host.groupID, let group = group(id) else { return own }
        return group.jump.trimmingCharacters(in: .whitespaces)
    }

    public func group(_ id: UUID) -> HostGroup? {
        groups.first { $0.id == id }
    }

    /// The hosts in a group, in the book's order.
    public func hosts(in group: UUID) -> [SavedHost] {
        hosts.filter { $0.groupID == group }
    }

    /// Adds a group, or puts a changed one in its place, changed now.
    public mutating func add(_ group: HostGroup) {
        var group = group
        group.modified = .now
        receive(group)
    }

    /// Adds or changes a group as another device did, keeping its dates.
    public mutating func receive(_ group: HostGroup) {
        if let index = groups.firstIndex(where: { $0.id == group.id }) {
            groups[index] = group
            return
        }
        let index = groups.lastIndex { $0.created <= group.created }.map { $0 + 1 } ?? 0
        groups.insert(group, at: index)
    }

    /// Removes a group; its hosts stay, without a group (changed now, so the change syncs).
    public mutating func removeGroup(_ id: UUID) {
        groups.removeAll { $0.id == id }
        for index in hosts.indices where hosts[index].groupID == id {
            hosts[index].groupID = nil
            hosts[index].modified = .now
        }
    }

    /// A group removed on another device: forgotten here; its hosts come with their own changes.
    public mutating func receiveGroupRemoval(_ id: UUID) {
        groups.removeAll { $0.id == id }
    }

    /// Records the system a host runs, seen on connecting; nothing when unchanged.
    /// What it was seen to be stands for all of it only when the probe ran (`os` read): a probe that did not run says
    /// nothing of the platform, and a NAS stays a NAS.
    public mutating func noteSystem(_ seen: SeenSystem, of id: UUID) {
        guard let index = hosts.firstIndex(where: { $0.id == id }), !seen.system.isEmpty else { return }
        var host = hosts[index]
        host.system = seen.system
        if !seen.os.isEmpty {
            host.platform = seen.platform
            host.os = seen.os
        }
        if !seen.machine.isEmpty { host.machine = seen.machine }
        guard host.system != hosts[index].system || host.platform != hosts[index].platform || host.os != hosts[index].os
            || host.machine != hosts[index].machine
        else { return }
        host.modified = .now
        hosts[index] = host
    }

    /// What a host not in the book (`host`, [user@]host[:port]) was seen to be; whether it changed.
    @discardableResult
    public mutating func noteSeen(_ system: SeenSystem, of host: String) -> Bool {
        guard !system.system.isEmpty else { return false }
        var now = system
        if system.os.isEmpty, let before = seen[host] {
            now.platform = before.platform
            now.os = before.os
        }
        if system.machine.isEmpty, let before = seen[host] { now.machine = before.machine }
        guard seen[host] != now else { return false }
        seen[host] = now
        return true
    }

    /// Whether to keep shells running on `host` ([user@]host[:port]); nil: the user has not said.
    public func keepsShells(on host: String) -> Bool? { keepShells[host]?.keep }

    /// The user's choice, made now.
    public mutating func setKeepsShells(_ keep: Bool, on host: String) {
        keepShells[host] = KeepChoice(keep: keep)
    }

    /// Takes the user's choice back: the host is asked about again at its next connection.
    public mutating func forgetKeepsShells(on host: String) {
        keepShells[host] = nil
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

    /// Removes a host, and its forwards and favourites with it.
    public mutating func remove(_ id: UUID) {
        hosts.removeAll { $0.id == id }
        forwards.removeAll { $0.hostID == id }
        favourites.removeAll { $0.hostID == id }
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
