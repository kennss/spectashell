// window.swift
// Author: Kennt Kim
// Created: 2026-11-01 · Last updated: 2026-11-01
//
// Purpose: where a process's window is on screen, for recording it alone (scripts/site-media/shoot.sh,
// the Mac's scenes): its largest window on screen, in points from the main display's top left, as
// `x,y,width,height` — what `screencapture -R` takes.
//
// Usage: xcrun swift scripts/site-media/window.swift <pid>
//
// Notes:
// - Only windows of the normal layer count (layer 0): not the menu bar's, not a panel's.
// - Exits 1, printing nothing, when the process has no window on screen yet.

import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2, let pid = Int(CommandLine.arguments[1]) else {
    FileHandle.standardError.write("usage: window.swift <pid>\n".data(using: .utf8)!)
    exit(2)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
let rects = windows.compactMap { window -> CGRect? in
    guard window[kCGWindowOwnerPID as String] as? Int == pid, window[kCGWindowLayer as String] as? Int == 0,
          let bounds = window[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds) else { return nil }
    return rect
}
guard let largest = rects.max(by: { $0.width * $0.height < $1.width * $1.height }) else { exit(1) }
print("\(Int(largest.minX)),\(Int(largest.minY)),\(Int(largest.width)),\(Int(largest.height))")
