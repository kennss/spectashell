//
//  @file        AppName.swift
//  @description The app's name as the user sees it — "SpectaShell", of the Specta family (Kennt, 2026-10-23) — read
//               from the bundle, so the menus, windows and sentences that name the app say what the Home Screen, the
//               Dock and the About panel say; and its version as the Help page and the website's manual say it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The bundle's display name is set in one place, client/project.yml. sdTerm stays the name of what the user does not
//  see and something depends on (project.yml's header): the code, the bundle id and iCloud container, the keepers'
//  owner and TERM_PROGRAM (TerminalSession's appName), and the keeper's name and folder on hosts. The device key's
//  comment in hosts' authorized_keys says "SpectaShell on <device>" since 2026-10-24 (TerminalSession.deviceKeyComment);
//  keys put there before keep "sdTerm on …". A sentence the core says to the user names SpectaShell too.
//

import Foundation

enum AppName {
    /// "SpectaShell".
    static let shown: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? "SpectaShell"
    }()

    /// "SpectaShell 0.5.0 (1)": the version and build, as the About panel shows them and the website's manual names the
    /// version it is the help of (scripts/build-manual.py), so the two can be matched.
    static let version: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        let short = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? "\(shown) \(short)" : "\(shown) \(short) (\(build))"
    }()
}
