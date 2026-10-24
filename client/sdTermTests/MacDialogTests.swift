//
//  @file        MacDialogTests.swift
//  @description The Mac's dialog (MacDialogs.swift) lives while it is shown, so its buttons can close it: kept by no
//               one, it went at once, and a button ran its action and left the sheet up — the keep-shells question
//               opened a tab at every click and stayed (2026-10-25).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//

#if os(macOS)
import AppKit
import Testing
@testable import sdTerm

@MainActor
struct MacDialogTests {
    @Test func aDialogLivesWhileShownAndGoesWhenClosed() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400), styleMask: [.titled],
                              backing: .buffered, defer: false)
        let content = DialogContent(icon: .glyph("?", .neutral), title: "A question",
                                    actions: [DialogContent.Action(title: "OK", kind: .primary, run: { _ in })])
        weak var shown: MacDialog?
        autoreleasepool {
            shown = MacDialog.show(content, on: window)
        }
        #expect(shown != nil, "the dialog went while its sheet was up")
        #expect(window.attachedSheet != nil)
        shown?.close()
        #expect(window.attachedSheet == nil)
        #expect(shown == nil, "the dialog stayed after it closed")
    }
}
#endif
