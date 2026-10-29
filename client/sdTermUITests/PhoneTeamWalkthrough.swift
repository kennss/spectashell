//
//  @file        PhoneTeamWalkthrough.swift
//  @description A team's group on a real iPhone (Docs/design/07-TEAMS.md §1): its menu's Stop Sharing… asks before
//               anything is done, and Manage Sharing… opens the app's own sheet that says what a member may do — both
//               presented by the page, since an item of a menu presents nothing itself.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-30
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1, and
//  only on an iPhone; TEST_RUNNER_SDTERM_TEAM names a group this user shares (its owner's device). It changes nothing:
//  it closes every question without answering it, and checks the group is still shared after. Pictures are
//  attachments.
//

import XCTest

@MainActor
final class PhoneTeamWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The iPhone's layout.")
        continueAfterFailure = false
    }

    func testStopSharingAsksFirst() throws {
        let team = ProcessInfo.processInfo.environment["SDTERM_TEAM"] ?? ""
        try XCTSkipIf(team.isEmpty, "Name a group this user shares in TEST_RUNNER_SDTERM_TEAM.")
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        dismissQuestions()
        if app.buttons["terminal.back"].waitForExistence(timeout: 2) { app.buttons["terminal.back"].tap() }
        app.tabBars.buttons["Hosts"].tap()

        let group = app.staticTexts[team].firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10), "the group \(team) is listed")
        group.tap()
        XCTAssertTrue(app.navigationBars[team].waitForExistence(timeout: 5), "its page opens")
        let shared = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Shared'")).firstMatch
        XCTAssertTrue(shared.waitForExistence(timeout: 5), "the group is shared")
        picture("1-group")

        // Stop Sharing… asks; Cancel leaves the team as it was.
        menu().buttons["Stop Sharing…"].tap()
        let stop = app.buttons["Stop Sharing"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "Stop Sharing… asks before stopping")
        XCTAssertTrue(app.staticTexts["The people it is shared with lose the group and its hosts. It stays yours."]
            .exists, "the question says what stopping does")
        picture("2-stop-sharing-asks")
        // The question comes from the menu's button as a popover with no Cancel (iOS 26 on): a tap outside it closes
        // it, as Cancel did.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.75)).tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 5), "a tap outside closes the question")
        XCTAssertTrue(shared.waitForExistence(timeout: 5), "the group is still shared")
        picture("3-still-shared")

        // Manage Sharing… opens the app's sheet first, which says what a member let in may do.
        menu().buttons["Manage Sharing…"].tap()
        XCTAssertTrue(app.navigationBars["Sharing \(team)"].waitForExistence(timeout: 5), "the sharing sheet opens")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'every shell of that account'"))
            .firstMatch.exists, "it says what a member let in may do")
        picture("4-sharing-sheet")
        app.navigationBars["Sharing \(team)"].buttons["Cancel"].tap()
        XCTAssertTrue(shared.waitForExistence(timeout: 5))
    }

    /// The group page's menu, open.
    private func menu() -> XCUIApplication {
        let button = app.buttons["group.menu"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the group's menu")
        button.tap()
        return app
    }

    /// Cancels what restored tabs ask at launch (a host's password), which covers the window.
    private func dismissQuestions() {
        for _ in 0..<5 {
            let cancel = app.buttons["Cancel"].firstMatch
            guard cancel.waitForExistence(timeout: 3) else { return }
            cancel.tap()
        }
    }

    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
