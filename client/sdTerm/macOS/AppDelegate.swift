//
//  @file        AppDelegate.swift
//  @description The Mac app: starts the terminal session, opens a window for each shell left in its keeper (or a new
//               shell when there is none), builds the menu bar, tells the core the colours the terminals are drawn in,
//               shows New Connection and what connections ask, and leaves every shell to its keeper when the app quits
//               (Docs/DESIGN.md §5.1, §5.2, §6).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  At launch the windows saved last time come back from the shells still in their keepers (TerminalWindows.restore).
//  isTerminating is set once the app has agreed to quit, so the windows it closes on the way out do not hang their
//  shells up (TerminalWindowController.windowWillClose); the layout is saved before the core stops.
//
//  Colours: the pane draws the Automatic scheme as Basic Light or Dark with the system's appearance (TerminalKit's
//  TerminalTheme), so the core is told those colours at start and again whenever the appearance changes — what a
//  program's colour query answers must be what is on the screen; so is a scheme chosen in Settings.
//

import AppKit
import Hosts
import Observation
import SDCoreBridge
import SwiftUI
import TerminalKit

@main
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    static private(set) var isTerminating = false

    private let session = TerminalSession()
    private let settings = TerminalSettingsStore()
    private lazy var windows = TerminalWindows(session: session, settings: settings)
    private var appearanceObservation: NSKeyValueObservation?
    private var settingsWindow: NSWindow?
    private let attention = Attention()
    private let questions = HostQuestions()
    private var connectWindow: NSWindow?
    private lazy var connectModel = ConnectModel(
        store: HostBookStore(url: AppFolders.support.appendingPathComponent("hosts.json")))

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.regular)
        app.run()
    }

    /// The app is the host of its unit tests: it must not open, attach to or save anything of the user's.
    static let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !AppDelegate.isTestHost else { return }
        NSApp.mainMenu = MainMenu.build()
        session.onReady = { [weak self] kept, localUnavailable in
            self?.ready(kept: kept, localUnavailable: localUnavailable)
        }
        session.onFinished = { [weak self] handle in self?.windows.finished(handle) }
        followShellIntegration()
        attention.isInView = { [unowned self] in windows.isInView($0) }
        attention.show = { [unowned self] in windows.show($0) }
        attention.handles = { [unowned self] in windows.allHandles }
        attention.commandNotice = { [unowned self] in settings.commandNotice }
        session.attention = attention
        windows.attention = attention
        questions.window = { [unowned self] in windows.window(of: $0) }
        questions.answer = { [unowned self] id, fill in session.answer(id, fill) }
        session.onQuestion = { [unowned self] question, handle in questions.ask(question, for: handle) }
        session.onQuestionWithdrawn = { [unowned self] id in questions.withdraw(id) }
        session.onHosts = { [unowned self] hosts in
            connectModel.configHosts = hosts.hosts
            connectModel.configError = hosts.error
        }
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
        windows.restore(kept: kept)
    }

    /// Tells the core the colours the panes draw with, now and whenever the scheme or the appearance changes.
    private func sendColors() {
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        withObservationTracking {
            session.setColors(settings.colorScheme.reported(dark: dark))
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.sendColors() } }
        }
    }

    /// Keeps the session's shell integration setting the user's.
    private func followShellIntegration() {
        withObservationTracking {
            session.shellIntegration = settings.shellIntegration
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followShellIntegration() } }
        }
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        guard !AppDelegate.isTestHost else { return }
        windows.keyPaneSeen(by: attention)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !AppDelegate.isTestHost && !flag && windows.isEmpty { windows.openNew() }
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
        guard !AppDelegate.isTestHost else { return }
        windows.saveNow()
        session.stop()
    }

    // MARK: Menu actions

    @objc func newWindow(_ sender: Any?) {
        windows.openNew()
    }

    @objc func showSettings(_ sender: Any?) {
        if settingsWindow == nil {
            let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(store: settings)))
            window.title = "Settings"
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.center()
            settingsWindow = window
        }
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    /// New Connection: the hosts to connect to, and a field for any other; the shell opens in a new tab.
    @objc func newConnection(_ sender: Any?) {
        session.listHosts()
        if connectWindow == nil {
            let view = ConnectView(model: connectModel) { [unowned self] destination in
                connectWindow?.close()
                windows.openHost(destination, besides: NSApp.orderedWindows.first { $0.tabbingIdentifier == "sdTerm.terminal" })
            } cancel: { [unowned self] in
                connectWindow?.close()
            }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "New Connection"
            window.styleMask = [.titled, .closable, .resizable]
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 520, height: 400))
            window.center()
            connectWindow = window
        }
        connectWindow?.makeKeyAndOrderFront(nil)
    }

    @objc func goToNextWaiting(_ sender: Any?) { attention.goToNextWaiting() }

    @objc func toggleStatusLine(_ sender: Any?) { settings.showStatusLine.toggle() }

    @objc func makeTextBigger(_ sender: Any?) { settings.makeBigger() }

    @objc func makeTextSmaller(_ sender: Any?) { settings.makeSmaller() }

    @objc func makeTextActualSize(_ sender: Any?) { settings.actualSize() }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(makeTextBigger(_:)): settings.canMakeBigger
        case #selector(makeTextSmaller(_:)): settings.canMakeSmaller
        case #selector(makeTextActualSize(_:)): settings.fontSize != TerminalPreferences.defaultFontSize
        case #selector(goToNextWaiting(_:)): attention.anyWaiting
        case #selector(toggleStatusLine(_:)):
            {
                menuItem.state = settings.showStatusLine ? .on : .off
                return true
            }()
        default: true
        }
    }
}
