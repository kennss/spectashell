//
//  @file        MainMenu.swift
//  @description The Mac's menu bar (Docs/design/04-APP.md §2): sdTerm, Shell, Edit, Snippets (SnippetsMenu), View,
//               Window and Help. The terminal's own commands — Find, prompts, a command's output, Paste from History —
//               come from TerminalKit's TerminalAction and go through the responder chain to the terminal view in use.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-23
//
//  The menu bar holds the keys, not the views (TerminalKit's TerminalActions.swift): a key equivalent is answered by
//  the menu first, so every shortcut lives here; the file manager's keys that would take a text field's own
//  (Shift-Command-Left and Right, Tab, F5 to F8) are its collections' (FileShortcut), shown in its items' menus.
//  Command-W closes the tab in use of its pane (the pane with its last), Option-Command-W the desk, Shift-Command-W
//  the window with all its desks (2026-10-29: desks hold panes, panes tabs). Edit's Undo, Redo, Cut, Copy, Paste
//  and Select All go to whatever holds the keyboard: a text field, a terminal, or the file manager's table, which
//  titles Undo after the change it undoes (FilesTableMac.swift).
//

import AppKit
import SwiftUI
import TerminalKit

@MainActor
enum MainMenu {
    static func build(snippets: NSMenu) -> NSMenu {
        let bar = NSMenu()
        bar.addItem(submenu(appMenu()))
        bar.addItem(submenu(shellMenu()))
        bar.addItem(submenu(editMenu()))
        bar.addItem(submenu(snippets))
        bar.addItem(submenu(viewMenu()))
        let window = windowMenu()
        bar.addItem(submenu(window))
        NSApp.windowsMenu = window
        // The system adds its search of the menus to the menu it is told is Help.
        let help = helpMenu()
        bar.addItem(submenu(help))
        NSApp.helpMenu = help
        return bar
    }

    private static func submenu(_ menu: NSMenu) -> NSMenuItem {
        let item = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    private static func item(_ title: String, _ action: Selector?, _ key: String = "",
                             _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.keyEquivalentModifierMask = modifiers
        return item
    }

    private static func appMenu() -> NSMenu {
        let menu = NSMenu(title: AppName.shown)
        menu.addItem(item("About \(AppName.shown)", #selector(NSApplication.orderFrontStandardAboutPanel(_:))))
        // The Mac app updates itself (Updater.swift); disabled in a Debug build, which has no updater.
        menu.addItem(Updater.menuItem())
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(AppDelegate.showSettings(_:)), ","))
        menu.addItem(.separator())
        let services = NSMenu(title: "Services")
        let servicesItem = submenu(services)
        menu.addItem(servicesItem)
        NSApp.servicesMenu = services
        menu.addItem(.separator())
        menu.addItem(item("Hide \(AppName.shown)", #selector(NSApplication.hide(_:)), "h"))
        menu.addItem(item("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]))
        menu.addItem(item("Show All", #selector(NSApplication.unhideAllApplications(_:))))
        menu.addItem(.separator())
        menu.addItem(item("Quit \(AppName.shown)", #selector(NSApplication.terminate(_:)), "q"))
        return menu
    }

    private static func shellMenu() -> NSMenu {
        let menu = NSMenu(title: "Shell")
        menu.addItem(item("New Window", #selector(AppDelegate.newWindow(_:)), "n"))
        // A desk (Kennt, 2026-10-29: CDE's desks) is what the window's strip holds; a tab, what a pane holds.
        menu.addItem(item("New Tab", #selector(MacWindowController.newTabInPane(_:)), "t"))
        menu.addItem(item("New Desk", #selector(NSResponder.newWindowForTab(_:)), "t", [.command, .shift]))
        menu.addItem(item("New Connection…", #selector(AppDelegate.newConnection(_:)), "k", [.command, .shift]))
        menu.addItem(item("Split Left and Right", #selector(MacWindowController.splitLeftAndRight(_:)), "d"))
        menu.addItem(item("Split Top and Bottom", #selector(MacWindowController.splitTopAndBottom(_:)), "d",
                          [.command, .shift]))
        // Ghostty's key for it (equalize_splits).
        menu.addItem(item("Equalize Splits", #selector(MacWindowController.equalizeSplits(_:)), "=",
                          [.command, .control]))
        // iTerm2's key for its Maximize Pane; titled Show All Panes while one is zoomed (MacWindowController).
        menu.addItem(item("Zoom Pane", #selector(MacWindowController.toggleZoomPane(_:)), "\r", [.command, .shift]))
        // The address of the page in use, else a page of the web beside the pane in use (05-WINDOWS.md §2).
        menu.addItem(item("Open Location…", #selector(MacWindowController.openLocation(_:)), "l"))
        menu.addItem(item("Rename Desk…", #selector(MacWindowController.renameTab(_:)), "r", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Close Tab", #selector(MacWindowController.closePaneInUse(_:)), "w"))
        menu.addItem(item("Close Desk", #selector(MacWindowController.closeTabInFront(_:)), "w", [.command, .option]))
        // Close leaves a shell another device started to its keeper; this ends it (05-WINDOWS.md §1).
        menu.addItem(item("End Shell", #selector(MacWindowController.endShellInUse(_:)), ""))
        menu.addItem(item("Close Window", #selector(MacWindowController.closeWindowGroup(_:)), "w",
                          [.command, .shift]))
        return menu
    }

    private static func editMenu() -> NSMenu {
        let menu = NSMenu(title: "Edit")
        // Undo and Redo, titled by whatever holds the keyboard (a text field's, the file manager's "Undo Move").
        menu.addItem(item("Undo", Selector(("undo:")), "z"))
        menu.addItem(item("Redo", Selector(("redo:")), "z", [.command, .shift]))
        menu.addItem(.separator())
        menu.addItem(item("Cut", #selector(NSText.cut(_:)), "x"))
        menu.addItem(item("Copy", #selector(NSText.copy(_:)), "c"))
        menu.addItem(item("Paste", #selector(NSText.paste(_:)), "v"))
        // The file manager's, as the Finder's (03-FILES.md §2.1): the items copied, moved here rather than copied.
        menu.addItem(item("Move Item Here", #selector(FilesTableView.pasteMoving(_:)), "v", [.command, .option]))
        menu.addItem(terminalItem(.pasteHistory))
        menu.addItem(item("Select All", #selector(NSText.selectAll(_:)), "a"))
        menu.addItem(item("New Folder", #selector(FilesTableView.newFolder(_:)), "n", [.command, .shift]))
        menu.addItem(.separator())
        for action in [TerminalAction.find, .findNext, .findPrevious] {
            menu.addItem(terminalItem(action))
        }
        menu.addItem(.separator())
        for action in [TerminalAction.previousPrompt, .nextPrompt, .selectOutput, .copyOutput] {
            menu.addItem(terminalItem(action))
        }
        menu.addItem(.separator())
        menu.addItem(terminalItem(.clearToStart))
        return menu
    }

    private static func viewMenu() -> NSMenu {
        let menu = NSMenu(title: "View")
        menu.addItem(item("Bigger Text", #selector(AppDelegate.makeTextBigger(_:)), "+"))
        // Command-= too, hidden, as Safari takes it: "+" is Shift-= on most keyboards, and a menu matches the character
        // typed, so Command-= alone made nothing bigger (2026-10-29).
        let equals = item("Bigger Text", #selector(AppDelegate.makeTextBigger(_:)), "=")
        equals.isHidden = true
        equals.allowsKeyEquivalentWhenHidden = true
        menu.addItem(equals)
        menu.addItem(item("Smaller Text", #selector(AppDelegate.makeTextSmaller(_:)), "-"))
        menu.addItem(item("Actual Size", #selector(AppDelegate.makeTextActualSize(_:)), "0"))
        menu.addItem(.separator())
        menu.addItem(item("Show Status Line", #selector(AppDelegate.toggleStatusLine(_:))))
        // The terminal's right-hand panel: the split view's inspector (MacChrome).
        menu.addItem(item("Show Side Panel", #selector(NSSplitViewController.toggleInspector(_:)), "i", [.command, .option]))
        menu.addItem(item("Go to Next Waiting", #selector(AppDelegate.goToNextWaiting(_:)), "u", [.command, .shift]))
        return menu
    }

    private static func windowMenu() -> NSMenu {
        let menu = NSMenu(title: "Window")
        menu.addItem(item("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"))
        menu.addItem(item("Zoom", #selector(NSWindow.performZoom(_:))))
        menu.addItem(.separator())
        // The window's own desks (MacWindowController), not the system's tabs; then the pane in use's tabs.
        menu.addItem(item("Select Previous Desk", #selector(MacWindowController.showPreviousTab(_:)), "[", [.command, .shift]))
        menu.addItem(item("Select Next Desk", #selector(MacWindowController.showNextTab(_:)), "]", [.command, .shift]))
        // Command-1 … 9: a desk by its number, counted along the strip, as cmux's workspaces; kept out of sight.
        for number in 1...9 {
            let desk = item("Desk \(number)", #selector(MacWindowController.selectDesk(_:)), String(number))
            desk.tag = number - 1
            desk.isHidden = true
            desk.allowsKeyEquivalentWhenHidden = true
            menu.addItem(desk)
        }
        menu.addItem(item("Select Previous Tab", #selector(MacWindowController.showPreviousPaneTab(_:)), "\t",
                          [.control, .shift]))
        menu.addItem(item("Select Next Tab", #selector(MacWindowController.showNextPaneTab(_:)), "\t", .control))
        menu.addItem(.separator())
        menu.addItem(item("Bring All to Front", #selector(NSApplication.arrangeInFront(_:))))
        return menu
    }

    private static func helpMenu() -> NSMenu {
        let menu = NSMenu(title: "Help")
        menu.addItem(item("\(AppName.shown) Help", #selector(AppDelegate.showHelp(_:)), "?"))
        return menu
    }

    /// A menu item for one of the terminal's commands, with sdterm's shortcut.
    private static func terminalItem(_ action: TerminalAction) -> NSMenuItem {
        guard let shortcut = action.shortcut else { return item(action.title, action.selector) }
        return item(action.title, action.selector, String(shortcut.key.character), modifierFlags(shortcut.modifiers))
    }

    private static func modifierFlags(_ modifiers: EventModifiers) -> NSEvent.ModifierFlags {
        var flags: NSEvent.ModifierFlags = []
        if modifiers.contains(.command) { flags.insert(.command) }
        if modifiers.contains(.shift) { flags.insert(.shift) }
        if modifiers.contains(.option) { flags.insert(.option) }
        if modifiers.contains(.control) { flags.insert(.control) }
        return flags
    }
}
