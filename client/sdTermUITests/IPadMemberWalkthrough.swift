//
//  @file        IPadMemberWalkthrough.swift
//  @description A team's member on a real iPad of another Apple ID (Docs/design/07-TEAMS.md §1): the group someone
//               shares with them, named as their team; the shells kept on its host listed in Running with their last
//               lines, with no login of the member's own (the listing key its owner let in); none of the owner's shells
//               on a host outside the team; Leave Team… asking before anything is done; and nothing only an owner may
//               do.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1, and
//  only on an iPad. What it looks for is given: TEST_RUNNER_SDTERM_TEAM (the group shared with this user),
//  TEST_RUNNER_SDTERM_SHELL (a line a shell kept on the team's host printed) and TEST_RUNNER_SDTERM_NOT_SHELL (a line a
//  shell of the owner's outside the team printed). It logs in nowhere; a Face ID a restored tab asks for at launch is
//  cancelled. It changes nothing: Leave Team… is closed without an answer. Pictures are attachments.
//

import XCTest

@MainActor
final class IPadMemberWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let env = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        try XCTSkipUnless(env["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The iPad's layout.")
        continueAfterFailure = true
    }

    func testAMemberOfAnotherUsersTeam() throws {
        let team = env["SDTERM_TEAM"] ?? "", shell = env["SDTERM_SHELL"] ?? "", notShell = env["SDTERM_NOT_SHELL"] ?? ""
        try XCTSkipIf(team.isEmpty || shell.isEmpty || notShell.isEmpty,
                      "Give TEST_RUNNER_SDTERM_TEAM, TEST_RUNNER_SDTERM_SHELL and TEST_RUNNER_SDTERM_NOT_SHELL.")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        dismissQuestions()

        let waiting = app.descendants(matching: .any)["sidebar.keysWait"]
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 90), "keys wait for iCloud no longer, once it is read")
        open("sidebar.hosts", page: "Hosts")

        // The team's host's shells, listed with the listing key its owner let in: no login, no Face ID.
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", shell)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 90), "Running lists the shells kept on the team's host")
        // The owner's shells on a host outside the team are not the member's to see.
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", notShell)).firstMatch.exists,
                       "a shell of the owner's outside the team is not listed")
        picture("1-running")

        // The group, named as this user's team, with what a member may do.
        let group = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", team)).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10), "the group \(team) is listed")
        group.tap()
        // Whose team it is, by the owner's name when iCloud gives it to the member; it gave none on 2026-10-27, and the
        // page then says "A team".
        let whose = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'A team' OR label CONTAINS \"'s team\""))
            .firstMatch
        XCTAssertTrue(whose.waitForExistence(timeout: 10), "its page says it is a team's")
        XCTAssertFalse(app.buttons["Manage Sharing…"].exists, "a member does not manage the sharing")
        XCTAssertFalse(app.buttons["Stop Sharing…"].exists, "a member does not stop it")
        picture("2-group")

        // Leave Team… asks; closed without an answer, the group stays.
        let leave = app.buttons["Leave Team…"].firstMatch
        XCTAssertTrue(leave.waitForExistence(timeout: 5), "a member may leave")
        leave.tap()
        let confirm = app.buttons["Leave"].firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "Leave Team… asks before leaving")
        picture("3-leave-asks")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "a tap outside closes the question")
        XCTAssertTrue(whose.waitForExistence(timeout: 5), "the group stays")
        picture("4-still-a-member")
    }

    /// Taps the sidebar's row `id` and waits for the tab strip to name `page`.
    private func open(_ id: String, page: String) {
        let element = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(id) is shown")
        element.tap()
        let tab = app.descendants(matching: .any)["tab.page"].firstMatch
        let shown = NSPredicate(format: "label == %@", page)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: tab)], timeout: 10),
                       .completed, "\(page) is shown")
    }

    /// Cancels what restored tabs ask at launch — a host's password in the app, the device key's Face ID over it.
    private func dismissQuestions() {
        for _ in 0..<5 {
            let inApp = app.buttons["Cancel"].firstMatch
            let faceID = springboard.buttons["Cancel"].firstMatch
            // Either may be gone by the time it is tapped (the system takes Face ID's alert away by itself): it is
            // tapped only while it can be.
            if faceID.waitForExistence(timeout: 2) {
                if faceID.isHittable { faceID.tap() }
            } else if inApp.waitForExistence(timeout: 2) {
                if inApp.isHittable { inApp.tap() }
            } else {
                return
            }
        }
    }

    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
