//
//  @file        TerminalDrawnCharactersTests.swift
//  @description The characters the renderer draws (TerminalDrawnCharacters.swift, Docs/design/09-LOOKS.md §3.4):
//               every code point of the ranges has a shape and nothing else is drawn; lines reach the cell's edges on
//               whole pixels, at several cell sizes and scales; heavy is twice light; braille's dots follow their
//               bits; sextants' and wedges' areas are what their names say; shades' alphas; which take Minimum
//               Contrast (§5); and the cache gives back what it made.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//

import CoreGraphics
import Testing
@testable import TerminalKit

/// Cells as a renderer makes them: whole device pixels, at scales 1, 2 and 3.
private let cells: [(size: CGSize, pixel: CGFloat)] = [
    (CGSize(width: 8, height: 17), 1),
    (CGSize(width: 8.5, height: 17.5), 0.5),
    (CGSize(width: 23.0 / 3, height: 49.0 / 3), 1.0 / 3),
]

private let ranges: [ClosedRange<UInt32>] = [0x2500...0x259F, 0x2800...0x28FF, 0xE0B0...0xE0BF, 0x1FB00...0x1FB8B]

private func scalar(_ v: UInt32) -> Unicode.Scalar { Unicode.Scalar(v)! }

private func shape(_ v: UInt32, _ size: CGSize = CGSize(width: 8, height: 17), thickness: CGFloat = 1,
                   pixel: CGFloat = 1) -> DrawnShape {
    TerminalDrawnCharacters.shape(scalar(v), size: size, thickness: thickness, pixel: pixel)!
}

private func box(_ v: UInt32, _ size: CGSize = CGSize(width: 8, height: 17), thickness: CGFloat = 1,
                 pixel: CGFloat = 1) -> CGRect {
    shape(v, size, thickness: thickness, pixel: pixel).path.boundingBoxOfPath
}

private func close(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-6 }

private func onPixel(_ v: CGFloat, _ pixel: CGFloat) -> Bool { close((v / pixel).rounded() * pixel, v) }

/// Every point a path's elements name.
private func points(_ path: CGPath) -> [CGPoint] {
    var points: [CGPoint] = []
    path.applyWithBlock { element in
        let e = element.pointee
        let n = switch e.type {
        case .moveToPoint, .addLineToPoint: 1
        case .addQuadCurveToPoint: 2
        case .addCurveToPoint: 3
        default: 0
        }
        for i in 0..<n { points.append(e.points[i]) }
    }
    return points
}

/// The number of subpaths (braille's dots).
private func subpaths(_ path: CGPath) -> Int {
    var count = 0
    path.applyWithBlock { if $0.pointee.type == .moveToPoint { count += 1 } }
    return count
}

/// The area of a path of straight lines whose subpaths do not overlap, by the shoelace formula.
private func area(_ path: CGPath) -> CGFloat {
    var total: CGFloat = 0
    var polygon: [CGPoint] = []
    func finish() {
        guard polygon.count > 2 else { polygon = []; return }
        var sum: CGFloat = 0
        for (i, p) in polygon.enumerated() {
            let q = polygon[(i + 1) % polygon.count]
            sum += p.x * q.y - q.x * p.y
        }
        total += abs(sum) / 2
        polygon = []
    }
    path.applyWithBlock { element in
        let e = element.pointee
        switch e.type {
        case .moveToPoint: finish(); polygon.append(e.points[0])
        case .addLineToPoint: polygon.append(e.points[0])
        default: break
        }
    }
    finish()
    return total
}

@Test func everyCodePointOfTheRangesIsDrawnAndHasAShapeInItsCell() {
    for range in ranges {
        for v in range {
            #expect(TerminalDrawnCharacters.isDrawn(scalar(v)), "U+\(String(v, radix: 16))")
            for cell in cells {
                guard let drawn = TerminalDrawnCharacters.shape(scalar(v), size: cell.size, thickness: 1,
                                                                pixel: cell.pixel) else {
                    Issue.record("U+\(String(v, radix: 16)) has no shape")
                    continue
                }
                // ⠀ (U+2800), braille with no dots, is drawn as nothing.
                if v == 0x2800 { #expect(drawn.path.isEmpty); continue }
                let bounds = drawn.path.boundingBoxOfPath
                #expect(!drawn.path.isEmpty && bounds.width > 0 && bounds.height > 0, "U+\(String(v, radix: 16))")
                #expect(bounds.minX > -1e-6 && bounds.minY > -1e-6 && bounds.maxX < cell.size.width + 1e-6
                    && bounds.maxY < cell.size.height + 1e-6, "U+\(String(v, radix: 16)) \(bounds)")
            }
        }
    }
}

@Test func nothingOutsideTheRangesIsDrawn() {
    let outside: [UInt32] = [0x20, 0x41, 0x24FF, 0x25A0, 0x25CF, 0x27FF, 0x2900, 0xE0A0, 0xE0A2, 0xE0AF, 0xE0C0,
                             0x1FAFF, 0x1FB8C, 0x1FBF0, 0xAC00]
    for v in outside {
        #expect(!TerminalDrawnCharacters.isDrawn(scalar(v)), "U+\(String(v, radix: 16))")
        #expect(TerminalDrawnCharacters.shape(scalar(v), size: CGSize(width: 8, height: 17), thickness: 1,
                                              pixel: 1) == nil)
    }
}

@Test func linesReachTheCellsEdges() {
    for cell in cells {
        let (size, pixel) = cell
        let w = size.width, h = size.height
        for v: UInt32 in [0x2500, 0x2501, 0x2550, 0x253C, 0x254B, 0x256C, 0x256A, 0x256B] { // ─ ━ ═ ┼ ╋ ╬ ╪ ╫
            let b = box(v, size, pixel: pixel)
            #expect(close(b.minX, 0) && close(b.maxX, w), "U+\(String(v, radix: 16)) \(b)")
        }
        for v: UInt32 in [0x2502, 0x2503, 0x2551, 0x253C, 0x254B, 0x256C, 0x256A, 0x256B] { // │ ┃ ║ ┼ ╋ ╬ ╪ ╫
            let b = box(v, size, pixel: pixel)
            #expect(close(b.minY, 0) && close(b.maxY, h), "U+\(String(v, radix: 16)) \(b)")
        }
        // ╭ reaches the right and bottom edges, ╯ the left and top; the diagonals both pairs of corners.
        let arc = box(0x256D, size, pixel: pixel), back = box(0x256F, size, pixel: pixel)
        #expect(close(arc.maxX, w) && close(arc.maxY, h) && close(back.minX, 0) && close(back.minY, 0))
        let cross = box(0x2573, size, pixel: pixel)
        #expect(close(cross.minX, 0) && close(cross.maxX, w) && close(cross.minY, 0) && close(cross.maxY, h))
        // Powerline separators fill the cell's height.
        for v: UInt32 in [0xE0B0, 0xE0B2, 0xE0B4, 0xE0B6, 0xE0B8, 0xE0BC] {
            let b = box(v, size, pixel: pixel)
            #expect(close(b.minY, 0) && close(b.maxY, h), "U+\(String(v, radix: 16)) \(b)")
        }
    }
}

@Test func linesAndBlocksFallOnWholePixels() {
    // Every edge of the straight-line characters is on a pixel: box drawing but the arcs and diagonals, blocks, and
    // Legacy Computing's sextants, wedges' corners and eighths.
    let straight = Array(0x2500...0x256C) + Array(0x2574...0x259F) + Array(0x1FB00...0x1FB8B)
    for cell in cells {
        for v in straight {
            for p in points(shape(UInt32(v), cell.size, pixel: cell.pixel).path) {
                #expect(onPixel(p.x, cell.pixel) && onPixel(p.y, cell.pixel), "U+\(String(v, radix: 16)) \(p)")
            }
        }
    }
}

@Test func linesInNeighbouringCellsMeet() {
    // Every glyph puts a light line's centre in the same place, so ─ meets ╴, ╶, ├'s arm and ╭, and │ meets ╵, ╷,
    // ┬'s arm and ╭.
    for cell in cells {
        let horizontal = box(0x2500, cell.size, pixel: cell.pixel)
        let vertical = box(0x2502, cell.size, pixel: cell.pixel)
        let w = cell.size.width, h = cell.size.height
        /// The part of a glyph inside `rect`.
        func part(_ v: UInt32, _ rect: CGRect) -> CGRect {
            shape(v, cell.size, pixel: cell.pixel).path.intersection(CGPath(rect: rect, transform: nil))
                .boundingBoxOfPath
        }
        let leftOfVertical = CGRect(x: 0, y: 0, width: vertical.minX, height: h)
        let rightOfVertical = CGRect(x: vertical.maxX, y: 0, width: w - vertical.maxX, height: h)
        let aboveHorizontal = CGRect(x: 0, y: 0, width: w, height: horizontal.minY)
        let belowHorizontal = CGRect(x: 0, y: horizontal.maxY, width: w, height: h - horizontal.maxY)
        for (v, rect) in [(UInt32(0x2574), leftOfVertical), (0x2576, rightOfVertical), (0x251C, rightOfVertical)] {
            let b = part(v, rect) // ╴ ╶ ├'s arm
            #expect(close(b.minY, horizontal.minY) && close(b.maxY, horizontal.maxY), "U+\(String(v, radix: 16))")
        }
        for (v, rect) in [(UInt32(0x2575), aboveHorizontal), (0x2577, belowHorizontal), (0x252C, belowHorizontal)] {
            let b = part(v, rect) // ╵ ╷ ┬'s arm
            #expect(close(b.minX, vertical.minX) && close(b.maxX, vertical.maxX), "U+\(String(v, radix: 16))")
        }
        // ╭'s ends lie where ─'s and │'s lines do: its top is ─'s top, its left │'s left.
        let arc = box(0x256D, cell.size, pixel: cell.pixel)
        #expect(abs(arc.minY - horizontal.minY) < 0.01 && abs(arc.minX - vertical.minX) < 0.01)
    }
}

@Test func heavyLinesAreTwiceLight() {
    for (thickness, pixel) in [(CGFloat(1), CGFloat(1)), (1, 0.5), (2, 0.5), (1, 1.0 / 3)] {
        let size = CGSize(width: 16, height: 32)
        #expect(close(box(0x2500, size, thickness: thickness, pixel: pixel).height, thickness))
        #expect(close(box(0x2501, size, thickness: thickness, pixel: pixel).height, 2 * thickness))
        #expect(close(box(0x2502, size, thickness: thickness, pixel: pixel).width, thickness))
        #expect(close(box(0x2503, size, thickness: thickness, pixel: pixel).width, 2 * thickness))
        // A double line is two light lines a light line apart.
        #expect(close(box(0x2550, size, thickness: thickness, pixel: pixel).height, 3 * thickness))
    }
}

@Test func dashesLeaveGaps() {
    // ┄ is three dashes, ┈ four, ╌ two; their ink is less than a whole line's.
    for (v, count) in [(UInt32(0x2504), 3), (0x2508, 4), (0x254C, 2), (0x2506, 3), (0x250A, 4), (0x254E, 2)] {
        let path = shape(v, CGSize(width: 16, height: 32)).path
        #expect(subpaths(path) == count, "U+\(String(v, radix: 16))")
        #expect(area(path) < 16 * 1 * (v == 0x2506 || v == 0x250A || v == 0x254E ? 2 : 1))
    }
}

@Test func brailleDotsFollowTheirBits() {
    let size = CGSize(width: 8, height: 16)
    #expect(subpaths(shape(0x2800, size).path) == 0 || shape(0x2800, size).path.isEmpty)
    // ⠁ dot 1: one dot, top left.
    let one = box(0x2801, size)
    #expect(subpaths(shape(0x2801, size).path) == 1)
    #expect(one.maxX <= 4 && one.maxY <= 4)
    // ⡀ dot 7: bottom left; ⢀ dot 8: bottom right; ⠈ dot 4: top right.
    let seven = box(0x2840, size), eight = box(0x2880, size), four = box(0x2808, size)
    #expect(seven.maxX <= 4 && seven.minY >= 12)
    #expect(eight.minX >= 4 && eight.minY >= 12)
    #expect(four.minX >= 4 && four.maxY <= 4)
    // ⣿ all eight.
    #expect(subpaths(shape(0x28FF, size).path) == 8)
    for v: UInt32 in 0x2800...0x28FF {
        #expect(subpaths(shape(v, size).path) == (v - 0x2800).nonzeroBitCount)
    }
}

@Test func sextantsCoverTheirBits() {
    // Unicode's sextants are the patterns 1 to 62 but those Block Elements has: 1-3-5 (▌) and 2-4-6 (▐).
    let patterns = (1...62).filter { $0 != 21 && $0 != 42 }
    #expect(patterns.count == 0x3C)
    let size = CGSize(width: 12, height: 24) // sextants of 6 by 8
    for (i, pattern) in patterns.enumerated() {
        let v = UInt32(0x1FB00 + i)
        #expect(Int(TerminalDrawnCharacters.sextantBits(v)) == pattern)
        #expect(close(area(shape(v, size).path), CGFloat(pattern.nonzeroBitCount * 48)), "U+\(String(v, radix: 16))")
    }
    // 🬀 BLOCK SEXTANT-1 is the top left, 🬞 SEXTANT-6 the bottom right, 🬭 SEXTANT-56 the bottom row and 🬹
    // SEXTANT-3456 the lower two rows.
    #expect(box(0x1FB00, size) == CGRect(x: 0, y: 0, width: 6, height: 8))
    #expect(box(0x1FB1E, size) == CGRect(x: 6, y: 16, width: 6, height: 8))
    #expect(box(0x1FB2D, size) == CGRect(x: 0, y: 16, width: 12, height: 8))
    #expect(box(0x1FB39, size) == CGRect(x: 0, y: 8, width: 12, height: 16))
}

@Test func wedgesAndTheirComplementsFillTheCell() {
    // U+1FB3C–1FB51 and U+1FB52–1FB67 are the same diagonals with the other side filled.
    let size = CGSize(width: 12, height: 24)
    for i: UInt32 in 0..<22 {
        let a = area(shape(0x1FB3C + i, size).path), b = area(shape(0x1FB52 + i, size).path)
        #expect(a > 0 && b > 0 && close(a + b, 288), "U+\(String(0x1FB3C + i, radix: 16))")
    }
    // 🬼 LOWER LEFT BLOCK DIAGONAL LOWER MIDDLE LEFT TO LOWER CENTRE: a triangle of 6 by 8.
    #expect(close(area(shape(0x1FB3C, size).path), 24))
    #expect(box(0x1FB3C, size) == CGRect(x: 0, y: 16, width: 6, height: 8))
    // 🭑 LOWER LEFT BLOCK DIAGONAL UPPER MIDDLE LEFT TO LOWER MIDDLE RIGHT: half the cell.
    #expect(close(area(shape(0x1FB51, size).path), 144))
    // The triangular quarters and three quarters.
    for v: UInt32 in 0x1FB6C...0x1FB6F { #expect(close(area(shape(v, size).path), 72)) }
    for v: UInt32 in 0x1FB68...0x1FB6B { #expect(close(area(shape(v, size).path), 216)) }
}

@Test func eighthsAreWhereTheirNamesSay() {
    let size = CGSize(width: 16, height: 32)
    #expect(box(0x2581, size) == CGRect(x: 0, y: 28, width: 16, height: 4)) // ▁ lower one eighth
    #expect(box(0x258F, size) == CGRect(x: 0, y: 0, width: 2, height: 32)) // ▏ left one eighth
    #expect(box(0x2594, size) == CGRect(x: 0, y: 0, width: 16, height: 4)) // ▔ upper one eighth
    #expect(box(0x2595, size) == CGRect(x: 14, y: 0, width: 2, height: 32)) // ▕ right one eighth
    #expect(box(0x1FB70, size) == CGRect(x: 2, y: 0, width: 2, height: 32)) // VERTICAL ONE EIGHTH BLOCK-2
    #expect(box(0x1FB7B, size) == CGRect(x: 0, y: 24, width: 16, height: 4)) // HORIZONTAL ONE EIGHTH BLOCK-7
    #expect(close(area(shape(0x1FB81, size).path), 4 * 16 * 4)) // HORIZONTAL ONE EIGHTH BLOCK-1358
    #expect(box(0x1FB82, size) == CGRect(x: 0, y: 0, width: 16, height: 8)) // UPPER ONE QUARTER BLOCK
    #expect(box(0x1FB8B, size) == CGRect(x: 2, y: 0, width: 14, height: 32)) // RIGHT SEVEN EIGHTHS BLOCK
    // ▚ quadrants upper left and lower right.
    #expect(close(area(shape(0x259A, size).path), 2 * 8 * 16))
}

@Test func shadesAreTheForegroundAtAQuarterAHalfAndThreeQuarters() {
    let size = CGSize(width: 8, height: 17)
    #expect(shape(0x2591, size).alpha == 0.25)
    #expect(shape(0x2592, size).alpha == 0.5)
    #expect(shape(0x2593, size).alpha == 0.75)
    #expect(box(0x2592, size) == CGRect(origin: .zero, size: size))
    #expect(shape(0x2588, size).alpha == 1 && shape(0x2500, size).alpha == 1)
}

@Test func onlyLinesAndDotsTakeMinimumContrast() {
    for v: UInt32 in [0x2500, 0x253C, 0x256C, 0x256D, 0x2573, 0x257F, 0x2800, 0x28FF, 0xE0B1, 0xE0B5] {
        #expect(TerminalDrawnCharacters.takesContrast(scalar(v)), "U+\(String(v, radix: 16))")
    }
    for v: UInt32 in [0x2580, 0x2588, 0x2591, 0x259F, 0x1FB00, 0x1FB3C, 0x1FB8B, 0xE0B0, 0xE0B4] {
        #expect(!TerminalDrawnCharacters.takesContrast(scalar(v)), "U+\(String(v, radix: 16))")
    }
}

@Test func theCacheGivesBackWhatItMade() {
    let cache = TerminalDrawnShapeCache()
    let size = CGSize(width: 8, height: 17)
    let first = cache.shape(scalar(0x253C), size: size, thickness: 1, pixel: 0.5)!
    let again = cache.shape(scalar(0x253C), size: size, thickness: 1, pixel: 0.5)!
    #expect(first.path === again.path && cache.count == 1)
    let otherScale = cache.shape(scalar(0x253C), size: size, thickness: 1, pixel: 1.0 / 3)!
    #expect(otherScale.path !== first.path && cache.count == 2)
    #expect(cache.shape(scalar(0x41), size: size, thickness: 1, pixel: 0.5) == nil && cache.count == 2)
}
