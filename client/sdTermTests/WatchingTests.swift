//
//  @file        WatchingTests.swift
//  @description A pane that watches a shell another client holds (TerminalHandle.watching, Docs/design/07-TEAMS.md §1):
//               opened to watch it watches until its keeper says otherwise, and one that held its shell watches once
//               its keeper says another took the keyboard; its line names who holds it — this device, a device of the
//               same name, one that named none — with Take Keyboard, without dimming the screen; a pane whose shell
//               another device took over offers Watch beside Take Back; a watching pane is saved so, and comes back
//               watching; and a running card kept elsewhere can be watched, an ended one or one open here cannot.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-30
//

import Foundation
import Layout
import SDCoreBridge
import Testing
import TerminalKit
@testable import sdTerm

@MainActor
struct WatchingTests {
    private func present(holding: Bool, holder: (String, String)?) -> TKTerminalPresent {
        TKTerminalPresent.with {
            $0.holding = holding
            if let holder { $0.holder = TKTerminalPeer.with { $0.client = holder.0; $0.clientID = holder.1 } }
        }
    }

    private static let box = SCDestination.with { $0.host = "box"; $0.keeper = true }

    @Test func aPaneWatchesUntilItsKeeperSaysItHoldsTheKeyboard() {
        let joined = TerminalHandle(id: 1, destination: Self.box)
        joined.joined = true
        #expect(joined.watching, "opened to watch, before its keeper says")
        joined.present = present(holding: true, holder: (TerminalSession.deviceName, TerminalSession.deviceID))
        #expect(!joined.watching)

        let held = TerminalHandle(id: 2, destination: Self.box)
        #expect(!held.watching)
        held.present = present(holding: false, holder: ("Studio of Tests", "mac-id"))
        #expect(held.watching && held.holderName == "Studio of Tests")
    }

    @Test func theLineNamesWhoHoldsTheKeyboard() throws {
        let handle = TerminalHandle(id: 1, destination: Self.box)
        handle.state = .running
        #expect(PaneState.of(handle, hostName: "box") == nil, "a shell held here simply runs")

        handle.present = present(holding: false, holder: ("Studio of Tests", "mac-id"))
        let state = try #require(PaneState.of(handle, hostName: "box"))
        // The title short, for an iPhone's width; who holds the keyboard is the detail.
        #expect(state.title == "Watching" && state.detail.hasPrefix("Studio of Tests has the keyboard."))
        #expect(state.actions == [.takeKeyboard] && state.dim == 0)

        handle.present = present(holding: false, holder: (TerminalSession.deviceName, "another-id"))
        #expect(PaneState.of(handle, hostName: "box")?.detail
                .hasPrefix("another \(TerminalSession.deviceName) has the keyboard.") == true)
        handle.present = present(holding: false, holder: ("", ""))
        #expect(PaneState.of(handle, hostName: "box")?.detail.hasPrefix("another device has the keyboard.") == true)
        handle.present = present(holding: false, holder: nil)
        #expect(PaneState.of(handle, hostName: "box")?.detail.hasPrefix("No one has the keyboard.") == true)
    }

    @Test func aShellTakenOverCanBeWatched() {
        let handle = TerminalHandle(id: 1)
        handle.keeperID = "0123456789abcdef"
        handle.state = .lost(takenOver: true, reason: "")
        #expect(PaneState.of(handle, hostName: "This Mac")?.actions == [.takeBack, .watch])
    }

    @Test func aWatchingPaneIsSavedSo() throws {
        let handle = TerminalHandle(id: 1, destination: Self.box)
        handle.keeperID = "0123456789abcdef"
        handle.present = present(holding: false, holder: ("Studio of Tests", "mac-id"))
        #expect(try #require(SavedPane(handle)).watching)
        handle.present = present(holding: true, holder: nil)
        #expect(try !#require(SavedPane(handle)).watching)
    }

    @Test func aCardKeptElsewhereCanBeWatched() {
        let kept = TKKeptTerminal.with { $0.keeperID = "0123456789abcdef"; $0.attached = true; $0.heldBy = "Studio" }
        func shell(_ state: RunningShell.State, handle: TerminalHandle? = nil) -> RunningShell {
            RunningShell(id: kept.keeperID, name: "claude", host: "box", folder: "~", state: state, preview: [],
                         handle: handle, destination: Self.box, kept: handle == nil ? kept : nil, hostBoot: "",
                         look: .kind(.other, .gray))
        }
        #expect(shell(.heldElsewhere("Studio")).canBeWatched)
        #expect(shell(.heldElsewhere("Studio")).toWatch().joins)
        #expect(!shell(.ended(code: 0, signal: "")).canBeWatched)
        #expect(!shell(.running(since: nil), handle: TerminalHandle(id: 3)).canBeWatched)
    }
}
