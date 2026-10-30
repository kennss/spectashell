//
//  @file        FilesModel.swift
//  @description The file manager's state for one window (Docs/design/03-FILES.md §2, design README §5, after
//               SiliconDesk's sdfile): the host it shows, its places and the folder there, its items sorted and
//               filtered or found below it, the folders gone back and forward through, what is selected, the change
//               running with its Stop and its question about a name taken, the files on their way, and the changes it
//               asks the core for — new folders, renames, copies, moves and drops, Move to Trash, Put Back, Delete
//               Immediately, Empty Trash, permissions, Compress and Extract, each undoable through the app's
//               FileHistory — with copy, cut and paste through the device's clipboard.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  The work is the core's (core/internal/files): the folder is read over SFTP, the changes are done on the host. A
//  folder shown is asked again every `pollEvery` while its view is on screen, and listed again only when it changed
//  (ListFolder.unless_modified) — what other programs add to it, ComfyUI's outputs, appears by itself, as in sdfile.
//  Asking again also keeps the connection from closing (the pool's linger).
//
//  Sorting and filtering are the device's: a folder comes whole, and the view sorts what it has. Folders come before
//  files, as the Finder and sdfile sort them. A search of subfolders is the core's, its results coming as they are
//  found; a search of the folder only filters what is shown.
//
//  A name taken where items go asks the user (Replace, Keep Both, Skip, Stop, for the rest too) for copies, moves,
//  drops, pastes and Put Back; a duplicate never asks, being "name 2". A replaced item goes to the Trash first, so the
//  change can be undone (sdfile.md §2).
//
//  Copy and paste follow sdfile (sdfile.md §2 "Copy and paste"): Copy puts the items on the device's clipboard as
//  files fetched when pasted where files go, as this app's items, and as their paths; Paste takes this app's items of
//  this host (moved when they were cut, once), else this app's items of another place (copied here), else files from
//  elsewhere (uploaded), else host paths in the text (a path copied in a terminal).
//
//  A place is a host or this device (DeviceFiles, Docs/design/03-FILES.md §2.1). Items of another place — dragged from
//  the other pane, or pasted — are copied here by the core, read there and written here as they come, never moved; the
//  status line says how far, and an undo takes the copies to this place's Trash. Every place a pane opened is
//  remembered by its key (`destination(of:)`), so an item names its place by its key alone, as it always has.
//

import Foundation
import Hosts
import Observation
import SDCoreBridge
import UniformTypeIdentifiers

/// How far a copy from another place is: the bytes copied of those counted, and the item on its way.
struct FileProgress: Equatable {
    let done: Int64
    let total: Int64
    let name: String

    /// The share done, 0 to 1.
    var fraction: Double { total > 0 ? min(Double(done) / Double(total), 1) : 0 }
}

/// One item of a folder of a host.
struct FileItem: Identifiable, Hashable {
    /// Its path on the host.
    var id: String { path }
    let path: String
    let name: String
    let folder: Bool
    let link: Bool
    let linkTarget: String
    let broken: Bool
    let size: Int64
    let modified: Date
    let mode: UInt32
    /// In the Trash: where it was (empty when the host keeps no record, as a Mac's Trash), and when it was put there.
    let trashedFrom: String
    let trashedAt: Date?

    /// An entry of folder `folder`; a search's entries name their own (`dir`).
    init(_ entry: SCFileEntry, in folder: String) {
        path = ((entry.dir.isEmpty ? folder : entry.dir) as NSString).appendingPathComponent(entry.name)
        name = entry.name
        self.folder = entry.folder
        link = entry.link
        linkTarget = entry.linkTarget
        broken = entry.broken
        size = entry.size
        modified = Date(timeIntervalSince1970: TimeInterval(entry.modified))
        mode = entry.mode
        trashedFrom = entry.trashedFrom
        trashedAt = entry.trashedAt == 0 ? nil : Date(timeIntervalSince1970: TimeInterval(entry.trashedAt))
    }

    /// A file known by its path alone — one a pane printed (PaneContent's links) — for the text viewer, which reads its
    /// size and time from the host.
    init(file path: String) {
        self.path = path
        name = (path as NSString).lastPathComponent
        folder = false
        link = false
        linkTarget = ""
        broken = false
        size = 0
        modified = .distantPast
        mode = 0
        trashedFrom = ""
        trashedAt = nil
    }

    /// The folder holding it: a search's Where column.
    var location: String { (path as NSString).deletingLastPathComponent }

    /// Its type by its name's extension: what Quick Look, Photos and a drag are told it is.
    var type: UTType {
        if folder { return .folder }
        return UTType(filenameExtension: (name as NSString).pathExtension) ?? .data
    }

    /// "rwxr-xr-x", as ls writes the bits.
    var permissions: String {
        var out = ""
        for shift in stride(from: 6, through: 0, by: -3) {
            let bits = (mode >> UInt32(shift)) & 7
            out += (bits & 4 != 0 ? "r" : "-") + (bits & 2 != 0 ? "w" : "-") + (bits & 1 != 0 ? "x" : "-")
        }
        return out
    }

    /// Hidden as the shell hides it: a name starting with a dot.
    var hidden: Bool { name.hasPrefix(".") }

    /// A zip or tar archive Extract opens (core/internal/files/archives.go's names).
    var isArchive: Bool {
        guard !folder else { return false }
        let lower = name.lowercased()
        return [".zip", ".tar", ".tar.gz", ".tgz", ".tar.bz2", ".tbz2", ".tbz", ".tar.xz", ".txz", ".tar.zst"]
            .contains { lower.hasSuffix($0) && lower.count > $0.count }
    }
}

/// How the folder's items are ordered.
enum FileSort: String, CaseIterable, Identifiable {
    /// `location` is a search's Where and the Trash's Original Location; `deleted` the Trash's Date Deleted.
    case name, size, modified, location, deleted

    var id: String { rawValue }

    var title: String {
        switch self {
        case .name: "Name"
        case .size: "Size"
        case .modified: "Date Modified"
        case .location: "Where"
        case .deleted: "Date Deleted"
        }
    }
}

/// Where the search looks: the folder shown, or it and every folder below it.
enum FileSearchScope: String, CaseIterable, Identifiable {
    case folder, subfolders

    var id: String { rawValue }
    var title: String { self == .folder ? "This Folder" : "Subfolders" }
}

/// How items go into a folder: copied, moved, or as the Finder drops them (moved within a disk, copied from another).
enum FilePlacing {
    case copy, move, drop
}

/// A change waiting for the user's answer about a name taken.
struct NameTakenQuestion: Identifiable {
    /// The change's id.
    let id: UInt64
    let incoming: FileItem
    let existing: FileItem
    let folder: String
    /// The items still to place after this one, for which "Apply to All" is offered.
    let remaining: Int
    /// The change's verb, for the question: "moving", "copying", "putting back".
    let doing: String
}

@MainActor @Observable
final class FilesModel {
    /// The host shown, by the book's name for it, and its id in the book (nil for a host of ~/.ssh/config, which has
    /// no favourites); nil until one is chosen.
    private(set) var destination: SCDestination?
    private(set) var hostName = ""
    private(set) var hostID: UUID?
    /// The folder shown (absolute, as the host names it, once listed), and the user's home there.
    private(set) var path = ""
    private(set) var home = ""
    private(set) var items: [FileItem] = []
    /// The folder shown is the Trash's: its items say where they were.
    private(set) var isTrash = false
    /// Why the folder could not be shown; nil when it was.
    private(set) var problem: String?
    private(set) var loading = false
    var sort = FileSort.name
    var ascending = true
    var showsHidden = false
    var selection: Set<String> = []
    /// Raised to give the pane's collection the keyboard: Tab in the pane beside (FilesPage, FileEdit.switchSide).
    var keyboardRequest = 0
    /// The icon view rather than the table; the last chosen is the next window's (sdfile.md §2).
    var asIcons = UserDefaults.standard.bool(forKey: FilesModel.iconsKey) {
        didSet { UserDefaults.standard.set(asIcons, forKey: Self.iconsKey) }
    }
    /// What the last change did ("Moved 2 items."), or why it failed; the status line says it.
    private(set) var report = ""
    private(set) var reportIsError = false
    /// The change running, which Stop ends, and its question about a name taken.
    private(set) var running: (id: UInt64, what: String)?
    /// How far a copy from another place running is.
    private(set) var progress: FileProgress?
    private(set) var nameTaken: NameTakenQuestion?
    /// Files on their way here or there, shown until they end; one that failed stays until dismissed.
    private(set) var transfers: [FileTransfer] = []
    private(set) var backStack: [String] = []
    private(set) var forwardStack: [String] = []
    /// The host's places, disks and Trash (its folder of items, and whether it records where each came from).
    private(set) var places: [SCPlace] = []
    private(set) var disks: [SCPlace] = []
    private(set) var trashFolder = ""
    private(set) var trashRecords = false
    /// The search's scope, and what a search of subfolders found: its items, whether it runs, whether it stopped at
    /// its limit, and how many folders it read.
    var searchScope = FileSearchScope.folder
    private(set) var found: [FileItem] = []
    private(set) var searching = false
    private(set) var searchLimited = false
    private(set) var searchedFolders: Int64 = 0
    /// The icon view's pictures.
    let thumbnails: FileThumbnails
    let history = FileHistory.shared

    /// How often a folder on screen is asked whether it changed.
    static let pollEvery: Duration = .seconds(2)
    static let iconsKey = "files.asIcons"

    /// What this app last copied or cut, shared by its windows (sdfile's CLIP): a cut is pasted once.
    private static var clip: (host: String, paths: Set<String>, cut: Bool)?
    /// Every place a pane opened, by its key, with its name: where an item dragged or copied from another pane is.
    private static var opened: [String: (destination: SCDestination, name: String)] = [:]

    /// The place an item of this app names by `key`, when a pane opened it (this device's always).
    static func destination(of key: String) -> SCDestination? {
        key == ConnectModel.thisDeviceKey ? DeviceFiles.destination : opened[key]?.destination
    }

    /// What the place of `key` is called where a pane showed it ("GPU Box", "This Mac").
    static func name(of key: String) -> String {
        key == ConnectModel.thisDeviceKey ? DeviceFiles.name : opened[key]?.name ?? key
    }

    @ObservationIgnored private let session: TerminalSession
    @ObservationIgnored private var modified: Int64 = 0
    /// The listing asked for last: an answer to an older one (a folder left meanwhile) is let go.
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var searchID: UInt64?
    @ObservationIgnored private var searchToken = 0

    init(session: TerminalSession) {
        self.session = session
        thumbnails = FileThumbnails(session: session)
    }

    /// This app's name for the host shown, as its items carry it on the clipboard and in drags.
    var hostKey: String { destination.map(ConnectModel.key) ?? "" }

    /// Whether the place shown is this device's own files.
    var isDevice: Bool { destination?.thisDevice == true }

    // MARK: Where

    /// Shows `destination`'s folder `path` ("~": its home), named `hostName`, `hostID` in the book.
    func open(_ destination: SCDestination, hostName: String, hostID: UUID?, path: String = "~") {
        let sameHost = self.destination.map { ConnectModel.key($0) + "\n" + $0.jump }
            == ConnectModel.key(destination) + "\n" + destination.jump
        self.destination = destination
        self.hostName = hostName
        self.hostID = hostID
        Self.opened[ConnectModel.key(destination)] = (destination, hostName)
        thumbnails.destination = destination
        if !sameHost {
            backStack = []
            forwardStack = []
            self.path = ""
            places = []
            disks = []
            trashFolder = ""
            loadPlaces()
        }
        go(to: path, remember: sameHost)
    }

    /// Lets go of the host (the host picker shows again).
    func close() {
        stopSearch()
        destination = nil
        hostID = nil
        thumbnails.destination = nil
        items = []
        path = ""
        problem = nil
        selection = []
        places = []
        disks = []
        trashFolder = ""
    }

    /// Goes to folder `path`, remembering the folder left for Back.
    func go(to path: String, remember: Bool = true) {
        if remember, !self.path.isEmpty, path != self.path {
            backStack.append(self.path)
            forwardStack = []
        }
        list(path, fresh: true)
    }

    /// Goes to the folder holding `item` and selects it (a search's Show in Folder).
    func reveal(_ item: FileItem) {
        go(to: item.location)
        selection = [item.path]
    }

    func goBack() {
        guard let previous = backStack.popLast() else { return }
        forwardStack.append(path)
        list(previous, fresh: true)
    }

    func goForward() {
        guard let next = forwardStack.popLast() else { return }
        backStack.append(path)
        list(next, fresh: true)
    }

    /// The folder holding the one shown; nil at the root.
    var enclosing: String? {
        guard !path.isEmpty, path != "/" else { return nil }
        return (path as NSString).deletingLastPathComponent
    }

    /// The path bar's steps to the folder shown, each with its name: from the home ("~") when it is under it, else from
    /// the root ("/").
    var steps: [(name: String, path: String)] {
        guard !path.isEmpty else { return [] }
        let underHome = !home.isEmpty && (path == home || path.hasPrefix(home + "/"))
        var out: [(name: String, path: String)] = [underHome ? ("~", home) : ("/", "/")]
        var current = underHome ? home : ""
        let rest = underHome ? String(path.dropFirst(home.count)) : path
        for name in rest.split(separator: "/") {
            current += "/" + name
            out.append((String(name), current))
        }
        return out
    }

    /// The folder shown, written from the home ("~/ComfyUI/output").
    var shownPath: String { written(path) }

    /// `p` written from the home.
    func written(_ p: String) -> String {
        guard !home.isEmpty else { return p }
        if p == home { return "~" }
        return p.hasPrefix(home + "/") ? "~" + p.dropFirst(home.count) : p
    }

    /// Whether a search of subfolders is shown for `search` (the view's search field).
    func showsFound(for search: String) -> Bool {
        searchScope == .subfolders && !search.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// The items shown: what a search of subfolders found, or the folder's items whose names hold `search`, hidden
    /// ones only when asked; folders first, then in the order chosen.
    func shown(matching search: String) -> [FileItem] {
        let query = search.trimmingCharacters(in: .whitespaces)
        let kept = showsFound(for: search) ? found : items.filter { item in
            (showsHidden || !item.hidden) && (query.isEmpty || item.name.localizedCaseInsensitiveContains(query))
        }
        return kept.sorted { a, b in
            if a.folder != b.folder { return a.folder }
            let ordered: Bool
            switch sort {
            case .name: ordered = a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .size: ordered = a.size == b.size ? a.name.localizedStandardCompare(b.name) == .orderedAscending : a.size < b.size
            case .modified: ordered = a.modified == b.modified ? a.name < b.name : a.modified < b.modified
            case .location:
                let (x, y) = (a.trashedAt == nil ? a.location : a.trashedFrom, b.trashedAt == nil ? b.location : b.trashedFrom)
                ordered = x == y ? a.name.localizedStandardCompare(b.name) == .orderedAscending
                    : x.localizedStandardCompare(y) == .orderedAscending
            case .deleted:
                let (x, y) = (a.trashedAt ?? .distantPast, b.trashedAt ?? .distantPast)
                ordered = x == y ? a.name < b.name : x < y
            }
            return ascending ? ordered : !ordered
        }
    }

    /// The items of `ids`, from the folder or what a search found.
    func items(_ ids: Set<String>) -> [FileItem] {
        var seen = Set<String>()
        return (items + found).filter { ids.contains($0.id) && seen.insert($0.id).inserted }
    }

    // MARK: Listing

    /// Asks for the folder again unless it is unchanged; `fresh` lists it whatever (a new folder, after a change).
    private func list(_ path: String, fresh: Bool) {
        guard let destination else { return }
        asked += 1
        let request = asked
        if fresh {
            loading = true
            modified = 0
            thumbnails.clearWaiting()
        }
        session.listFolder(path, on: destination, unlessModified: fresh ? 0 : modified) { [weak self] folder in
            guard let self, request == self.asked else { return }
            self.loading = false
            if !folder.home.isEmpty { self.home = folder.home }
            guard folder.error.isEmpty else {
                self.problem = folder.error
                if fresh {
                    self.items = []
                    self.path = folder.path.isEmpty ? path : folder.path
                }
                return
            }
            self.problem = nil
            if folder.path != self.path {
                self.selection = []
                self.stopSearch()
                self.found = []
            }
            self.path = folder.path
            self.isTrash = folder.trash
            self.modified = folder.modified
            guard !folder.unchanged else { return }
            self.items = folder.entries.map { FileItem($0, in: folder.path) }
            self.selection = self.selection.filter { id in
                self.items.contains { $0.id == id } || self.found.contains { $0.id == id }
            }
        }
    }

    /// Lists the folder again now.
    func reload() {
        guard !path.isEmpty else { return }
        list(path, fresh: true)
    }

    /// Asks every `pollEvery` while the view is on screen (its task) whether the folder changed.
    func follow() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.pollEvery)
            guard !Task.isCancelled, destination != nil, !path.isEmpty, running == nil else { continue }
            list(path, fresh: false)
        }
    }

    /// The places, disks and Trash of the host, for the sidebar.
    func loadPlaces() {
        guard let destination else { return }
        session.listPlaces(on: destination) { [weak self] answer in
            guard let self, self.hostKey == ConnectModel.key(destination), answer.error.isEmpty else { return }
            self.places = answer.places
            self.disks = answer.disks
            self.trashFolder = answer.trash
            self.trashRecords = answer.trashRecords
            if !answer.home.isEmpty { self.home = answer.home }
        }
    }

    /// The folders in `path` on the host shown, for choosing where items go (Move To…), without changing the folder
    /// shown: its path as the host names it, its folders, and why it could not be read.
    func folders(in path: String, answer: @escaping (String, [FileItem], String?) -> Void) {
        guard let destination else { return answer(path, [], "No host is open.") }
        session.listFolder(path, on: destination) { folder in
            let items = folder.entries.filter(\.folder).map { FileItem($0, in: folder.path) }
                .filter { !$0.hidden }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            answer(folder.path, items, folder.error.isEmpty ? nil : folder.error)
        }
    }

    // MARK: Search

    /// Searches the folder shown and every folder below it for `text` (a search of subfolders), stopping the search
    /// before; nothing for an empty text or a search of the folder only.
    func search(_ text: String) {
        stopSearch()
        found = []
        searchLimited = false
        searchedFolders = 0
        let query = text.trimmingCharacters(in: .whitespaces)
        guard searchScope == .subfolders, !query.isEmpty, let destination, !path.isEmpty else { return }
        searchToken += 1
        let token = searchToken
        searching = true
        searchID = session.searchFiles(query, in: path, hidden: showsHidden, on: destination) { [weak self] answer in
            guard let self, token == self.searchToken else { return }
            self.found += answer.entries.map { FileItem($0, in: $0.dir) }
            self.searchedFolders = answer.searched
            if answer.done {
                self.searching = false
                self.searchID = nil
                self.searchLimited = answer.limited
                if !answer.error.isEmpty { self.say(Sentence.of(answer.error), error: true) }
            }
        }
    }

    func stopSearch() {
        if let searchID { session.cancelFileOp(searchID) }
        searchID = nil
        searchToken += 1
        searching = false
    }

    // MARK: Changes

    func newFolder(named name: String) {
        change(.newFolder, title: "New Folder", paths: [path], target: name) { done in
            "Made \"\(done.changes.first.map { ($0.to as NSString).lastPathComponent } ?? name)\"."
        }
    }

    func rename(_ item: FileItem, to name: String) {
        change(.rename, title: "Rename", paths: [item.path], target: name) { done in
            "Renamed \"\(item.name)\" to \"\(done.changes.first.map { ($0.to as NSString).lastPathComponent } ?? name)\"."
        }
    }

    func trash(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        let link = items.count == 1 && items[0].link
        change(.trash, title: "Move to Trash", paths: items.map(\.path)) { done in
            link ? "Moved the link to the Trash; what it points to stays."
                : "Moved \(Self.count(done.changes.count)) to the Trash."
        } select: { _ in [] }
    }

    /// Copies `paths` of another place, `from`, into folder `target` here; a name taken here is asked about. The
    /// originals stay where they are (03-FILES.md §2.1).
    func copyIn(_ paths: [String], from other: SCDestination, into target: String) {
        guard !paths.isEmpty else { return }
        let source = Self.name(of: ConnectModel.key(other))
        change(.place, title: "Copy", paths: paths, target: target, conflict: .ask, doing: "copying", from: other) { done in
            "Copied \(Self.count(done.changes.count)) from \(source); the originals stay there."
        } select: { made in made.filter { ($0 as NSString).deletingLastPathComponent == self.path } }
    }

    /// Copies, moves or drops `paths` (on the host shown) into folder `target`; a name taken there is asked about.
    func place(_ paths: [String], into target: String, _ how: FilePlacing) {
        guard !paths.isEmpty else { return }
        let kind: SCFileOp.Kind = switch how {
        case .copy: .copy
        case .move: .move
        case .drop: .place
        }
        change(kind, title: how == .copy ? "Copy" : "Move", paths: paths, target: target, conflict: .ask,
               doing: how == .copy ? "copying" : "moving") { done in
            let moved = done.changes.filter(\.moved).count
            let copied = done.changes.count - moved
            switch (moved, copied) {
            case (0, _): return "Copied \(Self.count(copied))."
            case (_, 0): return "Moved \(Self.count(moved))."
            default: return "Moved \(Self.count(moved)) and copied \(Self.count(copied)) from another disk."
            }
        } select: { made in made.filter { ($0 as NSString).deletingLastPathComponent == self.path } }
    }

    func place(_ items: [FileItem], into target: String, move: Bool) {
        place(items.map(\.path), into: target, move ? .move : .copy)
    }

    /// Duplicates `items` beside themselves ("name 2"); it never asks.
    func duplicate(_ items: [FileItem]) {
        guard let folder = items.first?.location else { return }
        change(.copy, title: "Duplicate", paths: items.map(\.path), target: folder) { done in
            "Duplicated \(Self.count(done.changes.count))."
        }
    }

    /// Puts items of the Trash back where they were; a name taken there is asked about.
    func putBack(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        change(.putBack, title: "Put Back", paths: items.map(\.path), conflict: .ask, doing: "putting back") { done in
            "Put back \(Self.count(done.changes.count))."
        } select: { _ in [] }
    }

    /// Deletes items of the Trash for good (the view asks first); it cannot be undone.
    func deleteImmediately(_ items: [FileItem]) {
        guard !items.isEmpty else { return }
        change(.delete, title: "Delete", paths: items.map(\.path)) { done in
            "Deleted \(Self.count(done.changes.count)) for good."
        } select: { _ in [] }
    }

    /// Deletes everything in the Trash for good (the view asks first).
    func emptyTrash() {
        change(.emptyTrash, title: "Empty Trash", paths: []) { _ in "Emptied the Trash." } select: { _ in [] }
    }

    /// Sets `item`'s permission bits from `old` to `mode`; `done` is told whether it worked.
    func setMode(_ item: FileItem, from old: UInt32, to mode: UInt32, done: ((Bool) -> Void)? = nil) {
        change(.setMode, title: "Change Permissions", paths: [item.path], mode: mode, modes: (old, mode)) { _ in
            "Changed the permissions of \"\(item.name)\"."
        } select: { $0 } ended: { ok in done?(ok) }
    }

    /// Puts `items` in one zip beside them: "name.zip" for one, "Archive.zip" for several (the Finder's names).
    func compress(_ items: [FileItem]) {
        guard let folder = items.first?.location, items.allSatisfy({ $0.location == folder }) else { return }
        let name = items.count == 1 ? items[0].name : "Archive"
        change(.compress, title: "Compress", paths: items.map(\.path), target: name) { done in
            "Made \"\(done.changes.first.map { ($0.to as NSString).lastPathComponent } ?? name + ".zip")\"."
        }
    }

    /// Takes an archive apart beside it.
    func extract(_ item: FileItem) {
        change(.extract, title: "Extract", paths: [item.path]) { done in
            var said = "Extracted \"\(done.changes.first.map { ($0.to as NSString).lastPathComponent } ?? item.name)\"."
            if done.linksLeftOut == 1 {
                said += " A link pointing outside the archive was left out."
            } else if done.linksLeftOut > 1 {
                said += " \(done.linksLeftOut) links pointing outside the archive were left out."
            }
            return said
        }
    }

    /// Stops the change running (or its question).
    func stop() {
        if let running { session.cancelFileOp(running.id) }
    }

    /// Answers the question about a name taken.
    func answer(_ question: NameTakenQuestion, _ choice: SCAnswerNameTaken.Choice, forAll: Bool) {
        session.answerNameTaken(question.id, choice, forAll: forAll)
        if nameTaken?.id == question.id { nameTaken = nil }
    }

    /// Runs a FileOp on the host shown: `said` is the report of what it did, `select` what to select after (by the
    /// paths made), `ended` whether it worked. What it did goes in the history, even when it stopped part way.
    ///
    /// With `from`, the items are another place's, copied here (FileOp.to): the op runs on `from`, its progress is
    /// shown, and the step in the history is this place's, whose Trash an undo takes the copies to.
    private func change(_ kind: SCFileOp.Kind, title: String, paths: [String], target: String = "",
                        conflict: SCFileOp.Conflict = .keepBoth, mode: UInt32 = 0, modes: (old: UInt32, new: UInt32)? = nil,
                        doing: String = "", from other: SCDestination? = nil, said: @escaping (SCFileOpDone) -> String,
                        select: @escaping ([String]) -> [String] = { $0 }, ended: ((Bool) -> Void)? = nil) {
        guard let destination, running == nil, !history.busy else { return }
        let places = Self.places(shown: destination, from: other)
        var id: UInt64 = 0
        id = session.fileOp(kind, paths: paths, target: target, conflict: conflict, mode: mode, on: places.on,
                            to: places.to,
                            nameTaken: { [weak self] taken in
            self?.nameTaken = NameTakenQuestion(id: id, incoming: FileItem(taken.incoming, in: taken.incoming.dir),
                                                existing: FileItem(taken.existing, in: taken.existing.dir),
                                                folder: taken.folder, remaining: Int(taken.remaining), doing: doing)
        }, progress: { [weak self] progress in
            self?.progress = FileProgress(done: progress.doneBytes, total: progress.totalBytes, name: progress.name)
        }) { [weak self] done in
            guard let self else { return }
            self.running = nil
            self.progress = nil
            self.nameTaken = nil
            if let step = FileStep(title: title, kind: kind, destination: places.history, changes: done.changes, modes: modes) {
                self.history.record(step)
            }
            if done.cancelled {
                self.say("Stopped. " + (done.changes.isEmpty ? "Nothing was changed." : "\(Self.count(done.changes.count)) done."),
                         error: false)
            } else if !done.error.isEmpty {
                self.say(Sentence.of(done.error), error: true)
            } else {
                self.say(said(done), error: false)
            }
            self.reload()
            if self.isTrash || kind == .putBack || kind == .trash { self.loadPlaces() }
            let selected = select(done.changes.map(\.to).filter { !$0.isEmpty })
            if !selected.isEmpty { self.selection = Set(selected) }
            ended?(done.error.isEmpty && !done.cancelled)
        }
        running = (id, title)
        report = ""
    }

    /// Where a change runs: on the place shown, or, for items of another place copied here, on that place with the
    /// place shown as FileOp.to. Its step in the history is always the place shown: the copies are made here, and an
    /// undo takes them to this place's Trash, never the originals'.
    nonisolated static func places(shown: SCDestination, from other: SCDestination?)
        -> (on: SCDestination, to: SCDestination?, history: SCDestination) {
        guard let other else { return (shown, nil, shown) }
        return (other, shown, shown)
    }

    // MARK: Undo

    var canUndo: Bool { running == nil && history.canUndo }
    var canRedo: Bool { running == nil && history.canRedo }

    func undo() {
        guard canUndo, let step = history.undoSteps.last else { return }
        history.busy = true
        perform(step, undoing: true)
    }

    func redo() {
        guard canRedo, let step = history.redoSteps.last else { return }
        history.busy = true
        perform(step, undoing: false)
    }

    /// Runs the step's next op of its undo or redo, then the next, until none is left or one fails.
    private func perform(_ step: FileStep, undoing: Bool) {
        let what = (undoing ? "Undo " : "Redo ") + step.title
        guard let op = undoing ? step.nextUndo() : step.nextRedo() else {
            finish(step, undoing: undoing, said: (undoing ? "Undid " : "Redid ") + step.title + ".", error: false)
            return
        }
        let id = session.fileOp(op.kind, paths: op.paths, exact: op.exact, mode: op.mode, on: step.destination) {
            [weak self] done in
            guard let self else { return }
            var step = step
            let failed = !done.error.isEmpty || done.cancelled
            step.apply(op, undoing: undoing, changes: done.changes, failed: failed)
            if failed {
                let reason = done.cancelled ? "it was stopped" : Self.lowered(done.error)
                self.finish(step, undoing: undoing, said: "Could not \(what.lowercased()): \(reason). It can be tried again.",
                            error: true)
            } else {
                self.perform(step, undoing: undoing)
            }
        }
        running = (id, what)
        report = ""
    }

    private func finish(_ step: FileStep, undoing: Bool, said: String, error: Bool) {
        if undoing { history.updateUndo(step) } else { history.updateRedo(step) }
        history.busy = false
        running = nil
        say(said, error: error)
        reload()
        loadPlaces()
    }

    // MARK: Clipboard and drops

    /// Copy: the items on the device's clipboard (see the file's notes).
    func copy(_ items: [FileItem]) { clip(items, cut: false) }

    /// Cut: copied, to be moved when pasted, once.
    func cut(_ items: [FileItem]) { clip(items, cut: true) }

    private func clip(_ items: [FileItem], cut: Bool) {
        guard !items.isEmpty, destination != nil else { return }
        FilesClipboard.write(items, host: hostKey) { [weak self] item in await self?.download(item) }
        Self.clip = (hostKey, Set(items.map(\.path)), cut)
        say((cut ? "Cut " : "Copied ") + Self.count(items.count) + (cut ? ": paste them where they go." : " to the clipboard."),
            error: false)
    }

    /// Whether Paste has anything to take.
    var canPaste: Bool {
        destination != nil && !path.isEmpty
            && (!FilesClipboard.hostItems().isEmpty || FilesClipboard.hasFiles || !FilesClipboard.paths().isEmpty)
    }

    /// Whether Move Item Here has anything to move: items of this app on the clipboard, all of the place shown —
    /// another place's are never moved (03-FILES.md §2.1).
    var canPasteMoving: Bool {
        guard destination != nil, !path.isEmpty, !isTrash else { return false }
        let ours = FilesClipboard.hostItems()
        return !ours.isEmpty && ours.allSatisfy { $0.host == hostKey }
    }

    /// Move Item Here (the Finder's Option-Command-V): the items copied or cut here, moved into the folder shown rather
    /// than copied. Those already in it stay.
    func pasteMoving() {
        guard canPasteMoving else { return }
        let paths = FilesClipboard.hostItems().map(\.path)
        Self.clip = nil
        place(paths.filter { ($0 as NSString).deletingLastPathComponent != path }, into: path, .move)
    }

    /// Paste into `folder` (the folder shown when nil).
    func paste(into folder: String? = nil) {
        let target = folder ?? path
        guard destination != nil, !target.isEmpty else { return }
        let ours = FilesClipboard.hostItems()
        if !ours.isEmpty, ours.allSatisfy({ $0.host == hostKey }) {
            let paths = ours.map(\.path)
            if let clip = Self.clip, clip.host == hostKey, clip.cut, clip.paths == Set(paths) {
                Self.clip = nil
                place(paths.filter { ($0 as NSString).deletingLastPathComponent != target }, into: target, .move)
            } else {
                place(paths, into: target, .copy)
            }
            return
        }
        if let first = ours.first, ours.allSatisfy({ $0.host == first.host }), let other = Self.destination(of: first.host) {
            // Another place's items: copied here, the originals kept, even when they were cut.
            copyIn(ours.map(\.path), from: other, into: target)
            return
        }
        if FilesClipboard.hasFiles {
            Task { @MainActor in self.upload(await FilesClipboard.files(), into: target) }
            return
        }
        let paths = FilesClipboard.paths()
        if !paths.isEmpty { place(paths, into: target, .copy) }
    }

    /// This app's items dropped into `folder`: of the host shown, as the Finder drops them, or copied (Option held); of
    /// another place a pane opened, copied here, the originals kept.
    func drop(_ dropped: [HostItem], into folder: String, copy: Bool) {
        if let first = dropped.first, first.host != hostKey {
            guard dropped.allSatisfy({ $0.host == first.host }), let other = Self.destination(of: first.host) else { return }
            copyIn(dropped.map(\.path), from: other, into: folder)
            return
        }
        var paths = dropped.filter { $0.host == hostKey }.map(\.path).filter { $0 != folder }
        if !copy { paths.removeAll { ($0 as NSString).deletingLastPathComponent == folder } }
        place(paths, into: folder, copy ? .copy : .drop)
    }

    private func say(_ text: String, error: Bool) {
        report = text
        reportIsError = error
    }

    static func count(_ n: Int) -> String { n == 1 ? "1 item" : "\(n) items" }

    /// An error as the end of a sentence: no full stop, its first letter lowered unless it starts a name ("GPU").
    private static func lowered(_ text: String) -> String {
        var s = text.hasSuffix(".") ? String(text.dropLast()) : text
        if let first = s.first, s.dropFirst().first?.isLowercase ?? true { s = first.lowercased() + s.dropFirst() }
        return s
    }

    // MARK: The text viewer

    /// The text viewer of `item` (FileTextModel), on the host shown.
    func textViewer(for item: FileItem) -> FileTextModel? {
        guard let destination else { return nil }
        return FileTextModel(item: item, session: session, destination: destination)
    }

    // MARK: Get Info

    /// Get Info of `item`: its owner, group and last change, and a folder's size as it is counted.
    func info(for item: FileItem) -> FileInfoModel? {
        guard let destination else { return nil }
        return FileInfoModel(item: item, session: session, destination: destination)
    }

    // MARK: Files here and there

    /// Uploads `files` into `folder` (the folder shown when nil); it lists again as each lands there.
    func upload(_ files: [StagedFile], into folder: String? = nil) {
        guard let destination, let folder = folder ?? (path.isEmpty ? nil : path) else { return }
        for file in files {
            let transfer = session.upload(file.url, name: file.name, to: destination, folder: folder) { [weak self] transfer in
                if file.isCopy { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
                self?.ended(transfer)
                if case .done = transfer.state, folder == self?.path { self?.reload() }
            }
            transfers.append(transfer)
        }
    }

    /// Downloads `item` into the app's caches, a folder per download, and hands over the file once it is whole.
    func download(_ item: FileItem, done: @escaping (URL?) -> Void) {
        guard let destination else { return done(nil) }
        if destination.thisDevice {
            // This device's own file: itself, nothing to fetch.
            return done(URL(fileURLWithPath: item.path))
        }
        let folder = HostFiles.cacheFolder("Downloads").appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return done(nil)
        }
        let local = folder.appendingPathComponent(item.name)
        let transfer = session.download(item.path, from: destination, to: local) { [weak self] transfer in
            self?.ended(transfer)
            if case .done = transfer.state { done(local) } else { done(nil) }
        }
        transfers.append(transfer)
    }

    /// Downloads `item` as async code wants it.
    func download(_ item: FileItem) async -> URL? {
        await withCheckedContinuation { continuation in
            download(item) { continuation.resume(returning: $0) }
        }
    }

    func cancel(_ transfer: FileTransfer) { session.cancel(transfer) }

    /// Takes a transfer that failed off the list.
    func dismiss(_ transfer: FileTransfer) { transfers.removeAll { $0 === transfer } }

    /// A transfer ended: one that failed stays, said, until dismissed.
    private func ended(_ transfer: FileTransfer) {
        if case .failed = transfer.state { return }
        transfers.removeAll { $0 === transfer }
    }
}

/// Get Info of one item (sdfile's info.py): what its folder lists, its owner, group and last change, and a folder's
/// size and items counted below it, growing as they are counted.
@MainActor @Observable
final class FileInfoModel: Identifiable {
    let id = UUID()
    let item: FileItem
    private(set) var owner = ""
    private(set) var group = ""
    private(set) var changed: Date?
    private(set) var size: Int64?
    private(set) var count: Int64?
    private(set) var counting = false
    private(set) var problem: String?
    /// The permission bits shown, changed as the user sets them, and those the item has (as read, or as last set).
    var mode: UInt32
    var applied: UInt32

    @ObservationIgnored private let session: TerminalSession
    @ObservationIgnored private var request: UInt64?
    @ObservationIgnored private var read = false

    init(item: FileItem, session: TerminalSession, destination: SCDestination) {
        self.item = item
        self.session = session
        mode = item.mode
        applied = item.mode
        counting = item.folder && !item.link
        request = session.getInfo(item.path, on: destination) { [weak self] info in
            guard let self else { return }
            if !info.owner.isEmpty { self.owner = info.owner }
            if !info.group.isEmpty { self.group = info.group }
            if info.changed != 0 { self.changed = Date(timeIntervalSince1970: TimeInterval(info.changed)) }
            // The first answer's bits; later ones (the count growing) would undo what the user set meanwhile.
            if info.hasEntry && !self.read {
                self.read = true
                self.mode = info.entry.mode
                self.applied = info.entry.mode
            }
            self.size = info.size
            self.count = item.folder && !item.link ? info.items : nil
            if info.done {
                self.counting = false
                self.request = nil
            }
            if !info.error.isEmpty { self.problem = info.error }
        }
    }

    /// Stops the count (the sheet closed).
    func stop() {
        if let request { session.cancelFileOp(request) }
        request = nil
        counting = false
    }
}
