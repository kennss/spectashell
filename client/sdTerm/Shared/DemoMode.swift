//
//  @file        DemoMode.swift
//  @description The app run for the website's recordings (scripts/site-media/README.md), apart from everything of its
//               user's: launched with SPECTASHELL_DEMO naming a folder, it keeps its files, settings, device key,
//               ~/.ssh, keepers and This Mac's files there or under names of their own, and starts no iCloud sync and
//               no push (04-APP.md §7).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-01
//  @lastUpdated 2026-11-20
//
//  Why: the Mac app's pictures are made on the developer's Mac, where the app is also theirs. Run as itself it would
//  show their hosts, their ~/.ssh/config and agent, their Mac's kept shells and home, sign with their device key (and
//  ask for Touch ID), and sync the demo's hosts into their iCloud (Kennt, 2026-11-01). Nothing of the demo's reaches
//  the user's, and nothing of theirs reaches a picture.
//
//  - `folder` is the demo's (SPECTASHELL_DEMO, an absolute path); nil runs the app as itself. Inside it: `support`
//    (AppFolders.support), `ssh` (the core's ~/.ssh, empty), `keepers` (this Mac's keepers' folder,
//    SPECTASHELL_RUNTIME_DIR) and `home` (This Mac in Files).
//  - Settings are a suite of their own (`AppDefaults.store`), never the app's domain.
//  - The device and listing keys are Keychain items of their own service, and never ask for the owner.
//  - `prepare()` runs first at launch, before the core starts: the environment the core and its keepers read. The core
//    hears it through Start.environment (TerminalSession.start): Go took its own copy of the environment when the app
//    was loaded, so a change made here never reached it, and a demo listed its user's own shells and offered their
//    SSH agent (2026-11-20).
//

import Foundation

enum DemoMode {
    /// The demo's folder, when the app runs as the demo; nil when it runs as itself.
    static let folder: URL? = {
        guard let path = ProcessInfo.processInfo.environment["SPECTASHELL_DEMO"], path.hasPrefix("/") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: true)
    }()

    static var isOn: Bool { folder != nil }

    /// The demo's settings, a suite of their own.
    static let defaultsSuite = "ai.calidalab.sdterm.demo"

    /// The demo's Keychain service for its keys (KeychainIdentityStore.service is the user's).
    static let keychainService = "ai.calidalab.sdterm.identity.demo"

    /// A folder of the demo's, made when missing (0700).
    static func subfolder(_ name: String) -> URL? {
        guard let folder else { return nil }
        let url = folder.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return url
    }

    /// Before the core starts: this Mac's keepers in the demo's folder, and no SSH agent, so the demo neither lists
    /// the user's kept shells nor offers their agent's keys.
    static func prepare() {
        guard isOn, let keepers = subfolder("keepers") else { return }
        setenv("SPECTASHELL_RUNTIME_DIR", keepers.path, 1)
        unsetenv("SSH_AUTH_SOCK")
    }
}

/// The app's settings: the user's domain, or the demo's suite (DemoMode).
enum AppDefaults {
    /// UserDefaults is documented thread-safe, though not marked Sendable; the reference itself never changes.
    nonisolated(unsafe) static let store: UserDefaults = DemoMode.isOn
        ? UserDefaults(suiteName: DemoMode.defaultsSuite)! : .standard
}
