//
//  @file        SidebarMetricsTests.swift
//  @description The Mac sidebar's sizes (SidebarMetrics.swift) as AppKit gives a source list's rows at each of System
//               Settings' sidebar sizes: larger with each, Large the iPad's own 15 points in 40; the sidebar at the size
//               chosen in SpectaShell's Settings, each choice the system's size of its name.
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
struct SidebarMetricsTests {
    @Test func eachSidebarSizeIsLargerAndLargeIsTheIPads() {
        let small = SidebarMetrics.measured(.small), medium = SidebarMetrics.measured(.medium)
        let large = SidebarMetrics.measured(.large)
        #expect(small.0 < medium.0 && medium.0 < large.0, "text \(small.0) \(medium.0) \(large.0)")
        #expect(small.1 < medium.1 && medium.1 < large.1, "rows \(small.1) \(medium.1) \(large.1)")
        #expect(medium == (13, 32), "macOS 27's default")
        #expect(large == (15, 40), "the iPad sidebar's 15 points in 40")
    }

    @Test func theSidebarTakesTheSizeChosenNow() {
        let now = SidebarMetrics.measured(SidebarMetrics.shared.size.rowSizeStyle)
        #expect(SidebarMetrics.shared.text == now.0 && SidebarMetrics.shared.rowHeight == now.1)
    }

    @Test func eachChoiceIsTheSystemsSizeOfItsName() {
        #expect(SidebarSize.automatic.rowSizeStyle == .default)
        #expect(SidebarMetrics.measured(SidebarSize.large.rowSizeStyle) == (15, 40))
        #expect(SidebarMetrics.measured(SidebarSize.small.rowSizeStyle) == SidebarMetrics.measured(.small))
    }
}
#endif
