//
//  @file        TerminalDropTests.swift
//  @description Files dropped on a terminal are typed as their paths: paths quoted for a POSIX shell as macOS Terminal
//               quotes them — a backslash before each special character, single quotes around a name with control
//               characters — each followed by a space; and the pane is a drop target for the user's handler, over its
//               whole width.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-16
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalDropTests.swift on 2026-10-23. Changed:
//  the drop target is the pane's (TerminalPaneView with a TerminalDropHandler), not a SiliconDesk widget's.
//

import Foundation
import SwiftUI
import Testing
import UniformTypeIdentifiers
@testable import TerminalKit

@Test func droppedPathsAreQuotedForTheShell() {
    #expect(TerminalDrop.quoted("/home/kennt/ComfyUI/output/z-image_00023_.png") == "/home/kennt/ComfyUI/output/z-image_00023_.png")
    #expect(TerminalDrop.quoted("/home/kennt/Downloads/Screenshot 2026-10-16 at 1.22.17 PM.png")
            == #"/home/kennt/Downloads/Screenshot\ 2026-10-16\ at\ 1.22.17\ PM.png"#)
    #expect(TerminalDrop.quoted("/home/u/a&b (copy)'s $HOME [1].txt") == #"/home/u/a\&b\ \(copy\)\'s\ \$HOME\ \[1\].txt"#)
    #expect(TerminalDrop.quoted("/home/u/바탕화면/사진.png") == "/home/u/바탕화면/사진.png")
    #expect(TerminalDrop.quoted("/home/u/two\nlines") == "'/home/u/two\nlines'")
    #expect(TerminalDrop.quoted("/home/u/it's\nhere") == "'/home/u/it'\\''s\nhere'")
    #expect(TerminalDrop.typed(["/a b", "/c"]) == #"/a\ b /c "#)
}

#if os(macOS)
import AppKit

@MainActor @Test func aPaneTakesDropsForItsHandler() throws {
    let handler = TerminalDropHandler(types: [.item]) { _ in true }
    let pane = TerminalPaneView(model: nil, hooks: TerminalHooks(send: { _ in }, resize: { _ in }, drop: handler))
    let hosting = NSHostingView(rootView: pane)
    let platform = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled],
                            backing: .buffered, defer: false)
    platform.isReleasedWhenClosed = false
    platform.contentView = hosting
    hosting.layoutSubtreeIfNeeded()
    defer { platform.close() }
    func all(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(all) }
    let targets = all(hosting).filter { !$0.registeredDraggedTypes.isEmpty }
    // Over the whole pane, for the kinds the handler names.
    #expect(targets.contains {
        $0.registeredDraggedTypes.contains(NSPasteboard.PasteboardType("public.item"))
            && hosting.convert($0.bounds, from: $0).width >= 400
    })
}
#endif
