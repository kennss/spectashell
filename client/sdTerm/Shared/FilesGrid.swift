//
//  @file        FilesGrid.swift
//  @description The file manager's icon view (Docs/design/03-FILES.md §2, after SiliconDesk's sdfile): a folder's items
//               as tiles — a picture's thumbnail, or its icon, over its name — in lines from the left; selection by
//               click or tap (Command and Shift extend it), opening by a double click, the items' menu, dragging items
//               out, dropping items onto folder tiles or the view, and the keyboard and the Edit menu's commands while
//               it holds the keyboard.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Widgets/CollectionWidgets.swift on 2026-10-24
//  (the IconGrid, GridTile, TileDrag, TileDragAnchor, TileDragSource) and DragAndDrop.swift (MacDrop). Changed: it
//  shows FileItems; the keyboard is a responder of its own (FilesGridKeys) rather than SwiftUI's focus, as the tables'
//  is, so the Edit menu's commands reach it the same way; a tile pressed in the selection drags the whole selection,
//  as the tables' rows do.
//
//  Tiles: as many fixed columns as the width holds, from the left (an adaptive grid centres its tiles). The thumbnail
//  is the file manager's (`thumbnail`, read in the tile's body: its cache fetches on the first read and is observed).
//
//  Dragging on the Mac is AppKit's (SiliconDesk's TileDrag, sdfile.md §2): a dragging session with the tables' writer
//  (FileDragWriter) started from the drag's own event once SwiftUI sees the drag begin. With SwiftUI's onDrag
//  SiliconDesk found a picture dragged to the Finder arriving as "name.jpg.jpeg" (the Finder adding the type's
//  extension to the provider's name), quitting after such a drag hanging (the provider's file loading on the main actor
//  that terminate was waiting on), and its drop on a folder tile being taken as a file to upload, not a move. Drops on
//  the Mac read the drag's pasteboard (FilesDrop), since SwiftUI hands an AppKit drag over as its promised file alone.
//  On the iPad and iPhone a tile is dragged as its item provider (FilesDrag.provider), which UIKit carries as it is.
//
//  The keyboard (FilesGridKeys, behind the tiles, never hit): a click or tap on the view gives it the keyboard. The
//  arrows move the selection by a tile or a line (with Shift they extend it), Return and Command-Down open, Space is
//  Quick Look's (not while a name is typed), Command-Delete moves to the Trash, the page's keys are FileShortcut's,
//  letters select by name; Copy, Cut, Paste, Select All, Undo and Redo (and on the Mac New Folder and Move Item Here)
//  are its responder methods, validated by the file manager, as the tables' are. Its selection is grey while its pane
//  is not the one in use.
//

import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import GameController
import UIKit
#endif

struct FilesGrid: View {
    let items: [FileItem]
    @Binding var selection: Set<String>
    /// The host shown (ConnectModel.key of its destination): items of this app on it are moved, not uploaded.
    let host: String
    /// The folder shown, where items dropped between the tiles go.
    let folder: String
    let actions: FilesCollectionActions
    /// An item's thumbnail; nil: its icon.
    let thumbnail: (FileItem) -> Image?

    @State private var anchor: Int?
    @State private var columns = 1
    @State private var keys = FilesGridKeys()
    @State private var backgroundTargeted = false

    /// A tile's width and the space between and around tiles, points.
    static let tileWidth: CGFloat = 100
    static let gap: CGFloat = 8

    init(items: [FileItem], selection: Binding<Set<String>>, host: String, folder: String,
         actions: FilesCollectionActions, thumbnail: @escaping (FileItem) -> Image?) {
        self.items = items
        _selection = selection
        self.host = host
        self.folder = folder
        self.actions = actions
        self.thumbnail = thumbnail
    }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(Self.tileWidth), spacing: Self.gap, alignment: .top),
                                         count: Self.columns(in: geometry.size.width)),
                          alignment: .leading, spacing: Self.gap) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        tile(item, index: index)
                    }
                }
                .padding(Self.gap)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .contentShape(Rectangle())
            .onTapGesture {
                keys.focus()
                if !selection.isEmpty { selection = [] }
            }
            .contextMenu { FileMenu(entries: actions.menu([])) }
            .background { FilesGridKeyCatcher(keys: keys) }
            .overlay {
                if backgroundTargeted {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(SD.tint, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .modifier(FilesDropTarget(host: host, into: folder, excluding: nil, actions: actions,
                                      targeted: $backgroundTargeted))
            .onAppear { columns = Self.columns(in: geometry.size.width) }
            .onChange(of: geometry.size.width) { _, width in columns = Self.columns(in: width) }
        }
        .onAppear { keys.grid = self.handler }
        .onChange(of: items) { keys.grid = self.handler }
        .onChange(of: selection) { keys.grid = self.handler }
        .onChange(of: columns) { keys.grid = self.handler }
        .onChange(of: anchor) { keys.grid = self.handler }
        .onChange(of: actions.active) { keys.grid = self.handler }
        // Tab in the pane beside: the keyboard here.
        .onChange(of: actions.keyboardRequest) {
            keys.grid = self.handler
            keys.focus()
        }
    }

    /// Tiles per line in a grid `width` points wide.
    static func columns(in width: CGFloat) -> Int {
        max(1, Int((width - gap) / (tileWidth + gap)))
    }

    private func tile(_ item: FileItem, index: Int) -> some View {
        FilesGridTile(item: item, selected: selection.contains(item.id), active: actions.active, thumbnail: thumbnail(item),
                      host: host, actions: actions, dragged: { pressed(item) })
            .simultaneousGesture(TapGesture(count: 2).onEnded { actions.open(pressed(item)) })
            .simultaneousGesture(TapGesture().onEnded { click(index) })
            .contextMenu { FileMenu(entries: actions.menu(pressed(item))) }
            .modifier(FilesDropTarget(host: host, into: item.folder ? item.path : nil, excluding: item.path,
                                      actions: actions, targeted: nil))
    }

    /// The items a press on `item` acts on: the selection when it holds the item, else the item alone.
    private func pressed(_ item: FileItem) -> [FileItem] {
        selection.contains(item.id) ? items.filter { selection.contains($0.id) } : [item]
    }

    /// A click on tile `index`: it alone, or with Command toggled in or out, or with Shift the range from the anchor.
    private func click(_ index: Int) {
        keys.focus()
        guard index < items.count else { return }
        let id = items[index].id
        let (toggling, extending) = Self.modifiers()
        if toggling {
            selection = selection.contains(id) ? selection.subtracting([id]) : selection.union([id])
        } else if extending, let anchor, anchor < items.count {
            selection = Set(items[min(anchor, index)...max(anchor, index)].map(\.id))
            return
        } else {
            selection = [id]
        }
        anchor = index
    }

    /// Command (toggle) and Shift (extend) held now: the Mac's event flags, the iPad's hardware keyboard.
    private static func modifiers() -> (toggling: Bool, extending: Bool) {
        #if os(macOS)
        let flags = NSEvent.modifierFlags
        return (flags.contains(.command), flags.contains(.shift))
        #else
        guard let keyboard = GCKeyboard.coalesced?.keyboardInput else { return (false, false) }
        func held(_ codes: [GCKeyCode]) -> Bool { codes.contains { keyboard.button(forKeyCode: $0)?.isPressed == true } }
        return (held([.leftGUI, .rightGUI]), held([.leftShift, .rightShift]))
        #endif
    }

    // MARK: The keyboard

    /// What the keyboard does to this grid as it is now.
    private var handler: FilesGridKeys.Grid {
        let items = items, columns = columns, actions = actions, selection = $selection, anchor = $anchor
        return FilesGridKeys.Grid(
            actions: actions,
            selected: { items.filter { selection.wrappedValue.contains($0.id) } },
            step: { dx, dy, extending in
                guard !items.isEmpty else { return }
                let rows = items.indices.filter { selection.wrappedValue.contains(items[$0].id) }
                let delta = dx + dy * columns
                let from = delta > 0 ? (rows.max() ?? -1) : (rows.min() ?? items.count)
                let to = min(max(from + delta, 0), items.count - 1)
                if extending, let start = anchor.wrappedValue, start < items.count {
                    selection.wrappedValue = Set(items[min(start, to)...max(start, to)].map(\.id))
                } else {
                    selection.wrappedValue = [items[to].id]
                    anchor.wrappedValue = to
                }
            },
            typed: { typed in
                guard let match = TypeSelectRun.match(typed, in: items), let index = items.firstIndex(of: match) else { return }
                selection.wrappedValue = [match.id]
                anchor.wrappedValue = index
            })
    }
}

/// One tile: the thumbnail or the icon over the name (up to two lines), on `tintSoft` with the name in `tint` while
/// selected; dragged out as its item (AppKit's session on the Mac).
private struct FilesGridTile: View {
    let item: FileItem
    let selected: Bool
    /// Whether its pane is the one in use: the selection in the tint, else in grey (FilesCollectionActions.active).
    let active: Bool
    let thumbnail: Image?
    let host: String
    let actions: FilesCollectionActions
    /// The items a drag from this tile carries.
    let dragged: () -> [FileItem]

    var body: some View {
        VStack(spacing: 6) {
            Group {
                if let thumbnail {
                    thumbnail.resizable().scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    FileIcon(item: item, size: 56)
                }
            }
            .frame(width: 72, height: 72)
            Text(item.name)
                .font(.system(size: 12))
                .foregroundStyle(selected && active ? SD.tint : (item.broken ? SD.faint : SD.text))
                .fontWeight(selected ? .medium : .regular)
                .multilineTextAlignment(.center)
                .lineLimit(2).truncationMode(.middle)
                .frame(maxWidth: .infinity)
        }
        .padding(6)
        .frame(width: FilesGrid.tileWidth)
        .background {
            if selected { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(active ? SD.tintSoft : SD.sel) }
        }
        .contentShape(Rectangle())
        .help(item.link ? "Links to \(item.linkTarget)" : item.name)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
        .accessibilityIdentifier("files.tile.\(item.name)")
        #if os(macOS)
        .modifier(TileDrag(items: dragged, host: host, download: actions.download))
        #else
        .onDrag { FilesDrag.provider(for: item, host: host, download: actions.download) }
        #endif
    }
}

// MARK: - Drops

/// Makes a view take drops into folder `into` (nil: it takes none): this app's items on the host shown move there
/// (copied with Option on the Mac), anything else is uploaded. An item dropped onto itself (`excluding`) is left out.
private struct FilesDropTarget: ViewModifier {
    let host: String
    let into: String?
    let excluding: String?
    let actions: FilesCollectionActions
    /// Set while a drag is over it; nil: the view draws nothing for it.
    let targeted: Binding<Bool>?
    @State private var over = false

    func body(content: Content) -> some View {
        if let into {
            content
                .overlay {
                    if over && targeted == nil {
                        RoundedRectangle(cornerRadius: 8).strokeBorder(SD.tint, lineWidth: 2).allowsHitTesting(false)
                    }
                }
                .onDrop(of: [.hostItem, .fileURL, .item],
                        delegate: FilesDropDelegate(host: host, into: into, excluding: excluding, actions: actions,
                                                    over: Binding(get: { over }, set: { over = $0; targeted?.wrappedValue = $0 })))
        } else {
            content
        }
    }
}

/// A drop on a tile or the grid. On the Mac this app's items and files come off the drag's pasteboard (FilesDrop); on
/// the iPad and iPhone off the drop's item providers.
private struct FilesDropDelegate: DropDelegate {
    let host: String
    let into: String
    let excluding: String?
    let actions: FilesCollectionActions
    let over: Binding<Bool>

    func validateDrop(info: DropInfo) -> Bool {
        #if os(macOS)
        let (host, excluding) = (host, excluding)
        return MainActor.assumeIsolated {
            let drop = FilesDrop.read(NSPasteboard(name: .drag), host: host)
            return !drop.isEmpty && !(drop.items.count == 1 && drop.items[0].path == excluding)
        }
        #else
        return info.hasItemsConforming(to: [.hostItem, .item])
        #endif
    }

    func dropEntered(info: DropInfo) { over.wrappedValue = true }
    func dropExited(info: DropInfo) { over.wrappedValue = false }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        #if os(macOS)
        let host = host
        let moves = MainActor.assumeIsolated { FilesDrag.moves(FilesDrop.read(NSPasteboard(name: .drag), host: host).items, on: host) }
        return DropProposal(operation: moves && !NSEvent.modifierFlags.contains(.option) ? .move : .copy)
        #else
        return DropProposal(operation: info.hasItemsConforming(to: [.hostItem]) ? .move : .copy)
        #endif
    }

    func performDrop(info: DropInfo) -> Bool {
        over.wrappedValue = false
        let (host, into, excluding, actions) = (host, into, excluding, actions)
        #if os(macOS)
        return MainActor.assumeIsolated {
            var drop = FilesDrop.read(NSPasteboard(name: .drag), host: host)
            drop.items.removeAll { $0.path == excluding }
            guard !drop.isEmpty else { return false }
            FilesDrop.deliver(drop, into: into, copy: NSEvent.modifierFlags.contains(.option), actions: actions)
            return true
        }
        #else
        let providers = info.itemProviders(for: [.hostItem, .item])
        guard !providers.isEmpty else { return false }
        Task { @MainActor in
            let (items, files) = await FilesDrag.split(providers, host: host)
            let moving = items.filter { $0.path != excluding }
            if !moving.isEmpty { actions.dropItems(moving, into, false) }
            if !files.isEmpty { actions.dropFiles(files, into) }
        }
        return true
        #endif
    }
}

// MARK: - The keyboard

/// The grid's keyboard: the responder behind its tiles (FilesGridKeyCatcher) and what it does to the grid as it is
/// now (`grid`, set by the view each time its items, selection or columns change).
@MainActor final class FilesGridKeys: FilesEditing {
    struct Grid {
        let actions: FilesCollectionActions
        let selected: @MainActor () -> [FileItem]
        /// Moves the selection by tiles across and lines down; with Shift it extends.
        let step: @MainActor (_ dx: Int, _ dy: Int, _ extending: Bool) -> Void
        /// A name typed so far.
        let typed: @MainActor (String) -> Void
    }

    var grid: Grid?
    #if os(macOS)
    weak var view: NSView?
    #else
    weak var view: UIView?
    #endif
    private var typeSelect = TypeSelectRun()

    /// Gives the grid the keyboard.
    func focus() {
        guard let view else { return }
        #if os(macOS)
        if view.window?.firstResponder !== view { view.window?.makeFirstResponder(view) }
        #else
        if !view.isFirstResponder { view.becomeFirstResponder() }
        #endif
    }

    enum Key { case left, right, up, down, open, space, trash, other(String) }

    /// A key pressed: true when the grid took it.
    func press(_ key: Key, shift: Bool) -> Bool {
        guard let grid else { return false }
        let now = Date()
        switch key {
        case .left: grid.step(-1, 0, shift)
        case .right: grid.step(1, 0, shift)
        case .up: grid.step(0, -1, shift)
        case .down: grid.step(0, 1, shift)
        case .open:
            let selected = grid.selected()
            if !selected.isEmpty { grid.actions.open(selected) }
        case .space:
            if typeSelect.isTyping(at: now) {
                guard let typed = typeSelect.type(" ", at: now) else { return false }
                grid.typed(typed)
            } else {
                let selected = grid.selected()
                if !selected.isEmpty { grid.actions.quickLook(selected) }
            }
        case .trash: edit(.trash)
        case .other(let characters):
            guard let typed = typeSelect.type(characters, at: now) else { return false }
            grid.typed(typed)
        }
        return true
    }

    func edit(_ edit: FileEdit) {
        guard let grid, grid.actions.canEdit(edit) else { return }
        grid.actions.edit(edit)
    }

    func canEdit(_ edit: FileEdit) -> Bool { grid?.actions.canEdit(edit) ?? false }

    func editTitle(_ edit: FileEdit) -> String? { grid?.actions.editTitle(edit) }
}

#if os(macOS)
/// The responder behind the grid's tiles: never hit (clicks reach the tiles), it holds the keyboard once the grid is
/// clicked, and passes the keys and the Edit menu's commands to FilesGridKeys.
private struct FilesGridKeyCatcher: NSViewRepresentable {
    let keys: FilesGridKeys

    func makeNSView(context: Context) -> KeyView {
        let view = KeyView()
        view.keys = keys
        keys.view = view
        return view
    }

    func updateNSView(_ view: KeyView, context: Context) {
        view.keys = keys
        keys.view = view
    }

    final class KeyView: NSView, NSUserInterfaceValidations {
        var keys: FilesGridKeys?

        override var acceptsFirstResponder: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func keyDown(with event: NSEvent) {
            guard let keys else { return super.keyDown(with: event) }
            // The page's keys (FileShortcut), when they can act.
            if let page = FileShortcut(event)?.edit, keys.canEdit(page) {
                keys.edit(page)
                return
            }
            let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            let plain = flags.isDisjoint(with: [.command, .control, .option])
            let shift = flags.contains(.shift)
            let key: FilesGridKeys.Key?
            switch event.keyCode {
            case 123 where plain: key = .left
            case 124 where plain: key = .right
            case 126 where plain: key = .up
            case 125 where plain: key = .down
            case 125 where flags.contains(.command): key = .open  // Command-Down
            case 36 where plain, 76 where plain: key = .open  // Return, Enter
            case 49 where plain: key = .space
            case 51 where flags.contains(.command): key = .trash  // Command-Delete
            default:
                key = flags.isDisjoint(with: [.command, .control]) ? event.characters.map { .other($0) } : nil
            }
            if let key, keys.press(key, shift: shift) { return }
            super.keyDown(with: event)
        }

        @objc func copy(_ sender: Any?) { keys?.edit(.copy) }
        @objc func cut(_ sender: Any?) { keys?.edit(.cut) }
        @objc func paste(_ sender: Any?) { keys?.edit(.paste) }
        override func selectAll(_ sender: Any?) { keys?.edit(.selectAll) }
        @objc func delete(_ sender: Any?) { keys?.edit(.trash) }
        @objc func undo(_ sender: Any?) { keys?.edit(.undo) }
        @objc func redo(_ sender: Any?) { keys?.edit(.redo) }
        @objc func newFolder(_ sender: Any?) { keys?.edit(.newFolder) }
        @objc func pasteMoving(_ sender: Any?) { keys?.edit(.pasteMoving) }

        func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
            let edit: FileEdit? = switch item.action {
            case #selector(newFolder(_:)): .newFolder
            case #selector(pasteMoving(_:)): .pasteMoving
            case #selector(copy(_:)): .copy
            case #selector(cut(_:)): .cut
            case #selector(paste(_:)): .paste
            case #selector(selectAll(_:)): .selectAll
            case #selector(delete(_:)): .trash
            case #selector(undo(_:)): .undo
            case #selector(redo(_:)): .redo
            default: nil
            }
            guard let edit, let keys else { return true }
            if let menuItem = item as? NSMenuItem, edit == .undo || edit == .redo {
                menuItem.title = keys.editTitle(edit) ?? (edit == .undo ? "Undo" : "Redo")
            }
            return keys.canEdit(edit)
        }
    }
}

/// A tile dragged on the Mac (SiliconDesk's TileDrag; see the file's notes): an AppKit dragging session with the
/// tables' writer, started from the drag's own event once SwiftUI sees the drag begin. SwiftUI keeps the hit-testing
/// and the tile's clicks.
private struct TileDrag: ViewModifier {
    let items: () -> [FileItem]
    let host: String
    let download: @MainActor (FileItem) async -> URL?
    @State private var source = TileDragSource()

    func body(content: Content) -> some View {
        content
            .background { TileDragAnchor(source: source) }
            .gesture(DragGesture(minimumDistance: 4).onChanged { _ in
                source.begin(items(), host: host, download: download)
            })
    }
}

/// The view a tile's dragging session starts from: the tile's place, never hit (clicks reach the tile).
private struct TileDragAnchor: NSViewRepresentable {
    let source: TileDragSource

    func makeNSView(context: Context) -> AnchorView {
        let view = AnchorView()
        source.view = view
        return view
    }

    func updateNSView(_ view: AnchorView, context: Context) { source.view = view }

    final class AnchorView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Starts and follows one tile's dragging session. `begin` is called for every move of SwiftUI's drag gesture; only the
/// first, a mouse-dragged event in the tile's window, starts a session, and the next starts after it ended.
@MainActor private final class TileDragSource: NSObject, NSDraggingSource {
    weak var view: NSView?
    private var dragging = false

    func begin(_ items: [FileItem], host: String, download: @escaping @MainActor (FileItem) async -> URL?) {
        guard !dragging, !items.isEmpty, let view, let window = view.window, let event = NSApp.currentEvent,
              event.type == .leftMouseDragged, event.window === window else { return }
        dragging = true
        let picture = picture(of: view)
        let dragged = items.enumerated().map { index, item in
            let drag = NSDraggingItem(pasteboardWriter: FileDragWriter.writer(for: item, host: host, download: download))
            // The others follow the tile pressed, a little apart.
            drag.setDraggingFrame(view.bounds.offsetBy(dx: CGFloat(index) * 6, dy: CGFloat(index) * -6), contents: picture)
            return drag
        }
        view.beginDraggingSession(with: dragged, event: event, source: self)
    }

    /// This app's views move an item (or copy it, with Option); other apps copy the file.
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        context == .withinApplication ? [.move, .copy, .generic] : .copy
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        dragging = false
    }

    /// The tile as the window draws it.
    private func picture(of view: NSView) -> NSImage? {
        guard let content = view.window?.contentView else { return nil }
        let rect = view.convert(view.bounds, to: content)
        guard let rep = content.bitmapImageRepForCachingDisplay(in: rect) else { return nil }
        content.cacheDisplay(in: rect, to: rep)
        let image = NSImage(size: rect.size)
        image.addRepresentation(rep)
        return image
    }
}
#else
/// The responder behind the grid's tiles (see the Mac's): it holds the keyboard once the grid is tapped, and passes
/// the keys and the Edit menu's commands to FilesGridKeys; Undo and Redo through its undo manager (FilesUndoManager).
private struct FilesGridKeyCatcher: UIViewRepresentable {
    let keys: FilesGridKeys

    func makeUIView(context: Context) -> KeyView {
        let view = KeyView()
        view.keys = keys
        keys.view = view
        return view
    }

    func updateUIView(_ view: KeyView, context: Context) {
        view.keys = keys
        keys.view = view
    }

    final class KeyView: UIView {
        var keys: FilesGridKeys?
        private lazy var undo = FilesUndoManager(target: keys)

        override var canBecomeFirstResponder: Bool { true }
        override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? { nil }
        override var undoManager: UndoManager? { undo }

        override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
            let unhandled = presses.filter { press in
                guard let keys, let key = press.key else { return true }
                // The page's keys (FileShortcut), when they can act.
                if let page = FileShortcut(key)?.edit, keys.canEdit(page) {
                    keys.edit(page)
                    return false
                }
                let flags = key.modifierFlags
                let plain = flags.isDisjoint(with: [.command, .control, .alternate])
                let shift = flags.contains(.shift)
                let mapped: FilesGridKeys.Key?
                switch key.keyCode {
                case .keyboardLeftArrow where plain: mapped = .left
                case .keyboardRightArrow where plain: mapped = .right
                case .keyboardUpArrow where plain: mapped = .up
                case .keyboardDownArrow where plain: mapped = .down
                case .keyboardDownArrow where flags.contains(.command): mapped = .open
                case .keyboardReturnOrEnter where plain, .keypadEnter where plain: mapped = .open
                case .keyboardSpacebar where plain: mapped = .space
                case .keyboardDeleteOrBackspace where flags.contains(.command): mapped = .trash
                default: mapped = flags.isDisjoint(with: [.command, .control]) ? .other(key.characters) : nil
                }
                guard let mapped else { return true }
                return !keys.press(mapped, shift: shift)
            }
            if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
        }

        override func copy(_ sender: Any?) { keys?.edit(.copy) }
        override func cut(_ sender: Any?) { keys?.edit(.cut) }
        override func paste(_ sender: Any?) { keys?.edit(.paste) }
        override func selectAll(_ sender: Any?) { keys?.edit(.selectAll) }
        override func delete(_ sender: Any?) { keys?.edit(.trash) }

        override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
            let edit: FileEdit? = switch action {
            case #selector(copy(_:)): .copy
            case #selector(cut(_:)): .cut
            case #selector(paste(_:)): .paste
            case #selector(selectAll(_:)): .selectAll
            case #selector(delete(_:)): .trash
            default: nil
            }
            if let edit { return keys?.canEdit(edit) ?? false }
            return super.canPerformAction(action, withSender: sender)
        }
    }
}
#endif
