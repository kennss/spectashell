//
//  @file        TabMarksTests.swift
//  @description A tab's marks (TabMarks.swift, SiliconDesk's tabMarks): the dot when any pane waits, else the highest
//               progress; the spinner while a program works or is busy with no measure, beside the dot; round 3's dot
//               when there is nothing to say.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-24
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
}
