//
//  @file        TerminalFallbacksTests.swift
//  @description The fallback by range (Docs/design/09-LOOKS.md §3.2): what each range falls back to, Han by the
//               device's first East Asian language, the East Asian faces sized to two of the chosen font's cells and
//               never taller than a cell, an icon in SpectaShell Symbols, and a face's own glyph kept.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//

import CoreText
import Foundation
import Testing
@testable import TerminalKit

private func fallbacks(_ choice: TerminalFontChoice, size: CGFloat = 13, languages: [String] = ["en-US"])
    -> (TerminalFallbacks, TerminalRenderer) {
    let renderer = TerminalRenderer(fontSize: size, scale: 2, font: choice)
    let faces = TerminalFonts.faces(choice, size: size)
    return (TerminalFallbacks(chosen: faces, size: size, cellWidth: renderer.cellWidth,
                              cellHeight: renderer.cellHeight, ascent: renderer.ascent, languages: languages),
            renderer)
}

private func family(_ face: TerminalFallbacks.Face?) -> String? {
    face.map { CTFontCopyFamilyName($0.font) as String }
}

@Test func eachRangeFallsBackToItsFont() throws {
    let (f, _) = fallbacks(.jetBrainsMono)
    #expect(family(f.font(for: "가", face: 0)) == "D2Coding")
    #expect(family(f.font(for: "あ", face: 0)) == "UDEV Gothic")
    #expect(family(f.font(for: "漢", face: 0)) == "UDEV Gothic", "no East Asian language: Japanese shapes")
    #expect(family(f.font(for: "\u{F418}", face: 0)) == "SpectaShell Symbols")
    // Latin is the chosen font's; ★ and emoji are CoreText's.
    #expect(f.font(for: "A", face: 0) == nil)
    #expect(f.font(for: "★", face: 0) == nil)
    // Bold takes the fallback's bold.
    let bold = try #require(f.font(for: "가", face: 1))
    #expect(CTFontGetSymbolicTraits(bold.font).contains(.traitBold))
}

@Test func hanFollowsTheFirstEastAsianLanguage() {
    #expect(TerminalFallbacks.hanSource(["en-US", "zh-Hans-CN"]) == .simplified)
    #expect(TerminalFallbacks.hanSource(["zh-Hant-TW"]) == .traditional)
    #expect(TerminalFallbacks.hanSource(["zh-Hant-HK"]) == .hongKong)
    #expect(TerminalFallbacks.hanSource(["en-KR", "ko-KR", "ja-JP"]) == .korean)
    #expect(TerminalFallbacks.hanSource(["ja-JP", "zh-Hans"]) == .japanese)
    #expect(TerminalFallbacks.hanSource(["en-US"]) == .japanese)
    let (simplified, _) = fallbacks(.jetBrainsMono, languages: ["zh-Hans-CN"])
    #expect(family(simplified.font(for: "汉", face: 0))?.hasPrefix("PingFang") == true)
    // Kana stays Japanese whatever the language.
    #expect(family(simplified.font(for: "あ", face: 0)) == "UDEV Gothic")
    let (korean, _) = fallbacks(.jetBrainsMono, languages: ["ko-KR"])
    #expect(family(korean.font(for: "漢", face: 0)) == "D2Coding")
}

@Test func eastAsianFacesFillTwoCellsAndStayInTheCell() throws {
    for choice in [TerminalFontChoice.jetBrainsMono, .sfMono, .cascadiaCode] {
        for size in [CGFloat(11), 13, 17] {
            let (f, renderer) = fallbacks(choice, size: size)
            for character in ["가", "あ", "漢"] {
                let scalar = character.unicodeScalars.first!
                let face = try #require(f.font(for: scalar, face: 0))
                let advance = TerminalFallbacks.advanceOf(character, in: face.font)
                let height = CTFontGetAscent(face.font) + CTFontGetDescent(face.font)
                // Two cells wide, unless the cell's height bounds it first; never taller than the cell.
                #expect(advance <= 2 * renderer.cellWidth + 0.01, "\(choice) \(size) \(character)")
                #expect(height <= renderer.cellHeight + 0.01, "\(choice) \(size) \(character)")
                #expect(abs(advance - 2 * renderer.cellWidth) < 0.01 || abs(height - renderer.cellHeight) < 0.01,
                        "\(choice) \(size) \(character): \(advance) of \(2 * renderer.cellWidth)")
            }
        }
    }
}

@Test func aFaceThatHasTheGlyphKeepsIt() {
    // D2Coding has Hangul: nothing falls back. UDEV Gothic has kana.
    let (korean, _) = fallbacks(.d2Coding)
    #expect(korean.font(for: "가", face: 0) == nil)
    let (japanese, _) = fallbacks(.udevGothic)
    #expect(japanese.font(for: "あ", face: 0) == nil)
}

@Test func aNarrowFallbackGlyphIsFittedToItsCell() {
    #expect(TerminalRenderer.narrowScale(widest: 14.3, height: 10, cellWidth: 7.8, cellHeight: 17) < 0.55)
    #expect(TerminalRenderer.narrowScale(widest: 7, height: 20, cellWidth: 7.8, cellHeight: 17) == 17.0 / 20)
    #expect(TerminalRenderer.narrowScale(widest: 7, height: 10, cellWidth: 7.8, cellHeight: 17) == 1)
}
