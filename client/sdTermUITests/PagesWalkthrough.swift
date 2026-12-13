//
//  @file        PagesWalkthrough.swift
//  @description A walk through a page beside a shell on a real iPad (Docs/design/05-WINDOWS.md §2): a shell opened on
//               the GPU box prints ComfyUI's address there (`http://localhost:8188/`), its Open Link opens ComfyUI in a
//               pane beside the shell over a forward of the port, and the page and the shell are closed again.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-12-13
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1. It
//  expects ComfyUI listening on 8188 on the GPU box, given as TEST_RUNNER_SDTERM_HOST (user@address, a host with
//  shells kept), and the device key's Face ID at launch. The shell it opens is hung up at its end. Pictures are kept as
//  attachments.
//
//  The link is found on the screen by its cell: the shell is cleared first, so the address is the first row, and the
//  cell's size is the pane's over the status line's "columns × rows".
//

import XCTest

@MainActor
final class PagesWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private let env = ProcessInfo.processInfo.environment

    override func setUp() async throws {
        try XCTSkipUnless(env["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        continueAfterFailure = false
    }

    func testAPageOpensBesideItsShell() throws {
        let host = env["SDTERM_HOST"] ?? ""
        let at = try XCTUnwrap(host.lastIndex(of: "@"), "Give TEST_RUNNER_SDTERM_HOST, as user@address.")
        let user = String(host[..<at]), address = String(host[host.index(after: at)...])
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        dismissQuestions()
        tap("sidebar.hosts")

        // A shell of its own on the GPU box: the Running count goes up by one, so the shell hung up at the end is the
        // walkthrough's, never one it took over (a coding agent's, kept on the box).
        let runningRow = app.descendants(matching: .any)["sidebar.running"].firstMatch
        XCTAssertTrue(runningRow.waitForExistence(timeout: 10), "the sidebar lists Running")
        let listed = app.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", "kept · \(user) · \(address)")).firstMatch
        XCTAssertTrue(listed.waitForExistence(timeout: 30), "the box's kept shells are listed, so the count is whole")
        let before = Int(runningRow.label.components(separatedBy: ", ").last ?? "") ?? 0
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search hosts'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "Hosts has its search")
        search.tap()
        search.typeText(host)
        let connect = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Connect to \(host)")).firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 5), "the search offers to connect")
        connect.tap()
        let terminal = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Terminal'")).firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 30), "the shell opened")
        let size = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ × [0-9]+'")).firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 30), "the shell is running (its status line says its size)")
        let counted = NSPredicate(format: "label == %@", "Running, \(before + 1)")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: counted, object: runningRow)],
                                      timeout: 30), .completed, "the shell is a new one, not one taken over")

        terminal.tap()
        terminal.typeText("clear; printf 'http://localhost:8188/\\n'\n")

        // Open Link over the address, on the first row. The terminal does not show its text to accessibility, so the
        // address is known printed when its menu offers Open Link: pressed again until it does.
        let parts = size.label.components(separatedBy: " × ").compactMap { Double($0) }
        XCTAssertEqual(parts.count, 2, "the size reads as columns × rows")
        let point = terminal.coordinate(withNormalizedOffset: CGVector(dx: 6.5 / parts[0], dy: 0.5 / parts[1]))
        let open = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Open Link'")).firstMatch
        for _ in 0..<5 where !open.exists {
            point.press(forDuration: 1.0)
            if open.waitForExistence(timeout: 3) { break }
            terminal.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.9)).tap() // puts away another menu
        }
        XCTAssertTrue(open.exists, "the address offers Open Link")
        picture("2-open-link")
        open.tap()

        // The page beside the shell, over the forward, ComfyUI's.
        let pane = app.descendants(matching: .any)["page.8188"].firstMatch
        XCTAssertTrue(pane.waitForExistence(timeout: 15), "the page opened in a pane")
        let address = app.staticTexts["page.address"].firstMatch
        XCTAssertTrue(address.waitForExistence(timeout: 5) && address.label.contains(":8188"),
                      "the bar says the host's port, not the forward's")
        let title = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'ComfyUI'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 60), "ComfyUI loaded over the forward")
        XCTAssertGreaterThan(pane.frame.minX, terminal.frame.minX, "the page is beside the shell, to its right")
        picture("3-page-beside")

        // Closed: the shell takes the whole tab again; then the shell is hung up.
        tap("page.close")
        XCTAssertTrue(pane.waitForNonExistence(timeout: 5), "the page closed")
        picture("4-page-closed")
        terminal.tap()
        app.typeKey("w", modifierFlags: .command)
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
