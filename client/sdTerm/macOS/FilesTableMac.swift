//
//  @file        FilesTableMac.swift
//  @description The file manager's table on the Mac (Docs/design/03-FILES.md §2): an AppKit table view of a folder's
//               items, a search's or the Trash's, whose cells draw SwiftUI content (FileCell) — selection, opening, the
//               items' menu, sorting by the header, dragging items out, dropping items in, typing a name, Quick Look's
//               Space, and the Edit menu's commands while it holds the keyboard.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Widgets/NativeCollection.swift on 2026-10-24
//  (CollectionTableView, CollectionRowView, CollectionCellView, PassiveHostingView, HostItemDrag, HostFileSource).
//  Changed: it shows FileItems, not a widget tree's rows; one kind (a table) with sdTerm's columns (FilesColumns);
//  drawn in sdTerm's colours (design README §5); the Edit menu's commands are the table's own responder methods,
//  not SiliconDesk's DeskEditing; uploads and moves are the file manager's (FilesCollectionActions).
//
//  Why AppKit and not SwiftUI's Table (SiliconDesk's evidence, macOS 27): a Table dragged the row under the pointer
//  where the drag was recognised, some points past the press — a drag started near a row's lower edge moved the file
//  below it — a quick drag left the table without dragging at all, and only one row was ever dragged; TableRow's drop
//  destination crashed when a folder lost rows during a drag (index out of range); and the table did not take the
//  keyboard when clicked, so Space, Return and the Edit menu never reached it.
//
//  Rows are numbered by index. A new set of items reloads nothing: a new count adds or removes rows at the end, and
//  the cells the table has show their row's new item in place (SiliconDesk found a reload per update made every cell
//  and measured its SwiftUI content again, which kept the main thread busy). The rows are one height, the design's
//  44 points, so no cell is measured.
//
//  Dragging out carries the rows pressed: the selection when the press was on a selected row, else that row
//  (`beginDraggingSession`, SiliconDesk's fix: AppKit offers the rows under the pointer some way into the drag). A file
//  is a FileDragWriter — its host item for this app, a file promise for the Finder, downloaded when it is dropped and
//  named as the file is; a folder its host item alone. Dropping in: this app's items on the same host, moved (copied
//  with Option); files of the Mac, or promised by another app, staged and uploaded — onto a folder row (not one of the
//  items dragged) into that folder, anywhere else into the folder shown.
//
//  The keyboard: Return and Command-Down open, Space is Quick Look's (not while a name is typed), Command-Delete moves
//  to the Trash, the page's own keys are FileShortcut's (Tab to the pane beside, the copies and moves across, F5 to
//  F8), letters select by name (TypeSelectRun; AppKit's own type-select is off). The Edit menu's New Folder and Move
//  Item Here are the table's responder methods too. Its selection is drawn grey while its pane is not the one in use
//  (FilesCollectionActions.active). Copy, Cut, Paste, Select All,
//  Undo and Redo are the table's responder methods, validated by the actions, the Undo item titled after the change it
//  undoes — so they apply only while the table holds the keyboard, and a text field keeps its own.
//

#if os(macOS)
import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct FilesTable: NSViewRepresentable {
    let items: [FileItem]
    @Binding var selection: Set<String>
    @Binding var sort: FileSort
    @Binding var ascending: Bool
    let columns: FilesColumns
    /// The host shown (ConnectModel.key of its destination): items of this app on it are moved, not uploaded.
    let host: String
    /// The user's home there, for paths written from it.
    let home: String
    /// The folder shown, where items dropped between or below the rows go.
    let folder: String
    let actions: FilesCollectionActions

    init(items: [FileItem], selection: Binding<Set<String>>, sort: Binding<FileSort>, ascending: Binding<Bool>,
         columns: FilesColumns, host: String, home: String, folder: String, actions: FilesCollectionActions) {
        self.items = items
        _selection = selection
        _sort = sort
        _ascending = ascending
        self.columns = columns
        self.host = host
        self.home = home
        self.folder = folder
        self.actions = actions
    }

    func makeCoordinator() -> FilesTableCoordinator { FilesTableCoordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let coordinator = context.coordinator
        let table = FilesTableView()
        table.dataSource = coordinator
        table.delegate = coordinator
        table.target = coordinator
        table.doubleAction = #selector(FilesTableCoordinator.doubleClicked)
        table.style = .plain
        table.usesAutomaticRowHeights = false
        table.rowHeight = FilesTableCoordinator.rowHeight
        table.allowsTypeSelect = false
        table.allowsColumnReordering = false
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.intercellSpacing = NSSize(width: 14, height: 0)
        table.gridStyleMask = []
        table.selectionHighlightStyle = .regular
        table.backgroundColor = NSColor(SD.card)
        table.setDraggingSourceOperationMask([.copy, .move, .generic], forLocal: true)
        table.setDraggingSourceOperationMask(.copy, forLocal: false)
        table.draggingDestinationFeedbackStyle = .regular
        table.registerForDraggedTypes([NSPasteboard.PasteboardType(UTType.hostItem.identifier), .fileURL]
                                      + NSFilePromiseReceiver.readableDraggedTypes.map { NSPasteboard.PasteboardType($0) })
        table.coordinator = coordinator
        coordinator.table = table

        let scroll = NSScrollView()
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.drawsBackground = true
        scroll.backgroundColor = NSColor(SD.card)
        // Its width tells which columns fit (FilesColumns.columns(fitting:gap:)).
        scroll.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(coordinator, selector: #selector(FilesTableCoordinator.widthChanged(_:)),
                                               name: NSView.frameDidChangeNotification, object: scroll.contentView)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.apply(self)
    }
}

// MARK: - The table

/// The table view: the keys it handles itself, its menu, which rows a drag carries, and the Edit menu's commands.
final class FilesTableView: NSTableView {
    weak var coordinator: FilesTableCoordinator?
    /// The row the last press was on (nil: between or below the rows).
    private(set) var pressedRow: Int?

    override var acceptsFirstResponder: Bool { true }

    override func mouseDown(with event: NSEvent) {
        let row = row(at: convert(event.locationInWindow, from: nil))
        pressedRow = row >= 0 ? row : nil
        window?.makeFirstResponder(self)
        super.mouseDown(with: event)
    }

    /// A drag carries the rows pressed, as the Finder's do (see the file's notes).
    override func beginDraggingSession(with items: [NSDraggingItem], event: NSEvent,
                                       source: any NSDraggingSource) -> NSDraggingSession {
        guard let pressedRow, let coordinator else {
            return super.beginDraggingSession(with: items, event: event, source: source)
        }
        let rows = Self.draggedRows(pressed: pressedRow, selected: selectedRowIndexes)
        let made = rows.compactMap { coordinator.draggingItem(row: $0) }
        return super.beginDraggingSession(with: made.isEmpty ? items : made, event: event, source: source)
    }

    /// The rows a drag from `pressed` carries: the selection when it holds the row pressed, else that row.
    nonisolated static func draggedRows(pressed: Int, selected: IndexSet) -> [Int] {
        selected.contains(pressed) ? Array(selected) : [pressed]
    }

    override func keyDown(with event: NSEvent) {
        if coordinator?.handle(event) == true { return }
        super.keyDown(with: event)
    }

    /// The items' menu: on a row, for the rows pressed (the row joins the selection when it is not in it, as in the
    /// Finder); between or below the rows, the folder's.
    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let row = row(at: convert(event.locationInWindow, from: nil))
        return coordinator?.menu(row: row)
    }

    // MARK: The Edit menu

    @objc func copy(_ sender: Any?) { coordinator?.edit(.copy) }
    @objc func cut(_ sender: Any?) { coordinator?.edit(.cut) }
    @objc func paste(_ sender: Any?) { coordinator?.edit(.paste) }
    override func selectAll(_ sender: Any?) { coordinator?.edit(.selectAll) }
    @objc func delete(_ sender: Any?) { coordinator?.edit(.trash) }
    @objc func undo(_ sender: Any?) { coordinator?.edit(.undo) }
    @objc func redo(_ sender: Any?) { coordinator?.edit(.redo) }
    @objc func newFolder(_ sender: Any?) { coordinator?.edit(.newFolder) }
    @objc func pasteMoving(_ sender: Any?) { coordinator?.edit(.pasteMoving) }

    /// The command a selector stands for, among those the table passes on.
    static func edit(for action: Selector?) -> FileEdit? {
        switch action {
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
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        guard let edit = Self.edit(for: item.action), let coordinator else { return super.validateUserInterfaceItem(item) }
        if let menuItem = item as? NSMenuItem, edit == .undo || edit == .redo {
            menuItem.title = coordinator.editTitle(edit) ?? (edit == .undo ? "Undo" : "Redo")
        }
        return coordinator.canEdit(edit)
    }
}

/// A row: its selection in `tintSoft` (never the platform's accent), and a 0.5-point `sep` line under it. Never
/// "emphasized": AppKit then has the cells of a selected row draw for its own highlight, which SiliconDesk found
/// turning their SwiftUI text black; the cells colour their text themselves.
final class FilesRowView: NSTableRowView {
    /// Whether its pane is the one in use: the selection in `tintSoft`, else in `sel`'s grey.
    var active = true {
        didSet { if active != oldValue { needsDisplay = true } }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        guard selectionHighlightStyle != .none else { return }
        NSColor(active ? SD.tintSoft : SD.sel).setFill()
        bounds.fill()
    }

    override func drawBackground(in dirtyRect: NSRect) {
        super.drawBackground(in: dirtyRect)
        NSColor(SD.sep).setFill()
        NSRect(x: 0, y: bounds.maxY - 0.5, width: bounds.width, height: 0.5).fill()
    }

    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override var isFlipped: Bool { true }
}

/// A cell: its item's column as SwiftUI views. The content takes no mouse events (PassiveHostingView), so every press
/// goes to the table view, which selects, drags and opens rows as AppKit's tables do.
final class FilesCellView: NSTableCellView {
    static let identifier = NSUserInterfaceItemIdentifier("ai.calidalab.sdterm.files-cell")

    private let hosting = PassiveHostingView(rootView: FilesCellHost(content: nil))
    private(set) var content: FileCellContent?

    init() {
        super.init(frame: .zero)
        identifier = Self.identifier
        hosting.sizingOptions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 2),
            hosting.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -2),
            hosting.topAnchor.constraint(equalTo: topAnchor),
            hosting.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// Shows `content` unless it shows it already; true when it changed.
    @discardableResult func show(_ content: FileCellContent) -> Bool {
        guard self.content != content else { return false }
        self.content = content
        hosting.rootView = FilesCellHost(content: content)
        return true
    }

    /// The path of the item it shows.
    var shownPath: String? { content?.item.path }
}

/// What one cell shows: its item's column, selected or not.
struct FileCellContent: Equatable {
    let item: FileItem
    let column: FilesColumns.Column
    var selected: Bool
    let home: String
}

/// A cell's root view.
struct FilesCellHost: View {
    let content: FileCellContent?

    var body: some View {
        if let content {
            FileCell(item: content.item, column: content.column, selected: content.selected, home: content.home)
                .frame(maxHeight: .infinity)
        }
    }
}

/// A hosting view that is never the target of a mouse event: presses go to the table view under it.
final class PassiveHostingView<Content: View>: NSHostingView<Content> {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

// MARK: - The coordinator

@MainActor
final class FilesTableCoordinator: NSObject, FilesEditing, NSTableViewDataSource, NSTableViewDelegate {
    /// The design's row height, points (README §5).
    static let rowHeight: CGFloat = 44

    weak var table: FilesTableView?
    private(set) var items: [FileItem] = []
    private var shown: FilesTable?
    private var shownColumns: FilesColumns?
    /// The table is being set from the view's state: its delegate callbacks are not the user's.
    private var applying = false
    /// Whether the table's pane is the one in use (FilesCollectionActions.active), and the keyboard request last met.
    private var active = true
    private var keyboardRequest = 0
    /// The columns are being replaced: the table shows no rows meanwhile (setColumns).
    private var replacingColumns = false
    private var typeSelect = TypeSelectRun()
    /// Each column's kind, by its identifier.
    private var kinds: [String: FilesColumns.Column.Kind] = [:]

    /// The table's width changed (a pane, a window resized): the columns that do not fit hide.
    @objc func widthChanged(_ note: Notification) {
        guard let clip = note.object as? NSView else { return }
        fit(to: clip.bounds.width)
    }

    /// Shows the columns that fit `width`, the others hidden, the name keeping at least FilesColumns.nameMinimum (two
    /// panes left the Mac's names cut, "Calida...Brain", 2026-10-25).
    private func fit(to width: CGFloat) {
        guard let table, let columns = shownColumns, width > 0 else { return }
        let shown = Set(columns.columns(fitting: width - 16, gap: table.intercellSpacing.width).map(\.kind))
        var changed = false
        for column in table.tableColumns {
            guard let kind = kinds[column.identifier.rawValue] else { continue }
            let hidden = !shown.contains(kind)
            if column.isHidden != hidden {
                column.isHidden = hidden
                changed = true
            }
        }
        if changed { table.sizeToFit() }
    }

    // MARK: Applying the view's state

    func apply(_ view: FilesTable) {
        guard let table else { return }
        let previousCount = items.count
        shown = view
        applying = true
        defer { applying = false }
        if shownColumns != view.columns {
            shownColumns = view.columns
            items = view.items
            setColumns(view.columns)
        } else if items != view.items {
            items = view.items
            // Rows are numbered by index: a new count adds or removes rows at the end; the cells the table has show
            // their row's new item in place.
            if previousCount != items.count { table.noteNumberOfRowsChanged() }
            refreshShownRows(table)
        }

        let wanted = IndexSet(items.indices.filter { view.selection.contains(items[$0].id) })
        if table.selectedRowIndexes != wanted {
            table.selectRowIndexes(wanted, byExtendingSelection: false)
        }
        active = view.actions.active
        refreshSelection()
        // Tab in the pane beside: the keyboard here.
        if view.actions.keyboardRequest != keyboardRequest {
            keyboardRequest = view.actions.keyboardRequest
            table.window?.makeFirstResponder(table)
        }

        let key = view.sort.rawValue
        let descriptors = table.tableColumns.contains { $0.identifier.rawValue == key }
            ? [NSSortDescriptor(key: key, ascending: view.ascending)] : []
        if table.sortDescriptors != descriptors { table.sortDescriptors = descriptors }
    }

    /// Replaces the table's columns, its rows dropped first and loaded again after (SiliconDesk: AppKit threw adding a
    /// column under rows it had made for the old columns, "no common ancestor").
    private func setColumns(_ columns: FilesColumns) {
        guard let table else { return }
        replacingColumns = true
        table.reloadData()
        defer {
            replacingColumns = false
            table.reloadData()
        }
        for column in table.tableColumns { table.removeTableColumn(column) }
        kinds = [:]
        for (index, column) in columns.columns.enumerated() {
            let tableColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(Self.id(of: column, index)))
            kinds[tableColumn.identifier.rawValue] = column.kind
            tableColumn.title = column.title
            tableColumn.headerCell.attributedStringValue = NSAttributedString(string: column.title, attributes: [
                .font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor(SD.faint),
            ])
            if let width = column.width {
                tableColumn.width = width
                tableColumn.minWidth = 50
                tableColumn.resizingMask = .userResizingMask
            } else {
                tableColumn.width = 260
                tableColumn.minWidth = 120
                tableColumn.resizingMask = [.autoresizingMask, .userResizingMask]
            }
            if let sort = column.sort { tableColumn.sortDescriptorPrototype = NSSortDescriptor(key: sort.rawValue, ascending: true) }
            table.addTableColumn(tableColumn)
        }
        if table.headerView == nil { table.headerView = NSTableHeaderView() }
        // The name takes the room the others leave, as the Finder's does.
        table.columnAutoresizingStyle = .firstColumnOnlyAutoresizingStyle
        table.sizeToFit()
        if let clip = table.enclosingScrollView?.contentView { fit(to: clip.bounds.width) }
    }

    /// A column's identifier: its sort's name when it sorts (what the sort descriptors name), else its kind's.
    private static func id(of column: FilesColumns.Column, _ index: Int) -> String {
        column.sort?.rawValue ?? "column\(index)"
    }

    /// The selected rows' names in `tint`, the others' in `text`.
    private func refreshSelection() {
        guard let table else { return }
        table.enumerateAvailableRowViews { rowView, row in
            let selected = table.isRowSelected(row) && self.active
            (rowView as? FilesRowView)?.active = self.active
            for column in 0..<rowView.numberOfColumns {
                guard let cell = rowView.view(atColumn: column) as? FilesCellView, var content = cell.content,
                      content.selected != selected else { continue }
                content.selected = selected
                cell.show(content)
            }
        }
    }

    /// Every cell the table has (those shown, and those it keeps ready around them) shows its row's item now.
    private func refreshShownRows(_ table: NSTableView) {
        table.enumerateAvailableRowViews { rowView, row in
            guard row >= 0, row < self.items.count else { return }
            for column in 0..<rowView.numberOfColumns {
                guard let cell = rowView.view(atColumn: column) as? FilesCellView, let content = cell.content else { continue }
                cell.show(FileCellContent(item: self.items[row], column: content.column,
                                          selected: table.isRowSelected(row) && self.active, home: content.home))
            }
        }
    }

    // MARK: Rows

    func numberOfRows(in tableView: NSTableView) -> Int { replacingColumns ? 0 : items.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let shown, row < items.count else { return nil }
        let cell = tableView.makeView(withIdentifier: FilesCellView.identifier, owner: nil) as? FilesCellView
            ?? FilesCellView()
        let index = tableColumn.flatMap { tableView.tableColumns.firstIndex(of: $0) } ?? 0
        let columns = shown.columns.columns
        guard index < columns.count else { return cell }
        cell.show(FileCellContent(item: items[row], column: columns[index], selected: tableView.isRowSelected(row) && active,
                                  home: shown.home))
        return cell
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        let view = FilesRowView()
        view.active = active
        return view
    }

    // MARK: Selection and opening

    func tableViewSelectionDidChange(_ notification: Notification) {
        refreshSelection()
        guard !applying, let table, let shown else { return }
        shown.selection = Set(table.selectedRowIndexes.compactMap { $0 < items.count ? items[$0].id : nil })
    }

    private var selectedItems: [FileItem] {
        (table?.selectedRowIndexes ?? []).compactMap { $0 < items.count ? items[$0] : nil }
    }

    /// The user chose `rows`: shown, and told.
    private func choose(_ rows: IndexSet) {
        guard let table, let shown else { return }
        applying = true
        table.selectRowIndexes(rows, byExtendingSelection: false)
        applying = false
        refreshSelection()
        shown.selection = Set(rows.compactMap { $0 < items.count ? items[$0].id : nil })
    }

    @objc func doubleClicked() {
        guard let table, let shown, table.clickedRow >= 0, table.clickedRow < items.count else { return }
        let rows = table.selectedRowIndexes.contains(table.clickedRow) ? table.selectedRowIndexes : [table.clickedRow]
        shown.actions.open(rows.compactMap { $0 < items.count ? items[$0] : nil })
    }

    /// The items' menu on row `row` (-1: between or below the rows, the folder's own).
    func menu(row: Int) -> NSMenu? {
        guard let table, let shown else { return nil }
        let pressed: [FileItem]
        if row >= 0, row < items.count {
            if !table.selectedRowIndexes.contains(row) { choose([row]) }
            pressed = selectedItems
        } else {
            if !table.selectedRowIndexes.isEmpty { choose([]) }
            pressed = []
        }
        let entries = shown.actions.menu(pressed)
        return entries.isEmpty ? nil : NSMenu(files: entries)
    }

    // MARK: Keys

    /// Return and Command-Down open the selection, Space is Quick Look's, Command-Delete moves to the Trash, the page's
    /// keys are FileShortcut's, letters select by name. False: the table's own (arrows, Page Up and Down, Home and End).
    func handle(_ event: NSEvent) -> Bool {
        guard let shown, let table else { return false }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let plain = flags.isDisjoint(with: [.command, .control, .option])
        let selected = selectedItems
        if (plain && (event.keyCode == 36 || event.keyCode == 76))  // Return, Enter
            || (flags.contains(.command) && event.keyCode == 125) {  // Command-Down
            if !selected.isEmpty { shown.actions.open(selected) }
            return true
        }
        let now = Date()
        // Space, but not while a name with a space in it is being typed.
        if plain, event.keyCode == 49, !typeSelect.isTyping(at: now) {
            if !selected.isEmpty { shown.actions.quickLook(selected) }
            return true
        }
        if flags.contains(.command), event.keyCode == 51 {  // Command-Delete
            edit(.trash)
            return true
        }
        // The page's keys, when they can act: Tab with one pane shown moves the keyboard on as AppKit's does.
        if let page = FileShortcut(event)?.edit, canEdit(page) {
            edit(page)
            return true
        }
        guard flags.isDisjoint(with: [.command, .control]), let characters = event.characters,
              let typed = typeSelect.type(characters, at: now) else { return false }
        if let match = TypeSelectRun.match(typed, in: items), let row = items.firstIndex(of: match) {
            choose([row])
            table.scrollRowToVisible(row)
        }
        return true
    }

    func edit(_ edit: FileEdit) {
        guard let shown, shown.actions.canEdit(edit) else { return }
        shown.actions.edit(edit)
    }

    func canEdit(_ edit: FileEdit) -> Bool { shown?.actions.canEdit(edit) ?? false }

    func editTitle(_ edit: FileEdit) -> String? { shown?.actions.editTitle(edit) }

    // MARK: Sorting

    func tableView(_ tableView: NSTableView, sortDescriptorsDidChange oldDescriptors: [NSSortDescriptor]) {
        guard !applying, let shown, let first = tableView.sortDescriptors.first, let key = first.key,
              let sort = FileSort(rawValue: key) else { return }
        shown.sort = sort
        shown.ascending = first.ascending
    }

    // MARK: Dragging out

    func tableView(_ tableView: NSTableView, pasteboardWriterForRow row: Int) -> (any NSPasteboardWriting)? {
        guard let shown, row < items.count else { return nil }
        return FileDragWriter.writer(for: items[row], host: shown.host, download: shown.actions.download)
    }

    /// A dragged row as AppKit draws it: its writer, over the row's place, pictured by the row as it is drawn.
    func draggingItem(row: Int) -> NSDraggingItem? {
        guard let table, let writer = tableView(table, pasteboardWriterForRow: row) else { return nil }
        let item = NSDraggingItem(pasteboardWriter: writer)
        var image: NSImage?
        if let rowView = table.rowView(atRow: row, makeIfNecessary: false),
           let rep = rowView.bitmapImageRepForCachingDisplay(in: rowView.bounds) {
            rowView.cacheDisplay(in: rowView.bounds, to: rep)
            let picture = NSImage(size: rowView.bounds.size)
            picture.addRepresentation(rep)
            image = picture
        }
        item.setDraggingFrame(table.rect(ofRow: row), contents: image)
        return item
    }

    // MARK: Dropping in

    func tableView(_ tableView: NSTableView, validateDrop info: any NSDraggingInfo, proposedRow row: Int,
                   proposedDropOperation operation: NSTableView.DropOperation) -> NSDragOperation {
        guard let shown else { return [] }
        let drop = FilesDrop.read(info.draggingPasteboard, host: shown.host)
        guard !drop.isEmpty else { return [] }
        tableView.setDropRow(folderRow(row, operation, drop) ?? -1, dropOperation: .on)
        return FilesDrag.moves(drop.items, on: shown.host) ? FilesDrop.operation(info) : .copy
    }

    func tableView(_ tableView: NSTableView, acceptDrop info: any NSDraggingInfo, row: Int,
                   dropOperation: NSTableView.DropOperation) -> Bool {
        guard let shown else { return false }
        let drop = FilesDrop.read(info.draggingPasteboard, host: shown.host)
        guard !drop.isEmpty else { return false }
        let into = folderRow(row, dropOperation, drop).map { items[$0].path } ?? shown.folder
        FilesDrop.deliver(drop, into: into, copy: FilesDrop.operation(info) == .copy, actions: shown.actions)
        return true
    }

    /// The folder row a drag over `row` goes into: the row itself when the drag is on it, it is a folder, and it is not
    /// one of the items dragged; else none (the drop goes into the folder shown).
    private func folderRow(_ row: Int, _ operation: NSTableView.DropOperation, _ drop: FilesDrop) -> Int? {
        guard operation == .on, row >= 0, row < items.count, items[row].folder else { return nil }
        return drop.items.contains { $0.path == items[row].path } ? nil : row
    }
}

// MARK: - Drags and drops on the Mac

/// What a drag over a collection brings, read off its pasteboard: this app's items on the host shown, files of the
/// Mac, and files other apps promise. SiliconDesk found SwiftUI handing an AppKit drag to its drop targets as the
/// promised file alone, without the host item, so every Mac drop target reads the pasteboard (sdfile.md §2).
struct FilesDrop {
    var items: [HostItem] = []
    var urls: [URL] = []
    var promises: [NSFilePromiseReceiver] = []

    var isEmpty: Bool { items.isEmpty && urls.isEmpty && promises.isEmpty }

    @MainActor static func read(_ pasteboard: NSPasteboard, host: String) -> FilesDrop {
        var drop = FilesDrop()
        let hostType = NSPasteboard.PasteboardType(UTType.hostItem.identifier)
        var others: [NSPasteboardItem] = []
        for entry in pasteboard.pasteboardItems ?? [] {
            if let data = entry.data(forType: hostType), let item = HostItem(data: data) {
                if FilesDrag.takes(item, on: host) {
                    drop.items.append(item)
                    continue
                }
            }
            others.append(entry)
        }
        guard !others.isEmpty else { return drop }
        // This app's items on another host come as their file promises, as other apps' do.
        for entry in others {
            if let string = entry.string(forType: .fileURL), let url = URL(string: string), url.isFileURL {
                drop.urls.append(url)
            }
        }
        if drop.urls.isEmpty, drop.items.isEmpty {
            drop.promises = pasteboard.readObjects(forClasses: [NSFilePromiseReceiver.self]) as? [NSFilePromiseReceiver] ?? []
        }
        return drop
    }

    /// This app's items move, or copy with Option held (the drag then offers a copy only).
    @MainActor static func operation(_ info: any NSDraggingInfo) -> NSDragOperation {
        info.draggingSourceOperationMask.contains(.move) || info.draggingSourceOperationMask.contains(.generic)
            ? .move : .copy
    }

    /// Hands the drop to the file manager: this app's items at once, the Mac's files as they are, promised files as
    /// each arrives (received into a fresh folder of the app's caches, removed after its upload).
    @MainActor static func deliver(_ drop: FilesDrop, into folder: String, copy: Bool, actions: FilesCollectionActions) {
        if !drop.items.isEmpty { actions.dropItems(drop.items, folder, copy) }
        if !drop.urls.isEmpty {
            actions.dropFiles(drop.urls.map { StagedFile(url: $0, name: $0.lastPathComponent, isCopy: false) }, folder)
        }
        for receiver in drop.promises {
            guard let destination = try? FilesDrag.freshFolder("Uploads") else { continue }
            let dropFiles = actions.dropFiles
            receiver.receivePromisedFiles(atDestination: destination, options: [:], operationQueue: promiseQueue) { url, error in
                guard error == nil else { return }
                let staged = StagedFile(url: url, name: url.lastPathComponent, isCopy: true)
                Task { @MainActor in dropFiles([staged], folder) }
            }
        }
    }

    private static let promiseQueue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "ai.calidalab.sdterm.drop-receive"
        queue.qualityOfService = .userInitiated
        return queue
    }()
}

/// A file dragged out (SiliconDesk's HostItemDrag): for this app, its host item, given at once (a drop moves no
/// bytes); for the Finder and other apps a file promise, downloaded when it is dropped and written where the drop asks,
/// under the file's own name. A folder is its host item alone (`writer(for:)`).
final class FileDragWriter: NSFilePromiseProvider {
    private let hostItem: Data

    /// What drags `item`: a FileDragWriter for a file, a pasteboard item of its host item for a folder.
    @MainActor static func writer(for item: FileItem, host: String,
                                  download: @escaping @MainActor (FileItem) async -> URL?) -> any NSPasteboardWriting {
        guard !item.folder else {
            let entry = NSPasteboardItem()
            entry.setData(HostItem(host: host, path: item.path).data,
                          forType: NSPasteboard.PasteboardType(UTType.hostItem.identifier))
            return entry
        }
        return FileDragWriter(item: item, host: host, download: download)
    }

    @MainActor init(item: FileItem, host: String, download: @escaping @MainActor (FileItem) async -> URL?) {
        hostItem = HostItem(host: host, path: item.path).data
        super.init()
        fileType = (item.type.conforms(to: .data) ? item.type : .data).identifier
        let source = FilePromiseSource(item: item, download: download)
        // The provider keeps its delegate weakly; userInfo keeps it alive as long as the drag.
        userInfo = source
        delegate = source
    }

    override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        [NSPasteboard.PasteboardType(UTType.hostItem.identifier)] + super.writableTypes(for: pasteboard)
    }

    override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        type.rawValue == UTType.hostItem.identifier ? hostItem : super.pasteboardPropertyList(forType: type)
    }
}

/// Downloads a dragged file when the Finder (or another app) takes the drop, then moves it where the drop asks
/// (SiliconDesk's HostFileSource). The file name and the queue are nonisolated though AppKit declares them main-actor
/// methods: a drop on a web page (WebKit) asks for them on a file coordination queue, and Swift's isolation check then
/// ended the app (SiliconDesk, 2026-10-19: a PNG dragged onto ComfyUI's page). They read only constants.
final class FilePromiseSource: NSObject, NSFilePromiseProviderDelegate, @unchecked Sendable {
    private let name: String
    // Read on the main actor only (in `writePromiseTo`'s task), which the class's unchecked Sendable relies on.
    private let item: FileItem
    private let download: @MainActor (FileItem) async -> URL?
    static let queue: OperationQueue = {
        let queue = OperationQueue()
        queue.name = "ai.calidalab.sdterm.drag-fetch"
        queue.qualityOfService = .userInitiated
        return queue
    }()

    @MainActor init(item: FileItem, download: @escaping @MainActor (FileItem) async -> URL?) {
        name = item.name
        self.item = item
        self.download = download
    }

    nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider,
                                         fileNameForType fileType: String) -> String {
        name
    }

    nonisolated func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        Self.queue
    }

    nonisolated func filePromiseProvider(_ filePromiseProvider: NSFilePromiseProvider, writePromiseTo url: URL,
                                         completionHandler: @escaping ((any Error)?) -> Void) {
        nonisolated(unsafe) let done = completionHandler
        Task { @MainActor in
            guard let downloaded = await self.download(self.item) else {
                done(CocoaError(.fileReadNoSuchFile))
                return
            }
            do {
                try FilesDrag.place(downloaded, at: url)
                done(nil)
            } catch {
                done(error)
            }
        }
    }
}
#endif
