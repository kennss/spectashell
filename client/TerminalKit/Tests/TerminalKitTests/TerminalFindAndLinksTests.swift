//
//  @file        TerminalFindAndLinksTests.swift
//  @description Finding and links in a terminal line, and the colour schemes: matches ignore case and diacritics and
//               land on the right columns past wide characters; URLs are found in text without the sentence's
//               punctuation or an unopened bracket, an OSC 8 hyperlink covers exactly its runs, and file links become
//               host file URIs; a link the terminal wrapped onto several rows is one link, a span on each row;
//               Automatic follows the system's light and dark, as the emulator is told.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-15
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalFindAndLinksTests.swift on 2026-10-23.
//  Changed: Automatic follows the system's appearance, not SiliconDesk's palettes.
//

import Foundation
import Testing
@testable import TerminalKit

private func line(_ runs: [(String, Int, Bool)], wrapped: Bool = false) -> TerminalLine {
    var column = 0
    var out: [TerminalRun] = []
    for (text, style, wide) in runs {
        let cells = text.unicodeScalars.count
        out.append(TerminalRun(text: text, style: style, wide: wide, cluster: false, column: column, cells: cells))
        column += cells * (wide ? 2 : 1)
    }
    return TerminalLine(runs: out, wrapped: wrapped)
}

@Test func findMatchesIgnoreCaseAndCountWideColumns() {
    // "한글" takes four columns, so "Error" starts at column 5.
    let l = line([("한글", 0, true), (" Error: café ERROR", 0, false)])
    let found = TerminalSearch.matches(of: "error", in: l)
    #expect(found.count == 2 && found[0] == (5, 10) && found[1] == (17, 22))
    #expect(TerminalSearch.matches(of: "cafe", in: l).first.map { $0 == (12, 16) } == true)
    #expect(TerminalSearch.matches(of: "글 e", in: l).first.map { $0 == (2, 6) } == true)
    #expect(TerminalSearch.matches(of: "", in: l).isEmpty && TerminalSearch.matches(of: "zzz", in: l).isEmpty)
}

@Test func urlsAreFoundWithoutTheSentenceAroundThem() throws {
    let text = "See (http://127.0.0.1:8188/?q=1). Or https://en.wikipedia.org/wiki/Foo_(bar), done."
    let l = line([(text, 0, false)])
    let first = try #require(TerminalLinks.link(in: [l], firstLine: 7, row: 0, column: 10, styles: [TerminalStyle()]))
    #expect(first.url == "http://127.0.0.1:8188/?q=1" && first.spans == [.init(line: 7, start: 5, end: 31)])
    let second = try #require(TerminalLinks.link(in: [l], firstLine: 7, row: 0, column: 50, styles: [TerminalStyle()]))
    #expect(second.url == "https://en.wikipedia.org/wiki/Foo_(bar)")
    #expect(TerminalLinks.link(in: [l], firstLine: 7, row: 0, column: 1, styles: [TerminalStyle()]) == nil)
}

@Test func aURLTheTerminalWrappedIsOneLink() throws {
    // A login URL printed on one line, wrapped by the terminal at 20 columns onto three rows.
    let url = "https://claude.com/cai/oauth/authorize?code=true&state=Xy-12"
    let chunks = stride(from: 0, to: url.count, by: 20).map { start -> String in
        let a = url.index(url.startIndex, offsetBy: start)
        return String(url[a..<(url.index(a, offsetBy: 20, limitedBy: url.endIndex) ?? url.endIndex)])
    }
    let rows = chunks.enumerated().map { i, chunk in line([(chunk, 0, false)], wrapped: i < chunks.count - 1) }
    for (row, column) in [(0, 3), (1, 10), (2, 19)] {
        let link = try #require(TerminalLinks.link(in: rows, firstLine: 40, row: row, column: column,
                                                   styles: [TerminalStyle()]))
        #expect(link.url == url)
        #expect(link.spans == [.init(line: 40, start: 0, end: 20), .init(line: 41, start: 0, end: 20),
                               .init(line: 42, start: 0, end: 20)])
    }
    // A URL that ends where its row ends, on rows that are not wrapped, stays on its row.
    let apart = [line([("see https://a.example/x", 0, false)]), line([("yz and more", 0, false)])]
    #expect(TerminalLinks.link(in: Array(apart.prefix(1)), firstLine: 0, row: 0, column: 6,
                               styles: [TerminalStyle()])?.url == "https://a.example/x")
}

@Test func anOSC8LinkContinuesOnTheNextRow() throws {
    var linked = TerminalStyle()
    linked.link = "https://example.com/very/long"
    let styles = [TerminalStyle(), linked]
    let rows = [line([("open ", 0, false), ("https://exam", 1, false)], wrapped: true),
                line([("ple.com/very/long", 1, false), (" now", 0, false)])]
    let link = try #require(TerminalLinks.link(in: rows, firstLine: 3, row: 1, column: 2, styles: styles))
    #expect(link.url == "https://example.com/very/long")
    #expect(link.spans == [.init(line: 3, start: 5, end: 17), .init(line: 4, start: 0, end: 17)])
}

@Test func anOSC8LinkCoversExactlyItsRuns() throws {
    var linked = TerminalStyle()
    linked.link = "file://box/home/kennt/My%20Dir/a.txt"
    var bold = linked
    bold.flags = .bold
    let styles = [TerminalStyle(), linked, bold]
    let l = line([("ls: ", 0, false), ("a", 1, false), (".txt", 2, false), (" done", 0, false)])
    let link = try #require(TerminalLinks.link(in: [l], firstLine: 0, row: 0, column: 6, styles: styles))
    #expect(link.spans == [.init(line: 0, start: 4, end: 9)])
    #expect(TerminalLinkTarget(link.url) == .hostFile("file:///home/kennt/My%20Dir/a.txt"))
    #expect(TerminalLinkTarget("https://example.com/") == .web(URL(string: "https://example.com/")!))
    #expect(TerminalLinkTarget("mailto:a@b.c") == nil)
}

@Test func automaticColoursFollowTheSystem() {
    // Light: Basic Light's white, with the theme colours that read on it.
    let light = TerminalColorScheme.automatic.reported(dark: false)
    #expect(light.background == 0xFFFFFF && light.foreground == 0x1D1D1F && light.palette.count == 16)
    #expect(light == TerminalColorScheme.basicLight.reported(dark: false))
    // Dark: Basic Dark, the brighter theme colours.
    let dark = TerminalColorScheme.automatic.reported(dark: true)
    #expect(dark.background == 0x1E1E1E && dark.foreground == 0xE5E5E7)
    #expect(dark == TerminalColorScheme.basicDark.reported(dark: true))
    // The other schemes are fixed, CDE among them.
    #expect(TerminalColorScheme.solarizedDark.reported(dark: false).background == 0x002B36)
    #expect(TerminalColorScheme.cde.reported(dark: true).background == 0xE3E5EC)
    #expect(TerminalColorScheme.basicLight.reported(dark: true) == light)
}
