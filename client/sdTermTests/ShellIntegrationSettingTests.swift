//
//  @file        ShellIntegrationSettingTests.swift
//  @description The Shell Integration setting reaches the session, on every device: new shells, local and on hosts,
//               start with it as it is set, and follow it when it changes.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-28
//  @lastUpdated 2026-10-28
//
//  Until 2026-10-28 only the Mac's AppDelegate kept the session to the setting; the iPad and iPhone's AppModel never
//  did, so turning it off there changed nothing. Both call TerminalSession.follow(shellIntegrationOf:) now.
//

import Foundation
import Testing
@testable import sdTerm

@MainActor
struct ShellIntegrationSettingTests {
    @Test func theSessionFollowsTheSetting() async {
        let settings = TerminalSettingsStore(defaults: UserDefaults(suiteName: "integration-\(UUID().uuidString)")!)
        let session = TerminalSession()
        settings.shellIntegration = false
        session.follow(shellIntegrationOf: settings)
        #expect(!session.shellIntegration)

        settings.shellIntegration = true
        // The change is taken up on the main queue, after the store's change is done: wait for that turn.
        await withCheckedContinuation { done in DispatchQueue.main.async { done.resume() } }
        #expect(session.shellIntegration)
    }
}
