//
//  @file        PaneSplitView.swift
//  @description Draws a tab's panes (Layout's PaneTree): each split lays its children side by side or stacked at their
//               shares of its length, with a divider between two that the pointer or a finger drags
//               (Docs/design/05-WINDOWS.md §1: one SwiftUI split view for the Mac and the iPad).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-02
//
//  A drag moves one divider: the two children beside it trade length, each kept at least `minimum` points, and the
//  others stay put. A double-click (a double tap on the iPad) on a divider gives those two half of their length each
//  (SplitShares.evened), through `resize` as a drag does; on the Mac it is the drag's own click, counted by AppKit
//  (`drag(after:total:)`). The new shares go to `resize` (the split's path from the root, and its shares) as the drag moves;
//  the tree is the caller's, so the view only proposes.
//
//  Each divider's handle lies over the panes, centred on its line (`handle` wide: 10 points on the Mac, 22 for a finger),
//  not in the line's place, where the pane after it covered half of it; on the Mac its pointer is set as the pointer
//  moves over it, so the terminal beneath, which sets the arrow as the pointer leaves it, does not take it away.
//
//  A pane whose place in the tree changes (a split made around it, its split dissolved) gets its terminal view built
//  again; its model keeps the screen and the history, so nothing it shows is lost. So does a place that shows another
//  pane — a pane's other tab (05-WINDOWS.md §1): each leaf is told apart by its pane, not only by its place. Told by
//  place alone, the tab shown before kept its view, given the new tab's model; already first responder, it never said it
//  took the keyboard, the window kept the earlier tab as the one in use, and the tab the user typed in was marked unread
//  by its program's "Finished" and stayed amber (2026-11-02, PaneSplitIdentityTests).
//

import Layout
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct PaneSplitView<Leaf: View>: View {
    let tree: PaneTree<PaneID>
    let resize: ([Int], [Double]) -> Void
    @ViewBuilder let leaf: (PaneID) -> Leaf

    var body: some View {
        node(tree, path: [])
    }

    private func node(_ tree: PaneTree<PaneID>, path: [Int]) -> AnyView {
        switch tree {
        case .leaf(let id):
            AnyView(leaf(id).id(id))
        case .split(let axis, let children, let fractions):
            AnyView(SplitNode(axis: axis, count: children.count, fractions: fractions,
                              resize: { resize(path, $0) }) { index in
                node(children[index], path: path + [index])
            })
        }
    }
}

/// One split: its children at their shares, and the dividers between them.
private struct SplitNode<Child: View>: View {
    let axis: SplitAxis
    let count: Int
    let fractions: [Double]
    let resize: ([Double]) -> Void
    @ViewBuilder let child: (Int) -> Child

    /// The thickness of a divider, and the least length a child keeps when one is dragged.
    private let divider: CGFloat = 1
    private let minimum: CGFloat = 60
    /// How wide a divider's handle is, across the line: what the pointer or a finger finds it by.
    #if os(macOS)
    private let handle: CGFloat = 10
    #else
    private let handle: CGFloat = 22
    #endif
    /// The shares when the drag in progress began.
    @State private var dragStart: [Double]?

    var body: some View {
        GeometryReader { geometry in
            let total = length(of: geometry.size) - divider * CGFloat(count - 1)
            let lengths = fractions.map { CGFloat($0) * max(total, 0) }
            stack {
                ForEach(0..<count, id: \.self) { index in
                    child(index)
                        .frame(width: axis == .horizontal ? lengths[index] : nil,
                               height: axis == .vertical ? lengths[index] : nil)
                    if index < count - 1 {
                        Rectangle()
                            .fill(Color.secondary.opacity(0.35))
                            .frame(width: axis == .horizontal ? divider : nil,
                                   height: axis == .vertical ? divider : nil)
                    }
                }
            }
            // The handles lie over every pane, each centred on its line: laid in the line's place, the pane after it,
            // drawn later, covered half of the handle, and the line could be taken on one side only (2026-10-27).
            .overlay(alignment: .topLeading) {
                ForEach(0..<max(count - 1, 0), id: \.self) { index in
                    let at = lengths[0...index].reduce(0, +) + divider * CGFloat(index) + divider / 2 - handle / 2
                    handleView(after: index, total: total)
                        .frame(width: axis == .horizontal ? handle : geometry.size.width,
                               height: axis == .vertical ? handle : geometry.size.height)
                        .offset(x: axis == .horizontal ? at : 0, y: axis == .vertical ? at : 0)
                }
            }
        }
    }

    @ViewBuilder private func stack<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if axis == .horizontal {
            HStack(spacing: 0, content: content)
        } else {
            VStack(spacing: 0, content: content)
        }
    }

    private func length(of size: CGSize) -> CGFloat {
        axis == .horizontal ? size.width : size.height
    }

    /// The handle of the divider after child `index`: wider than its line, so it is easy to hit.
    private func handleView(after index: Int, total: CGFloat) -> some View {
        Color.clear
            .contentShape(Rectangle())
            #if os(macOS)
            // The resize pointer, set again as the pointer moves over the handle: the terminal beneath sets the arrow
            // once as the pointer leaves its uncovered part (TerminalNSView), and a pointer pushed on entering and
            // popped on leaving lost to it now and then, so the pointer came and went (Kennt, 2026-10-27).
            .onContinuousHover { phase in
                switch phase {
                case .active: (axis == .horizontal ? NSCursor.columnResize : NSCursor.rowResize).set()
                case .ended: NSCursor.arrow.set()
                }
            }
            #endif
            .gesture(drag(after: index, total: total))
            #if os(iOS)
            .simultaneousGesture(TapGesture(count: 2).onEnded {
                resize(SplitShares.evened(fractions, at: index))
            })
            #endif
    }

    /// The divider's drag; on the Mac also its double-click, read from the click's own count — AppKit's, at the user's
    /// double-click speed — as the drag ends where it began, so the two are one gesture and never compete for a click.
    /// Checked on the Mac on 2026-10-27: the second click's mouse-up is the event in hand, its count 2.
    private func drag(after index: Int, total: CGFloat) -> some Gesture {
        #if os(macOS)
        let least: CGFloat = 0
        #else
        let least: CGFloat = 1
        #endif
        return DragGesture(minimumDistance: least, coordinateSpace: .global)
            .onChanged { drag in
                let start = dragStart ?? fractions
                if dragStart == nil { dragStart = fractions }
                let moved = axis == .horizontal ? drag.translation.width : drag.translation.height
                if abs(moved) >= 1 { resize(shares(from: start, moving: index, by: moved, total: total)) }
            }
            .onEnded { drag in
                dragStart = nil
                #if os(macOS)
                let moved = axis == .horizontal ? drag.translation.width : drag.translation.height
                if abs(moved) < 1, (NSApp.currentEvent?.clickCount ?? 0) >= 2 {
                    resize(SplitShares.evened(fractions, at: index))
                }
                #endif
            }
    }

    /// `start` with the divider after child `index` moved by `delta` points, both children kept at least `minimum`.
    private func shares(from start: [Double], moving index: Int, by delta: CGFloat, total: CGFloat) -> [Double] {
        guard total > 0 else { return start }
        let before = CGFloat(start[index]) * total, after = CGFloat(start[index + 1]) * total
        let pair = before + after
        let limit = min(minimum, pair / 2)
        let newBefore = min(max(before + delta, limit), pair - limit)
        var out = start
        out[index] = Double(newBefore / total)
        out[index + 1] = Double((pair - newBefore) / total)
        return out
    }
}
