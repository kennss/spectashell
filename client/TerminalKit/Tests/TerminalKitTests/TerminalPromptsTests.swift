//
//  @file        TerminalPromptsTests.swift
//  @description A terminal view's use of shell integration's marks (TerminalPrompts.swift): Previous Prompt from the live
//               screen goes to the prompt before the current one and on up, Next Prompt back down and past the last to the
//               live screen; Select Output selects the output of the command moved to, else the last one, and Copy
//               Output's text has no final line break; the popup menu offers the output of the command under the
//               pointer; the margin explains a mark; a failed command's mark is drawn red; the terminal's commands
//               (TerminalAction) name actions both views answer, with sdterm's shortcuts, and are enabled only when
//               there is something to act on.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-19
//  @lastUpdated 2026-10-31
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalPromptsTests.swift on 2026-10-23.
//  Changed: SiliconDesk's device-action test became the TerminalAction test.
//

import CoreGraphics
import Foundation
import Testing
@testable import TerminalKit

/// `ls` (output a, b), `false` (none), `make` (fails after 25 s), then the current prompt: four lines of history and a
/// screen of four rows.
@MainActor
private func markedTerminal() throws -> TerminalModel {
    func marked(_ text: String, _ build: (inout TKTerminalMark) -> Void = { _ in }) -> TKTerminalLine {
        var l = TKTerminalLine.with { $0.runs = [TKTerminalRun.with { $0.text = text }] }
        var mark = TKTerminalMark()
        build(&mark)
        if mark != TKTerminalMark() { l.mark = mark }
        return l
    }
    func end(_ code: Int32, ms: UInt64) -> TKTerminalCommandEnd {
        TKTerminalCommandEnd.with { $0.exitCode = code; $0.durationMs = ms }
    }
    let lines = [
        marked("$ ls") { $0.prompt = true },
        marked("a") { $0.output = true; $0.command = "ls" },
        marked("b"),
        marked("$ false") { $0.end = end(0, ms: 40); $0.prompt = true },
        marked("$ make") { $0.output = true; $0.command = "false"; $0.end = end(1, ms: 5); $0.prompt = true },
        marked("building") { $0.output = true; $0.command = "make" },
        marked("error"),
        marked("$") { $0.end = end(2, ms: 25_000); $0.prompt = true },
    ]
    let m = TerminalModel(id: TerminalID(1))
    try m.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 20
        $0.rows = 4
        $0.historyPrepend = Array(lines[0..<4])
        $0.changedRows = (0..<4).map { i in TKTerminalRow.with { $0.index = UInt32(i); $0.line = lines[4 + i] } }
        $0.cursor = TKTerminalCursor.with { $0.row = 3; $0.column = 2 }
    })
    return m
}

@MainActor
private func core(for m: TerminalModel) -> TerminalViewCore {
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    core.theme = TerminalThemes.basicLight
    core.setBounds(CGSize(width: 2 * core.inset + 20 * core.renderer.cellWidth,
                          height: 2 * core.inset + 4 * core.renderer.cellHeight))
    core.bind(m)
    return core
}

/// A point on view row `row`.
@MainActor
private func point(_ core: TerminalViewCore, row: Int, x: CGFloat = 20) -> CGPoint {
    CGPoint(x: x, y: core.inset + (CGFloat(row) + 0.5) * core.renderer.cellHeight)
}

@MainActor @Test func movingBetweenPromptsAndTheirOutput() throws {
    let m = try markedTerminal()
    let core = core(for: m)
    #expect(core.topLine == 4)

    // From the live screen: the prompt before the current one, then on up.
    #expect(core.jumpToPrompt(older: true) && core.topLine == 4 && core.jumpedPrompt == m.historyBase + 4)
    #expect(core.jumpToPrompt(older: true) && core.topLine == 3)
    #expect(core.jumpToPrompt(older: true) && core.topLine == 0)
    #expect(!core.jumpToPrompt(older: true) && core.topLine == 0)

    // The output actions act on the command moved to.
    #expect(core.selectOutput() && core.selectedText() == "a\nb")
    #expect(core.outputText() == "a\nb")

    // Back down; past the last prompt, the live screen.
    #expect(core.jumpToPrompt(older: false) && core.jumpedPrompt == m.historyBase + 3)
    #expect(core.outputText() == nil) // false printed nothing
    #expect(core.jumpToPrompt(older: false) && core.jumpToPrompt(older: false))
    #expect(!core.jumpToPrompt(older: false) && core.scrollOffset == 0 && core.jumpedPrompt == nil)

    // With nothing moved to: the last command that ran.
    #expect(core.outputText() == "building\nerror")

    // The popup menu offers the output of the command under the pointer (row 1: "building").
    let labels = core.popupMenuItems(at: point(core, row: 1), copyText: { _ in }, canPaste: false, copy: {}, paste: {},
                                     selectAll: {}).map(\.label)
    #expect(labels.contains("Select Output") && labels.contains("Copy Output"))
    #expect(core.selectOutput(at: point(core, row: 2)) && core.selectedText() == "building\nerror")

    // The margin explains the mark of make's prompt (row 0).
    #expect(core.promptMarkHelp(at: point(core, row: 0, x: 2)) == "make\nFailed with exit status 2, ran 25 s")
    #expect(core.promptMarkHelp(at: point(core, row: 1, x: 2)) == nil)
    #expect(core.promptMarkHelp(at: point(core, row: 0, x: 30)) == nil)
}

@MainActor @Test func aFailedCommandsMarkIsRed() throws {
    let core = core(for: try markedTerminal())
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
    func pixel(row: Int) -> (r: UInt8, g: UInt8, b: UInt8) {
        let y = Int(point(core, row: row).y), x = 3
        let i = (y * w + x) * 4
        return (pixels[i], pixels[i + 1], pixels[i + 2])
    }
    let failed = pixel(row: 0), plain = pixel(row: 1)
    #expect(failed.r > 180 && failed.g < 100 && failed.b < 100)
    #expect(plain.r > 240 && plain.g > 240 && plain.b > 240)
}

@MainActor @Test func theTerminalCommandsAreActionsTheViewsAnswer() throws {
    #expect(TerminalAction.previousPrompt.selector == NSSelectorFromString("terminalPreviousPrompt:"))
    #expect(TerminalAction.copyOutput.selector == NSSelectorFromString("terminalCopyOutput:"))
    #expect(TerminalAction.previousPrompt.shortcut?.modifiers == [.command, .shift])
    #expect(TerminalAction.selectOutput.shortcut?.key == "a" && TerminalAction.copyOutput.shortcut == nil)
    #expect(TerminalAction.findNext.shortcut == TerminalShortcut("g", modifiers: .command))
    for action in TerminalAction.allCases {
        #if os(macOS)
        #expect(TerminalNSView.instancesRespond(to: action.selector), "\(action)")
        #else
        #expect(TerminalUIView.instancesRespond(to: action.selector), "\(action)")
        #endif
    }

    // Enabled only with something to act on: no model, nothing; no find bar, no Find; prompts and output once shell
    // integration marked them; anything else is not the terminal's to say.
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    #expect(core.canPerform(TerminalAction.pasteHistory.selector) == false)
    core.bind(try markedTerminal())
    #expect(core.canPerform(TerminalAction.find.selector) == false)
    let find = TerminalFind()
    core.find = find
    #expect(core.canPerform(TerminalAction.find.selector) == true)
    #expect(core.canPerform(TerminalAction.previousPrompt.selector) == true)
    #expect(core.canPerform(TerminalAction.copyOutput.selector) == true)
    #expect(core.canPerform(NSSelectorFromString("copy:")) == nil)
    let plain = TerminalModel(id: TerminalID(2))
    try plain.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 20
        $0.rows = 4
    })
    core.bind(plain)
    #expect(core.canPerform(TerminalAction.nextPrompt.selector) == false)
    #expect(core.canPerform(TerminalAction.selectOutput.selector) == false)
}
