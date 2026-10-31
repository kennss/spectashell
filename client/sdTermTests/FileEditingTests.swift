//
//  @file        FileEditingTests.swift
//  @description Editing a host's text file in the viewer (FileTextModel.swift, FileTextView.swift): a file is editable
//               only when its bytes save back as they were read (CRLF and a byte order mark kept, a bad byte refused);
//               typed text is coloured again and its lines renumbered after a pause, and not when changed meanwhile.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-31
//

import AppKit
import Foundation
import Testing
import TerminalKit
@testable import sdTerm

@MainActor
struct FileEditingTests {
    private func decoded(_ bytes: [UInt8]) -> (Data, String, Data) {
        let data = Data(bytes)
        let (string, rest) = FileTextModel.decode(data)
        return (data, string, rest)
    }

    @Test func aFileIsEditableOnlyWhenItSavesBackAsItWasRead() {
        let crlf = decoded(Array("port: 80\r\nhost: box\r\n".utf8))
        #expect(FileTextModel.savesAsRead(crlf.0, string: crlf.1, rest: crlf.2), "CRLF line ends are kept")
        let bom = decoded([0xEF, 0xBB, 0xBF] + Array("a = 1\n".utf8))
        #expect(FileTextModel.savesAsRead(bom.0, string: bom.1, rest: bom.2), "a byte order mark is kept")
        let latin1 = decoded(Array("caf".utf8) + [0xE9] + Array(" ok\n".utf8))
        #expect(!FileTextModel.savesAsRead(latin1.0, string: latin1.1, rest: latin1.2), "a bad byte would be replaced")
        let cut = decoded(Array("ok ".utf8) + [0xE2, 0x82])
        #expect(!FileTextModel.savesAsRead(cut.0, string: cut.1, rest: cut.2), "an unfinished character at the end")
    }

    @Test func typedTextIsColouredAndNumberedAgain() async {
        let style = FileTextStyle(theme: TerminalThemes.basicDark, font: .sfMono, size: 13)
        let storage = NSTextStorage(string: "echo hi\n# a comment\n")
        let recolor = FileRecolor()
        let starts: [Int] = await withCheckedContinuation { done in
            recolor.edited(storage, syntax: .shell, style: style) { done.resume(returning: $0) }
        }
        #expect(starts == [0, 8], "no line after the last newline")
        let comment = storage.attribute(.foregroundColor, at: 9, effectiveRange: nil) as? NSColor
        let plain = storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
        #expect(comment != nil && comment != plain, "the comment is coloured")
    }

    @Test func aRecolourOfTextChangedMeanwhileIsDropped() async {
        let style = FileTextStyle(theme: TerminalThemes.basicDark, font: .sfMono, size: 13)
        let storage = NSTextStorage(string: "a\n")
        let recolor = FileRecolor()
        var firstRan = false
        recolor.edited(storage, syntax: .shell, style: style) { _ in firstRan = true }
        storage.append(NSAttributedString(string: "b\n"))
        let starts: [Int] = await withCheckedContinuation { done in
            recolor.edited(storage, syntax: .shell, style: style) { done.resume(returning: $0) }
        }
        #expect(!firstRan && starts == [0, 2])
    }
}

/// The gutter's line starts kept by each edit (FileGutter.edited), against a count of the whole text.
@MainActor
struct FileGutterEditTests {
    private func count(_ text: String) -> [Int] { FileTextBuilder.lineStarts(Array(text.utf16)) }

    /// `text` with `old` replaced by `new` at `location`: the starts kept by the edit equal a fresh count.
    private func check(_ text: String, at location: Int, replacing old: Int, with new: String) {
        let before = text as NSString
        let after = before.replacingCharacters(in: NSRange(location: location, length: old), with: new) as NSString
        let newLength = (new as NSString).length
        let kept = FileGutter.edited(count(text), range: NSRange(location: location, length: newLength),
                                     delta: newLength - old, in: after)
        #expect(kept == count(after as String), "\(text.debugDescription) at \(location), -\(old) +\(new.debugDescription)")
    }

    @Test func eachEditKeepsTheLineStartsAFreshCountWouldFind() {
        let text = "one\ntwo\nthree\n\nfive"
        check(text, at: 1, replacing: 0, with: "x")          // typed in the first line
        check(text, at: 4, replacing: 0, with: "x")          // at a line's start
        check(text, at: 5, replacing: 0, with: "\n")         // a new line
        check(text, at: 3, replacing: 1, with: "")           // a newline deleted: two lines joined
        check(text, at: 13, replacing: 2, with: "")          // the empty line and a newline deleted
        check(text, at: 2, replacing: 9, with: "a\nb\nc")    // a selection over lines replaced
        check(text, at: 19, replacing: 0, with: "\n")        // a newline at the end
        check(text, at: 0, replacing: 19, with: "")          // all of it deleted
        check("", at: 0, replacing: 0, with: "first\n")      // typed into nothing
    }
}

/// The gutter as wide as its largest number needs.
@MainActor
struct FileGutterWidthTests {
    @Test func theGutterGrowsWithTheDigitsOfTheLastLine() {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular) as CTFont
        let two = FileGutter.width(lines: 41, font: font)
        #expect(FileGutter.width(lines: 1, font: font) == two, "room for two digits at least")
        #expect(FileGutter.width(lines: 999, font: font) > two)
        #expect(FileGutter.width(lines: 1000, font: font) > FileGutter.width(lines: 999, font: font))
        #expect(two < 40, "41 lines take no 52-point margin")
    }
}

/// A new text size or appearance applied to the text shown, in place (FileRecolor.restyle).
@MainActor
struct FileRestyleTests {
    @Test func aNewSizeOrAppearanceKeepsTheTextTypedAndNotSaved() async {
        let small = FileTextStyle(theme: TerminalThemes.basicDark, font: .sfMono, size: 11)
        let typed = "echo saved\necho typed and not saved\n"
        let storage = NSTextStorage(string: typed, attributes: FileRecolor.typing(small))
        let recolor = FileRecolor()
        // Bigger: the font, nothing else.
        let big = FileTextStyle(theme: TerminalThemes.basicDark, font: .sfMono, size: 17)
        recolor.restyle(storage, from: small, to: big, syntax: .shell) { _ in }
        #expect(storage.string == typed)
        #expect((storage.attribute(.font, at: 12, effectiveRange: nil) as? NSFont)?.pointSize == 17)
        // Light: coloured again at once, the text the same.
        let light = FileTextStyle(theme: TerminalThemes.basicLight, font: .sfMono, size: 17)
        let starts: [Int] = await withCheckedContinuation { done in
            recolor.restyle(storage, from: big, to: light, syntax: .shell) { done.resume(returning: $0) }
        }
        #expect(storage.string == typed && starts == [0, 11])
        let plain = storage.attribute(.foregroundColor, at: 5, effectiveRange: nil) as? NSColor
        #expect(plain == NSColor(cgColor: FileTextStyle.colour(light.foreground)))
    }
}
