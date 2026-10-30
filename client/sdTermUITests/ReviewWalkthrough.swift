//
//  @file        ReviewWalkthrough.swift
//  @description A look at the pages a review of 2026-10-25 changed, on a real iPad: Hosts (cards keeping their address
//               beside their kept shells, Running set in under Hosts, the sync line), Keys (one row per key of the
//               agent and ~/.ssh), Known Hosts (the book's names beside trusted keys) and History (one chip per host,
//               Failed apart), and SFTP's two panes, both this iPad, their tables keeping the names readable. It only
//               looks: nothing is changed.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  As the other walkthroughs, it runs only with TEST_RUNNER_SDTERM_WALKTHROUGH=1, on the device's own data. Pictures are
//  kept as attachments.
//

import XCTest

@MainActor
final class ReviewWalkthrough: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "ai.calidalab.sdterm")

    override func setUp() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SDTERM_WALKTHROUGH"] == "1",
                          "It acts on the device's own data; set TEST_RUNNER_SDTERM_WALKTHROUGH=1 to run it.")
        continueAfterFailure = false
    }

    func testTheReviewedPages() throws {
        XCUIDevice.shared.orientation = .landscapeLeft
        app.launch()
        for _ in 0..<5 {
            let cancel = app.buttons["Cancel"].firstMatch
            guard cancel.waitForExistence(timeout: 3) else { break }
            cancel.tap()
        }
        for (id, page, name) in [("sidebar.hosts", "Hosts", "1-hosts"), ("sidebar.keys", "Keys", "2-keys"),
                                 ("sidebar.knownHosts", "Known Hosts", "3-known-hosts"), ("sidebar.history", "History", "4-history")] {
            open(id, page: page)
            picture(name)
        }
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "label == 'calidalab'")).firstMatch.exists,
                       "History shows CalidaLab once")

        // Two panes, both this iPad (no host, so no login): each half's table keeps its names readable.
        open("sidebar.files", page: "SFTP")
        tapID("files.device")
        tapID("files.split")
        let second = app.buttons.matching(identifier: "files.device").firstMatch
        XCTAssertTrue(second.waitForExistence(timeout: 10), "the second pane starts with the place picker")
        second.tap()
        let closes = app.buttons.matching(identifier: "files.closePane")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "count == 2"),
                                                                      object: closes)], timeout: 10),
                       .completed, "two panes are shown, each with its own bar and its own close")
        // Each half's path has room for its place's name: it scrolled, cut, in a strip narrower than "This iPad".
        for place in app.buttons.matching(identifier: "files.places").allElementsBoundByIndex {
            let strip = app.scrollViews.containing(.button, identifier: "files.places")
                .allElementsBoundByIndex.first { $0.frame.intersects(place.frame) }
            XCTAssertGreaterThanOrEqual(strip?.frame.width ?? 0, place.frame.width.rounded(.down),
                                        "the path shows \(place.label) whole")
        }
        picture("5-two-panes")
        tapID("files.closePane")
    }

    /// Taps the sidebar's row `id` and waits for the tab strip to name `page`: a tap that did not land fails here, not
    /// later (a Face ID alert over the app once let every tap pass unseen, 2026-10-25).
    private func open(_ id: String, page: String) {
        tapID(id)
        let tab = app.descendants(matching: .any)["tab.page"].firstMatch
        let shown = NSPredicate(format: "label == %@", page)
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: shown, object: tab)], timeout: 10),
                       .completed, "\(page) is shown")
    }

    private func tapID(_ id: String) {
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
