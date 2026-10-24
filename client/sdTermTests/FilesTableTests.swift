//
//  @file        FilesTableTests.swift
//  @description The file manager's table on the Mac (FilesTableMac.swift) and what its collections share
//               (FilesCollection.swift): the view's selection shown and the user's told; the header's sort; a dragged
//               file carrying its host item and a file promise named as the file, its promise answering off the main
//               thread, a folder its host item alone, and a drag carrying the rows pressed; drops going into a folder
//               row or the folder shown, this app's items moved (copied with Option) and the Mac's files uploaded, a
//               folder never into itself; Return, Space, typing a name, Command-Delete and the Edit menu's commands
//               (Undo titled by the change) while the table holds the keyboard; a press on a row reaching the table,
//               not its SwiftUI content; the rows one height and new items shown in the cells the table has; the
//               items' menu for the row pressed; the clipboard's items, paths and files.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-24
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/NativeCollectionTests.swift and
//  DragAndDropTests.swift on 2026-10-24, for sdTerm's table. One at a time, as there: each puts a table in a window
//  of its own and turns the run loop while it waits for AppKit, which other tests turning it at the same moment held up.
//

#if os(macOS)
import AppKit
import SDCoreBridge
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import sdTerm

private func item(_ name: String, folder: Bool = false, in parent: String = "/home/u") -> FileItem {
    FileItem(SCFileEntry.with {
        $0.name = name
        $0.folder = folder
        $0.size = 5
        $0.mode = 0o644
    }, in: parent)
}

/// What the table's actions were asked.
@MainActor private final class Record {
    var opened: [[String]] = []
    var looked: [[String]] = []
    var menus: [[String]] = []
    var droppedItems: [(items: [HostItem], into: String, copy: Bool)] = []
    var droppedFiles: [(names: [String], into: String)] = []
    var edits: [FileEdit] = []
    var downloads: [String] = []
}

/// A table on screen: its view, what its bindings hold, and what its actions were asked.
@MainActor private final class Shown {
    var items: [FileItem]
    var selection: Set<String>
    var sort = FileSort.name
    var ascending = true
    let record = Record()
    let platform: NSWindow
    let hosting: NSHostingView<AnyView>
    private(set) var table: FilesTableView!
    let download: URL

    init(items: [FileItem] = [item("a", folder: true), item("b.png"), item("c", folder: true)],
         selection: Set<String> = []) throws {
        self.items = items
        self.selection = selection
        download = FileManager.default.temporaryDirectory.appendingPathComponent("sdterm-test-\(UUID().uuidString).png")
        try Data("png".utf8).write(to: download)
        platform = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 640, height: 320), styleMask: [.titled],
                            backing: .buffered, defer: false)
        platform.isReleasedWhenClosed = false
        hosting = NSHostingView(rootView: AnyView(EmptyView()))
        platform.contentView = hosting
        render()
        platform.orderFront(nil)  // not key: other tests running meanwhile watch which window is
        settle()
        func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
        table = try #require(views(hosting).compactMap { $0 as? FilesTableView }.first)
    }

    var coordinator: FilesTableCoordinator { table.coordinator! }

    var actions: FilesCollectionActions {
        let record = record, download = download
        return FilesCollectionActions(
            open: { record.opened.append($0.map(\.name)) },
            quickLook: { record.looked.append($0.map(\.name)) },
            menu: { pressed in
                record.menus.append(pressed.map(\.name))
                return pressed.isEmpty ? [.action(title: "New Folder…", symbol: "folder.badge.plus", run: {})]
                    : [.action(title: "Open", symbol: "folder", run: {}), .divider,
                       .action(title: "Move to Trash", symbol: "trash", destructive: true, run: {})]
            },
            dropItems: { record.droppedItems.append(($0, $1, $2)) },
            dropFiles: { record.droppedFiles.append(($0.map(\.name), $1)) },
            download: { item in
                record.downloads.append(item.name)
                return download
            },
            edit: { record.edits.append($0) },
            canEdit: { $0 != .redo },
            editTitle: { $0 == .undo ? "Undo Move" : nil })
    }

    /// The view drawn again from what its bindings hold, as SwiftUI does after a change.
    func render() {
        hosting.rootView = AnyView(FilesTable(
            items: items,
            selection: Binding(get: { self.selection }, set: { self.selection = $0 }),
            sort: Binding(get: { self.sort }, set: { self.sort = $0 }),
            ascending: Binding(get: { self.ascending }, set: { self.ascending = $0 }),
            columns: .folder, host: "box", home: "/home/u", folder: "/home/u", actions: actions))
        settle()
    }

    func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.3)) }

    func key(_ characters: String, code: UInt16, flags: NSEvent.ModifierFlags = []) {
        let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                     windowNumber: platform.windowNumber, context: nil, characters: characters,
                                     charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
        table.keyDown(with: event)
    }

    isolated deinit {
        platform.close()
        try? FileManager.default.removeItem(at: download)
    }
}

/// A drag for the drop tests: its pasteboard and the operations its source offers are all a drop reads.
@MainActor private final class Drag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard: NSPasteboard
    let draggingSourceOperationMask: NSDragOperation
    init(_ pasteboard: NSPasteboard, mask: NSDragOperation = .every) {
        draggingPasteboard = pasteboard
        draggingSourceOperationMask = mask
    }
    var draggingDestinationWindow: NSWindow? { nil }
    var draggingLocation: NSPoint { .zero }
    var draggedImageLocation: NSPoint { .zero }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
                                classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

@MainActor private func privatePasteboard() -> NSPasteboard {
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("ai.calidalab.sdterm.test.\(UUID().uuidString)"))
    pasteboard.clearContents()
    return pasteboard
}

/// A private pasteboard holding host items, as a drag from this app's views carries them.
@MainActor private func hostItems(_ items: [HostItem]) -> NSPasteboard {
    let pasteboard = privatePasteboard()
    pasteboard.writeObjects(items.map { item in
        let entry = NSPasteboardItem()
        entry.setData(item.data, forType: NSPasteboard.PasteboardType(UTType.hostItem.identifier))
        return entry
    })
    return pasteboard
}

@MainActor @Suite(.serialized) struct FilesTableTests {
    @Test func theTableShowsTheViewsSelectionAndTellsTheUsers() throws {
        let shown = try Shown(selection: ["/home/u/b.png"])
        #expect(shown.table.numberOfRows == 3)
        #expect(shown.table.tableColumns.map(\.title) == ["Name", "Permissions", "Size", "Modified"])
        #expect(Array(shown.table.selectedRowIndexes) == [1])
        // The view's selection changes: shown, and not told back.
        shown.selection = ["/home/u/a", "/home/u/c"]
        shown.render()
        #expect(Array(shown.table.selectedRowIndexes) == [0, 2])
        // The user's: told as paths.
        shown.table.selectRowIndexes([2], byExtendingSelection: false)
        shown.settle()
        #expect(shown.selection == ["/home/u/c"])
    }

    @Test func theHeaderShowsTheSortAndSetsTheUsers() throws {
        let shown = try Shown()
        #expect(shown.table.sortDescriptors == [NSSortDescriptor(key: "name", ascending: true)])
        shown.table.sortDescriptors = [NSSortDescriptor(key: "size", ascending: false)]
        shown.settle()
        #expect(shown.sort == .size && !shown.ascending)
        // The permissions do not sort.
        #expect(shown.table.tableColumns[1].sortDescriptorPrototype == nil)
    }

    @Test func aDraggedFileCarriesItsHostItemAndAFileForTheFinder() throws {
        let shown = try Shown()
        let writer = try #require(shown.coordinator.tableView(shown.table, pasteboardWriterForRow: 1) as? FileDragWriter)
        let pasteboard = privatePasteboard()
        pasteboard.writeObjects([writer])
        let data = try #require(pasteboard.data(forType: NSPasteboard.PasteboardType(UTType.hostItem.identifier)))
        #expect(HostItem(data: data) == HostItem(host: "box", path: "/home/u/b.png"))
        #expect(writer.fileType == UTType.png.identifier)
        // A folder is its host item alone: the file manager downloads files.
        let folder = try #require(shown.coordinator.tableView(shown.table, pasteboardWriterForRow: 0) as? NSPasteboardItem)
        let folderData = try #require(folder.data(forType: NSPasteboard.PasteboardType(UTType.hostItem.identifier)))
        #expect(HostItem(data: folderData)?.path == "/home/u/a")
        // What a drop reads back.
        #expect(FilesDrop.read(pasteboard, host: "box").items == [HostItem(host: "box", path: "/home/u/b.png")])
    }

    /// A drop on a web page (WebKit) asks the promise's delegate for its queue and file name on a file coordination
    /// queue, though AppKit declares both main-actor methods: they must not trap off the main thread (SiliconDesk's bug
    /// of 2026-10-19, a PNG dragged onto ComfyUI's page). Called as the system calls them.
    @Test func aDropAsksForThePromisedFileOffTheMainThread() async throws {
        let shown = try Shown()
        let writer = try #require(shown.coordinator.tableView(shown.table, pasteboardWriterForRow: 1) as? FileDragWriter)
        let source = try #require(writer.delegate as? FilePromiseSource)
        let delegate = source
        nonisolated(unsafe) let provider = writer
        let answers: (queue: String?, name: String?) = await withCheckedContinuation { done in
            DispatchQueue.global().async {
                let queue = delegate.perform(NSSelectorFromString("operationQueueForFilePromiseProvider:"),
                                             with: provider)?.takeUnretainedValue() as? OperationQueue
                let name = delegate.perform(NSSelectorFromString("filePromiseProvider:fileNameForType:"),
                                            with: provider, with: "public.png")?.takeUnretainedValue() as? String
                done.resume(returning: (queue?.name, name))
            }
        }
        #expect(answers.queue == "ai.calidalab.sdterm.drag-fetch" && answers.name == "b.png")
    }

    @Test func aPromisedFileIsDownloadedWhereTheDropAsks() async throws {
        let shown = try Shown()
        let writer = try #require(shown.coordinator.tableView(shown.table, pasteboardWriterForRow: 1) as? FileDragWriter)
        let source = try #require(writer.delegate as? FilePromiseSource)
        let target = FileManager.default.temporaryDirectory.appendingPathComponent("sdterm-promise-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: target) }
        let error: (any Error)? = await withCheckedContinuation { done in
            source.filePromiseProvider(writer, writePromiseTo: target) { done.resume(returning: $0) }
        }
        #expect(error == nil)
        #expect(shown.record.downloads == ["b.png"])
        #expect(try String(contentsOf: target, encoding: .utf8) == "png")
    }

    @Test func aDragCarriesTheRowsPressed() {
        // A press on a row outside the selection: that row alone; on a selected row: the whole selection.
        #expect(FilesTableView.draggedRows(pressed: 9, selected: [2, 3]) == [9])
        #expect(FilesTableView.draggedRows(pressed: 3, selected: [2, 3, 7]) == [2, 3, 7])
        #expect(FilesTableView.draggedRows(pressed: 0, selected: []) == [0])
    }

    @Test func aDraggedRowIsPicturedAtItsPlace() throws {
        let shown = try Shown()
        let item = try #require(shown.coordinator.draggingItem(row: 2))
        #expect(item.draggingFrame == shown.table.rect(ofRow: 2))
        #expect(item.item is NSPasteboardItem)  // a folder
    }

    @Test func dropsGoIntoAFolderRowOrIntoTheFolderShown() throws {
        let shown = try Shown()
        let png = Drag(hostItems([HostItem(host: "box", path: "/elsewhere/x.png")]))
        // Over a folder row: taken, moved.
        #expect(shown.coordinator.tableView(shown.table, validateDrop: png, proposedRow: 0, proposedDropOperation: .on) == .move)
        // Over a file row, or between rows: taken too, for the folder shown.
        #expect(shown.coordinator.tableView(shown.table, validateDrop: png, proposedRow: 1, proposedDropOperation: .on) == .move)
        #expect(shown.coordinator.tableView(shown.table, validateDrop: png, proposedRow: 2, proposedDropOperation: .above) == .move)
        #expect(shown.coordinator.tableView(shown.table, acceptDrop: png, row: 0, dropOperation: .on))
        #expect(shown.coordinator.tableView(shown.table, acceptDrop: png, row: -1, dropOperation: .on))
        #expect(shown.coordinator.tableView(shown.table, acceptDrop: png, row: 1, dropOperation: .on))
        #expect(shown.record.droppedItems.map(\.into) == ["/home/u/a", "/home/u", "/home/u"])
        #expect(shown.record.droppedItems.allSatisfy { $0.items.map(\.path) == ["/elsewhere/x.png"] && !$0.copy })
        // With Option the drag offers a copy only: a copy.
        let copying = Drag(hostItems([HostItem(host: "box", path: "/elsewhere/x.png")]), mask: .copy)
        #expect(shown.coordinator.tableView(shown.table, validateDrop: copying, proposedRow: 0, proposedDropOperation: .on) == .copy)
        #expect(shown.coordinator.tableView(shown.table, acceptDrop: copying, row: 0, dropOperation: .on))
        #expect(shown.record.droppedItems.last?.copy == true)
    }

    @Test func aFolderNeverGoesIntoItselfAndAnotherHostsItemIsNoMove() throws {
        let shown = try Shown()
        // A folder dragged over its own row goes into the folder shown, not into itself.
        let own = Drag(hostItems([HostItem(host: "box", path: "/home/u/a")]))
        #expect(shown.coordinator.tableView(shown.table, acceptDrop: own, row: 0, dropOperation: .on))
        #expect(shown.record.droppedItems.last?.into == "/home/u")
        // A folder of another host brings nothing this host can take (it has no file to upload).
        let other = Drag(hostItems([HostItem(host: "nas", path: "/volume1/docs")]))
        #expect(shown.coordinator.tableView(shown.table, validateDrop: other, proposedRow: 0, proposedDropOperation: .on) == [])
    }

    @Test func theMacsFilesDroppedAreUploadedIntoTheFolder() throws {
        let shown = try Shown()
        let pasteboard = privatePasteboard()
        pasteboard.writeObjects([shown.download as NSURL])
        let files = Drag(pasteboard)
        #expect(shown.coordinator.tableView(shown.table, validateDrop: files, proposedRow: 2, proposedDropOperation: .on) == .copy)
        #expect(shown.coordinator.tableView(shown.table, acceptDrop: files, row: 2, dropOperation: .on))
        #expect(shown.record.droppedFiles.count == 1)
        #expect(shown.record.droppedFiles.first?.names == [shown.download.lastPathComponent])
        #expect(shown.record.droppedFiles.first?.into == "/home/u/c")
    }

    @Test func returnSpaceTypingAndTheEditingKeysReachTheActions() throws {
        let shown = try Shown(selection: ["/home/u/b.png"])
        #expect(shown.platform.makeFirstResponder(shown.table))
        shown.settle()
        shown.key("\r", code: 36)
        #expect(shown.record.opened == [["b.png"]])
        shown.key(" ", code: 49)
        #expect(shown.record.looked == [["b.png"]])
        // A name typed selects (and Space continues it, rather than Quick Look).
        shown.key("c", code: 8)
        shown.settle()
        #expect(shown.selection == ["/home/u/c"])
        shown.key("\u{7f}", code: 51, flags: .command)
        #expect(shown.record.edits == [.trash])
        // The Edit menu's commands, while the table holds the keyboard; Undo titled by the change it undoes.
        shown.table.copy(nil)
        shown.table.paste(nil)
        shown.table.undo(nil)
        #expect(shown.record.edits == [.trash, .copy, .paste, .undo])
        let undo = NSMenuItem(title: "Undo", action: #selector(FilesTableView.undo(_:)), keyEquivalent: "z")
        #expect(shown.table.validateUserInterfaceItem(undo) && undo.title == "Undo Move")
        let redo = NSMenuItem(title: "Redo", action: #selector(FilesTableView.redo(_:)), keyEquivalent: "Z")
        #expect(!shown.table.validateUserInterfaceItem(redo) && redo.title == "Redo")
        // A command the actions refuse is not done.
        shown.table.redo(nil)
        #expect(shown.record.edits.last == .undo)
    }

    @Test func aPressOnARowReachesTheTableNotItsContent() throws {
        // Rows' SwiftUI content takes no clicks: the table view selects, drags and opens.
        let shown = try Shown()
        let root = try #require(shown.platform.contentView)
        let row = shown.table.rect(ofRow: 1)
        let point = root.convert(CGPoint(x: row.minX + 20, y: row.midY), from: shown.table)
        let hit = try #require(root.hitTest(point))
        #expect(hit === shown.table || hit.isDescendant(of: shown.table))
        #expect(!String(describing: type(of: hit)).contains("HostingView"), "a press goes to \(type(of: hit))")
    }

    @Test func theRowsAreOneHeightAndNewItemsGoIntoTheCellsItHas() throws {
        let shown = try Shown()
        #expect(!shown.table.usesAutomaticRowHeights && shown.table.rowHeight == 44)
        let first = try #require(shown.table.view(atColumn: 0, row: 0, makeIfNecessary: false) as? FilesCellView)
        #expect(first.shownPath == "/home/u/a")
        // As many new items: the same cells show them.
        shown.items = [item("x"), item("y"), item("z")]
        shown.render()
        #expect(shown.table.view(atColumn: 0, row: 0, makeIfNecessary: false) === first && first.shownPath == "/home/u/x")
        // One more: added at the end, the others' cells kept.
        shown.items.append(item("w"))
        shown.render()
        #expect(shown.table.numberOfRows == 4)
        #expect(shown.table.view(atColumn: 0, row: 0, makeIfNecessary: false) === first)
        let last = shown.table.view(atColumn: 0, row: 3, makeIfNecessary: false) as? FilesCellView
        #expect(last?.shownPath == "/home/u/w")
        // One fewer.
        shown.items.removeFirst(2)
        shown.render()
        #expect(shown.table.numberOfRows == 2 && first.shownPath == "/home/u/z")
    }

    @Test func theMenuIsForTheRowPressedOrTheFolder() throws {
        let shown = try Shown(selection: ["/home/u/a"])
        // A row outside the selection: it alone is selected and the menu is for it.
        let menu = try #require(shown.coordinator.menu(row: 1))
        #expect(menu.items.map(\.title) == ["Open", "", "Move to Trash"] && menu.items[1].isSeparatorItem)
        #expect(shown.record.menus == [["b.png"]] && shown.selection == ["/home/u/b.png"])
        // Between or below the rows: the folder's, nothing selected.
        let folder = try #require(shown.coordinator.menu(row: -1))
        #expect(folder.items.map(\.title) == ["New Folder…"])
        #expect(shown.record.menus.last == [] && shown.selection.isEmpty)
    }
}

@MainActor @Suite(.serialized) struct FilesClipboardTests {
    @Test func copiedItemsGoOnTheClipboardAsFilesItemsAndPaths() async throws {
        let pasteboard = privatePasteboard()
        let previous = FilesClipboard.pasteboard
        FilesClipboard.pasteboard = pasteboard
        defer {
            FilesClipboard.pasteboard = previous
            pasteboard.releaseGlobally()
        }
        let downloaded = FileManager.default.temporaryDirectory.appendingPathComponent("sdterm-clip-\(UUID().uuidString).png")
        try Data("png".utf8).write(to: downloaded)
        defer { try? FileManager.default.removeItem(at: downloaded) }
        var asked: [String] = []
        FilesClipboard.write([item("a.png"), item("docs", folder: true)], host: "box") { item in
            asked.append(item.name)
            return downloaded
        }
        let entries = try #require(pasteboard.pasteboardItems)
        // One item per file, each with its host item and this app's marker; the file only for a file; the paths once.
        #expect(entries.count == 2)
        #expect(entries[0].types.contains(.fileURL) && !entries[1].types.contains(.fileURL))
        #expect(entries.allSatisfy { $0.types.contains(NSPasteboard.PasteboardType(FilesClipboard.ownType)) })
        #expect(pasteboard.string(forType: .string) == "/home/u/a.png\n/home/u/docs")
        // Read back: this app's items, the paths, and no files to upload (they are this app's own).
        #expect(FilesClipboard.hostItems() == [HostItem(host: "box", path: "/home/u/a.png"),
                                               HostItem(host: "box", path: "/home/u/docs")])
        #expect(FilesClipboard.paths() == ["/home/u/a.png", "/home/u/docs"])
        #expect(!FilesClipboard.hasFiles)
        #expect(asked.isEmpty)
        // Pasted where files go: downloaded then, and given. Asked as the Finder's paste reaches the app, through the
        // run loop and outside any task, so the run loop the provider waits in can run the download.
        let entry = entries[0]
        nonisolated(unsafe) let unsafeEntry = entry
        let url: String? = await withCheckedContinuation { done in
            RunLoop.main.perform(inModes: [.default]) { done.resume(returning: unsafeEntry.string(forType: .fileURL)) }
        }
        #expect(asked == ["a.png"] && url == downloaded.absoluteString)
        // Asked again: the same file, not downloaded twice.
        let again: String? = await withCheckedContinuation { done in
            RunLoop.main.perform(inModes: [.default]) { done.resume(returning: unsafeEntry.string(forType: .fileURL)) }
        }
        #expect(asked == ["a.png"] && again == downloaded.absoluteString)
    }

    @Test func filesCopiedElsewherePasteAsFilesAndTextAsPaths() async throws {
        let pasteboard = privatePasteboard()
        let previous = FilesClipboard.pasteboard
        FilesClipboard.pasteboard = pasteboard
        defer {
            FilesClipboard.pasteboard = previous
            pasteboard.releaseGlobally()
        }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("sdterm-finder-\(UUID().uuidString).txt")
        try Data("notes".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        pasteboard.writeObjects([file as NSURL])
        #expect(FilesClipboard.hasFiles && FilesClipboard.hostItems().isEmpty)
        let staged = await FilesClipboard.files()
        #expect(staged.map(\.url) == [file] && staged.allSatisfy { !$0.isCopy })
        // Text copied in a terminal: its absolute paths.
        pasteboard.clearContents()
        pasteboard.setString("/home/u/out/a.png\nnot a path\n  /tmp/b \n", forType: .string)
        #expect(FilesClipboard.paths() == ["/home/u/out/a.png", "/tmp/b"])
        #expect(!FilesClipboard.hasFiles)
    }
}

@MainActor struct FilesCollectionTests {
    @Test func aNameTypedSelectsAsTheFinderDoes() {
        let items = [item("beta"), item("Alpha"), item("delta"), item("gamma 2")]
        #expect(TypeSelectRun.match("al", in: items)?.name == "Alpha")
        #expect(TypeSelectRun.match("c", in: items)?.name == "delta")  // the first after it
        #expect(TypeSelectRun.match("z", in: items)?.name == "gamma 2")  // none after it: the last
        #expect(TypeSelectRun.match("gamma 2", in: items)?.name == "gamma 2")
    }

    @Test func aSpaceContinuesANameBeingTypedAndStartsNone() {
        var run = TypeSelectRun()
        let now = Date()
        #expect(run.type(" ", at: now) == nil)
        #expect(run.type("m", at: now) == "m")
        #expect(run.isTyping(at: now))
        #expect(run.type("y", at: now) == "my")
        #expect(run.type(" ", at: now) == "my ")
        #expect(run.type("f", at: now) == "my f")
        // After a pause a new run starts, and only with a letter or digit.
        let later = now.addingTimeInterval(2)
        #expect(!run.isTyping(at: later))
        #expect(run.type(".", at: later) == nil)
        #expect(run.type("x", at: later) == "x")
    }

    @Test func aHostItemKeepsTheHostsSpellingOfANameAsItIs() throws {
        // Hangul in NFC, as Linux keeps it: unchanged through the pasteboard's bytes (SiliconDesk's NFD bug).
        let path = "/home/u/클라우드 서버_점검.md"
        let read = try #require(HostItem(data: HostItem(host: "box", path: path).data))
        #expect(read.path.unicodeScalars.elementsEqual(path.unicodeScalars))
    }

    @Test func aDraggedFileOffersItsFileBeforeItsHostItem() {
        // SiliconDesk found the Finder writing the first type's data as the file: the host item must come after it.
        let picture = FilesDrag.provider(for: item("dusk.jpg"), host: "box") { _ in nil }
        #expect(picture.registeredTypeIdentifiers.first == UTType.jpeg.identifier)
        #expect(picture.registeredTypeIdentifiers.contains(UTType.hostItem.identifier))
        let folder = FilesDrag.provider(for: item("docs", folder: true), host: "box") { _ in nil }
        #expect(folder.registeredTypeIdentifiers == [UTType.hostItem.identifier])
    }

    @Test func theColumnsAndThePathsFromTheHome() {
        #expect(FilesColumns.trash.columns.map(\.title) == ["Name", "Original Location", "Date Deleted", "Size"])
        #expect(FilesColumns.search.columns.map(\.sort) == [.name, .location, .size, .modified])
        #expect(FilesColumns.shown("/home/u/ComfyUI/output", home: "/home/u") == "~/ComfyUI/output")
        #expect(FilesColumns.shown("/home/u", home: "/home/u") == "~")
        #expect(FilesColumns.shown("/home/user2/x", home: "/home/u") == "/home/user2/x")
    }

    @Test func menuEntriesBecomeAppKitsMenu() {
        var ran = 0
        let menu = NSMenu(files: [.divider, .action(title: "Open", symbol: "folder", run: { ran += 1 }), .divider,
                                  .submenu(title: "Sort By", symbol: "arrow.up.arrow.down",
                                           entries: [.action(title: "Name", symbol: "textformat", enabled: false, run: {})]),
                                  .divider])
        // No separator first or last, none twice.
        #expect(menu.items.map(\.title) == ["Open", "", "Sort By"])
        #expect(menu.items[2].submenu?.items.first?.isEnabled == false)
        let open = menu.items[0]
        _ = (open.target as? FileMenuAction).map { $0.fire() }
        #expect(ran == 1)
    }
}
#endif
