//
//  @file        TerminalFitScreenTests.swift
//  @description A terminal view that fits the screen (TerminalViewCore.fitsScreen, Docs/design/07-TEAMS.md §1):
//               watching a shell held at a larger size than the view, it shows the whole screen scaled down, and a
//               point maps to the cell drawn there, the last row's last column included; a screen that fits is drawn at
//               its size; and the view still reports the grid that fits it, for when it takes the keyboard.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-30
//

import CoreGraphics
import Foundation
import Testing
@testable import TerminalKit

/// A model of `columns` × `rows` whose last row ends in "end".
@MainActor
private func screen(columns: Int, rows: Int) throws -> TerminalModel {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = UInt32(columns)
        $0.rows = UInt32(rows)
        $0.changedRows = [TKTerminalRow.with {
            $0.index = UInt32(rows - 1)
            $0.line = TKTerminalLine.with {
                $0.runs = [TKTerminalRun.with { $0.text = String(repeating: " ", count: columns - 3) + "end" }]
            }
        }]
    })
    return m
}

/// A view core 40 × 10 cells large.
@MainActor
private func view() -> TerminalViewCore {
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    core.setBounds(CGSize(width: 2 * core.inset + 40 * core.renderer.cellWidth,
                          height: 2 * core.inset + 10 * core.renderer.cellHeight))
    return core
}

@MainActor @Test func aWatchedScreenLargerThanTheViewIsShownWholeScaledDown() throws {
    let core = view()
    var reported: [(Int, Int)] = []
    core.reportSize = { reported.append(($0, $1)) }
    core.bind(try screen(columns: 160, rows: 40))
    core.fitsScreen = true

    #expect(core.zoom < 0.26 && core.zoom > 0.24, "about a quarter: 40 of 160 columns, 10 of 40 rows")
    #expect(core.shown.columns >= 160 && core.shown.rows >= 40)
    #expect(core.topLine == 0, "the screen's first row at the top")
    // The last row's last cell, where it is drawn, is that cell; the whole screen and its inset are in the view.
    let z = core.zoom, cw = core.renderer.cellWidth, ch = core.renderer.cellHeight
    let last = CGPoint(x: (core.inset + 159.5 * cw) * z, y: (core.inset + 39.5 * ch) * z)
    let cell = try #require(core.screenCell(at: last))
    #expect(cell.column == 159 && cell.row == 39)
    #expect((2 * core.inset + 160 * cw) * z <= core.bounds.width + 0.01)
    #expect((2 * core.inset + 40 * ch) * z <= core.bounds.height + 0.01)
    #expect(reported.last.map { $0 == (40, 10) } == true, "the view's own grid, for when it takes the keyboard")

    // Not fitting, the view shows what fits it, at full size: the screen's bottom rows, its first columns.
    core.fitsScreen = false
    #expect(core.zoom == 1 && core.shown.rows == 10)
    let corner = CGPoint(x: core.inset + 39.5 * cw, y: core.inset + 9.5 * ch)
    #expect(core.screenCell(at: corner).map { $0 == (39, 39) } == true)
}

@MainActor @Test func aWatchedScreenThatFitsIsDrawnAtItsSize() throws {
    let core = view()
    core.bind(try screen(columns: 30, rows: 8))
    core.fitsScreen = true
    #expect(core.zoom == 1)
    let point = CGPoint(x: core.inset + 29.5 * core.renderer.cellWidth, y: core.inset + 7.5 * core.renderer.cellHeight)
    let cell = try #require(core.screenCell(at: point))
    #expect(cell.column == 29 && cell.row == 7)
}
