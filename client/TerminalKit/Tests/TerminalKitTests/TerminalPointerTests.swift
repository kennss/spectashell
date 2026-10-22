//
//  @file        TerminalPointerTests.swift
//  @description Where a pointer's press goes (TerminalViewCore.pointerGoesToProgram, used by the Mac's view and the
//               iPad's trackpad and mouse alike): to the program only while it tracks the mouse, and never with Shift
//               held — Shift-drag selects locally under vim, htop or tmux (xterm's convention). The iPad's pointer had
//               no such bypass, so its text could not be selected while such a program ran.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-20
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalPointerTests.swift on 2026-10-23.
//

import Testing
@testable import TerminalKit

/// A 10 × 3 terminal whose program tracks the mouse as `mouse` says.
@MainActor private func terminal(mouse: TKTerminalMouseTracking) throws -> TerminalViewCore {
    let model = TerminalModel(id: TerminalID(1))
    try model.apply(TKTerminalFrame.with {
        $0.seq = 1
        $0.startOver = true
        $0.columns = 10
        $0.rows = 3
        $0.modes.mouse = mouse
    })
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    core.bind(model)
    return core
}

@MainActor @Test func aPointerSelectsLocallyWhileNoProgramTracksTheMouse() throws {
    let core = try terminal(mouse: .unspecified)
    #expect(!core.pointerGoesToProgram(shiftHeld: false))
    #expect(!core.pointerGoesToProgram(shiftHeld: true))
}

@MainActor @Test func shiftKeepsThePointerLocalWhileAProgramTracksTheMouse() throws {
    for mode in [TKTerminalMouseTracking.press, .pressRelease, .drag, .motion] {
        let core = try terminal(mouse: mode)
        #expect(core.pointerGoesToProgram(shiftHeld: false), "\(mode): a plain press is the program's")
        #expect(!core.pointerGoesToProgram(shiftHeld: true), "\(mode): Shift selects locally")
    }
}
