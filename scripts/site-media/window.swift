// window.swift
// Author: Kennt Kim
// Created: 2026-11-01 · Last updated: 2026-11-20
//
// Purpose: where a process's window is on screen, for recording it alone (scripts/site-media/shoot.sh,
// the Mac's scenes): its largest window on screen, in points from the main display's top left, as
// `x,y,width,height` — what `screencapture -R` takes; or, with --id, its window number — what
// `screencapture -l` takes, for a still of the window alone with its shadow (shoot.sh desk).
//
// Usage: xcrun swift scripts/site-media/window.swift [--id] <pid>
//
// Notes:
// - Only windows of the normal layer count (layer 0): not the menu bar's, not a panel's.
// - Exits 1, printing nothing, when the process has no window on screen yet.

import CoreGraphics
import Foundation

let wantsID = CommandLine.arguments.count == 3 && CommandLine.arguments[1] == "--id"
guard CommandLine.arguments.count == (wantsID ? 3 : 2), let pid = Int(CommandLine.arguments.last!) else {
    FileHandle.standardError.write("usage: window.swift [--id] <pid>\n".data(using: .utf8)!)
    exit(2)
}
let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
    as? [[String: Any]] ?? []
let found = windows.compactMap { window -> (rect: CGRect, number: Int)? in
    guard window[kCGWindowOwnerPID as String] as? Int == pid, window[kCGWindowLayer as String] as? Int == 0,
          let bounds = window[kCGWindowBounds as String] as? NSDictionary,
          let rect = CGRect(dictionaryRepresentation: bounds),
          let number = window[kCGWindowNumber as String] as? Int else { return nil }
    return (rect, number)
}
guard let largest = found.max(by: { $0.rect.width * $0.rect.height < $1.rect.width * $1.rect.height }) else { exit(1) }
let rect = largest.rect
print(wantsID ? "\(largest.number)" : "\(Int(rect.minX)),\(Int(rect.minY)),\(Int(rect.width)),\(Int(rect.height))")
