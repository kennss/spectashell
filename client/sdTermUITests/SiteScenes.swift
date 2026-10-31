//
//  @file        SiteScenes.swift
//  @description The website's recordings (scripts/site-media/README.md): each scene's test gets the app ready in a
//               simulator against the demo host, core/cmd/sitehost as "sam@studio", then ends, and
//               scripts/site-media/shoot.sh records the take. setUpTheDemo adds the demo host once.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-01
//  @lastUpdated 2026-11-01
//
//  Runs only when shoot.sh asks: TEST_RUNNER_SDTERM_SCENE_DIR names the scene's folder, never on a device of anyone's
//  own. A scene's test only gets it ready and ends: simctl's recorder gets no frames while a UI test holds the
//  simulator (2026-11-01), so the take is recorded after it, by the script. The test activates the app the script
//  launched rather than launching it, so the app outlives the test. `hierarchy-<step>.txt` and `screen-<step>.png` in
//  the folder, the screen at each step, are for whoever changes a scene. The terminal shows no text to accessibility,
//  so a scene waits on the app's own marks (the pane's size label, a dialog's buttons), never on what a shell printed.
//

import XCTest

@MainActor
final class SiteScenes: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")
    private let env = ProcessInfo.processInfo.environment
    private var folder: URL!

    /// The demo host as the scenes name it, and where sitehost listens (studio.sh).
    private static let host = (label: "studio", address: "127.0.0.1", port: "2222", user: "sam")

    override func setUp() async throws {
        let dir = env["SDTERM_SCENE_DIR"] ?? ""
        try XCTSkipIf(dir.isEmpty, "A recording of shoot.sh's: TEST_RUNNER_SDTERM_SCENE_DIR names its folder.")
        folder = URL(fileURLWithPath: dir)
        continueAfterFailure = false
    }

    // MARK: - Set-up

    /// The demo host in the host book, its key trusted, its keeper installed: what every scene starts from.
    func testSetUpTheDemo() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        dump("1-launched")
        tap("sidebar.hosts")
        let newHost = app.buttons["New Host"].firstMatch
        XCTAssertTrue(newHost.waitForExistence(timeout: 10), "Hosts offers New Host")
        newHost.tap()
        dump("2-editor")
        type(Self.host.label, into: "Label (the address names it when empty)")
        type(Self.host.address, into: "IP or host name")
        type(Self.host.port, into: "22")
        type(Self.host.user, into: "Username")
        dump("3-filled")
        let connect = app.buttons["Connect"].firstMatch
        XCTAssertTrue(connect.waitForExistence(timeout: 5), "the editor connects")
        connect.tap()
        // The keep-shells question and the host key's, in whichever order they come; then the shell.
        for step in 4...12 {
            if shellIsReady(timeout: 3) { break }
            dump("\(step)-question")
            let keep = app.buttons["dialog.button.Keep Shells Running"]
            let trust = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'dialog.button.Trust'")).firstMatch
            if keep.exists { keep.tap() } else if trust.exists { trust.tap() }
        }
        XCTAssertTrue(shellIsReady(timeout: 60), "the demo host's shell opened, its keeper installed")
        dump("13-shell")
    }

    // MARK: - Scenes

    /// Sessions, ready: a training run printing its loss on the demo host. The take (shoot.sh) drops the network for
    /// eight seconds, and the pane comes back with the run still going — its keeper held it.
    func testSceneSessions() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.activate() // the app shoot.sh launched, which outlives the test
        let terminal = openShell()
        terminal.typeText("cd ~/vit-train && clear && python3 train.py\n")
        hideKeyboard()
        pause(3)
        dump("ready")
    }

    // MARK: - Helpers

    /// A shell on the demo host: the tab the app restored; else the shell its keeper kept, from Running; else a new one
    /// from the host's card in Hosts.
    @discardableResult
    private func openShell() -> XCUIElement {
        dump("open-1-launched")
        if !shellIsReady(timeout: 10) {
            tap("sidebar.hosts")
            let group = element("running.group.\(Self.host.label)")
            if group.waitForExistence(timeout: 5) {
                if (group.value as? String) == "closed" { group.tap() }
                pause(1)
                dump("open-2-group")
                let kept = app.descendants(matching: .any).matching(NSPredicate(
                    format: "identifier BEGINSWITH 'running.' AND NOT (identifier BEGINSWITH 'running.group.') "
                        + "AND identifier != 'running.desk' AND identifier != 'running.removeEnded'")).firstMatch
                XCTAssertTrue(kept.waitForExistence(timeout: 5), "Running lists the kept shell")
                dump("open-2-running")
                kept.tap()
            } else {
                let card = app.staticTexts.matching(NSPredicate(format: "label == %@", Self.host.label)).element(boundBy: 0)
                XCTAssertTrue(card.waitForExistence(timeout: 10), "Hosts lists the demo host")
                card.tap()
            }
        }
        XCTAssertTrue(shellIsReady(timeout: 60), "the demo host's shell opened")
        dump("open-3-shell")
        let terminal = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Terminal'")).firstMatch
        terminal.tap()
        return terminal
    }

    /// The on-screen keyboard away, as on an iPad with a keyboard of its own.
    private func hideKeyboard() {
        let hide = app.keyboards.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hide keyboard' OR label CONTAINS[c] 'dismiss'")).firstMatch
        // On a landscape iPad it may be listed while off the screen (its frame below the window, 2026-11-01).
        if hide.waitForExistence(timeout: 3) && hide.isHittable { hide.tap() }
        dump("keyboard-hidden")
    }



    /// Whether a terminal pane shows a running shell: the pane, and its size label.
    private func shellIsReady(timeout: TimeInterval) -> Bool {
        let terminal = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Terminal'")).firstMatch
        let size = app.staticTexts.matching(NSPredicate(format: "label MATCHES '[0-9]+ × [0-9]+'")).firstMatch
        return terminal.waitForExistence(timeout: timeout) && size.waitForExistence(timeout: timeout)
    }

    private func element(_ id: String) -> XCUIElement { app.descendants(matching: .any)[id].firstMatch }

    private func tap(_ id: String) {
        let element = element(id)
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(id) is shown")
        element.tap()
    }

    /// Types into the text field whose placeholder is `placeholder`.
    private func type(_ text: String, into placeholder: String) {
        let field = app.textFields.matching(NSPredicate(format: "placeholderValue == %@", placeholder)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "a field for \(placeholder)")
        field.tap()
        field.typeText(text)
    }

    private func pause(_ seconds: TimeInterval) { _ = app.staticTexts["never.there"].waitForExistence(timeout: seconds) }

    /// The screen's elements and picture at a step, for whoever changes a scene.
    private func dump(_ step: String) {
        try? app.debugDescription.write(to: folder.appendingPathComponent("hierarchy-\(step).txt"), atomically: true,
                                        encoding: .utf8)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("screen-\(step).png"))
    }


}
