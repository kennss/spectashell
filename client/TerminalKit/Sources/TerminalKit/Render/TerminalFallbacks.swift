//
//  @file        TerminalFallbacks.swift
//  @description The fonts a terminal draws what its chosen font lacks with, chosen by range, not left to CoreText's
//               cascade (Docs/design/09-LOOKS.md §3.2): Hangul in D2Coding, kana in UDEV Gothic, CJK ideographs by the
//               device's first East Asian language, the Nerd Fonts' icons in SpectaShell Symbols — each East Asian
//               face sized so its characters fill two of the chosen font's cells without reaching into the next row.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  Why by range: a cascade list (kCTFontCascadeListAttribute) given D2Coding took it for kanji, kana and ★ as well as
//  Hangul, and kCTFontCharacterSetAttribute was ignored for fallback (probe, 2026-10-31); and CoreText's own fallback
//  follows the system's locale, so a Mac set to Korean drew あ and 漢 in Apple SD Gothic Neo. The renderer asks
//  `font(for:face:)` for each scalar the chosen face lacks and sets that font on its range of the run's text; anything
//  this does not name is left to CoreText as before.
//
//  Sizing (§3.2): D2Coding's Hangul is twice its own Latin, not twice another font's cell — at 13 pt a syllable is 13.0
//  points against JetBrains Mono's two cells of 15.6. So each East Asian face is made at `size × min(widthFit,
//  heightFit)`: wide enough that its reference character spans two cells, never taller than a cell. Its baseline is the
//  chosen font's, raised only as far as needed for its descent to stay in the cell (`raise`).
//
//  Han unification: one ideograph is drawn differently in Japanese, Chinese and Korean, so which font draws it is the
//  device's first East Asian language — Japanese, or none, UDEV Gothic; Korean, D2Coding where it has the ideograph;
//  Simplified, Traditional or Hong Kong Chinese, the user's Chinese font (Settings ▸ Text ▸ Chinese, §3.3), else the
//  system's PingFang of that region.
//
//  A face missing from the bundle (UDEV Gothic or SpectaShell Symbols in a build without them) leaves its scripts to
//  CoreText, as before; nothing fails.
//

import CoreText
import Foundation

struct TerminalFallbacks {
    /// What a scalar falls back for.
    enum Script: Equatable {
        case hangul, kana, han, icon
    }

    /// A face sized for the cell, and how far its baseline is raised to keep its descent in the cell.
    struct Face {
        let font: CTFont
        let raise: CGFloat
    }

    /// Which East Asian language a device reads first, for Han ideographs.
    enum HanSource: Equatable {
        case japanese, korean, simplified, traditional, hongKong
    }

    /// The chosen font's faces' coverage (regular, bold, italic, bold italic).
    private let coverage: [CFCharacterSet]
    /// Regular and bold, in that order; italics slant them.
    private let hangul: [Face]
    private let kana: [Face]?
    private let han: [Face]?
    /// Han in D2Coding on a Korean device, where it has the ideograph; the Japanese face otherwise.
    private let hanCoverage: CFCharacterSet?
    private let symbols: CTFont?
    /// The PostScript names of the sized faces, which the renderer draws at their size (never shrinks).
    let sizedNames: Set<String>

    init(chosen faces: [CTFont], size: CGFloat, cellWidth: CGFloat, cellHeight: CGFloat, ascent: CGFloat,
         languages: [String] = Locale.preferredLanguages, chinese: [CTFont]? = nil) {
        coverage = faces.map { CTFontCopyCharacterSet($0) }
        func sized(_ fonts: [CTFont]?, reference: String) -> [Face]? {
            guard let fonts else { return nil }
            return fonts.map { Self.sized($0, size: size, reference: reference, cellWidth: cellWidth,
                                          cellHeight: cellHeight, ascent: ascent) }
        }
        let d2Coding = TerminalFonts.d2CodingURL.flatMap { TerminalFonts.faces(fromFile: $0, size: size) }
            .map { [$0[0], $0[1]] }
        hangul = sized(d2Coding, reference: "가") ?? []
        let japanese = sized(TerminalFonts.udevGothicFaces(size: size).map { [$0[0], $0[1]] }, reference: "漢")
            ?? sized(TerminalFonts.systemFaces(named: "HiraginoSans-W3", bold: "HiraginoSans-W6", size: size),
                     reference: "漢")
        kana = japanese
        switch Self.hanSource(languages) {
        case .japanese:
            han = japanese
            hanCoverage = nil
        case .korean:
            // D2Coding's ideographs are KS X 1001's; one it lacks goes to the Japanese face (`font(for:face:)`).
            han = sized(d2Coding, reference: "漢")
            hanCoverage = d2Coding.map { CTFontCopyCharacterSet($0[0]) }
        case .simplified, .traditional, .hongKong:
            // The user's Chinese font (Settings ▸ Text ▸ Chinese, 09-LOOKS.md §3.3), else the system's of the region.
            let region = switch Self.hanSource(languages) {
            case .traditional: "TC"
            case .hongKong: "HK"
            default: "SC"
            }
            han = sized(chinese.map { [$0[0], $0[1]] }, reference: "漢")
                ?? sized(TerminalFonts.systemFaces(named: "PingFang\(region)-Regular", bold: "PingFang\(region)-Semibold",
                                                   size: size), reference: "漢")
            hanCoverage = nil
        }
        self.japaneseForHan = japanese
        symbols = TerminalFonts.symbolsFace(size: size)
        sizedNames = Set(([hangul, kana ?? [], han ?? [], japanese ?? []].flatMap { $0 })
            .map { CTFontCopyPostScriptName($0.font) as String })
    }

    /// The Japanese faces, for an ideograph a Korean device's D2Coding lacks.
    private let japaneseForHan: [Face]?

    /// The face to draw `scalar` with when the chosen face `face` (0 regular … 3 bold italic) lacks it; nil to leave it
    /// to the chosen face and CoreText.
    func font(for scalar: Unicode.Scalar, face: Int) -> Face? {
        guard let script = Self.script(of: scalar) else { return nil }
        guard !CFCharacterSetIsLongCharacterMember(coverage[min(face, coverage.count - 1)], scalar.value) else {
            return nil
        }
        let bold = face == 1 || face == 3
        func pick(_ faces: [Face]?) -> Face? {
            guard let faces, !faces.isEmpty else { return nil }
            return faces[bold && faces.count > 1 ? 1 : 0]
        }
        switch script {
        case .hangul: return pick(hangul)
        case .kana: return pick(kana)
        case .han:
            if let hanCoverage, !CFCharacterSetIsLongCharacterMember(hanCoverage, scalar.value) {
                return pick(japaneseForHan)
            }
            return pick(han)
        case .icon: return symbols.map { Face(font: $0, raise: 0) }
        }
    }

    /// The face for a font this type made, by name, for the renderer to read its raise when CoreText hands back the font
    /// of a glyph run.
    func raise(of font: CTFont) -> CGFloat {
        let name = CTFontCopyPostScriptName(font) as String
        let size = CTFontGetSize(font)
        for face in [hangul, kana ?? [], han ?? [], japaneseForHan ?? []].flatMap({ $0 })
        where CTFontCopyPostScriptName(face.font) as String == name && CTFontGetSize(face.font) == size {
            return face.raise
        }
        return 0
    }

    /// Whether `font` is SpectaShell Symbols, whose icons are fitted to their cell and centred on its middle.
    func isSymbols(_ font: CTFont) -> Bool {
        guard let symbols else { return false }
        return CTFontCopyPostScriptName(font) as String == CTFontCopyPostScriptName(symbols) as String
    }

    // MARK: Ranges

    /// What `scalar` falls back for, by range (§3.2); nil for everything left to CoreText.
    static func script(of scalar: Unicode.Scalar) -> Script? {
        let v = scalar.value
        switch v {
        case 0x1100...0x11FF, 0x3130...0x318F, 0xA960...0xA97F, 0xAC00...0xD7A3, 0xD7B0...0xD7FF:
            return .hangul
        case 0x3040...0x30FF, 0x31F0...0x31FF, 0xFF66...0xFF9F:
            return .kana
        case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x3134F, 0x3000...0x303F, 0xFF01...0xFF60:
            return .han
        case 0xE000...0xF8FF, 0xF0000...0xFFFFD, 0x100000...0x10FFFD:
            return .icon
        default:
            return nil
        }
    }

    /// The device's first East Asian language; Japanese when it reads none (UDEV Gothic is bundled).
    static func hanSource(_ languages: [String]) -> HanSource {
        for language in languages {
            let lower = language.lowercased()
            if lower == "ja" || lower.hasPrefix("ja-") { return .japanese }
            if lower == "ko" || lower.hasPrefix("ko-") { return .korean }
            if lower.hasPrefix("zh-hant-hk") || lower.hasPrefix("zh-hk") || lower.hasPrefix("zh-hant-mo") {
                return .hongKong
            }
            if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") { return .traditional }
            if lower == "zh" || lower.hasPrefix("zh-") { return .simplified }
        }
        return .japanese
    }

    // MARK: Sizing

    /// `font` made at the size whose `reference` character spans two cells, unless that is taller than a cell; and how
    /// far its baseline must rise for its descent to stay in the cell.
    static func sized(_ font: CTFont, size: CGFloat, reference: String, cellWidth: CGFloat, cellHeight: CGFloat,
                      ascent: CGFloat) -> Face {
        let factor = scale(font, reference: reference, cellWidth: cellWidth, cellHeight: cellHeight)
        let scaled = CTFontCreateCopyWithAttributes(font, size * factor, nil, nil)
        let below = cellHeight - ascent
        let raise = max(0, CTFontGetDescent(scaled) - below)
        return Face(font: scaled, raise: raise)
    }

    /// min(widthFit, heightFit) for `font` at its own size (§3.2).
    static func scale(_ font: CTFont, reference: String, cellWidth: CGFloat, cellHeight: CGFloat) -> CGFloat {
        let advance = advanceOf(reference, in: font)
        guard advance > 0 else { return 1 }
        let widthFit = 2 * cellWidth / advance
        let height = CTFontGetAscent(font) + CTFontGetDescent(font)
        let heightFit = height > 0 ? cellHeight / height : widthFit
        return min(widthFit, heightFit)
    }

    static func advanceOf(_ text: String, in font: CTFont) -> CGFloat {
        let chars = Array(text.utf16)
        var glyphs = [CGGlyph](repeating: 0, count: chars.count)
        guard CTFontGetGlyphsForCharacters(font, chars, &glyphs, chars.count), let glyph = glyphs.first else { return 0 }
        var g = glyph
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &g, &advance, 1)
        return advance.width
    }
}
