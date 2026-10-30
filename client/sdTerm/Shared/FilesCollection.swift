//
//  @file        FilesCollection.swift
//  @description What the file manager's collections share (Docs/design/03-FILES.md §2, after SiliconDesk's sdfile): the
//               table (FilesTableMac.swift, FilesTableUIKit.swift) and the icon view (FilesGrid.swift) — the host item
//               an item of this app carries on a pasteboard, the item menus as entries every platform draws, the
//               columns, the editing commands and what each action does, the cells' content, typing a name, dragging an
//               item out as a file, the device's clipboard, and drop targets for this app's items outside the
//               collections (`hostItemDrop`: the sidebar's places, the path bar's steps).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Widgets/DragAndDrop.swift (DeskDrag, DeskPasteboard,
//  HostFileProvider) and CollectionWidgets.swift (TypeSelectRun) on 2026-10-24. Changed: a host item names a path on
//  a host of the host book (`HostItem`, JSON) instead of SiliconDesk's "<type>\n<uri>"; the files are fetched by the
//  file manager's own download (FilesCollectionActions.download) instead of the desktop's transfers; uploads are the
//  file manager's (`dropFiles`), not the drop's.
//
//  The host item: one per pasteboard item, the JSON of `HostItem` under `ai.calidalab.sdterm.host-item`. A path is kept
//  as the host spells it, never through URL(fileURLWithPath:), which writes names in this device's file-system form:
//  SiliconDesk found a Hangul name in NFC coming back decomposed (NFD), a path that does not exist on the host
//  (sdfile.md §2, "Copy and paste").
//
//  Dragging an item out (iPad, iPhone, the Mac's icon view through AppKit): its file first, downloaded only when it is
//  dropped, then the host item for this app's own drops. The file is registered first: a provider's types go from the
//  most faithful to the least, and SiliconDesk found the Finder writing the host item's bytes as the file when the host
//  item came first (sdfile.md §2). A folder is dragged as its host item alone: the file manager downloads files, not
//  folders.
//
//  The clipboard (sdfile.md §2, "Copy and paste"): Copy puts each item on it as a file fetched only when it is pasted
//  where files go — not a file promise, which the Finder pasted as a text clipping of the paths — as its host item, and
//  all the paths as text, one per line, as a terminal pastes them. Paste reads this app's own items back, else any
//  absolute paths in the text, else files copied elsewhere (the Finder, Files), which are uploaded.
//

import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - The host item

/// An item of this app on a pasteboard (drags, Copy): the host it is on (ConnectModel.key of its destination) and its
/// path there.
struct HostItem: Codable, Hashable, Sendable {
    let host: String
    let path: String

    /// The pasteboard's bytes for it.
    var data: Data { (try? JSONEncoder().encode(self)) ?? Data() }

    init(host: String, path: String) {
        self.host = host
        self.path = path
    }

    init?(data: Data) {
        guard let item = try? JSONDecoder().decode(HostItem.self, from: data) else { return nil }
        self = item
    }
}

/// The type an item of this app carries beside its file, naming it on its host.
extension UTType {
    static let hostItem = UTType(exportedAs: "ai.calidalab.sdterm.host-item")
}

// MARK: - Menus

/// A command of an item menu, drawn as SwiftUI's menu (the iPhone's list, the icon view) or as AppKit's or UIKit's (the
/// tables), so every collection offers the same commands.
enum FileMenuEntry {
    /// `keys`: the keys that do it too, shown beside it where the platform's menu shows keys (AppKit's).
    case action(title: String, symbol: String, destructive: Bool = false, enabled: Bool = true,
                keys: FileShortcut? = nil, run: @MainActor () -> Void)
    case divider
    case submenu(title: String, symbol: String, entries: [FileMenuEntry])
}

/// Menu entries as SwiftUI's menu content (for `.contextMenu` and `Menu`).
struct FileMenu: View {
    let entries: [FileMenuEntry]

    var body: some View {
        ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
            switch entry {
            case .action(let title, let symbol, let destructive, let enabled, _, let run):
                Button(title, systemImage: symbol, role: destructive ? .destructive : nil) { run() }
                    .disabled(!enabled)
            case .divider:
                Divider()
            case .submenu(let title, let symbol, let entries):
                Menu { FileMenu(entries: entries) } label: { Label(title, systemImage: symbol) }
            }
        }
    }
}

#if os(macOS)
extension NSMenu {
    /// Menu entries as AppKit's menu; each item keeps its action alive (`representedObject`).
    @MainActor convenience init(files entries: [FileMenuEntry]) {
        self.init()
        autoenablesItems = false
        for entry in entries {
            switch entry {
            case .action(let title, let symbol, _, let enabled, let keys, let run):
                let action = FileMenuAction(run)
                let item = NSMenuItem(title: title, action: #selector(FileMenuAction.fire),
                                      keyEquivalent: keys?.equivalent ?? "")
                if let keys { item.keyEquivalentModifierMask = keys.modifierFlags }
                item.target = action
                item.representedObject = action
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                item.isEnabled = enabled
                addItem(item)
            case .divider:
                if let last = items.last, !last.isSeparatorItem { addItem(.separator()) }
            case .submenu(let title, let symbol, let entries):
                let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
                item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
                item.submenu = NSMenu(files: entries)
                addItem(item)
            }
        }
        if let last = items.last, last.isSeparatorItem { removeItem(last) }
    }
}

/// An AppKit menu item's action.
@MainActor final class FileMenuAction: NSObject {
    private let run: @MainActor () -> Void

    init(_ run: @escaping @MainActor () -> Void) {
        self.run = run
    }

    @objc func fire() { run() }
}
#else
extension UIMenu {
    /// Menu entries as UIKit's menu: a divider starts a new inline section, as UIKit draws its separators.
    static func files(_ entries: [FileMenuEntry], title: String = "", image: UIImage? = nil) -> UIMenu {
        var sections: [[UIMenuElement]] = [[]]
        for entry in entries {
            switch entry {
            case .action(let title, let symbol, let destructive, let enabled, _, let run):
                var attributes: UIMenuElement.Attributes = []
                if destructive { attributes.insert(.destructive) }
                if !enabled { attributes.insert(.disabled) }
                sections[sections.count - 1].append(UIAction(title: title, image: UIImage(systemName: symbol),
                                                             attributes: attributes) { _ in
                    MainActor.assumeIsolated { run() }
                })
            case .divider:
                if !(sections.last ?? []).isEmpty { sections.append([]) }
            case .submenu(let title, let symbol, let entries):
                sections[sections.count - 1].append(UIMenu.files(entries, title: title, image: UIImage(systemName: symbol)))
            }
        }
        let filled = sections.filter { !$0.isEmpty }
        let children: [UIMenuElement] = filled.count == 1 ? filled[0]
            : filled.map { UIMenu(options: .displayInline, children: $0) }
        return UIMenu(title: title, image: image, children: children)
    }
}
#endif

// MARK: - Columns

/// What the collection's columns show (design README §5).
enum FilesColumns: Equatable {
    /// Name, Permissions, Size, Modified.
    case folder
    /// Name, Where (its folder, from the home as ~/…), Size, Modified: a search's results.
    case search
    /// Name, Original Location, Date Deleted, Size.
    case trash

    /// One column: its id (the sort it sets, when it sorts), its title and width (nil: the name, which takes the room
    /// the others leave, as the Finder's does).
    struct Column: Equatable {
        enum Kind: Equatable { case name, permissions, location, original, size, modified, deleted }
        let kind: Kind
        let title: String
        let width: CGFloat?

        /// The sort a click on its title sets; nil: it does not sort (permissions).
        var sort: FileSort? {
            switch kind {
            case .name: .name
            case .permissions: nil
            case .location, .original: .location
            case .size: .size
            case .modified: .modified
            case .deleted: .deleted
            }
        }
    }

    var columns: [Column] {
        switch self {
        case .folder:
            [Column(kind: .name, title: "Name", width: nil), Column(kind: .permissions, title: "Permissions", width: 120),
             Column(kind: .size, title: "Size", width: 80), Column(kind: .modified, title: "Modified", width: 150)]
        case .search:
            [Column(kind: .name, title: "Name", width: nil), Column(kind: .location, title: "Where", width: 180),
             Column(kind: .size, title: "Size", width: 80), Column(kind: .modified, title: "Modified", width: 150)]
        case .trash:
            [Column(kind: .name, title: "Name", width: nil),
             Column(kind: .original, title: "Original Location", width: 200),
             Column(kind: .deleted, title: "Date Deleted", width: 150), Column(kind: .size, title: "Size", width: 80)]
        }
    }

    /// The least the name keeps of a row's width, points: below it the other columns give way.
    static let nameMinimum: CGFloat = 180

    /// The columns that fit `width` points (the row's, less its margins), `gap` apart: the name keeps at least
    /// `nameMinimum`, and the others give way, the least read first — permissions, then the size, then the date (a
    /// search's folder and the Trash's original place last, as they say where an item is). Two panes on an iPad leave
    /// each half the width (2026-10-25: three fixed columns left the names one letter wide).
    func columns(fitting width: CGFloat, gap: CGFloat) -> [Column] {
        var kept = columns
        let order: [Column.Kind] = [.permissions, .size, .modified, .deleted, .location, .original]
        func nameWidth() -> CGFloat {
            width - kept.compactMap(\.width).reduce(0, +) - gap * CGFloat(kept.count - 1)
        }
        for kind in order where nameWidth() < Self.nameMinimum {
            kept.removeAll { $0.kind == kind }
        }
        return kept
    }

    /// A path written from the home ("~/ComfyUI/output") when it is under it.
    static func shown(_ path: String, home: String) -> String {
        guard !home.isEmpty else { return path }
        if path == home { return "~" }
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }
}

/// One cell of a table row (design README §5): the name with its icon (in `tint` while selected), the permissions in
/// 11 pt mono `faint`, sizes, dates and places in 12 pt `sub`.
struct FileCell: View {
    let item: FileItem
    let column: FilesColumns.Column
    let selected: Bool
    let home: String

    var body: some View {
        Group {
            switch column.kind {
            case .name:
                HStack(spacing: 9) {
                    FileIcon(item: item)
                    Text(item.name)
                        .font(.system(size: 13))
                        .foregroundStyle(selected ? SD.tint : (item.broken ? SD.faint : SD.text))
                        .fontWeight(selected ? .medium : .regular)
                        .lineLimit(1).truncationMode(.middle)
                }
                .help(item.link ? "Links to \(item.linkTarget)" : item.name)
            case .permissions:
                Text(verbatim: item.permissions).font(.system(size: 11, design: .monospaced)).foregroundStyle(SD.faint)
            case .location:
                Text(verbatim: FilesColumns.shown(item.location, home: home)).font(.system(size: 12)).foregroundStyle(SD.sub)
                    .lineLimit(1).truncationMode(.head)
            case .original:
                Text(verbatim: item.trashedFrom.isEmpty ? "—" : FilesColumns.shown(item.trashedFrom, home: home))
                    .font(.system(size: 12)).foregroundStyle(SD.sub).lineLimit(1).truncationMode(.head)
            case .size:
                Text(item.folder ? "—" : FilesView.size(item.size)).font(.system(size: 12)).foregroundStyle(SD.sub)
                    .monospacedDigit()
            case .modified:
                Text(item.modified.formatted(date: .abbreviated, time: .shortened)).font(.system(size: 12))
                    .foregroundStyle(SD.sub)
            case .deleted:
                Text(item.trashedAt.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "—")
                    .font(.system(size: 12)).foregroundStyle(SD.sub)
            }
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Commands

/// A pane of the SFTP page's two (FilesPage), named by its side.
enum FileSide: Hashable, Sendable { case left, right }

/// The keyboard's and the Edit menu's editing commands a collection passes on. The page's own (03-FILES.md §2.1,
/// Kennt 2026-10-30): `newFolder`; `pasteMoving`, the Finder's Move Item Here; `copyToOther` and `moveToOther`, the
/// selection into the folder the pane beside shows — toward a side (the arrow pressed: nothing when the pane beside is
/// not there), or nil, whichever it is (F5, F6); `switchSide`, the keyboard to the pane beside.
enum FileEdit: Hashable {
    case copy, cut, paste, selectAll, trash, undo, redo
    case newFolder, pasteMoving, switchSide
    case copyToOther(toward: FileSide?)
    case moveToOther(toward: FileSide?)
}

/// The file manager's own keys, the same in every collection (03-FILES.md §2.1, Kennt 2026-10-30) — Tab and
/// Shift-Tab to the pane beside; Shift-Command-Right or Left copies the selection to the pane on that side, with
/// Option moves it; Shift-Command-N makes a folder, Option-Command-V moves what was copied here (the Finder's keys) —
/// and Norton Commander's beside them for those who know them: F5 copies, F6 moves, F7 makes a folder, F8 moves to the
/// Trash (Norton Commander's F8 deletes; the Trash can be undone). A collection names the key; `edit` says the command.
struct FileShortcut: Equatable, Sendable {
    enum Key: Equatable, Sendable { case tab, left, right, n, v, f5, f6, f7, f8 }

    let key: Key
    var command = false
    var shift = false
    var option = false
    var control = false

    /// The command of the key pressed; nil: not the file manager's.
    var edit: FileEdit? {
        switch key {
        case .tab where !command && !option && !control: return .switchSide
        case .left where command && shift && !control, .right where command && shift && !control:
            let side: FileSide = key == .left ? .left : .right
            return option ? .moveToOther(toward: side) : .copyToOther(toward: side)
        case .n where command && shift && !option && !control: return .newFolder
        case .v where command && option && !shift && !control: return .pasteMoving
        case .f5, .f6, .f7, .f8:
            guard !command && !option && !control else { return nil }
            return switch key {
            case .f5: .copyToOther(toward: nil)
            case .f6: .moveToOther(toward: nil)
            case .f7: .newFolder
            default: .trash
            }
        default: return nil
        }
    }

    /// The main keys of `edit`, shown in menus beside it.
    static func shown(for edit: FileEdit, toward side: FileSide) -> FileShortcut? {
        let key: Key = side == .left ? .left : .right
        return switch edit {
        case .copyToOther: FileShortcut(key: key, command: true, shift: true)
        case .moveToOther: FileShortcut(key: key, command: true, shift: true, option: true)
        case .newFolder: FileShortcut(key: .n, command: true, shift: true)
        case .pasteMoving: FileShortcut(key: .v, command: true, option: true)
        default: nil
        }
    }

    #if os(macOS)
    /// The key as an AppKit menu item's key equivalent, and its modifiers.
    var equivalent: String {
        switch key {
        case .tab: "\t"
        case .left: String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        case .right: String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case .n: "n"
        case .v: "v"
        case .f5: String(UnicodeScalar(NSF5FunctionKey)!)
        case .f6: String(UnicodeScalar(NSF6FunctionKey)!)
        case .f7: String(UnicodeScalar(NSF7FunctionKey)!)
        case .f8: String(UnicodeScalar(NSF8FunctionKey)!)
        }
    }

    var modifierFlags: NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if command { flags.insert(.command) }
        if shift { flags.insert(.shift) }
        if option { flags.insert(.option) }
        if control { flags.insert(.control) }
        return flags
    }

    /// The key of an AppKit key event, with its modifiers; nil: none of the file manager's.
    init?(_ event: NSEvent) {
        let key: Key
        switch event.keyCode {
        case 48: key = .tab
        case 123: key = .left
        case 124: key = .right
        case 45: key = .n
        case 9: key = .v
        case 96: key = .f5
        case 97: key = .f6
        case 98: key = .f7
        case 100: key = .f8
        default: return nil
        }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        self.init(key: key, command: flags.contains(.command), shift: flags.contains(.shift),
                  option: flags.contains(.option), control: flags.contains(.control))
    }
    #else
    /// The key of a UIKit key press, with its modifiers; nil: none of the file manager's.
    @MainActor init?(_ pressed: UIKey) {
        let key: Key
        switch pressed.keyCode {
        case .keyboardTab: key = .tab
        case .keyboardLeftArrow: key = .left
        case .keyboardRightArrow: key = .right
        case .keyboardN: key = .n
        case .keyboardV: key = .v
        case .keyboardF5: key = .f5
        case .keyboardF6: key = .f6
        case .keyboardF7: key = .f7
        case .keyboardF8: key = .f8
        default: return nil
        }
        let flags = pressed.modifierFlags
        self.init(key: key, command: flags.contains(.command), shift: flags.contains(.shift),
                  option: flags.contains(.alternate), control: flags.contains(.control))
    }
    #endif

    init(key: Key, command: Bool = false, shift: Bool = false, option: Bool = false, control: Bool = false) {
        self.key = key
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }
}

/// What the user's actions in a collection do: the file manager's (FilesView) to say.
@MainActor struct FilesCollectionActions {
    /// A double click, Return (the iPad: a tap, SiliconDesk's rule): a folder opens, a file previews.
    var open: @MainActor ([FileItem]) -> Void
    /// Space.
    var quickLook: @MainActor ([FileItem]) -> Void
    /// The menu for the items pressed; [] the folder's own menu (pressed between or below the items).
    var menu: @MainActor ([FileItem]) -> [FileMenuEntry]
    /// This app's items on the same host dropped into folder `into` (a path there): copied with Option (the Mac), else
    /// placed by the Finder's rule, which the model applies (moved within a disk, copied from another).
    var dropItems: @MainActor (_ items: [HostItem], _ into: String, _ copy: Bool) -> Void
    /// Files from elsewhere, staged (HostFiles), dropped into folder `into`.
    var dropFiles: @MainActor (_ files: [StagedFile], _ into: String) -> Void
    /// The file downloaded into the app's caches; nil when it could not be. The collection moves or copies it where a
    /// drop or a paste asks for it.
    var download: @MainActor (FileItem) async -> URL?
    var edit: @MainActor (FileEdit) -> Void
    /// Whether the command can be done now (the Edit menu's state).
    var canEdit: @MainActor (FileEdit) -> Bool
    /// The Edit menu's title for it ("Undo Move"); nil: the plain one.
    var editTitle: @MainActor (FileEdit) -> String?
    /// Whether the collection's pane is the one in use (FilesPage): another's selection is drawn in grey, so the
    /// pane the keys act on is plain (Kennt, 2026-10-30, a review: a 2-point line over the pane said too little).
    var active = true
    /// Raised to give the collection the keyboard: the pane beside passed it on (Tab).
    var keyboardRequest = 0
}

/// What passes the editing commands on to the file manager: a table's coordinator, the icon view's keyboard.
@MainActor protocol FilesEditing: AnyObject {
    func edit(_ edit: FileEdit)
    func canEdit(_ edit: FileEdit) -> Bool
    func editTitle(_ edit: FileEdit) -> String?
}

#if os(iOS)
/// A collection's undo manager on the iPad: the file manager's undo history as UIKit's Edit menu, Command-Z and the
/// undo gestures ask the first responder's `undoManager` for it (UIResponder has no undo action of its own). It
/// records nothing itself; every question goes to the file manager.
final class FilesUndoManager: UndoManager {
    private weak var target: (any FilesEditing)?

    init(target: (any FilesEditing)?) {
        self.target = target
        super.init()
    }

    override var canUndo: Bool { MainActor.assumeIsolated { target?.canEdit(.undo) ?? false } }
    override var canRedo: Bool { MainActor.assumeIsolated { target?.canEdit(.redo) ?? false } }
    override func undo() { MainActor.assumeIsolated { if target?.canEdit(.undo) == true { target?.edit(.undo) } } }
    override func redo() { MainActor.assumeIsolated { if target?.canEdit(.redo) == true { target?.edit(.redo) } } }
    override var undoMenuItemTitle: String { MainActor.assumeIsolated { target?.editTitle(.undo) } ?? "Undo" }
    override var redoMenuItemTitle: String { MainActor.assumeIsolated { target?.editTitle(.redo) } ?? "Redo" }
}
#endif

// MARK: - Typing a name

/// Typing a name, shared by every collection so they gather alike (SiliconDesk's TypeSelectRun,
/// CollectionWidgets.swift). A run starts with a letter or digit; the punctuation and spaces typed after it join it; a
/// pause of more than a second starts over, and then only a letter or digit starts a new one. Space is Quick Look's
/// unless a run is under way (`isTyping`), as in the Finder: "my file" selects by name. *Bug fixed in SiliconDesk
/// (2026-10-20):* its icon view took no spaces, so "my file" ran Quick Look at the space.
struct TypeSelectRun {
    /// The pause, in seconds, after which typing starts a new run.
    static let pause: TimeInterval = 1

    /// What the run has gathered so far ("" before the first letter or digit).
    private(set) var typed = ""
    private var last = Date.distantPast

    /// A run is under way at `now`: something was typed, at most a pause ago. Space then continues it.
    func isTyping(at now: Date) -> Bool { !typed.isEmpty && now.timeIntervalSince(last) <= Self.pause }

    /// Takes `characters` typed at `now` (without Command or Control: the caller checks the modifiers). Returns the run
    /// so far, or nil when they are not part of a name — punctuation or a space with no run under way — and are left
    /// to the collection's other keys.
    mutating func type(_ characters: String, at now: Date) -> String? {
        guard let ch = characters.first else { return nil }
        let continuing = isTyping(at: now)
        guard ch.isLetter || ch.isNumber || (continuing && (ch.isPunctuation || ch == " ")) else { return nil }
        if !continuing { typed = "" }
        typed += characters
        last = now
        return typed
    }

    /// The item a typed name selects, as the Finder picks it (sdfile.md §2): the first whose name starts so, else the
    /// first after it in name order, else the last.
    static func match(_ typed: String, in items: [FileItem]) -> FileItem? {
        let byName = items.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        if let starts = byName.first(where: {
            $0.name.range(of: typed, options: [.anchored, .caseInsensitive, .diacriticInsensitive]) != nil
        }) {
            return starts
        }
        return byName.first { $0.name.localizedStandardCompare(typed) == .orderedDescending } ?? byName.last
    }
}

// MARK: - Dragging out

enum FilesDrag {
    /// Whether an item of this app dropped where `host` is shown is taken as itself: one of that host, or of another
    /// place a pane opened, which the core copies there (03-FILES.md §2.1). Any other comes as its file.
    @MainActor static func takes(_ item: HostItem, on host: String) -> Bool {
        item.host == host || FilesModel.destination(of: item.host) != nil
    }

    /// Whether a drop of `items` where `host` is shown moves them: all of that host (another place's are copied).
    static func moves(_ items: [HostItem], on host: String) -> Bool {
        !items.isEmpty && items.allSatisfy { $0.host == host }
    }

    /// The host items a set of pasteboard items holds (one per item).
    static func hostItems(_ datas: [Data]) -> [HostItem] { datas.compactMap(HostItem.init(data:)) }

    /// An item provider for `item` on `host`: its file for other apps, downloaded only when it is dropped (so Photos
    /// gets the picture itself), then its host item for this app's own drops (see the file's notes for the order).
    @MainActor static func provider(for item: FileItem, host: String,
                                    download: @escaping @MainActor (FileItem) async -> URL?) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = item.name
        if !item.folder {
            provider.registerFileRepresentation(for: item.type, visibility: .all, openInPlace: false) { completion in
                let progress = Progress(totalUnitCount: 1)
                let handoff = PromisedFileHandoff(completion)
                Task { @MainActor in
                    let url = await download(item)
                    progress.completedUnitCount = 1
                    handoff.give(url)
                }
                return progress
            }
        }
        let data = HostItem(host: host, path: item.path).data
        provider.registerDataRepresentation(for: .hostItem, visibility: .ownProcess) { completion in
            completion(data, nil)
            return nil
        }
        return provider
    }

    /// The host item an item provider carries, when it is this app's.
    @MainActor static func hostItem(of provider: NSItemProvider) async -> HostItem? {
        guard provider.hasItemConformingToTypeIdentifier(UTType.hostItem.identifier) else { return nil }
        return await withCheckedContinuation { continuation in
            _ = provider.loadDataRepresentation(for: .hostItem) { data, _ in
                continuation.resume(returning: data.flatMap(HostItem.init(data:)))
            }
        }
    }

    /// What dropped providers bring: this app's items on `host` or another place a pane opened (`takes`), and the rest
    /// staged as files to upload.
    @MainActor static func split(_ providers: [NSItemProvider], host: String) async -> (items: [HostItem], files: [StagedFile]) {
        var items: [HostItem] = []
        var outside: [NSItemProvider] = []
        for provider in providers {
            if let item = await hostItem(of: provider), takes(item, on: host) {
                items.append(item)
            } else {
                outside.append(provider)
            }
        }
        let files = outside.isEmpty ? [] : await HostFiles.stage(outside)
        return (items, files)
    }

    /// A fresh folder in the app's caches for a file that came in (a promise received, a paste).
    static func freshFolder(_ kind: String) throws -> URL {
        let folder = HostFiles.cacheFolder(kind).appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Puts a downloaded file at `target`: moved when it can be (its cache folder is its own), else copied.
    static func place(_ downloaded: URL, at target: URL) throws {
        let manager = FileManager.default
        if manager.fileExists(atPath: target.path) { try manager.removeItem(at: target) }
        do {
            try manager.moveItem(at: downloaded, to: target)
        } catch {
            try manager.copyItem(at: downloaded, to: target)
        }
    }
}

/// The system's completion for a file promised by a drag, called once with the downloaded file. The system calls the
/// load handler on a queue of its own and takes the completion from any thread, which its type does not say.
final class PromisedFileHandoff: @unchecked Sendable {
    private let completion: (URL?, Bool, (any Error)?) -> Void

    init(_ completion: @escaping (URL?, Bool, (any Error)?) -> Void) {
        self.completion = completion
    }

    func give(_ url: URL?) {
        completion(url, false, url == nil ? CocoaError(.fileReadNoSuchFile) : nil)
    }
}

// MARK: - The clipboard

/// The device's clipboard for the file manager (see the file's notes).
@MainActor
enum FilesClipboard {
    /// Marks the clipboard items this app put there, so they are never taken for files copied elsewhere.
    static let ownType = "ai.calidalab.sdterm.host-copy"

    /// What this app put on the clipboard last, and the clipboard's change count after it: the items read back while
    /// the count is the same (an item provider's host item cannot be read back at once on the iPad).
    private static var written: (board: String, count: Int, items: [HostItem])?

    #if os(macOS)
    /// The pasteboard used; a private one in tests.
    static var pasteboard = NSPasteboard.general
    /// The providers of the files on the pasteboard now, kept until the next copy.
    private static var providers: [HostFileProvider] = []
    #endif

    /// Puts host items on the device's clipboard: each as a file fetched only when it is pasted where files go, as its
    /// host item, and all their paths as text, one per line.
    static func write(_ items: [FileItem], host: String, download: @escaping @MainActor (FileItem) async -> URL?) {
        let text = items.map(\.path).joined(separator: "\n")
        let hostItems = items.map { HostItem(host: host, path: $0.path) }
        #if os(macOS)
        providers = items.map { HostFileProvider(item: $0, download: download) }
        var entries: [NSPasteboardItem] = []
        for (index, item) in items.enumerated() {
            let entry = NSPasteboardItem()
            // A folder has no file to give (the file manager downloads files): its host item and path only.
            if !item.folder { entry.setDataProvider(providers[index], forTypes: [.fileURL]) }
            entry.setData(hostItems[index].data, forType: NSPasteboard.PasteboardType(UTType.hostItem.identifier))
            entry.setString("", forType: NSPasteboard.PasteboardType(ownType))
            // The paths travel on the first item (one string for the whole copy), as a terminal pastes them.
            if index == 0 { entry.setString(text, forType: .string) }
            entries.append(entry)
        }
        pasteboard.clearContents()
        pasteboard.writeObjects(entries)
        written = (pasteboard.name.rawValue, pasteboard.changeCount, hostItems)
        #else
        var list = items.map { FilesDrag.provider(for: $0, host: host, download: download) }
        let paths = NSItemProvider(object: text as NSString)
        paths.registerDataRepresentation(forTypeIdentifier: ownType, visibility: .ownProcess) { done in
            done(Data(), nil)
            return nil
        }
        list.append(paths)
        UIPasteboard.general.setItemProviders(list, localOnly: false, expirationDate: nil)
        written = (UIPasteboard.general.name.rawValue, UIPasteboard.general.changeCount, hostItems)
        #endif
    }

    /// This app's items on the clipboard; [] when it holds none.
    static func hostItems() -> [HostItem] {
        #if os(macOS)
        if let written, written.board == pasteboard.name.rawValue, written.count == pasteboard.changeCount {
            return written.items
        }
        let type = NSPasteboard.PasteboardType(UTType.hostItem.identifier)
        return FilesDrag.hostItems((pasteboard.pasteboardItems ?? []).compactMap { $0.data(forType: type) })
        #else
        if let written, written.count == UIPasteboard.general.changeCount { return written.items }
        return []
        #endif
    }

    /// The absolute paths in the clipboard's text, one per line (a path copied in a terminal pastes as a copy on the
    /// host).
    static func paths() -> [String] {
        #if os(macOS)
        let text = pasteboard.string(forType: .string) ?? ""
        #else
        guard UIPasteboard.general.hasStrings else { return [] }
        let text = UIPasteboard.general.string ?? ""
        #endif
        return text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { $0.hasPrefix("/") }
    }

    /// Files on the clipboard copied elsewhere (the Finder, Files), staged for an upload: text and links are not files,
    /// they paste as text; this app's own copies are paths, not files to upload.
    static func files() async -> [StagedFile] {
        #if os(macOS)
        guard pasteboard.types?.contains(NSPasteboard.PasteboardType(ownType)) != true else { return [] }
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.map { StagedFile(url: $0, name: $0.lastPathComponent, isCopy: false) }
        #else
        let providers = UIPasteboard.general.itemProviders
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(ownType) }) { return [] }
        let files = providers.filter { provider in
            let types = provider.registeredTypeIdentifiers.compactMap(UTType.init)
            return !types.isEmpty && !types.contains { $0.conforms(to: .text) || $0.conforms(to: .url) }
        }
        return await HostFiles.stage(files)
        #endif
    }

    /// The clipboard holds files copied elsewhere, judged by its types alone (on the iPad, reading what it holds asks
    /// the user first).
    static var hasFiles: Bool {
        #if os(macOS)
        let types = pasteboard.types ?? []
        return !types.contains(NSPasteboard.PasteboardType(ownType)) && types.contains(.fileURL)
        #else
        let board = UIPasteboard.general
        guard written?.count != board.changeCount else { return false }
        return board.types.compactMap(UTType.init).contains { type in
            type.conforms(to: .fileURL) || (type.conforms(to: .data) && !type.conforms(to: .text) && !type.conforms(to: .url))
        }
        #endif
    }
}

#if os(macOS)
/// One copied host file on the pasteboard (SiliconDesk's HostFileProvider): asked for its file URL (by the Finder
/// pasting it), it downloads the file and answers with where it landed. The Finder waits on the pasteboard meanwhile,
/// so the download runs while this waits in the run loop, up to `limit`. A download that cannot start (no connection)
/// fails at once, so the Finder does not wait the whole limit (SiliconDesk's evidence, sdfile.md §2).
@MainActor
final class HostFileProvider: NSObject, NSPasteboardItemDataProvider {
    let item: FileItem
    private let download: @MainActor (FileItem) async -> URL?
    /// Where the file was downloaded to, once it was: a second paste takes the same copy.
    private var fetched: URL?
    /// The longest a paste waits for a file, seconds.
    static let limit: TimeInterval = 600

    init(item: FileItem, download: @escaping @MainActor (FileItem) async -> URL?) {
        self.item = item
        self.download = download
    }

    nonisolated func pasteboard(_ pasteboard: NSPasteboard?, item: NSPasteboardItem,
                                provideDataForType type: NSPasteboard.PasteboardType) {
        nonisolated(unsafe) let item = item  // called on the main thread, where the pasteboard asks
        MainActor.assumeIsolated {
            guard type == .fileURL, let url = fetch() else { return }
            item.setString(url.absoluteString, forType: .fileURL)
        }
    }

    private func fetch() -> URL? {
        if let fetched, FileManager.default.fileExists(atPath: fetched.path) { return fetched }
        // Asked from inside a task on the main actor (this app reading its own clipboard from async code), the run
        // loop below could never run the download, which needs the main actor that task holds: it would wait the whole
        // limit for nothing. The Finder's paste comes through the run loop, outside any task.
        guard withUnsafeCurrentTask(body: { $0 == nil }) else {
            NSLog("sdTerm: a copied file was asked for from inside a task; it cannot be downloaded there")
            return nil
        }
        var result: URL?
        var finished = false
        let download = download, item = item
        Task { @MainActor in
            result = await download(item)
            finished = true
        }
        let deadline = Date().addingTimeInterval(Self.limit)
        while !finished, Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        fetched = result
        return result
    }
}
#endif

// MARK: - Drop targets outside the collections

extension View {
    /// Makes the view take this app's items of `host` dropped on it (the sidebar's places, the path bar's steps):
    /// `perform` gets them, with `copy` when Option is held (the Mac; never on the iPad and iPhone). It is outlined in
    /// `tint` while a drag it takes is over it. Anything else (files of other apps, another host's items) is refused.
    func hostItemDrop(host: String, perform: @escaping @MainActor ([HostItem], _ copy: Bool) -> Void) -> some View {
        modifier(HostItemDropTarget(host: host, perform: perform))
    }
}

private struct HostItemDropTarget: ViewModifier {
    let host: String
    let perform: @MainActor ([HostItem], Bool) -> Void
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(SD.tint, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.hostItem, .item],
                    delegate: HostItemDropDelegate(host: host, perform: perform, targeted: $targeted))
    }
}

/// A drop of this app's items. On the Mac they come off the drag's pasteboard: every drag out of a collection there is
/// AppKit's (FilesTableMac.swift, FilesGrid.swift), and SiliconDesk found SwiftUI handing such a drag to its drop
/// targets as the promised file alone, without the host item (sdfile.md §2). On the iPad and iPhone off the item
/// providers, which UIKit carries as they are.
private struct HostItemDropDelegate: DropDelegate {
    let host: String
    let perform: @MainActor ([HostItem], Bool) -> Void
    let targeted: Binding<Bool>

    #if os(macOS)
    private var dragged: [HostItem] {
        let host = host
        return MainActor.assumeIsolated {
            let type = NSPasteboard.PasteboardType(UTType.hostItem.identifier)
            return FilesDrag.hostItems((NSPasteboard(name: .drag).pasteboardItems ?? []).compactMap { $0.data(forType: type) })
                .filter { FilesDrag.takes($0, on: host) }
        }
    }
    #endif

    func validateDrop(info: DropInfo) -> Bool {
        #if os(macOS)
        return !dragged.isEmpty
        #else
        return info.hasItemsConforming(to: [.hostItem])
        #endif
    }

    func dropEntered(info: DropInfo) { targeted.wrappedValue = validateDrop(info: info) }
    func dropExited(info: DropInfo) { targeted.wrappedValue = false }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        #if os(macOS)
        let moves = FilesDrag.moves(dragged, on: host)
        return DropProposal(operation: moves && !NSEvent.modifierFlags.contains(.option) ? .move : .copy)
        #else
        return DropProposal(operation: .move)
        #endif
    }

    func performDrop(info: DropInfo) -> Bool {
        targeted.wrappedValue = false
        let (host, perform) = (host, perform)
        #if os(macOS)
        let items = dragged
        guard !items.isEmpty else { return false }
        let copy = NSEvent.modifierFlags.contains(.option)
        MainActor.assumeIsolated { perform(items, copy) }
        return true
        #else
        let providers = info.itemProviders(for: [.hostItem])
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            var items: [HostItem] = []
            for provider in providers {
                if let item = await FilesDrag.hostItem(of: provider), FilesDrag.takes(item, on: host) { items.append(item) }
            }
            if !items.isEmpty { perform(items, false) }
        }
        return true
        #endif
    }
}
