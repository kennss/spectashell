//
//  @file        PaneTree.swift
//  @description How one tab's panes are laid out: a tree whose leaves are terminals and whose splits lay their children
//               side by side or stacked, with the rules of sdterm for splitting, closing and which pane takes the
//               keyboard (Docs/design/05-WINDOWS.md §1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Written after SiliconDesk's host/internal/apps/terminal/layout.go (pane, split, without, neighbour), whose rules it
//  keeps: splitting a pane puts the new one after it, inside its split when the axis is the same, else in a new split in
//  its place; closing one removes it and dissolves a split left with one child; when the pane in use closes, the one
//  before it takes the keyboard (after it, for the first). Added here: each split keeps its children's shares of its
//  length (`fractions`, summing to 1), so a divider dragged stays where it was put, also across launches — SiliconDesk
//  gave every child an equal share.
//
//  A new child of a split takes half of the pane it was split from; a child that leaves gives its share to its
//  neighbours in proportion. Equalize Splits gives every split's children equal shares, level by level (`equalized`):
//  a pane beside a split of two keeps half, as each split is its own layout. A divider double-clicked gives the two
//  children beside it half of their length each (`SplitShares.evened`), and leaves the others.
//
//  Terminals are named by a value of the user's choice (`Leaf`): the app's terminal ids while running, keeper ids when
//  saved.
//

import Foundation

/// Side by side (`horizontal`) or stacked (`vertical`).
public enum SplitAxis: String, Codable, Sendable {
    case horizontal
    case vertical
}

/// A tree of panes whose leaves are named by `Leaf`.
public indirect enum PaneTree<Leaf: Hashable & Sendable>: Equatable, Sendable {
    case leaf(Leaf)
    /// Children laid out along `axis`, each taking its share of the length (`fractions`, the same count, summing to 1).
    case split(axis: SplitAxis, children: [PaneTree], fractions: [Double])

    /// Every leaf, in reading order (left to right, top to bottom).
    public var leaves: [Leaf] {
        switch self {
        case .leaf(let leaf): [leaf]
        case .split(_, let children, _): children.flatMap(\.leaves)
        }
    }

    public func contains(_ leaf: Leaf) -> Bool { leaves.contains(leaf) }

    public var first: Leaf { leaves[0] }

    /// The tree with `new` after the leaf `at` along `axis` — or before it, with `before` (a pane dropped on the left or
    /// top of another, 05-WINDOWS.md §1); unchanged when `at` is not in it.
    public func splitting(_ at: Leaf, with new: Leaf, along axis: SplitAxis, before: Bool = false) -> PaneTree {
        switch self {
        case .leaf(let leaf):
            guard leaf == at else { return self }
            return .split(axis: axis, children: before ? [.leaf(new), self] : [self, .leaf(new)], fractions: [0.5, 0.5])
        case .split(let ownAxis, var children, var fractions):
            for (i, child) in children.enumerated() {
                if case .leaf(let leaf) = child, leaf == at, ownAxis == axis {
                    // In its own split: the new pane takes half of the one it was split from.
                    let half = fractions[i] / 2
                    fractions[i] = half
                    children.insert(.leaf(new), at: before ? i : i + 1)
                    fractions.insert(half, at: before ? i : i + 1)
                    return .split(axis: ownAxis, children: children, fractions: fractions)
                }
                if child.contains(at) {
                    children[i] = child.splitting(at, with: new, along: axis, before: before)
                    return .split(axis: ownAxis, children: children, fractions: fractions)
                }
            }
            return self
        }
    }

    /// The tree without `leaf`: a split left with one child is replaced by it; nil when nothing is left.
    public func removing(_ leaf: Leaf) -> PaneTree? {
        switch self {
        case .leaf(let own):
            return own == leaf ? nil : self
        case .split(let axis, let children, let fractions):
            var kept: [PaneTree] = []
            var shares: [Double] = []
            for (child, share) in zip(children, fractions) {
                if let rest = child.removing(leaf) {
                    kept.append(rest)
                    shares.append(share)
                }
            }
            switch kept.count {
            case 0: return nil
            case 1: return kept[0]
            default: return .split(axis: axis, children: kept, fractions: PaneTree.normalized(shares))
            }
        }
    }

    /// The leaf that takes the keyboard when `leaf` closes: the one before it, else the one after it; nil alone.
    public func neighbour(of leaf: Leaf) -> Leaf? {
        let all = leaves
        guard let i = all.firstIndex(of: leaf) else { return nil }
        if i > 0 { return all[i - 1] }
        return all.count > 1 ? all[1] : nil
    }

    /// The tree with `old` named `new` (a pane attached again to its shell under another id).
    public func replacing(_ old: Leaf, with new: Leaf) -> PaneTree {
        map { $0 == old ? new : $0 }
    }

    /// The tree with every leaf renamed by `transform`.
    public func map<Other>(_ transform: (Leaf) -> Other) -> PaneTree<Other> {
        switch self {
        case .leaf(let leaf):
            .leaf(transform(leaf))
        case .split(let axis, let children, let fractions):
            .split(axis: axis, children: children.map { $0.map(transform) }, fractions: fractions)
        }
    }

    /// The tree with only the leaves `keep` names (renamed to what it returns): splits left with one child fold into
    /// it; nil when no leaf is kept.
    public func compactMap<Other>(_ keep: (Leaf) -> Other?) -> PaneTree<Other>? {
        switch self {
        case .leaf(let leaf):
            return keep(leaf).map { .leaf($0) }
        case .split(let axis, let children, let fractions):
            var kept: [PaneTree<Other>] = []
            var shares: [Double] = []
            for (child, share) in zip(children, fractions) {
                if let rest = child.compactMap(keep) {
                    kept.append(rest)
                    shares.append(share)
                }
            }
            switch kept.count {
            case 0: return nil
            case 1: return kept[0]
            default: return .split(axis: axis, children: kept, fractions: PaneTree<Other>.normalized(shares))
            }
        }
    }

    /// The tree with the split at `path` (child indexes from the root) giving its children `fractions`.
    public func resizing(at path: [Int], to fractions: [Double]) -> PaneTree {
        guard case .split(let axis, var children, let own) = self else { return self }
        guard let step = path.first else {
            guard fractions.count == own.count else { return self }
            return .split(axis: axis, children: children, fractions: PaneTree.normalized(fractions))
        }
        guard children.indices.contains(step) else { return self }
        children[step] = children[step].resizing(at: Array(path.dropFirst()), to: fractions)
        return .split(axis: axis, children: children, fractions: own)
    }

    /// The tree with every split giving its children equal shares, at each level of nesting (Equalize Splits).
    public var equalized: PaneTree {
        switch self {
        case .leaf: self
        case .split(let axis, let children, _):
            .split(axis: axis, children: children.map(\.equalized),
                   fractions: Array(repeating: 1 / Double(children.count), count: children.count))
        }
    }

    /// Whether it holds a split: Equalize Splits has something to do.
    public var hasSplit: Bool {
        if case .split = self { true } else { false }
    }

    /// Shares scaled to sum to 1; equal shares when they sum to nothing.
    static func normalized(_ shares: [Double]) -> [Double] {
        let total = shares.reduce(0, +)
        guard total > 0 else { return shares.map { _ in 1 / Double(shares.count) } }
        return shares.map { $0 / total }
    }
}

/// A split's shares of its length.
public enum SplitShares {
    /// `fractions` with the two children beside divider `index` — after child `index` — given half of their length
    /// each, the others left as they are (a divider double-clicked); unchanged for a divider not there.
    public static func evened(_ fractions: [Double], at index: Int) -> [Double] {
        guard fractions.indices.contains(index), fractions.indices.contains(index + 1) else { return fractions }
        var out = fractions
        let half = (fractions[index] + fractions[index + 1]) / 2
        out[index] = half
        out[index + 1] = half
        return out
    }
}
