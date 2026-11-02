//
//  @file        PaneSplitIdentityTests.swift
//  @description A pane that shows another of its tabs gets a view of its own for it (PaneSplitView): a split's
//               children were told apart by their place alone, so the terminal view of the tab shown before stayed,
//               given the new tab's model; already first responder, it never said it took the keyboard, the window
//               kept the earlier tab as the one in use, and a program's "Finished" in the tab the user was typing in
//               was marked unread and stayed amber (2026-11-02, the Mac: SS behind SShell, the attention log's
//               "focus=terminal(4)" while 3 was in front).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-02
//  @lastUpdated 2026-11-02
//

#if os(macOS)
import AppKit
import Layout
import SwiftUI
import Testing
@testable import sdTerm

@MainActor
@Suite(.serialized)
struct PaneSplitIdentityTests {
    /// The panes a view was made for, in order.
    final class Made {
        var panes: [PaneID] = []
    }

    /// A pane's stand-in for its terminal view: it records each view made.
    struct Probe: NSViewRepresentable {
        let pane: PaneID
        let made: Made

        func makeNSView(context: Context) -> NSView {
            made.panes.append(pane)
            return NSView()
        }

        func updateNSView(_ view: NSView, context: Context) {}
    }

    @Test func aPaneShowingAnotherTabGetsAViewForIt() {
        let made = Made()
        let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 640, height: 320), styleMask: [.titled],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: AnyView(EmptyView()))
        window.contentView = hosting
        func show(_ second: PaneID) {
            let tree = PaneTree<PaneID>.split(axis: .horizontal, children: [.leaf(.terminal(1)), .leaf(second)],
                                              fractions: [0.5, 0.5])
            hosting.rootView = AnyView(PaneSplitView(tree: tree, resize: { _, _ in }) { pane in
                Probe(pane: pane, made: made)
            })
            hosting.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        }
        show(.terminal(2))
        #expect(made.panes == [.terminal(1), .terminal(2)])
        // The second pane shows its other tab, in the same place.
        show(.terminal(3))
        #expect(made.panes == [.terminal(1), .terminal(2), .terminal(3)],
                "the view of tab 2 was kept for tab 3, so tab 3 never takes the keyboard")
        window.close()
    }
}
#endif
