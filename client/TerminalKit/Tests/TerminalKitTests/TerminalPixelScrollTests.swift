//
//  @file        TerminalPixelScrollTests.swift
//  @description Scrolling by points (TerminalViewCore.scroll(points:)): a gesture's points move the text by as many,
//               a slow mouse's few points an event add up exactly, less than a device pixel waits for the next, either
//               end stops it and turning back moves at once, the live screen and a line moved to sit on their lines,
//               rows and points convert one way only and back again at every fraction, the text is drawn and hit
//               where it was moved to, output arriving keeps what is read in place even as the full history drops its
//               oldest lines, a program tracking the mouse still gets whole lines and turning back starts them afresh,
//               and a notched wheel scrolls three lines a notch, more as the system accelerates it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-22
//  @lastUpdated 2026-11-22
//

import CoreGraphics
import Foundation
import Testing
@testable import TerminalKit

/// A terminal of 4 rows with `history` lines above them ("h0", "h1", …), in a view showing 4 rows, at `scale`; it
/// keeps at most `limit` lines of history.
@MainActor
private func terminal(history: Int, scale: CGFloat = 2,
                      limit: UInt32 = 10_000) throws -> (TerminalModel, TerminalViewCore) {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 20
        $0.rows = 4
        $0.historyLimit = limit
        $0.historyPrepend = (0..<history).map { i in
            TKTerminalLine.with { $0.runs = [TKTerminalRun.with { $0.text = "h\(i) " + String(repeating: "x", count: i % 9) }] }
        }
    })
    let core = TerminalViewCore(fontSize: 13, scale: scale)
    core.setBounds(CGSize(width: 2 * core.inset + 20 * core.renderer.cellWidth,
                          height: 2 * core.inset + 4 * core.renderer.cellHeight))
    core.bind(m)
    return (m, core)
}

/// How far the view is above the live screen, in points.
@MainActor
private func scrolled(_ core: TerminalViewCore) -> CGFloat {
    CGFloat(core.scrollOffset) * core.renderer.cellHeight - core.scrollFraction
}

@MainActor @Test func aScrollMovesTheTextByItsPoints() throws {
    let (_, core) = try terminal(history: 10)
    let h = core.renderer.cellHeight
    core.scroll(points: 3)
    // The line above the screen shows, the text 3 points down from the live screen.
    #expect(core.scrollOffset == 1 && core.scrollFraction == h - 3)
    // Kennt's mouse's slow notches, 1, 2 and 3 points an event: the text follows each, and a whole line's worth
    // sits on the line.
    var moved: CGFloat = 3
    for points: CGFloat in [1, 2, 3, 1, 2, 3, 1, 2] {
        core.scroll(points: points)
        moved += points
        #expect(scrolled(core) == moved)
    }
    core.scroll(points: 2 * h - moved)
    #expect(core.scrollOffset == 2 && core.scrollFraction == 0)
}

@MainActor @Test func lessThanAPixelWaitsForTheNext() throws {
    let (_, core) = try terminal(history: 10, scale: 2)
    // A pixel is half a point: a fifth of a point moves nothing, the next ones add to it.
    core.scroll(points: 0.2)
    #expect(scrolled(core) == 0)
    for _ in 0..<9 { core.scroll(points: 0.1) }
    #expect(abs(scrolled(core) - 1) < 0.001)
    #expect((scrolled(core) / 0.5).rounded() * 0.5 == scrolled(core))
}

@MainActor @Test func eitherEndStopsTheScrollAndTurningBackMovesAtOnce() throws {
    let (m, core) = try terminal(history: 10)
    let h = core.renderer.cellHeight
    // Past the oldest line: on it, nothing kept beyond it.
    core.scroll(points: 100 * h + 0.2)
    #expect(core.scrollOffset == m.history.count && core.scrollFraction == 0 && core.topLine == 0)
    core.scroll(points: -3)
    #expect(core.scrollOffset == m.history.count && core.scrollFraction == 3)
    // Past the live screen: following output again, on its lines.
    core.scroll(points: -100 * h - 0.2)
    #expect(core.scrollOffset == 0 && core.scrollFraction == 0)
    core.scroll(points: 1)
    #expect(scrolled(core) == 1)
    // Back at the live screen by lines too: on its lines.
    core.scroll(lines: -1)
    #expect(core.scrollOffset == 0 && core.scrollFraction == 0)
}

@MainActor @Test func aLineMovedToSitsAtTheTop() throws {
    let (_, core) = try terminal(history: 10)
    let state = TerminalScrollState()
    core.scrollState = state
    core.scroll(points: 5)
    #expect(core.scrollFraction > 0 && state.scrolledBack)
    // The scroll bar's slider.
    state.scrollTo(3)
    #expect(core.topLine == 3 && core.scrollFraction == 0)
    // A font of another size: its lines are other heights, so the view goes to its line's top.
    core.scroll(points: 5)
    core.setFont(size: 15, scale: 2)
    #expect(core.scrollFraction == 0)
}

@MainActor @Test func theTextIsHitWhereItIsDrawn() throws {
    let (m, core) = try terminal(history: 10)
    let h = core.renderer.cellHeight, inset = core.inset
    // Two lines up, less 4 points: line 8 at the top, drawn 4 points higher than at rest.
    core.scroll(points: 2 * h - 4)
    #expect(core.scrollOffset == 2 && core.scrollFraction == 4 && core.topLine == 8)
    let base = m.historyBase
    #expect(core.position(at: CGPoint(x: inset + 1, y: inset + h - 4 - 0.5)).line == base + 8)
    #expect(core.position(at: CGPoint(x: inset + 1, y: inset + h - 4 + 0.5)).line == base + 9)
    // The cursor (the screen's first row, two rows down) moved up with the text.
    #expect(core.cursorRect.minY == inset + 2 * h - 4)
}

@MainActor @Test func rowsAndPointsGoBackAndForthAtEveryFraction() throws {
    for scale: CGFloat in [1, 2, 3] {
        let (_, core) = try terminal(history: 10, scale: scale)
        let h = core.renderer.cellHeight, pixel = core.renderer.pixel
        // Every fraction a scroll can leave, pixel by pixel through two lines.
        var step = 0
        while CGFloat(step) * pixel < 2 * h {
            core.scrollToBottom()
            core.scroll(points: h + CGFloat(step) * pixel)
            step += 1
            // On whole device pixels, inside a line.
            #expect(core.scrollFraction >= 0 && core.scrollFraction < h)
            #expect(((core.scrollFraction / pixel) - (core.scrollFraction / pixel).rounded()).magnitude < 0.0001)
            for row in -1...5 {
                let top = core.rowY(row)
                // A row's top, its last pixel and the pixel above it.
                #expect(core.viewRow(at: top) == row)
                #expect(core.viewRow(at: top + h - pixel / 2) == row)
                #expect(core.viewRow(at: top - pixel / 2) == row - 1)
                // Its top is on a device pixel, where text is sharpest.
                #expect(((top / pixel) - (top / pixel).rounded()).magnitude < 0.0001)
            }
        }
    }
}

@MainActor @Test func outputKeepsWhatIsReadInPlaceAsTheHistoryDropsItsOldest() throws {
    let (m, core) = try terminal(history: 12, limit: 12)
    core.scroll(points: 5 * core.renderer.cellHeight - 3)
    let top = core.topLine, line = m.line(top).text(), fraction = core.scrollFraction
    // Two lines of output: the history is full, so its two oldest go.
    try m.apply(TKTerminalFrame.with {
        $0.seq = 2
        $0.columns = 20
        $0.rows = 4
        $0.scrolled = 2
        $0.historyAppend = [TKTerminalLine(), TKTerminalLine()]
    })
    #expect(m.history.count == 12 && core.topLine == top - 2)
    #expect(m.line(core.topLine).text() == line && core.scrollFraction == fraction)
}

/// The view drawn at 1:1, as RGBA rows top first.
@MainActor
private func image(_ core: TerminalViewCore) -> (pixels: [UInt8], width: Int) {
    let size = core.bounds
    let w = Int(size.width), h = Int(size.height)
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    pixels.withUnsafeMutableBytes { buffer in
        let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 1, y: -1)
        core.draw(in: ctx, dirty: CGRect(origin: .zero, size: size))
    }
    return (pixels, w)
}

@MainActor @Test func theTextIsDrawnWhereItWasMovedTo() throws {
    let (_, core) = try terminal(history: 20, scale: 1)
    core.drawsScrollPosition = false
    let h = core.renderer.cellHeight, inset = core.inset
    core.scroll(points: 3 * h)
    let atRest = image(core)
    // Five points (pixels, at 1:1) back towards the live screen: every row of the text five pixels higher, the row
    // under the grid's last coming into view.
    core.scroll(points: -5)
    #expect(core.scrollOffset == 3 && core.scrollFraction == 5)
    let moved = image(core)
    let rowBytes = atRest.width * 4
    var differing = 0
    for y in Int(inset)..<Int(inset + 3 * h) {
        let a = atRest.pixels[(y + 5) * rowBytes..<(y + 6) * rowBytes]
        let b = moved.pixels[y * rowBytes..<(y + 1) * rowBytes]
        if !a.elementsEqual(b) { differing += 1 }
    }
    #expect(differing == 0)
    // And the text is there: the rows compared are not blank.
    let background = Array(atRest.pixels[0..<4])
    let inked = stride(from: Int(inset) * rowBytes, to: Int(inset + h) * rowBytes, by: 4)
        .contains { !atRest.pixels[$0..<$0 + 4].elementsEqual(background) }
    #expect(inked)
}

@MainActor @Test func aProgramTrackingTheMouseGetsWholeLines() throws {
    let (m, core) = try terminal(history: 10)
    let h = core.renderer.cellHeight
    try m.apply(TKTerminalFrame.with {
        $0.seq = 2
        $0.columns = 20
        $0.rows = 4
        $0.modes = TKTerminalModes.with { $0.alternateScreen = true }
    })
    var reports = 0
    core.send = { if case .mouse = $0 { reports += 1 } }
    let point = CGPoint(x: core.inset + 1, y: core.inset + 1)
    core.wheel(points: 2 * h + 3, at: point, modifiers: 0)
    #expect(reports == 2 && core.scrollOffset == 0 && core.scrollFraction == 0)
    core.wheel(points: h - 3, at: point, modifiers: 0)
    #expect(reports == 3)
    // Most of a line gathered, then turning back: a line the other way takes a line's worth, not more.
    var down = 0
    core.send = { if case .mouse(let m) = $0, m.action == .wheelDown { down += 1 } }
    core.wheel(points: h - 1, at: point, modifiers: 0)
    core.wheel(points: -h, at: point, modifiers: 0)
    #expect(down == 1)
}

@MainActor @Test func aNotchedWheelScrollsThreeLinesANotchAndMoreAsItSpeeds() throws {
    let (_, core) = try terminal(history: 40)
    let point = CGPoint(x: core.inset + 1, y: core.inset + 1)
    core.wheel(notches: 1, at: point, modifiers: 0)
    #expect(core.scrollOffset == 3 && core.scrollFraction == 0)
    // A notch never scrolls less than one, however small its value.
    core.wheel(notches: 0.1, at: point, modifiers: 0)
    #expect(core.scrollOffset == 6)
    // Turned fast, the system's acceleration in the value: four notches' worth.
    core.wheel(notches: 4, at: point, modifiers: 0)
    #expect(core.scrollOffset == 18)
    core.wheel(notches: -1, at: point, modifiers: 0)
    #expect(core.scrollOffset == 15 && core.scrollFraction == 0)
}
