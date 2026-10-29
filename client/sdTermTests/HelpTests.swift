//
//  @file        HelpTests.swift
//  @description The Help page (Docs/design/04-APP.md §7): the help the app carries is Docs/help, opening on its start
//               page; Back and Forward keep the heading as well as the document, a link goes to a heading, another
//               document, the system's browser, or is said not to be in the help; and the keys the help writes are the
//               menu bar's — Keyboard shortcuts lists every item that has one, each as the menu has it, and wherever a
//               document names a menu item with its keys, they are its keys.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  The menu bar is built here as the app builds it (MainMenu.build): the test host builds none, and the items the
//  system adds to a real menu bar (Enter Full Screen, Fill, Start Dictation) are not the app's to list.
//

import AppKit
import HelpBook
import Testing
@testable import sdTerm

@MainActor
struct HelpTests {
    private func library() throws -> HelpLibrary { try #require(BundledHelp.library) }

    @Test func theHelpCarriedIsDocsHelpOpeningOnItsStartPage() throws {
        let library = try library()
        #expect(library.groups.map(\.name) == ["Using SpectaShell", "Guides", "Reference"])
        #expect(HelpNavigation().current(in: library) == HelpPlace(file: "spectashell.md", anchor: nil))
    }

    @Test func backAndForwardKeepTheHeadingAndALinkGoesWhereItLeads() throws {
        let library = try library()
        let help = HelpNavigation()
        let start = try #require(help.current(in: library))
        #expect(help.follow("hosts.md#adding-a-host", in: library) == nil)
        #expect(help.place == HelpPlace(file: "hosts.md", anchor: "adding-a-host"))
        #expect(help.follow("#connecting", in: library) == nil)
        #expect(help.place == HelpPlace(file: "hosts.md", anchor: "connecting"))

        let serial = help.serial
        help.goBack(in: library)
        #expect(help.place == HelpPlace(file: "hosts.md", anchor: "adding-a-host") && help.serial == serial + 1)
        help.goBack(in: library)
        #expect(help.place == start && help.back.isEmpty)
        help.goForward(in: library)
        #expect(help.place == HelpPlace(file: "hosts.md", anchor: "adding-a-host"))
        // A new place drops what Forward held.
        help.show(HelpPlace(file: "teams.md", anchor: nil), in: library)
        #expect(help.forward.isEmpty)

        #expect(help.follow("https://calidalab.ai", in: library) == URL(string: "https://calidalab.ai"))
        #expect(help.place == HelpPlace(file: "teams.md", anchor: nil))
        #expect(help.follow("../DESIGN.md#6-the-app", in: library) == nil)
        #expect(help.missing == "../DESIGN.md" && help.place == HelpPlace(file: "teams.md", anchor: nil))
    }

    // MARK: Keys

    /// The menu bar's items that have a key: its menu, its title and its keys in words.
    private func menuShortcuts() -> [(menu: String, title: String, keys: String)] {
        let bar = MainMenu.build(snippets: NSMenu(title: "Snippets"))
        NSApp.windowsMenu = nil
        NSApp.helpMenu = nil
        return bar.items.compactMap(\.submenu).flatMap { menu in
            // A hidden item is another key for one shown (Bigger Text's Command-=), not an entry of its own.
            menu.items.filter { !$0.isSeparatorItem && !$0.isHidden && !$0.keyEquivalent.isEmpty }.map {
                (menu.title, $0.title, Self.words($0.keyEquivalent, $0.keyEquivalentModifierMask))
            }
        }
    }

    /// Keys as the help writes them: the modifiers in the system's order, then the key ("Shift-Command-D",
    /// "Control-Command-=", "Shift-Command-Up Arrow", "Command-−"). A capital letter is Shift with it, as AppKit reads
    /// it.
    static func words(_ key: String, _ modifiers: NSEvent.ModifierFlags) -> String {
        var modifiers = modifiers
        if key.count == 1, let letter = key.first, letter.isUppercase { modifiers.insert(.shift) }
        var parts: [String] = []
        if modifiers.contains(.control) { parts.append("Control") }
        if modifiers.contains(.option) { parts.append("Option") }
        if modifiers.contains(.shift) { parts.append("Shift") }
        if modifiers.contains(.command) { parts.append("Command") }
        let name: String = switch key {
        case String(UnicodeScalar(NSUpArrowFunctionKey)!): "Up Arrow"
        case String(UnicodeScalar(NSDownArrowFunctionKey)!): "Down Arrow"
        case String(UnicodeScalar(NSLeftArrowFunctionKey)!): "Left Arrow"
        case String(UnicodeScalar(NSRightArrowFunctionKey)!): "Right Arrow"
        case "-": "−" // written as the minus sign it is on the key, as SiliconDesk's help writes it
        case "\r": "Return"
        case "\t": "Tab"
        default: key.uppercased()
        }
        return (parts + [name]).joined(separator: "-")
    }

    /// Command-= makes the text bigger as Command-+ does, from an item kept out of sight.
    @Test func commandEqualsMakesTheTextBiggerToo() throws {
        let bar = MainMenu.build(snippets: NSMenu(title: "Snippets"))
        NSApp.windowsMenu = nil
        NSApp.helpMenu = nil
        let view = try #require(bar.items.compactMap(\.submenu).first { $0.title == "View" })
        let bigger = view.items.filter { $0.title == "Bigger Text" }
        #expect(bigger.map(\.keyEquivalent) == ["+", "="])
        #expect(bigger.last?.isHidden == true && bigger.last?.allowsKeyEquivalentWhenHidden == true)
        #expect(Set(bigger.map(\.action)) == [#selector(AppDelegate.makeTextBigger(_:))])
    }

    @Test func keysAreWrittenAsTheHelpWritesThem() {
        #expect(Self.words("w", [.command, .option]) == "Option-Command-W")
        #expect(Self.words("D", .command) == "Shift-Command-D")
        #expect(Self.words("=", [.command, .control]) == "Control-Command-=")
        #expect(Self.words(String(UnicodeScalar(NSUpArrowFunctionKey)!), [.command, .shift]) == "Shift-Command-Up Arrow")
    }

    /// Keyboard shortcuts' tables, menu by menu: every item of the menu bar that has a key is there under its menu,
    /// with its keys; and every row under a menu's heading is an item of that menu with those keys.
    @Test func keyboardShortcutsListsEveryKeyOfTheMenuBarAsItIs() throws {
        let document = try #require(try library().document("shortcuts.md"))
        var rows: [String: [(keys: String, title: String)]] = [:]
        var menu: String?
        for line in document.text.components(separatedBy: "\n") {
            if line.hasPrefix("## ") { menu = String(line.dropFirst(3)); continue }
            guard let menu, line.hasPrefix("| "), !line.hasPrefix("| Shortcut"), !line.hasPrefix("|--") else { continue }
            let cells = line.split(separator: "|").map { $0.trimmingCharacters(in: .whitespaces) }
            guard cells.count >= 2 else { continue }
            rows[menu, default: []].append((cells[0], cells[1].replacingOccurrences(of: "*", with: "")))
        }
        let shortcuts = menuShortcuts()
        for shortcut in shortcuts {
            let listed = rows[shortcut.menu]?.first { $0.title == shortcut.title }
            #expect(listed != nil, "\(shortcut.menu) ▸ \(shortcut.title) (\(shortcut.keys)) is not in Keyboard shortcuts")
            if let listed {
                #expect(listed.keys == shortcut.keys, "\(shortcut.title): the help says \(listed.keys), the menu \(shortcut.keys)")
            }
        }
        let menus = Set(shortcuts.map(\.menu))
        for (name, listed) in rows where menus.contains(name) {
            for row in listed where !shortcuts.contains(where: { $0.menu == name && $0.title == row.title }) {
                Issue.record("Keyboard shortcuts lists \(name) ▸ \(row.title) (\(row.keys)), which the menu does not have")
            }
        }
    }

    /// Wherever a document names a menu item in bold with keys after it — **New Tab** (Command-T), **Shell ▸ New
    /// Tab** (Command-T) — they are that item's keys.
    @Test func keysNamedInTheHelpAreTheMenuItemsKeys() throws {
        let shortcuts = menuShortcuts()
        let pattern = #/\*\*([^*]+)\*\* \(((?:(?:Control|Option|Shift|Command)-)+[^),]+)\)/#
        for document in try library().documents {
            let text = document.text.replacingOccurrences(of: "\n", with: " ")
            for match in text.matches(of: pattern) {
                let title = String(match.1.split(separator: "▸").last ?? match.1).trimmingCharacters(in: .whitespaces)
                guard let item = shortcuts.first(where: { $0.title == title }) else { continue }
                #expect(item.keys == String(match.2), "\(document.file): **\(match.1)** (\(match.2)); the menu has \(item.keys)")
            }
        }
    }
}
