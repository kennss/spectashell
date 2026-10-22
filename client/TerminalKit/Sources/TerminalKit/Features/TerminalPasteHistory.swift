//
//  @file        TerminalPasteHistory.swift
//  @description The terminals' paste history (SiliconDesk's Docs/SDTERM-2.md §9.4): the last texts copied from or
//               pasted into the device's terminals, newest first, for Edit ▸ Paste from History… (TerminalAction
//               .pasteHistory) — a menu at the terminal's cursor whose items paste their text again.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-20
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalPasteHistory.swift on 2026-10-23.
//
//  Kept in memory only, for as long as the app runs, on this device: what goes through a terminal's clipboard
//  includes passwords and tokens, which must not be written to disk (iTerm2 keeps its history in memory unless asked).
//  The same text again moves to the top instead of being listed twice; text of blanks only, and a text larger than
//  maxBytes, are not kept.
//

import Foundation

@MainActor
final class TerminalPasteHistory {
    static let shared = TerminalPasteHistory()

    /// How many texts are kept.
    static let limit = 20
    /// The largest text kept, in UTF-8 bytes.
    static let maxBytes = 1 << 20

    /// Newest first.
    private(set) var texts: [String] = []

    /// A text copied from or pasted into a terminal.
    func add(_ text: String) {
        guard !text.allSatisfy(\.isWhitespace), text.utf8.count <= Self.maxBytes else { return }
        texts.removeAll { $0 == text }
        texts.insert(text, at: 0)
        if texts.count > Self.limit { texts.removeLast(texts.count - Self.limit) }
    }

    func clear() { texts = [] }

    /// A text's label in the menu: its first line that is not blank, trimmed, at most 60 characters — and how many
    /// more lines it has.
    static func label(_ text: String) -> String {
        let lines = text.split(whereSeparator: \.isNewline)
        var first = lines.first { !$0.allSatisfy(\.isWhitespace) }.map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
        if first.count > 60 { first = String(first.prefix(59)) + "…" }
        let more = lines.count - 1
        return more > 0 ? "\(first)  (+\(more) line\(more == 1 ? "" : "s"))" : first
    }
}
