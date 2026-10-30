//
//  @file        FilesView.swift
//  @description The file manager's page — the sidebar's SFTP (Docs/design/03-FILES.md §2; design README §5, after
//               SiliconDesk's sdfile): a host chosen from the book, its folder under a path bar with Back, Forward,
//               Enclosing Folder, the host's places and the search of the folder or its subfolders, the folder as a
//               table of Name, Permissions, Size and Modified or as icons with thumbnails (the Mac and the iPad) or a
//               list (the iPhone), the Trash with where each item came from, each item's menu, New Folder, Upload from
//               Files or Photos, dragging items out, in and onto folders, copy, cut and paste, undo, and a status line
//               with the change running and the files on their way.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  The work is FilesModel's; this draws it and asks what must be asked (a name taken, deleting for good). The
//  collections are the platform's own tables (FilesTable: AppKit's on the Mac, UIKit's on the iPad) and the icon view
//  (FilesGrid), which carry the items' drags, drops, menus and editing keys (FilesCollection.swift); the iPhone keeps
//  the design's inset list.
//
//  Quick Look and sharing take the file downloaded into the app's caches first, as a pane's links do (HostFiles.swift);
//  this device's own files are themselves.
//
//  A page may show two of these side by side (FilesPage, 03-FILES.md §2.1): each a place, a host or this device, with
//  `other` the pane beside it, which "Copy to …" in an item's menu copies into, as a drag across does, and "Move to …"
//  moves into when both show one place (between places items are only copied, §2.1). The keys of both, Tab to the pane
//  beside, New Folder and Move Item Here are FileShortcut's, the same in every collection (Kennt, 2026-10-30).
//
//  On the iPhone (compact width) the place chosen is pushed onto the tab's navigation stack over the chooser, so the
//  system's back button and edge swipe go back to choose another; swapped in place, the folder left only the last item
//  of two menus for that, which Kennt did not find (2026-10-26: "no way out to another device").
//

import Hosts
import PhotosUI
import QuickLook
import SDCoreBridge
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct FilesView: View {
    @Bindable var model: FilesModel
    let connect: ConnectModel
    /// The search: the header's field, the window's text.
    @Binding var search: String
    /// The pane beside this one, when the page shows two (FilesPage).
    var other: FilesModel?
    /// Whether the page shows two panes, and its switch (nil: the page cannot, as on the iPhone).
    var split: Binding<Bool>?
    /// This pane's side of two; nil: the page shows one.
    var side: FileSide?
    /// Whether this pane is the one in use, of two (FilesPage): another's selection is drawn grey.
    var active = true
    /// Gives the pane beside the keyboard (Tab); nil: none.
    var switchSide: (() -> Void)?
    /// Closes this pane of two, the other staying (FilesPage); nil: the page shows one.
    var closePane: (() -> Void)?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var editMode = EditMode.inactive
    #endif
    @State private var dialog: DialogContent?
    @State private var choosing: PlaceQuestion?
    @State private var info: FileInfoModel?
    /// The text viewer shown (FileTextView).
    @State private var viewing: FileTextModel?
    @State private var preview: URL?
    @State private var sharing: SharedFile?
    @State private var pickingFiles = false
    @State private var pickingPhotos = false
    /// Picking a folder in Files for this device's places (the iPad and iPhone).
    @State private var pickingFolder = false
    @State private var photos: [PhotosPickerItem] = []

    var body: some View {
        Group {
            #if os(iOS)
            if sizeClass == .compact {
                picker(titled: false)
                    .navigationTitle("SFTP")
                    .navigationBarTitleDisplayMode(.large)
                    .navigationDestination(isPresented: placeOpen) { compact }
            } else if model.destination == nil {
                picker(titled: true)
            } else {
                regular
            }
            #else
            if model.destination == nil { picker(titled: true) } else { regular }
            #endif
        }
        .background(SD.bg)
        .task(id: model.destination.map(ConnectModel.key)) { await model.follow() }
        .task(id: SearchKey(text: search, scope: model.searchScope, path: model.path)) {
            // A pause in typing starts the search of subfolders; the folder's own search filters at once.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            model.search(search)
        }
        .quickLookPreview($preview)
        .dialogSheet(item: $dialog)
        .onChange(of: model.nameTaken?.id) {
            if let question = model.nameTaken { dialog = FilesQuestions.nameTaken(question, model: model) }
        }
        .sheet(item: $choosing) { question in
            FolderChooser(model: model, question: question) { choosing = nil }
        }
        .sheet(item: $info) { info in
            FileInfoSheet(files: model, info: info) { self.info = nil }
        }
        .fileTextViewer($viewing) { textViewer($0) }
        #if os(iOS)
        .sheet(item: $sharing) { file in ShareSheet(url: file.url).ignoresSafeArea() }
        #endif
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.upload(HostFiles.stage(picked: urls)) }
        }
        .fileImporter(isPresented: $pickingFolder, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                PickedFolders.shared.add(url)
                model.go(to: url.path(percentEncoded: false))
            }
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: 50,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
        .onChange(of: photos) {
            let picked = photos
            guard !picked.isEmpty else { return }
            photos = []
            Task { @MainActor in
                var files: [StagedFile] = []
                for item in picked {
                    if let file = try? await item.loadTransferable(type: PickedFile.self) { files.append(file.staged) }
                }
                model.upload(files)
            }
        }
    }

    /// What starts a search of subfolders again.
    private struct SearchKey: Equatable {
        let text: String
        let scope: FileSearchScope
        let path: String
    }

    private var shown: [FileItem] { model.shown(matching: search) }

    private var columns: FilesColumns {
        if model.showsFound(for: search) { return .search }
        return model.isTrash ? .trash : .folder
    }

    /// The icon view is shown: chosen, and not for the Trash or a search, which are always tables (sdfile's rule).
    private var showsIcons: Bool { model.asIcons && !model.showsFound(for: search) && !model.isTrash }

    // MARK: The Mac and the iPad

    private var regular: some View {
        VStack(spacing: 0) {
            pathBar
            Rectangle().fill(SD.sep).frame(height: 1)
            if let problem = model.problem, model.items.isEmpty {
                problemView(problem)
            } else if showsIcons {
                FilesGrid(items: shown, selection: $model.selection, host: model.hostKey, folder: model.path,
                          actions: actions, thumbnail: { model.thumbnails.image(for: $0) })
                    .overlay { if model.loading && model.items.isEmpty { ProgressView() } }
                    .accessibilityIdentifier("files.grid")
            } else {
                FilesTable(items: shown, selection: $model.selection, sort: $model.sort, ascending: $model.ascending,
                           columns: columns, host: model.hostKey, home: model.home, folder: model.path, actions: actions)
                    .overlay { if model.loading && model.items.isEmpty { ProgressView() } }
                    .accessibilityIdentifier("files.table")
            }
            FilesStatusLine(model: model, count: shown.count, searching: model.showsFound(for: search))
        }
    }

    /// README §5: Back, Forward and Enclosing Folder, the host's places and the steps to the folder, the search with
    /// its scope, the folder's menu, Upload.
    private var pathBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 2) {
                barButton("chevron.left", "Back", enabled: !model.backStack.isEmpty) { model.goBack() }
                barButton("chevron.right", "Forward", enabled: !model.forwardStack.isEmpty) { model.goForward() }
                barButton("arrow.up", "Enclosing Folder", enabled: model.enclosing != nil) {
                    if let up = model.enclosing { model.go(to: up) }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Menu {
                        FilesPlacesMenu(model: model, connect: connect, open: { model.go(to: $0) },
                                        addFolder: model.isDevice && FilesModel.picksFolders ? { pickingFolder = true } : nil)
                    } label: {
                        Text(model.hostName).foregroundStyle(SD.sub)
                            .frame(height: Self.barButtonSize).contentShape(Rectangle())
                    }
                    .menuStyle(.button).buttonStyle(.plain).fixedSize()
                    .accessibilityIdentifier("files.places")
                    ForEach(Array(model.steps.enumerated()), id: \.offset) { index, step in
                        Text("›").foregroundStyle(SD.faint)
                        let last = index == model.steps.count - 1
                        Button { model.go(to: step.path) } label: {
                            // The bar's height, not the text's, is hit.
                            Text(step.name).frame(height: Self.barButtonSize).contentShape(Rectangle())
                        }
                            .buttonStyle(.plain)
                            .foregroundStyle(last ? SD.tint : SD.sub)
                            .fontWeight(last ? .semibold : .regular)
                            .hostItemDrop(host: model.hostKey) { items, copy in
                                model.drop(items, into: step.path, copy: copy)
                            }
                    }
                }
                .font(.system(size: 13.5))
            }
            // A path longer than its room scrolls, kept at its end: the folder shown is the step that must be seen.
            .defaultScrollAnchor(.trailing, for: .initialOffset)
            .defaultScrollAnchor(.trailing, for: .sizeChanges)
            // Two panes leave each half little room: the path is laid out first and the search takes what is left,
            // so a place's name ("This iPad") is not cut by a field of a fixed width.
            .layoutPriority(split?.wrappedValue == true ? 1 : 0)
            if !search.trimmingCharacters(in: .whitespaces).isEmpty {
                Picker("Search", selection: $model.searchScope) {
                    ForEach(FileSearchScope.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                .accessibilityIdentifier("files.searchScope")
            }
            // Two panes leave each half the width: a shorter field, which says less.
            let halved = split?.wrappedValue == true
            SDSearchField(prompt: halved ? "Search" : "Search in \(model.steps.last?.name ?? "folder")", text: $search,
                          height: 32)
                .frame(minWidth: halved ? 96 : 220, maxWidth: halved ? 140 : 220)
            folderMenu
            // One pane opens a second; each of two closes itself (FilesPage's notes).
            if let closePane {
                barButton("xmark", "Close Pane", enabled: true, action: closePane)
                    .accessibilityIdentifier("files.closePane")
            } else if let split, !split.wrappedValue {
                barButton("rectangle.split.2x1", "Show Two Panes", enabled: true) { split.wrappedValue = true }
                    .accessibilityIdentifier("files.split")
            }
            Button { pickingFiles = true } label: {
                // Two panes leave each half the width: the button's word goes, its symbol stays.
                if split?.wrappedValue == true {
                    Image(systemName: "arrow.up").accessibilityLabel("Upload")
                } else {
                    Label("Upload", systemImage: "arrow.up")
                }
            }
                .buttonStyle(SDButtonStyle(kind: .primary, height: 32))
                .contextMenu {
                    Button("From Files…", systemImage: "folder") { pickingFiles = true }
                    #if os(iOS)
                    Button("From Photos…", systemImage: "photo") { pickingPhotos = true }
                    #endif
                }
                .disabled(model.isTrash)
                .accessibilityIdentifier("files.upload")
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    /// A path bar button's square, points: the Mac's pointer, the iPad's finger (the bar is 52 high).
    #if os(macOS)
    private static let barButtonSize: CGFloat = 32
    #else
    private static let barButtonSize: CGFloat = 40
    #endif

    /// A button of the path bar: its whole square is hit, not its symbol's strokes alone, which a plain button takes
    /// (Kennt, 2026-10-30: Back and Forward were hard to hit); a finger's on the iPad.
    private func barButton(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold))
                .frame(width: Self.barButtonSize, height: Self.barButtonSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? SD.text : SD.faint)
        .disabled(!enabled)
        .accessibilityLabel(label)
        .help(label)
    }

    /// The folder's own menu (•••): what is made in it, undo and redo, how it is shown, and the Trash's Empty Trash.
    private var folderMenu: some View {
        Menu {
            if !model.isTrash {
                Button("New Folder…", systemImage: "folder.badge.plus") { ask(.newFolder) }
                #if os(iOS)
                Button("Upload from Photos…", systemImage: "photo") { pickingPhotos = true }
                #endif
                Button("Paste", systemImage: "doc.on.clipboard") { model.paste() }.disabled(!model.canPaste)
            }
            Divider()
            Button(model.history.undoTitle ?? "Undo", systemImage: "arrow.uturn.backward") { model.undo() }
                .disabled(!model.canUndo)
            Button(model.history.redoTitle ?? "Redo", systemImage: "arrow.uturn.forward") { model.redo() }
                .disabled(!model.canRedo)
            Divider()
            if !model.isTrash {
                Picker("View", selection: $model.asIcons) {
                    Label("as List", systemImage: "list.bullet").tag(false)
                    Label("as Icons", systemImage: "square.grid.2x2").tag(true)
                }
            }
            Toggle("Show Hidden Files", isOn: $model.showsHidden)
            Picker("Sort By", selection: $model.sort) {
                ForEach(sorts) { Text(sortTitle($0)).tag($0) }
            }
            Divider()
            if model.isTrash {
                Button("Empty Trash…", systemImage: "trash.slash", role: .destructive) {
                    dialog = FilesQuestions.emptyTrash(model: model)
                }
                .disabled(model.items.isEmpty)
            }
            Button("Reload", systemImage: "arrow.clockwise") { model.reload() }
            Button("Choose Another Place", systemImage: "server.rack") { model.close() }
            if let closePane {
                Button("Close Pane", systemImage: "xmark", action: closePane)
            }
        } label: {
            // Its whole square is hit, as the bar's buttons' (barButton).
            Image(systemName: "ellipsis.circle").font(.system(size: 17)).foregroundStyle(SD.sub)
                .frame(width: Self.barButtonSize, height: Self.barButtonSize)
                .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).fixedSize()
        .accessibilityLabel("Folder")
        .accessibilityIdentifier("files.folderMenu")
    }

    /// The orders the columns shown offer.
    private var sorts: [FileSort] {
        switch columns {
        case .folder: [.name, .size, .modified]
        case .search: [.name, .location, .size, .modified]
        case .trash: [.name, .location, .deleted, .size]
        }
    }

    private func sortTitle(_ sort: FileSort) -> String {
        sort == .location && columns == .trash ? "Original Location" : sort.title
    }

    private func problemView(_ problem: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 30)).foregroundStyle(SD.amber)
            Text(problem).font(.system(size: 14)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
            HStack {
                Button("Try Again") { model.reload() }.buttonStyle(.sdSecondary)
                if model.enclosing != nil {
                    Button("Home") { model.go(to: "~") }.buttonStyle(.sdSecondary)
                }
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: What the collections do

    private var actions: FilesCollectionActions {
        FilesCollectionActions(
            open: { open($0) },
            quickLook: { quickLook($0) },
            menu: { menu(for: $0) },
            dropItems: { items, folder, copy in model.drop(items, into: folder, copy: copy) },
            dropFiles: { files, folder in model.upload(files, into: folder) },
            download: { await model.download($0) },
            edit: { edit($0) },
            canEdit: { canEdit($0) },
            editTitle: { edit in
                switch edit {
                case .undo: model.history.undoTitle
                case .redo: model.history.redoTitle
                default: nil
                }
            },
            active: active,
            keyboardRequest: model.keyboardRequest)
    }

    private var selected: [FileItem] { model.items(model.selection) }

    /// The pane beside, when the selection can go there: it shows a folder and does nothing else, and it is on the side
    /// `toward` (any side when nil).
    private func otherPane(toward: FileSide?) -> FilesModel? {
        guard let other, other.destination != nil, !other.path.isEmpty, !other.isTrash, other.running == nil else {
            return nil
        }
        if let toward, let side, toward == side { return nil }
        return other
    }

    /// Whether items can be moved to `other`: it shows the same place (between places they are only copied, §2.1).
    private func movesTo(_ other: FilesModel) -> Bool { other.hostKey == model.hostKey && !model.isTrash }

    /// Moves `items` into the folder the pane beside shows, on the same place.
    private func moveToOther(_ items: [FileItem], _ other: FilesModel) {
        guard movesTo(other) else { return }
        other.place(items.map(\.path).filter { ($0 as NSString).deletingLastPathComponent != other.path },
                    into: other.path, .move)
    }

    /// Copies `items` into the folder the pane beside shows: there, on one host; by the core, between two places.
    private func copyToOther(_ items: [FileItem], _ other: FilesModel) {
        guard let from = model.destination else { return }
        if other.hostKey == model.hostKey {
            other.place(items.map(\.path), into: other.path, .copy)
        } else {
            other.copyIn(items.map(\.path), from: from, into: other.path)
        }
    }

    private func edit(_ edit: FileEdit) {
        switch edit {
        case .copy: model.copy(selected)
        case .cut: model.cut(selected)
        case .paste: model.paste()
        case .selectAll: model.selection = Set(shown.map(\.id))
        case .trash:
            if model.isTrash {
                dialog = FilesQuestions.deleteImmediately(selected, model: model)
            } else {
                model.trash(selected)
            }
        case .undo: model.undo()
        case .redo: model.redo()
        case .newFolder: ask(.newFolder)
        case .pasteMoving: model.pasteMoving()
        case .switchSide: switchSide?()
        case .copyToOther(let toward):
            if let other = otherPane(toward: toward) { copyToOther(selected, other) }
        case .moveToOther(let toward):
            if let other = otherPane(toward: toward) { moveToOther(selected, other) }
        }
    }

    private func canEdit(_ edit: FileEdit) -> Bool {
        switch edit {
        case .copy: !selected.isEmpty
        case .cut: !selected.isEmpty && !model.isTrash
        case .paste: model.canPaste && !model.isTrash
        case .selectAll: !shown.isEmpty
        case .trash: !selected.isEmpty && model.running == nil
        case .undo: model.canUndo
        case .redo: model.canRedo
        case .newFolder: model.destination != nil && !model.path.isEmpty && !model.isTrash && model.running == nil
        case .pasteMoving: model.canPasteMoving && model.running == nil
        case .switchSide: switchSide != nil
        case .copyToOther(let toward): !selected.isEmpty && otherPane(toward: toward) != nil
        case .moveToOther(let toward):
            !selected.isEmpty && model.running == nil && otherPane(toward: toward).map(movesTo) == true
        }
    }

    /// The items' menu; for none, the folder's.
    private func menu(for items: [FileItem]) -> [FileMenuEntry] {
        guard !items.isEmpty else {
            if model.isTrash {
                return [.action(title: "Empty Trash…", symbol: "trash.slash", destructive: true,
                                enabled: !model.items.isEmpty, run: { dialog = FilesQuestions.emptyTrash(model: model) })]
            }
            return [
                .action(title: "New Folder…", symbol: "folder.badge.plus",
                        keys: FileShortcut.shown(for: .newFolder, toward: .right), run: { ask(.newFolder) }),
                .action(title: "Paste", symbol: "doc.on.clipboard", enabled: model.canPaste, run: { model.paste() }),
                .action(title: "Move Item Here", symbol: "arrow.down.doc", enabled: model.canPasteMoving,
                        keys: FileShortcut.shown(for: .pasteMoving, toward: .right), run: { model.pasteMoving() }),
                .action(title: "Upload…", symbol: "arrow.up", run: { pickingFiles = true }),
            ]
        }
        let one = items.count == 1 ? items[0] : nil
        if model.isTrash && !model.showsFound(for: search) {
            var entries: [FileMenuEntry] = [
                .action(title: "Put Back", symbol: "arrow.uturn.backward",
                        enabled: model.trashRecords && items.allSatisfy { !$0.trashedFrom.isEmpty },
                        run: { model.putBack(items) }),
            ]
            if let one, !one.folder {
                entries.append(.action(title: "Quick Look", symbol: "eye", run: { quickLook([one]) }))
            }
            if let one { entries.append(.action(title: "Get Info", symbol: "info.circle", run: { info = model.info(for: one) })) }
            entries += [
                .divider,
                .action(title: "Delete Immediately…", symbol: "trash.slash", destructive: true,
                        run: { dialog = FilesQuestions.deleteImmediately(items, model: model) }),
            ]
            return entries
        }
        var entries: [FileMenuEntry] = []
        if let one {
            entries.append(.action(title: one.folder ? "Open" : "Quick Look", symbol: one.folder ? "folder" : "eye",
                                   run: { open([one]) }))
            if one.location != model.path {
                entries.append(.action(title: "Show in Folder", symbol: "folder", run: { model.reveal(one) }))
            }
            entries.append(.action(title: "Get Info", symbol: "info.circle", run: { info = model.info(for: one) }))
        }
        if items.allSatisfy({ !$0.folder }) {
            #if os(iOS)
            if let one { entries.append(.action(title: "Share…", symbol: "square.and.arrow.up", run: { share(one) })) }
            #else
            if !model.isDevice {
                entries.append(.action(title: "Download to Downloads", symbol: "arrow.down.circle",
                                       run: { downloadToMac(items) }))
            }
            #endif
        }
        if let other, other.destination != nil, !other.path.isEmpty, !other.isTrash {
            // The place by its name, and the folder there unless it is its home: "Copy to GPU Box › outputs".
            let folder = other.path == other.home ? "" : " \u{203A} " + (other.steps.last?.name ?? "")
            // Toward the pane beside, as the keys say it (Shift-Command and the arrow to its side).
            let toward: FileSide = side == .right ? .left : .right
            entries.append(.action(title: "Copy to \(other.hostName)\(folder)",
                                   symbol: "rectangle.righthalf.inset.filled.arrow.right",
                                   enabled: other.running == nil,
                                   keys: FileShortcut.shown(for: .copyToOther(toward: toward), toward: toward),
                                   run: { copyToOther(items, other) }))
            if movesTo(other) {
                entries.append(.action(title: "Move to \(other.hostName)\(folder)",
                                       symbol: "rectangle.righthalf.inset.filled.arrow.right",
                                       enabled: other.running == nil && model.running == nil,
                                       keys: FileShortcut.shown(for: .moveToOther(toward: toward), toward: toward),
                                       run: { moveToOther(items, other) }))
            }
        }
        entries.append(.divider)
        if let one { entries.append(.action(title: "Rename…", symbol: "pencil", run: { ask(.rename(one)) })) }
        let together = items.allSatisfy { $0.location == items[0].location }
        entries += [
            .action(title: "Duplicate", symbol: "plus.square.on.square", enabled: together, run: { model.duplicate(items) }),
            .action(title: one.map { "Compress \u{201C}\($0.name)\u{201D}" } ?? "Compress \(items.count) Items",
                    symbol: "archivebox", enabled: together, run: { model.compress(items) }),
        ]
        if let one, one.isArchive {
            entries.append(.action(title: "Extract", symbol: "archivebox.fill", run: { model.extract(one) }))
        }
        entries += [
            .action(title: "Move To…", symbol: "folder", run: { choosing = PlaceQuestion(items: items, move: true) }),
            .action(title: "Copy To…", symbol: "doc.on.doc", run: { choosing = PlaceQuestion(items: items, move: false) }),
            .divider,
            .action(title: "Copy", symbol: "doc.on.doc", run: { model.copy(items) }),
            .action(title: "Cut", symbol: "scissors", run: { model.cut(items) }),
            .action(title: "Copy Path", symbol: "link", run: { Clipboard.copy(items.map(\.path).joined(separator: "\n")) }),
        ]
        if let one, one.folder, let hostID = model.hostID,
           !connect.book.favourites(of: hostID).contains(where: { $0.path == one.path }) {
            entries.append(.action(title: "Add to Favourites", symbol: "star", run: {
                connect.save(SavedFavourite(hostID: hostID, path: one.path))
            }))
        }
        entries += [
            .divider,
            .action(title: one?.link == true ? "Move Link to Trash" : "Move to Trash", symbol: "trash", destructive: true,
                    run: { model.trash(items) }),
        ]
        return entries
    }

    private func ask(_ question: NameQuestion) {
        dialog = FilesQuestions.name(question, model: model)
    }

    /// A folder opens; a file is shown in Quick Look.
    private func open(_ items: [FileItem]) {
        guard items.count == 1, let item = items.first else { return }
        if item.folder {
            model.go(to: item.path)
        } else {
            quickLook([item])
        }
    }

    /// A file shown: text in the text viewer, anything else in Quick Look. A file whose name says nothing (no
    /// extension, an executable) is asked of the host first, which says whether it is text.
    private func quickLook(_ items: [FileItem]) {
        guard let item = items.first(where: { !$0.folder }) else { return }
        switch Self.isText(item) {
        case true?:
            guard let viewer = model.textViewer(for: item) else { return }
            viewer.load()
            viewing = viewer
        case nil:
            guard let viewer = model.textViewer(for: item) else { return }
            viewer.load { text in if text { viewing = viewer } else { previewFile(item) } }
        case false?:
            previewFile(item)
        }
    }

    private func previewFile(_ item: FileItem) {
        model.download(item) { url in if let url { preview = url } }
    }

    /// Whether `item` opens in the text viewer: true by its name or type, false for what Quick Look shows (pictures,
    /// films, PDF, documents, archives), nil when only its bytes can tell.
    static func isText(_ item: FileItem) -> Bool? {
        if FileSyntax.of(name: item.name) != .plain { return true }
        let type = item.type
        if type.conforms(to: .text) || type.conforms(to: .sourceCode) || type.conforms(to: .json)
            || type.conforms(to: .yaml) || type.conforms(to: .shellScript) || type.conforms(to: .log)
            || type.conforms(to: .xml) || type.conforms(to: .commaSeparatedText) {
            return true
        }
        if type.isDynamic || type == .data || type == .unixExecutable || type == .executable { return nil }
        return false
    }

    private func textViewer(_ viewer: FileTextModel) -> some View {
        let item = viewer.item
        #if os(iOS)
        let share: () -> Void = { share(item) }
        #else
        let share: () -> Void = { downloadToMac([item]) }
        #endif
        return FileTextView(model: viewer, location: model.written(item.location), share: share,
                            quickLook: { viewing = nil; previewFile(item) }) { viewing = nil }
    }

    #if os(iOS)
    private func share(_ item: FileItem) {
        model.download(item) { url in if let url { sharing = SharedFile(url: url) } }
    }
    #else
    /// Downloads into the Mac's Downloads, a name taken there numbered as the Finder does, and shows them there.
    private func downloadToMac(_ items: [FileItem]) {
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        for item in items {
            model.download(item) { url in
                guard let url else { return }
                let target = Self.free(item.name, in: downloads)
                do {
                    try FileManager.default.moveItem(at: url, to: target)
                    NSWorkspace.shared.activateFileViewerSelecting([target])
                } catch {
                    NSLog("sdTerm: a download could not be put in Downloads: %@", String(describing: error))
                }
            }
        }
    }

    private static func free(_ name: String, in folder: URL) -> URL {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        var n = 1
        while true {
            let candidate = n == 1 ? name : "\(stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)")
            let url = folder.appendingPathComponent(candidate)
            if !FileManager.default.fileExists(atPath: url.path) { return url }
            n += 1
        }
    }
    #endif

    nonisolated static func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    /// The hosts and this device to choose from, before a place is open; `titled` heads it with its own title (the
    /// iPhone's navigation bar holds the tab's).
    private func picker(titled: Bool) -> some View {
        FilesHostPicker(connect: connect, titled: titled) { host in
            model.open(connect.destination(host), hostName: host.title, hostID: host.id)
        } openDevice: {
            model.open(DeviceFiles.destination, hostName: DeviceFiles.name, hostID: nil)
        }
    }

    // MARK: The iPhone

    #if os(iOS)
    /// Whether a place is open, pushed over the chooser on the iPhone; going back closes it.
    private var placeOpen: Binding<Bool> {
        Binding(get: { model.destination != nil }, set: { open in if !open { model.close() } })
    }

    /// README §5's iPhone: a large title with the host and folder under it, an inset list (or the icons), Upload and •••
    /// in the navigation bar, the places in a menu, the transfers under the list; Select picks items for the bar at the
    /// bottom.
    private var compact: some View {
        Group {
            if showsIcons {
                FilesGrid(items: shown, selection: $model.selection, host: model.hostKey, folder: model.path,
                          actions: actions, thumbnail: { model.thumbnails.image(for: $0) })
                    .safeAreaInset(edge: .bottom) { compactStatus }
                    .accessibilityIdentifier("files.grid")
            } else {
                compactList
            }
        }
        .navigationTitle(model.steps.last?.name ?? model.hostName)
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $search, prompt: model.searchScope == .folder ? "Search in this folder" : "Search in subfolders")
        .searchScopes($model.searchScope) {
            ForEach(FileSearchScope.allCases) { Text($0.title).tag($0) }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarLeading) {
                Button { if let up = model.enclosing { model.go(to: up) } } label: { Image(systemName: "arrow.up") }
                    .disabled(model.enclosing == nil)
                    .accessibilityLabel("Enclosing Folder")
                Menu {
                    FilesPlacesMenu(model: model, connect: connect, open: { model.go(to: $0) },
                                    addFolder: model.isDevice && FilesModel.picksFolders ? { pickingFolder = true } : nil)
                } label: {
                    Image(systemName: "sidebar.left")
                }
                .accessibilityLabel("Places")
                .accessibilityIdentifier("files.places")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !showsIcons {
                    Button(editMode.isEditing ? "Done" : "Select") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        if !editMode.isEditing { model.selection = [] }
                    }
                    .accessibilityIdentifier("files.select")
                }
                Menu {
                    Button("From Files…", systemImage: "folder") { pickingFiles = true }
                    Button("From Photos…", systemImage: "photo") { pickingPhotos = true }
                } label: {
                    Image(systemName: "arrow.up.circle")
                }
                .disabled(model.isTrash)
                .accessibilityLabel("Upload")
                folderMenu
            }
            if editMode.isEditing {
                ToolbarItemGroup(placement: .bottomBar) { selectionBar }
            }
        }
        .environment(\.editMode, $editMode)
    }

    private var compactList: some View {
        List(selection: $model.selection) {
            Section {
                ForEach(shown) { item in compactRow(item).tag(item.id) }
                if shown.isEmpty && !model.loading && !model.searching {
                    Text(model.problem ?? (search.isEmpty ? "This folder is empty." : "Nothing here matches."))
                        .font(.system(size: 14)).foregroundStyle(model.problem == nil ? SD.faint : SD.red)
                        .listRowBackground(SD.card)
                }
            } header: {
                Text(verbatim: "\(model.hostName) · \(model.shownPath) · \(FilesModel.count(shown.count))")
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.sub).textCase(nil)
            }
            if model.running != nil || !model.report.isEmpty || !model.transfers.isEmpty || model.showsFound(for: search) {
                Section {
                    FilesStatusLine(model: model, count: shown.count, searching: model.showsFound(for: search), compact: true)
                        .listRowBackground(SD.card)
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .refreshable { model.reload() }
        .onDrop(of: [.fileURL, .image, .movie, .data], isTargeted: nil) { providers in upload(providers) }
    }

    @ViewBuilder private var compactStatus: some View {
        if model.running != nil || !model.report.isEmpty || !model.transfers.isEmpty {
            FilesStatusLine(model: model, count: shown.count, searching: false)
        }
    }

    /// What the items picked with Select can do.
    @ViewBuilder private var selectionBar: some View {
        let items = selected
        Button("Move To…", systemImage: "folder") { choosing = PlaceQuestion(items: items, move: true) }
            .disabled(items.isEmpty)
        Spacer()
        Button("Copy To…", systemImage: "doc.on.doc") { choosing = PlaceQuestion(items: items, move: false) }
            .disabled(items.isEmpty)
        Spacer()
        Menu {
            FileMenu(entries: menu(for: items))
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .disabled(items.isEmpty)
        Spacer()
        Button(model.isTrash ? "Delete" : "Trash", systemImage: "trash", role: .destructive) {
            if model.isTrash {
                dialog = FilesQuestions.deleteImmediately(items, model: model)
            } else {
                model.trash(items)
            }
        }
        .disabled(items.isEmpty)
    }

    private func compactRow(_ item: FileItem) -> some View {
        Button { if !editMode.isEditing { open([item]) } } label: {
            HStack(spacing: 12) {
                FileIcon(item: item, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.name).font(.system(size: 15.5)).foregroundStyle(item.broken ? SD.faint : SD.text).lineLimit(1)
                    Text(verbatim: detail(of: item))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(SD.faint).lineLimit(1)
                }
                Spacer(minLength: 0)
                if item.folder {
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(SD.faint)
                }
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(SD.text)
        .listRowBackground(SD.card)
        .swipeActions(edge: .trailing) {
            if model.isTrash {
                Button("Delete", systemImage: "trash.slash", role: .destructive) {
                    dialog = FilesQuestions.deleteImmediately([item], model: model)
                }
                Button("Put Back", systemImage: "arrow.uturn.backward") { model.putBack([item]) }
                    .tint(SD.sub)
                    .disabled(item.trashedFrom.isEmpty)
            } else {
                Button("Trash", systemImage: "trash", role: .destructive) { model.trash([item]) }
                Button("Rename", systemImage: "pencil") { ask(.rename(item)) }.tint(SD.sub)
            }
        }
        .contextMenu { FileMenu(entries: menu(for: [item])) }
        .onDrag { provider(for: item) }
        .accessibilityIdentifier("files.row.\(item.name)")
    }

    /// A row's second line: where it was (the Trash), its folder (a search), or its permissions; its size and date.
    private func detail(of item: FileItem) -> String {
        let first: String? = if model.isTrash {
            item.trashedFrom.isEmpty ? nil : model.written((item.trashedFrom as NSString).deletingLastPathComponent)
        } else if model.showsFound(for: search) {
            model.written(item.location)
        } else {
            item.permissions
        }
        let date = (model.isTrash ? item.trashedAt : nil) ?? item.modified
        return [first, item.folder ? nil : Self.size(item.size), date.formatted(date: .abbreviated, time: .shortened)]
            .compactMap { $0 }.joined(separator: "  ")
    }

    /// An item dragged out of the list: its file, downloaded when it is dropped (so Photos gets the picture itself), and
    /// this app's item, which its own drops take.
    private func provider(for item: FileItem) -> NSItemProvider {
        let provider = NSItemProvider()
        provider.suggestedName = item.name
        let host = HostItem(host: model.hostKey, path: item.path)
        provider.registerDataRepresentation(for: .hostItem, visibility: .ownProcess) { completion in
            completion(host.data, nil)
            return nil
        }
        if !item.folder {
            let model = model
            provider.registerFileRepresentation(for: item.type, visibility: .all, openInPlace: false) { completion in
                let progress = Progress(totalUnitCount: 1)
                let handoff = PromisedFileHandoff(completion)
                Task { @MainActor in
                    let url = await model.download(item)
                    progress.completedUnitCount = 1
                    handoff.give(url)
                }
                return progress
            }
        }
        return provider
    }

    /// Files dropped on the list from elsewhere are uploaded into the folder shown; this app's own are left alone.
    private func upload(_ providers: [NSItemProvider]) -> Bool {
        let outside = providers.filter { !$0.hasItemConformingToTypeIdentifier(UTType.hostItem.identifier) }
        guard !outside.isEmpty else { return false }
        Task { @MainActor in model.upload(await HostFiles.stage(outside)) }
        return true
    }
    #endif
}

// MARK: - Pieces

/// The hosts to browse, before one is chosen.
private struct FilesHostPicker: View {
    let connect: ConnectModel
    /// Heads the page with "Choose a place"; false where a navigation bar holds the title.
    var titled = true
    let open: (SavedHost) -> Void
    /// Opens this device's own files (03-FILES.md §2.1).
    let openDevice: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if titled { Text("Choose a place").font(.system(size: 22, weight: .bold)) }
                Text("A host's files open here over SFTP, and this device's beside them: browse them, sort them into "
                     + "folders, and drag them from one to the other.")
                    .font(.system(size: 13.5)).foregroundStyle(SD.sub)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                    Button(action: openDevice) {
                        HStack(spacing: 12) {
                            Image(systemName: DeviceFiles.symbol).font(.system(size: 20)).foregroundStyle(SD.tint)
                                .frame(width: 40, height: 40)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(SD.sel))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(DeviceFiles.name).font(.system(size: 14, weight: .medium)).foregroundStyle(SD.text)
                                Text(deviceLine).font(.system(size: 11.5)).foregroundStyle(SD.sub).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).frame(height: 60)
                        .sdCard()
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("files.device")
                }
                Text("Hosts").font(.system(size: 13, weight: .semibold)).foregroundStyle(SD.sub).padding(.top, 6)
                if connect.book.hosts.isEmpty {
                    Text("Add a host in Hosts first.").font(.system(size: 13.5)).foregroundStyle(SD.faint)
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 10)], spacing: 10) {
                    ForEach(connect.book.hosts) { host in
                        Button { open(host) } label: {
                            HStack(spacing: 12) {
                                HostTile(host: host)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.title).font(.system(size: 14, weight: .medium)).foregroundStyle(SD.text)
                                    Text(ConnectModel.key(connect.destination(host))).font(.system(size: 11.5))
                                        .foregroundStyle(SD.sub).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12).frame(height: 60)
                            .sdCard()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("files.host.\(host.title)")
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
        }
        // Laid out as the other library pages are (Known Hosts, Snippets): from the leading edge, on the page's
        // colour. Without it the column was centred in the window, on the window's colour (Kennt, 2026-10-27).
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SD.bg)
    }

    private var deviceLine: String {
        #if os(macOS)
        "Your Mac's own files"
        #else
        "SpectaShell's folder, and folders you add"
        #endif
    }
}

/// A folder's or a file's icon: README §5's folder colour, or a file's extension on a card.
struct FileIcon: View {
    let item: FileItem
    var size: CGFloat = 22

    /// The card's label: the extension ("PNG"); "EXEC" for a file with none that may be run (an x bit), as a built
    /// program or a script without an extension is — its bytes are not read for a list, so it is not told which.
    private var label: String {
        let ext = (item.name as NSString).pathExtension
        if ext.isEmpty || ext.count > 5 || item.name.hasPrefix(".") && !item.name.dropFirst().contains(".") {
            return item.mode & 0o111 != 0 ? "EXEC" : ""
        }
        return String(ext.prefix(4)).uppercased()
    }

    var body: some View {
        Group {
            if item.folder {
                Image(systemName: item.link ? "folder.badge.questionmark" : "folder.fill")
                    .font(.system(size: size * 0.82))
                    .foregroundStyle(SD.folder)
            } else {
                RoundedRectangle(cornerRadius: size * 0.18, style: .continuous).fill(SD.fileBg)
                    .frame(width: size * 0.8, height: size)
                    .overlay(alignment: .bottom) {
                        Text(verbatim: label)
                            .font(.system(size: size * 0.26, weight: .bold, design: .monospaced))
                            .foregroundStyle(SD.sub).padding(.bottom, size * 0.12)
                    }
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomLeading) {
            if item.link {
                Image(systemName: "arrow.turn.up.right").font(.system(size: size * 0.32, weight: .bold))
                    .foregroundStyle(SD.tint).offset(x: -2, y: 2)
            }
        }
    }
}

/// The status line (README §5): the items shown or what a search found, what the last change did with its Undo or the
/// change running with Stop, and a line per file on its way.
private struct FilesStatusLine: View {
    let model: FilesModel
    let count: Int
    let searching: Bool
    var compact = false

    /// A number of bytes as the Finder writes it ("1.2 GB").
    static func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                if let running = model.running {
                    if let progress = model.progress {
                        ProgressView(value: progress.fraction).frame(width: 90)
                        Text("Copying \u{201C}\(progress.name)\u{201D} — \(FilesStatusLine.bytes(progress.done)) of \(FilesStatusLine.bytes(progress.total))")
                            .foregroundStyle(SD.sub).lineLimit(1).truncationMode(.middle)
                            .accessibilityIdentifier("files.progress")
                    } else {
                        ProgressView().controlSize(.small)
                        Text("\(running.what)…").foregroundStyle(SD.sub)
                    }
                    Button("Stop") { model.stop() }.buttonStyle(.plain).foregroundStyle(SD.tint)
                } else if !model.report.isEmpty {
                    Text(model.report).foregroundStyle(model.reportIsError ? SD.red : SD.sub).lineLimit(2)
                    if !model.reportIsError, let title = model.history.undoTitle, model.canUndo {
                        Button(title) { model.undo() }.buttonStyle(.plain).foregroundStyle(SD.tint)
                            .accessibilityIdentifier("files.undo")
                    }
                } else if searching {
                    searchLine
                } else if !compact {
                    Text(FilesModel.count(count)).foregroundStyle(SD.faint)
                }
                Spacer(minLength: 0)
            }
            if searching && (model.running != nil || !model.report.isEmpty) {
                HStack(spacing: 10) { searchLine }
            }
            ForEach(model.transfers) { transfer in transferLine(transfer) }
        }
        .font(.system(size: 12))
        .padding(.horizontal, compact ? 0 : 16)
        .padding(.vertical, compact ? 0 : 7)
        .background(compact ? Color.clear : SD.status)
        .overlay(alignment: .top) { if !compact { Rectangle().fill(SD.sep).frame(height: 1) } }
    }

    /// A search of subfolders: running with its Stop, or what it found.
    @ViewBuilder private var searchLine: some View {
        if model.searching {
            ProgressView().controlSize(.small)
            Text("Searching… \(FilesModel.count(count)) found in \(model.searchedFolders) folders").foregroundStyle(SD.sub)
            Button("Stop") { model.stopSearch() }.buttonStyle(.plain).foregroundStyle(SD.tint)
        } else {
            Text(model.searchLimited ? "\(FilesModel.count(count)) found; the search stops at 5,000."
                 : "\(FilesModel.count(count)) found in \(model.searchedFolders) folders.")
                .foregroundStyle(SD.faint)
        }
    }

    private func transferLine(_ transfer: FileTransfer) -> some View {
        HStack(spacing: 8) {
            Text(transfer.isUpload ? "↑" : "↓").font(.system(size: 11, weight: .bold, design: .monospaced))
            Text(transfer.name).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            switch transfer.state {
            case .failed(let reason):
                Text(reason).foregroundStyle(SD.red).lineLimit(1)
                Spacer(minLength: 0)
                Button("Dismiss") { model.dismiss(transfer) }.buttonStyle(.plain).foregroundStyle(SD.tint)
            default:
                ProgressView(value: transfer.fraction ?? 0).tint(SD.tint).frame(minWidth: 36)
                Text(transfer.total > 0 ? "\(FilesView.size(transfer.done)) of \(FilesView.size(transfer.total))" : "")
                    .foregroundStyle(SD.sub).monospacedDigit()
                Button("Cancel") { model.cancel(transfer) }.buttonStyle(.plain).foregroundStyle(SD.tint)
            }
        }
    }
}

/// A downloaded file to share (the iPad's and iPhone's Share sheet: Save Image, Save to Files…).
private struct SharedFile: Identifiable {
    let url: URL
    var id: URL { url }
}

#if os(iOS)
private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif
