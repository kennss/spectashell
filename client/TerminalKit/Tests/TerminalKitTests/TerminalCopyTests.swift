//
//  @file        TerminalCopyTests.swift
//  @description The Mac's Copy (TerminalNSView.validateMenuItem): with nothing selected it is off in a shell, so
//               Command-C beeps there as anywhere on the Mac, and on while the program tracks the mouse, where a drag
//               selects in the program and the program copies (Claude Code, OSC 52) — Command-C typed after it beeped
//               though the text was copied (Kennt, 2026-11-02).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-02
//  @lastUpdated 2026-11-02
//

import Testing
@testable import TerminalKit

#if os(macOS)
import AppKit

@MainActor
private func copyEnabled(mouse: TKTerminalMouseTracking) throws -> Bool {
    let model = TerminalModel(id: TerminalID(1))
    try model.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 20
        $0.rows = 4
        $0.modes = TKTerminalModes.with { $0.mouse = mouse }
    })
    let view = TerminalNSView(fontSize: 14)
    view.frame = NSRect(x: 0, y: 0, width: 400, height: 200)
    view.core.bind(model)
    let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
    return view.validateMenuItem(copy)
}

@MainActor @Test func copyWithNothingSelectedIsOffInAShell() throws {
    #expect(try !copyEnabled(mouse: .unspecified))
}

@MainActor @Test func copyIsOnWhileTheProgramTracksTheMouse() throws {
    #expect(try copyEnabled(mouse: .drag))
}
#endif
