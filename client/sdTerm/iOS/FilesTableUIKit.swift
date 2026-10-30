//
//  @file        FilesTableUIKit.swift
//  @description The file manager's table on the iPad (Docs/design/03-FILES.md §2): a UIKit table view of a folder's
//               items, a search's or the Trash's, drawn as the Mac's is (FilesTableMac.swift) — its rows' SwiftUI
//               content (FileCell) in the columns' widths under a header that sorts — with selection, opening, the
//               items' menu, dragging items out, dropping items in, the keyboard, and the Edit menu's commands while it
//               holds it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Widgets/NativeCollectionUIKit.swift on 2026-10-24
//  (CollectionContainerView, CollectionTableView, CollectionRowCell, CollectionHeader, the coordinator's taps, keys,
//  drags and drops). Changed: it shows FileItems in sdTerm's columns and colours (design README §5: 44-point rows,
//  0.5-point separators, the selection in `tintSoft`); the menus are UIKit's context menus (sdTerm has no menu layer of
//  its own); the Edit menu's commands are the table's responder methods and its undo manager (FilesUndoManager).
//
//  Why not SwiftUI's Table: SiliconDesk's evidence (the Mac's file's notes) — the rows a drag carries, drops onto rows
//  and a folder that loses rows during a drag — and here AppKit's and UIKit's tables behave alike.
//
//  Rows are numbered by index. The table's row count is the coordinator's (`tableCount`), told to the table with each
//  reload or insertion, not the items': UIKit checks every batch update against the counts before and after it, and
//  ended SiliconDesk's app when a table whose reload had not run yet read the new count as its old one ("Invalid batch
//  updates detected", 2026-10-20). A new count adds or removes rows at the end; the cells it has whose item changed
//  show the new one, in place.
//
//  Touch (SiliconDesk's rule): a tap selects the row, then opens it, as iPadOS's lists do; with a hardware keyboard,
//  Command-tap adds or removes a row and Shift-tap selects the range from the last row tapped, without opening. The
//  menu opens on a long press or a pointer's secondary click: the row's (it joins the selection when it is not in it),
//  or between and below the rows, the folder's.
//
//  The keyboard: a tap gives the table the keyboard. Up and Down select (with Shift they extend), Return opens, Space is
//  Quick Look's (not while a name is typed), Command-Delete moves to the Trash, the page's keys are FileShortcut's
//  (Tab to the pane beside, the copies and moves across, New Folder, Move Item Here), letters select by name. Copy, Cut,
//  Paste, Select All and Delete are the table's edit actions, validated by the file manager; Undo and Redo go through
//  the table's undo manager, which UIKit asks for the Edit menu, Command-Z and the three-finger gestures (UIResponder's
//  `undoManager`; it has no undo action of its own). Its selection is grey while its pane is not the one in use.
//
//  Dragging out carries the rows pressed — the selection when the press was on a selected row, else that row — each its
//  item provider (FilesDrag.provider: the file, downloaded on the drop, then the host item); this app's drops know them
//  by `localObject`. Dropping in: this app's items on the same host, moved; anything else staged and uploaded — onto a
//  folder row (not one of the rows dragged) into that folder, anywhere else into the folder shown, then outlined.
//

#if os(iOS)
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct FilesTable: UIViewRepresentable {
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

    func makeUIView(context: Context) -> FilesTableContainer {
        let view = FilesTableContainer(coordinator: context.coordinator)
        context.coordinator.container = view
        return view
    }

    func updateUIView(_ view: FilesTableContainer, context: Context) {
        context.coordinator.apply(self)
    }
}

/// Spacing shared by the header and the rows, so that their columns line up.
enum FilesTableMetrics {
    /// Between a row's edge and its content, points.
    static let margin: CGFloat = 16
    /// Between columns, points (design README §5).
    static let columnGap: CGFloat = 14
    /// The design's row height, points.
    static let rowHeight: CGFloat = 44
}

// MARK: - The views

/// The table under its header, outlined in `tint` while a drop would go into the folder shown (not a folder row).
final class FilesTableContainer: UIView {
    let table: FilesTableView
    private var header: (any UIView & UIContentView)?
    private var tableTop: NSLayoutConstraint!

    init(coordinator: FilesTableCoordinator) {
        table = FilesTableView(frame: .zero, style: .plain)
        super.init(frame: .zero)
        table.coordinator = coordinator
        table.dataSource = coordinator
        table.delegate = coordinator
        table.dragDelegate = coordinator
        table.dropDelegate = coordinator
        table.dragInteractionEnabled = true
        table.register(FilesRowCell.self, forCellReuseIdentifier: FilesRowCell.identifier)
        table.separatorStyle = .singleLine
        table.separatorColor = UIColor(SD.sep)
        table.separatorInset = .zero
        table.rowHeight = FilesTableMetrics.rowHeight
        table.estimatedRowHeight = FilesTableMetrics.rowHeight
        table.cellLayoutMarginsFollowReadableWidth = false
        table.insetsContentViewsToSafeArea = false
        table.contentInsetAdjustmentBehavior = .never
        table.sectionHeaderTopPadding = 0
        table.allowsMultipleSelection = true  // the selection is the coordinator's; see `tableView(_:willSelectRowAt:)`
        table.allowsFocus = false
        table.backgroundColor = UIColor(SD.card)
        backgroundColor = UIColor(SD.card)
        // Between and below the rows: the folder's menu.
        let background = UIView()
        background.addInteraction(UIContextMenuInteraction(delegate: coordinator))
        table.backgroundView = background
        table.translatesAutoresizingMaskIntoConstraints = false
        addSubview(table)
        tableTop = table.topAnchor.constraint(equalTo: topAnchor)
        NSLayoutConstraint.activate([
            tableTop,
            table.leadingAnchor.constraint(equalTo: leadingAnchor),
            table.trailingAnchor.constraint(equalTo: trailingAnchor),
            table.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        coordinator.installGestures(on: table)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    /// The width changed: the columns that fit it may be others.
    override func layoutSubviews() {
        super.layoutSubviews()
        table.coordinator?.widthChanged(bounds.width)
    }

    /// Shows the header.
    func setHeader(_ content: UIHostingConfiguration<FilesTableHeader, EmptyView>) {
        if let header {
            header.configuration = content
            return
        }
        let view = content.makeContentView()
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        tableTop.isActive = false
        tableTop = table.topAnchor.constraint(equalTo: view.bottomAnchor)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            tableTop,
        ])
        header = view
    }

    /// Outlines the table while a drop would go into the folder shown.
    func setDropTarget(_ targeted: Bool) {
        layer.borderWidth = targeted ? 2 : 0
        layer.borderColor = UIColor(SD.tint).cgColor
    }
}

/// The table view: the keyboard (it takes it when tapped), the keys it handles itself, and the Edit menu's commands.
final class FilesTableView: UITableView {
    weak var coordinator: FilesTableCoordinator?
    private lazy var undo = FilesUndoManager(target: coordinator)

    override var canBecomeFirstResponder: Bool { true }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        let unhandled = presses.filter { coordinator?.handle($0) != true }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    // MARK: The Edit menu

    override func copy(_ sender: Any?) { coordinator?.edit(.copy) }
    override func cut(_ sender: Any?) { coordinator?.edit(.cut) }
    override func paste(_ sender: Any?) { coordinator?.edit(.paste) }
    override func selectAll(_ sender: Any?) { coordinator?.edit(.selectAll) }
    override func delete(_ sender: Any?) { coordinator?.edit(.trash) }

    /// The command an edit action stands for, among those the table passes on.
    static func edit(for action: Selector) -> FileEdit? {
        switch action {
        case #selector(copy(_:)): .copy
        case #selector(cut(_:)): .cut
        case #selector(paste(_:)): .paste
        case #selector(selectAll(_:)): .selectAll
        case #selector(delete(_:)): .trash
        default: nil
        }
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        if let edit = Self.edit(for: action) { return coordinator?.canEdit(edit) ?? false }
        return super.canPerformAction(action, withSender: sender)
    }

    /// Undo and Redo are the file manager's while the table holds the keyboard.
    override var undoManager: UndoManager? { undo }
}

/// A row: its content in the columns' widths, on `tintSoft` while selected or pressed.
final class FilesRowCell: UITableViewCell {
    static let identifier = "ai.calidalab.sdterm.files-row"

    /// What the row shows; its `selected` follows the cell's state.
    var content: FilesRowContent?
    /// Whether its pane is the one in use: the selection in `tintSoft`, else in `sel`'s grey.
    var active = true {
        didSet { if active != oldValue { setNeedsUpdateConfiguration() } }
    }

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        // Both configurations are made here for each state, never adjusted by UIKit (its selected background).
        automaticallyUpdatesContentConfiguration = false
        automaticallyUpdatesBackgroundConfiguration = false
        focusEffect = nil
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not from a nib") }

    override func updateConfiguration(using state: UICellConfigurationState) {
        let selected = state.isSelected || state.isHighlighted
        if var content {
            content.selected = selected && active
            let shown = content
            contentConfiguration = UIHostingConfiguration { shown }
                .margins(.horizontal, FilesTableMetrics.margin)
                .margins(.vertical, 0)
                .minSize(width: 0, height: FilesTableMetrics.rowHeight)
        } else {
            contentConfiguration = nil
        }
        var background = UIBackgroundConfiguration.clear()
        background.backgroundColor = selected ? UIColor(active ? SD.tintSoft : SD.sel) : .clear
        backgroundConfiguration = background
    }
}

/// One row: its cells in the columns' widths, the name taking the room the others leave.
struct FilesRowContent: View, Equatable {
    let item: FileItem
    let columns: [FilesColumns.Column]
    var selected: Bool
    let home: String

    var body: some View {
        HStack(spacing: FilesTableMetrics.columnGap) {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                let cell = FileCell(item: item, column: column, selected: selected, home: home)
                if let width = column.width {
                    cell.frame(width: width)
                } else {
                    cell.frame(minWidth: 40, maxWidth: .infinity)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : [.isButton])
        .accessibilityIdentifier("files.row.\(item.name)")
    }
}

/// The header: the columns' titles in their widths (11.5 pt `faint`), the sorted one with its direction; a tap on a
/// title sorts by it (again: the other way).
struct FilesTableHeader: View {
    let columns: [FilesColumns.Column]
    let sort: FileSort
    let ascending: Bool
    let tapped: (FileSort) -> Void

    var body: some View {
        HStack(spacing: FilesTableMetrics.columnGap) {
            ForEach(Array(columns.enumerated()), id: \.offset) { _, column in
                let title = Button {
                    if let sort = column.sort { tapped(sort) }
                } label: {
                    HStack(spacing: 3) {
                        Text(verbatim: column.title).font(.system(size: 11.5)).lineLimit(1)
                        if let by = column.sort, by == sort {
                            Image(systemName: ascending ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(column.sort == nil)
                .accessibilityAddTraits(column.sort == sort ? .isSelected : [])
                if let width = column.width {
                    title.frame(width: width)
                } else {
                    title.frame(minWidth: 40, maxWidth: .infinity)
                }
            }
        }
        .foregroundStyle(SD.faint)
        .padding(.horizontal, FilesTableMetrics.margin)
        .frame(height: 30)
        .background(SD.card)
        .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 0.5) }
    }
}

// MARK: - The coordinator

@MainActor
final class FilesTableCoordinator: NSObject, FilesEditing, UITableViewDataSource, UITableViewDelegate, UITableViewDragDelegate,
                                   UITableViewDropDelegate, UIGestureRecognizerDelegate, UIContextMenuInteractionDelegate {
    weak var container: FilesTableContainer?
    var table: FilesTableView? { container?.table }
    private(set) var items: [FileItem] = []
    private var shown: FilesTable?
    /// Whether the table's pane is the one in use (FilesCollectionActions.active), and the keyboard request last met.
    private var active = true
    private var keyboardRequest = 0
    private var shownColumns: FilesColumns?
    /// The number of rows the table has been told of, which the data source answers: it changes only with a reload or
    /// inside the batch update that inserts or deletes those rows, never with the items alone (see the file's notes).
    private(set) var tableCount = 0
    /// The row Shift-tap and Shift-arrows extend from.
    private var anchor: Int?
    /// A drag of rows began since the last long press began: that press, when it lifts, opens no menu.
    private var dragging = false
    /// The touch under way was held long enough for the menu: when it lifts it is no tap.
    private var heldLong = false
    private weak var tap: UITapGestureRecognizer?
    private var typeSelect = TypeSelectRun()
    private var loaded = false
    /// The table's width, points, and the columns that fit it (FilesColumns.columns(fitting:gap:)).
    private var width: CGFloat = 0
    private var fitted: [FilesColumns.Column] = []

    /// The columns shown in the view's set that fit the table's width.
    private func fit(_ columns: FilesColumns) -> [FilesColumns.Column] {
        guard width > 0 else { return columns.columns }
        return columns.columns(fitting: width - 2 * FilesTableMetrics.margin, gap: FilesTableMetrics.columnGap)
    }

    /// The table's width changed: when the columns that fit change, the header and the rows show them.
    func widthChanged(_ newWidth: CGFloat) {
        guard newWidth != width else { return }
        width = newWidth
        guard let shown, fit(shown.columns) != fitted else { return }
        apply(shown, refit: true)
    }

    // MARK: Applying the view's state

    func apply(_ view: FilesTable) { apply(view, refit: false) }

    /// Shows `view`; `refit`: the columns that fit the width changed, and every row is drawn again with them.
    private func apply(_ view: FilesTable, refit: Bool) {
        guard let table, let container else { return }
        shown = view
        let columns = fit(view.columns)
        fitted = columns
        container.setHeader(UIHostingConfiguration {
            FilesTableHeader(columns: columns, sort: view.sort, ascending: view.ascending) { [weak self] sort in
                self?.sortTapped(sort)
            }
        }.margins(.all, 0).minSize(width: 0, height: 0))
        if !loaded || shownColumns != view.columns || refit {
            loaded = true
            shownColumns = view.columns
            items = view.items
            tableCount = items.count
            table.reloadData()
        } else if items != view.items {
            let was = tableCount
            items = view.items
            let now = items.count
            if was != now {
                let paths = (min(was, now)..<max(was, now)).map { IndexPath(row: $0, section: 0) }
                table.performBatchUpdates {
                    self.tableCount = now
                    if now > was { table.insertRows(at: paths, with: .none) } else { table.deleteRows(at: paths, with: .none) }
                }
            }
            refreshRows(table)
        }
        showSelection(view.selection)
        if view.actions.active != active {
            active = view.actions.active
            for case let cell as FilesRowCell in table.visibleCells { cell.active = active }
        }
        // Tab in the pane beside: the keyboard here.
        if view.actions.keyboardRequest != keyboardRequest {
            keyboardRequest = view.actions.keyboardRequest
            table.becomeFirstResponder()
        }
    }

    /// The table selects the rows of `ids`, without telling anyone (the view's selection, already known).
    private func showSelection(_ ids: Set<String>) {
        guard let table else { return }
        let wanted = Set(items.indices.filter { ids.contains(items[$0].id) && $0 < tableCount })
        let shown = Set((table.indexPathsForSelectedRows ?? []).map(\.row))
        for row in shown.subtracting(wanted) {
            table.deselectRow(at: IndexPath(row: row, section: 0), animated: false)
        }
        for row in wanted.subtracting(shown) {
            table.selectRow(at: IndexPath(row: row, section: 0), animated: false, scrollPosition: .none)
        }
    }

    private func scroll(to row: Int) {
        guard let table, row >= 0, row < tableCount else { return }
        table.scrollToRow(at: IndexPath(row: row, section: 0), at: .none, animated: false)
    }

    private var selectedRows: [Int] {
        (table?.indexPathsForSelectedRows ?? []).map(\.row).filter { $0 < items.count }.sorted()
    }

    private var selectedItems: [FileItem] { selectedRows.map { items[$0] } }

    // MARK: Rows

    /// The cells the table has whose item changed show the new one, in place.
    private func refreshRows(_ table: UITableView) {
        var changed: [IndexPath] = []
        for case let cell as FilesRowCell in table.visibleCells {
            guard let path = table.indexPath(for: cell), path.row < items.count, let content = cell.content else { continue }
            if content.item != items[path.row] { changed.append(path) }
        }
        if !changed.isEmpty { table.reconfigureRows(at: changed) }
    }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { tableCount }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: FilesRowCell.identifier, for: indexPath)
        guard let cell = cell as? FilesRowCell, let shown, indexPath.row < items.count else { return cell }
        cell.content = FilesRowContent(item: items[indexPath.row], columns: fitted.isEmpty ? shown.columns.columns : fitted,
                                       selected: false,
                                       home: shown.home)
        cell.active = active
        cell.setNeedsUpdateConfiguration()
        return cell
    }

    // MARK: Selection and opening

    /// The selection is the coordinator's, and taps are its own recognizer's (`rowTapped`): the table changes no
    /// selection itself.
    func tableView(_ tableView: UITableView, willSelectRowAt indexPath: IndexPath) -> IndexPath? { nil }

    func tableView(_ tableView: UITableView, willDeselectRowAt indexPath: IndexPath) -> IndexPath? { nil }

    @objc private func rowTapped(_ recognizer: UITapGestureRecognizer) {
        guard !heldLong, let table else { return }
        if !table.isFirstResponder { _ = table.becomeFirstResponder() }
        let point = recognizer.location(in: table)
        guard let indexPath = table.indexPathForRow(at: point) else {
            choose([])
            return
        }
        tapped(indexPath.row, modifiers: recognizer.modifierFlags)
    }

    /// A tap on row `row`: with Command or Shift the selection changes; else the row is selected and opened.
    func tapped(_ row: Int, modifiers: UIKeyModifierFlags) {
        guard let shown, row < items.count else { return }
        if modifiers.contains(.command) {
            let rows = Set(selectedRows)
            choose(rows.contains(row) ? rows.subtracting([row]) : rows.union([row]))
            anchor = row
            return
        }
        if modifiers.contains(.shift), let anchor {
            choose(Set(min(anchor, row)...max(anchor, row)))
            return
        }
        choose([row])
        anchor = row
        shown.actions.open([items[row]])
    }

    /// The user chose `rows`: shown at once, and told.
    private func choose(_ rows: Set<Int>) {
        guard let shown else { return }
        let ids = Set(rows.filter { $0 < items.count }.map { items[$0].id })
        showSelection(ids)
        shown.selection = ids
    }

    // MARK: Touches and the menus

    func installGestures(on table: UITableView) {
        let tap = UITapGestureRecognizer(target: self, action: #selector(rowTapped(_:)))
        tap.delegate = self
        table.addGestureRecognizer(tap)
        self.tap = tap
        let press = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        press.minimumPressDuration = 0.5
        press.delegate = self
        press.cancelsTouchesInView = false
        table.addGestureRecognizer(press)
    }

    /// A new touch: not held long yet.
    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if recognizer === tap { heldLong = false }
        return true
    }

    /// The tap and the long press work alongside the table's own gestures (its scrolling, its drag's lift, its menu).
    func gestureRecognizer(_ recognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        true
    }

    /// A long press is no tap when it lifts (its menu or its drag took it).
    @objc private func longPressed(_ recognizer: UILongPressGestureRecognizer) {
        if recognizer.state == .began {
            dragging = false
            heldLong = true
        }
    }

    /// The row's menu: for the rows pressed, the row joining the selection when it is not in it, as in the Finder.
    func tableView(_ tableView: UITableView, contextMenuConfigurationForRowAt indexPath: IndexPath,
                   point: CGPoint) -> UIContextMenuConfiguration? {
        guard let shown, indexPath.row < items.count else { return nil }
        if !selectedRows.contains(indexPath.row) {
            choose([indexPath.row])
            anchor = indexPath.row
        }
        let entries = shown.actions.menu(selectedItems)
        guard !entries.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu.files(entries) }
    }

    /// Between and below the rows: the folder's menu.
    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
                                configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
        guard let shown else { return nil }
        if !selectedRows.isEmpty { choose([]) }
        let entries = shown.actions.menu([])
        guard !entries.isEmpty else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in UIMenu.files(entries) }
    }

    // MARK: Keys

    /// Up and Down select, Return opens the selection, Space is Quick Look's, Command-Delete moves to the Trash,
    /// letters select by name. False: not the table's.
    func handle(_ press: UIPress) -> Bool {
        guard let shown, let key = press.key else { return false }
        let flags = key.modifierFlags
        let plain = flags.isDisjoint(with: [.command, .control, .alternate])
        let code = key.keyCode
        if (plain && (code == .keyboardReturnOrEnter || code == .keypadEnter))
            || (flags.contains(.command) && code == .keyboardDownArrow) {
            let selected = selectedItems
            if !selected.isEmpty { shown.actions.open(selected) }
            return true
        }
        if plain, code == .keyboardUpArrow || code == .keyboardDownArrow {
            step(code == .keyboardUpArrow ? -1 : 1, extending: flags.contains(.shift))
            return true
        }
        let now = Date()
        // Space, but not while a name with a space in it is being typed.
        if plain, code == .keyboardSpacebar, !typeSelect.isTyping(at: now) {
            let selected = selectedItems
            if !selected.isEmpty { shown.actions.quickLook(selected) }
            return true
        }
        if flags.contains(.command), code == .keyboardDeleteOrBackspace {
            edit(.trash)
            return true
        }
        // The page's keys, when they can act: Tab with one pane shown goes on to UIKit.
        if let page = FileShortcut(key)?.edit, canEdit(page) {
            edit(page)
            return true
        }
        guard flags.isDisjoint(with: [.command, .control]), let typed = typeSelect.type(key.characters, at: now)
        else { return false }
        if let match = TypeSelectRun.match(typed, in: items), let row = items.firstIndex(of: match) {
            choose([row])
            anchor = row
            scroll(to: row)
        }
        return true
    }

    /// Up (-1) or Down (1): the row above the selection or below it, alone — or with Shift the range from the anchor.
    private func step(_ delta: Int, extending: Bool) {
        guard !items.isEmpty else { return }
        let selected = selectedRows
        let from = delta > 0 ? (selected.max() ?? -1) : (selected.min() ?? items.count)
        let to = min(max(from + delta, 0), items.count - 1)
        if extending, let anchor {
            choose(Set(min(anchor, to)...max(anchor, to)))
        } else {
            choose([to])
            anchor = to
        }
        scroll(to: to)
    }

    func edit(_ edit: FileEdit) {
        guard let shown, shown.actions.canEdit(edit) else { return }
        shown.actions.edit(edit)
    }

    func canEdit(_ edit: FileEdit) -> Bool { shown?.actions.canEdit(edit) ?? false }

    func editTitle(_ edit: FileEdit) -> String? { shown?.actions.editTitle(edit) }

    // MARK: Sorting

    /// A tap on a column's title: sorted by it, ascending — or the other way when it is sorted by it already.
    private func sortTapped(_ sort: FileSort) {
        guard let shown else { return }
        if shown.sort == sort {
            shown.ascending.toggle()
        } else {
            shown.sort = sort
            shown.ascending = true
        }
    }

    // MARK: Dragging out

    func tableView(_ tableView: UITableView, itemsForBeginning session: UIDragSession,
                   at indexPath: IndexPath) -> [UIDragItem] {
        let selected = selectedRows
        let rows = selected.contains(indexPath.row) ? selected : [indexPath.row]
        return rows.compactMap(dragItem)
    }

    func tableView(_ tableView: UITableView, itemsForAddingTo session: UIDragSession, at indexPath: IndexPath,
                   point: CGPoint) -> [UIDragItem] {
        dragItem(indexPath.row).map { [$0] } ?? []
    }

    func tableView(_ tableView: UITableView, dragSessionWillBegin session: UIDragSession) {
        dragging = true
    }

    /// Row `row` dragged: its item provider, and its host item for this app's drops (`localObject`).
    private func dragItem(_ row: Int) -> UIDragItem? {
        guard let shown, row < items.count else { return nil }
        let item = items[row]
        let drag = UIDragItem(itemProvider: FilesDrag.provider(for: item, host: shown.host, download: shown.actions.download))
        drag.localObject = DraggedHostItem(HostItem(host: shown.host, path: item.path))
        return drag
    }

    // MARK: Dropping in

    func tableView(_ tableView: UITableView, canHandle session: UIDropSession) -> Bool {
        session.hasItemsConforming(toTypeIdentifiers: [UTType.hostItem.identifier, UTType.item.identifier])
    }

    /// This app's items on the host shown, or on another place a pane opened, that a drop session holds (by their
    /// `localObject`).
    private func localItems(_ session: UIDropSession) -> [HostItem] {
        guard let shown else { return [] }
        return session.items.compactMap { ($0.localObject as? DraggedHostItem)?.item }
            .filter { FilesDrag.takes($0, on: shown.host) }
    }

    func tableView(_ tableView: UITableView, dropSessionDidUpdate session: UIDropSession,
                   withDestinationIndexPath destination: IndexPath?) -> UITableViewDropProposal {
        let folder = folderRow(destination, session)
        container?.setDropTarget(folder == nil)
        // This app's items on the same host move; anything else is copied (another place's by the core, the rest up).
        let local = localItems(session)
        let operation: UIDropOperation = local.count == session.items.count && FilesDrag.moves(local, on: shown?.host ?? "")
            ? .move : .copy
        return folder == nil ? UITableViewDropProposal(operation: operation, intent: .unspecified)
            : UITableViewDropProposal(operation: operation, intent: .insertIntoDestinationIndexPath)
    }

    func tableView(_ tableView: UITableView, performDropWith coordinator: UITableViewDropCoordinator) {
        container?.setDropTarget(false)
        guard let shown else { return }
        let folder = coordinator.proposal.intent == .insertIntoDestinationIndexPath
            ? folderRow(coordinator.destinationIndexPath, coordinator.session) : nil
        let into = folder.map { items[$0].path } ?? shown.folder
        let local = coordinator.items.compactMap { item -> HostItem? in
            guard let host = (item.dragItem.localObject as? DraggedHostItem)?.item, FilesDrag.takes(host, on: shown.host)
            else { return nil }
            return host
        }
        if !local.isEmpty { shown.actions.dropItems(local, into, false) }
        let outside = coordinator.items.filter { item in
            guard let host = (item.dragItem.localObject as? DraggedHostItem)?.item else { return true }
            return !FilesDrag.takes(host, on: shown.host)
        }.map(\.dragItem.itemProvider)
        guard !outside.isEmpty else { return }
        let actions = shown.actions
        Task { @MainActor in
            let (items, files) = await FilesDrag.split(outside, host: shown.host)
            if !items.isEmpty { actions.dropItems(items, into, false) }
            if !files.isEmpty { actions.dropFiles(files, into) }
        }
    }

    func tableView(_ tableView: UITableView, dropSessionDidExit session: UIDropSession) {
        container?.setDropTarget(false)
    }

    func tableView(_ tableView: UITableView, dropSessionDidEnd session: UIDropSession) {
        container?.setDropTarget(false)
    }

    /// The folder row a drag over `destination` goes into: the row there when it is a folder and not one of the rows
    /// dragged; else none (the drop goes into the folder shown).
    private func folderRow(_ destination: IndexPath?, _ session: UIDropSession) -> Int? {
        guard let row = destination?.row, row < items.count, items[row].folder else { return nil }
        return localItems(session).contains { $0.path == items[row].path } ? nil : row
    }
}

/// An item of this app dragged, as this app's drops see it (`UIDragItem.localObject`).
final class DraggedHostItem: NSObject {
    let item: HostItem

    init(_ item: HostItem) {
        self.item = item
    }
}
#endif
