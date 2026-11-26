//
//  @file        TerminalActions.swift
//  @description The terminal's own commands, for the engine's user's menus: Find…, Find Next and Previous, Previous and
//               Next Prompt, Select and Copy Output, Paste from History…, Clear to Start — each one's title, its
//               default shortcut and the action message the terminal views answer through the responder chain. Copy,
//               Paste and Select All are the platform's own (copy:, paste:, selectAll:).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-23
//
//  Why the menus hold the keys, not the views: the app's menu bar (Mac) and key commands (iPad, UIMenuBuilder) show and
//  own the shortcuts (Docs/design/04-APP.md §2); a view that also took them itself would answer before the menu and
//  keep a key the app gave to something else. A menu item sends `selector` to the first responder; the terminal view
//  that holds the keyboard answers it and validates it (enabled only when it has something to act on).
//
//  The shortcuts are sdterm's (SiliconDesk's apps/sdterm.md §2.7, §2.9, §2.5): Command-F; Command-G goes up to older
//  output and Shift-Command-G down to newer, since a terminal is searched from the bottom up; Shift-Command-Up and Down
//  between prompts and Shift-Command-A to select a command's output, as in iTerm2; Shift-Command-H for the paste
//  history, iTerm2's key. Command-K clears to the start, as macOS Terminal's item of that name and iTerm2's Clear
//  Buffer do (2026-11-23: the key Mac users press from habit did nothing).
//

import Foundation
import SwiftUI

/// A key and its modifiers, as SwiftUI names them (a Commands menu takes them as they are; AppKit and UIKit menus
/// convert them).
public struct TerminalShortcut: Equatable, Sendable {
    public var key: KeyEquivalent
    public var modifiers: EventModifiers

    public init(_ key: KeyEquivalent, modifiers: EventModifiers) {
        self.key = key
        self.modifiers = modifiers
    }
}

/// A command the terminal views answer (see the file notes).
public enum TerminalAction: String, CaseIterable, Sendable {
    case find
    /// Up, to older output.
    case findNext
    /// Down, to newer output.
    case findPrevious
    case previousPrompt
    case nextPrompt
    case selectOutput
    case copyOutput
    case pasteHistory
    /// The history and the screen above the cursor's line erased, that line moved to the top (TerminalInput clear).
    case clearToStart

    /// The menu item's title.
    public var title: String {
        switch self {
        case .find: "Find…"
        case .findNext: "Find Next"
        case .findPrevious: "Find Previous"
        case .previousPrompt: "Previous Prompt"
        case .nextPrompt: "Next Prompt"
        case .selectOutput: "Select Output"
        case .copyOutput: "Copy Output"
        case .pasteHistory: "Paste from History…"
        case .clearToStart: "Clear to Start"
        }
    }

    /// The action message the terminal views answer (`terminalFind:`, …).
    public var selector: Selector {
        let name = rawValue.prefix(1).uppercased() + rawValue.dropFirst()
        return NSSelectorFromString("terminal\(name):")
    }

    /// sdterm's shortcut for it; nil for one that has none.
    public var shortcut: TerminalShortcut? {
        switch self {
        case .find: TerminalShortcut("f", modifiers: .command)
        case .findNext: TerminalShortcut("g", modifiers: .command)
        case .findPrevious: TerminalShortcut("g", modifiers: [.command, .shift])
        case .previousPrompt: TerminalShortcut(.upArrow, modifiers: [.command, .shift])
        case .nextPrompt: TerminalShortcut(.downArrow, modifiers: [.command, .shift])
        case .selectOutput: TerminalShortcut("a", modifiers: [.command, .shift])
        case .copyOutput: nil
        case .pasteHistory: TerminalShortcut("h", modifiers: [.command, .shift])
        case .clearToStart: TerminalShortcut("k", modifiers: .command)
        }
    }
}

extension TerminalViewCore {
    /// Whether the view can do a terminal command now (its menu item is enabled): find with a find bar, the prompt
    /// commands where shell integration marked prompts, the output commands where a command has output. nil for an
    /// action that is not a terminal command.
    func canPerform(_ action: Selector) -> Bool? {
        guard let command = TerminalAction.allCases.first(where: { $0.selector == action }) else { return nil }
        guard let model else { return false }
        switch command {
        case .find, .findNext, .findPrevious:
            return find != nil
        case .previousPrompt, .nextPrompt:
            return !model.alternateScreen && !model.promptLines.isEmpty
        case .selectOutput:
            return !model.alternateScreen && outputCommand() != nil
        case .copyOutput:
            return outputCommand() != nil
        case .pasteHistory, .clearToStart:
            return true
        }
    }
}
