//
//  @file        TerminalScrollBarTests.swift
//  @description A terminal's scroll bar (TerminalScrollBar.swift): the slider's length is the shown share of the lines
//               held and its start the scrolled share, with a least length, and a slider position maps back to a top
//               line; the view core tells the bar where it is — at the bottom, scrolled back by the wheel, put at a
//               line by the slider, output arriving while scrolled back, a full-screen program, over which the view
//               never scrolls — and when the user scrolled; the bar draws its knob where the view is; the setting
//               and its default.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-20
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalScrollBarTests.swift on 2026-10-23.
//  Changed: the drawing test finds the overlay scroller's knob, not Motif's raised slider between arrows.
//

import CoreGraphics
import Foundation
import SwiftUI
import Testing
@testable import TerminalKit

@Test func theSliderIsTheShownShare() {
    // 100 lines held, 25 shown: a quarter of the trough; at the top, at the bottom, half way.
    var g = TerminalScrollGeometry(top: 0, liveTop: 75, rows: 25, length: 200)
    #expect(g.sliderLength == 50 && g.sliderStart == 0)
    g = TerminalScrollGeometry(top: 75, liveTop: 75, rows: 25, length: 200)
    #expect(g.sliderStart == 150)
    #expect(TerminalScrollGeometry(top: 30, liveTop: 60, rows: 25, length: 200).sliderStart > 0)
    // A long history keeps a slider one can grab.
    g = TerminalScrollGeometry(top: 0, liveTop: 10_000, rows: 25, length: 200)
    #expect(g.sliderLength == 14)
    // Back from a slider position to a line, clamped to what there is.
    g = TerminalScrollGeometry(top: 0, liveTop: 75, rows: 25, length: 200)
    #expect(g.top(forSliderStart: 75) == 38 && g.top(forSliderStart: -10) == 0 && g.top(forSliderStart: 999) == 75)
    // Nothing to scroll: the slider fills the trough.
    #expect(TerminalScrollGeometry(top: 0, liveTop: 0, rows: 25, length: 200).sliderLength == 200)
}

/// A terminal of 4 rows with `history` lines above them, in a view showing 4 rows.
@MainActor
private func terminal(history: Int) throws -> (TerminalModel, TerminalViewCore) {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 20
        $0.rows = 4
        $0.historyPrepend = (0..<history).map { i in TKTerminalLine.with { $0.runs = [TKTerminalRun.with { $0.text = "h\(i)" }] } }
    })
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    core.setBounds(CGSize(width: 2 * core.inset + 20 * core.renderer.cellWidth,
                          height: 2 * core.inset + 4 * core.renderer.cellHeight))
    core.bind(m)
    return (m, core)
}

@MainActor @Test func theViewTellsTheBarWhereItIs() throws {
    let (m, core) = try terminal(history: 10)
    let state = TerminalScrollState()
    core.scrollState = state
    #expect(state.top == 10 && state.liveTop == 10 && state.rows == 4 && !state.scrolledBack && state.canScroll)

    // The wheel, and the bar's own arrows and slider (through the state's actions).
    core.scroll(lines: 3)
    #expect(state.top == 7 && state.scrolledBack && state.movedAt > Date().addingTimeInterval(-5))
    state.scrollBy(-1)
    #expect(state.top == 8)
    state.scrollTo(2)
    #expect(state.top == 2 && core.scrollOffset == 8)
    state.scrollTo(-5)
    #expect(state.top == 0)

    // Output while scrolled back: the view stays on its lines; the live screen moves away.
    try m.apply(TKTerminalFrame.with {
        $0.seq = 2
        $0.columns = 20
        $0.rows = 4
        $0.scrolled = 2
        $0.historyAppend = [TKTerminalLine(), TKTerminalLine()]
    })
    #expect(state.top == 0 && state.liveTop == 12)

    // Typing goes back to the bottom.
    core.scrollToBottom()
    #expect(state.top == 12 && !state.scrolledBack)

    // A full-screen program, entered while scrolled back: back at the bottom, nothing to scroll.
    core.scroll(lines: 4)
    #expect(core.scrollOffset == 4)
    try m.apply(TKTerminalFrame.with {
        $0.seq = 3
        $0.columns = 20
        $0.rows = 4
        $0.modes = TKTerminalModes.with { $0.alternateScreen = true }
    })
    #expect(state.alternate && !state.canScroll && core.scrollOffset == 0)
    // The view never scrolls there: the wheel, a selection dragged past the top, the slider all leave it on the
    // live screen (the main screen's history above it would mix with the program's screen).
    core.scroll(lines: 5)
    state.scrollTo(0)
    #expect(core.scrollOffset == 0 && core.topLine == m.history.count && state.top == state.liveTop)
    #expect(!core.jumpToPrompt(older: true))
}

@MainActor @Test func theBarDrawsItsKnobWhereTheViewIs() throws {
    let state = TerminalScrollState()
    state.rows = 25
    state.liveTop = 75
    func knobRows(top: Int) -> ClosedRange<Int>? {
        state.top = top
        // Over the text (no track), here white: only the knob has ink. An opaque picture also keeps ImageRenderer from
        // handing back its previous image when nothing is drawn.
        let bar = TerminalScrollBar(state: state, width: 15, ink: .black, track: nil).frame(width: 15, height: 230)
            .background(Color.white)
        let renderer = ImageRenderer(content: bar)
        renderer.scale = 1
        guard let image = renderer.cgImage else { return nil }
        // Into a bitmap of a known layout (RGBA), so the knob is read from the middle column's red.
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        }
        // The bitmap's first row is the image's top.
        let rows = (0..<height).filter { y in pixels[(y * width + width / 2) * 4] < 192 }
        guard let first = rows.first, let last = rows.last else { return nil }
        return first...last
    }
    let atTop = try #require(knobRows(top: 0))
    let atBottom = try #require(knobRows(top: 75))
    // A quarter of the bar, at its top and at its bottom (inside the knob's inset), the same length.
    #expect(atTop.lowerBound <= Int(TerminalScrollBar.inset) + 1 && atBottom.upperBound >= 230 - Int(TerminalScrollBar.inset) - 2)
    #expect(abs(atTop.count - atBottom.count) <= 2 && abs(atTop.count - 56) <= 3)
    // Nothing to scroll: no knob.
    state.liveTop = 0
    #expect(knobRows(top: 0) == nil)
}

@Test func theScrollBarShowsWhileScrollingByDefault() {
    // While scrolling by default on every device: the bar takes none of the terminal's width.
    #expect(TerminalScrollBarSetting.resolved(nil) == .whileScrolling)
    #expect(TerminalScrollBarSetting.resolved("shown") == .shown && TerminalScrollBarSetting.resolved("off") == .off)
    #expect(TerminalScrollBarSetting.resolved("sideways") == .whileScrolling)
}
