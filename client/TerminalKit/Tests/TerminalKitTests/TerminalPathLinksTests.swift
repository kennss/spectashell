//
//  @file        TerminalPathLinksTests.swift
//  @description Paths to host files in a terminal (TerminalLinks.pathMention, SiliconDesk's Docs/SDTERM-2.md §9.1): the
//               places compilers, pytest, grep, tsc and Python's tracebacks print after a path, names in `ls` output, an
//               option's value and a path the terminal wrapped are found with the columns to underline; versions,
//               numbers, options and URLs are not paths. In a view, a path is a link only once the engine's user says it
//               names a file — asked from the directory of the prompt above it, never under a prompt on another host —
//               and a click before the answer opens it when the answer comes, or beeps.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-20
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalPathLinksTests.swift on 2026-10-23.
//

import CoreGraphics
import Foundation
import Testing
@testable import TerminalKit

private func plain(_ text: String, wrapped: Bool = false) -> TerminalLine {
    TerminalLine(runs: [TerminalRun(text: text, style: 0, wide: false, cluster: false, column: 0,
                                    cells: text.unicodeScalars.count)], wrapped: wrapped)
}

/// The path at `column` of a one-line text.
private func mention(_ text: String, at column: Int) -> TerminalPathMention? {
    TerminalLinks.pathMention(in: [plain(text)], firstLine: 0, row: 0, column: column)
}

@Test func thePlacesToolsPrintAfterAPath() throws {
    let gcc = try #require(mention("src/main.c:3:5: error: expected ';'", at: 2))
    #expect(gcc.path == "src/main.c" && gcc.line == 3 && gcc.column == 5 && gcc.spans == [.init(line: 0, start: 0, end: 14)])
    #expect(mention("src/main.c:3:5: error: expected ';'", at: 17) == nil) // the message

    let pytest = try #require(mention("tests/test_app.py:42: AssertionError", at: 30 - 25))
    #expect(pytest.path == "tests/test_app.py" && pytest.line == 42 && pytest.column == 0)

    let grep = try #require(mention("host/main.go:12:func main() {", at: 3))
    #expect(grep.path == "host/main.go" && grep.line == 12 && grep.spans == [.init(line: 0, start: 0, end: 15)])

    let rust = try #require(mention("  --> src/lib.rs:7:13", at: 9))
    #expect(rust.path == "src/lib.rs" && rust.line == 7 && rust.column == 13)

    let tsc = try #require(mention("src/app.ts(3,5): error TS2322", at: 4))
    #expect(tsc.path == "src/app.ts" && tsc.line == 3 && tsc.column == 5 && tsc.spans == [.init(line: 0, start: 0, end: 15)])

    let python = try #require(mention(#"  File "/home/me/x.py", line 12, in run"#, at: 12))
    #expect(python.path == "/home/me/x.py" && python.line == 12 && python.spans == [.init(line: 0, start: 8, end: 21)])
}

@Test func namesOptionsAndWrappedPaths() throws {
    let ls = "README.md  main.py  문서/노트.md"
    #expect(mention(ls, at: 12)?.path == "main.py")
    #expect(mention(ls, at: 2)?.path == "README.md")
    #expect(mention(ls, at: 21)?.path == "문서/노트.md")
    #expect(mention("python --config=conf/app.toml", at: 20)?.path == "conf/app.toml")
    #expect(mention("see ~/notes.txt.", at: 6)?.path == "~/notes.txt")
    #expect(mention("--- a/src/x.go", at: 6)?.path == "a/src/x.go")

    // Not paths: a version, a number, an option, a URL, a bare slash, a word.
    for (text, column) in [("version v1.2", 9), ("pi is 3.14", 7), ("ls --all", 4), ("see https://x.dev/a.py", 8),
                           ("cd /", 3), ("hello world", 2)] {
        #expect(mention(text, at: column) == nil, "\(text)")
    }

    // A path the terminal wrapped at 10 columns is one, a span on each row.
    let rows = [plain("src/compon", wrapped: true), plain("ents/x.tsx:9")]
    let wrapped = try #require(TerminalLinks.pathMention(in: rows, firstLine: 5, row: 1, column: 2))
    #expect(wrapped.path == "src/components/x.tsx" && wrapped.line == 9
            && wrapped.spans == [.init(line: 5, start: 0, end: 10), .init(line: 6, start: 0, end: 12)])
}

@Test func fileLinksKeepTheirPlace() {
    #expect(TerminalLinkTarget("file:///x.py#L3C2") == .hostFile("file:///x.py#L3C2"))
    #expect(TerminalLinkTarget("file://box/x.py#section") == .hostFile("file:///x.py"))
    let m = TerminalPathMention(path: "c.py", line: 3, column: 0, spans: [])
    #expect(TerminalLinkTarget.fileURI("/a b/c.py", m) == "file:///a%20b/c.py#L3")
}

/// `make` run in /w (a compiler error), then `ls` on another host (a prompt without a directory).
@MainActor
private func terminal() throws -> TerminalModel {
    func row(_ i: Int, _ text: String, prompt: Bool = false, directory: String = "") -> TKTerminalRow {
        TKTerminalRow.with {
            $0.index = UInt32(i)
            $0.line = TKTerminalLine.with {
                $0.runs = [TKTerminalRun.with { $0.text = text }]
                if prompt { $0.mark = TKTerminalMark.with { $0.prompt = true; $0.directory = directory } }
            }
        }
    }
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 40
        $0.rows = 4
        $0.changedRows = [row(0, "$ make", prompt: true, directory: "/w"), row(1, "src/a.c:3:5: error"),
                          row(2, "nas$ ls", prompt: true), row(3, "notes.md")]
    })
    return m
}

@MainActor
private func cell(_ core: TerminalViewCore, row: Int, column: Int) -> CGPoint {
    CGPoint(x: core.inset + (CGFloat(column) + 0.5) * core.renderer.cellWidth,
            y: core.inset + (CGFloat(row) + 0.5) * core.renderer.cellHeight)
}

@MainActor @Test func aPathIsALinkOnceTheUserSaysItNamesAFile() throws {
    let m = try terminal()
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    core.setBounds(CGSize(width: 2 * core.inset + 40 * core.renderer.cellWidth,
                          height: 2 * core.inset + 4 * core.renderer.cellHeight))
    core.bind(m)
    var asked: [(String, [String])] = []
    var answers: [@MainActor ([String]?) -> Void] = []
    core.askPaths = { directory, paths, answer in
        asked.append((directory, paths))
        answers.append(answer)
    }
    var opened: [TerminalLinkTarget] = []
    core.openLink = { target in opened.append(target) }
    var hoverChanges = 0
    core.hoverChanged = { hoverChanges += 1 }
    var beeps = 0
    core.playAlertSound = { beeps += 1 }

    // Hovering asks, once, from the prompt's directory; nothing is underlined until the answer.
    core.hover(at: cell(core, row: 1, column: 2))
    core.hover(at: cell(core, row: 1, column: 4))
    #expect(asked.count == 1 && asked[0].0 == "/w" && asked[0].1 == ["src/a.c"] && core.hoveredLink == nil)
    answers[0](["/w/src/a.c"])
    #expect(core.hoveredLink?.url == "file:///w/src/a.c#L3C5" && core.hoveredLink?.file == "/w/src/a.c")
    #expect(hoverChanges == 1)
    let labels = core.linkItems(at: cell(core, row: 1, column: 2), ) { _ in }.map(\.label)
    #expect(labels == ["Open File", "Copy Path"])
    #expect(core.openLink(at: cell(core, row: 1, column: 2)))
    #expect(opened == [.hostFile("file:///w/src/a.c#L3C5")])

    // Under a prompt on another host: no paths, nothing asked.
    core.hover(at: cell(core, row: 3, column: 2))
    #expect(asked.count == 1 && core.hoveredLink == nil)
    #expect(!core.openLink(at: cell(core, row: 3, column: 2)))

    // Clicked before the answer: opened when it comes; one that names nothing beeps.
    core.hover(at: nil)
    #expect(core.openLink(at: cell(core, row: 0, column: 3)) == false) // "make" is no path
    let fresh = TerminalViewCore(fontSize: 13, scale: 1)
    fresh.setBounds(core.bounds)
    fresh.bind(m)
    fresh.askPaths = { _, _, answer in answers.append(answer) }
    fresh.openLink = { target in opened.append(target) }
    fresh.playAlertSound = { beeps += 1 }
    #expect(fresh.openLink(at: cell(fresh, row: 1, column: 2)))
    #expect(fresh.linkItems(at: cell(fresh, row: 1, column: 2), ) { _ in }.map(\.label)
            == ["Open File"])
    answers[1](["/w/src/a.c"])
    #expect(opened.count == 2)
    let gone = TerminalViewCore(fontSize: 13, scale: 1)
    gone.setBounds(core.bounds)
    gone.bind(m)
    gone.askPaths = { _, _, answer in answer([""]) }
    gone.playAlertSound = { beeps += 1 }
    #expect(gone.openLink(at: cell(gone, row: 1, column: 2)) && beeps == 1)
}
