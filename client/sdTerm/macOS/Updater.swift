//
//  @file        Updater.swift
//  @description The Mac app's updates (Docs/design/01-DESIGN.md §8.2): Sparkle 2 reads the appcast at calidalab.ai,
//               downloads the DMG it names (a GitHub release's since 2026-12-16), and installs it only when it is
//               signed with SpectaShell's EdDSA key, whose public half is in Info.plist (SUFeedURL, SUPublicEDKey).
//               The app menu's Check for Updates… asks it at once.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-02
//  @lastUpdated 2026-12-16
//
//  Started only in a Release build, the one people download (scripts/release-mac.sh). A Debug build — the one installed
//  from Xcode on the author's Mac, or the host of the unit tests — has no updater: Sparkle would replace it with the
//  release of the same version, and a test run must reach nothing on the network. Its menu item is then disabled. Nor
//  in the demo (DemoMode), which the website's pictures are taken of in a Release build (scripts/site-media/shoot.sh
//  desk): its window would show the user's own update state, and Sparkle keeps that in the app's own settings.
//
//  Sparkle sends the server only what an update check needs — its request for the appcast, with the app's name and
//  version in the User-Agent — and no system profile (SUEnableSystemProfiling is not set). It asks the user, at the
//  second launch, whether to check by itself; Check for Updates… works either way.
//

import AppKit
import Sparkle

@MainActor
enum Updater {
    /// Sparkle's controller in a Release build; nil in a Debug one (see the notes).
    private(set) static var controller: SPUStandardUpdaterController?
    /// Sparkle is quitting the app to install an update and open it again (see the notes).
    private(set) static var isRelaunching = false
    /// Sparkle keeps its delegate weakly.
    private static let delegate = Delegate()

    private final class Delegate: NSObject, SPUUpdaterDelegate {
        func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
            MainActor.assumeIsolated { Updater.isRelaunching = true }
        }
    }

    /// Starts the updater, once, as the app finishes launching.
    static func start() {
        #if !DEBUG
        guard controller == nil, !DemoMode.isOn else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: delegate, userDriverDelegate: nil)
        #endif
    }

    /// The app menu's item: Sparkle's controller answers it, and enables it while a check can begin.
    static func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "Check for Updates…", action: nil, keyEquivalent: "")
        if let controller {
            item.target = controller
            item.action = #selector(SPUStandardUpdaterController.checkForUpdates(_:))
        }
        return item
    }
}
