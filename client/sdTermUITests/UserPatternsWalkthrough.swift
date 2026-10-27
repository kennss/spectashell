//
//  @file        UserPatternsWalkthrough.swift
//  @description The patterns of Docs/USERS.md §2 played on a real iPad, as one person's afternoon: a server operator's
//               commands and a snippet run from the side panel, the host's files over SFTP (2.2); a long job left
//               running, seen in Running by its last lines and found again after the app is quit (2.3); a program
//               asking for the user while they are elsewhere, told under the bell (2.4); coming back to it from
//               Running and stopping it with the key row's ^C (2.5). The shell is ended and the snippet deleted.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-27
//
//  As the other walkthroughs, it acts on the device's own data and runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1, and
//  only on an iPad. It logs in to TEST_RUNNER_SDTERM_HOST (user@address) with the device key, so someone passes its
//  Face ID at the device, at the first login and again after the relaunch. The terminal shows no text to
//  accessibility: what the shell printed is in the pictures, and on the host, for whoever runs this. 2.1 (local
//  shells) is the Mac's, and 2.6 (sharing a shell) IPadWatchWalkthrough's.
//

import XCTest

@MainActor
final class UserPatternsWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private let env = ProcessInfo.processInfo.environment
    private static let snippet = "disk check"

    override func setUp() async throws {
        try XCTSkipUnless(env["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "The iPad's layout.")
        continueAfterFailure = true
    }

    func testAnAfternoonOfThePatterns() throws {
        let host = env["SDTERM_HOST"] ?? ""
        try XCTSkipIf(host.isEmpty, "Give TEST_RUNNER_SDTERM_HOST, as user@address.")
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        waitOutFaceID()

        // 2.2 — a server operator: a shell on the host, a few commands. Its tab comes after the tabs the window
        // already has (the second run typed the job into a tab the first left, 2026-10-27).
        tap("sidebar.hosts")
        let tabs = app.descendants(matching: .any).matching(NSPredicate(format: "identifier MATCHES 'tab\\\\.[0-9]+'"))
        let ours = "tab.\(tabs.count)"
        let search = app.textFields.matching(NSPredicate(format: "placeholderValue BEGINSWITH 'Search hosts'")).firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10), "Hosts has its search")
        search.tap()
        search.typeText(host)
        let connect = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Connect to \(host)")).firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 5), "the search offers to connect")
        connect.tap()
        let terminal = shellReady()
        terminal.typeText("clear; echo ops-$((2*2)); df -h / | tail -1; uptime\n")
        pause(3)
        picture("2.2-1-commands")

        // A snippet for the routine, run from the side panel. One left by a run cut short goes first.
        tap("sidebar.snippets")
        if app.buttons["snippets.edit.\(Self.snippet)"].waitForExistence(timeout: 3) { deleteSnippet() }
        tap("snippets.new")
        let name = app.textFields["snippet.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(Self.snippet)
        let text = app.textViews["snippet.text"]
        text.tap()
        text.typeText("echo snippet-from-ipad; df -h / | tail -1")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["snippets.edit.\(Self.snippet)"].waitForExistence(timeout: 5), "the snippet is saved")
        tap(ours)
        if !element("panel.segment.snippets").waitForExistence(timeout: 3) { tap("tab.panel") }
        tap("panel.segment.snippets")
        tap("panel.snippet.\(Self.snippet)")
        tap("panel.run")
        pause(3)
        picture("2.2-2-snippet-run")

        // The host's files.
        tap("sidebar.files")
        let box = element("files.host.GPU Box TEST team")
        if box.waitForExistence(timeout: 10) { box.tap() }
        XCTAssertTrue(app.staticTexts["ComfyUI"].firstMatch.waitForExistence(timeout: 60), "the host's home is listed")
        picture("2.2-3-files")

        // 2.3 — a long job, left running.
        tap(ours)
        terminal.tap()
        terminal.typeText("clear; for i in $(seq 1 900); do echo job-step-$i; sleep 1; done\n")
        pause(4)
        picture("2.3-1-job-started")
        tap("sidebar.hosts")
        let job = app.buttons.matching(NSPredicate(format: "label CONTAINS 'job-step-'")).firstMatch
        XCTAssertTrue(job.waitForExistence(timeout: 60), "Running shows the job by its last lines")
        picture("2.3-2-running")

        // The app quit and opened again: the job is where it was, still running.
        app.terminate()
        app.launch()
        waitOutFaceID()
        tap(ours)
        let back = shellReady()
        pause(4)
        picture("2.3-3-after-relaunch")

        // 2.4 — the program asks for the user while they are on another page: told under the bell.
        back.typeKey("c", modifierFlags: .control)
        back.typeText("clear; sleep 8; printf '\\033]9;Agent needs approval\\007'; echo asked\n")
        tap("tab.page")
        let bell = element("tab.notices")
        let told = NSPredicate(format: "label CONTAINS 'unread'")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: told, object: bell)], timeout: 30),
                       .completed, "the bell counts the program's notice")
        picture("2.4-1-bell")
        bell.tap()
        pause(2)
        picture("2.4-2-notices")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95)).tap()

        // 2.5 — back from Running, the key row's ^C, then the shell ended.
        tap("sidebar.hosts")
        let card = app.buttons.matching(NSPredicate(format: "label CONTAINS 'asked'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 30), "Running shows the shell by its last lines")
        card.tap()
        let again = shellReady()
        again.typeText("sleep 300")
        let controlC = element("keyrow.^C")
        if controlC.waitForExistence(timeout: 3) {
            controlC.tap()
        } else {
            again.typeText("\n")
            again.typeKey("c", modifierFlags: .control)
        }
        pause(2)
        picture("2.5-1-interrupted")
        // `exit 0`: after the ^C a bare exit ends with 130, and a shell that fails keeps its pane to say so.
        again.typeText("exit 0\n")
        pause(3)
        picture("2.5-2-ended")

        // The snippet goes.
        tap("sidebar.snippets")
        deleteSnippet()
    }

    /// Deletes the snippet from the Snippets page.
    private func deleteSnippet() {
        tap("snippets.edit.\(Self.snippet)")
        tap("snippet.delete")
        // The question's button, not the row that asked it: both are "Delete Snippet", and the row lies under the
        // question, where a tap does not reach it (the first run tapped the row, 2026-10-27).
        let asked = NSPredicate(format: "label == 'Delete Snippet' AND identifier != 'snippet.delete'")
        let confirm = app.buttons.matching(asked).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5), "deleting asks first")
        if confirm.exists { confirm.tap() }
        XCTAssertTrue(app.buttons["snippets.edit.\(Self.snippet)"].waitForNonExistence(timeout: 10), "the snippet is gone")
    }

    /// The tab's shell, once it runs: its status line says its size.
    private func shellReady() -> XCUIElement {
        let terminal = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Terminal'")).firstMatch
        XCTAssertTrue(terminal.waitForExistence(timeout: 90), "the shell opened (Face ID passed)")
        let size = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ × [0-9]+'")).firstMatch
        XCTAssertTrue(size.waitForExistence(timeout: 90), "the shell is running")
        terminal.tap()
        return terminal
    }

    /// Face ID's alerts come and go over the app while it logs in; the app is used once they are gone.
    private func waitOutFaceID() {
        let alert = springboard.alerts.firstMatch
        for _ in 0..<10 where alert.waitForExistence(timeout: 3) { _ = alert.waitForNonExistence(timeout: 30) }
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func tap(_ id: String) {
        let element = element(id)
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(id) is shown")
        if element.exists { element.tap() }
    }

    private func pause(_ seconds: TimeInterval) { _ = app.staticTexts["never.there"].waitForExistence(timeout: seconds) }

    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
