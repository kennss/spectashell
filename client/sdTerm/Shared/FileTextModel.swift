//
//  @file        FileTextModel.swift
//  @description The text viewer's state for one file of a host (Docs/design/03-FILES.md §2): the part shown — a file
//               whole, or the first or, for a log, the last 8 MiB — read through the core (ReadFile), its syntax and
//               colours worked out off the main thread, its line numbers, Follow, which reads what a log grew by every
//               `followEvery` as tail -f does, and editing: the file saved back (WriteFile) unless it changed on the
//               host since it was read.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  The text view takes `content` whole when it changes (`generation`) and `appended` chunks while following
//  (`appendGeneration`); each comes with its colours already made (FileTextBuild), so the main thread only sets them.
//  A part read from a file's middle may cut a character at either end: leading continuation bytes are dropped, and
//  trailing bytes of an unfinished character wait for the next read (`pending`).
//
//  A file can be edited when it was read whole and its bytes are its text exactly (UTF-8 that decodes and encodes back
//  to the same bytes: a file with invalid bytes would be changed by a save it was not asked for). The save sends the
//  size, time and SHA-256 of the bytes read; the core writes only when the file is still those (core/internal/files/
//  write.go), else says it changed, and the user chooses to reload or save anyway. Following and editing exclude each
//  other.
//
//  Followed, a file that got shorter than what was shown (rotated, truncated) is read again from its end. What is
//  shown is kept under `keepAtMost` UTF-16 units: past it, the file is read again from its end, so a log followed for
//  hours does not grow the view without end.
//

import CryptoKit
import Foundation
import Observation
import SDCoreBridge
import SwiftUI
import TerminalKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// The text viewer's colours and font, from the terminal's settings: its scheme for the appearance shown, and its font.
struct FileTextStyle: Equatable, Sendable {
    let scheme: TerminalColorScheme
    let dark: Bool
    let font: TerminalFontChoice
    let size: Double

    /// The colour of a token: the terminal's own palette (ANSI 0-15), as a shell would colour the same text.
    func colour(_ token: FileToken) -> UInt32 {
        let palette = scheme.reported(dark: dark).palette
        let index: Int = switch token {
        case .comment, .debug: 8 // bright black
        case .string, .info: 2 // green
        case .number: 5 // magenta
        case .keyword: 4 // blue
        case .key, .time: 6 // cyan
        case .variable: 13 // bright magenta
        case .error: 1 // red
        case .warning: 3 // yellow
        }
        return palette.indices.contains(index) ? palette[index] : foreground
    }

    var foreground: UInt32 { scheme.reported(dark: dark).foreground }
    var background: UInt32 { scheme.reported(dark: dark).background }

    static func colour(_ rgb: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat((rgb >> 16) & 0xFF) / 255, green: CGFloat((rgb >> 8) & 0xFF) / 255,
                blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}

/// Text with its colours made, handed from the worker that made it to the main thread once. NSAttributedString is not
/// Sendable; this one is not touched by its maker after it is handed over.
struct FileTextBuild: @unchecked Sendable {
    let text: NSAttributedString
    /// Where each line starts (UTF-16 offsets into the text).
    let lineStarts: [Int]
}

enum FileTextBuilder {
    /// `string` coloured in `syntax` with `style`. Appended to a text, `lineOffset` is that text's length and
    /// `startsLine` whether it ended a line.
    static func build(_ string: String, syntax: FileSyntax, style: FileTextStyle, lineOffset: Int = 0,
                      startsLine: Bool = true) -> FileTextBuild {
        let units = Array(string.utf16)
        let spans = FileHighlighter.spans(units, syntax: syntax)
        let font = TerminalFonts.previewFont(style.font, size: CGFloat(style.size))
        #if os(macOS)
        let platformFont = font as NSFont
        func colour(_ rgb: UInt32) -> NSColor { NSColor(cgColor: FileTextStyle.colour(rgb)) ?? .textColor }
        #else
        let platformFont = font as UIFont
        func colour(_ rgb: UInt32) -> UIColor { UIColor(cgColor: FileTextStyle.colour(rgb)) }
        #endif
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byCharWrapping
        let out = NSMutableAttributedString(string: string, attributes: [
            .font: platformFont, .foregroundColor: colour(style.foreground), .paragraphStyle: paragraph,
        ])
        var colours: [FileToken: Any] = [:]
        out.beginEditing()
        for span in spans {
            let c = colours[span.token] ?? colour(style.colour(span.token))
            colours[span.token] = c
            out.addAttribute(.foregroundColor, value: c, range: NSRange(location: span.location, length: span.length))
        }
        out.endEditing()
        return FileTextBuild(text: out, lineStarts: lineStarts(units, offset: lineOffset, startsLine: startsLine))
    }

    /// Where each line of `units` starts, plus `offset`; the first only when `startsLine`.
    static func lineStarts(_ units: [UInt16], offset: Int = 0, startsLine: Bool = true) -> [Int] {
        var starts: [Int] = []
        starts.reserveCapacity(units.count / 40)
        var lineStart = startsLine
        for (k, u) in units.enumerated() {
            if lineStart { starts.append(k + offset) }
            lineStart = u == 10
        }
        return starts
    }
}

@MainActor @Observable
final class FileTextModel: Identifiable {
    let id = UUID()
    let item: FileItem
    private(set) var syntax: FileSyntax
    /// The part shown, whole, and its line starts; `generation` changes when it is replaced.
    private(set) var content: FileTextBuild?
    private(set) var generation = 0
    /// A chunk a followed file grew by, to append; `appendGeneration` changes with each.
    private(set) var appended: FileTextBuild?
    private(set) var appendGeneration = 0
    /// Where the part shown starts in the file (bytes), the file's size, and whether the part leaves some of the file
    /// out at its start or its end.
    private(set) var startOffset: Int64 = 0
    private(set) var size: Int64 = 0
    private(set) var cutStart = false
    private(set) var cutEnd = false
    private(set) var loading = true
    private(set) var problem: String?
    /// The file is not text (the core's sniff): the file manager shows it in Quick Look instead.
    private(set) var notText = false
    /// Follow: what the file grows by is read every `followEvery` and appended; not while editing.
    var following = false {
        didSet { if following { editing = false } }
    }
    /// The file was read whole and its bytes are its text: it can be edited and saved.
    private(set) var editable = false
    /// Editing: the text view takes typing; `dirty` once the text differs from the file's.
    var editing = false {
        didSet { if editing { following = false } }
    }
    var dirty = false
    private(set) var saving = false
    /// The file as read or last saved: its size, time (Unix seconds) and SHA-256, which a save checks against the host.
    @ObservationIgnored private var readSize: Int64 = 0
    @ObservationIgnored private var readModified: Int64 = 0
    @ObservationIgnored private var readDigest = Data()
    /// The colours and font, set by the view (its appearance, the terminal's scheme and font, the viewer's text size):
    /// the part read is built in them, and what Follow appends.
    var style: FileTextStyle? {
        // Built once with the first style; a later one (another size, the appearance) the view applies to the text it
        // shows, in place — building the text read again would drop what was typed and not saved.
        didSet { if oldValue == nil, style != nil, hasText { build(shown, whole: true) } }
    }

    static let readLimit: Int64 = 8 << 20
    static let followEvery: Duration = .seconds(2)
    /// The most UTF-16 units kept while following before the file is read again from its end.
    static let keepAtMost = 12 << 20

    @ObservationIgnored private let session: TerminalSession
    @ObservationIgnored private let destination: SCDestination
    /// Where the next read starts: the end of what was read, unfinished character bytes included (`pending`).
    @ObservationIgnored private var endOffset: Int64 = 0
    @ObservationIgnored private var pending = Data()
    /// The text shown, for a rebuild with new colours, and its length in UTF-16 units.
    @ObservationIgnored private var shown = ""
    @ObservationIgnored private var shownUnits = 0
    @ObservationIgnored private var lineStarts: [Int] = []
    @ObservationIgnored private var reading = false
    @ObservationIgnored private var hasText = false
    /// The last build: each waits for the one before, so chunks are shown in the order they were read.
    @ObservationIgnored private var lastBuild: Task<Void, Never>?

    init(item: FileItem, session: TerminalSession, destination: SCDestination) {
        self.item = item
        self.session = session
        self.destination = destination
        syntax = FileSyntax.of(name: item.name)
        following = false
    }

    /// Where each line of the part shown starts; the gutter numbers from `firstLine`.
    var lines: [Int] { lineStarts }

    /// The number of the first line shown: 1 when the part starts at the file's start, else unknown (the gutter
    /// numbers from the part's start and the view says so).
    var startsAtTheTop: Bool { !cutStart }

    /// Reads the part to show; `done` says whether it is text.
    func load(done: ((Bool) -> Void)? = nil) {
        let fromEnd = syntax.readsFromTheEnd
        read(offset: fromEnd ? -Self.readLimit : 0) { [weak self] answer in
            guard let self else { return }
            guard answer.error.isEmpty else {
                self.loading = false
                self.problem = answer.error
                done?(true)
                return
            }
            guard answer.text else {
                self.loading = false
                self.notText = true
                done?(false)
                return
            }
            self.replace(with: answer)
            done?(true)
        }
    }

    private func read(offset: Int64, answer: @escaping (SCFileText) -> Void) {
        reading = true
        session.readFile(item.path, offset: offset, limit: Self.readLimit, on: destination) { [weak self] text in
            self?.reading = false
            answer(text)
        }
    }

    /// Shows `answer`'s part whole.
    private func replace(with answer: SCFileText) {
        var data = answer.data
        if answer.offset > 0 {
            // A part from the middle may start inside a character.
            while let first = data.first, first & 0xC0 == 0x80 { data.removeFirst() }
        }
        let (string, rest) = Self.decode(data)
        pending = rest
        startOffset = answer.offset
        endOffset = answer.offset + Int64(answer.data.count)
        size = answer.size
        cutStart = answer.offset > 0
        cutEnd = endOffset < answer.size
        readSize = answer.size
        readModified = answer.modified
        readDigest = Data(SHA256.hash(data: answer.data))
        editable = !cutStart && !cutEnd && Self.savesAsRead(answer.data, string: string, rest: rest)
        dirty = false
        if syntax == .plain { syntax = FileSyntax.of(name: item.name, head: String(string.prefix(200))) }
        shown = string
        hasText = true
        build(string, whole: true)
    }

    /// Whether `string`, decoded from `data` with `rest` left over, saves back as exactly `data`: a file with bytes that
    /// are not UTF-8 would be changed by a save the user did not ask for (each bad byte made U+FFFD).
    nonisolated static func savesAsRead(_ data: Data, string: String, rest: Data) -> Bool {
        rest.isEmpty && Data(string.utf8) == data
    }

    /// The text of `data`, and the bytes at its end that start a character not yet whole.
    nonisolated static func decode(_ data: Data) -> (String, Data) {
        var cut = data.count
        // Back up over an unfinished character: at most three bytes, from its lead byte.
        var k = data.count - 1
        var back = 0
        while k >= 0, back < 4, data[data.startIndex + k] & 0xC0 == 0x80 {
            k -= 1
            back += 1
        }
        if k >= 0 {
            let lead = data[data.startIndex + k]
            let needs = lead >= 0xF0 ? 4 : lead >= 0xE0 ? 3 : lead >= 0xC0 ? 2 : 1
            if needs > back + 1 { cut = k }
        }
        let whole = data.prefix(cut)
        return (String(decoding: whole, as: UTF8.self), Data(data.suffix(from: data.startIndex + cut)))
    }

    private func build(_ string: String, whole: Bool) {
        guard let style else { return } // built once the view sets the style
        let syntax = syntax
        let offset = whole ? 0 : shownUnits
        let startsLine = whole || shown.utf16.dropLast(string.utf16.count).last == 10
        let previous = lastBuild
        lastBuild = Task { @MainActor [weak self] in
            await previous?.value
            let made = await Task.detached(priority: .userInitiated) {
                FileTextBuilder.build(string, syntax: syntax, style: style, lineOffset: offset, startsLine: startsLine)
            }.value
            self?.take(made, whole: whole, units: string.utf16.count)
        }
    }

    private func take(_ made: FileTextBuild, whole: Bool, units: Int) {
        loading = false
        if whole {
            lineStarts = made.lineStarts
            shownUnits = units
            content = made
            generation += 1
        } else {
            lineStarts += made.lineStarts
            shownUnits += units
            appended = made
            appendGeneration += 1
        }
    }

    // MARK: Editing

    /// What a save came to.
    enum SaveResult {
        case saved
        /// The file changed on the host since it was read: nothing was written.
        case changed
        case failed(String)
    }

    /// Saves `text` as the file's contents, unless it changed on the host since it was read (or `force`).
    func save(_ text: String, force: Bool = false, done: @escaping (SaveResult) -> Void) {
        guard editable, !saving else { return }
        saving = true
        let data = Data(text.utf8)
        session.writeFile(item.path, data: data, size: readSize, modified: readModified, digest: readDigest,
                          force: force, on: destination) { [weak self] written in
            guard let self else { return }
            self.saving = false
            if !written.error.isEmpty {
                done(.failed(written.error))
            } else if written.changed {
                done(.changed)
            } else {
                self.readSize = written.size
                self.readModified = written.modified
                self.readDigest = written.digest
                self.size = written.size
                self.shown = text
                self.shownUnits = text.utf16.count
                // Follow reads on from the end of what was saved.
                self.endOffset = written.size
                self.pending = Data()
                self.dirty = false
                done(.saved)
            }
        }
    }

    /// Reads the file again, what was typed let go.
    func reload() {
        dirty = false
        loading = true
        load()
    }

    /// The text view's text changed: its line starts for the gutter, worked out by the view as it colours it again.
    func edited(lineStarts: [Int]) {
        self.lineStarts = lineStarts
    }

    // MARK: Follow

    /// Reads what the file grew by every `followEvery` while `following` (the view's task).
    func follow() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: Self.followEvery)
            guard !Task.isCancelled, following, !reading, content != nil else { continue }
            let from = endOffset
            read(offset: from) { [weak self] answer in
                guard let self, answer.error.isEmpty else { return }
                if answer.size < from || self.shownUnits > Self.keepAtMost {
                    // Rotated or truncated, or too much kept: the file's end again.
                    self.read(offset: -Self.readLimit) { [weak self] again in
                        if again.error.isEmpty, again.text { self?.replace(with: again) }
                    }
                    return
                }
                guard !answer.data.isEmpty else { return }
                self.size = answer.size
                self.endOffset = answer.offset + Int64(answer.data.count)
                self.cutEnd = self.endOffset < answer.size
                let (string, rest) = Self.decode(self.pending + answer.data)
                self.pending = rest
                guard !string.isEmpty else { return }
                self.shown += string
                self.build(string, whole: false)
            }
        }
    }
}
