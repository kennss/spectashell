//
//  @file        AppName.swift
//  @description The app's name as the user sees it — "SpectaShell", of the Specta family (Kennt, 2026-10-23) — read
//               from the bundle, so the menus, windows and sentences that name the app say what the Home Screen, the
//               Dock and the About panel say.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The bundle's display name is set in one place, client/project.yml. sdTerm stays the name of what the user does not
//  see and something depends on (project.yml's header): the code, the bundle id and iCloud container, the keepers'
//  owner and TERM_PROGRAM (TerminalSession's appName), the keeper's name and folder on hosts, and this device key's
//  comment, which is written in hosts' authorized_keys.
//

import Foundation

enum AppName {
    /// "SpectaShell".
    static let shown: String = {
        let info = Bundle.main.infoDictionary ?? [:]
        return info["CFBundleDisplayName"] as? String ?? info["CFBundleName"] as? String ?? "SpectaShell"
    }()
}
