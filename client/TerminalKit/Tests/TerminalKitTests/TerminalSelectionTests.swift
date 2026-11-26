//
//  @file        TerminalSelectionTests.swift
//  @description Selecting with the pointer (TerminalViewCore): a triple-click takes the whole line a program printed,
//               every row the terminal wrapped it onto, and a line not wrapped alone; a drag held past the top or
//               bottom edge keeps scrolling while it stays there, faster the farther past, the selection reaching the
//               row shown at that edge and never a line outside the history, and stops when the drag comes back in
//               or ends.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-23
//  @lastUpdated 2026-11-23
//

import CoreGraphics
import Foundation
import Testing
@testable import TerminalKit

/// A 20-column view of `rows` rows over a terminal whose history holds `history` lines ("h0", …) and whose screen
/// holds `lines` (a line with `wrapped` continues on the next row).
@MainActor
private func selecting(history: Int = 0, rows: Int = 6, _ lines: [(String, Bool)] = []) throws
    -> (TerminalModel, TerminalViewCore) {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 20
        $0.rows = UInt32(rows)
        $0.historyPrepend = (0..<history).map { i in
            TKTerminalLine.with { $0.runs = [TKTerminalRun.with { $0.text = "h\(i)" }] }
        }
        $0.changedRows = lines.enumerated().map { i, line in
            TKTerminalRow.with {
                $0.index = UInt32(i)
                $0.line = TKTerminalLine.with { $0.runs = [TKTerminalRun.with { $0.text = line.0 }]; $0.wrapped = line.1 }
            }
        }
    })
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    core.setBounds(CGSize(width: 2 * core.inset + 20 * core.renderer.cellWidth,
                          height: 2 * core.inset + CGFloat(rows) * core.renderer.cellHeight))
    core.bind(m)
    return (m, core)
}

/// A point in the middle of the view's row `row`, `column` cells in.
@MainActor
private func point(_ core: TerminalViewCore, row: Int, column: Int = 1) -> CGPoint {
    CGPoint(x: core.inset + (CGFloat(column) + 0.5) * core.renderer.cellWidth,
            y: core.rowY(row) + core.renderer.cellHeight / 2)
}

@MainActor @Test func aTripleClickTakesTheWholeWrappedLine() throws {
    let first = "abcdefghijklmnopqrst", second = "uvwxyz0123456789ABCD"
    let (_, core) = try selecting([("$ echo", false), (first, true), (second, true), ("end", false), ("next", false)])
    // On the wrapped line's middle row: all three rows, no line breaks between them.
    core.beginSelection(at: point(core, row: 2), granularity: .line)
    #expect(core.selectedText() == first + second + "end")
    // On its first and last rows too.
    core.beginSelection(at: point(core, row: 1), granularity: .line)
    #expect(core.selectedText() == first + second + "end")
    core.beginSelection(at: point(core, row: 3), granularity: .line)
    #expect(core.selectedText() == first + second + "end")
    // A line not wrapped is its row alone.
    core.beginSelection(at: point(core, row: 4), granularity: .line)
    #expect(core.selectedText() == "next")
}

@MainActor @Test func aDragHeldPastAnEdgeKeepsScrolling() throws {
    let (m, core) = try selecting(history: 40, [("live 0", false), ("live 1", false)])
    let h = core.renderer.cellHeight
    core.beginSelection(at: point(core, row: 1, column: 3), granularity: .character)
    // Just past the top edge: a line at once, and a line each step while it stays there.
    core.extendSelection(to: CGPoint(x: point(core, row: 0).x, y: core.inset - 2))
    #expect(core.isAutoscrolling && core.scrollOffset == 1)
    core.autoscrollTick()
    core.autoscrollTick()
    #expect(core.scrollOffset == 3)
    // The selection reaches the row shown at the top.
    #expect(core.selectedRange()?.start.line == m.historyBase + core.topLine)
    // Farther past: more lines a step, at most autoscrollMaxLines.
    core.extendSelection(to: CGPoint(x: 10, y: core.inset - 2.5 * h))
    core.autoscrollTick()
    #expect(core.scrollOffset == 6)
    core.extendSelection(to: CGPoint(x: 10, y: core.inset - 100 * h))
    core.autoscrollTick()
    #expect(core.scrollOffset == 6 + TerminalViewCore.autoscrollMaxLines)
    // At the history's first line it stays there, the selection on that line.
    for _ in 0..<10 { core.autoscrollTick() }
    #expect(core.topLine == 0 && core.selectedRange()?.start.line == m.historyBase)
    #expect(core.selectedText()?.hasPrefix("h0") == true)
    // Back inside: the scrolling stops.
    core.extendSelection(to: point(core, row: 2))
    let offset = core.scrollOffset
    #expect(!core.isAutoscrolling)
    core.autoscrollTick()
    #expect(core.scrollOffset == offset)
    // Past the bottom edge, down towards the live screen; the drag ending stops it.
    core.extendSelection(to: CGPoint(x: 10, y: core.bounds.height - core.inset + 2))
    #expect(core.isAutoscrolling && core.scrollOffset == offset - 1)
    core.endDrag()
    #expect(!core.isAutoscrolling)
}
