//
//  @file        PhoneFilesWalkthrough.swift
//  @description The iPhone's files on a real device (Docs/design/03-FILES.md §1, 03-FILES.md §2): the SFTP tab's place
//               pushed over the chooser, its back button going back to choose another; a host's script opened from the
//               list in the text viewer; and the same script's path printed in a shell, long-pressed and opened — in
//               the text viewer too, not Quick Look (Kennt on the iPhone, 2026-10-26); the tab switcher opened from the
//               terminal with the keyboard down, which came back with the terminal; and a tab closed from its menu.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-30
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1, and
//  only on an iPhone. It needs Kennt's host "GPU Box" with ~/install_acestep.sh, and the device key's Face ID when the
//  host asks for it. It opens one shell there, types `ls` into it, and closes its tab at the end (Close Tab, the tab held). Pictures are kept as
//  attachments.
//

import XCTest

@MainActor
final class PhoneFilesWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private let host = "GPU Box"
    private let file = "install_acestep.sh"

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .phone, "The iPhone's layout.")
        continueAfterFailure = false
    }

    func testTheFilesOfAHost() throws {
        XCUIDevice.shared.orientation = .portrait
        app.launch()
        dismissQuestions()
        if app.buttons["terminal.back"].waitForExistence(timeout: 2) { app.buttons["terminal.back"].tap() }

        // The SFTP tab: back to the chooser if a place was left open.
        tab("SFTP")
        let back = app.navigationBars.buttons["SFTP"]
        if back.waitForExistence(timeout: 2) { back.tap() }
        XCTAssertTrue(app.buttons["files.device"].waitForExistence(timeout: 5), "the chooser")
        picture("1-chooser")

        // The host's home, pushed over the chooser: its script opens in the text viewer.
        app.buttons["files.host.\(host)"].tap()
        for (moment, wait) in [("0.5s", 0.5), ("2s", 1.5), ("5s", 3.0)] {
            sleep(for: wait)
            picture("1b-after-tap-\(moment)")
        }
        let listed = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'files.row.'")).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 60), "the host's folder (Face ID, if the host asks)")
        XCTAssertTrue(app.navigationBars.buttons["SFTP"].exists, "a back button to the chooser")
        picture("2-folder")
        // The list lays out its rows as they scroll in.
        let row = app.buttons["files.row.\(file)"]
        for _ in 0..<15 where !(row.exists && row.isHittable) {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(row.isHittable, "the script in the list")
        row.tap()
        XCTAssertTrue(app.buttons["viewer.edit"].waitForExistence(timeout: 15), "the text viewer, not Quick Look")
        picture("3-viewer-from-list")
        app.buttons["Done"].firstMatch.tap()

        // Back goes back to choose another place.
        app.navigationBars.buttons["SFTP"].tap()
        XCTAssertTrue(app.buttons["files.device"].waitForExistence(timeout: 5), "back at the chooser")
        picture("4-back")

        // A shell on the host: its path printed, long-pressed, opened.
        tab("Hosts")
        app.buttons["host.\(host)"].tap()
        if app.buttons["New Shell"].waitForExistence(timeout: 2) { app.buttons["New Shell"].tap() }
        XCTAssertTrue(app.buttons["terminal.back"].waitForExistence(timeout: 60), "the terminal (Face ID, if asked)")
        let terminal = app.otherElements["Terminal"].firstMatch.exists
            ? app.otherElements["Terminal"].firstMatch : app.descendants(matching: .any)["Terminal"].firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 10))
        XCTAssertTrue(sizeText().waitForExistence(timeout: 30), "the shell's status line")
        terminal.tap()
        app.typeText("clear; ls \(file)\n")
        sleep(for: 3) // the shell prints, and the path is checked on the host
        picture("5-ls")
        let grid = sizeText().label.split(separator: "×").map { Int($0.trimmingCharacters(in: .whitespaces)) ?? 0 }
        let rows = max(grid.count == 2 ? grid[1] : 25, 1)
        // The path's line is the first: clear took the command's line too. A few columns into it.
        let point = terminal.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 0))
            .withOffset(CGVector(dx: 30, dy: terminal.frame.height * 0.5 / CGFloat(rows)))
        point.press(forDuration: 1.0)
        let open = app.menuItems["Open File"].firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5), "Open File in the menu over the path")
        picture("6-menu")
        open.tap()
        XCTAssertTrue(app.buttons["viewer.edit"].waitForExistence(timeout: 15), "the text viewer, not Quick Look")
        picture("7-viewer-from-shell")
        app.buttons["Done"].firstMatch.tap()

        // The switcher opens with the keyboard down, and the terminal brings it back.
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the terminal's keyboard")
        app.buttons["terminal.tabs"].tap()
        XCTAssertTrue(app.buttons["switcher.done"].waitForExistence(timeout: 5))
        let down = waitForGone(app.keyboards.firstMatch)
        picture("8-switcher")
        if !down { hierarchy("8-switcher-tree") }
        XCTAssertTrue(down, "the keyboard down over the switcher")
        app.buttons["switcher.done"].tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 5), "the keyboard back in the terminal")

        // The test's tab closed from its menu, the tab held: its shell hung up.
        app.buttons["terminal.tabs"].tap()
        XCTAssertTrue(app.buttons["switcher.done"].waitForExistence(timeout: 5))
        let cells = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'switcher.tab.'"))
        let count = cells.count
        cells.element(boundBy: count - 1).press(forDuration: 1.0)
        let close = app.buttons["Close Tab"].firstMatch
        XCTAssertTrue(close.waitForExistence(timeout: 5), "the tab's menu")
        picture("9-menu")
        close.tap()
        XCTAssertTrue(cells.element(boundBy: count - 1).waitForNonExistence(timeout: 5), "the tab closed")
        picture("10-closed")
        if app.buttons["switcher.done"].exists { app.buttons["switcher.done"].tap() }
    }

    private func waitForGone(_ element: XCUIElement, timeout: TimeInterval = 5) -> Bool {
        let gone = expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        return XCTWaiter().wait(for: [gone], timeout: timeout) == .completed
    }

    private func sizeText() -> XCUIElement {
        app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' × '")).firstMatch
    }

    /// Chooses a tab, again if a tap came while the terminal was still sliding away and was lost.
    private func tab(_ title: String) {
        let button = app.tabBars.buttons[title]
        XCTAssertTrue(button.waitForExistence(timeout: 5), "the \(title) tab")
        for _ in 0..<3 where !button.isSelected {
            button.tap()
            _ = button.wait(for: \.isSelected, toEqual: true, timeout: 2)
        }
        XCTAssertTrue(button.isSelected, "the \(title) tab chosen")
    }

    /// Cancels what restored tabs ask at launch (a host's password), which covers the window.
    private func dismissQuestions() {
        for _ in 0..<5 {
            let cancel = app.buttons["Cancel"].firstMatch
            guard cancel.waitForExistence(timeout: 3) else { return }
            cancel.tap()
        }
    }

    private func sleep(for seconds: TimeInterval) {
        _ = app.staticTexts["never.there"].waitForExistence(timeout: seconds)
    }

    /// The app's element tree, for a step that failed.
    private func hierarchy(_ name: String) {
        let attachment = XCTAttachment(string: app.debugDescription)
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
