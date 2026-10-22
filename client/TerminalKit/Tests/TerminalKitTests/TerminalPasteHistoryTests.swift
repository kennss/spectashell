//
//  @file        TerminalPasteHistoryTests.swift
//  @description The terminals' paste history (TerminalPasteHistory.swift, Docs/SDTERM-2.md §9.4): texts copied and
//               pasted in a terminal are kept newest first, the same text once, at most 20, blanks and huge texts left
//               out; labels are a text's first line and how many more; the menu pastes a text again into the terminal
//               and clears the history; with nothing kept it says so.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-20
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalPasteHistoryTests.swift on 2026-10-23.
//

import Foundation
import Testing
@testable import TerminalKit

@MainActor @Test func copiesAndPastesAreKeptNewestFirst() {
    let history = TerminalPasteHistory.shared
    history.clear()
    let core = TerminalViewCore(fontSize: 13, scale: 1)
    var clipboard: [String] = []
    core.writeClipboard = { clipboard.append($0) }
    var sent: [TKTerminalInput.OneOf_Kind] = []
    core.send = { sent.append($0) }

    core.copy("nvidia-smi")
    core.paste("git status\n")
    core.copy("nvidia-smi") // again: to the top, not twice
    core.copy("   \n ")     // blanks: not kept
    #expect(history.texts == ["nvidia-smi", "git status\n"] && clipboard == ["nvidia-smi", "nvidia-smi", "   \n "])
    for i in 0..<25 { history.add("text \(i)") }
    #expect(history.texts.count == TerminalPasteHistory.limit && history.texts.first == "text 24")
    history.add(String(repeating: "x", count: TerminalPasteHistory.maxBytes + 1))
    #expect(history.texts.first == "text 24")

    #expect(TerminalPasteHistory.label("  first line  \nsecond\nthird") == "first line  (+2 lines)")
    #expect(TerminalPasteHistory.label(String(repeating: "a", count: 80)).count == 60)

    // The menu: a text pastes itself into the terminal (and goes to the top); Clear History empties it.
    history.clear()
    history.add("make train")
    history.add("ls -la")
    let items = core.pasteHistoryItems()
    #expect(items.map(\.label) == ["ls -la", "make train", "", "Clear History"])
    func choose(_ item: TerminalMenuItem) {
        if case .action(let run) = item.kind { run() } else { Issue.record("\(item.label) is not an action") }
    }
    choose(items[1])
    if case .paste(let text)? = sent.last { #expect(text == "make train") } else { Issue.record("not pasted: \(sent)") }
    #expect(history.texts.first == "make train")
    choose(items[3])
    #expect(history.texts.isEmpty)
    let empty = core.pasteHistoryItems()
    #expect(empty.first?.label == "Nothing Copied or Pasted Yet" && empty.first?.isEnabled == false)
}
