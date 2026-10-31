//
//  @file        TerminalGrid.swift
//  @description The points a terminal's grid of so many columns and rows takes in a view, in a font at a size: what an
//               app needs to know whether panes of a size can show so much (a desk fitted to a window).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-31
//
//  The cells are the renderer's (TerminalRenderer: "M"'s advance by the line's height times Line Spacing, rounded up to
//  whole device pixels at `scale`), and the view keeps `inset` free on every side (TerminalViewCore), so a view of the
//  size returned reports exactly that grid.
//

import CoreGraphics

public enum TerminalGrid {
    /// The space a terminal view keeps around its grid, on each side, points.
    public static let inset: CGFloat = 6

    /// The size, points, of a terminal view that shows `columns` × `rows` cells of `font` at `fontSize` points on a
    /// screen of `scale` pixels per point.
    public static func size(columns: Int, rows: Int, fontSize: CGFloat, typeface: TerminalTypeface = TerminalTypeface(),
                            scale: CGFloat) -> CGSize {
        let renderer = TerminalRenderer(fontSize: fontSize, scale: scale, typeface: typeface)
        return CGSize(width: CGFloat(columns) * renderer.cellWidth + 2 * inset,
                      height: CGFloat(rows) * renderer.cellHeight + 2 * inset)
    }
}
