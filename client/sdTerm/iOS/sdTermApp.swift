//
//  @file        sdTermApp.swift
//  @description The iPad and iPhone app (Docs/design/04-APP.md §4): windows as scenes, each a WindowView, sharing one
//               AppModel; and the commands a hardware keyboard reaches — New Tab, New Connection, the splits, closing a
//               pane or a tab, moving between tabs; Edit's Paste from History, find, prompts and output; View's text
//               size, status line, side panel and Go to Next Waiting; Help.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-23
//
//  AppDelegate is the app's UIKit delegate for what SwiftUI does not pass on: remote notifications, by which CloudKit
//  says another device changed what syncs (AppSync) — a SwiftUI app receives none without a delegate (SpectaBooks
//  measured it, 2026-09-17) — the scene sessions the system closed for good, whose windows AppModel forgets, and the
//  invitations to a team the user accepted (07-TEAMS.md §1), which iOS hands to a scene's delegate only: SceneDelegate
//  is each scene's, SwiftUI still drawing its window.
//
//  The keys are the Mac's (MainMenu.swift; sdterm.md §2.3), in the Mac's menus. The terminal's own commands — Paste
//  from History, Find, prompts and output — are sent through the responder chain to the terminal view that has the
//  keyboard (TerminalKit's TerminalAction), as the Mac's menu items send them; the view has no key commands of its own.
//

import CloudKit
import SwiftUI
import TerminalKit
import UIKit

@main
struct SDTermApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var app = AppModel()

    var body: some Scene {
        WindowGroup {
            WindowView()
                .modifier(TeamInvitationAlert())
                .modifier(DeviceKeyFailureAlert(records: app.keyRecords))
                .environment(app)
                .environment(app.settings)
                .environment(app.sync)
                .environment(app.push)
                // sdTerm's own colour for every control and the sheets shown from here (04-APP.md §1), not the
                // system's blue.
                .tint(SD.tint)
        }
        .commands { TerminalCommands(app: app) }
    }
}

private struct TerminalCommands: Commands {
    let app: AppModel
    @FocusedValue(\.window) private var window
    private var settings: TerminalSettingsStore { app.settings }
    private var deskInFront: Bool { window?.deskInFront ?? false }

    /// A terminal command with its shortcut, sent to the terminal that holds the keyboard; with none holding it, the
    /// chain finds no one to answer, and nothing happens.
    @ViewBuilder private func terminalButton(_ action: TerminalAction) -> some View {
        let button = Button(action.title) {
            UIApplication.shared.sendAction(action.selector, to: nil, from: nil, for: nil)
        }
        if let shortcut = action.shortcut {
            button.keyboardShortcut(shortcut.key, modifiers: shortcut.modifiers)
        } else {
            button
        }
    }

    var body: some Commands {
        CommandGroup(after: .newItem) {
            // A desk (Kennt, 2026-10-29: CDE's desks) is what the window's strip holds; a tab, what a pane holds.
            Button("New Tab") {
                guard let window else { return }
                if window.hostsInFront || window.tabs.isEmpty {
                    if !window.newTabOnSameHost() {
                        NotificationCenter.default.post(name: .sdTermNewConnection, object: window.id)
                    }
                } else {
                    window.newTabInPane()
                }
            }
            .keyboardShortcut("t")
            Button("New Desk") {
                guard let window else { return }
                if !window.newTabOnSameHost() {
                    NotificationCenter.default.post(name: .sdTermNewConnection, object: window.id)
                }
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            Button("New Connection…") {
                if let window { NotificationCenter.default.post(name: .sdTermNewConnection, object: window.id) }
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])
        }
        CommandMenu("Shell") {
            // The commands that change the desk in front do nothing with Hosts in front, as on the Mac: they would
            // change the desk hidden behind it (WindowModel.deskInFront).
            Button("Split Left and Right") { window?.split(along: .horizontal) }
                .keyboardShortcut("d")
                .disabled(!deskInFront)
            Button("Split Top and Bottom") { window?.split(along: .vertical) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
                .disabled(!deskInFront)
            Button("Equalize Splits") { window?.equalizeSplits() }
                .keyboardShortcut("=", modifiers: [.command, .control])
                .disabled(!(window?.canEqualize ?? false))
            // iTerm2's key for its Maximize Pane (05-WINDOWS.md §1).
            Button(window?.isZoomed == true ? "Show All Panes" : "Zoom Pane") { window?.toggleZoom() }
                .keyboardShortcut(.return, modifiers: [.command, .shift])
                .disabled(!(window?.canZoom ?? false))
            Button("Open Location…") { window?.openLocation() }
                .keyboardShortcut("l")
                .disabled(!(window?.canOpenWeb ?? false))
            Button("Rename Desk…") { if let window, window.deskInFront { window.renaming = window.currentTab } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(!deskInFront)
            Divider()
            Button("Close Tab") { window?.closePaneInUse() }
                .keyboardShortcut("w")
                .disabled(!deskInFront)
            Button("Close Desk") { if let window, window.deskInFront { window.closeTab(at: window.selected) } }
                .keyboardShortcut("w", modifiers: [.command, .option])
                .disabled(!deskInFront)
            Button("End Shell") { window?.endShellInUse() }
                .disabled(window?.shellToEndInUse == nil)
            Divider()
            Button("Select Previous Desk") { window?.selectNextTab(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Button("Select Next Desk") { window?.selectNextTab(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Select Previous Tab") { window?.showNeighbourTab(-1) }
                .keyboardShortcut(.tab, modifiers: [.control, .shift])
                .disabled(!deskInFront)
            Button("Select Next Tab") { window?.showNeighbourTab(1) }
                .keyboardShortcut(.tab, modifiers: .control)
                .disabled(!deskInFront)
            // Command-1 … 9: a desk by its number.
            ForEach(1...9, id: \.self) { number in
                Button("Desk \(number)") { window?.selectTab(number - 1) }
                    .keyboardShortcut(KeyEquivalent(Character(String(number))))
                    .disabled(!(window.map { $0.tabs.indices.contains(number - 1) } ?? false))
            }
        }
        // Edit, as the Mac's: Paste from History after the system's Paste, then find, prompts and output. They go to
        // the terminal that holds the keyboard through the responder chain (TerminalAction's selectors, which
        // TerminalUIView answers); until 2026-10-28 the iPad had none of them, and Paste from History could not be
        // reached at all.
        CommandGroup(after: .pasteboard) {
            terminalButton(.pasteHistory)
            Divider()
            ForEach([TerminalAction.find, .findNext, .findPrevious], id: \.self) { terminalButton($0) }
            Divider()
            ForEach([TerminalAction.previousPrompt, .nextPrompt, .selectOutput, .copyOutput], id: \.self) {
                terminalButton($0)
            }
            Divider()
            terminalButton(.clearToStart)
        }
        // View, as the Mac's: text size, the status line, the side panel, Go to Next Waiting.
        CommandGroup(before: .toolbar) {
            Button("Bigger Text") { settings.makeBigger() }
                .keyboardShortcut("+")
            Button("Smaller Text") { settings.makeSmaller() }
                .keyboardShortcut("-")
            Button("Actual Size") { settings.actualSize() }
                .keyboardShortcut("0")
            Divider()
            Toggle("Show Status Line", isOn: Binding(get: { settings.showStatusLine },
                                                     set: { settings.showStatusLine = $0 }))
            Button("Show Side Panel") { window?.panelOpen.toggle() }
                .keyboardShortcut("i", modifiers: [.command, .option])
                .disabled(window == nil)
            Button("Go to Next Waiting") { app.attention.goToNextWaiting() }
                .keyboardShortcut("u", modifiers: [.command, .shift])
        }
        // The snippets for the host of the pane in use, the first nine with Control-Option-1 … 9 (sdterm.md §2.12).
        CommandMenu("Snippets") {
            let handle = window?.focused
            let shown = app.snippets.shown(for: handle, connect: app.connect)
            ForEach(Array(shown.prefix(9).enumerated()), id: \.element.id) { index, snippet in
                Button(snippet.title) {
                    if let handle { app.session.send(snippet, to: handle, run: true) }
                }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: [.control, .option])
                .disabled(handle == nil)
            }
            if !shown.isEmpty { Divider() }
            Button("Edit Snippets…") {
                window?.showPage(.snippets)
            }
        }
        // The Help page in the window in front (04-APP.md §7), with the Mac's key.
        CommandGroup(replacing: .help) {
            Button("\(AppName.shown) Help") { window?.showPage(.help) }
                .keyboardShortcut("?")
        }
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                if let window { NotificationCenter.default.post(name: .sdTermSettings, object: window.id) }
            }
            .keyboardShortcut(",")
        }
    }
}

/// Registers for remote notifications once the app has launched — not in AppModel, which SwiftUI may make before
/// UIApplication exists — and hands them to the sync (AppModel sets onPush); and tells AppModel of the scene sessions
/// the system closed for good (onScenesDiscarded).
final class AppDelegate: NSObject, UIApplicationDelegate {
    @MainActor static var onPush: (([AnyHashable: Any]) -> Void)?
    /// Told the scene sessions closed for good. Those told before it is set wait for it.
    @MainActor static var onScenesDiscarded: ((Set<String>) -> Void)? {
        didSet {
            guard let onScenesDiscarded, !discardedEarly.isEmpty else { return }
            onScenesDiscarded(discardedEarly)
            discardedEarly = []
        }
    }
    @MainActor private static var discardedEarly: Set<String> = []
    /// Told an invitation the user accepted. One accepted before it is set (the invitation opened the app) waits.
    @MainActor static var onShareAccepted: ((CKShare.Metadata) -> Void)? {
        didSet {
            guard let onShareAccepted else { return }
            for metadata in acceptedEarly { onShareAccepted(metadata) }
            acceptedEarly = []
        }
    }
    @MainActor private static var acceptedEarly: [CKShare.Metadata] = []

    @MainActor static func shareAccepted(_ metadata: CKShare.Metadata) {
        if let onShareAccepted { onShareAccepted(metadata) } else { acceptedEarly.append(metadata) }
    }

    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        configuration.delegateClass = SceneDelegate.self
        return configuration
    }

    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        if AppSync.isEntitled { application.registerForRemoteNotifications() }
        return true
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any])
        async -> UIBackgroundFetchResult {
        await MainActor.run { Self.onPush?(userInfo) }
        return .newData
    }

    /// Scenes the user closed for good (the app switcher, Close Window), told at once or at the next launch.
    func application(_ application: UIApplication, didDiscardSceneSessions sceneSessions: Set<UISceneSession>) {
        let scenes = Set(sceneSessions.map(\.persistentIdentifier))
        MainActor.assumeIsolated {
            if let told = Self.onScenesDiscarded { told(scenes) } else { Self.discardedEarly.formUnion(scenes) }
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        // Then another device's changes arrive only when a window becomes active or the app launches, and hosts'
        // notifications not at all.
        NSLog("sdTerm: no remote notifications: %@", String(describing: error))
    }

    /// The APNs token, for notifications from hosts (08-PUSH.md §6); iCloud's sync needs none of the app's. Told at
    /// once, or when the app model is made.
    @MainActor static var onToken: ((Data) -> Void)? {
        didSet {
            guard let onToken, let tokenEarly else { return }
            onToken(tokenEarly)
            Self.tokenEarly = nil
        }
    }
    @MainActor private static var tokenEarly: Data?

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        MainActor.assumeIsolated {
            if let onToken = Self.onToken { onToken(deviceToken) } else { Self.tokenEarly = deviceToken }
        }
    }
}

/// Each scene's delegate, for the invitations iOS hands to one: at once, or in the options of a scene the invitation
/// opened. SwiftUI draws the scene's window as without it.
final class SceneDelegate: NSObject, UIWindowSceneDelegate {
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let metadata = options.cloudKitShareMetadata else { return }
        MainActor.assumeIsolated { AppDelegate.shareAccepted(metadata) }
    }

    func windowScene(_ windowScene: UIWindowScene, userDidAcceptCloudKitShareWith metadata: CKShare.Metadata) {
        MainActor.assumeIsolated { AppDelegate.shareAccepted(metadata) }
    }
}
