//
//  @file        TerminalRenderTests.swift
//  @description The terminal view's drawing and input: glyphs land on their cells (a Hangul syllable centred on its
//               two cells; only glyphs wider than their cells shrunk), backgrounds fill exactly their cells, the block
//               cursor is drawn; text a trigger matched is marked yellow; the input-method protocol (NSTextInputClient on macOS, UITextInput on iPadOS) sends
//               composed Korean text exactly once (commit by insertText, by unmarkText, and before a Control key), never
//               the marked text; and Shift-Return is sent as Return with Shift. Committed text stays drawn until
//               the program echoes it, so the last syllable does not blink out on Return. Control and Meta keys send
//               the key's Latin character under a Korean input source, whose own is a jamo (Control-C is not
//               Control-ㅊ).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-11-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalRenderTests.swift on 2026-10-23.
//
//  Set TERMINALKIT_RENDER_OUT to a directory to get terminal-<platform>.png for a look.
//

import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import TerminalKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

private func run(_ text: String, style: UInt32 = 0, wide: Bool = false) -> TKTerminalRun {
    TKTerminalRun.with { $0.text = text; $0.style = style; $0.wide = wide }
}

@MainActor
private func sampleTerminal() throws -> TerminalModel {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 12
        $0.rows = 3
        $0.styles = [TKTerminalStyle.with { $0.background = TKTerminalColor.with { $0.rgb = 0xFF0000 } }]
        $0.changedRows = [
            TKTerminalRow.with { $0.index = 0; $0.line.runs = [run("A"), run("한", wide: true), run("B")] },
            TKTerminalRow.with { $0.index = 1; $0.line.runs = [run("  "), run("   ", style: 1)] },
        ]
        $0.cursor = TKTerminalCursor.with { $0.column = 6; $0.row = 2 }
    })
    return m
}

/// Draws the terminal into an RGBA bitmap at scale 2; returns the pixels and the view's geometry.
@MainActor
private func draw(_ model: TerminalModel) -> (pixels: [UInt8], width: Int, height: Int, core: TerminalViewCore) {
    let core = TerminalViewCore(fontSize: 13, scale: 2)
    core.theme = TerminalThemes.basicLight
    let size = CGSize(width: 2 * core.inset + 12 * core.renderer.cellWidth,
                      height: 2 * core.inset + 3 * core.renderer.cellHeight)
    core.setBounds(size)
    core.bind(model)
    core.focused = true
    let w = Int(size.width * 2), h = Int(size.height * 2)
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    pixels.withUnsafeMutableBytes { buffer in
        let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        // Flipped, like the views: origin top-left.
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 2, y: -2)
        core.draw(in: ctx, dirty: CGRect(origin: .zero, size: size))
        if let dir = ProcessInfo.processInfo.environment["TERMINALKIT_RENDER_OUT"], let image = ctx.makeImage() {
            #if os(macOS)
            let name = "terminal-macos.png"
            #else
            let name = "terminal-ios.png"
            #endif
            let url = URL(fileURLWithPath: dir).appendingPathComponent(name) as CFURL
            if let dest = CGImageDestinationCreateWithURL(url, UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
        }
    }
    return (pixels, w, h, core)
}

/// Pixel (x, y) in points, top-left origin.
private func pixel(_ p: (pixels: [UInt8], width: Int, height: Int, core: TerminalViewCore), _ x: CGFloat, _ y: CGFloat)
    -> (r: Int, g: Int, b: Int) {
    let px = Int(x * 2), py = Int(y * 2)
    let i = (py * p.width + px) * 4
    return (Int(p.pixels[i]), Int(p.pixels[i + 1]), Int(p.pixels[i + 2]))
}

/// The horizontal extent (points) of dark ink within a row, between two x positions.
@MainActor private func ink(_ p: (pixels: [UInt8], width: Int, height: Int, core: TerminalViewCore), row: Int,
                 from x0: CGFloat, to x1: CGFloat) -> (min: CGFloat, max: CGFloat)? {
    let core = p.core
    let top = core.inset + CGFloat(row) * core.renderer.cellHeight
    var lo: CGFloat?, hi: CGFloat?
    var x = x0
    while x < x1 {
        var y = top
        while y < top + core.renderer.cellHeight {
            let c = pixel(p, x, y)
            if c.r + c.g + c.b < 300 {
                lo = min(lo ?? x, x)
                hi = max(hi ?? x, x)
            }
            y += 0.5
        }
        x += 0.5
    }
    guard let lo, let hi else { return nil }
    return (lo, hi)
}

@MainActor @Test func glyphsBackgroundsAndCursorLandOnTheirCells() throws {
    let p = draw(try sampleTerminal())
    let cw = p.core.renderer.cellWidth, ch = p.core.renderer.cellHeight, inset = p.core.inset
    func cellX(_ c: Int) -> CGFloat { inset + CGFloat(c) * cw }

    // "A" in cell 0, "한" centred on cells 1-2, "B" in cell 3.
    let a = try #require(ink(p, row: 0, from: cellX(0), to: cellX(1)))
    let han = try #require(ink(p, row: 0, from: cellX(1), to: cellX(3)))
    let b = try #require(ink(p, row: 0, from: cellX(3), to: cellX(4)))
    #expect(a.min >= cellX(0) && a.max < cellX(1))
    #expect(b.min >= cellX(3) && b.max < cellX(4))
    let hanCentre = (han.min + han.max) / 2, cellsCentre = cellX(2)
    #expect(abs(hanCentre - cellsCentre) < 1.5, "Hangul centre \(hanCentre) vs cells centre \(cellsCentre)")
    #expect(han.max - han.min > cw, "a wide glyph should be wider than one cell")
    #expect(han.min > cellX(1) && han.max < cellX(3))

    // Red background exactly on cells 2-4 of row 1.
    let rowMid = inset + ch * 1.5
    #expect(pixel(p, cellX(2) + 1, rowMid) == (255, 0, 0))
    #expect(pixel(p, cellX(4) + cw - 1, rowMid) == (255, 0, 0))
    #expect(pixel(p, cellX(1) + cw - 1, rowMid) == (255, 255, 255))
    #expect(pixel(p, cellX(5) + 1, rowMid) == (255, 255, 255))

    // Focused block cursor on cell 6 of row 2: drawn in the foreground colour.
    let cursor = pixel(p, cellX(6) + cw / 2, inset + ch * 2.5)
    #expect(cursor.r < 60 && cursor.g < 60 && cursor.b < 60)
}

@Test func onlyGlyphsWiderThanTheirCellsAreShrunk() {
    // Apple SD Gothic Neo's 한 at 13 points in SF Mono's 8.5-point cells: drawn as it is.
    #expect(TerminalRenderer.wideScale(widest: 11.245, span: 17) == 1)
    // Apple Color Emoji's 19-point glyph: shrunk evenly to fit.
    let emoji = TerminalRenderer.wideScale(widest: 19, span: 17)
    #expect(abs(19 * emoji - 17 * TerminalRenderer.wideFillLimit) < 0.0001)
}

#if os(macOS)
@MainActor @Test func shiftReturnIsSentWithShift() throws {
    let view = TerminalNSView(fontSize: 13)
    var sent: [TKTerminalInput.OneOf_Kind] = []
    view.core.send = { sent.append($0) }
    view.core.bind(try sampleTerminal())
    sent.removeAll()
    let shiftReturn = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .shift,
                                                    timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
                                                    charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
    view.keyDown(with: shiftReturn)
    #expect(sent == [.key(TKTerminalKey.with { $0.code = .enter; $0.modifiers = 1 })])
}

@MainActor @Test func koreanCompositionIsSentOnceAndOnlyWhenCommitted() throws {
    let view = TerminalNSView(fontSize: 13)
    var sent: [TKTerminalInput.OneOf_Kind] = []
    view.core.send = { sent.append($0) }
    view.core.bind(try sampleTerminal())
    sent.removeAll()

    // 한: composing never sends; insertText commits once.
    for step in ["ㅎ", "하", "한"] {
        view.setMarkedText(step, selectedRange: NSRange(location: step.utf16.count, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
    }
    #expect(sent.isEmpty && view.hasMarkedText() && view.markedRange() == NSRange(location: 0, length: 1))
    view.insertText("한", replacementRange: NSRange(location: NSNotFound, length: 0))
    #expect(sent == [.text("한")] && !view.hasMarkedText())

    // Return while composing: the input method commits, then passes Return on.
    sent.removeAll()
    view.setMarkedText("글", selectedRange: NSRange(location: 1, length: 0),
                       replacementRange: NSRange(location: NSNotFound, length: 0))
    view.insertText("글", replacementRange: NSRange(location: NSNotFound, length: 0))
    view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(sent == [.text("글"), .key(TKTerminalKey.with { $0.code = .enter })])

    // unmarkText accepts what is composed.
    sent.removeAll()
    view.setMarkedText("말", selectedRange: NSRange(location: 1, length: 0),
                       replacementRange: NSRange(location: NSNotFound, length: 0))
    view.unmarkText()
    #expect(sent == [.text("말")])

    // Control-C while composing: what is composed goes first, then the interrupt.
    sent.removeAll()
    view.setMarkedText("ㅋ", selectedRange: NSRange(location: 1, length: 0),
                       replacementRange: NSRange(location: NSNotFound, length: 0))
    let ctrlC = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control, timestamp: 0,
                                              windowNumber: 0, context: nil, characters: "\u{3}",
                                              charactersIgnoringModifiers: "c", isARepeat: false, keyCode: 8))
    view.keyDown(with: ctrlC)
    #expect(sent == [.text("ㅋ"), .key(TKTerminalKey.with { $0.code = .character; $0.modifiers = 4; $0.text = "c" })])

    // Arrow keys and Option-Left.
    sent.removeAll()
    let left = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [.option, .function],
                                             timestamp: 0, windowNumber: 0, context: nil,
                                             characters: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
                                             charactersIgnoringModifiers: String(UnicodeScalar(NSLeftArrowFunctionKey)!),
                                             isARepeat: false, keyCode: 123))
    view.keyDown(with: left)
    #expect(sent == [.key(TKTerminalKey.with { $0.code = .character; $0.modifiers = 2; $0.text = "b" })])
}

/// A key event as a Korean input source gives it: the key's own characters are its jamo.
private func koreanKey(_ keyCode: UInt16, jamo: String, flags: NSEvent.ModifierFlags) throws -> NSEvent {
    try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
                                  context: nil, characters: jamo, charactersIgnoringModifiers: jamo, isARepeat: false,
                                  keyCode: keyCode))
}

@MainActor @Test func controlAndMetaSendTheKeysLatinCharacterUnderAKoreanInputSource() throws {
    let view = TerminalNSView(fontSize: 13)
    var sent: [TKTerminalInput.OneOf_Kind] = []
    view.core.send = { sent.append($0) }
    view.core.bind(try sampleTerminal())
    sent.removeAll()
    // Control-C with 2-Set Korean on: the C key's own character is ㅊ (Kennt, 2026-11-23, against iTerm2).
    view.keyDown(with: try koreanKey(8, jamo: "ㅊ", flags: .control))
    #expect(sent == [.key(TKTerminalKey.with { $0.code = .character; $0.modifiers = 4; $0.text = "c" })])
    // The same while a syllable is composed: committed first, then Control-C.
    sent.removeAll()
    view.setMarkedText("ㅋ", selectedRange: NSRange(location: 1, length: 0),
                       replacementRange: NSRange(location: NSNotFound, length: 0))
    view.keyDown(with: try koreanKey(8, jamo: "ㅊ", flags: .control))
    #expect(sent == [.text("ㅋ"), .key(TKTerminalKey.with { $0.code = .character; $0.modifiers = 4; $0.text = "c" })])
    // Option as Meta: Meta-B, and with Shift Meta-B in capitals; B's own is ㅠ.
    view.core.optionAsMeta = true
    sent.removeAll()
    view.keyDown(with: try koreanKey(11, jamo: "ㅠ", flags: .option))
    view.keyDown(with: try koreanKey(11, jamo: "ㅠ", flags: [.option, .shift]))
    #expect(sent == [.key(TKTerminalKey.with { $0.code = .character; $0.modifiers = 2; $0.text = "b" }),
                     .key(TKTerminalKey.with { $0.code = .character; $0.modifiers = 2; $0.text = "B" })])
    // A Latin input source's own characters stand: Control-[ is Escape's, whatever key gives it.
    sent.removeAll()
    view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .control,
                                                     timestamp: 0, windowNumber: 0, context: nil, characters: "\u{1b}",
                                                     charactersIgnoringModifiers: "[", isARepeat: false, keyCode: 33)))
    #expect(sent == [.key(TKTerminalKey.with { $0.code = .character; $0.modifiers = 4; $0.text = "[" })])
}
#endif

#if os(iOS)
@MainActor @Test func koreanCompositionIsSentOnceAndOnlyWhenCommittedOnIPad() throws {
    let view = TerminalUIView(fontSize: 14)
    var sent: [TKTerminalInput.OneOf_Kind] = []
    view.core.send = { sent.append($0) }
    view.core.bind(try sampleTerminal())
    sent.removeAll()

    for step in ["ㅎ", "하", "한"] {
        view.setMarkedText(step, selectedRange: NSRange(location: step.utf16.count, length: 0))
    }
    #expect(sent.isEmpty && view.markedTextRange != nil)
    view.insertText("한") // the input method's final text replaces the marked text
    #expect(sent == [.text("한")] && view.markedTextRange == nil)

    sent.removeAll()
    view.setMarkedText("글", selectedRange: NSRange(location: 1, length: 0))
    view.unmarkText()
    #expect(sent == [.text("글")])

    // Delete while composing is the input method's; with nothing composed it is Backspace.
    sent.removeAll()
    view.setMarkedText("ㄱ", selectedRange: NSRange(location: 1, length: 0))
    view.deleteBackward()
    #expect(sent.isEmpty)
    view.deleteBackward()
    #expect(sent == [.key(TKTerminalKey.with { $0.code = .backspace })])

    // A line break from the software keyboard is Return.
    sent.removeAll()
    view.insertText("ls\n")
    #expect(sent == [.text("ls"), .key(TKTerminalKey.with { $0.code = .enter })])
}

/// The on-screen Korean keyboard, as the iPhone 13 called the view on 2026-10-31 (TerminalUIView's header): no marked
/// text, a delete and the syllable again for each key. Each syllable is sent once, when final, and no delete it made
/// reaches the shell; a delete with nothing held is Backspace.
@MainActor @Test func koreanFromTheOnScreenKeyboardIsSentOnceEachSyllable() throws {
    let view = TerminalUIView(fontSize: 14)
    var sent: [TKTerminalInput.OneOf_Kind] = []
    view.core.send = { sent.append($0) }
    view.core.bind(try sampleTerminal())
    sent.removeAll()

    // 안녕: ㅇ, ⌫ 아, ⌫ 안, ㄴ (a new syllable), ⌫ 녀, ⌫ 녕.
    view.insertText("ㅇ"); view.deleteBackward(); view.insertText("아"); view.deleteBackward(); view.insertText("안")
    #expect(sent.isEmpty && view.markedTextRange == nil, "held, and not shown to UIKit as marked text")
    view.insertText("ㄴ")
    #expect(sent == [.text("안")])
    view.deleteBackward(); view.insertText("녀"); view.deleteBackward(); view.insertText("녕")
    #expect(sent == [.text("안")])

    // 값 then ㅡ: the final consonant moves on — ⌫ and two syllables, the first final.
    view.insertText(" ")
    #expect(sent == [.text("안"), .text("녕"), .text(" ")])
    sent.removeAll()
    view.insertText("갑"); view.deleteBackward(); view.insertText("값"); view.deleteBackward(); view.insertText("갑스")
    #expect(sent == [.text("갑")])

    // Return sends what is held first; a delete with nothing held is Backspace.
    view.insertText("\n")
    #expect(sent == [.text("갑"), .text("스"), .key(TKTerminalKey.with { $0.code = .enter })])
    sent.removeAll()
    view.deleteBackward()
    #expect(sent == [.key(TKTerminalKey.with { $0.code = .backspace })])

    // A key of the row sends what is held first.
    sent.removeAll()
    view.insertText("한")
    view.rowKey(.escape)
    #expect(sent.first == .text("한") && sent.count == 2)
}
#endif

/// Hangul under each font (Docs/SDTERM-2.md §5.1; Docs/design/09-LOOKS.md §3.2): D2Coding's fill their two cells,
/// and under another font Hangul falls back to D2Coding sized to that font's cell. Measured as the share of the Hangul cells' width that holds ink. Set
/// TERMINALKIT_RENDER_OUT to get terminal-font-sf-mono.png and terminal-font-d2coding.png.
/// A frame of the sample terminal (sampleTerminal) with the cursor at (column, row) and `text` from column 6 of row 2.
@MainActor
private func echo(_ seq: UInt64, _ text: String, cursor: (column: Int, row: Int)) -> TKTerminalFrame {
    TKTerminalFrame.with {
        $0.seq = seq
        $0.columns = 12
        $0.rows = 3
        $0.changedRows = [TKTerminalRow.with { $0.index = 2; $0.line.runs = [run("      "), run(text, wide: true)] }]
        $0.cursor = TKTerminalCursor.with { $0.column = UInt32(cursor.column); $0.row = UInt32(cursor.row) }
    }
}

/// Dark pixels drawn inside the cell (column, row), a pixel in from its edges, unfocused. A wide character drawn from
/// the column before covers it; the cursor, a cell outline there, does not.
@MainActor
private func inkInCells(_ core: TerminalViewCore, column: Int, row: Int) -> Int {
    core.theme = TerminalThemes.basicLight
    let size = CGSize(width: 2 * core.inset + 12 * core.renderer.cellWidth,
                      height: 2 * core.inset + 3 * core.renderer.cellHeight)
    core.setBounds(size)
    let w = Int(size.width * 2), h = Int(size.height * 2)
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    pixels.withUnsafeMutableBytes { buffer in
        let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 2, y: -2)
        core.draw(in: ctx, dirty: CGRect(origin: .zero, size: size))
    }
    let cell = core.renderer.cellWidth, height = core.renderer.cellHeight
    let x0 = Int((core.inset + CGFloat(column) * cell) * 2) + 2
    let x1 = Int((core.inset + CGFloat(column + 1) * cell) * 2) - 2
    // The cell's text, above the bottom two pixels (where the marked text's underline is).
    let y0 = Int((core.inset + CGFloat(row) * height) * 2) + 2
    let y1 = Int((core.inset + CGFloat(row + 1) * height) * 2) - 4
    var ink = 0
    for y in y0..<y1 {
        for x in x0..<x1 where pixels[(y * w + x) * 4] < 128 { ink += 1 }
    }
    return ink
}

// Kennt, 2026-11-10: the last Korean syllable vanished on Return and came back with the program's echo.
@MainActor @Test func aSyllableCommittedByReturnStaysDrawnUntilEchoed() throws {
    let model = try sampleTerminal() // the cursor at column 6 of row 2, nothing there
    let core = TerminalViewCore(fontSize: 13, scale: 2)
    core.bind(model)
    core.setMarkedText("한")
    #expect(inkInCells(core, column: 7, row: 2) > 0)
    // Return: the input method commits the syllable, then Return goes; no frame has come back yet.
    core.commitMarkedText()
    core.sendKey(.enter, modifiers: 0)
    #expect(inkInCells(core, column: 7, row: 2) > 0)
    // The echo: the program shows it and moved on to the next line.
    try model.apply(echo(2, "한", cursor: (0, 2)))
    #expect(inkInCells(core, column: 7, row: 2) > 0)
}

@MainActor @Test func committedTextStaysDrawnUntilTheProgramEchoesIt() throws {
    let model = try sampleTerminal() // the cursor at column 6 of row 2
    let core = TerminalViewCore(fontSize: 13, scale: 2)
    var sent: [TKTerminalInput.OneOf_Kind] = []
    core.send = { sent.append($0) }
    core.bind(model)

    // Return after a syllable: it is committed, sent, and still drawn until the echo moves the cursor.
    core.setMarkedText("한")
    core.commitMarkedText()
    core.sendKey(.enter, modifiers: 0)
    #expect(sent.contains(.text("한")) && core.shownInput == "한")
    try model.apply(echo(2, "한", cursor: (0, 2)))
    #expect(core.shownInput == "" && core.unechoed == nil)

    // Typing ahead of the echo: each syllable echoed drops off; the one being composed is drawn after the rest.
    try model.apply(echo(3, "", cursor: (6, 2)))
    core.setMarkedText("가")
    core.insertText("가") // the input method commits 가 as 나 begins
    core.setMarkedText("나")
    core.insertText("나")
    core.setMarkedText("다")
    #expect(core.shownInput == "가나다")
    try model.apply(echo(4, "", cursor: (6, 2))) // output elsewhere: nothing echoed yet
    #expect(core.unechoed?.text == "가나")
    try model.apply(echo(5, "가", cursor: (8, 2)))
    #expect(core.unechoed?.text == "나" && core.unechoed?.start.column == 8)
    try model.apply(echo(6, "가나", cursor: (10, 2)))
    #expect(core.unechoed == nil && core.shownInput == "다")

    // English, never drawn by the view, is not held.
    core.discardMarkedText()
    core.insertText("a")
    #expect(core.unechoed == nil)
}

@MainActor @Test func d2CodingHangulFillsItsCells() throws {
    func inkShare(_ font: TerminalFontChoice) throws -> CGFloat {
        let m = TerminalModel(id: TerminalID(1))
        try m.apply(TKTerminalFrame.with {
            $0.seq = 1
            $0.startOver = true
            $0.columns = 16
            $0.rows = 1
            $0.changedRows = [TKTerminalRow.with { $0.index = 0; $0.line.runs = [run("한글자간한글", wide: true), run("abcd")] }]
            $0.cursor = TKTerminalCursor.with { $0.hidden = true }
        })
        let core = TerminalViewCore(fontSize: 13, scale: 2)
        core.setFont(size: 13, scale: 2, typeface: TerminalTypeface(font: font))
        core.theme = TerminalThemes.basicLight
        let size = CGSize(width: 2 * core.inset + 16 * core.renderer.cellWidth, height: 2 * core.inset + core.renderer.cellHeight)
        core.setBounds(size)
        core.bind(m)
        let w = Int(size.width * 2), h = Int(size.height * 2)
        var pixels = [UInt8](repeating: 0, count: w * h * 4)
        pixels.withUnsafeMutableBytes { buffer in
            let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.translateBy(x: 0, y: CGFloat(h))
            ctx.scaleBy(x: 2, y: -2)
            core.draw(in: ctx, dirty: CGRect(origin: .zero, size: size))
            if let dir = ProcessInfo.processInfo.environment["TERMINALKIT_RENDER_OUT"], let image = ctx.makeImage(),
               let dest = CGImageDestinationCreateWithURL(
                   URL(fileURLWithPath: dir).appendingPathComponent("terminal-font-\(font.rawValue).png") as CFURL,
                   UTType.png.identifier as CFString, 1, nil) {
                CGImageDestinationAddImage(dest, image, nil)
                CGImageDestinationFinalize(dest)
            }
        }
        // Columns of device pixels with ink, over the six Hangul syllables' twelve cells.
        let x0 = Int(core.inset * 2), x1 = Int((core.inset + 12 * core.renderer.cellWidth) * 2)
        var inked = 0
        for x in x0..<x1 where (0..<h).contains(where: { y in pixels[(y * w + x) * 4] < 128 }) { inked += 1 }
        return CGFloat(inked) / CGFloat(x1 - x0)
    }
    // Hangul falls back to D2Coding sized to the chosen font's cell (09-LOOKS.md §3.2): under JetBrains Mono, whose
    // lines are tall, its syllables are two cells wide, as in D2Coding itself; under SF Mono, whose lines are short,
    // the cell's height bounds them first, so they are a little narrower — but never Apple SD Gothic Neo's sparse 66 %.
    let sfMono = try inkShare(.sfMono), d2Coding = try inkShare(.d2Coding), jetBrains = try inkShare(.jetBrainsMono)
    #expect(abs(jetBrains - d2Coding) < 0.05, "D2Coding \(d2Coding), JetBrains Mono \(jetBrains)")
    #expect(sfMono > 0.7 && sfMono < d2Coding, "D2Coding \(d2Coding), SF Mono \(sfMono)")
}

@MainActor @Test func textATriggerMatchedIsMarked() throws {
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 12
        $0.rows = 3
        $0.styles = [TKTerminalStyle.with { $0.flags = UInt32(TKTerminalStyleFlag.highlight.rawValue) }]
        $0.changedRows = [TKTerminalRow.with { $0.index = 0; $0.line.runs = [run("ab "), run("OOM", style: 1)] }]
    })
    let p = draw(m)
    let cell = p.core.renderer.cellWidth, top = p.core.inset + 1
    let marked = pixel(p, p.core.inset + 4.1 * cell, top)  // in "OOM", between glyphs' ink
    let plain = pixel(p, p.core.inset + 1.1 * cell, top)
    #expect(marked.r > 200 && marked.g > 180 && marked.b < 170, "marked \(marked)")
    #expect(plain.r > 240 && plain.g > 240 && plain.b > 240, "plain \(plain)")
}

/// A prompt as starship and powerlevel10k draw it (Docs/design/09-LOOKS.md §3.2, §3.4): Nerd Font icons from
/// SpectaShell Symbols, each kept in its one cell — LastResort's box spilled over its neighbour before — Powerline
/// separators and box drawing drawn to the cell's edges, and Hangul, kana and kanji from their fallbacks. Set
/// TERMINALKIT_RENDER_OUT to get terminal-prompt.png.
@MainActor @Test func aPromptOfIconsAndBoxesStaysInItsCells() throws {
    // Cells 1, 4, 7: icons (branch, folder, Material Design's language icon), each between spaces; then a Powerline
    // arrow, box lines meeting, blocks, braille, and East Asian text.
    let narrow = "\u{F418} \u{E5FF} \u{F0335} \u{E0B0}\u{2500}\u{253C}\u{2500}\u{2580}\u{2584}\u{28FF}\u{1FB00}"
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 32
        $0.rows = 1
        $0.changedRows = [TKTerminalRow.with {
            $0.index = 0
            $0.line.runs = [run(" "), run(String(narrow.prefix(2))), run(" "), run(String(narrow.dropFirst(2).prefix(2))),
                            run(" "), run(String(narrow.dropFirst(4))), run("가あ漢", wide: true)]
        }]
        $0.cursor = TKTerminalCursor.with { $0.hidden = true }
    })
    let core = TerminalViewCore(fontSize: 13, scale: 2)
    core.setFont(size: 13, scale: 2, typeface: TerminalTypeface(font: .jetBrainsMono))
    core.theme = TerminalThemes.basicLight
    let size = CGSize(width: 2 * core.inset + 32 * core.renderer.cellWidth,
                      height: 2 * core.inset + core.renderer.cellHeight)
    core.setBounds(size)
    core.bind(m)
    let w = Int(size.width * 2), h = Int(size.height * 2)
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    pixels.withUnsafeMutableBytes { buffer in
        let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!,
                            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.translateBy(x: 0, y: CGFloat(h))
        ctx.scaleBy(x: 2, y: -2)
        core.draw(in: ctx, dirty: CGRect(origin: .zero, size: size))
        if let dir = ProcessInfo.processInfo.environment["TERMINALKIT_RENDER_OUT"], let image = ctx.makeImage(),
           let dest = CGImageDestinationCreateWithURL(
               URL(fileURLWithPath: dir).appendingPathComponent("terminal-prompt.png") as CFURL,
               UTType.png.identifier as CFString, 1, nil) {
            CGImageDestinationAddImage(dest, image, nil)
            CGImageDestinationFinalize(dest)
        }
    }
    let cell = core.renderer.cellWidth
    func ink(column: Int) -> Int {
        let x0 = Int((core.inset + CGFloat(column) * cell) * 2), x1 = Int((core.inset + CGFloat(column + 1) * cell) * 2)
        var n = 0
        for x in x0..<x1 { for y in 0..<h where pixels[(y * w + x) * 4] < 160 { n += 1 } }
        return n
    }
    // Each icon has ink in its cell, and the spaces either side of it have none.
    for column in [1, 4, 7] {
        #expect(ink(column: column) > 0, "icon at \(column)")
        #expect(ink(column: column - 1) == 0 && ink(column: column + 1) == 0, "icon at \(column) spilled")
    }
    // The box line reaches both edges of its cell: ink in its first and last pixel column.
    let lineColumn = 10
    let left = Int((core.inset + CGFloat(lineColumn) * cell) * 2), right = Int((core.inset + CGFloat(lineColumn + 1) * cell) * 2) - 1
    #expect((0..<h).contains { pixels[($0 * w + left) * 4] < 160 } && (0..<h).contains { pixels[($0 * w + right) * 4] < 160 })
}
