//
//  @file        HostSourcesWalkthrough.swift
//  @description A walk through hosts from elsewhere on a real iPad (Docs/design/06-SYNC.md §2): a cloud's group another
//               device added, arrived through iCloud with its logo, and how its listing goes here — listed with the
//               credentials iCloud Keychain brought, or saying they are not on this device; then New Host's menu, the
//               Import sheet and AWS's sheet, each cancelled.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1. It
//  changes nothing: every sheet it opens is cancelled. It expects a DigitalOcean inventory added on another device.
//  Pictures are kept as attachments.
//

import XCTest

@MainActor
final class HostSourcesWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        continueAfterFailure = false
    }

    func testHostsFromElsewhere() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        dismissQuestions()
        tap("sidebar.hosts")
        picture("1-hosts")

        // The cloud's group, from the Mac through iCloud.
        let group = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'DigitalOcean'")).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 30), "the cloud's group arrived through iCloud")
        group.tap()
        let listed = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Listed from DigitalOcean'")).firstMatch
        let missing = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'not on this device'")).firstMatch
        let deadline = Date.now.addingTimeInterval(60)
        while !listed.exists && !missing.exists && Date.now < deadline { _ = listed.waitForExistence(timeout: 2) }
        picture(listed.exists ? "2-cloud-group-listed-here" : "2-cloud-group-no-credentials")
        XCTAssertTrue(listed.exists || missing.exists, "the group says how its listing goes on this device")

        // New Host's menu, Import and AWS, each cancelled.
        app.buttons["Hosts"].firstMatch.tap()
        tap("hosts.addMenu")
        picture("3-add-menu")
        app.buttons["Import from SSH Config…"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Import Hosts"].waitForExistence(timeout: 5))
        picture("4-import")
        app.navigationBars.buttons["Cancel"].tap()
        tap("hosts.addMenu")
        app.buttons["AWS…"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Add AWS"].waitForExistence(timeout: 5))
        picture("5-add-aws")
        app.navigationBars.buttons["Cancel"].tap()
    }

    /// Cancels what restored tabs ask at launch (a host's password), which covers the window.
    private func dismissQuestions() {
        for _ in 0..<5 {
            let cancel = app.buttons["Cancel"].firstMatch
            guard cancel.waitForExistence(timeout: 3) else { return }
            cancel.tap()
        }
    }

    private func tap(_ id: String) {
        let element = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(id) is shown")
        element.tap()
    }

    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
