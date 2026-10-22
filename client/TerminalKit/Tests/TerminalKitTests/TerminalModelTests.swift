//
//  @file        TerminalModelTests.swift
//  @description TerminalModel applies frames as SiliconDesk's PROTOCOL.md §7.3 says: start over, scrolling with appended
//               history, older history prepended, history cleared, resizes, sequence checks, styles; and extracts
//               text across wrapped lines and wide characters; reads the commands shell integration marked.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/SiliconDeskClientTests/TerminalModelTests.swift on 2026-10-23.
//

import Testing
@testable import TerminalKit

private func line(_ text: String, wrapped: Bool = false, style: UInt32 = 0, wide: Bool = false) -> TKTerminalLine {
    TKTerminalLine.with {
        $0.wrapped = wrapped
        if !text.isEmpty {
            $0.runs = [TKTerminalRun.with { $0.text = text; $0.style = style; $0.wide = wide }]
        }
    }
}

private func frame(_ seq: UInt64, columns: UInt32 = 10, rows: UInt32 = 3,
                   _ build: (inout TKTerminalFrame) -> Void = { _ in }) -> TKTerminalFrame {
    TKTerminalFrame.with {
        $0.terminalID = 1
        $0.seq = seq
        $0.columns = columns
        $0.rows = rows
        build(&$0)
    }
}

@MainActor private func rows(_ m: TerminalModel) -> [String] { m.screen.map { $0.text() } }
@MainActor private func history(_ m: TerminalModel) -> [String] { m.history.map { $0.text() } }

@MainActor @Test func startOverScrollAndHistory() throws {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(frame(1) {
        $0.startOver = true
        $0.historyLimit = 5
        $0.historyPrepend = [line("h3"), line("h4")]
        $0.changedRows = [0, 1, 2].map { i in TKTerminalRow.with { $0.index = UInt32(i); $0.line = line("r\(i)") } }
    })
    #expect(rows(m) == ["r0", "r1", "r2"] && history(m) == ["h3", "h4"])
    #expect(m.historyBase == -2)

    // Two lines scroll off: the screen shifts, history gets them, one new row arrives.
    try m.apply(frame(2) {
        $0.scrolled = 2
        $0.historyAppend = [line("r0"), line("r1")]
        $0.changedRows = [TKTerminalRow.with { $0.index = 1; $0.line = line("new") }]
    })
    #expect(rows(m) == ["r2", "new", ""] && history(m) == ["h3", "h4", "r0", "r1"])

    // Older history goes on top; the limit trims the oldest.
    try m.apply(frame(3) { $0.historyPrepend = [line("h1"), line("h2")] })
    #expect(history(m) == ["h2", "h3", "h4", "r0", "r1"])
    let firstAbsolute = m.historyBase
    try m.apply(frame(4) {
        $0.scrolled = 1
        $0.historyAppend = [line("r2")]
    })
    #expect(history(m) == ["h3", "h4", "r0", "r1", "r2"] && m.historyBase == firstAbsolute + 1)

    try m.apply(frame(5) { $0.historyCleared = true })
    #expect(m.history.isEmpty)

    // A gap in sequence numbers is an error.
    #expect(throws: TerminalFrameError.self) { try m.apply(frame(7)) }
}

@MainActor @Test func resizeReplacesTheScreen() throws {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(frame(1) { $0.startOver = true })
    try m.apply(frame(2, columns: 4, rows: 2) {
        $0.changedRows = [TKTerminalRow.with { $0.index = 0; $0.line = line("ab") },
                          TKTerminalRow.with { $0.index = 1; $0.line = line("cd") }]
        $0.cursor = TKTerminalCursor.with { $0.column = 9; $0.row = 9 }
    })
    #expect(m.columns == 4 && m.rows == 2 && rows(m) == ["ab", "cd"])
    #expect(m.cursor.column == 3 && m.cursor.row == 1) // clamped
}

@MainActor @Test func stylesAreInternedAcrossFrames() throws {
    let m = TerminalModel(id: TerminalID(1))
    let red = TKTerminalStyle.with { $0.foreground = TKTerminalColor.with { $0.index = 1 }; $0.flags = 1 }
    try m.apply(frame(1) {
        $0.startOver = true
        $0.styles = [red]
        $0.changedRows = [TKTerminalRow.with { $0.index = 0; $0.line = line("x", style: 1) }]
    })
    try m.apply(frame(2) {
        $0.styles = [TKTerminalStyle(), red] // different frame-local numbering
        $0.changedRows = [TKTerminalRow.with { $0.index = 1; $0.line = line("y", style: 2) }]
    })
    let a = m.screen[0].runs[0].style, b = m.screen[1].runs[0].style
    #expect(a == b && a != 0)
    #expect(m.styles[a].foreground == .index(1) && m.styles[a].flags.contains(.bold))
}

@Test func textHandlesWideCellsClustersAndWrapping() {
    var l = TerminalLine()
    l.runs = [TerminalRun(text: "ab", style: 0, wide: false, cluster: false, column: 0, cells: 2),
              TerminalRun(text: "한글", style: 0, wide: true, cluster: false, column: 2, cells: 2),
              TerminalRun(text: "e\u{301}", style: 0, wide: false, cluster: true, column: 6, cells: 1),
              TerminalRun(text: "z  ", style: 0, wide: false, cluster: false, column: 7, cells: 3)]
    #expect(l.text() == "ab한글e\u{301}z")
    #expect(l.text(from: 3, to: 6) == "글") // 한 starts at column 2, outside the range
    #expect(l.text(from: 4, to: 6) == "글")
    #expect(l.cell(at: 5).text == "글" && l.cell(at: 5).column == 4 && l.cell(at: 5).width == 2)
    #expect(l.cell(at: 6).text == "e\u{301}" && l.usedColumns == 10)
}

@MainActor @Test func copyJoinsWrappedLines() throws {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(frame(1) {
        $0.startOver = true
        $0.changedRows = [TKTerminalRow.with { $0.index = 0; $0.line = line("abcdefghij", wrapped: true) },
                          TKTerminalRow.with { $0.index = 1; $0.line = line("klm") },
                          TKTerminalRow.with { $0.index = 2; $0.line = line("next") }]
    })
    #expect(m.text(from: (0, 2), to: (2, 2)) == "cdefghijklm\nne")
}

/// Lines as a bash with shell integration leaves them: `ls` with output, `false` without (it starts and ends on the next
/// prompt's line), `make` failing, and the current prompt (TerminalCommands.swift).
func markedLines() -> [TKTerminalLine] {
    func marked(_ text: String, _ build: (inout TKTerminalMark) -> Void) -> TKTerminalLine {
        var l = TKTerminalLine.with { if !text.isEmpty { $0.runs = [TKTerminalRun.with { $0.text = text }] } }
        build(&l.mark)
        return l
    }
    func end(_ code: Int32, ms: UInt64) -> TKTerminalCommandEnd {
        TKTerminalCommandEnd.with { $0.exitCode = code; $0.durationMs = ms }
    }
    return [
        marked("$ ls") { $0.prompt = true },
        marked("a") { $0.output = true; $0.command = "ls" },
        marked("b") { _ in },
        marked("$ false") { $0.end = end(0, ms: 40); $0.prompt = true },
        marked("$ make") { $0.output = true; $0.command = "false"; $0.end = end(1, ms: 5); $0.prompt = true },
        marked("building") { $0.output = true; $0.command = "make" },
        marked("error") { _ in },
        marked("$ ") { $0.end = end(2, ms: 25_000); $0.prompt = true },
    ].map { l in var l = l; if l.mark == TKTerminalMark() { l.clearMark() }; return l }
}

@MainActor @Test func commandsAreReadFromTheMarks() throws {
    let m = TerminalModel(id: TerminalID(1))
    let lines = markedLines()
    try m.apply(frame(1, columns: 20, rows: 4) {
        $0.startOver = true
        $0.historyPrepend = Array(lines[0..<4])
        $0.changedRows = (0..<4).map { i in TKTerminalRow.with { $0.index = UInt32(i); $0.line = lines[4 + i] } }
    })
    let commands = m.commands()
    #expect(commands.map(\.command) == ["ls", "false", "make", ""])
    #expect(commands.map(\.prompt) == [0, 3, 4, 7])
    #expect(commands[0].outputStart == TerminalPosition(line: 1, column: 0)
        && commands[0].outputEnd == TerminalPosition(line: 3, column: 0) && commands[0].end?.exitCode == 0)
    #expect(m.outputText(of: commands[0]) == "a\nb")
    #expect(m.outputText(of: commands[1]) == nil && commands[1].end?.exitCode == 1)
    #expect(m.outputText(of: commands[2]) == "building\nerror" && commands[2].end?.duration == 25)
    #expect(commands[3].outputStart == nil && m.promptLines == [0, 3, 4, 7])
    // The command of a line: from its prompt to the next one's.
    #expect(m.command(atLine: 2)?.command == "ls" && m.command(atLine: 3)?.command == "false")
    #expect(m.command(atLine: 6)?.command == "make" && m.lastCommandWithOutput?.command == "make")

    // `top` typed at the last prompt runs: the screen scrolls a line. A command still running ends, for now, with the
    // lines held.
    var typed = lines[7]
    typed.runs = [TKTerminalRun.with { $0.text = "$ top" }]
    try m.apply(frame(2, columns: 20, rows: 4) {
        $0.scrolled = 1
        $0.historyAppend = [lines[4]]
        $0.changedRows = [TKTerminalRow.with { $0.index = 2; $0.line = typed },
                          TKTerminalRow.with { $0.index = 3; $0.line = TKTerminalLine.with {
            $0.runs = [TKTerminalRun.with { $0.text = "tick" }]
            $0.mark = TKTerminalMark.with { $0.output = true; $0.command = "top" }
        } }]
    })
    #expect(m.commands().last?.command == "top" && m.commands().last?.end == nil)
    #expect(m.outputText(of: m.commands().last!) == "tick")
}
