//
//  @file        TerminalRenderer.swift
//  @description Draws terminal lines on a cell grid with CoreText and the device's fonts: backgrounds, glyphs at their
//               cells (wide characters centred on two cells, shrunk when wider), underlines, strikethrough, selection,
//               cursor and the input method's marked text. Shared by the macOS and iOS terminal views.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalRenderer.swift on 2026-10-23.
//
//  Coordinates are flipped (origin top-left, y down), as in both terminal views. Glyphs are drawn with
//  CTFontDrawGlyphs at explicit positions: CoreText shapes each run (and picks fallback fonts, e.g. Apple SD Gothic Neo
//  for Hangul under SF Mono), then every glyph is moved to the column of the character it came from, so text never
//  drifts off the grid whatever the fonts' advances. Ligatures are off for the same reason.
//
//  The faces are the device's terminal font (TerminalFonts.swift): SF Mono, D2Coding, an installed or an added font.
//  Wide characters (Hangul, CJK, emoji) are drawn at their own size, centred on their two cells. Under SF Mono they
//  come from fallback fonts — Apple SD Gothic Neo's Hangul fills 66 % of SF Mono's two cells at 13 pt, as in macOS
//  Terminal; enlarging or widening them to fill the cells was tried and rejected (wider glyphs looked distorted, taller
//  ones outsized the Latin text), and a font whose Hangul is two cells wide (D2Coding) is the fix. Only a fallback
//  glyph wider than its cells (Apple Color Emoji's, 19 pt at 13 pt) is shrunk, evenly, to `wideFillLimit` of them, so
//  it never covers its neighbours; the terminal font's own glyphs are drawn as they are.
//
//  Cell size: width = the advance of "M" in the regular face, height = ascent + descent + leading, both rounded up to
//  whole device pixels (scale) so rows and columns land on pixel boundaries.
//
//  CoreText draws onto whatever terminal grid it is given; Metal is not needed at terminal frame rates (SiliconDesk's
//  ARCHITECTURE §6.5).
//

import CoreGraphics
import CoreText
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

final class TerminalRenderer {
    let fontSize: CGFloat
    let font: TerminalFontChoice
    let cellWidth: CGFloat
    let cellHeight: CGFloat
    let ascent: CGFloat
    private let fonts: [CTFont] // regular, bold, italic, bold italic
    private let fontNames: Set<String> // their PostScript names

    /// The part of two cells a wide glyph may fill before it is shrunk.
    static let wideFillLimit: CGFloat = 0.96

    init(fontSize: CGFloat, scale: CGFloat, font: TerminalFontChoice = .sfMono) {
        self.fontSize = fontSize
        self.font = font
        fonts = TerminalFonts.faces(font, size: fontSize)
        let regular = fonts[0]
        fontNames = Set(fonts.map { CTFontCopyPostScriptName($0) as String })
        var glyph = CGGlyph(0)
        var m = UniChar(77) // "M"
        CTFontGetGlyphsForCharacters(regular, &m, &glyph, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(regular, .horizontal, &glyph, &advance, 1)
        let pixel = 1 / max(scale, 1)
        func roundUp(_ v: CGFloat) -> CGFloat { (v / pixel).rounded(.up) * pixel }
        cellWidth = roundUp(advance.width)
        let lineHeight = CTFontGetAscent(regular) + CTFontGetDescent(regular) + CTFontGetLeading(regular)
        cellHeight = roundUp(lineHeight)
        ascent = ((CTFontGetAscent(regular) + (cellHeight - lineHeight) / 2) / pixel).rounded() * pixel
    }

    func font(for style: TerminalStyle) -> CTFont {
        let bold = style.flags.contains(.bold), italic = style.flags.contains(.italic)
        return fonts[(bold ? 1 : 0) + (italic ? 2 : 0)]
    }

    func columnX(_ column: Int, inset: CGFloat) -> CGFloat { inset + CGFloat(column) * cellWidth }

    // MARK: Lines

    /// Draws the backgrounds of a line's runs that differ from the default background.
    func drawBackgrounds(_ line: TerminalLine, styles: [TerminalStyle], theme: TerminalTheme, y: CGFloat,
                         inset: CGFloat, columns: Int, in ctx: CGContext) {
        for run in line.runs where run.column < columns {
            let style = styles.indices.contains(run.style) ? styles[run.style] : TerminalStyle()
            guard let bg = theme.colors(for: style).1 else { continue }
            let end = min(run.column + run.columns, columns)
            ctx.setFillColor(bg)
            ctx.fill(CGRect(x: columnX(run.column, inset: inset), y: y,
                            width: CGFloat(end - run.column) * cellWidth, height: cellHeight))
        }
    }

    /// Draws a line's glyphs and decorations. `override` replaces every foreground colour (the cursor's inverse cell).
    func drawText(_ line: TerminalLine, styles: [TerminalStyle], theme: TerminalTheme, y: CGFloat, inset: CGFloat,
                  columns: Int, override: CGColor? = nil, in ctx: CGContext) {
        for run in line.runs where run.column < columns {
            let style = styles.indices.contains(run.style) ? styles[run.style] : TerminalStyle()
            let fg = override ?? theme.colors(for: style).0
            if !style.flags.contains(.invisible) {
                drawGlyphs(run, font: font(for: style), color: fg, y: y, inset: inset, columns: columns, in: ctx)
            }
            drawDecorations(run, style: style, theme: theme, color: fg, y: y, inset: inset, columns: columns, in: ctx)
        }
    }

    private func drawGlyphs(_ run: TerminalRun, font: CTFont, color: CGColor, y: CGFloat, inset: CGFloat,
                            columns: Int, in ctx: CGContext) {
        let text = run.text
        guard !text.allSatisfy({ $0 == " " }) else { return }
        // Cell of each UTF-16 offset of the run's text.
        let step = run.wide ? 2 : 1
        var cellOfOffset = [Int](repeating: 0, count: text.utf16.count + 1)
        if !run.cluster {
            var offset = 0, cell = 0
            for scalar in text.unicodeScalars {
                let n = scalar.utf16.count
                for k in 0..<n { cellOfOffset[offset + k] = cell }
                offset += n
                cell += 1
            }
        }
        let attributed = CFAttributedStringCreate(nil, text as CFString, [
            kCTFontAttributeName: font,
            kCTLigatureAttributeName: 0,
        ] as CFDictionary)!
        let ctLine = CTLineCreateWithAttributedString(attributed)
        let glyphRuns = CTLineGetGlyphRuns(ctLine) as! [CTRun]
        ctx.saveGState()
        ctx.setFillColor(color)
        let baseline = y + ascent
        let span = CGFloat(step) * cellWidth
        for glyphRun in glyphRuns {
            let count = CTRunGetGlyphCount(glyphRun)
            guard count > 0 else { continue }
            let attributes = CTRunGetAttributes(glyphRun) as NSDictionary
            let runFont = attributes[kCTFontAttributeName] as! CTFont // swiftlint:disable:this force_cast
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            var indices = [CFIndex](repeating: 0, count: count)
            var advances = [CGSize](repeating: .zero, count: count)
            CTRunGetGlyphs(glyphRun, CFRange(), &glyphs)
            CTRunGetPositions(glyphRun, CFRange(), &positions)
            CTRunGetStringIndices(glyphRun, CFRange(), &indices)
            CTRunGetAdvances(glyphRun, CFRange(), &advances)
            // Position each glyph at its cell: the cell start plus its offset from the first glyph of the same cell
            // (clusters and multi-glyph characters keep their internal layout), centred when narrower than the cell.
            var cellStartX: [Int: CGFloat] = [:]
            var cellWidthUsed: [Int: CGFloat] = [:]
            for i in 0..<count {
                let cell = run.cluster ? 0 : cellOfOffset[min(indices[i], cellOfOffset.count - 1)]
                if cellStartX[cell] == nil { cellStartX[cell] = positions[i].x }
                cellWidthUsed[cell] = positions[i].x - cellStartX[cell]! + advances[i].width
            }
            // Positions are in the glyphs' own (unscaled) space: the context is scaled when drawing.
            let scale = run.wide ? wideScale(runFont, advances: advances) : 1
            var drawn = [CGPoint](repeating: .zero, count: count)
            for i in 0..<count {
                let cell = run.cluster ? 0 : cellOfOffset[min(indices[i], cellOfOffset.count - 1)]
                let column = run.column + cell * step
                let used = (cellWidthUsed[cell] ?? span) * scale
                let centring = used < span ? (span - used) / 2 : 0
                drawn[i] = CGPoint(x: (columnX(column, inset: inset) + centring) / scale + positions[i].x - cellStartX[cell]!,
                                   y: 0)
            }
            if run.column + run.columns > columns {
                ctx.clip(to: CGRect(x: inset, y: y, width: CGFloat(columns) * cellWidth, height: cellHeight))
            }
            ctx.saveGState()
            ctx.translateBy(x: 0, y: baseline)
            ctx.scaleBy(x: scale, y: -scale)
            CTFontDrawGlyphs(runFont, glyphs, drawn, count, ctx)
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    // MARK: Wide characters

    /// The scale of a wide run's glyphs: 1, or less when its widest glyph is wider than `wideFillLimit` of two cells.
    /// The terminal's own faces are drawn as they are.
    func wideScale(_ font: CTFont, advances: [CGSize]) -> CGFloat {
        if fontNames.contains(CTFontCopyPostScriptName(font) as String) { return 1 }
        return Self.wideScale(widest: advances.map(\.width).max() ?? 0, span: 2 * cellWidth)
    }

    static func wideScale(widest: CGFloat, span: CGFloat) -> CGFloat {
        widest > span * wideFillLimit ? span * wideFillLimit / widest : 1
    }

    private func drawDecorations(_ run: TerminalRun, style: TerminalStyle, theme: TerminalTheme, color: CGColor,
                                 y: CGFloat, inset: CGFloat, columns: Int, in ctx: CGContext) {
        let hasLine = style.underline != .none || style.flags.contains(.strikethrough)
            || style.flags.contains(.overline)
        guard hasLine else { return }
        let x0 = columnX(run.column, inset: inset)
        let x1 = columnX(min(run.column + run.columns, columns), inset: inset)
        let thickness = max(1, (fontSize / 13).rounded())
        ctx.saveGState()
        if style.underline != .none {
            let ul = style.underlineColor.map { theme.color($0, default: color) } ?? color
            ctx.setStrokeColor(ul)
            ctx.setLineWidth(thickness)
            let uy = y + ascent + max(2, thickness * 1.5)
            switch style.underline {
            case .double:
                ctx.strokeLineSegments(between: [CGPoint(x: x0, y: uy - thickness), CGPoint(x: x1, y: uy - thickness),
                                                 CGPoint(x: x0, y: uy + thickness), CGPoint(x: x1, y: uy + thickness)])
            case .curly:
                let path = CGMutablePath()
                let amplitude = thickness * 1.2, wave = cellWidth / 2
                path.move(to: CGPoint(x: x0, y: uy))
                var x = x0
                var up = true
                while x < x1 {
                    path.addQuadCurve(to: CGPoint(x: min(x + wave, x1), y: uy),
                                      control: CGPoint(x: x + wave / 2, y: uy + (up ? -amplitude : amplitude)))
                    x += wave
                    up.toggle()
                }
                ctx.addPath(path)
                ctx.strokePath()
            case .dotted:
                ctx.setLineDash(phase: 0, lengths: [thickness, thickness * 2])
                ctx.strokeLineSegments(between: [CGPoint(x: x0, y: uy), CGPoint(x: x1, y: uy)])
            case .dashed:
                ctx.setLineDash(phase: 0, lengths: [thickness * 4, thickness * 2])
                ctx.strokeLineSegments(between: [CGPoint(x: x0, y: uy), CGPoint(x: x1, y: uy)])
            default:
                ctx.strokeLineSegments(between: [CGPoint(x: x0, y: uy), CGPoint(x: x1, y: uy)])
            }
            ctx.setLineDash(phase: 0, lengths: [])
        }
        ctx.setStrokeColor(color)
        ctx.setLineWidth(thickness)
        if style.flags.contains(.strikethrough) {
            let sy = y + ascent * 0.62
            ctx.strokeLineSegments(between: [CGPoint(x: x0, y: sy), CGPoint(x: x1, y: sy)])
        }
        if style.flags.contains(.overline) {
            ctx.strokeLineSegments(between: [CGPoint(x: x0, y: y + thickness / 2), CGPoint(x: x1, y: y + thickness / 2)])
        }
        ctx.restoreGState()
    }

    // MARK: Cursor and marked text

    /// Draws the cursor over cell (column, y). A focused block cursor shows the character under it inverted.
    func drawCursor(_ cursor: TerminalCursor, line: TerminalLine, styles: [TerminalStyle], theme: TerminalTheme,
                    y: CGFloat, inset: CGFloat, columns: Int, focused: Bool, in ctx: CGContext) {
        let wide = line.runs.first { $0.column <= cursor.column && cursor.column < $0.column + $0.columns }?.wide ?? false
        let rect = CGRect(x: columnX(cursor.column, inset: inset), y: y,
                          width: cellWidth * (wide ? 2 : 1), height: cellHeight)
        ctx.saveGState()
        ctx.setFillColor(theme.cursor)
        ctx.setStrokeColor(theme.cursor)
        switch cursor.shape {
        case .bar:
            ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: max(1.5, cellWidth / 7), height: rect.height))
        case .underline:
            ctx.fill(CGRect(x: rect.minX, y: rect.maxY - 2, width: rect.width, height: 2))
        case .block:
            if focused {
                ctx.fill(rect)
                ctx.clip(to: rect)
                drawText(line, styles: styles, theme: theme, y: y, inset: inset, columns: columns,
                         override: theme.background, in: ctx)
            } else {
                ctx.setLineWidth(1)
                ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
            }
        }
        ctx.restoreGState()
    }

    /// Draws input-method text being composed at the cursor, over the grid: underlined, on the default background.
    func drawMarkedText(_ text: String, at cursor: TerminalCursor, theme: TerminalTheme, y: CGFloat, inset: CGFloat,
                        in ctx: CGContext) {
        guard !text.isEmpty else { return }
        let cells = text.unicodeScalars.reduce(0) { $0 + TerminalWidth.of($1) }
        let rect = CGRect(x: columnX(cursor.column, inset: inset), y: y, width: CGFloat(cells) * cellWidth,
                          height: cellHeight)
        ctx.saveGState()
        ctx.setFillColor(theme.background)
        ctx.fill(rect)
        var column = 0
        var runs: [TerminalRun] = []
        for scalar in text.unicodeScalars {
            let w = TerminalWidth.of(scalar)
            if w == 0, var last = runs.popLast() {
                // A combining scalar joins the previous cell.
                last.text.unicodeScalars.append(scalar)
                last.cluster = true
                runs.append(last)
                continue
            }
            runs.append(TerminalRun(text: String(scalar), style: 0, wide: w == 2, cluster: false,
                                    column: cursor.column + column, cells: 1))
            column += w
        }
        let line = TerminalLine(runs: runs, wrapped: false)
        drawText(line, styles: [TerminalStyle()], theme: theme, y: y, inset: inset, columns: .max, in: ctx)
        ctx.setStrokeColor(theme.foreground)
        ctx.setLineWidth(1.5)
        let uy = rect.maxY - 1
        ctx.strokeLineSegments(between: [CGPoint(x: rect.minX, y: uy), CGPoint(x: rect.maxX, y: uy)])
        ctx.restoreGState()
    }
}

/// Column widths for text the views draw themselves (marked text): East Asian wide characters and emoji take two
/// columns, combining marks none. Text from the emulator comes with its widths.
enum TerminalWidth {
    static func of(_ s: Unicode.Scalar) -> Int {
        let v = s.value
        switch s.properties.generalCategory {
        case .nonspacingMark, .enclosingMark, .format:
            return 0
        default:
            break
        }
        if (0x1160...0x11FF).contains(v) { return 0 }
        let wide: [ClosedRange<UInt32>] = [
            0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF,
            0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x1F300...0x1F64F,
            0x1F900...0x1F9FF, 0x20000...0x3FFFD,
        ]
        return wide.contains { $0.contains(v) } ? 2 : 1
    }
}
