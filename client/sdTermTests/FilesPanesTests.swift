//
//  @file        FilesPanesTests.swift
//  @description The SFTP page's two panes (FilesPage, Docs/design/03-FILES.md §2.1): each closes itself, the other
//               staying as the one pane on the left, the one closed forgetting its place; with one pane shown there is
//               nothing to close.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  Kennt, 2026-10-30: the page had no way to close the pane on the left; its one button closed the right whichever
//  pane it was pressed in.
//

import Testing
@testable import sdTerm

@MainActor
struct FilesPanesTests {
    @Test func theRightPaneClosesItself() {
        let panes = FilesPanes(session: TerminalSession())
        let (left, right) = (panes.left, panes.right)
        panes.split = true
        panes.focusedRight = true
        panes.close(.right)
        #expect(!panes.split && !panes.focusedRight)
        #expect(panes.left === left && panes.right === right)
    }

    @Test func theLeftPaneClosesItselfAndTheRightTakesItsPlace() {
        let panes = FilesPanes(session: TerminalSession())
        let (left, right) = (panes.left, panes.right)
        panes.split = true
        panes.close(.left)
        #expect(!panes.split)
        #expect(panes.left === right, "the pane kept is the one pane now")
        #expect(panes.right === left && left.destination == nil && left.path.isEmpty,
                "the pane closed opens at Choose a place again")
    }

    @Test func onePaneShownHasNothingToClose() {
        let panes = FilesPanes(session: TerminalSession())
        let left = panes.left
        panes.close(.left)
        #expect(panes.left === left && !panes.split)
    }
}
