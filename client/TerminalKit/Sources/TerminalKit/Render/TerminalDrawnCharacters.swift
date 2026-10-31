//
//  @file        TerminalDrawnCharacters.swift
//  @description The characters the renderer draws itself rather than taking from a font (Docs/design/09-LOOKS.md
//               §3.4): box drawing, block elements, Powerline separators, braille and Legacy Computing's sextants,
//               wedges and eighths. Tells which scalars are drawn, whether Minimum Contrast may change their colour
//               (§5), and gives the shape to fill for one cell; plus the cache a renderer keeps of those shapes.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  Coordinates are the renderer's: a cell at the origin, y down, in points. Every shape is a path to fill with the
//  run's colour (at `DrawnShape.alpha`, which is 1 but for the shades), so the cursor's inverse pass and faint apply to
//  it as to text. These characters are drawn because they must meet their neighbours: a font's box lines stop short of
//  the cell or overrun it, and its Powerline arrows are drawn at its own height, not the cell's.
//
//  - `pixel` is one device pixel in points (1 / scale). Straight edges fall on multiples of it, and every glyph puts
//    the same edge at the same place (the centre line of `─` is where `│`, `┼` and `╭` put theirs), so lines in two
//    cells meet without a seam or a step. The cell's own size is a whole number of pixels (TerminalRenderer).
//  - `thickness` is the light line's weight in points, the underline's (`max(1, round(fontSize / 13))`); heavy lines
//    are twice it, and a double line is two light lines with a light line's gap between them. Bold does not thicken
//    them: light and heavy are the code point's.
//  - Box drawing's lines and junctions come from one table of the four arms' weights (`boxArms`), made from the
//    Unicode names, so that every junction — light, heavy, double, and their mixes — follows the same rules of where
//    each arm stops. Dashes, arcs and diagonals are drawn on their own.
//  - Paths are filled with the non-zero rule (CoreGraphics' default). Parts of a shape that overlap are rectangles of
//    one orientation or are joined with `CGPath.union`, so no overlap cancels out.
//

import CoreGraphics

/// A drawn character's shape in one cell: the path to fill, and the alpha to fill it at with the run's colour.
struct DrawnShape {
    let path: CGPath
    /// 1, but for the shades ░ ▒ ▓ (0.25, 0.5, 0.75).
    let alpha: CGFloat
}

enum TerminalDrawnCharacters {
    /// Whether `scalar` is drawn by the renderer rather than taken from a font.
    static func isDrawn(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2500...0x259F, 0x2800...0x28FF, 0xE0B0...0xE0BF, 0x1FB00...0x1FB8B: true
        default: false
        }
    }

    /// Whether Minimum Contrast may adjust its colour (09-LOOKS.md §5). Box drawing and braille are lines and dots
    /// drawn like text, so they take it. Block elements and Legacy Computing never do: programs such as chafa, timg
    /// and viu draw pictures with them whose foreground and background are both a pixel's colour, and pushing one
    /// away from the other puts noise and bands into the picture. Powerline's filled separators do not either: their
    /// colour is the neighbouring segment's background, and changed it would no longer meet that segment; its thin
    /// separators (U+E0B1, E0B3, E0B5, E0B7 and the slanted lines) are lines drawn on one segment, like box drawing.
    static func takesContrast(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x2500...0x257F, 0x2800...0x28FF: true
        case 0xE0B0...0xE0BF: scalar.value & 1 == 1
        default: false
        }
    }

    /// A sextant's cells, as bits 0–5 for BLOCK SEXTANT-1 … -6: 1 and 2 the top row, left and right, 3 and 4 the
    /// middle, 5 and 6 the bottom. Unicode orders the sextants by their bits, 1 to 62, leaving out those that Block
    /// Elements already has: none and all six (space and █), 1-3-5 (▌, 21) and 2-4-6 (▐, 42).
    static func sextantBits(_ v: UInt32) -> UInt8 {
        var bits = v - 0x1FB00 + 1
        if bits >= 21 { bits += 1 }
        if bits >= 42 { bits += 1 }
        return UInt8(bits)
    }

    /// The shape of `scalar` in a cell of `size` (points) at the origin, y down, lines `thickness` thick, edges on
    /// multiples of `pixel` so neighbouring cells meet without seams; nil when the scalar is not drawn.
    static func shape(_ scalar: Unicode.Scalar, size: CGSize, thickness: CGFloat, pixel: CGFloat) -> DrawnShape? {
        guard size.width > 0, size.height > 0, pixel > 0 else { return nil }
        let cell = Cell(size: size, thickness: thickness, pixel: pixel)
        let v = scalar.value
        switch v {
        case 0x2500...0x257F: return DrawnShape(path: cell.box(v), alpha: 1)
        case 0x2591...0x2593:
            // The design wants shades as a fill of the foreground at 25, 50 and 75 % (09-LOOKS.md §3.4), not a
            // pattern of dots: a dot pattern beats against the pixel grid and changes with the cell's size.
            return DrawnShape(path: CGPath(rect: cell.bounds, transform: nil), alpha: CGFloat(v - 0x2590) / 4)
        case 0x2580...0x259F: return DrawnShape(path: cell.block(v), alpha: 1)
        case 0x2800...0x28FF: return DrawnShape(path: cell.braille(UInt8(v - 0x2800)), alpha: 1)
        case 0xE0B0...0xE0BF: return DrawnShape(path: cell.powerline(v), alpha: 1)
        case 0x1FB00...0x1FB8B: return DrawnShape(path: cell.legacy(v), alpha: 1)
        default: return nil
        }
    }
}

/// The shapes a renderer has made, by scalar, cell size, line thickness and pixel size. A renderer owns one and uses
/// it from the thread it draws on; it is not shared, so it needs no lock.
final class TerminalDrawnShapeCache {
    private struct Key: Hashable {
        let scalar: UInt32
        let width: CGFloat
        let height: CGFloat
        let thickness: CGFloat
        let pixel: CGFloat
    }

    /// Past this many shapes the cache starts over. A renderer has one cell size, so its keys differ only by scalar
    /// and by scale (a window moved to another screen, the fit-to-screen zoom); the bound only keeps a long session
    /// of zooming from holding every size it went through.
    static let limit = 4096

    private var shapes: [Key: DrawnShape] = [:]

    init() {}

    /// The number of shapes held.
    var count: Int { shapes.count }

    /// `TerminalDrawnCharacters.shape`, made once per key.
    func shape(_ scalar: Unicode.Scalar, size: CGSize, thickness: CGFloat, pixel: CGFloat) -> DrawnShape? {
        let key = Key(scalar: scalar.value, width: size.width, height: size.height, thickness: thickness, pixel: pixel)
        if let shape = shapes[key] { return shape }
        guard let shape = TerminalDrawnCharacters.shape(scalar, size: size, thickness: thickness, pixel: pixel) else {
            return nil
        }
        if shapes.count >= Self.limit { shapes.removeAll(keepingCapacity: true) }
        shapes[key] = shape
        return shape
    }
}

// MARK: - Geometry

/// A box-drawing arm's weight.
private enum Weight: UInt8 {
    case none = 0, light, heavy, double
}

/// One cell's measures, snapped to its pixels, and the shapes drawn in it.
private struct Cell {
    let w: CGFloat
    let h: CGFloat
    let pixel: CGFloat
    /// The light and heavy line weights, whole pixels; heavy is at least a pixel more than light.
    let light: CGFloat
    let heavy: CGFloat

    init(size: CGSize, thickness: CGFloat, pixel: CGFloat) {
        self.pixel = pixel
        w = size.width
        h = size.height
        let snap = { (v: CGFloat) in (v / pixel).rounded() * pixel }
        light = max(pixel, snap(thickness))
        heavy = max(light + pixel, snap(2 * thickness))
    }

    var bounds: CGRect { CGRect(x: 0, y: 0, width: w, height: h) }

    /// `v` on the nearest pixel edge.
    func snap(_ v: CGFloat) -> CGFloat { (v / pixel).rounded() * pixel }

    /// The rectangle between two corners given as fractions of the cell, its edges snapped.
    func fraction(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
        rect(snap(x0 * w), snap(y0 * h), snap(x1 * w), snap(y1 * h))
    }

    func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
        CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    /// A stroked path's outline, `width` thick with butt ends, cut to the cell so it never paints a neighbour.
    func stroke(_ path: CGPath, width: CGFloat) -> CGPath {
        path.copy(strokingWithWidth: width, lineCap: .butt, lineJoin: .miter, miterLimit: 10)
            .intersection(CGPath(rect: bounds, transform: nil))
    }

    // MARK: Box drawing

    /// Where a vertical line of each weight lies (its left and right edges) and a horizontal one (its top and
    /// bottom). A double line's two strokes lie a light line's width either side of the light line, so `║` and `│`
    /// share a centre.
    private var vLight: (CGFloat, CGFloat) { let x = snap((w - light) / 2); return (x, x + light) }
    private var vHeavy: (CGFloat, CGFloat) { let x = snap((w - heavy) / 2); return (x, x + heavy) }
    private var hLight: (CGFloat, CGFloat) { let y = snap((h - light) / 2); return (y, y + light) }
    private var hHeavy: (CGFloat, CGFloat) { let y = snap((h - heavy) / 2); return (y, y + heavy) }

    func box(_ v: UInt32) -> CGPath {
        switch v {
        case 0x2504...0x250B:
            // Triple (2504–2507) and quadruple (2508–250B) dashes, each pair light then heavy, horizontal then
            // vertical.
            let i = v - 0x2504
            return dashes(count: i < 4 ? 3 : 4, heavy: i & 1 == 1, vertical: i & 2 == 2)
        case 0x254C...0x254F:
            let i = v - 0x254C
            return dashes(count: 2, heavy: i & 1 == 1, vertical: i & 2 == 2)
        case 0x256D...0x2570: return arc(v)
        case 0x2571...0x2573: return diagonal(v)
        default: break
        }
        let arms = boxArms[Int(v - 0x2500)]
        return junction(up: Weight(rawValue: arms & 3)!, right: Weight(rawValue: arms >> 2 & 3)!,
                        down: Weight(rawValue: arms >> 4 & 3)!, left: Weight(rawValue: arms >> 6 & 3)!)
    }

    /// Lines from the cell's edge centres to its middle, joined. Each arm runs from its edge to where it meets the
    /// lines across it: through them when it carries on straight (`┼`, `╪`) or when they turn away on one side only
    /// (`┘`, `╛`, so the corner is closed); to their near side when they cross it and it ends there (`┴`, `╧`).
    /// Heavy lines across it are always covered, so a light and a heavy line meet without a notch. Double arms end
    /// their inner stroke at the other double's inner stroke, so `╔`, `╦` and `╬` keep their gaps.
    private func junction(up: Weight, right: Weight, down: Weight, left: Weight) -> CGPath {
        let (vll, vlr) = vLight, (vhl, vhr) = vHeavy
        let (hlt, hlb) = hLight, (hht, hhb) = hHeavy
        let vdl = vll - light, vdr = vlr + light
        let hdt = hlt - light, hdb = hlb + light

        let horizontalDouble = left == .double || right == .double
        let verticalDouble = up == .double || down == .double
        let upBottom: CGFloat =
            if left == .heavy || right == .heavy { hhb }
            else if up == down || left != right { horizontalDouble ? hdb : hlb }
            else if left == .none { hlb }
            else { hlt }
        let downTop: CGFloat =
            if left == .heavy || right == .heavy { hht }
            else if up == down || left != right { horizontalDouble ? hdt : hlt }
            else if left == .none { hlt }
            else { hlb }
        let leftRight: CGFloat =
            if up == .heavy || down == .heavy { vhr }
            else if left == right || up != down { verticalDouble ? vdr : vlr }
            else if up == .none { vlr }
            else { vll }
        let rightLeft: CGFloat =
            if up == .heavy || down == .heavy { vhl }
            else if left == right || up != down { verticalDouble ? vdl : vll }
            else if up == .none { vll }
            else { vlr }

        var rects: [CGRect] = []
        switch up {
        case .none: break
        case .light: rects.append(rect(vll, 0, vlr, upBottom))
        case .heavy: rects.append(rect(vhl, 0, vhr, upBottom))
        case .double:
            rects.append(rect(vdl, 0, vll, left == .double ? hlt : upBottom))
            rects.append(rect(vlr, 0, vdr, right == .double ? hlt : upBottom))
        }
        switch down {
        case .none: break
        case .light: rects.append(rect(vll, downTop, vlr, h))
        case .heavy: rects.append(rect(vhl, downTop, vhr, h))
        case .double:
            rects.append(rect(vdl, left == .double ? hlb : downTop, vll, h))
            rects.append(rect(vlr, right == .double ? hlb : downTop, vdr, h))
        }
        switch left {
        case .none: break
        case .light: rects.append(rect(0, hlt, leftRight, hlb))
        case .heavy: rects.append(rect(0, hht, leftRight, hhb))
        case .double:
            rects.append(rect(0, hdt, up == .double ? vll : leftRight, hlt))
            rects.append(rect(0, hlb, down == .double ? vll : leftRight, hdb))
        }
        switch right {
        case .none: break
        case .light: rects.append(rect(rightLeft, hlt, w, hlb))
        case .heavy: rects.append(rect(rightLeft, hht, w, hhb))
        case .double:
            rects.append(rect(up == .double ? vlr : rightLeft, hdt, w, hlt))
            rects.append(rect(down == .double ? vlr : rightLeft, hlb, w, hdb))
        }
        let path = CGMutablePath()
        path.addRects(rects)
        return path
    }

    /// `count` dashes across the cell, each with half a gap at either end, so that a row of them keeps one rhythm
    /// across cells.
    private func dashes(count: Int, heavy isHeavy: Bool, vertical: Bool) -> CGPath {
        let length = vertical ? h : w
        let weight = isHeavy ? heavy : light
        let step = length / CGFloat(count)
        let gap = max(pixel, snap(step / 3))
        let across = snap(((vertical ? w : h) - weight) / 2)
        let path = CGMutablePath()
        for i in 0..<count {
            let start = snap(CGFloat(i) * step + gap / 2)
            let end = max(start + pixel, snap(CGFloat(i + 1) * step - gap / 2))
            path.addRect(vertical ? rect(across, start, across + weight, end) : rect(start, across, end, across + weight))
        }
        return path
    }

    /// `╭ ╮ ╯ ╰`: a quarter circle between two edge centres, straight where the cell is longer than the circle, on the
    /// light lines' centres so it meets `─` and `│` exactly.
    private func arc(_ v: UInt32) -> CGPath {
        let cx = vLight.0 + light / 2, cy = hLight.0 + light / 2
        let radius = min(cx, w - cx, cy, h - cy)
        let fromBottom = v == 0x256D || v == 0x256E // ╭ ╮ come up from the bottom edge; ╯ ╰ down from the top.
        let toRight = v == 0x256D || v == 0x2570 // ╭ ╰ go on to the right edge; ╮ ╯ to the left.
        let path = CGMutablePath()
        path.move(to: CGPoint(x: cx, y: fromBottom ? h : 0))
        path.addArc(tangent1End: CGPoint(x: cx, y: cy), tangent2End: CGPoint(x: toRight ? w : 0, y: cy), radius: radius)
        path.addLine(to: CGPoint(x: toRight ? w : 0, y: cy))
        return stroke(path, width: light)
    }

    /// `╱ ╲ ╳`: corner to corner, so a run of them is one unbroken line.
    private func diagonal(_ v: UInt32) -> CGPath {
        let rising = CGMutablePath() // ╱: upper right to lower left
        rising.move(to: CGPoint(x: w, y: 0))
        rising.addLine(to: CGPoint(x: 0, y: h))
        let falling = CGMutablePath() // ╲: upper left to lower right
        falling.move(to: .zero)
        falling.addLine(to: CGPoint(x: w, y: h))
        switch v {
        case 0x2571: return stroke(rising, width: light)
        case 0x2572: return stroke(falling, width: light)
        default: return stroke(rising, width: light).union(stroke(falling, width: light))
        }
    }

    // MARK: Block elements

    func block(_ v: UInt32) -> CGPath {
        let path = CGMutablePath()
        switch v {
        case 0x2580: path.addRect(fraction(0, 0, 1, 0.5)) // ▀ upper half
        case 0x2581...0x2588: path.addRect(fraction(0, 1 - CGFloat(v - 0x2580) / 8, 1, 1)) // ▁ … █ lower eighths
        case 0x2589...0x258F: path.addRect(fraction(0, 0, CGFloat(0x2590 - v) / 8, 1)) // ▉ … ▏ left eighths
        case 0x2590: path.addRect(fraction(0.5, 0, 1, 1)) // ▐ right half
        case 0x2594: path.addRect(fraction(0, 0, 1, 1.0 / 8)) // ▔ upper eighth
        case 0x2595: path.addRect(fraction(7.0 / 8, 0, 1, 1)) // ▕ right eighth
        default:
            // ▖ … ▟: quadrants, as bits upper left 1, upper right 2, lower left 4, lower right 8.
            let quadrants: [UInt8] = [4, 8, 1, 13, 9, 7, 11, 2, 6, 14]
            let bits = quadrants[Int(v - 0x2596)]
            for i in 0..<4 where bits & (1 << i) != 0 {
                let x = CGFloat(i % 2) / 2, y = CGFloat(i / 2) / 2
                path.addRect(fraction(x, y, x + 0.5, y + 0.5))
            }
        }
        return path
    }

    // MARK: Braille

    /// Eight dots in a two-by-four grid. Bits 0–7 are dots 1–8: dots 1, 2, 3 and 7 are the left column from the top,
    /// 4, 5, 6 and 8 the right.
    func braille(_ bits: UInt8) -> CGPath {
        let places: [(column: Int, row: Int)] = [(0, 0), (0, 1), (0, 2), (1, 0), (1, 1), (1, 2), (0, 3), (1, 3)]
        let columnWidth = w / 2, rowHeight = h / 4
        let diameter = max(pixel, snap(min(columnWidth, rowHeight) * 0.6))
        let path = CGMutablePath()
        for (bit, place) in places.enumerated() where bits & (1 << bit) != 0 {
            let x = snap((CGFloat(place.column) + 0.5) * columnWidth - diameter / 2)
            let y = snap((CGFloat(place.row) + 0.5) * rowHeight - diameter / 2)
            path.addEllipse(in: CGRect(x: x, y: y, width: diameter, height: diameter))
        }
        return path
    }

    // MARK: Powerline

    /// Powerline's separators and Powerline Extra's (Nerd Fonts' glyph names in brackets), filling the cell's height.
    func powerline(_ v: UInt32) -> CGPath {
        let path = CGMutablePath()
        let middle = h / 2
        func polygon(_ points: [CGPoint]) -> CGPath {
            path.addLines(between: points)
            path.closeSubpath()
            return path
        }
        func line(_ points: [CGPoint]) -> CGPath {
            path.addLines(between: points)
            return stroke(path, width: light)
        }
        /// Half an ellipse whose flat side is the cell's left (`facingRight`) or right edge; inset by half the line's
        /// width when it is stroked, so the stroke stays whole inside the cell.
        func halfEllipse(facingRight: Bool, inset: CGFloat) -> CGPath {
            let transform = CGAffineTransform(translationX: facingRight ? 0 : w, y: middle)
                .scaledBy(x: w - inset, y: middle - inset)
            path.addArc(center: .zero, radius: 1, startAngle: facingRight ? -.pi / 2 : .pi / 2,
                        endAngle: facingRight ? .pi / 2 : 3 * .pi / 2, clockwise: false, transform: transform)
            return path
        }
        switch v {
        case 0xE0B0: return polygon([.zero, CGPoint(x: w, y: middle), CGPoint(x: 0, y: h)]) // ▶ [pl-left_hard_divider]
        case 0xE0B1: return line([.zero, CGPoint(x: w, y: middle), CGPoint(x: 0, y: h)]) // > [pl-left_soft_divider]
        case 0xE0B2: return polygon([CGPoint(x: w, y: 0), CGPoint(x: 0, y: middle), CGPoint(x: w, y: h)]) // ◀ [pl-right_hard_divider]
        case 0xE0B3: return line([CGPoint(x: w, y: 0), CGPoint(x: 0, y: middle), CGPoint(x: w, y: h)]) // < [pl-right_soft_divider]
        case 0xE0B4: // Solid half circle bulging right [ple-right_half_circle_thick].
            let p = halfEllipse(facingRight: true, inset: 0)
            path.closeSubpath()
            return p
        case 0xE0B5: return stroke(halfEllipse(facingRight: true, inset: light / 2), width: light) // [ple-right_half_circle_thin]
        case 0xE0B6: // Solid half circle bulging left [ple-left_half_circle_thick].
            let p = halfEllipse(facingRight: false, inset: 0)
            path.closeSubpath()
            return p
        case 0xE0B7: return stroke(halfEllipse(facingRight: false, inset: light / 2), width: light) // [ple-left_half_circle_thin]
        case 0xE0B8: return polygon([.zero, CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]) // ◣ [ple-lower_left_triangle]
        case 0xE0BA: return polygon([CGPoint(x: w, y: 0), CGPoint(x: w, y: h), CGPoint(x: 0, y: h)]) // ◢ [ple-lower_right_triangle]
        case 0xE0BC: return polygon([.zero, CGPoint(x: w, y: 0), CGPoint(x: 0, y: h)]) // ◤ [ple-upper_left_triangle]
        case 0xE0BE: return polygon([.zero, CGPoint(x: w, y: 0), CGPoint(x: w, y: h)]) // ◥ [ple-upper_right_triangle]
        case 0xE0B9, 0xE0BF: return line([.zero, CGPoint(x: w, y: h)]) // \ [ple-backslash_separator, …_redundant]
        default: return line([CGPoint(x: 0, y: h), CGPoint(x: w, y: 0)]) // E0BB, E0BD: / [ple-forwardslash_separator, …_redundant]
        }
    }

    // MARK: Legacy Computing

    func legacy(_ v: UInt32) -> CGPath {
        switch v {
        case 0x1FB00...0x1FB3B: return sextant(TerminalDrawnCharacters.sextantBits(v))
        case 0x1FB3C...0x1FB67: return wedge(wedges[Int(v - 0x1FB3C)])
        case 0x1FB68...0x1FB6F: return triangular(v)
        default: return eighths(v)
        }
    }

    private func sextant(_ bits: UInt8) -> CGPath {
        let path = CGMutablePath()
        for i in 0..<6 where bits & (1 << i) != 0 {
            let x = CGFloat(i % 2) / 2, y = CGFloat(i / 2) / 3
            path.addRect(fraction(x, y, x + 0.5, y + 1.0 / 3))
        }
        return path
    }

    /// The points the smooth mosaics' diagonals join, on the sextants' grid: the cell's corners, its top and bottom
    /// centres, and its sides at a third and two thirds of its height.
    fileprivate enum Point {
        case upperLeft, upperCentre, upperRight
        case upperMiddleLeft, upperMiddleRight, lowerMiddleLeft, lowerMiddleRight
        case lowerLeft, lowerCentre, lowerRight

        var fraction: (x: CGFloat, y: CGFloat) {
            switch self {
            case .upperLeft: (0, 0)
            case .upperCentre: (0.5, 0)
            case .upperRight: (1, 0)
            case .upperMiddleLeft: (0, 1.0 / 3)
            case .upperMiddleRight: (1, 1.0 / 3)
            case .lowerMiddleLeft: (0, 2.0 / 3)
            case .lowerMiddleRight: (1, 2.0 / 3)
            case .lowerLeft: (0, 1)
            case .lowerCentre: (0.5, 1)
            case .lowerRight: (1, 1)
            }
        }
    }

    /// A smooth mosaic, "<corner> BLOCK DIAGONAL <from> TO <to>": the part of the cell on `corner`'s side of the line
    /// from `from` to `to`.
    fileprivate struct Wedge {
        let corner: Point
        let from: Point
        let to: Point
        init(_ corner: Point, _ from: Point, _ to: Point) {
            self.corner = corner
            self.from = from
            self.to = to
        }
    }

    /// The cell's square cut by the wedge's line, keeping the corner's side. Both ends of the line are on the cell's
    /// edge and no corner a wedge names lies on its line, so the result's corners are grid points, which are snapped
    /// as the sextants' edges are and meet them.
    private func wedge(_ wedge: Wedge) -> CGPath {
        let a = wedge.from.fraction, b = wedge.to.fraction
        func side(_ p: (x: CGFloat, y: CGFloat)) -> CGFloat { (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x) }
        let keep = side(wedge.corner.fraction) > 0
        let square: [(x: CGFloat, y: CGFloat)] = [(0, 0), (1, 0), (1, 1), (0, 1)]
        var polygon: [(x: CGFloat, y: CGFloat)] = []
        for (i, p) in square.enumerated() {
            let q = square[(i + 1) % 4]
            let sp = side(p), sq = side(q)
            if sp == 0 || (sp > 0) == keep { polygon.append(p) }
            if sp != 0, sq != 0, (sp > 0) != (sq > 0) {
                let t = sp / (sp - sq)
                polygon.append((p.x + t * (q.x - p.x), p.y + t * (q.y - p.y)))
            }
        }
        return fill(polygon)
    }

    /// U+1FB68–1FB6F: the triangles between the cell's middle and one side, or the cell without one.
    private func triangular(_ v: UInt32) -> CGPath {
        let ul: (x: CGFloat, y: CGFloat) = (0, 0), ur: (x: CGFloat, y: CGFloat) = (1, 0)
        let lr: (x: CGFloat, y: CGFloat) = (1, 1), ll: (x: CGFloat, y: CGFloat) = (0, 1)
        let c: (x: CGFloat, y: CGFloat) = (0.5, 0.5)
        switch v {
        case 0x1FB68: return fill([ul, ur, lr, ll, c]) // upper and right and lower: all but the left triangle
        case 0x1FB69: return fill([ul, c, ur, lr, ll]) // left and lower and right: all but the upper
        case 0x1FB6A: return fill([ul, ur, c, lr, ll]) // upper and left and lower: all but the right
        case 0x1FB6B: return fill([ul, ur, lr, c, ll]) // left and upper and right: all but the lower
        case 0x1FB6C: return fill([ul, c, ll]) // left one quarter
        case 0x1FB6D: return fill([ul, ur, c]) // upper one quarter
        case 0x1FB6E: return fill([ur, lr, c]) // right one quarter
        default: return fill([ll, lr, c]) // 1FB6F: lower one quarter
        }
    }

    /// A polygon given in fractions of the cell, its corners snapped.
    private func fill(_ points: [(x: CGFloat, y: CGFloat)]) -> CGPath {
        let path = CGMutablePath()
        path.addLines(between: points.map { CGPoint(x: snap($0.x * w), y: snap($0.y * h)) })
        path.closeSubpath()
        return path
    }

    /// U+1FB70–1FB8B: one-eighth bars in the columns and rows Block Elements lacks, their combinations, and the
    /// upper and right fractions it lacks.
    private func eighths(_ v: UInt32) -> CGPath {
        let path = CGMutablePath()
        func column(_ n: Int) { path.addRect(fraction(CGFloat(n - 1) / 8, 0, CGFloat(n) / 8, 1)) } // n = 1 … 8
        func row(_ n: Int) { path.addRect(fraction(0, CGFloat(n - 1) / 8, 1, CGFloat(n) / 8)) }
        switch v {
        case 0x1FB70...0x1FB75: column(Int(v - 0x1FB70) + 2) // VERTICAL ONE EIGHTH BLOCK-2 … -7
        case 0x1FB76...0x1FB7B: row(Int(v - 0x1FB76) + 2) // HORIZONTAL ONE EIGHTH BLOCK-2 … -7
        case 0x1FB7C: column(1); row(8) // left and lower
        case 0x1FB7D: column(1); row(1) // left and upper
        case 0x1FB7E: column(8); row(1) // right and upper
        case 0x1FB7F: column(8); row(8) // right and lower
        case 0x1FB80: row(1); row(8) // upper and lower
        case 0x1FB81: row(1); row(3); row(5); row(8) // HORIZONTAL ONE EIGHTH BLOCK-1358
        case 0x1FB82...0x1FB86: // upper 2, 3, 5, 6 and 7 eighths
            path.addRect(fraction(0, 0, 1, CGFloat([2, 3, 5, 6, 7][Int(v - 0x1FB82)]) / 8))
        default: // 1FB87–1FB8B: right 2, 3, 5, 6 and 7 eighths
            path.addRect(fraction(1 - CGFloat([2, 3, 5, 6, 7][Int(v - 0x1FB87)]) / 8, 0, 1, 1))
        }
        return path
    }
}

// MARK: - Tables

/// Box drawing's arms for U+2500–257F, two bits each — up in bits 0–1, right 2–3, down 4–5, left 6–7 — as
/// `Weight`: 0 none, 1 light, 2 heavy, 3 double. Made from the characters' Unicode names ("DOWN LIGHT AND RIGHT
/// HEAVY", "VERTICAL SINGLE AND HORIZONTAL DOUBLE"); 0 marks the dashes, arcs and diagonals, drawn on their own.
private let boxArms: [UInt8] = [
    0x44, 0x88, 0x11, 0x22, 0x00, 0x00, 0x00, 0x00, // U+2500 ─ ━ │ ┃ ┄ ┅ ┆ ┇
    0x00, 0x00, 0x00, 0x00, 0x14, 0x18, 0x24, 0x28, // U+2508 ┈ ┉ ┊ ┋ ┌ ┍ ┎ ┏
    0x50, 0x90, 0x60, 0xA0, 0x05, 0x09, 0x06, 0x0A, // U+2510 ┐ ┑ ┒ ┓ └ ┕ ┖ ┗
    0x41, 0x81, 0x42, 0x82, 0x15, 0x19, 0x16, 0x25, // U+2518 ┘ ┙ ┚ ┛ ├ ┝ ┞ ┟
    0x26, 0x1A, 0x29, 0x2A, 0x51, 0x91, 0x52, 0x61, // U+2520 ┠ ┡ ┢ ┣ ┤ ┥ ┦ ┧
    0x62, 0x92, 0xA1, 0xA2, 0x54, 0x94, 0x58, 0x98, // U+2528 ┨ ┩ ┪ ┫ ┬ ┭ ┮ ┯
    0x64, 0xA4, 0x68, 0xA8, 0x45, 0x85, 0x49, 0x89, // U+2530 ┰ ┱ ┲ ┳ ┴ ┵ ┶ ┷
    0x46, 0x86, 0x4A, 0x8A, 0x55, 0x95, 0x59, 0x99, // U+2538 ┸ ┹ ┺ ┻ ┼ ┽ ┾ ┿
    0x56, 0x65, 0x66, 0x96, 0x5A, 0xA5, 0x69, 0x9A, // U+2540 ╀ ╁ ╂ ╃ ╄ ╅ ╆ ╇
    0xA9, 0xA6, 0x6A, 0xAA, 0x00, 0x00, 0x00, 0x00, // U+2548 ╈ ╉ ╊ ╋ ╌ ╍ ╎ ╏
    0xCC, 0x33, 0x1C, 0x34, 0x3C, 0xD0, 0x70, 0xF0, // U+2550 ═ ║ ╒ ╓ ╔ ╕ ╖ ╗
    0x0D, 0x07, 0x0F, 0xC1, 0x43, 0xC3, 0x1D, 0x37, // U+2558 ╘ ╙ ╚ ╛ ╜ ╝ ╞ ╟
    0x3F, 0xD1, 0x73, 0xF3, 0xDC, 0x74, 0xFC, 0xCD, // U+2560 ╠ ╡ ╢ ╣ ╤ ╥ ╦ ╧
    0x47, 0xCF, 0xDD, 0x77, 0xFF, 0x00, 0x00, 0x00, // U+2568 ╨ ╩ ╪ ╫ ╬ ╭ ╮ ╯
    0x00, 0x00, 0x00, 0x00, 0x40, 0x01, 0x04, 0x10, // U+2570 ╰ ╱ ╲ ╳ ╴ ╵ ╶ ╷
    0x80, 0x02, 0x08, 0x20, 0x48, 0x21, 0x84, 0x12, // U+2578 ╸ ╹ ╺ ╻ ╼ ╽ ╾ ╿
]

/// The smooth mosaics U+1FB3C–1FB67, from their Unicode names.
private let wedges: [Cell.Wedge] = [
    .init(.lowerLeft, .lowerMiddleLeft, .lowerCentre), // U+1FB3C
    .init(.lowerLeft, .lowerMiddleLeft, .lowerRight), // U+1FB3D
    .init(.lowerLeft, .upperMiddleLeft, .lowerCentre), // U+1FB3E
    .init(.lowerLeft, .upperMiddleLeft, .lowerRight), // U+1FB3F
    .init(.lowerLeft, .upperLeft, .lowerCentre), // U+1FB40
    .init(.lowerRight, .upperMiddleLeft, .upperCentre), // U+1FB41
    .init(.lowerRight, .upperMiddleLeft, .upperRight), // U+1FB42
    .init(.lowerRight, .lowerMiddleLeft, .upperCentre), // U+1FB43
    .init(.lowerRight, .lowerMiddleLeft, .upperRight), // U+1FB44
    .init(.lowerRight, .lowerLeft, .upperCentre), // U+1FB45
    .init(.lowerRight, .lowerMiddleLeft, .upperMiddleRight), // U+1FB46
    .init(.lowerRight, .lowerCentre, .lowerMiddleRight), // U+1FB47
    .init(.lowerRight, .lowerLeft, .lowerMiddleRight), // U+1FB48
    .init(.lowerRight, .lowerCentre, .upperMiddleRight), // U+1FB49
    .init(.lowerRight, .lowerLeft, .upperMiddleRight), // U+1FB4A
    .init(.lowerRight, .lowerCentre, .upperRight), // U+1FB4B
    .init(.lowerLeft, .upperCentre, .upperMiddleRight), // U+1FB4C
    .init(.lowerLeft, .upperLeft, .upperMiddleRight), // U+1FB4D
    .init(.lowerLeft, .upperCentre, .lowerMiddleRight), // U+1FB4E
    .init(.lowerLeft, .upperLeft, .lowerMiddleRight), // U+1FB4F
    .init(.lowerLeft, .upperCentre, .lowerRight), // U+1FB50
    .init(.lowerLeft, .upperMiddleLeft, .lowerMiddleRight), // U+1FB51
    .init(.upperRight, .lowerMiddleLeft, .lowerCentre), // U+1FB52
    .init(.upperRight, .lowerMiddleLeft, .lowerRight), // U+1FB53
    .init(.upperRight, .upperMiddleLeft, .lowerCentre), // U+1FB54
    .init(.upperRight, .upperMiddleLeft, .lowerRight), // U+1FB55
    .init(.upperRight, .upperLeft, .lowerCentre), // U+1FB56
    .init(.upperLeft, .upperMiddleLeft, .upperCentre), // U+1FB57
    .init(.upperLeft, .upperMiddleLeft, .upperRight), // U+1FB58
    .init(.upperLeft, .lowerMiddleLeft, .upperCentre), // U+1FB59
    .init(.upperLeft, .lowerMiddleLeft, .upperRight), // U+1FB5A
    .init(.upperLeft, .lowerLeft, .upperCentre), // U+1FB5B
    .init(.upperLeft, .lowerMiddleLeft, .upperMiddleRight), // U+1FB5C
    .init(.upperLeft, .lowerCentre, .lowerMiddleRight), // U+1FB5D
    .init(.upperLeft, .lowerLeft, .lowerMiddleRight), // U+1FB5E
    .init(.upperLeft, .lowerCentre, .upperMiddleRight), // U+1FB5F
    .init(.upperLeft, .lowerLeft, .upperMiddleRight), // U+1FB60
    .init(.upperLeft, .lowerCentre, .upperRight), // U+1FB61
    .init(.upperRight, .upperCentre, .upperMiddleRight), // U+1FB62
    .init(.upperRight, .upperLeft, .upperMiddleRight), // U+1FB63
    .init(.upperRight, .upperCentre, .lowerMiddleRight), // U+1FB64
    .init(.upperRight, .upperLeft, .lowerMiddleRight), // U+1FB65
    .init(.upperRight, .upperCentre, .lowerRight), // U+1FB66
    .init(.upperRight, .upperMiddleLeft, .lowerMiddleRight), // U+1FB67
]
