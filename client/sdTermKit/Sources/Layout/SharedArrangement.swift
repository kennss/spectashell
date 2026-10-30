//
//  @file        SharedArrangement.swift
//  @description A desk of several shells as its keepers keep it, so another device can open it whole from Running
//               (Docs/design/05-WINDOWS.md §1, "A desk of several shells is told to their keepers"): what a desk
//               tells each of its shells' keepers, the desks read back from the shells a device lists, and a desk
//               fitted to a smaller window, the panes that do not fit set apart.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  A desk is told as JSON (`encoded`), the keeper's `arrangement` (engine/Docs/KEEPER.md §3), which keeps it as given
//  and reads nothing of it. Its panes are the layout's (`SavedTab`), named by keeper id only: a host, a folder, a
//  command to resume are the device's to know, and pages stay on the device that opened them.
//
//  `at` is when the desk last changed, in milliseconds since 1970, on the device that holds it (`ArrangementClock`):
//  it orders that desk's copies, which only that device writes, so devices' clocks are never compared. A save with
//  nothing new keeps it, so the JSON is the same and no keeper is written again.
//
//  A shell carries the copy of its desk last written to it. Moved to another desk of the same device, it carries that
//  desk's; moved out to a desk of its own, it keeps the old copy, which a newer copy of that desk, without it, then
//  outvotes (`SharedDesks.desks`). A desk of one shell is never told, so a shell opened alone elsewhere to look at it
//  stays in its desk.
//
//  Fitting (`DeskFit`): a split whose panes cannot all keep the minimum gives up its smallest, again until they can;
//  the panes given up keep their reading order. Lengths are in points, the window's, a divider's thickness taken
//  from each split's length. A desk restored here keeps the panes that fit, and those given up become tabs of their
//  neighbours, so it stays one desk (`RestoredTab.fitted`); with no room to fit, as on the iPhone, which shows a desk's
//  panes one at a time, it opens whole.
//

import Foundation

/// A desk of several shells, as told to its shells' keepers.
public struct SharedArrangement: Codable, Equatable, Sendable {
    /// The desk's own id on the device that holds it.
    public var id: String
    /// That device's name ("MacBook Pro"), for "Open as on MacBook Pro".
    public var device: String
    /// When the desk last changed there, milliseconds since 1970 (see the file notes).
    public var at: Double
    /// Its panes, each named by its shell's keeper id, and the pane in use.
    public var tab: SavedTab

    public init(id: String, device: String, at: Double = 0, tab: SavedTab) {
        self.id = id
        self.device = device
        self.at = at
        self.tab = tab
    }

    /// The desk of `tab`, a desk as the layout saves it, cut to what its keepers keep: its shells by keeper id, in their
    /// splits and pane tabs, its pages left out; nil when it holds fewer than two shells, a desk not told.
    public init?(id: String, device: String, tab: SavedTab) {
        func shell(_ pane: SavedPane) -> SavedPane? {
            pane.page == nil && !pane.keeper.isEmpty ? SavedPane(keeper: pane.keeper, tabName: pane.tabName) : nil
        }
        let tree = tab.root.tree?.compactMap { pane -> SavedPane? in
            guard !pane.tabs.isEmpty else { return shell(pane) }
            let kept = pane.tabs.indices.compactMap { index in shell(pane.tabs[index]).map { (index, $0) } }
            guard kept.count > 1 else { return kept.first?.1 }
            let shown = kept.firstIndex { $0.0 == pane.selected } ?? 0
            return SavedPane(tabs: kept.map(\.1), selected: shown)
        }
        guard let tree else { return nil }
        let keepers = tree.leaves.flatMap(\.members).map(\.keeper)
        guard keepers.count > 1 else { return nil }
        let focus = keepers.contains(tab.focus) ? tab.focus : keepers[0]
        self.init(id: id, device: device, at: 0, tab: SavedTab(root: SavedPane(tree), focus: focus, name: tab.name))
    }

    /// Its shells' keeper ids, in reading order.
    public var keepers: [String] {
        tab.root.tree?.leaves.flatMap(\.members).map(\.keeper) ?? []
    }

    /// The JSON its keepers keep: the same desk always reads the same, its keys sorted.
    public var encoded: String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(self) else { return "" }
        return String(decoding: data, as: UTF8.self)
    }

    /// The desk a keeper keeps; nil for none, or for what is not one.
    public static func decoded(_ text: String) -> SharedArrangement? {
        guard !text.isEmpty else { return nil }
        return try? JSONDecoder().decode(SharedArrangement.self, from: Data(text.utf8))
    }
}

/// Stamps each desk with when it last changed (`SharedArrangement.at`): the time of the save that changed it, kept
/// through saves that did not.
public struct ArrangementClock: Sendable {
    private var last: [String: (content: SharedArrangement, at: Double)] = [:]

    public init() {}

    /// `desk` with its time: the one it had when it was last stamped as it is, else `now`.
    public mutating func stamp(_ desk: SharedArrangement, now: Double) -> SharedArrangement {
        var content = desk
        content.at = 0
        var stamped = desk
        if let previous = last[desk.id], previous.content == content {
            stamped.at = previous.at
        } else {
            stamped.at = now
            last[desk.id] = (content, now)
        }
        return stamped
    }

    /// Forgets the desks not among `ids`, closed since.
    public mutating func keep(only ids: Set<String>) {
        last = last.filter { ids.contains($0.key) }
    }
}

/// A desk read back from the shells a device lists: its newest copy, and those of its shells listed.
public struct ArrangedDesk: Equatable, Sendable, Identifiable {
    public let arrangement: SharedArrangement
    /// The keeper ids of its shells that were listed, in its reading order.
    public let members: [String]

    public var id: String { arrangement.id }

    public init(arrangement: SharedArrangement, members: [String]) {
        self.arrangement = arrangement
        self.members = members
    }
}

public enum SharedDesks {
    /// The desks of `shells` — each listed shell's keeper id and the arrangement its keeper keeps — of two shells or
    /// more, newest first: those that carry one desk's id, its newest copy saying which belong (see the file notes).
    public static func desks(_ shells: [(keeper: String, arrangement: String)]) -> [ArrangedDesk] {
        var copies: [String: [(keeper: String, desk: SharedArrangement)]] = [:]
        for shell in shells {
            guard let desk = SharedArrangement.decoded(shell.arrangement) else { continue }
            copies[desk.id, default: []].append((shell.keeper, desk))
        }
        var out: [ArrangedDesk] = []
        for (_, carried) in copies {
            // The newest copy; of two alike in time, the one whose JSON sorts last, so every device picks the same.
            guard let newest = carried.map(\.desk).max(by: { a, b in
                a.at != b.at ? a.at < b.at : a.encoded < b.encoded
            }) else { continue }
            let carriers = Set(carried.map(\.keeper))
            let members = newest.keepers.filter { carriers.contains($0) }
            if members.count > 1 { out.append(ArrangedDesk(arrangement: newest, members: members)) }
        }
        return out.sorted { a, b in
            a.arrangement.at != b.arrangement.at ? a.arrangement.at > b.arrangement.at : a.id < b.id
        }
    }
}

/// A desk's panes fitted to a window.
public enum DeskFit {
    /// `tree` laid out in `width` × `height` points with every pane at least `minimum` (width, height) — the splits that
    /// cannot keep it giving up their smallest pane, again until they can — and the panes given up (`apart`), in the
    /// tree's reading order. `divider` is a divider's thickness. A tree of one pane is kept whatever its size.
    public static func fit<Leaf: Hashable & Sendable>(_ tree: PaneTree<Leaf>, width: Double, height: Double,
                                                     minimum: (width: Double, height: Double),
                                                     divider: Double = 1) -> (tree: PaneTree<Leaf>, apart: [Leaf]) {
        let order = tree.leaves
        var apart: [Leaf] = []
        let fitted = fit(tree, width: width, height: height, minimum: minimum, divider: divider, apart: &apart)
        let left = Set(apart)
        return (fitted, order.filter { left.contains($0) })
    }

    private static func fit<Leaf: Hashable & Sendable>(_ tree: PaneTree<Leaf>, width: Double, height: Double,
                                                      minimum: (width: Double, height: Double), divider: Double,
                                                      apart: inout [Leaf]) -> PaneTree<Leaf> {
        guard case .split(let axis, var children, var fractions) = tree else { return tree }
        let length = axis == .horizontal ? width : height
        let least = axis == .horizontal ? minimum.width : minimum.height
        while children.count > 1 {
            let room = length - divider * Double(children.count - 1)
            guard fractions.contains(where: { $0 * room < least }) else { break }
            // The smallest pane goes; of two alike, the later.
            let smallest = fractions.indices.min { a, b in
                fractions[a] != fractions[b] ? fractions[a] < fractions[b] : a > b
            } ?? fractions.count - 1
            apart += children[smallest].leaves
            children.remove(at: smallest)
            fractions.remove(at: smallest)
            fractions = PaneTree<Leaf>.normalized(fractions)
        }
        if children.count == 1 {
            return fit(children[0], width: width, height: height, minimum: minimum, divider: divider, apart: &apart)
        }
        let room = length - divider * Double(children.count - 1)
        let kids = zip(children, fractions).map { child, share in
            axis == .horizontal
                ? fit(child, width: share * room, height: height, minimum: minimum, divider: divider, apart: &apart)
                : fit(child, width: width, height: share * room, minimum: minimum, divider: divider, apart: &apart)
        }
        return .split(axis: axis, children: kids, fractions: fractions)
    }
}

extension RestoredTab {
    /// `self` with desk `other` laid beside it on the right, as Merge Into does (05-WINDOWS.md §1, Kennt 2026-10-30):
    /// the columns of both — a desk side by side is its columns, any other one column — side by side, each desk's
    /// width its share of the columns, so a column keeps its width beside the others; their panes' tabs together,
    /// `other`'s pane in use in use, and `self`'s name. Fitted afterwards to the window (`fitted`).
    public func merging(_ other: RestoredTab<Leaf>) -> RestoredTab<Leaf> {
        func columns(_ tree: PaneTree<Leaf>) -> (children: [PaneTree<Leaf>], fractions: [Double]) {
            if case .split(.horizontal, let children, let fractions) = tree { return (children, fractions) }
            return ([tree], [1])
        }
        let left = columns(tree), right = columns(other.tree)
        let total = Double(left.children.count + right.children.count)
        let leftShare = Double(left.children.count) / total, rightShare = Double(right.children.count) / total
        let tree = PaneTree<Leaf>.split(axis: .horizontal, children: left.children + right.children,
                                        fractions: left.fractions.map { $0 * leftShare }
                                            + right.fractions.map { $0 * rightShare })
        return RestoredTab(tree: tree, focus: other.focus, stacks: stacks.merging(other.stacks) { mine, _ in mine },
                           name: name)
    }

    /// This desk fitted to `width` × `height` points at `minimum` a pane: the panes that do not fit leave their splits
    /// (DeskFit) and become tabs of the pane before them in reading order — after them, for the first — with their own
    /// tabs, so the desk stays one (Kennt, 2026-10-30). The pane in use stays shown. With no room to fit (nil), as on
    /// the iPhone, which shows a desk's panes one at a time, it is as it was.
    public func fitted(in room: (width: Double, height: Double, minimum: (width: Double, height: Double))?)
        -> RestoredTab<Leaf> {
        guard let room else { return self }
        let order = tree.leaves
        let (fittedTree, apart) = DeskFit.fit(tree, width: room.width, height: room.height, minimum: room.minimum)
        guard !apart.isEmpty else { return self }
        var kept = fittedTree
        var stacks = self.stacks.filter { kept.contains($0.key) }
        let shown = Set(kept.leaves)
        for leaf in apart {
            guard let index = order.firstIndex(of: leaf) else { continue }
            // The pane it joins: the nearest kept before it, else after it.
            let host = order[..<index].last(where: shown.contains) ?? order[index...].first(where: shown.contains)
            guard let host else { continue }
            stacks[host] = (stacks[host] ?? [host]) + (self.stacks[leaf] ?? [leaf])
        }
        // The pane in use, when it went into another pane's tabs, is the tab that pane shows.
        if !kept.contains(focus), let (host, members) = stacks.first(where: { $0.value.contains(focus) }) {
            kept = kept.replacing(host, with: focus)
            stacks[host] = nil
            stacks[focus] = members
        }
        return RestoredTab(tree: kept, focus: kept.contains(focus) ? focus : kept.first, stacks: stacks, name: name)
    }
}
