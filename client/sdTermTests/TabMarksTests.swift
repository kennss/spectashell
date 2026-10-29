//
//  @file        TabMarksTests.swift
//  @description A tab's marks (TabMarks.swift, SiliconDesk's tabMarks): the dot when any pane waits, else the highest
//               progress; the spinner while a program works or is busy with no measure, beside the dot; round 3's dot
//               when there is nothing to say; red, before amber, for a pane that needs the user to act on its link or
//               its end.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-29
//

import Foundation
import Testing
import TerminalKit
@testable import sdTerm

@MainActor
struct TabMarksTests {
    private func pane(_ id: UInt64, state: String = "", progress: UInt32? = nil, indeterminate: Bool = false,
                      unread: Bool = false, kept: Bool = false) -> TerminalHandle {
        let handle = TerminalHandle(id: id)
        handle.attention.status = TKTerminalStatus.with {
            $0.state = state
            if let progress { $0.progress = progress }
            $0.indeterminate = indeterminate
        }
        handle.attention.unread = unread
        if kept {
            handle.keeperID = "0123456789abcdef"
            handle.state = .running
        }
        return handle
    }

    @Test func aWaitingPaneDotsItsTabOverAnyProgress() {
        let marks = TabMarks.of([pane(1, state: "working", progress: 40), pane(2, state: "blocked")])
        #expect(marks.waiting && marks.busy)
        #expect(marks.progressText == nil, "the dot, not the percentage")
    }

    @Test func theHighestProgressShowsWhenNothingWaits() {
        let marks = TabMarks.of([pane(1, progress: 40), pane(2, progress: 75)])
        #expect(!marks.waiting && marks.progressText == "75%")
    }

    @Test func workingOrBusyWithNoMeasureSpins() {
        #expect(TabMarks.of([pane(1, state: "working")]).busy)
        #expect(TabMarks.of([pane(1, indeterminate: true)]).busy)
        #expect(!TabMarks.of([pane(1, state: "done")]).busy)
    }

    @Test func anUnreadNotificationWaitsAndAQuietKeptShellIsJustKept() {
        #expect(TabMarks.of([pane(1, unread: true)]).waiting)
        let quiet = TabMarks.of([pane(1, kept: true)])
        #expect(quiet == TabMarks(waiting: false, progress: nil, busy: false, kept: true))
    }

    /// A pane that could not connect, lost its link for good, has not reached its host for a minute or was ended by a
    /// crash marks its tab red, before the amber its unread notice gives it (a review of 2026-10-29); one taken over by
    /// another device, reconnecting by itself, or ended by an ordinary close does not.
    @Test func aPaneThatNeedsTheUserMarksItsTabRedBeforeAmber() {
        let failed = pane(1, unread: true)
        failed.state = .failed("ssh: handshake failed")
        let marks = TabMarks.of([failed, pane(2, progress: 40)])
        #expect(marks.trouble && marks.waiting && marks.progressText == nil)

        let lost = pane(3)
        lost.state = .lost(takenOver: false, reason: "connection reset")
        #expect(lost.needsUser)
        let takenOver = pane(4)
        takenOver.state = .lost(takenOver: true, reason: "")
        #expect(!takenOver.needsUser)
        let reconnecting = pane(5)
        reconnecting.state = .reconnecting
        #expect(!reconnecting.needsUser)
        reconnecting.stillTrying = true
        #expect(reconnecting.needsUser)
        let crashed = pane(6)
        crashed.state = .exited(code: -1, signal: "SIGSEGV")
        #expect(crashed.needsUser)
        let closed = pane(7)
        closed.state = .exited(code: -1, signal: "SIGHUP")
        #expect(!closed.needsUser && !TabMarks.of([closed, takenOver]).trouble)
    }
}
