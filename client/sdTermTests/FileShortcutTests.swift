//
//  @file        FileShortcutTests.swift
//  @description The file manager's own keys (FileShortcut, Docs/design/03-FILES.md §2.1): Tab to the pane beside;
//               Shift-Command and an arrow copies toward that side, with Option moves; Shift-Command-N makes a folder,
//               Option-Command-V moves what was copied (the Finder's); Norton Commander's F5 to F8 beside them; and no
//               other key or modifier is taken from a collection or a text field.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  Kennt, 2026-10-30: a review of the SFTP page asked for Norton Commander's keys; the Mac's own come first, as F5 to
//  F8 are the Mac's brightness and media keys without fn, and the iPad's Magic Keyboard has none.
//

import Testing
@testable import sdTerm

struct FileShortcutTests {
    @Test func tabGoesToThePaneBeside() {
        #expect(FileShortcut(key: .tab).edit == .switchSide)
        #expect(FileShortcut(key: .tab, shift: true).edit == .switchSide)
        #expect(FileShortcut(key: .tab, control: true).edit == nil, "Control-Tab is the desk's tabs'")
    }

    @Test func anArrowWithShiftCommandCopiesTowardItsSide() {
        #expect(FileShortcut(key: .right, command: true, shift: true).edit == .copyToOther(toward: .right))
        #expect(FileShortcut(key: .left, command: true, shift: true).edit == .copyToOther(toward: .left))
        #expect(FileShortcut(key: .right, command: true, shift: true, option: true).edit == .moveToOther(toward: .right))
        #expect(FileShortcut(key: .left, command: true, shift: true, option: true).edit == .moveToOther(toward: .left))
    }

    @Test func theFindersKeysMakeAFolderAndMoveWhatWasCopied() {
        #expect(FileShortcut(key: .n, command: true, shift: true).edit == .newFolder)
        #expect(FileShortcut(key: .v, command: true, option: true).edit == .pasteMoving)
    }

    @Test func nortonCommandersKeysAreThereToo() {
        #expect(FileShortcut(key: .f5).edit == .copyToOther(toward: nil))
        #expect(FileShortcut(key: .f6).edit == .moveToOther(toward: nil))
        #expect(FileShortcut(key: .f7).edit == .newFolder)
        #expect(FileShortcut(key: .f8).edit == .trash, "to the Trash, which can be undone")
    }

    @Test func otherKeysAreLeftAlone() {
        // An arrow alone moves the selection; Command and an arrow are the collection's or a text field's.
        #expect(FileShortcut(key: .right).edit == nil)
        #expect(FileShortcut(key: .left, shift: true).edit == nil)
        #expect(FileShortcut(key: .right, command: true).edit == nil)
        #expect(FileShortcut(key: .n).edit == nil, "a letter typed selects by name")
        #expect(FileShortcut(key: .n, command: true).edit == nil, "New Window")
        #expect(FileShortcut(key: .v, command: true).edit == nil, "Paste")
        #expect(FileShortcut(key: .f5, command: true).edit == nil)
    }

    @Test func menusShowTheMainKeys() {
        #expect(FileShortcut.shown(for: .copyToOther(toward: .left), toward: .left)
                == FileShortcut(key: .left, command: true, shift: true))
        #expect(FileShortcut.shown(for: .newFolder, toward: .right) == FileShortcut(key: .n, command: true, shift: true))
        #expect(FileShortcut.shown(for: .copy, toward: .right) == nil)
    }
}
