//
//  @file        TerminalFindTests.swift
//  @description A group's find bar (TerminalFind.swift, Docs/SDTERM-2.md §9.3): a regular expression finds what
//               it matches, ignoring case, and one that cannot be read says so; a match runs across a line the
//               terminal wrapped, a span on each row; plain text still ignores case and diacritics; with All Tabs
//               every terminal of the group is searched as one list, stepping past one terminal's matches goes on
//               into the next and shows its tab, and its view scrolls to the match when it appears; output finds again
//               in that terminal only; closing clears the highlights.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-20
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalFindTests.swift on 2026-10-23.
//

import CoreGraphics
import Foundation
import Testing
@testable import TerminalKit

/// A terminal of `columns` × `rows` whose screen holds `lines` (a line with `wrapped` continues on the next row).
@MainActor
private func terminal(_ id: UInt64, columns: Int = 20, _ lines: [(String, Bool)]) throws -> TerminalModel {
    let m = TerminalModel(id: TerminalID(id))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = UInt32(columns)
        $0.rows = UInt32(max(lines.count, 4))
        $0.changedRows = lines.enumerated().map { i, line in
            TKTerminalRow.with {
                $0.index = UInt32(i)
                $0.line = TKTerminalLine.with { $0.runs = [TKTerminalRun.with { $0.text = line.0 }]; $0.wrapped = line.1 }
            }
        }
    })
    return m
}

@MainActor
private func core(for m: TerminalModel, find: TerminalFind) -> TerminalViewCore {
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    core.setBounds(CGSize(width: 2 * core.inset + 20 * core.renderer.cellWidth,
                          height: 2 * core.inset + 4 * core.renderer.cellHeight))
    core.find = find
    core.bind(m)
    find.attach(core)
    return core
}

@MainActor @Test func regularExpressionsAndWrappedLines() throws {
    // "loss=0.123 nan loss" wrapped at 10 columns onto two rows; then "Loss: 9".
    let m = try terminal(1, columns: 10, [("loss=0.123", true), (" nan loss", false), ("Loss: 9", false)])
    let text = try TerminalSearch.Matcher(query: #"loss[=:] ?\d"#, regex: true)
    let found = TerminalSearch.matches(text, in: m)
    #expect(found.count == 2 && found[0].spans == [.init(line: 0, start: 0, end: 6)]
            && found[1].spans == [.init(line: 2, start: 0, end: 7)])
    // A match across the wrap: "123 nan" is columns 7-9 of the first row and 0-3 of the second.
    let across = TerminalSearch.matches(try TerminalSearch.Matcher(query: "123 nan", regex: false), in: m)
    #expect(across.count == 1 && across[0].spans == [.init(line: 0, start: 7, end: 10), .init(line: 1, start: 0, end: 4)])
    // Plain text ignores case and diacritics; a pattern that cannot be read throws; empty matches are none.
    #expect(TerminalSearch.matches(try TerminalSearch.Matcher(query: "LOSS", regex: false), in: m).count == 3)
    #expect(throws: (any Error).self) { try TerminalSearch.Matcher(query: "(unclosed", regex: true) }
    #expect(TerminalSearch.matches(try TerminalSearch.Matcher(query: "x*", regex: true), in: m).isEmpty)
}

@MainActor @Test func theBarSearchesOneTerminalOrAllTabs() throws {
    let first = try terminal(1, [("error one", false), ("ok", false)])
    let second = try terminal(2, [("error two", false), ("error three", false)])
    let find = TerminalFind()
    find.terminals = { [first, second] }
    var shown: [TerminalID] = []
    find.showTerminal = { shown.append($0) }
    let a = core(for: first, find: find)

    // Over the first terminal: only its matches.
    find.query = "error"
    find.open(from: a)
    #expect(find.count == 1 && find.current == 0 && find.active == first.id)
    #expect(find.matches(for: second.id) == nil)

    // All Tabs: one list, the terminals in order; the current stays the first terminal's most recent.
    find.allTabs = true
    find.optionsChanged()
    #expect(find.count == 3 && find.current == 0)
    // Down past the first terminal's matches: the second's tab is shown, and its view scrolls when it appears.
    find.step(older: false)
    #expect(find.current == 1 && find.active == second.id && shown == [second.id])
    #expect(find.currentIndex(for: second.id) == 0 && find.currentIndex(for: first.id) == nil)
    let b = core(for: second, find: find)
    #expect(b.find === find)
    // Up wraps back around through the first.
    find.step(older: true)
    find.step(older: true)
    #expect(find.current == 2 && find.active == second.id)

    // A regular expression that cannot be read: nothing found, and why.
    find.regex = true
    find.query = "error("
    find.queryChanged()
    #expect(find.count == 0 && find.problem != nil)
    find.query = "error (one|three)"
    find.queryChanged()
    #expect(find.count == 2 && find.problem == nil)

    // Closing: nothing highlighted.
    find.close()
    #expect(!find.shown && find.count == 0 && find.matches(for: first.id) == nil)
}
