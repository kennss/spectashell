//
//  @file        TerminalGridTests.swift
//  @description The size TerminalGrid gives for so many columns and rows is the size of a view that reports exactly
//               that grid, in each font and at each scale; a point less across shows a column fewer.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//

import CoreGraphics
import Testing
@testable import TerminalKit

@MainActor @Test(arguments: [(13.0, 1.0), (13.0, 2.0), (15.0, 2.0), (11.0, 3.0)])
func aViewOfTheGridsSizeReportsThatGrid(_ size: (Double, Double)) {
    let (fontSize, scale) = (CGFloat(size.0), CGFloat(size.1))
    let points = TerminalGrid.size(columns: 60, rows: 12, fontSize: fontSize, scale: scale)
    let core = TerminalViewCore(fontSize: fontSize, scale: scale)
    core.setBounds(points)
    #expect(core.grid.columns == 60 && core.grid.rows == 12)
    core.setBounds(CGSize(width: points.width - 1, height: points.height))
    #expect(core.grid.columns == 59)
}
