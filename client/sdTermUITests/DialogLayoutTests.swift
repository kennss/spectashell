//
//  @file        DialogLayoutTests.swift
//  @description Round 3's dialog (SDDialog) as the iPad shows it, in a sheet sized to it: its card holds all of it, the
//               icon and title with their top margin and the buttons with their bottom one. On a simulator only — it adds a
//               host to the book.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-24
//
//  Found on the M5 iPad (2026-10-24): the Add Key question's sheet was shorter than its content, which was cut at the
//  top (the host's tile) and the bottom (the buttons). A sheet sized to the dialog shown first kept that size when the
//  next question took its place, still going: Add Key after the shorter password question. Here the keep-shells
//  question, then the host key question of this Mac's own sshd (127.0.0.1), a dialog following another.
//

import XCTest

final class DialogLayoutTests: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
    }

    @MainActor
    func testADialogsCardHoldsAllOfIt() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("adds a host to the book: a simulator's only")
        #else
        let app = XCUIApplication()
        app.launch()
        let name = "dialog-test-\(Int.random(in: 1000...9999))"
        let newHost = app.buttons["New Host"].firstMatch
        XCTAssertTrue(newHost.waitForExistence(timeout: 10))
        newHost.tap()
        let fields = app.textFields
        XCTAssertTrue(fields.firstMatch.waitForExistence(timeout: 5))
        fields.element(boundBy: 0).tap()
        fields.element(boundBy: 0).typeText(name)
        fields.element(boundBy: 1).tap()
        fields.element(boundBy: 1).typeText("127.0.0.1")
        if fields.count > 2 {
            fields.element(boundBy: 2).tap()
            fields.element(boundBy: 2).typeText("test")
        }
        app.buttons["Save"].firstMatch.tap()
        let card = app.staticTexts[name].firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        card.tap()
        // The keep-shells question, then the host key question with its long fingerprint, as the Add Key question
        // has: this Mac's own sshd, which the simulator reaches at 127.0.0.1.
        XCTAssertTrue(app.otherElements["dialog.card"].firstMatch.waitForExistence(timeout: 10), "no dialog")
        sleep(1)
        picture(app, "keep")
        assertTheSheetFitsItsCard(app, "the keep-shells question")
        app.buttons["dialog.button.Plain Shells"].firstMatch.tap()
        let trust = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'dialog.button.Trust'")).firstMatch
        XCTAssertTrue(trust.waitForExistence(timeout: 15), "no host key question")
        sleep(1)
        picture(app, "hostkey")
        assertTheSheetFitsItsCard(app, "the host key question, after another")
        let tree = XCTAttachment(string: app.debugDescription)
        tree.name = "tree"
        tree.lifetime = .keepAlways
        add(tree)
        #endif
    }

    /// The sheet holding the dialog fits its card: not cut (shorter), nor left with the size of the dialog before it
    /// (taller). The sheet is the largest element of the card's width that holds it, short of the screen.
    @MainActor private func assertTheSheetFitsItsCard(_ app: XCUIApplication, _ which: String) {
        let card = app.otherElements["dialog.card"].firstMatch.frame
        let all = app.otherElements.allElementsBoundByIndex.map { $0.frame }
        let sheet = all.filter { abs($0.width - card.width) < 1 && $0.height < 2000 && $0.minX <= card.minX
            && $0.maxX >= card.maxX && $0.minY <= card.maxY && $0.maxY >= card.minY }
            .max { $0.height < $1.height } ?? .zero
        // The sheet adds an even margin of its own around the card (20 points on the iPad Pro 13-inch, iOS 27); a cut
        // card has less than none, a sheet left at another dialog's size much more (87 points, 2026-10-24).
        let top = card.minY - sheet.minY, bottom = sheet.maxY - card.maxY
        XCTAssertGreaterThanOrEqual(top, 0, "\(which) is cut at the top: sheet \(sheet), card \(card)")
        XCTAssertGreaterThanOrEqual(bottom, 0, "\(which) is cut at the bottom: sheet \(sheet), card \(card)")
        XCTAssertLessThanOrEqual(top + bottom, 24, "\(which) is in a sheet of another size: sheet \(sheet), card \(card)")
        XCTAssertEqual(top, bottom, accuracy: 1, "\(which) is off centre: sheet \(sheet), card \(card)")
    }

    @MainActor private func picture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
