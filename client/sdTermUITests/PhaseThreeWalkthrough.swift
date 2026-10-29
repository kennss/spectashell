//
//  @file        PhaseThreeWalkthrough.swift
//  @description A walk through the iPad's round-3 phase-3 screens on a real device (Docs/design/04-APP.md §1): History,
//               Port Forwarding with New Forward and a running forward's page in Safari inside the app, and Settings —
//               its colour swatches, and a trigger made in its editor, refused while its pattern is one RE2 cannot read
//               (the core checks it), kept once it is, then deleted.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  As PhaseTwoWalkthrough, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1; the
//  trigger it makes is deleted at its end (its record, synced, goes too), and New Forward is cancelled, so nothing it
//  opens or saves stays. Pictures are kept as attachments.
//

import XCTest

@MainActor
final class PhaseThreeWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private static let name = "sdTerm walkthrough"

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        continueAfterFailure = false
    }

    func testThePhaseThreeScreens() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        dismissQuestions()

        tap("sidebar.history")
        picture("1-history")

        tap("sidebar.forwarding")
        picture("2-port-forwarding")
        // A forward the device runs (a saved one started with its host): its page opens in Safari inside the app, which
        // keeps the app on screen and the forward with it; Done comes back.
        let openInBrowser = app.buttons["Open in Browser"].firstMatch
        if openInBrowser.waitForExistence(timeout: 3) {
            openInBrowser.tap()
            let done = app.buttons["Done"].firstMatch
            XCTAssertTrue(done.waitForExistence(timeout: 10), "Safari opens inside the app")
            _ = app.webViews.firstMatch.waitForExistence(timeout: 15)
            picture("2b-in-app-safari")
            done.tap()
            XCTAssertTrue(openInBrowser.waitForExistence(timeout: 5), "Done comes back to Port Forwarding")
        }
        let newForward = app.buttons["New Forward"].firstMatch
        if newForward.waitForExistence(timeout: 3), newForward.isEnabled {
            newForward.tap()
            XCTAssertTrue(app.navigationBars["New Forward"].waitForExistence(timeout: 5))
            picture("3-new-forward")
            app.navigationBars.buttons["Cancel"].tap()
        }

        // Settings: the swatches, then a trigger.
        tap("sidebar.device")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        picture("4-settings")
        app.swipeUp()
        picture("5-settings-lower")
        let triggers = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Triggers'")).firstMatch
        XCTAssertTrue(triggers.waitForExistence(timeout: 5))
        triggers.tap()
        picture("6-triggers")
        // A trigger a run before left (it stopped before its cleanup) goes first.
        deleteTriggers()
        let newTrigger = app.buttons["New Trigger"].firstMatch
        scrollTo(newTrigger)
        newTrigger.tap()

        defer { deleteTriggers() }
        let name = app.textFields["trigger.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(Self.name)
        let pattern = app.textFields["trigger.pattern"]
        pattern.tap()
        pattern.typeText("walkthrough-(")
        app.navigationBars.buttons["Save"].tap()
        picture("7a-after-save")
        XCTAssertTrue(app.staticTexts["trigger.problem"].waitForExistence(timeout: 5),
                      "a pattern RE2 cannot read is refused")
        picture("7-trigger-refused")
        pattern.tap()
        pattern.typeText("[0-9]+)")
        app.navigationBars.buttons["Save"].tap()
        let kept = app.buttons["trigger.edit.\(Self.name)"]
        scrollTo(kept)
        XCTAssertTrue(kept.exists, "the trigger is kept")
        picture("8-trigger-kept")
    }

    /// Deletes every trigger the walkthrough made, wherever a run stopped. The list is lazy: a row loads only once it
    /// is scrolled to, so each is looked for down the whole list.
    private func deleteTriggers() {
        if app.navigationBars.buttons["Cancel"].exists { app.navigationBars.buttons["Cancel"].tap() }
        for _ in 0..<5 {
            let edit = app.buttons["trigger.edit.\(Self.name)"]
            scrollTo(edit)
            guard edit.exists else { break }
            edit.tap()
            let delete = app.buttons["trigger.delete"]
            XCTAssertTrue(delete.waitForExistence(timeout: 5))
            delete.tap()
            let confirm = app.buttons.matching(NSPredicate(
                format: "label == 'Delete Trigger' AND identifier != 'trigger.delete'")).firstMatch
            if confirm.waitForExistence(timeout: 5) { confirm.tap() }
            app.swipeDown()
        }
        let left = app.buttons["trigger.edit.\(Self.name)"]
        scrollTo(left)
        XCTAssertFalse(left.exists, "the walkthrough's triggers are gone")
        picture("9-cleaned-up")
    }

    /// Scrolls the list down until `element` is on screen, at most a few times.
    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    /// Cancels what restored tabs ask at launch (a host's password), which covers the window.
    private func dismissQuestions() {
        for _ in 0..<5 {
            let cancel = app.buttons["Cancel"].firstMatch
            guard cancel.waitForExistence(timeout: 3) else { return }
            cancel.tap()
        }
    }

    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    private func tap(_ id: String) {
        let element = element(id)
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
