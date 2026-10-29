//
//  @file        FilesPanesWalkthrough.swift
//  @description A walk through the SFTP page's two panes on a real iPad (Docs/design/03-FILES.md §2.1): This iPad
//               opened (the app's Documents), a second pane beside it opened on the GPU box, and a file of the iPad
//               copied into the box's home with its menu's Copy to, the report saying the original stays.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1. It
//  expects `pane-test-from-ipad.txt` in the app's Documents (put there with `devicectl device copy to`), and a host of
//  the book named "GPU Box" the iPad logs in to; the file it copies there is the run's to remove. Pictures are kept as
//  attachments.
//

import XCTest

@MainActor
final class FilesPanesWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        continueAfterFailure = false
    }

    func testTwoPanesCopyFromTheIPadToAHost() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        dismissQuestions()
        tap("sidebar.files")

        // This iPad: the app's own Documents.
        let device = app.buttons["files.device"].firstMatch
        XCTAssertTrue(device.waitForExistence(timeout: 10), "the place picker offers this device")
        device.tap()
        let sample = app.staticTexts["pane-test-from-ipad.txt"].firstMatch
        XCTAssertTrue(sample.waitForExistence(timeout: 15), "This iPad lists the app's Documents")
        picture("1-this-ipad")

        // The second pane, on the GPU box.
        tap("files.split")
        let box = app.buttons["files.host.GPU Box"].firstMatch
        XCTAssertTrue(box.waitForExistence(timeout: 10), "the second pane starts with the place picker")
        picture("2-second-pane-picker")
        box.tap()
        XCTAssertTrue(app.staticTexts["ComfyUI"].firstMatch.waitForExistence(timeout: 60), "the box's home is listed")
        picture("3-two-panes")

        // Copied to the box with the item's menu.
        sample.press(forDuration: 1.2)
        let copy = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Copy to'")).firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5), "the item's menu copies to the pane beside")
        picture("4-menu")
        copy.tap()
        let copied = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Copied 1 item from This iPad'"))
            .firstMatch
        XCTAssertTrue(copied.waitForExistence(timeout: 60), "the report says what was copied and that the original stays")
        picture("5-copied")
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
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(id) is shown")
        element.tap()
    }

    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
