//
//  @file        TerminalPreferencesTests.swift
//  @description The device's terminal settings: font sizes step by 1 point up to 16 and by 2 above, within their range,
//               and a stored size out of range is brought back into it; Option acting as Meta sends the character with
//               Alt (Shift applied) — the key's own character, whatever the input source (a Korean one would make B ㅠ)
//               — Option otherwise leaves the key to the input method, and Option-Left moves by word either way, with
//               the numeric-pad flag a real arrow key carries; a key the input method passes on (Return after a
//               Korean syllable) keeps its modifiers; Delete on the last letter composed sends nothing; the bell offers what the device can do. The font: D2Coding
//               by default on a device with Korean among its languages, SF Mono elsewhere; the choice kept as text; the bundled D2Coding loaded
//               with its bold, an italic made by slanting; its Hangul exactly two cells wide; a missing font falling
//               back to SF Mono.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-15
//  @lastUpdated 2026-12-13
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Tests/DeskRenderTests/TerminalPreferencesTests.swift on 2026-10-23.
//

#if os(macOS)
import AppKit
#endif
import CoreText
import Testing
@testable import TerminalKit

@Test func theBellIsWhatTheDeviceOffers() {
    #expect(TerminalBell.resolved(nil) == TerminalBell.default && TerminalBell.resolved("odd") == TerminalBell.default)
    #expect(TerminalBell.resolved("off") == .off && TerminalBell.resolved("flash") == .flash)
    #if os(macOS)
    #expect(TerminalBell.default == .sound && TerminalBell.resolved("sound") == .sound)
    #endif
}

@Test func terminalFontSizesStepAndStayInRange() {
    #expect(TerminalPreferences.bigger(13) == 14 && TerminalPreferences.bigger(16) == 18)
    #expect(TerminalPreferences.smaller(18) == 16 && TerminalPreferences.smaller(13) == 12)
    #expect(TerminalPreferences.bigger(36) == nil && TerminalPreferences.smaller(9) == nil)
    #expect(TerminalPreferences.clamped(4) == 9 && TerminalPreferences.clamped(80) == 36)
    #expect(TerminalPreferences.clamped(.nan) == TerminalPreferences.defaultFontSize)
}

#if os(macOS)
@MainActor @Test func optionActsAsMetaOnlyWhenSetTo() throws {
    let view = TerminalNSView(fontSize: 13)
    var sent: [TKTerminalKey] = []
    view.core.send = { kind in if case .key(let key) = kind { sent.append(key) } }
    func press(_ characters: String, _ plain: String, keyCode: UInt16, _ flags: NSEvent.ModifierFlags) throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                                                  windowNumber: 0, context: nil, characters: characters,
                                                  charactersIgnoringModifiers: plain, isARepeat: false,
                                                  keyCode: keyCode))
        view.keyDown(with: event)
    }
    let alt = UInt32(TKTerminalModifier.alt.rawValue)

    // Off (the default): Option-B is the input method's (∫); nothing goes to the program as a key.
    try press("∫", "b", keyCode: 11, .option)
    #expect(sent.isEmpty)
    // Option-Left still moves a word — a real arrow key carries the numeric-pad flag too.
    try press("\u{F702}", "\u{F702}", keyCode: 123, [.option, .function, .numericPad])
    #expect(sent.last?.text == "b" && sent.last?.modifiers == alt)

    // On: Option-B is ESC b, and Shift stays on the character.
    sent = []
    view.core.optionAsMeta = true
    try press("∫", "b", keyCode: 11, .option)
    #expect(sent.count == 1 && sent[0].code == .character && sent[0].text == "b" && sent[0].modifiers == alt)
    try press("ı", "B", keyCode: 11, [.option, .shift])
    #expect(sent.count == 2 && sent[1].text == "B" && sent[1].modifiers == alt)
}

/// Shift-Return at the end of a Korean word: the input method commits the syllable and passes Return on, and it goes to
/// the program with its Shift — a new line in Claude Code, not the message sent (Kennt, 2026-10-30).
@MainActor @Test func aKeyPassedOnByTheInputMethodKeepsItsModifiers() throws {
    let view = TerminalNSView(fontSize: 13)
    var sent: [TKTerminalKey] = []
    view.core.send = { kind in if case .key(let key) = kind { sent.append(key) } }
    // macOS's Korean input method: the key ends the syllable composed (insertText), then Return is passed on.
    view.inputMethod = { event in
        view.insertText("한", replacementRange: NSRange(location: NSNotFound, length: 0))
        if event.keyCode == 36 { view.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
    }
    func returnKey(_ flags: NSEvent.ModifierFlags) throws {
        view.setMarkedText("한", selectedRange: NSRange(location: 1, length: 0),
                           replacementRange: NSRange(location: NSNotFound, length: 0))
        try #require(view.hasMarkedText())
        view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
                                                          timestamp: 0, windowNumber: 0, context: nil,
                                                          characters: "\r", charactersIgnoringModifiers: "\r",
                                                          isARepeat: false, keyCode: 36)))
    }
    try returnKey(.shift)
    #expect(sent.last?.code == .enter && sent.last?.modifiers == UInt32(TKTerminalModifier.shift.rawValue))
    try returnKey([])
    #expect(sent.last?.code == .enter && sent.last?.modifiers == 0, "a plain Return stays plain")
    // A command no key sent (a menu's) carries none.
    view.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    #expect(sent.last?.modifiers == 0)
}

/// Delete on the last letter composed: macOS's Korean input method commits it, clears the composition the view still
/// shows, and passes Delete on (insertText ㅎ, setMarkedText "", deleteBackward — recorded from it in a window holding
/// the composition as the view does, 2026-12-13). The letter and the Delete cancel out: nothing reaches the program.
/// Sent, the pair erased the character before the letter where Kennt typed (2026-12-10); build 12 still sent it, on
/// the empty marked text (2026-12-13).
@MainActor @Test func deletingTheLastLetterComposedSendsNothing() throws {
    let view = TerminalNSView(fontSize: 13)
    var sent: [String] = []
    view.core.send = { kind in
        switch kind {
        case .text(let text): sent.append("text " + text)
        case .key(let key): sent.append("key \(key.code)")
        default: break
        }
    }
    let none = NSRange(location: NSNotFound, length: 0)
    func mark(_ text: String) { view.setMarkedText(text, selectedRange: NSRange(location: 1, length: 0), replacementRange: none) }
    func press(_ keyCode: UInt16, _ chars: String) throws {
        view.keyDown(with: try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                                          windowNumber: 0, context: nil, characters: chars,
                                                          charactersIgnoringModifiers: chars, isARepeat: false,
                                                          keyCode: keyCode)))
    }
    // What the input method did, as recorded: Delete on ㅎ, and ㄴ after ㅏ (which ends ㅏ and begins ㄴ).
    view.inputMethod = { event in
        switch event.keyCode {
        case 51:
            mark("ㅎ")
            view.insertText("ㅎ", replacementRange: none)
            mark("")
            view.doCommand(by: #selector(NSResponder.deleteBackward(_:)))
        case 1:
            mark("ㅏ")
            view.insertText("ㅏ", replacementRange: none)
            mark("")
            mark("ㄴ")
        default: break
        }
    }

    mark("ㅎ")
    try press(51, "\u{7f}")
    #expect(sent.isEmpty, "the letter and the Delete cancel out")
    #expect(!view.hasMarkedText())

    // What ends one letter and begins another still sends the first, before what follows, and draws it until the
    // program echoes it, as the composition it replaced was drawn.
    let model = TerminalModel(id: TerminalID(1))
    try model.apply(TKTerminalFrame.with { $0.seq = 1; $0.startOver = true; $0.columns = 12; $0.rows = 3 })
    view.core.bind(model)
    mark("ㅏ")
    try press(1, "ㄴ")
    #expect(sent == ["text ㅏ"])
    #expect(view.core.markedText == "ㄴ")
    #expect(view.core.shownInput == "ㅏㄴ")

    // Delete with nothing composed is Delete.
    view.core.discardMarkedText()
    view.inputMethod = { _ in view.doCommand(by: #selector(NSResponder.deleteBackward(_:))) }
    try press(51, "\u{7f}")
    #expect(sent.last == "key backspace")
}
#endif

@Test func theTerminalFontFollowsTheDevicesLanguage() {
    #expect(TerminalFontChoice.automatic(languages: ["ko-KR", "en-US"]) == .d2Coding)
    #expect(TerminalFontChoice.automatic(languages: ["ko"]) == .d2Coding)
    #expect(TerminalFontChoice.automatic(languages: ["en-KR", "ko-KR"]) == .d2Coding)  // Kennt's Mac: Korean second
    // Japanese: UDEV Gothic; whichever of the two is listed first; everyone else JetBrains Mono (09-LOOKS.md §3.1).
    #expect(TerminalFontChoice.automatic(languages: ["ja-JP"]) == .udevGothic)
    #expect(TerminalFontChoice.automatic(languages: ["en-US", "ja-JP", "ko-KR"]) == .udevGothic)
    #expect(TerminalFontChoice.automatic(languages: ["en-US", "id-ID"]) == .jetBrainsMono)
    #expect(TerminalFontChoice.automatic(languages: ["kok"]) == .jetBrainsMono)  // Konkani is not Korean
    #expect(TerminalFontChoice.automatic(languages: []) == .jetBrainsMono)
    for choice in [TerminalFontChoice.sfMono, .d2Coding, .jetBrainsMono, .firaCode, .cascadiaCode, .udevGothic, .vt323,
                   .installed(postScriptName: "Menlo-Regular"), .family(name: "Meslo: LGS NF", id: "ab12")] {
        #expect(TerminalFontChoice(rawValue: choice.rawValue) == choice)
    }
}

/// An imported family is the files the app names (09-LOOKS.md §3.8): its faces loaded from them, bold its own.
@Test func anImportedFamilyIsItsFiles() throws {
    let files = ["CascadiaCode-Regular.ttf", "CascadiaCode-Bold.ttf"].compactMap { TerminalFonts.bundled($0) }
    #expect(files.count == 2)
    let family = TerminalFontChoice.family(name: "Cascadia Code", id: "test-family")
    #expect(!TerminalFonts.isAvailable(family))
    TerminalFonts.setImportedFamilies(["test-family": files])
    defer { TerminalFonts.setImportedFamilies([:]) }
    #expect(TerminalFonts.isAvailable(family))
    let faces = TerminalFonts.faces(family, size: 13)
    #expect((CTFontCopyFamilyName(faces[0]) as String) == "Cascadia Code")
    #expect(CTFontGetSymbolicTraits(faces[1]).contains(.traitBold))
    #expect(TerminalFonts.fonts(inFile: files[1]) == [.init(family: "Cascadia Code", postScriptName: "CascadiaCode-Bold",
                                                           bold: true, italic: false)])
}

@Test func d2CodingIsBundledWithItsBoldAndFillsTwoCellsWithHangul() throws {
    let faces = TerminalFonts.faces(.d2Coding, size: 13)
    #expect(faces.count == 4)
    #expect((CTFontCopyFamilyName(faces[0]) as String) == "D2Coding")
    #expect(CTFontGetSymbolicTraits(faces[1]).contains(.traitBold))
    // No italic in D2Coding: the upright face slanted.
    #expect(CTFontGetMatrix(faces[2]).c > 0)
    #expect(try String(contentsOf: #require(TerminalFonts.d2CodingLicenseURL), encoding: .utf8)
        .contains("SIL Open Font License"))

    let renderer = TerminalRenderer(fontSize: 13, scale: 2, font: .d2Coding)
    var chars: [UniChar] = Array("한".utf16)
    var glyph = CGGlyph(0)
    #expect(CTFontGetGlyphsForCharacters(faces[0], &chars, &glyph, 1))  // the font's own Hangul, no fallback
    var advance = CGSize.zero
    CTFontGetAdvancesForGlyphs(faces[0], .horizontal, &glyph, &advance, 1)
    #expect(abs(advance.width - 2 * renderer.cellWidth) < 0.01)  // 13 pt Hangul on two 6.5 pt cells
}

@Test func aMissingFontFallsBackToSFMono() {
    let sfMono = CTFontCopyPostScriptName(TerminalFonts.faces(.sfMono, size: 13)[0]) as String
    #expect(CTFontCopyPostScriptName(TerminalFonts.faces(.installed(postScriptName: "No-Such-Font"), size: 13)[0])
        as String == sfMono)
    let gone = TerminalFontChoice.family(name: "Gone", id: "none")
    #expect(CTFontCopyPostScriptName(TerminalFonts.faces(gone, size: 13)[0]) as String == sfMono)
    #expect(!TerminalFonts.isAvailable(gone) && TerminalFonts.isAvailable(.d2Coding))
}

/// The iPad's key row (TerminalKeyRow.swift): the defaults until a choice is stored — the design's row, ⌨ esc tab ctrl
/// ↑ ↓ ← → { } | ~ / - (README §4) — the keys always in palette order, a row with no keys kept as such, and the menu
/// buttons told from the keys.
@Test func theKeyRowKeepsThePalettesOrder() {
    #expect(TerminalRowKey.resolved(nil) == TerminalRowKey.defaults && TerminalRowKey.resolved("") == TerminalRowKey.defaults)
    #expect(TerminalRowKey.defaults == [.keyboard, .escape, .tab, .control, .up, .down, .left, .right, .snippets, .pipe,
                                        .tilde, .slash, .dash])
    let stored = TerminalRowKey.stored([.pipe, .snippets, .escape])
    #expect(TerminalRowKey.resolved(stored) == [.escape, .snippets, .pipe])
    #expect(TerminalRowKey.resolved(TerminalRowKey.stored([])) == [])
    #expect(TerminalRowKey.resolved("esc,bogus,^C") == [.escape, .controlC])
    #expect(TerminalRowKey.snippets.opensMenu && TerminalRowKey.hosts.opensMenu && !TerminalRowKey.escape.opensMenu)
    #expect(TerminalRowKey.up.repeats && !TerminalRowKey.tab.repeats)
}

@Test func theBundledFamiliesLoadTheirOwnFaces() {
    for (choice, family) in [(TerminalFontChoice.jetBrainsMono, "JetBrains Mono"), (.firaCode, "Fira Code"),
                             (.cascadiaCode, "Cascadia Code"), (.udevGothic, "UDEV Gothic")] {
        #expect(TerminalFonts.isAvailable(choice))
        let faces = TerminalFonts.faces(choice, size: 13)
        #expect(faces.count == 4)
        #expect((CTFontCopyFamilyName(faces[0]) as String) == family)
        // The static Regular, never a variable file's first instance (Thin).
        #expect(!(CTFontCopyFullName(faces[0]) as String).contains("Thin"))
        #expect(CTFontGetSymbolicTraits(faces[1]).contains(.traitBold))
    }
    // Fira Code has no italic: slanted.
    #expect(CTFontGetMatrix(TerminalFonts.faces(.firaCode, size: 13)[2]).c > 0)
    // VT323 is one face: its bold is its regular (09-LOOKS.md §3.6), its italic that slanted.
    #expect(TerminalFonts.isAvailable(.vt323))
    let vt = TerminalFonts.faces(.vt323, size: 13)
    #expect((CTFontCopyFamilyName(vt[0]) as String) == "VT323")
    #expect((CTFontCopyPostScriptName(vt[1]) as String) == "VT323-Regular" && CTFontGetMatrix(vt[2]).c > 0)
}

