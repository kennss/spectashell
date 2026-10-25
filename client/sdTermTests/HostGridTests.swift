//
//  @file        HostGridTests.swift
//  @description The Hosts page's grids (HostsView.columns(for:)): the design's three columns at its width, more columns
//               rather than wider cards in a wide window, fewer in a narrow one.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//

import Foundation
import Testing
@testable import sdTerm

/// The Hosts page's grids (HostsView.columns(for:)): the design's three columns at its width, more columns rather than
/// wider cards in a wide window, fewer in a narrow one.
@MainActor
struct HostGridTests {
    @Test func aWideWindowGetsMoreColumnsNotWiderCards() {
        for width: CGFloat in [300, 520, 836, 1100, 1500, 2400] {
            let n = CGFloat(HostsView.columns(for: width))
            let card = (width - HostsView.cardGap * (n - 1)) / n
            #expect(card <= HostsView.cardWidths.upperBound || n == 1, "\(width) points: cards \(card) wide")
            #expect(card >= HostsView.cardWidths.lowerBound || n == 1, "\(width) points: cards \(card) wide")
        }
        #expect(HostsView.columns(for: 836) == 3, "the design's window: three columns")
        #expect(HostsView.columns(for: 2400) > 3 && HostsView.columns(for: 300) == 1)
    }
}
