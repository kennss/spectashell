//
//  @file        IPadTeamSyncWalkthrough.swift
//  @description What another device of the same user sees on a real iPad, with no login of its own
//               (Docs/design/02-CONNECTIONS.md §3, 06-SYNC.md §1, 07-TEAMS.md §1): a snippet made on the Mac, arrived
//               through iCloud; a shell the Mac keeps on a host, in Running with its last lines, listed with the
//               listing key; keys no longer waiting for iCloud once it is read; and the team's group this user shares —
//               who it is shared with, the sharing sheet that says what a member let in may do, and Stop Sharing…
//               asking before anything is done.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1, and
//  only on an iPad. What it looks for is given: TEST_RUNNER_SDTERM_SNIPPET (a snippet's name), TEST_RUNNER_SDTERM_SHELL
//  (a line a kept shell printed) and TEST_RUNNER_SDTERM_TEAM (a group this user shares). It logs in nowhere, so it needs
//  no Face ID; one a restored tab asks for at launch is cancelled. It changes nothing: every question is closed without
//  an answer. Pictures are attachments.
//

import XCTest

@MainActor
final class IPadTeamSyncWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let env = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        try XCTSkipUnless(env["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The iPad's layout.")
        continueAfterFailure = true
    }

    func testAnotherDeviceOfTheSameUser() throws {
        let snippet = env["SDTERM_SNIPPET"] ?? "", shell = env["SDTERM_SHELL"] ?? "", team = env["SDTERM_TEAM"] ?? ""
        try XCTSkipIf(snippet.isEmpty || shell.isEmpty || team.isEmpty,
                      "Give TEST_RUNNER_SDTERM_SNIPPET, TEST_RUNNER_SDTERM_SHELL and TEST_RUNNER_SDTERM_TEAM.")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        dismissQuestions()

        // iCloud read in this run: keys no longer wait for it.
        let waiting = app.descendants(matching: .any)["sidebar.keysWait"]
        XCTAssertTrue(waiting.waitForNonExistence(timeout: 90), "keys wait for iCloud no longer, once it is read")
        picture("1-sidebar")

        // The snippet made on the Mac.
        open("sidebar.snippets", page: "Snippets")
        XCTAssertTrue(app.staticTexts[snippet].firstMatch.waitForExistence(timeout: 60), "the Mac's snippet arrived")
        picture("2-snippets")

        // The shell the Mac keeps, in Running with its last lines.
        open("sidebar.hosts", page: "Hosts")
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", shell)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "Running lists the Mac's shell with its last lines")
        picture("3-running")

        // The team's group.
        let group = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", team)).firstMatch
        XCTAssertTrue(group.waitForExistence(timeout: 10), "the group \(team) is listed")
        group.tap()
        let shared = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Shared with'")).firstMatch
        XCTAssertTrue(shared.waitForExistence(timeout: 10), "its page says who it is shared with")
        picture("4-group")

        // Manage Sharing…: the app's sheet first, saying what a member let in may do.
        let manage = app.buttons["Manage Sharing…"].firstMatch
        XCTAssertTrue(manage.waitForExistence(timeout: 10), "the owner may manage the sharing")
        manage.tap()
        let note = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'every shell of that account'")).firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the sharing sheet says what a member let in may do")
        picture("5-sharing-sheet")
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(note.waitForNonExistence(timeout: 5))

        // Stop Sharing… asks; closed without an answer, the group stays shared.
        app.buttons["Stop Sharing…"].firstMatch.tap()
        let stop = app.buttons["Stop Sharing"].firstMatch
        XCTAssertTrue(stop.waitForExistence(timeout: 5), "Stop Sharing… asks before stopping")
        picture("6-stop-sharing-asks")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap()
        XCTAssertTrue(stop.waitForNonExistence(timeout: 5), "a tap outside closes the question")
        XCTAssertTrue(shared.waitForExistence(timeout: 5), "the group is still shared")
        picture("7-still-shared")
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
