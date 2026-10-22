//
//  @file        AppDelegate.swift
//  @description The Mac app: starts the terminal session, opens a window for each shell left in its keeper (or a new
//               shell when there is none), builds the menu bar, tells the core the colours the terminals are drawn in,
//               and leaves every shell to its keeper when the app quits (Docs/DESIGN.md §5.1, §6).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  isTerminating is set once the app has agreed to quit, so the windows it closes on the way out do not hang their
//  shells up (TerminalWindowController.windowWillClose).
//
//  Colours: the pane draws the Automatic scheme as Basic Light or Dark with the system's appearance (TerminalKit's
//  TerminalTheme), so the core is told those colours at start and again whenever the appearance changes — what a
//  program's colour query answers must be what is on the screen. Settings (M1) will add the other schemes.
//

import AppKit
import TerminalKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    static private(set) var isTerminating = false

    private let session = TerminalSession()
    private lazy var windows = TerminalWindows(session: session)
    private var appearanceObservation: NSKeyValueObservation?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = MainMenu.build()
        session.onReady = { [weak self] kept, localUnavailable in
            self?.ready(kept: kept, localUnavailable: localUnavailable)
        }
        session.onFinished = { [weak self] handle in self?.windows.finished(handle) }
        session.start()
        sendColors()
        appearanceObservation = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.sendColors() } }
        }
        NSApp.activate()
    }

    private func ready(kept: [TKKeptTerminal], localUnavailable: String) {
        if !localUnavailable.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Local shells cannot run"
            alert.informativeText = localUnavailable
            alert.runModal()
            return
        }
        // Shells whose program has ended are not brought back; their keepers end a day after.
        let running = kept.filter { !$0.exited }
        if running.isEmpty {
            windows.openNew()
        } else {
            for terminal in running { windows.openKept(terminal.keeperID) }
        }
    }

    private func sendColors() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        session.setColors(TerminalColorScheme.automatic.reported(dark: dark))
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag && windows.isEmpty { windows.openNew() }
        return true
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        AppDelegate.isTerminating = true
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        session.stop()
    }

    // MARK: Menu actions

    @objc func newWindow(_ sender: Any?) {
        windows.openNew()
    }
}
