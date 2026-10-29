//
//  @file        FilesPlacesTests.swift
//  @description Two places in the file manager (Docs/design/03-FILES.md §2.1): a change on the place shown runs there;
//               items of another place copied here run on that place with this one as FileOp.to, and their undo is this
//               place's, so it takes the copies to this place's Trash and never touches the originals; this device's
//               items are taken by any pane, another app's or an unknown place's come as files; a drop moves only items
//               of the host shown; and a narrow pane's table keeps the name readable, its other columns giving way.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//

import Foundation
import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct FilesPlacesTests {
    private let box = SCDestination.with { $0.host = "box" }

    @Test func aChangeHereRunsHereAndACopyFromElsewhereIsUndoneHere() throws {
        let here = FilesModel.places(shown: box, from: nil)
        #expect(here.on == box && here.to == nil && here.history == box)

        let device = DeviceFiles.destination
        let copied = FilesModel.places(shown: box, from: device)
        #expect(copied.on == device && copied.to == box && copied.history == box)
        // What the copy made is undone where it was made: to box's Trash.
        var step = try #require(FileStep(title: "Copy", kind: .place, destination: copied.history, changes: [
            SCFileChange.with {
                $0.from = "/Users/me/render.png"
                $0.to = "/home/me/in/render.png"
            },
        ]))
        let undo = try #require(step.nextUndo())
        #expect(step.destination == box && undo.kind == .trash && undo.paths == ["/home/me/in/render.png"])
        step.apply(undo, undoing: true, changes: [], failed: false)
    }

    @Test func thisDevicesItemsAreTakenByAnyPaneAndOnlyTheHostsOwnMove() {
        #expect(ConnectModel.key(DeviceFiles.destination) == ConnectModel.thisDeviceKey)
        let mine = HostItem(host: "box", path: "/home/me/a.png")
        let device = HostItem(host: ConnectModel.thisDeviceKey, path: "/Users/me/b.png")
        let unknown = HostItem(host: "never-opened", path: "/x")
        #expect(FilesDrag.takes(mine, on: "box") && FilesDrag.takes(device, on: "box"))
        #expect(!FilesDrag.takes(unknown, on: "box"), "an item of a place no pane opened comes as its file")
        #expect(FilesDrag.moves([mine], on: "box"))
        #expect(!FilesDrag.moves([device], on: "box") && !FilesDrag.moves([mine, device], on: "box") && !FilesDrag.moves([], on: "box"),
                "another place's items are copied")
    }

    @Test func aNarrowTableKeepsTheNameAndDropsTheLeastReadColumnsFirst() {
        let wide = FilesColumns.folder.columns(fitting: 900, gap: 14)
        #expect(wide.map(\.kind) == [.name, .permissions, .size, .modified])
        // Half an iPad: permissions go first, then the size.
        let half = FilesColumns.folder.columns(fitting: 430, gap: 14)
        #expect(half.map(\.kind) == [.name, .modified])
        #expect(FilesColumns.folder.columns(fitting: 200, gap: 14).map(\.kind) == [.name])
        // A search keeps where an item is longest.
        #expect(FilesColumns.search.columns(fitting: 430, gap: 14).map(\.kind) == [.name, .location])
    }
}
