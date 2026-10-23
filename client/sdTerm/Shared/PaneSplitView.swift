//
//  @file        PaneSplitView.swift
//  @description Draws a tab's panes (Layout's PaneTree): each split lays its children side by side or stacked at their
//               shares of its length, with a divider between two that the pointer or a finger drags (Docs/DESIGN.md
//               §6.1: one SwiftUI split view for the Mac and the iPad).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  A drag moves one divider: the two children beside it trade length, each kept at least `minimum` points, and the
//  others stay put. The new shares go to `resize` (the split's path from the root, and its shares) as the drag moves;
//  the tree is the caller's, so the view only proposes.
//
//  A pane whose place in the tree changes (a split made around it, its split dissolved) gets its terminal view built
//  again; its model keeps the screen and the history, so nothing it shows is lost.
//

import Layout
import SwiftUI
#if os(macOS)
import AppKit
#endif

struct PaneSplitView<Leaf: View>: View {
    let tree: PaneTree<UInt64>
    let resize: ([Int], [Double]) -> Void
    @ViewBuilder let leaf: (UInt64) -> Leaf

    var body: some View {
        node(tree, path: [])
    }

    private func node(_ tree: PaneTree<UInt64>, path: [Int]) -> AnyView {
        switch tree {
        case .leaf(let id):
            AnyView(leaf(id))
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
                        dividerView(after: index, total: total)
                    }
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

    private func dividerView(after index: Int, total: CGFloat) -> some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.35))
            .frame(width: axis == .horizontal ? divider : nil, height: axis == .vertical ? divider : nil)
            // The handle is wider than the line, so it is easy to hit.
            .overlay {
                Color.clear
                    .frame(width: axis == .horizontal ? 9 : nil, height: axis == .vertical ? 9 : nil)
                    .contentShape(Rectangle())
                    #if os(macOS)
                    .onHover { inside in
                        if inside {
                            (axis == .horizontal ? NSCursor.columnResize : NSCursor.rowResize).push()
                        } else {
                            NSCursor.pop()
                        }
                    }
                    #endif
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = dragStart ?? fractions
                            if dragStart == nil { dragStart = fractions }
                            let moved = axis == .horizontal ? drag.translation.width : drag.translation.height
                            resize(shares(from: start, moving: index, by: moved, total: total))
                        }
                        .onEnded { _ in dragStart = nil })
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
