//
//  @file        TerminalCoveredTests.swift
//  @description A terminal view covered by what its user draws over it (setCovered, TerminalPaneView.covered): it gives
//               up the keyboard, refuses it while covered — asked, or given back — and takes it back when uncovered,
//               only if it held it; on the iPhone, with the on-screen keyboard as it was. Kennt on the iPhone,
//               2026-10-26: the keyboard stayed up over the tab switcher, over its lower half and New Tab — the app's
//               resign went down the responder chain, and the view, declining actions it has no menu item for, let it
//               pass.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-26
//

import Testing
@testable import TerminalKit

#if os(iOS)
import UIKit

@MainActor @Test func aCoveredTerminalGivesUpTheKeyboardUntilUncovered() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let view = TerminalUIView(fontSize: 14)
    view.frame = window.bounds
    window.addSubview(view)
    window.makeKeyAndVisible()
    view.takeKeyboard()
    try #require(view.isFirstResponder)

    view.setCovered(true)
    #expect(!view.isFirstResponder)
    #expect(!view.becomeFirstResponder(), "UIKit giving the keyboard back")
    view.takeKeyboard()
    #expect(!view.isFirstResponder, "asked while covered")
    view.setCovered(false)
    #expect(view.isFirstResponder)

    // Not holding it when covered, it takes nothing back.
    _ = view.resignFirstResponder()
    view.setCovered(true)
    view.setCovered(false)
    #expect(!view.isFirstResponder)
}

@MainActor @Test func anUncoveredTerminalKeepsItsOnScreenKeyboardAsItWas() throws {
    let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 390, height: 844))
    let view = TerminalUIView(fontSize: 14)
    view.frame = window.bounds
    window.addSubview(view)
    window.makeKeyAndVisible()
    view.takeKeyboard()
    try #require(view.isFirstResponder)
    view.rowKey(.keyboard) // ⌨: the on-screen keyboard put away, the key row kept
    try #require(view.inputView != nil)

    view.setCovered(true)
    view.takeKeyboard() // the pane chosen again under the switcher
    view.setCovered(false)
    #expect(view.isFirstResponder)
    #expect(view.inputView != nil, "the on-screen keyboard stays away")
}
#endif

#if os(macOS)
import AppKit

@MainActor @Test func aCoveredTerminalGivesUpTheKeyboardUntilUncoveredOnTheMac() throws {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
                          backing: .buffered, defer: true)
    let view = TerminalNSView(fontSize: 14)
    view.frame = window.contentView!.bounds
    window.contentView!.addSubview(view)
    view.takeKeyboard()
    try #require(window.firstResponder === view)

    view.setCovered(true)
    #expect(window.firstResponder !== view)
    window.makeFirstResponder(view)
    #expect(window.firstResponder !== view, "AppKit giving the keyboard back")
    view.takeKeyboard()
    #expect(window.firstResponder !== view, "asked while covered")
    view.setCovered(false)
    #expect(window.firstResponder === view)

    window.makeFirstResponder(nil)
    view.setCovered(true)
    view.setCovered(false)
    #expect(window.firstResponder !== view)
}
#endif
