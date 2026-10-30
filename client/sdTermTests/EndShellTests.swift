//
//  @file        EndShellTests.swift
//  @description Close and End Shell (Docs/design/05-WINDOWS.md §1): Close ends a shell this device started — one with
//               no keeper, one whose keeper is still being started, one whose keeper says this device started it —
//               and leaves to its keeper a shell another device started, or whose keeper does not say (started before
//               2026-10-30); End Shell is offered for those alone, in the pane in use and a desk's menu, never for a
//               shell watched or ended.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  Kennt, 2026-10-30: closing on the iPad the desk of the Mac's shells it had opened ended them on the Mac. The shells
//  are never opened here (PaneMovesTests): what is tested is what Close would do and what the menus offer.
//

import Foundation
import Hosts
import Layout
import SDCoreBridge
import TerminalKit
import Testing
@testable import sdTerm

@MainActor
@Suite(.serialized)
struct EndShellTests {
    /// What a window needs of the app, with nothing started.
    private final class Services: WindowServices {
        let session = TerminalSession()
        let connect: ConnectModel
        let pages: WebPages
        private let store: URL

        init() {
            store = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
            connect = ConnectModel(store: HostBookStore(url: store))
            pages = WebPages(forwards: ForwardsModel(session: session, connect: connect), connect: connect) { _ in
                .nonPersistent()
            }
        }

        deinit { try? FileManager.default.removeItem(at: store) }

        func paneSeen(_ handle: TerminalHandle) {}
        func changed() {}
        func openWindow(_ id: String) -> WindowModel? { nil }
    }

    private static let box = SCDestination.with { $0.host = "box.example.com"; $0.user = "sam"; $0.keeper = true }

    /// A shell on `box` in keeper `keeper`, started by the device of id `startedBy`.
    private func shell(_ id: UInt64, keeper: String = "k1", startedBy: String = "") -> TerminalHandle {
        let handle = TerminalHandle(id: id, destination: Self.box)
        handle.keeperID = keeper
        handle.keeperStartedByID = startedBy
        return handle
    }

    @Test func closeEndsOnlyAShellThisDeviceStarted() {
        #expect(shell(1, keeper: "").startedHere, "no keeper, or one this device is starting")
        #expect(shell(2, startedBy: TerminalSession.deviceID).startedHere)
        #expect(!shell(3, startedBy: "another-device").startedHere)
        #expect(!shell(4, startedBy: "").startedHere, "a keeper that does not say is left running")
    }

    @Test func endShellIsOfferedWhereCloseWouldLeaveTheShell() {
        #expect(WindowModel.offersEnd(shell(1, startedBy: "another-device")))
        #expect(!WindowModel.offersEnd(shell(2, startedBy: TerminalSession.deviceID)), "Close ends it already")
        let watched = shell(3, startedBy: "another-device")
        watched.joined = true
        #expect(!WindowModel.offersEnd(watched), "a watcher's hangup only leaves")
        let ended = shell(4, startedBy: "another-device")
        ended.state = .exited(code: 0, signal: "")
        #expect(!WindowModel.offersEnd(ended), "nothing to end")
        #expect(!WindowModel.offersEnd(nil))
    }

    @Test func thePaneInUseAndItsDeskOfferEndShell() {
        let services = Services()
        let window = WindowModel(id: "w", services: services)
        let mine = shell(1, keeper: "k1", startedBy: TerminalSession.deviceID)
        let theirs = shell(2, keeper: "k2", startedBy: "another-device")
        let tab = WindowTab(tree: .split(axis: .horizontal, children: [.leaf(.terminal(1)), .leaf(.terminal(2))],
                                         fractions: [0.5, 0.5]),
                            focus: .terminal(1), handles: [1: mine, 2: theirs])
        window.add(tab)
        #expect(window.shellToEndInUse == nil, "the pane in use is this device's")
        tab.tab.requestFocus(.terminal(2))
        #expect(window.shellToEndInUse === theirs)
        #expect(window.offersEnd(tab))

        let own = WindowTab(tree: .leaf(.terminal(3)), focus: .terminal(3),
                            handles: [3: shell(3, keeper: "k3", startedBy: TerminalSession.deviceID)])
        window.add(own)
        #expect(!window.offersEnd(own))
    }
}
