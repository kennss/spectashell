//
//  @file        TerminalRenderer.swift
//  @description Draws terminal lines on a cell grid with CoreText and the device's fonts: backgrounds, glyphs at their
//               cells (wide characters centred on two cells, shrunk when wider), underlines, strikethrough, selection,
//               cursor and the input method's marked text. Shared by the macOS and iOS terminal views.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-11-22
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalRenderer.swift on 2026-10-23.
//
//  Coordinates are flipped (origin top-left, y down), as in both terminal views. Glyphs are drawn with
//  CTFontDrawGlyphs at explicit positions: CoreText shapes each run, then every glyph is moved to the column of the
//  character it came from, so text never drifts off the grid whatever the fonts' advances. Ligatures are off unless
//  the user turns them on (`ligatures`; Docs/design/09-LOOKS.md §3.5): the faces are made without liga, calt and dlig.
//
//  The faces are the device's terminal font (TerminalFonts.swift): JetBrains Mono, Fira Code, Cascadia Code,
//  D2Coding, UDEV Gothic, SF Mono, an installed or an added font. What the chosen face lacks is not left to CoreText's
//  cascade: TerminalFallbacks picks the font by range (Hangul, kana, Han, the Nerd Fonts' icons) and sets it on that
//  range of the run's text (09-LOOKS.md §3.2). Its East Asian faces are sized so a wide character fills its two cells
//  without leaving the row — the earlier rule, Apple SD Gothic Neo's Hangul at 66 % of SF Mono's two cells, gave way
//  to fonts made two cells wide. A fallback glyph wider than its cells (Apple Color Emoji's) is shrunk, evenly, to
//  `wideFillLimit` of them; a narrow fallback glyph wider or taller than its cell is fitted to it (`narrowScale`); an
//  icon from SpectaShell Symbols is centred on its cell's middle. The chosen font's own glyphs are drawn as they are.
//
//  Colours (09-LOOKS.md §4.1, §5): text is drawn in its colour moved to Minimum Contrast against what is behind it
//  (TerminalContrast.swift), but for the drawn characters that are pictures; a theme without a selection colour swaps
//  each selected cell's colours, one without a cursor colour draws the block in the cell's own. While ligatures are on,
//  a run is split at the cursor (and at a selection that recolours its text), so a joined glyph never shows half.
//
//  Box drawing, blocks, braille, sextants and Powerline separators are not glyphs: they are drawn as paths filling
//  their cells exactly (TerminalDrawnCharacters.swift), so lines join across cells in any font (09-LOOKS.md §3.4).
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
    /// What the chosen faces lack, by range (TerminalFallbacks.swift).
    private let fallbacks: TerminalFallbacks
    /// The characters drawn as shapes (TerminalDrawnCharacters.swift), cached per cell size.
    private let drawnShapes = TerminalDrawnShapeCache()
    /// One device pixel, in points; lines' weight, the underline's, and the step the view scrolls by
    /// (TerminalViewCore.scroll(points:)).
    let pixel: CGFloat
    private let lineThickness: CGFloat

    /// The part of two cells a wide glyph may fill before it is shrunk.
    static let wideFillLimit: CGFloat = 0.96

    /// The font and how it is set (TerminalTypeface); a change makes a new renderer.
    let typeface: TerminalTypeface
    /// Minimum Contrast's ratio (09-LOOKS.md §5); 1 is off. Set by the view, which may change it without a new renderer.
    var minimumContrast = TerminalContrast.defaultMinimum
    private let contrast = TerminalContrastCache()

    convenience init(fontSize: CGFloat, scale: CGFloat, font: TerminalFontChoice = .sfMono, ligatures: Bool = false,
                     lineSpacing: Double = 1, chinese: TerminalFontChoice? = nil) {
        self.init(fontSize: fontSize, scale: scale,
                  typeface: TerminalTypeface(font: font, ligatures: ligatures, lineSpacing: lineSpacing, chinese: chinese))
    }

    init(fontSize: CGFloat, scale: CGFloat, typeface: TerminalTypeface) {
        self.fontSize = fontSize
        self.typeface = typeface
        font = typeface.font
        let faces = TerminalFonts.faces(font, size: fontSize)
        fonts = typeface.ligatures ? faces : faces.map(TerminalFonts.withoutLigatures)
        let regular = fonts[0]
        fontNames = Set(fonts.map { CTFontCopyPostScriptName($0) as String })
        var glyph = CGGlyph(0)
        var m = UniChar(77) // "M"
        CTFontGetGlyphsForCharacters(regular, &m, &glyph, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(regular, .horizontal, &glyph, &advance, 1)
        let pixel = 1 / max(scale, 1)
        self.pixel = pixel
        lineThickness = max(1, (fontSize / 13).rounded())
        func roundUp(_ v: CGFloat) -> CGFloat { (v / pixel).rounded(.up) * pixel }
        cellWidth = roundUp(advance.width)
        // Line Spacing (09-LOOKS.md §3.9): the cell is the font's line times it, the text centred in it.
        let lineHeight = CTFontGetAscent(regular) + CTFontGetDescent(regular) + CTFontGetLeading(regular)
        cellHeight = roundUp(lineHeight * CGFloat(TerminalTypeface.clampedSpacing(typeface.lineSpacing)))
        ascent = ((CTFontGetAscent(regular) + (cellHeight - lineHeight) / 2) / pixel).rounded() * pixel
        fallbacks = TerminalFallbacks(chosen: fonts, size: fontSize, cellWidth: cellWidth, cellHeight: cellHeight,
                                      ascent: ascent,
                                      chinese: typeface.chinese.flatMap { TerminalFonts.loadedFaces($0, size: fontSize) })
    }

    func font(for style: TerminalStyle) -> CTFont {
        fonts[face(for: style)]
    }

    /// The face a style draws with: 0 regular, 1 bold, 2 italic, 3 bold italic.
    func face(for style: TerminalStyle) -> Int {
        let bold = style.flags.contains(.bold), italic = style.flags.contains(.italic)
        return (bold ? 1 : 0) + (italic ? 2 : 0)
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
    /// `selected` is the line's selected columns, drawn in the selection's text colour when the theme gives one or has
    /// no selection colour (cells swapped, 09-LOOKS.md §4.1); `cursor` is the cursor's column on its line, where a run
    /// is split while ligatures are on, so a joined glyph never shows half under the cursor (§3.5).
    func drawText(_ line: TerminalLine, styles: [TerminalStyle], theme: TerminalTheme, y: CGFloat, inset: CGFloat,
                  columns: Int, override: CGColor? = nil, selected: Range<Int>? = nil, cursor: Int? = nil,
                  in ctx: CGContext) {
        let colours = theme.colors
        let selection = colours.selectionText != nil || colours.selection == nil ? selected : nil
        var cuts: [Int] = []
        if typeface.ligatures, let cursor { cuts += [cursor, cursor + 1, cursor + 2] }
        if let selection { cuts += [selection.lowerBound, selection.upperBound] }
        for whole in line.runs where whole.column < columns {
            let style = styles.indices.contains(whole.style) ? styles[whole.style] : TerminalStyle()
            let (styleFg, styleBg) = theme.colors(for: style)
            for run in cuts.isEmpty ? [whole] : Self.split(whole, at: cuts) {
                var fg = styleFg, bg = styleBg ?? colours.background
                if let selection, selection.contains(run.column) {
                    fg = colours.selectionText ?? bg
                    bg = colours.selection ?? styleFg
                } else if let selected, selected.contains(run.column), let fill = colours.selection {
                    bg = fill
                }
                // Minimum Contrast before faint (§5), and never for the cursor's own colours.
                var plain = fg, shown = override ?? contrast.color(fg, against: bg, minimum: minimumContrast)
                if override == nil, style.flags.contains(.faint) {
                    shown = shown.copy(alpha: 0.55) ?? shown
                    plain = plain.copy(alpha: 0.55) ?? plain
                }
                if override != nil { plain = shown }
                if !style.flags.contains(.invisible) {
                    drawGlyphs(run, face: face(for: style), color: shown, plain: plain, y: y, inset: inset,
                               columns: columns, in: ctx)
                }
                drawDecorations(run, style: style, theme: theme, color: shown, y: y, inset: inset, columns: columns,
                                in: ctx)
            }
        }
    }

    /// Fills a line's selected columns: in the theme's selection colour, or, when it has none, in each cell's own
    /// foreground, its text then drawn in its background (09-LOOKS.md §4.1).
    func drawSelection(_ line: TerminalLine, styles: [TerminalStyle], theme: TerminalTheme, columns selected: Range<Int>,
                       y: CGFloat, inset: CGFloat, in ctx: CGContext) {
        guard !selected.isEmpty else { return }
        func fill(_ range: Range<Int>, _ colour: CGColor) {
            ctx.setFillColor(colour)
            ctx.fill(CGRect(x: columnX(range.lowerBound, inset: inset), y: y,
                            width: CGFloat(range.count) * cellWidth, height: cellHeight))
        }
        if let colour = theme.colors.selection {
            fill(selected, colour)
            return
        }
        fill(selected, theme.colors.foreground)
        for run in line.runs {
            let range = run.column..<(run.column + run.columns)
            let overlap = range.clamped(to: selected)
            guard !overlap.isEmpty else { continue }
            let style = styles.indices.contains(run.style) ? styles[run.style] : TerminalStyle()
            fill(overlap, theme.colors(for: style).0)
        }
    }

    /// `run` cut at `columns` that fall inside it on a cell's edge; a cluster is one cell and never cut.
    static func split(_ run: TerminalRun, at columns: [Int]) -> [TerminalRun] {
        guard !run.cluster, run.cells > 1 else { return [run] }
        let step = run.wide ? 2 : 1
        let cuts = Set(columns.compactMap { c -> Int? in
            let k = c - run.column
            return k > 0 && k < run.columns && k % step == 0 ? k / step : nil
        }).sorted()
        let scalars = Array(run.text.unicodeScalars)
        guard !cuts.isEmpty, scalars.count == run.cells else { return [run] }
        var pieces: [TerminalRun] = []
        var start = 0
        for cut in cuts + [run.cells] {
            var text = String.UnicodeScalarView()
            text.append(contentsOf: scalars[start..<cut])
            pieces.append(TerminalRun(text: String(text), style: run.style, wide: run.wide, cluster: false,
                                      column: run.column + start * step, cells: cut - start))
            start = cut
        }
        return pieces
    }

    /// `plain` is the colour before Minimum Contrast, for the drawn characters it never touches (block elements, Legacy
    /// Computing, filled Powerline separators; 09-LOOKS.md §5).
    private func drawGlyphs(_ run: TerminalRun, face: Int, color: CGColor, plain: CGColor, y: CGFloat, inset: CGFloat,
                            columns: Int, in ctx: CGContext) {
        let text = run.text
        guard !text.allSatisfy({ $0 == " " }) else { return }
        let font = fonts[face]
        let step = run.wide ? 2 : 1
        // The text to shape, the cell of each of its UTF-16 offsets, the fallback fonts by range, and the characters
        // drawn as shapes. A drawn character is replaced by as many spaces as its UTF-16 length — two for Legacy
        // Computing's surrogate pairs — so every offset after it still maps to its cell (09-LOOKS.md §3.4).
        var shaped = String.UnicodeScalarView()
        var cellOfOffset = [Int](repeating: 0, count: text.utf16.count + 1)
        var fallbackRanges: [(range: CFRange, font: CTFont)] = []
        var drawn: [(cell: Int, scalar: Unicode.Scalar)] = []
        // A cluster takes the fallback of its first scalar, so old Hangul's jamo compose in one font (§3.2).
        let clusterFallback = run.cluster ? text.unicodeScalars.first.flatMap { fallbacks.font(for: $0, face: face) }
            : nil
        var offset = 0, cell = 0
        for scalar in text.unicodeScalars {
            let n = scalar.utf16.count
            if !run.cluster {
                for k in 0..<n { cellOfOffset[offset + k] = cell }
            }
            if !run.cluster && TerminalDrawnCharacters.isDrawn(scalar) {
                drawn.append((cell, scalar))
                for _ in 0..<n { shaped.append(" ") }
            } else {
                shaped.append(scalar)
                if let fallback = run.cluster ? clusterFallback : fallbacks.font(for: scalar, face: face) {
                    fallbackRanges.append((CFRange(location: offset, length: n), fallback.font))
                }
            }
            offset += n
            cell += 1
        }
        drawShapes(drawn, run: run, color: color, plain: plain, y: y, inset: inset, columns: columns, in: ctx)
        let shapedText = String(shaped)
        guard !shapedText.allSatisfy({ $0 == " " }) else { return }
        let attributed = CFAttributedStringCreateMutable(nil, 0)!
        CFAttributedStringReplaceString(attributed, CFRange(location: 0, length: 0), shapedText as CFString)
        CFAttributedStringSetAttribute(attributed, CFRange(location: 0, length: CFAttributedStringGetLength(attributed)),
                                       kCTFontAttributeName, font)
        for (range, fallback) in fallbackRanges {
            CFAttributedStringSetAttribute(attributed, range, kCTFontAttributeName, fallback)
        }
        let ctLine = CTLineCreateWithAttributedString(attributed)
        let glyphRuns = CTLineGetGlyphRuns(ctLine) as! [CTRun]
        ctx.saveGState()
        ctx.setFillColor(color)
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
            // The glyphs' scale and baseline: the chosen font and the faces sized for the cell as they are; another
            // wide font shrunk to its two cells when wider; a narrow fallback glyph — an icon, LastResort's box —
            // fitted to its one cell, and an icon centred on the cell's middle rather than its baseline (§3.2).
            let name = CTFontCopyPostScriptName(runFont) as String
            var scale: CGFloat = 1
            var baseline = y + ascent
            if fallbacks.sizedNames.contains(name) {
                baseline -= fallbacks.raise(of: runFont)
            } else if !fontNames.contains(name) {
                if run.wide {
                    scale = wideScale(runFont, advances: advances)
                } else {
                    var bounds = [CGRect](repeating: .zero, count: count)
                    let box = CTFontGetBoundingRectsForGlyphs(runFont, .horizontal, glyphs, &bounds, count)
                    let widest = max(advances.map(\.width).max() ?? 0, bounds.map(\.maxX).max() ?? 0)
                    scale = Self.narrowScale(widest: widest, height: box.height, cellWidth: cellWidth,
                                             cellHeight: cellHeight)
                    if fallbacks.isSymbols(runFont) || scale < 1 {
                        baseline = y + cellHeight / 2 + box.midY * scale
                    }
                }
            }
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

    /// Fills the shapes of the characters drawn rather than taken from a font, each in its cell, in the run's colour
    /// (a shade at its alpha of it); a cell past `columns` is not drawn.
    private func drawShapes(_ drawn: [(cell: Int, scalar: Unicode.Scalar)], run: TerminalRun, color: CGColor,
                            plain: CGColor, y: CGFloat, inset: CGFloat, columns: Int, in ctx: CGContext) {
        guard !drawn.isEmpty else { return }
        let step = run.wide ? 2 : 1
        let size = CGSize(width: CGFloat(step) * cellWidth, height: cellHeight)
        for (cell, scalar) in drawn {
            let column = run.column + cell * step
            guard column < columns,
                  let shape = drawnShapes.shape(scalar, size: size, thickness: lineThickness, pixel: pixel) else {
                continue
            }
            ctx.saveGState()
            ctx.translateBy(x: columnX(column, inset: inset), y: y)
            let base = TerminalDrawnCharacters.takesContrast(scalar) ? color : plain
            ctx.setFillColor(shape.alpha < 1 ? (base.copy(alpha: base.alpha * shape.alpha) ?? base) : base)
            ctx.addPath(shape.path)
            ctx.fillPath()
            ctx.restoreGState()
        }
    }

    /// The scale of a narrow run's fallback glyphs: 1, or less when the widest is wider than its cell or the run is
    /// taller than it — an icon of the symbols font, LastResort's box, AppleBraille's dots spilled over their
    /// neighbours before (§3.2).
    static func narrowScale(widest: CGFloat, height: CGFloat, cellWidth: CGFloat, cellHeight: CGFloat) -> CGFloat {
        var scale: CGFloat = 1
        if widest > cellWidth, widest > 0 { scale = min(scale, cellWidth / widest) }
        if height > cellHeight, height > 0 { scale = min(scale, cellHeight / height) }
        return scale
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
        let under = line.runs.first { $0.column <= cursor.column && cursor.column < $0.column + $0.columns }
        let wide = under?.wide ?? false
        let rect = CGRect(x: columnX(cursor.column, inset: inset), y: y,
                          width: cellWidth * (wide ? 2 : 1), height: cellHeight)
        // A theme without a cursor colour draws it in the cell's own foreground, its character in the cell's own
        // background (09-LOOKS.md §4.1).
        let style = under.flatMap { styles.indices.contains($0.style) ? styles[$0.style] : nil } ?? TerminalStyle()
        let (cellFg, cellBg) = theme.colors(for: style)
        let colour = theme.colors.cursor ?? cellFg
        let text = theme.colors.cursorText ?? (theme.colors.cursor == nil ? cellBg ?? theme.colors.background
                                                                          : theme.colors.background)
        ctx.saveGState()
        ctx.setFillColor(colour)
        ctx.setStrokeColor(colour)
        switch cursor.shape {
        case .bar:
            ctx.fill(CGRect(x: rect.minX, y: rect.minY, width: max(1.5, cellWidth / 7), height: rect.height))
        case .underline:
            ctx.fill(CGRect(x: rect.minX, y: rect.maxY - 2, width: rect.width, height: 2))
        case .block:
            if focused {
                ctx.fill(rect)
                ctx.clip(to: rect)
                drawText(line, styles: styles, theme: theme, y: y, inset: inset, columns: columns, override: text,
                         cursor: cursor.column, in: ctx)
            } else {
                ctx.setLineWidth(1)
                ctx.stroke(rect.insetBy(dx: 0.5, dy: 0.5))
            }
        }
        ctx.restoreGState()
    }

    /// Draws input-method text at the cursor, over the grid, on the default background: underlined while it is being
    /// composed; plain once committed, while it waits for the program's echo (TerminalViewCore's `unechoed`).
    func drawMarkedText(_ text: String, at cursor: TerminalCursor, underlined: Bool = true, theme: TerminalTheme,
                        y: CGFloat, inset: CGFloat, in ctx: CGContext) {
        guard !text.isEmpty else { return }
        let cells = TerminalWidth.of(text)
        let rect = CGRect(x: columnX(cursor.column, inset: inset), y: y, width: CGFloat(cells) * cellWidth,
                          height: cellHeight)
        ctx.saveGState()
        ctx.setFillColor(theme.colors.background)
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
        guard underlined else {
            ctx.restoreGState()
            return
        }
        ctx.setStrokeColor(theme.colors.foreground)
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

    /// The columns `text` takes.
    static func of(_ text: String) -> Int {
        text.unicodeScalars.reduce(0) { $0 + of($1) }
    }
}
