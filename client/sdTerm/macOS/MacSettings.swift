//
//  @file        MacSettings.swift
//  @description The Mac's Settings window (design ROUND3.md §9): the system's toolbar of tabs — Text, Colours,
//               Keyboard, Shell, Notifications, Triggers, Agents, This Device — each showing its own part of Settings
//               (SettingsView).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-31
//
//  AppKit's tab view controller in its toolbar style is the Mac's own Settings window, glyph above label, the window
//  titled after the tab shown. The window is 700 points wide; its height follows the tab's form, up to 640.
//

import AppKit
import SwiftUI

@MainActor
enum MacSettings {
    static let size = NSSize(width: 700, height: 640)

    /// The Settings window, its first tab shown.
    static func window(store: TerminalSettingsStore, sync: AppSync?, triggers: TriggersModel, push: PushModel?) -> NSWindow {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        for pane in SettingsPane.allCases { // This Device is there without iCloud too: the device's name
            let form = SettingsView(store: store, sync: sync, triggers: triggers, panes: [pane]).tint(SD.tint)
                .environment(push)
            let host = NSHostingController(rootView: form)
            // The tab view controller titles the window after the tab shown, from its controller's title: without
            // one the window was "Untitled" (Kennt, 2026-10-30).
            host.title = pane.title
            host.preferredContentSize = size
            let item = NSTabViewItem(viewController: host)
            item.label = pane.title
            item.image = NSImage(systemSymbolName: pane.symbol, accessibilityDescription: pane.title)
            tabs.addTabViewItem(item)
        }
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.setContentSize(size)
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}
