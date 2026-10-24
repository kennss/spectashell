//
//  @file        SidebarMetrics.swift
//  @description The sidebar's text size and row height (AppSidebar, FilesPlacesSection): on the Mac the size chosen in
//               SpectaShell's Settings › Colours › Sidebar — Automatic, the system's as System Settings › Appearance ›
//               Sidebar icon size sets it for every app (followed when it changes), or Small, Medium or Large for
//               SpectaShell alone (Kennt, 2026-10-25); on the iPad and iPhone the design's.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//
//  The sidebar is drawn by sdTerm (design README §1), not by a source-list table, so it does not follow the setting by
//  itself: it had 13-point rows 30 points high whatever the setting, which read small beside the iPad's 15 (Kennt,
//  2026-10-24). The design says the Mac's sidebar takes the system's metrics (README "Native controls"), so they are
//  read from AppKit itself — a source-list table at its default row size, measured — rather than written here. On
//  macOS 27 that gives 11/24 (Small), 13/32 (Medium, the default) and 15/40 (Large, the iPad's own).
//
//  The setting is the global default NSTableViewDefaultSizeMode, observed through UserDefaults, which hears another
//  process's change to the global domain.
//

import SwiftUI
#if os(macOS)
import AppKit
#endif

@MainActor @Observable
final class SidebarMetrics {
    static let shared = SidebarMetrics()

    #if os(macOS)
    /// The size chosen in Settings, kept on this Mac.
    var size: SidebarSize {
        didSet {
            UserDefaults.standard.set(size.rawValue, forKey: SidebarSize.key)
            remeasure()
        }
    }
    #endif

    /// A row's title, in points; the icons, headings and counts follow it.
    private(set) var text: CGFloat
    /// A row's height, in points.
    private(set) var rowHeight: CGFloat

    /// A section heading ("Connections"): two points under a row's title, 11 at the default size.
    var heading: CGFloat { text - 2 }
    /// A row's count: 11.5 at the default size.
    var count: CGFloat { text - 1.5 }

    #if os(macOS)
    @ObservationIgnored private var watcher: SizeModeWatcher?

    private init() {
        let size = UserDefaults.standard.string(forKey: SidebarSize.key).flatMap(SidebarSize.init(rawValue:)) ?? .automatic
        self.size = size
        (text, rowHeight) = Self.measured(size.rowSizeStyle)
        watcher = SizeModeWatcher { [weak self] in
            MainActor.assumeIsolated { self?.remeasure() }
        }
    }

    private func remeasure() {
        let (text, height) = Self.measured(size.rowSizeStyle)
        if text != self.text { self.text = text }
        if height != rowHeight { rowHeight = height }
    }

    /// The text size and row height AppKit gives a source list's row at `size`: by default the system's sidebar size.
    /// The cell takes its row's font as the table lays it out.
    static func measured(_ size: NSTableView.RowSizeStyle = .default) -> (CGFloat, CGFloat) {
        let table = NSTableView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        table.style = .sourceList
        table.rowSizeStyle = size
        table.addTableColumn(NSTableColumn(identifier: .init("row")))
        let source = OneRow()
        table.dataSource = source
        table.delegate = source
        table.reloadData()
        table.layoutSubtreeIfNeeded()
        let height = table.rect(ofRow: 0).height
        let cell = table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? NSTableCellView
        let text = cell?.textField?.font?.pointSize ?? 13
        return (text, height > 0 ? height : 32)
    }

    /// One row with a title and an icon, the shape a sidebar's row has, for AppKit to size.
    @MainActor private final class OneRow: NSObject, NSTableViewDataSource, NSTableViewDelegate {
        func numberOfRows(in tableView: NSTableView) -> Int { 1 }
        func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? { Self.cell() }

        static func cell() -> NSTableCellView {
            let cell = NSTableCellView()
            let title = NSTextField(labelWithString: "Hosts")
            let icon = NSImageView()
            cell.addSubview(title)
            cell.addSubview(icon)
            cell.textField = title
            cell.imageView = icon
            return cell
        }
    }

    /// Calls `changed` on the main queue when the sidebar size setting changes.
    private final class SizeModeWatcher: NSObject {
        private static let key = "NSTableViewDefaultSizeMode"
        private let changed: @Sendable () -> Void

        init(_ changed: @escaping @Sendable () -> Void) {
            self.changed = changed
            super.init()
            UserDefaults.standard.addObserver(self, forKeyPath: Self.key, options: [], context: nil)
        }

        deinit { UserDefaults.standard.removeObserver(self, forKeyPath: Self.key) }

        override func observeValue(forKeyPath keyPath: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?,
                                   context: UnsafeMutableRawPointer?) {
            let changed = changed
            DispatchQueue.main.async { changed() }
        }
    }
    #else
    private init() {
        text = 15
        rowHeight = 40
    }
    #endif
}

#if os(macOS)
/// The Mac sidebar's size (Settings › Colours › Sidebar): the system's, or one of its three for SpectaShell alone.
enum SidebarSize: String, CaseIterable, Identifiable {
    case automatic, small, medium, large

    static let key = "app.sidebarSize"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }

    /// The source list's row size AppKit measures it at.
    var rowSizeStyle: NSTableView.RowSizeStyle {
        switch self {
        case .automatic: .default
        case .small: .small
        case .medium: .medium
        case .large: .large
        }
    }
}
#endif

