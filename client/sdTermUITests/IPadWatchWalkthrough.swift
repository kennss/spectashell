//
//  @file        IPadWatchWalkthrough.swift
//  @description A teammate joins a shell on a real iPad (Docs/design/07-TEAMS.md §1, KEEPER.md §2.1): a shell another
//               device holds, found in Running by a line it printed, opened with Watch from its menu — watched, with
//               Take Keyboard — then its keyboard taken and a command typed into it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1, and
//  only on an iPad. TEST_RUNNER_SDTERM_SHELL is a line the shell printed; TEST_RUNNER_SDTERM_TYPE is the command typed
//  once the keyboard is taken (a Return follows). Joining logs in with the device key, so its Face ID must pass on the
//  device; with TEST_RUNNER_SDTERM_FACE_ID=1 someone is there, and what restored tabs ask at launch is passed too
//  instead of cancelled. What the command printed is read on the host, by whoever runs this. Pictures are attachments.
//

import XCTest

@MainActor
final class IPadWatchWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let env = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        try XCTSkipUnless(env["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The iPad's layout.")
        continueAfterFailure = false
    }

    func testWatchAShellThenTakeItsKeyboard() throws {
        let shell = env["SDTERM_SHELL"] ?? "", command = env["SDTERM_TYPE"] ?? ""
        try XCTSkipIf(shell.isEmpty || command.isEmpty, "Give TEST_RUNNER_SDTERM_SHELL and TEST_RUNNER_SDTERM_TYPE.")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        // With someone at the device, the Face ID restored tabs ask for at launch is passed, not cancelled.
        if env["SDTERM_FACE_ID"] == "1" {
            // Face ID's alerts come and go over the app while restored tabs log in: the app is used once they are gone.
            let alert = springboard.alerts.firstMatch
            for _ in 0..<10 where alert.waitForExistence(timeout: 3) { _ = alert.waitForNonExistence(timeout: 20) }
        } else {
            dismissQuestions()
        }
        let hosts = app.descendants(matching: .any)["sidebar.hosts"].firstMatch
        XCTAssertTrue(hosts.waitForExistence(timeout: 10))
        hosts.tap()

        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", shell)).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 90), "Running lists the shell by the line it printed")
        card.press(forDuration: 1.2)
        let watch = app.buttons["Watch"].firstMatch
        // Watch is offered for a shell not open here. A tab that watched it last time, restored, is it already: its
        // card has no menu then, and the press opens that tab, as a tap does.
        if watch.waitForExistence(timeout: 5) { watch.tap() }

        let take = app.buttons["Take Keyboard"].firstMatch
        XCTAssertTrue(take.waitForExistence(timeout: 120), "the shell is watched, with Take Keyboard")
        _ = app.staticTexts["never.there"].waitForExistence(timeout: 2) // the screen's replay drawn
        picture("1-watching")

        take.tap()
        XCTAssertTrue(take.waitForNonExistence(timeout: 15), "the keyboard is this device's")
        app.typeText(command + "\n")
        _ = app.staticTexts["never.there"].waitForExistence(timeout: 3)
        picture("2-typed")
    }

    /// Cancels what restored tabs ask at launch — a host's password in the app, the device key's Face ID over it.
    private func dismissQuestions() {
        for _ in 0..<5 {
            let inApp = app.buttons["Cancel"].firstMatch
            let faceID = springboard.buttons["Cancel"].firstMatch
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
