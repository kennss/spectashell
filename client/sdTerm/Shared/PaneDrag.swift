//
//  @file        PaneDrag.swift
//  @description Panes and desks moved by dragging, as in cmux (Docs/design/05-WINDOWS.md §1, "Tabs and desks move by
//               dragging"): what a drag of the app's carries, and the places that take one — a pane, split on the side
//               it is dropped near or given a tab in its middle; a pane's bar of tabs, before the tab dropped on or
//               last; a desk in the strip, a tab of its pane in use or, a desk dragged, the place before it; and the
//               strip's empty end, a desk of its own or last. Each shows where the drop would go while it is over it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  The drag's item is the app's own type (`UTType.sdTermPane`, the process's only), so nothing else takes it: a pane
//  dropped on a terminal is not pasted into it, and another app sees nothing. What is dragged is the drag the app
//  started (`PaneDrag.current`), read at once by the places under it; an item provider's data comes only
//  asynchronously, after a place has had to say where the drop would go. A drop is taken only while the drop carries
//  the type, so a `current` left from an earlier drag is never used by another.
//
//  The window a drag came from is found by its id (WindowModel.window): this one, or another of the app's open windows
//  — the Mac's, an iPad's scenes. A drag whose window or desk has gone since is refused.
//

import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// A pane or desk of this app, dragged.
    static let sdTermPane = UTType(exportedAs: "ai.calidalab.sdterm.pane")
}

/// What a drag of the app's carries: a pane of a desk, or a desk, by its window.
struct PaneDragItem: Equatable {
    enum Kind: Equatable {
        case pane(PaneID)
        case desk
    }

    /// The window it was dragged from (WindowModel.id).
    let window: String
    /// The desk it was dragged from, or the desk dragged (WindowTab.id).
    let desk: UUID
    let kind: Kind

    var pane: PaneID? {
        if case .pane(let pane) = kind { pane } else { nil }
    }
}

@MainActor
enum PaneDrag {
    /// The drag the app started last.
    static var current: PaneDragItem?

    /// The item provider a drag of `item` starts with; `item` becomes the current drag.
    static func provider(_ item: PaneDragItem) -> NSItemProvider {
        current = item
        let provider = NSItemProvider()
        provider.registerDataRepresentation(for: .sdTermPane, visibility: .ownProcess) { completion in
            completion(Data(), nil)
            return nil
        }
        return provider
    }

    /// The app's drag over a place, when the drop carries one.
    static func dragged(_ info: DropInfo) -> PaneDragItem? {
        info.hasItemsConforming(to: [.sdTermPane]) ? current : nil
    }

    /// The window and desk `item` came from, as `window` finds them; nil when either has gone.
    static func source(of item: PaneDragItem, from window: WindowModel) -> (window: WindowModel, desk: WindowTab)? {
        guard let origin = window.window(item.window), let desk = origin.tabs.first(where: { $0.id == item.desk })
        else { return nil }
        return (origin, desk)
    }
}

/// Where in a pane a pane dropped goes: beside it on a side, or a tab of it.
enum PaneDropZone: Equatable {
    case edge(PaneEdge)
    case middle

    /// How near a side, as a share of the pane's width or height, a drop splits it on that side.
    static let edgeShare: CGFloat = 0.25

    /// The zone of `point` in a pane of `size`: the nearest side, when within `edgeShare` of it; else the middle.
    static func of(_ point: CGPoint, in size: CGSize) -> PaneDropZone {
        guard size.width > 0, size.height > 0 else { return .middle }
        let x = point.x / size.width, y = point.y / size.height
        let sides: [(PaneEdge, CGFloat)] = [(.left, x), (.right, 1 - x), (.top, y), (.bottom, 1 - y)]
        guard let nearest = sides.min(by: { $0.1 < $1.1 }), nearest.1 < edgeShare else { return .middle }
        return .edge(nearest.0)
    }
}

// MARK: - Drop places

extension View {
    /// Makes the view, the pane showing `shown` in desk `tab`, take a pane dropped on it (see the file notes).
    func paneDrop(model: WindowModel, tab: WindowTab, shown: PaneID) -> some View {
        modifier(PaneDropTarget(model: model, tab: tab, shown: shown))
    }

    /// Makes the view take a pane dropped on it as a tab of the pane showing `shown`, before tab `before` (nil: last).
    func paneTabDrop(model: WindowModel, tab: WindowTab, shown: PaneID, before: PaneID?) -> some View {
        modifier(PaneTabDropTarget(model: model, tab: tab, shown: shown, before: before))
    }

    /// Makes the view, desk `desk`'s pill in the strip, take a pane (a tab of its pane in use) or a desk (before it);
    /// with `desk` nil, the strip's empty end, a pane as a desk of its own or a desk last.
    func deskDrop(model: WindowModel, desk: WindowTab?) -> some View {
        modifier(DeskDropTarget(model: model, desk: desk))
    }

    /// Makes the view drag `item` (a pane's tab, a desk's pill).
    @MainActor
    func paneDrag(_ item: @escaping @MainActor () -> PaneDragItem) -> some View {
        onDrag { PaneDrag.provider(item()) }
    }
}

/// A pane: split on a side, or a tab in the middle; shown as the half it would take, or the pane outlined.
private struct PaneDropTarget: ViewModifier {
    let model: WindowModel
    let tab: WindowTab
    let shown: PaneID
    @State private var zone: PaneDropZone?
    @State private var size: CGSize = .zero

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .overlay { if let zone { highlight(zone).allowsHitTesting(false) } }
            .onDrop(of: [.sdTermPane], delegate: Delegate(target: self, zone: $zone))
    }

    @ViewBuilder private func highlight(_ zone: PaneDropZone) -> some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        let mark = shape.fill(SD.tint.opacity(0.16)).overlay(shape.strokeBorder(SD.tint, lineWidth: 2)).padding(3)
        switch zone {
        case .middle:
            mark
        case .edge(let edge):
            // The half the pane dropped would take.
            GeometryReader { geometry in
                let w = geometry.size.width, h = geometry.size.height
                let frame: CGRect = switch edge {
                case .left: CGRect(x: 0, y: 0, width: w / 2, height: h)
                case .right: CGRect(x: w / 2, y: 0, width: w / 2, height: h)
                case .top: CGRect(x: 0, y: 0, width: w, height: h / 2)
                case .bottom: CGRect(x: 0, y: h / 2, width: w, height: h / 2)
                }
                mark.frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
            }
        }
    }

    private struct Delegate: DropDelegate {
        let target: PaneDropTarget
        let zone: Binding<PaneDropZone?>

        private func item(_ info: DropInfo) -> PaneDragItem? {
            MainActor.assumeIsolated { PaneDrag.dragged(info) }.flatMap { $0.pane == nil ? nil : $0 }
        }

        func validateDrop(info: DropInfo) -> Bool { item(info) != nil }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            guard item(info) != nil else { return nil }
            zone.wrappedValue = PaneDropZone.of(info.location, in: MainActor.assumeIsolated { target.size })
            return DropProposal(operation: .move)
        }

        func dropExited(info: DropInfo) { zone.wrappedValue = nil }

        func performDrop(info: DropInfo) -> Bool {
            let dropped = PaneDropZone.of(info.location, in: MainActor.assumeIsolated { target.size })
            zone.wrappedValue = nil
            guard let item = item(info), let pane = item.pane else { return false }
            return MainActor.assumeIsolated {
                guard let (origin, desk) = PaneDrag.source(of: item, from: target.model) else { return false }
                let place: PanePlace = switch dropped {
                case .middle: .tab(of: target.shown, before: nil)
                case .edge(let edge): .beside(target.shown, edge)
                }
                target.model.movePane(pane, from: desk, of: origin, to: target.tab, at: place)
                return true
            }
        }
    }
}

/// A tab in a pane's bar (before it), or the bar (last): shown as a line where the tab would go.
private struct PaneTabDropTarget: ViewModifier {
    let model: WindowModel
    let tab: WindowTab
    let shown: PaneID
    let before: PaneID?
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: before == nil ? .trailing : .leading) {
                if targeted { Capsule().fill(SD.tint).frame(width: 3).padding(.vertical, 3).allowsHitTesting(false) }
            }
            .onDrop(of: [.sdTermPane], delegate: Delegate(target: self, targeted: $targeted))
    }

    private struct Delegate: DropDelegate {
        let target: PaneTabDropTarget
        let targeted: Binding<Bool>

        private func item(_ info: DropInfo) -> PaneDragItem? {
            MainActor.assumeIsolated { PaneDrag.dragged(info) }.flatMap { $0.pane == nil ? nil : $0 }
        }

        func validateDrop(info: DropInfo) -> Bool { item(info) != nil }
        func dropEntered(info: DropInfo) { targeted.wrappedValue = item(info) != nil }
        func dropExited(info: DropInfo) { targeted.wrappedValue = false }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            item(info) == nil ? nil : DropProposal(operation: .move)
        }

        func performDrop(info: DropInfo) -> Bool {
            targeted.wrappedValue = false
            guard let item = item(info), let pane = item.pane else { return false }
            return MainActor.assumeIsolated {
                guard let (origin, desk) = PaneDrag.source(of: item, from: target.model) else { return false }
                target.model.movePane(pane, from: desk, of: origin, to: target.tab,
                                      at: .tab(of: target.shown, before: target.before))
                return true
            }
        }
    }
}

/// A desk's pill — a pane as a tab of its pane in use (the pill outlined), a desk before it (a line) — or the strip's
/// empty end — a pane as a desk of its own, a desk last (a line).
private struct DeskDropTarget: ViewModifier {
    let model: WindowModel
    let desk: WindowTab?
    @State private var targeted: PaneDragItem.Kind?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: desk == nil ? .trailing : .leading) {
                switch targeted {
                case .pane where desk != nil:
                    RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(SD.tint, lineWidth: 2)
                        .allowsHitTesting(false)
                case .some:
                    Capsule().fill(SD.tint).frame(width: 3).padding(.vertical, 6).allowsHitTesting(false)
                case nil:
                    EmptyView()
                }
            }
            .onDrop(of: [.sdTermPane], delegate: Delegate(target: self, targeted: $targeted))
    }

    private struct Delegate: DropDelegate {
        let target: DeskDropTarget
        let targeted: Binding<PaneDragItem.Kind?>

        private func item(_ info: DropInfo) -> PaneDragItem? { MainActor.assumeIsolated { PaneDrag.dragged(info) } }

        func validateDrop(info: DropInfo) -> Bool { item(info) != nil }
        func dropEntered(info: DropInfo) { targeted.wrappedValue = item(info)?.kind }
        func dropExited(info: DropInfo) { targeted.wrappedValue = nil }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            item(info) == nil ? nil : DropProposal(operation: .move)
        }

        func performDrop(info: DropInfo) -> Bool {
            targeted.wrappedValue = nil
            guard let item = item(info) else { return false }
            return MainActor.assumeIsolated {
                let model = target.model
                guard let (origin, from) = PaneDrag.source(of: item, from: model) else { return false }
                switch (item.kind, target.desk) {
                case (.pane(let pane), let desk?):
                    // A tab of the desk's pane in use.
                    let shown = desk.tab.shown(of: desk.tab.focus) ?? desk.tab.tree.first
                    model.movePane(pane, from: from, of: origin, to: desk, at: .tab(of: shown, before: nil))
                case (.pane(let pane), nil):
                    model.movePaneToNewDesk(pane, from: from, of: origin)
                case (.desk, let desk):
                    model.moveDesk(from, of: origin, before: desk)
                }
                return true
            }
        }
    }
}
