//
//  @file        PhoneWalkthrough.swift
//  @description A walk through the iPhone's screens on a real device (Docs/design/05-WINDOWS.md §1, 04-APP.md §4; M5):
//               the Hosts tab, a running shell's terminal with its tab switcher and snippets sheet when the device has
//               one open, the Snippets tab, and Settings with each of its Connections pages.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  As the iPad's walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1,
//  and only on an iPhone. It changes nothing: it cancels what restored tabs ask at launch, opens a shell only if one is
//  already running here, and types nothing into it. Pictures are kept as attachments.
//

import XCTest

@MainActor
final class PhoneWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The iPhone's layout.")
        continueAfterFailure = false
    }

    func testThePhoneScreens() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        dismissQuestions()
        // A terminal restored in front goes back to the tabs first.
        if app.buttons["terminal.back"].waitForExistence(timeout: 2) { app.buttons["terminal.back"].tap() }

        tab("Hosts")
        picture("1-hosts")

        // A shell running here: its terminal, the switcher, the snippets sheet.
        let running = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'running.'")).firstMatch
        if running.waitForExistence(timeout: 5) {
            running.tap()
            XCTAssertTrue(app.buttons["terminal.back"].waitForExistence(timeout: 10), "the terminal opens")
            dismissQuestions()
            picture("2-terminal")
            note("2-terminal size", size())
            app.buttons["terminal.tabs"].tap()
            XCTAssertTrue(app.buttons["switcher.done"].waitForExistence(timeout: 5), "the switcher opens")
            picture("3-switcher")
            // Another tab chosen in the switcher: its pane must lay out above the key row as the first did.
            let other = app.descendants(matching: .any)["switcher.tab.1"]
            if other.exists {
                other.tap()
                XCTAssertTrue(app.buttons["terminal.back"].waitForExistence(timeout: 5))
                sleepForLayout()
                picture("3b-other-tab")
                note("3b-other-tab size", size())
                app.buttons["terminal.tabs"].tap()
                app.descendants(matching: .any)["switcher.tab.0"].tap()
                sleepForLayout()
                picture("3c-first-tab-again")
                note("3c-first-tab-again size", size())
            } else {
                app.buttons["switcher.done"].tap()
            }
            let snippets = app.buttons["keyrow.snippets"].firstMatch
            if snippets.waitForExistence(timeout: 3) {
                snippets.tap()
                XCTAssertTrue(app.navigationBars["Snippets"].waitForExistence(timeout: 5), "the snippets sheet opens")
                picture("4-snippets-sheet")
                app.navigationBars["Snippets"].buttons["Done"].tap()
            }
            app.buttons["terminal.back"].tap()
        }

        tab("Snippets")
        picture("5-snippets")

        tab("Settings")
        XCTAssertTrue(app.navigationBars["Settings"].waitForExistence(timeout: 5))
        picture("6-settings")
        for (page, title) in [("Keys", "Keys"), ("Known Hosts", "Known Hosts"), ("Port Forwarding", "Port Forwarding"),
                              ("History", "History")] {
            let row = app.buttons["settings.\(page)"].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "\(page) is in Connections")
            row.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), "\(page) opens")
            picture("7-\(page.lowercased().replacingOccurrences(of: " ", with: "-"))")
            app.navigationBars[title].buttons.firstMatch.tap()
        }
        app.swipeUp()
        picture("8-settings-lower")
    }

    private func tab(_ title: String) {
        let button = app.tabBars.buttons[title]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the \(title) tab")
        button.tap()
    }

    /// Cancels what restored tabs ask at launch (a host's password), which covers the window.
    private func dismissQuestions() {
        for _ in 0..<5 {
            let cancel = app.buttons["Cancel"].firstMatch
            guard cancel.waitForExistence(timeout: 3) else { return }
            cancel.tap()
        }
    }

    /// The status line's grid size ("63 × 25"), which says how many rows the pane laid out.
    private func size() -> String {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch.label
    }

    /// Lets a pane that just came to the front lay out with the keyboard (the size comes back from the host).
    private func sleepForLayout() {
        _ = app.staticTexts["never.there"].waitForExistence(timeout: 2)
    }

    private func note(_ name: String, _ text: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
