//
//  @file        sdTermApp.swift
//  @description The iPad and iPhone app (Docs/DESIGN.md §6.4): windows as scenes, each a WindowView, sharing one
//               AppModel; and the commands a hardware keyboard reaches — New Tab, New Connection, the splits, closing a
//               pane or a tab, moving between tabs, Go to Next Waiting, Help.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-27
//
//  AppDelegate is the app's UIKit delegate for what SwiftUI does not pass on: remote notifications, by which CloudKit
//  says another device changed what syncs (AppSync) — a SwiftUI app receives none without a delegate (SpectaBooks
//  measured it, 2026-09-17) — the scene sessions the system closed for good, whose windows AppModel forgets, and the
//  invitations to a team the user accepted (DESIGN.md §6.9), which iOS hands to a scene's delegate only: SceneDelegate
//  is each scene's, SwiftUI still drawing its window.
//
//  The keys are the Mac's (MainMenu.swift; sdterm.md §2.3). The terminal's own commands — Find, prompts, copy and paste
//  — are the terminal view's (TerminalKit), which takes them while it has the keyboard.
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
                .environment(app)
                .environment(app.settings)
                .environment(app.sync)
                // sdTerm's own colour for every control and the sheets shown from here (DESIGN.md §6), not the
                // system's blue.
                .tint(SD.tint)
        }
        .commands { TerminalCommands(app: app) }
    }
}

private struct TerminalCommands: Commands {
    let app: AppModel
    @FocusedValue(\.window) private var window

    var body: some Commands {
        CommandGroup(after: .newItem) {
            Button("New Tab") {
                guard let window else { return }
                if !window.newTabOnSameHost() {
                    NotificationCenter.default.post(name: .sdTermNewConnection, object: window.id)
                }
            }
            .keyboardShortcut("t")
            Button("New Connection…") {
                if let window { NotificationCenter.default.post(name: .sdTermNewConnection, object: window.id) }
            }
            .keyboardShortcut("k", modifiers: [.command, .shift])
        }
        CommandMenu("Shell") {
            Button("Split Left and Right") { window?.split(along: .horizontal) }
                .keyboardShortcut("d")
            Button("Split Top and Bottom") { window?.split(along: .vertical) }
                .keyboardShortcut("d", modifiers: [.command, .shift])
            Button("Equalize Splits") { window?.equalizeSplits() }
                .keyboardShortcut("=", modifiers: [.command, .control])
                .disabled(!(window?.canEqualize ?? false))
            Button("Open Location…") { window?.openLocation() }
                .keyboardShortcut("l")
                .disabled(!(window?.canOpenWeb ?? false))
            Button("Rename Tab…") { window?.renaming = window?.currentTab }
                .keyboardShortcut("r", modifiers: [.command, .shift])
            Divider()
            Button("Close Pane") { window?.closePaneInUse() }
                .keyboardShortcut("w")
            Button("Close Tab") { if let window { window.closeTab(at: window.selected) } }
                .keyboardShortcut("w", modifiers: [.command, .option])
            Divider()
            Button("Select Previous Tab") { window?.selectNextTab(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
            Button("Select Next Tab") { window?.selectNextTab(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Divider()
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
        // The Help page in the window in front (DESIGN.md §6.10), with the Mac's key.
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
        // Then another device's changes arrive only when a window becomes active or the app launches.
        NSLog("sdTerm: no remote notifications for iCloud sync: %@", String(describing: error))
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
