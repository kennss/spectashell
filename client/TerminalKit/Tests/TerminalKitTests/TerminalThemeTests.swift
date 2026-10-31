//
//  @file        TerminalThemeTests.swift
//  @description Themes as values and how they are drawn (Docs/design/09-LOOKS.md §3.5, §3.9, §4, §5): the bundled
//               themes all read, ids unique, Basic and CDE keep their colours; a file reads and writes back the same;
//               `#rrggbbaa` is blended, a file without 16 colours is refused; `.itermcolors` converts calibrated
//               colours to sRGB, Ghostty's files read with what they ignore said; an import's appearance is by
//               contrast; Minimum Contrast lifts what is too close and leaves the rest, and the bundled colours under
//               it are a list held here; a theme without a selection colour swaps the cells, one without a cursor
//               colour draws the cell's own; a run is split at the cursor; Line Spacing sets the cell's height; only
//               a font with Chinese ideographs is offered for Chinese; every bundled thing has its notice; and
//               ligatures off leave the fallbacks' contextual forms alone.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  Took over TerminalFindAndLinksTests' automaticColoursFollowTheSystem (2026-10-23) when the schemes became themes.
//

import CoreGraphics
import CoreText
import Foundation
import Testing
@testable import TerminalKit

@Test func automaticIsBasicLightAndDarkAsTheEmulatorIsTold() {
    let light = TerminalThemePair.automatic.theme(dark: false).reported
    #expect(light.background == 0xFFFFFF && light.foreground == 0x1D1D1F && light.palette.count == 16)
    let dark = TerminalThemePair.automatic.theme(dark: true).reported
    #expect(dark.background == 0x1E1E1E && dark.foreground == 0xE5E5E7)
    #expect(TerminalThemes.bundled("cde")?.background == 0xE3E5EC)
    #expect(TerminalThemes.bundled("solarized-dark")?.background == 0x002B36)
    // One theme chosen: the same both ways.
    let cde = TerminalThemePair(TerminalThemes.bundled("cde")!)
    #expect(cde.theme(dark: true) == cde.theme(dark: false))
}

@Test func everyBundledThemeReadsAndItsIdIsItsOwn() throws {
    let themes = TerminalThemes.bundled
    #expect(themes.count == 37, "09-LOOKS.md §4.2's families and SpectaShell's own (§4.4)")
    #expect(Set(themes.map(\.id)).count == themes.count)
    for theme in themes {
        #expect(theme.ansi.count == 16)
        #expect(!theme.name.isEmpty && !theme.family.isEmpty && !theme.source.isEmpty, "\(theme.id)")
        // Its declared appearance is the one its background reads as.
        #expect((theme.appearance == .dark) == TerminalTheme.isDark(background: theme.background), "\(theme.id)")
        #expect(try TerminalTheme(json: theme.json()) == theme, "\(theme.id) writes back as it read")
    }
    #expect(TerminalThemes.bundled("monokai") == nil, "no licence (§4.3)")
}

@Test func aFileIsBlendedOrRefused() throws {
    func file(_ ansi: Int, selection: String = "#ffffff80") -> Data {
        let colours = Array(repeating: "\"#102030\"", count: ansi).joined(separator: ",")
        return Data("""
        {"id":"t","name":"T","family":"F","appearance":"dark","background":"#000000","foreground":"#ffffff",
         "cursor":null,"selectionBackground":"\(selection)","ansi":[\(colours)],"source":"s"}
        """.utf8)
    }
    let theme = try TerminalTheme(json: file(16))
    #expect(theme.selectionBackground == 0x808080, "white at half alpha over black")
    #expect(theme.cursor == nil && theme.cursorText == nil)
    #expect(throws: TerminalTheme.FileError.self) { try TerminalTheme(json: file(15)) }
    #expect(throws: TerminalTheme.FileError.self) { try TerminalTheme(json: file(16, selection: "#12345")) }
}

@Test func anITermFileIsConvertedToSRGB() throws {
    func entry(_ r: Double, _ g: Double, _ b: Double, space: String?) -> [String: Any] {
        var d: [String: Any] = ["Red Component": r, "Green Component": g, "Blue Component": b, "Alpha Component": 1.0]
        if let space { d["Color Space"] = space }
        return d
    }
    var plist: [String: Any] = [:]
    for i in 0..<16 { plist["Ansi \(i) Color"] = entry(Double(i) / 15, 0, 0, space: "sRGB") }
    // Dracula's background as its calibrated file stores it: #282a36 in sRGB, not #1e1f29.
    plist["Background Color"] = entry(0.157, 0.165, 0.212, space: "Calibrated")
    plist["Foreground Color"] = entry(0.973, 0.973, 0.949, space: "sRGB")
    plist["Bold Color"] = entry(1, 1, 1, space: "sRGB")
    let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
    let read = try TerminalThemeFiles.read(data, fileName: "Dracula.itermcolors")
    #expect(read.theme.name == "Dracula" && read.theme.id.hasPrefix("imported-"))
    let bg = read.theme.background
    // Generic RGB's gamma (1.8) makes the same numbers lighter in sRGB.
    #expect(Int(bg >> 16) > Int(0.157 * 255) && read.theme.appearance == .dark)
    #expect(read.theme.foreground == 0xF8F8F2)
    #expect(read.ignored == ["Bold Color"])
    #expect(read.theme.cursor == nil, "no Cursor Color: the cell's own")
}

@Test func aGhosttyFileReadsAndSaysWhatItIgnored() throws {
    var text = (0..<16).map { "palette = \($0)=#0000\(String(format: "%02x", $0))" }.joined(separator: "\n")
    text += "\nbackground = 282a36\nforeground = #f8f8f2\ncursor-color = #f8f8f2\nfont-size = 13\n# a comment\n"
    let read = try TerminalThemeFiles.read(Data(text.utf8), fileName: "dracula")
    #expect(read.theme.background == 0x282A36 && read.theme.ansi[15] == 0x00000F && read.theme.cursor == 0xF8F8F2)
    #expect(read.ignored == ["font-size"])
    #expect(throws: TerminalTheme.FileError.self) {
        try TerminalThemeFiles.read(Data((text + "\nbackground = black\n").utf8), fileName: "x")
    }
}

@Test func anImportsAppearanceIsByContrast() {
    #expect(!TerminalTheme.isDark(background: 0xA0A0A0), "black reads better on it")
    #expect(TerminalTheme.isDark(background: 0x606060))
    #expect(TerminalTheme.isDark(background: 0x002B36) && !TerminalTheme.isDark(background: 0xFDF6E3))
}

@Test func minimumContrastLiftsWhatIsTooCloseAndLeavesTheRest() {
    // Solarized Dark's bright black is its background (§5): lifted to 1.5:1, towards white.
    let lifted = TerminalContrast.adjusted(0x002B36, against: 0x002B36, minimum: 1.5)
    #expect(TerminalContrast.ratio(lifted, 0x002B36) >= 1.5 && TerminalContrast.ratio(lifted, 0x002B36) < 1.6)
    #expect(TerminalContrast.luminance(lifted) > TerminalContrast.luminance(0x002B36))
    // White on white goes darker.
    let darkened = TerminalContrast.adjusted(0xFFFFFF, against: 0xFFFFFF, minimum: 1.5)
    #expect(TerminalContrast.luminance(darkened) < 1 && TerminalContrast.ratio(darkened, 0xFFFFFF) >= 1.5)
    // Enough already, or off: unchanged.
    #expect(TerminalContrast.adjusted(0xE5E5E7, against: 0x1E1E1E, minimum: 1.5) == 0xE5E5E7)
    #expect(TerminalContrast.adjusted(0x002B36, against: 0x002B36, minimum: 1) == 0x002B36)
    // The hue stays: a dim red lifted is still red.
    let red = TerminalContrast.adjusted(0x400000, against: 0x300000, minimum: 3)
    #expect(red >> 16 & 0xFF > red >> 8 & 0xFF)
}

/// The bundled colours under 1.5:1 against their background (§5), by theme: indices 0-15, -1 the foreground. A theme
/// updated shows here what changed.
private let underMinimum: [String: [Int]] = [
    "ayu-dark": [0], "ayu-light": [15], "ayu-mirage": [0], "basic-dark": [0], "basic-light": [15], "cde": [15],
    "dracula": [0], "everforest-light": [7, 15], "gruvbox-dark": [0], "gruvbox-light": [0], "kanagawa-dragon": [0],
    "kanagawa-wave": [0], "night-owl": [0], "nord": [0], "one-dark": [0, 8], "rose-pine": [0], "rose-pine-dawn": [0],
    "rose-pine-moon": [0], "solarized-dark": [0, 8], "solarized-light": [7, 15], "tokyo-night": [0],
    "tokyo-night-moon": [0], "tokyo-night-storm": [0], "tomorrow": [7, 15], "tomorrow-night": [0, 8],
]

@Test func theBundledColoursUnderTheMinimumAreKnown() {
    var found: [String: [Int]] = [:]
    for theme in TerminalThemes.bundled {
        let colours = [(-1, theme.foreground)] + theme.ansi.enumerated().map { ($0, $1) }
        let under = colours.filter { TerminalContrast.ratio($0.1, theme.background) < 1.5 }.map(\.0)
        if !under.isEmpty { found[theme.id] = under }
    }
    #expect(found == underMinimum)
}

// MARK: Drawing

/// A line drawn into a bitmap, and a reader of its pixels.
@MainActor
private func drawn(_ draw: (TerminalRenderer, CGContext) -> Void, renderer: TerminalRenderer) -> (UInt32, UInt32) -> UInt32 {
    let width = Int(renderer.cellWidth * 10), height = Int(renderer.cellHeight)
    let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(height))
    ctx.scaleBy(x: 1, y: -1)
    draw(renderer, ctx)
    // The context owns the pixels: the reader keeps it.
    return { x, y in
        let pixels = ctx.data!.assumingMemoryBound(to: UInt8.self)
        let i = (Int(y) * width + Int(x)) * 4
        return UInt32(pixels[i]) << 16 | UInt32(pixels[i + 1]) << 8 | UInt32(pixels[i + 2])
    }
}

private func theme(selection: UInt32?, cursor: UInt32?) -> TerminalTheme {
    TerminalTheme(id: "t", name: "T", family: "T", appearance: .dark, background: 0x000000, foreground: 0xFFFFFF,
                  cursor: cursor, selectionBackground: selection, ansi: Array(repeating: 0x808080, count: 16))
}

@Test @MainActor func aThemeWithoutASelectionColourSwapsTheCells() {
    let renderer = TerminalRenderer(fontSize: 13, scale: 1, font: .jetBrainsMono)
    var red = TerminalStyle()
    red.foreground = .rgb(0xFF0000)
    let line = TerminalLine(runs: [TerminalRun(text: "abcd", style: 1, wide: false, cluster: false, column: 0,
                                               cells: 4)], wrapped: false)
    let pixel = drawn({ r, ctx in
        r.drawSelection(line, styles: [TerminalStyle(), red], theme: theme(selection: nil, cursor: nil),
                        columns: 1..<3, y: 0, inset: 0, in: ctx)
    }, renderer: renderer)
    // The corner of a selected cell: its own foreground, red; one not selected stays the background.
    #expect(pixel(UInt32(renderer.cellWidth * 1 + 1), 1) == 0xFF0000)
    #expect(pixel(UInt32(renderer.cellWidth * 4 + 1), 1) == 0x000000)
}

@Test @MainActor func aThemeWithoutACursorColourDrawsTheCellsOwn() {
    let renderer = TerminalRenderer(fontSize: 13, scale: 1, font: .jetBrainsMono)
    var green = TerminalStyle()
    green.foreground = .rgb(0x00FF00)
    let line = TerminalLine(runs: [TerminalRun(text: "ab", style: 1, wide: false, cluster: false, column: 0, cells: 2)],
                            wrapped: false)
    let pixel = drawn({ r, ctx in
        r.drawCursor(TerminalCursor(column: 1), line: line, styles: [TerminalStyle(), green],
                     theme: theme(selection: nil, cursor: nil), y: 0, inset: 0, columns: 10, focused: true, in: ctx)
    }, renderer: renderer)
    #expect(pixel(UInt32(renderer.cellWidth + 1), 1) == 0x00FF00)
}

@Test func aRunIsSplitAtTheCursorOnCellEdges() {
    let run = TerminalRun(text: "a!=b", style: 0, wide: false, cluster: false, column: 2, cells: 4)
    let pieces = TerminalRenderer.split(run, at: [4, 5, 6])
    #expect(pieces.map(\.text) == ["a!", "=", "b"] && pieces.map(\.column) == [2, 4, 5])
    // A wide run is cut only between its cells; a cluster never.
    let wide = TerminalRun(text: "가나다", style: 0, wide: true, cluster: false, column: 0, cells: 3)
    #expect(TerminalRenderer.split(wide, at: [2, 3, 4]).map(\.text) == ["가", "나", "다"])
    let cluster = TerminalRun(text: "e\u{301}", style: 0, wide: false, cluster: true, column: 0, cells: 1)
    #expect(TerminalRenderer.split(cluster, at: [0, 1]).count == 1)
}

@Test func lineSpacingSetsTheCellsHeight() {
    let normal = TerminalRenderer(fontSize: 13, scale: 2, font: .jetBrainsMono)
    let tight = TerminalRenderer(fontSize: 13, scale: 2, font: .jetBrainsMono, lineSpacing: 0.9)
    let loose = TerminalRenderer(fontSize: 13, scale: 2, font: .jetBrainsMono, lineSpacing: 1.2)
    #expect(tight.cellHeight < normal.cellHeight && normal.cellHeight < loose.cellHeight)
    #expect(abs(tight.cellHeight - normal.cellHeight * 0.9) <= 0.5)
    #expect(tight.cellWidth == normal.cellWidth)
    // Outside the range, clamped.
    #expect(TerminalRenderer(fontSize: 13, scale: 2, font: .jetBrainsMono, lineSpacing: 3).cellHeight == loose.cellHeight)
}

@Test func onlyAFontWithChineseIdeographsIsOfferedForChinese() {
    #expect(!TerminalFonts.hasChinese(.jetBrainsMono))
    #expect(!TerminalFonts.hasChinese(.sfMono))
}

/// Every bundled font, glyph set and theme has its notice, with its licence's text (09-LOOKS.md §8).
@Test func everyBundledThingHasItsNotice() {
    let notices = TerminalLicences.notices
    let names = Set(notices.flatMap(\.names))
    for name in ["JetBrains Mono", "Fira Code", "Cascadia Code", "D2Coding", "UDEV Gothic", "Material Design Icons",
                 "Catppuccin Mocha", "Tokyo Night", "Gruvbox Dark"] {
        #expect(names.contains(name), "\(name)")
    }
    #expect(!names.contains("Codicons"), "CC BY 4.0, left out (§3.7)")
    #expect(notices.allSatisfy { !$0.text.isEmpty })
    #expect(notices.first?.kind == .font && notices.last?.kind == .theme)
    #expect(Set(notices.map(\.licence)).isSubset(of: ["OFL-1.1", "MIT", "Apache-2.0", "Unlicense"]))
}

/// Ligatures off turns the features off on the chosen faces alone (§3.5): a fallback keeps the contextual forms a
/// script needs to join, so Arabic shapes the same either way.
@Test func ligaturesOffLeavesTheFallbacksAlone() {
    func shaped(_ ligatures: Bool) -> [CGGlyph] {
        let renderer = TerminalRenderer(fontSize: 13, scale: 2, font: .jetBrainsMono, ligatures: ligatures)
        let attributed = CFAttributedStringCreateMutable(nil, 0)!
        CFAttributedStringReplaceString(attributed, CFRange(location: 0, length: 0), "سلام" as CFString)
        CFAttributedStringSetAttribute(attributed, CFRange(location: 0, length: 4), kCTFontAttributeName,
                                       renderer.font(for: TerminalStyle()))
        let runs = CTLineGetGlyphRuns(CTLineCreateWithAttributedString(attributed)) as! [CTRun]
        return runs.flatMap { run in
            var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
            CTRunGetGlyphs(run, CFRange(), &glyphs)
            return glyphs
        }
    }
    #expect(shaped(false) == shaped(true))
    // The chosen face does lose them: "->" is two plain glyphs off, a joined pair on.
    func arrow(_ ligatures: Bool) -> [CGGlyph] {
        let font = TerminalRenderer(fontSize: 13, scale: 2, font: .jetBrainsMono, ligatures: ligatures)
            .font(for: TerminalStyle())
        let attributed = CFAttributedStringCreate(nil, "->" as CFString,
                                                  [kCTFontAttributeName: font] as CFDictionary)!
        let run = (CTLineGetGlyphRuns(CTLineCreateWithAttributedString(attributed)) as! [CTRun])[0]
        var glyphs = [CGGlyph](repeating: 0, count: CTRunGetGlyphCount(run))
        CTRunGetGlyphs(run, CFRange(), &glyphs)
        return glyphs
    }
    #expect(arrow(false) != arrow(true))
}
