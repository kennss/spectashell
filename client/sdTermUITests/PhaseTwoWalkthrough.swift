//
//  @file        PhaseTwoWalkthrough.swift
//  @description A walk through the iPad's round-3 phase-2 screens on a real device (Docs/design/04-APP.md §1): the
//               snippet library, a snippet made in its editor, run from the terminal's right-hand panel in a shell, the
//               command in the panel's History, the panel's Info, then Keys and Known Hosts — a picture kept of each.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  It drives the app as the user would, on the user's own data: so it runs only when asked
//  (TEST_RUNNER_SDTERM_WALKTHROUGH=1), the snippet it makes is deleted at its end (its record, synced, goes too), and
//  the snippet ("echo sdterm-walkthrough") is run only in a pane whose Info names a shell at its prompt — never into a
//  program such as Claude Code, where Return would send it. The pictures are the test's attachments, kept always:
//  `xcrun xcresulttool export attachments` takes them out of the result bundle. What the restored tabs ask at launch
//  (a host's password) is cancelled first, as it covers the window.
//

import XCTest

@MainActor
final class PhaseTwoWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private static let name = "sdTerm walkthrough"
    private static let command = "echo sdterm-walkthrough"
    private static let shells: Set<String> = ["bash", "zsh", "fish", "sh", "-bash", "-zsh"]

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        continueAfterFailure = false
    }

    @MainActor
    func testThePhaseTwoScreens() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        picture("1-launch")
        dismissQuestions()

        // The snippet library, and a snippet made in the editor.
        tap("sidebar.snippets")
        picture("2-snippets")
        tap("snippets.new")
        let name = app.textFields["snippet.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText(Self.name)
        let text = app.textViews["snippet.text"]
        text.tap()
        text.typeText(Self.command)
        picture("3-editor")
        app.navigationBars.buttons["Save"].tap()
        XCTAssertTrue(app.buttons["snippets.edit.\(Self.name)"].waitForExistence(timeout: 5), "the new snippet is listed")
        picture("4-snippet-saved")

        defer { deleteSnippet() }

        // A terminal tab whose pane is a shell at its prompt.
        guard let shellTab = findShellTab() else {
            picture("5-no-shell")
            XCTFail("no tab has a shell at its prompt to run the snippet in")
            return
        }
        picture("5-info-\(shellTab)")

        // Run from the panel; the command comes back in its History.
        tap("panel.segment.snippets")
        tap("panel.snippet.\(Self.name)")
        picture("6-panel-snippet")
        tap("panel.run")
        tap("panel.segment.history")
        XCTAssertTrue(element("history.\(Self.command)").waitForExistence(timeout: 10),
                      "the command run is in the pane's History (it needs the shell's integration)")
        picture("7-history")

        // Keys and Known Hosts.
        tap("tab.page")
        tap("sidebar.keys")
        picture("8-keys")
        tap("sidebar.knownHosts")
        picture("9-known-hosts")
    }

    /// Cancels what restored tabs ask at launch (a host's password), which covers the window: the tab it is for then
    /// says it could not connect, with Reconnect.
    @MainActor
    private func dismissQuestions() {
        for _ in 0..<5 {
            let cancel = app.buttons["Cancel"].firstMatch
            guard cancel.waitForExistence(timeout: 3) else { return }
            picture("question")
            cancel.tap()
        }
    }

    /// Opens each terminal tab with the panel's Info until one runs a shell at its prompt; its tab's index.
    @MainActor
    private func findShellTab() -> Int? {
        var index = 0
        while element("tab.\(index)").waitForExistence(timeout: 2) {
            element("tab.\(index)").tap()
            let toggle = element("tab.panel")
            if toggle.waitForExistence(timeout: 3), !element("panel.segment.info").exists { toggle.tap() }
            tap("panel.segment.info")
            let program = element("info.Program")
            if program.waitForExistence(timeout: 5), Self.shells.contains(program.label) { return index }
            index += 1
        }
        return nil
    }

    /// Deletes the walkthrough's snippet, wherever the test stopped.
    @MainActor
    private func deleteSnippet() {
        if element("tab.page").exists { element("tab.page").tap() }
        tap("sidebar.snippets")
        let edit = app.buttons["snippets.edit.\(Self.name)"]
        guard edit.waitForExistence(timeout: 5) else { return }
        edit.tap()
        tap("snippet.delete")
        // The confirmation's button, not the editor's row of the same name.
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete Snippet' AND identifier != 'snippet.delete'"))
            .firstMatch
        if confirm.waitForExistence(timeout: 5) { confirm.tap() }
        XCTAssertFalse(app.buttons["snippets.edit.\(Self.name)"].waitForExistence(timeout: 3), "the snippet is gone")
        picture("10-cleaned-up")
    }

    @MainActor
    private func element(_ id: String) -> XCUIElement {
        app.descendants(matching: .any)[id].firstMatch
    }

    @MainActor
    private func tap(_ id: String) {
        let element = element(id)
        XCTAssertTrue(element.waitForExistence(timeout: 5), "\(id) is shown")
        element.tap()
    }

    @MainActor
    private func picture(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
