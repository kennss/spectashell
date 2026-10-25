//
//  @file        TerminalSizeTests.swift
//  @description The size a pane's status line shows (TerminalHandle.size): the screen's, taken after each frame, since
//               the model it comes from is not observed.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//
//  A pane split, or closed beside another, said "84 × 53" while 170 columns wide (2026-10-25): the status line read
//  the model, which SwiftUI does not observe, so it kept the size it was last drawn with.
//

import Testing
import TerminalKit
@testable import sdTerm

@MainActor
struct TerminalSizeTests {
    @Test func aFrameOfAnotherSizeChangesTheSizeShown() throws {
        let handle = TerminalHandle(id: 7)
        try handle.model.apply(TKTerminalFrame.with {
            $0.terminalID = 7
            $0.seq = 1
            $0.startOver = true
            $0.columns = 170
            $0.rows = 53
        })
        handle.noteSize()
        #expect(handle.size == TerminalSize(columns: 170, rows: 53))
        try handle.model.apply(TKTerminalFrame.with {
            $0.terminalID = 7
            $0.seq = 2
            $0.columns = 84
            $0.rows = 51
        })
        handle.noteSize()
        #expect(handle.size == TerminalSize(columns: 84, rows: 51))
    }
}
