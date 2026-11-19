//
//  @file        SiteScenes.swift
//  @description The website's recordings (scripts/site-media/README.md): each scene's test gets the app ready in a
//               simulator against the demo host, core/cmd/sitehost as "sam@studio", then ends, and
//               scripts/site-media/shoot.sh records the take. setUpTheDemo adds the demo host once.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-01
//  @lastUpdated 2026-11-20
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
    private var phone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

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
        XCUIDevice.shared.orientation = phone ? .portrait : .landscapeLeft
        app.launch()
        dump("1-launched")
        if !phone { tap("sidebar.hosts") } // the phone opens on Hosts
        // Run again, it finds the host it added and connects to it.
        let existing = app.staticTexts.matching(NSPredicate(format: "label == %@", Self.host.label)).firstMatch
        if existing.waitForExistence(timeout: 3) {
            existing.tap()
        } else {
            addTheHost()
        }
        // The keep-shells question and the host key's, in whichever order they come; then the shell.
        for step in 4...12 {
            if shellIsReady(timeout: 3) { break }
            dump("\(step)-question")
            let keep = app.buttons["dialog.button.Keep Shells Running"]
            let trust = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'dialog.button.Trust'")).firstMatch
            // On the phone the terminal's keyboard and key row cover the question's buttons (found 2026-11-01, told to
            // Kennt): the keyboard is put away first.
            if (keep.exists || trust.exists) && phone && app.keyboards.firstMatch.exists {
                element("keyrow.keyboard").tap()
                pause(1)
            }
            if keep.exists { keep.tap() } else if trust.exists { trust.tap() }
        }
        XCTAssertTrue(shellIsReady(timeout: 60), "the demo host's shell opened, its keeper installed")
        dump("13-shell")
    }

    // MARK: - Scenes

    /// Sessions, ready: a training run printing its loss on the demo host. The take (shoot.sh) drops the network for
    /// five seconds, and the pane comes back with the run still going — its keeper held it.
    func testSceneSessions() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.activate() // the app shoot.sh launched, which outlives the test
        let terminal = openShell()
        terminal.typeText("cd ~/vit-train && clear && python3 train.py\n")
        hideKeyboard()
        pause(3)
        dump("ready")
    }

    /// Files (the iPad): SFTP's two panes — this iPad's files and the demo host's — and a file dragged from one to the
    /// other. Its own frames (`frame`) around the drag; shoot.sh's screenshots during it, which the test cannot take.
    func testSceneFiles() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.activate()
        tap("sidebar.files")
        pause(1)
        let studio = element("files.host.\(Self.host.label)")
        if studio.waitForExistence(timeout: 5) { studio.tap() }
        pause(3)
        dump("files-1-host")
        tap("files.split")
        pause(2)
        // The second pane: this iPad's own files.
        tap("files.device")
        pause(3)
        dump("files-2-split")
        let file = element("files.row.notes.md")
        XCTAssertTrue(file.waitForExistence(timeout: 10), "this iPad's pane lists notes.md")
        let target = element("files.pane.left").coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72))
        startFrames()
        frames(for: 1.4)
        file.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: target, withVelocity: .slow, thenHoldForDuration: 0.6)
        frames(for: 2.6)
        dump("files-3-dropped")
    }

    /// Scrollback, restored (the iPad): the run's log in a kept shell; the app left for the Home Screen and back, the
    /// screen as it was; then scrolled back through what it printed. Its own frames (`frame`), as the scene moves.
    func testSceneScrollback() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.activate()
        let terminal = openShell()
        terminal.typeText("cd ~/vit-train && clear && python3 train.py --log\n")
        hideKeyboard()
        pause(6)
        startFrames()
        frames(for: 1.2)
        XCUIDevice.shared.press(.home)
        frames(for: 1.2)
        app.activate()
        frames(for: 2.4)
        for _ in 0..<5 {
            terminal.swipeDown(velocity: .slow)
            frames(for: 0.4)
        }
        frames(for: 1.4)
    }

    /// One switch per device (the iPhone): Settings, scrolled down to Notify This Device, then the switch turned on. A
    /// UI test's simulator gives a recorder no frames, so the scene is its own screenshots (`frame`), and where the
    /// switch is (`switch.rect`, fractions of the screen) for shoot.sh to close in on it before it turns: once on, the
    /// simulator's line below it says it waits for Apple (it gets no push token), which the take keeps out of view.
    func testSceneNotifySwitch() throws {
        XCUIDevice.shared.orientation = .portrait
        app.activate()
        app.tabBars.buttons["Settings"].tap()
        let toggle = app.switches["Notify This Device"].firstMatch
        for _ in 0..<12 where !toggle.exists || !toggle.isHittable { app.swipeUp() }
        // Off first, out of the take, with the section in the screen's upper half.
        if (toggle.value as? String) == "1" {
            toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            pause(2)
        }
        for _ in 0..<6 where toggle.frame.minY > app.frame.height * 0.5 { app.swipeUp(velocity: .slow) }
        pause(1)
        // The take: Settings at its Notifications; then (`zoom.at`, milliseconds) closed in on the switch's row; then on.
        startFrames()
        frames(for: 1.4)
        let screen = app.frame, row = toggle.frame
        try "\(row.minX / screen.width),\(row.minY / screen.height),\(row.width / screen.width),\(row.height / screen.height)"
            .write(to: folder.appendingPathComponent("switch.rect"), atomically: true, encoding: .utf8)
        try String(Int(Date.now.timeIntervalSince(framesStarted) * 1000))
            .write(to: folder.appendingPathComponent("zoom.at"), atomically: true, encoding: .utf8)
        frames(for: 1.8)
        try String(Int(Date.now.timeIntervalSince(framesStarted) * 1000))
            .write(to: folder.appendingPathComponent("tap.at"), atomically: true, encoding: .utf8)
        toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        frames(for: 1.8)
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.exists { allow.tap() }
    }

    /// A trigger (the iPad, seed.py's "Loss is NaN"): the run's log in the left pane and its dashboard in the right,
    /// the one in front. On the take's cue the log prints "loss: nan": the trigger lights the line and, the log's pane
    /// not being looked at, marks it and notifies (Docs/help/terminal.md, Triggers).
    func testSceneTriggerNaN() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.activate()
        let log = openShell()
        // The run says it started through the terminal (OSC 9) once the other pane is in front: the app's first
        // notification, which asks for iOS's permission now rather than during the take.
        log.typeText("cd ~/vit-train && clear && sleep 6 && printf '\\033]9;Run 14 started\\a' && python3 train.py --log\n")
        pause(2)
        tap("rectangle.split.2x1")
        let terminals = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Terminal'"))
        let split = NSPredicate(format: "count >= 2")
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: split, evaluatedWith: terminals)], timeout: 60), .completed,
                       "the pane split in two, a shell in each")
        pause(4)
        dump("split")
        let dashboard = terminals.element(boundBy: 1)
        dashboard.tap()
        dashboard.typeText("cd ~/vit-train && clear && python3 train.py\n")
        hideKeyboard()
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 10) { allow.tap() }
        pause(3)
        // "Run 14 started" marked the log's pane; looking at it clears the mark, then back to the dashboard.
        terminals.element(boundBy: 0).tap()
        pause(1)
        dashboard.tap()
        hideKeyboard()
        pause(2)
        dump("ready")
    }

    /// The SSH Client page's stills (the iPad, seed.py's demo data): a few commands run in the demo host's shell, so
    /// History has them, then each page as it shows — Hosts, SFTP, Port Forwarding, Snippets, Keys, History — saved as
    /// `still-<page>.png` in the scene's folder.
    func testStills() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.activate()
        let terminal = openShell()
        for command in ["cd ~/aurora", "git status --short", "git log --oneline -3", "python3 --version",
                        "ls -la", "cd ~/ledger-api && ls src tests"] {
            terminal.typeText(command + "\n")
            pause(1.2)
        }
        hideKeyboard()
        for (page, label) in [("hosts", "Hosts"), ("sftp", "SFTP"), ("forwarding", "Port Forwarding"),
                              ("snippets", "Snippets"), ("keys", "Keys"), ("history", "History")] {
            app.staticTexts.matching(NSPredicate(format: "label == %@", label)).firstMatch.tap()
            pause(2)
            // SFTP asks for a place first: the demo host's home.
            if page == "sftp" {
                let studio = element("files.host.\(Self.host.label)")
                if studio.waitForExistence(timeout: 5) { studio.tap() }
                pause(4)
            }
            dump("page-\(page)")
            try XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("still-\(page).png"))
        }
    }

    /// Pages the agent drives (the iPad): aurora's dev server started in a shell whose tour, on the take's cue, opens
    /// the page beside it and drives it through the keeper's page command, as an agent does (Docs/help/files.md).
    func testScenePageTour() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.activate()
        let terminal = openShell()
        terminal.typeText("cd ~/aurora && clear && ./tour.sh\n")
        hideKeyboard()
        pause(3)
        dump("serving")
    }

    /// No window, the iPad's part (shoot.sh pair NoWindow): a deploy started in a kept shell; shoot.sh then quits the
    /// app, so no window anywhere has the shell when the deploy asks.
    func testSceneDeployStarts() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.activate()
        let terminal = openShell()
        terminal.typeText("cd ~/ledger-api && clear && ./deploy.sh\n")
        hideKeyboard()
        pause(4)
        dump("deploying")
    }

    /// The Overview's desk, the iPhone's part (shoot.sh desk): a deploy in a kept shell on the demo host, which asks
    /// before production on the cue the script gives after the test, its pane turning amber; then the screen is taken.
    func testSceneDeployAsks() throws {
        XCUIDevice.shared.orientation = .portrait
        app.activate()
        let terminal = openShell()
        terminal.typeText("cd ~/ledger-api && clear && ./deploy.sh\n")
        hideKeyboard()
        pause(4)
        dump("deploying")
    }

    /// No window, the iPhone's part: Hosts, its Running group open on the demo host's kept shell, where the deploy's
    /// question turns it amber.
    func testSceneRunningList() throws {
        XCUIDevice.shared.orientation = .portrait
        app.activate()
        XCTAssertNotNil(keptShell(), "the deploy's shell is kept on the demo host")
        pause(2)
        dump("running")
    }

    /// Same shell, the iPhone's part (shoot.sh pair SameShell): it opens the shell the iPad is running, which moves
    /// it here; the iPad's pane then says another device took it.
    func testSceneTakeOver() throws {
        XCUIDevice.shared.orientation = .portrait
        app.activate()
        let kept = try XCTUnwrap(keptShell(), "the iPad's shell is kept on the demo host")
        kept.tap()
        XCTAssertTrue(shellIsReady(timeout: 60), "the shell opened here")
        pause(1)
        // The terminal's keyboard away (the key row's button), so the phone shows the shell.
        if app.keyboards.firstMatch.exists { element("keyrow.keyboard").tap() }
        pause(1)
        dump("taken")
    }

    /// Watch, the iPhone's part (shoot.sh pair Watch): it follows the shell the iPad is running without taking it,
    /// from the Running card's menu.
    func testSceneWatchIt() throws {
        XCUIDevice.shared.orientation = .portrait
        app.activate()
        let kept = try XCTUnwrap(keptShell(), "the iPad's shell is kept on the demo host")
        kept.press(forDuration: 1.2)
        dump("menu")
        let watch = app.buttons.matching(NSPredicate(format: "label == 'Watch'")).firstMatch
        XCTAssertTrue(watch.waitForExistence(timeout: 5), "the card's menu offers Watch")
        watch.tap()
        let watching = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Watching'")).firstMatch
        XCTAssertTrue(watching.waitForExistence(timeout: 60), "this device watches the shell")
        pause(2)
        dump("watching")
    }

    /// Notifications, ready (the iPhone): this device notified, a command on the demo host that says "All 128 tests
    /// passed" through its terminal in 20 seconds (OSC 777), and the app left for the Home Screen. The take (shoot.sh)
    /// records the notification arriving through SpectaShell's relay, sealed on the host, with no app open.
    func testSceneNotifications() throws {
        XCUIDevice.shared.orientation = .portrait
        app.activate() // the app shoot.sh launched, which outlives the test
        notifyThisDevice()
        let terminal = openShell()
        terminal.typeText("cd ~/ledger-api && clear && sleep 20 && printf '\\033]777;notify;ledger-api;All 128 tests passed\\a'\n")
        // When the notification is due, for the script to cut the take to it.
        try? String(Date.now.addingTimeInterval(20).timeIntervalSince1970)
            .write(to: folder.appendingPathComponent("due"), atomically: true, encoding: .utf8)
        dump("typed")
        XCUIDevice.shared.press(.home)
    }

    // MARK: - Helpers

    /// Settings' Notify This Device on, the system's question allowed.
    private func notifyThisDevice() {
        app.tabBars.buttons["Settings"].tap()
        pause(1)
        dump("settings")
        // The phone's Settings is one long form, its Notifications section in it, below the fold.
        let toggle = app.switches["Notify This Device"].firstMatch
        for _ in 0..<12 where !toggle.exists || !toggle.isHittable { app.swipeUp() }
        XCTAssertTrue(toggle.waitForExistence(timeout: 5), "Settings has Notify This Device")
        // The switch itself, at the row's end: a form's toggle is not turned by a tap on its label.
        if (toggle.value as? String) != "1" { toggle.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap() }
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        pause(5)
        dump("notify-on")
        XCTAssertEqual(toggle.value as? String, "1", "Notify This Device is on")
        app.tabBars.buttons["Hosts"].tap()
    }

    /// The demo host added in New Host's editor, and connected to.
    private func addTheHost() {
        let newHost = app.buttons["New Host"].firstMatch
        XCTAssertTrue(newHost.waitForExistence(timeout: 10), "Hosts offers New Host")
        newHost.tap()
        dump("2-editor")
        type(Self.host.label, into: "Label (the address names it when empty)")
        type(Self.host.address, into: "IP or host name")
        type(Self.host.port, into: "22")
        type(Self.host.user, into: "Username")
        dump("3-filled")
        if phone {
            // The phone's editor is a sheet: the keeper chosen in it, saved, then the host's row connects.
            app.buttons["Keep Running"].firstMatch.tap()
            app.navigationBars["New Host"].buttons["Save"].tap()
            let row = app.staticTexts.matching(NSPredicate(format: "label == %@", Self.host.label)).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "Hosts lists the demo host")
            row.tap()
        } else {
            let connect = app.buttons["Connect"].firstMatch
            XCTAssertTrue(connect.waitForExistence(timeout: 5), "the editor connects")
            connect.tap()
        }
    }


    /// A shell on the demo host: the tab the app restored; else the shell its keeper kept, from Running; else a new one
    /// from the host's card in Hosts.
    @discardableResult
    private func openShell() -> XCUIElement {
        dump("open-1-launched")
        if !shellIsReady(timeout: 10) {
            if let kept = keptShell() {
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

    /// The demo host's shell its keeper kept, in Hosts' Running group; nil when it has none.
    private func keptShell() -> XCUIElement? {
        if phone { app.tabBars.buttons["Hosts"].tap() } else { tap("sidebar.hosts") }
        let group = element("running.group.\(Self.host.label)")
        guard group.waitForExistence(timeout: 5) else { return nil }
        if (group.value as? String) == "closed" { group.tap() }
        pause(1)
        dump("open-2-group")
        let kept = app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier BEGINSWITH 'running.' AND NOT (identifier BEGINSWITH 'running.group.') "
                + "AND identifier != 'running.desk' AND identifier != 'running.removeEnded'")).firstMatch
        XCTAssertTrue(kept.waitForExistence(timeout: 5), "Running lists the kept shell")
        dump("open-2-running")
        return kept
    }

    /// The on-screen keyboard away, as on an iPad with a keyboard of its own.
    private func hideKeyboard() {
        let hide = app.keyboards.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'hide keyboard' OR label CONTAINS[c] 'dismiss'")).firstMatch
        // On a landscape iPad it may be listed while off the screen (its frame below the window, 2026-11-01).
        if hide.waitForExistence(timeout: 3) && hide.isHittable {
            hide.tap()
        } else if app.keyboards.firstMatch.exists, element("keyrow.keyboard").isHittable {
            // The iPhone's keyboard has no key of its own to put it away (2026-11-20): the key row's.
            element("keyrow.keyboard").tap()
        }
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

    /// A scene's own frames, for what a recorder cannot take while the test holds the simulator: screenshots named by
    /// the milliseconds since `startFrames()`, which shoot.sh makes a video of at their own times.
    private var framesStarted = Date.now

    private func startFrames() {
        framesStarted = .now
        // When, for screenshots taken beside the test (shoot.sh) while it cannot take its own.
        try? String(Int(framesStarted.timeIntervalSince1970 * 1000))
            .write(to: folder.appendingPathComponent("frames.start"), atomically: true, encoding: .utf8)
        try? FileManager.default.createDirectory(at: folder.appendingPathComponent("frames"),
                                                 withIntermediateDirectories: true)
    }

    /// Screenshots, as fast as they come, for `seconds`.
    private func frames(for seconds: TimeInterval) {
        let until = Date.now.addingTimeInterval(seconds)
        repeat {
            let ms = Int(Date.now.timeIntervalSince(framesStarted) * 1000)
            try? XCUIScreen.main.screenshot().pngRepresentation
                .write(to: folder.appendingPathComponent(String(format: "frames/%07d.png", ms)))
        } while Date.now < until
    }

    /// The screen's elements and picture at a step, for whoever changes a scene.
    private func dump(_ step: String) { dumpOf(app, step) }

    private func dumpOf(_ application: XCUIApplication, _ step: String) {
        try? application.debugDescription.write(to: folder.appendingPathComponent("hierarchy-\(step).txt"),
                                                atomically: true, encoding: .utf8)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: folder.appendingPathComponent("screen-\(step).png"))
    }


}
