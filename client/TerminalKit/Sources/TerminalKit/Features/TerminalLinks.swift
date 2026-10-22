//
//  @file        TerminalLinks.swift
//  @description Links in a terminal: the one under a point — an OSC 8 hyperlink the program set, else a URL in the
//               line's text, else a path to a file on the terminal's host (`src/main.py:42`) — and where it should
//               open. Shared by the macOS and iOS terminal views.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-15
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalLinks.swift on 2026-10-23.
//
//  Opening (TerminalLinkTarget): the engine's user opens what a link names (TerminalViewCore.openLink) — a web page, or
//  a file on the terminal's host, the machine its program runs on (the Mac itself for a local shell). file:// links name
//  such files (an OSC 8 link carries the host's name, which is dropped). Changed: SiliconDesk opened web links in its
//  own browser window by default and in the device's on Option-Command-click; here there is one way, the user's.
//
//  URLs in plain text: http, https, ftp and file, up to a space or a character that cannot be in one; trailing
//  punctuation of the sentence around it is not part of it, nor a closing bracket without its opening one.
//
//  A link may run over several rows: a long URL the terminal wrapped (rows marked `wrapped`) is one link, found,
//  underlined and opened whole — a login URL printed on one line and wrapped onto five is opened as it was printed. The
//  rows of a wrapped line are read as one text (`lines`); a link is the spans it covers, one per row.
//
//  Paths (SiliconDesk's Docs/SDTERM-2.md §9.1, iTerm2's semantic history): the word under the point — up to a space, a
//  quote, a bracket, `|;,=` — when it reads as a path: with a `/`, `~` first, or a name with an extension (`main.py` in
//  `ls` output). What follows it says where in the file: `:42`, `:42:5` (compilers, `grep -n`, pytest; anything after a
//  further colon is the message), `(42,5)` (tsc, MSVC) or `", line 42` (Python's tracebacks). Whether it names a file
//  is the host's to say (TerminalViewCore asks the engine's user, askPaths); only then is it a link, a file:// URI with
//  the place as `#L42C5`. A word that looks like a path and names nothing — `numpy.ndarray`, `v1.2` — is never
//  underlined.
//

import Foundation

/// A link: its target, and the columns [start, end) it covers on each absolute line, top to bottom.
struct TerminalLink: Equatable {
    struct Span: Equatable {
        var line: Int
        var start: Int
        var end: Int
    }

    var url: String
    var spans: [Span]
    /// A printed path's file on the host (absolute), for Copy Path; nil for a URL.
    var file: String? = nil
}

/// A path printed in a terminal (`src/main.py:42:5`): as printed, the place after it (from 1; 0 when not given) and the
/// columns it covers, the place included.
struct TerminalPathMention: Equatable {
    var path: String
    var line = 0
    var column = 0
    var spans: [TerminalLink.Span]
}

/// What a link in a terminal names, for the engine's user to open.
public enum TerminalLinkTarget: Equatable, Sendable {
    /// A web page (http, https, ftp).
    case web(URL)
    /// A file on the terminal's host, as a URI without a host name (file:///path), with a `#L42C5` place when one was
    /// printed or linked.
    case hostFile(String)

    /// Where `url` opens, or nil for a scheme nothing opens. A file URI keeps a `#L42C5` place.
    public init?(_ url: String) {
        guard let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased() else { return nil }
        switch scheme {
        case "http", "https", "ftp":
            self = .web(parsed)
        case "file":
            guard !parsed.path.isEmpty else { return nil }
            var host = URLComponents()
            host.scheme = "file"
            host.host = ""
            host.path = parsed.path
            if let fragment = parsed.fragment, fragment.wholeMatch(of: /L[1-9][0-9]*(C[1-9][0-9]*)?/) != nil {
                host.fragment = fragment
            }
            guard let uri = host.string else { return nil }
            self = .hostFile(uri)
        default:
            return nil
        }
    }
}

extension TerminalLinkTarget {
    /// A host file's URI with a printed path's place (`#L42C5`).
    static func fileURI(_ file: String, _ mention: TerminalPathMention) -> String {
        var uri = URLComponents()
        uri.scheme = "file"
        uri.host = ""
        uri.path = file
        if mention.line > 0 {
            uri.fragment = "L\(mention.line)" + (mention.column > 0 ? "C\(mention.column)" : "")
        }
        return uri.string ?? "file://" + file
    }

    /// Where a printed path's file opens.
    static func file(_ file: String, _ mention: TerminalPathMention) -> TerminalLinkTarget {
        .hostFile(fileURI(file, mention))
    }
}

enum TerminalLinks {
    private static let pattern = try! NSRegularExpression(
        pattern: #"(?:https?|ftp|file)://[^\s<>"'`\x{7F}-\x{9F}]+"#, options: [.caseInsensitive])

    /// The link covering `column` of row `row` of `lines` — the rows of one wrapped line, the first of them absolute
    /// line `firstLine` — if any.
    static func link(in lines: [TerminalLine], firstLine: Int, row: Int, column: Int,
                     styles: [TerminalStyle]) -> TerminalLink? {
        guard lines.indices.contains(row) else { return nil }
        // An OSC 8 hyperlink: the run under the column, and the runs around it with the same target, across rows.
        let runs = lines.enumerated().flatMap { r, line in line.runs.map { (row: r, run: $0) } }
        if let index = runs.firstIndex(where: { $0.row == row && $0.run.column <= column
                                                && column < $0.run.column + $0.run.columns }),
           styles.indices.contains(runs[index].run.style), !styles[runs[index].run.style].link.isEmpty {
            let url = styles[runs[index].run.style].link
            func linked(_ i: Int) -> Bool { styles.indices.contains(runs[i].run.style) && styles[runs[i].run.style].link == url }
            var first = index, last = index
            while first > 0, linked(first - 1) { first -= 1 }
            while last + 1 < runs.count, linked(last + 1) { last += 1 }
            var spans: [TerminalLink.Span] = []
            for (r, run) in runs[first...last] {
                if let lastSpan = spans.last, lastSpan.line == firstLine + r {
                    spans[spans.count - 1].end = run.column + run.columns
                } else {
                    spans.append(TerminalLink.Span(line: firstLine + r, start: run.column, end: run.column + run.columns))
                }
            }
            return TerminalLink(url: url, spans: spans)
        }
        // A URL in the text of the whole wrapped line.
        let text = TerminalSearch.Joined(lines)
        guard let at = text.offset(row: row, column: column) else { return nil }
        for match in pattern.matches(in: text.string as String, range: NSRange(location: 0, length: text.string.length)) {
            let range = trimmed(match.range, in: text.string)
            guard range.length > 0, range.location <= at, at < range.location + range.length else { continue }
            return TerminalLink(url: text.string.substring(with: range), spans: text.spans(of: range, firstLine: firstLine))
        }
        return nil
    }

    /// What ends a path's word: blanks, quotes, brackets, and `|;,=` (`--file=src/a.py`, `a.py,b.py`).
    private static let pathDelimiters = CharacterSet.whitespacesAndNewlines
        .union(CharacterSet(charactersIn: "\"'`<>()[]{}|;,="))

    /// The longest path the host is asked about, in UTF-8 bytes (Linux's PATH_MAX).
    static let maxPathBytes = 4096

    /// The path printed at `column` of `row` of `lines` (the rows of one wrapped line, the first absolute line
    /// `firstLine`), when the word there reads as one.
    static func pathMention(in lines: [TerminalLine], firstLine: Int, row: Int, column: Int) -> TerminalPathMention? {
        guard lines.indices.contains(row) else { return nil }
        let text = TerminalSearch.Joined(lines)
        let s = text.string
        guard let at = text.offset(row: row, column: column) else { return nil }
        func delimiter(_ i: Int) -> Bool {
            guard let scalar = Unicode.Scalar(s.character(at: i)) else { return false } // half of a surrogate pair
            return pathDelimiters.contains(scalar)
        }
        guard !delimiter(at) else { return nil }
        var start = at, end = at + 1
        while start > 0, !delimiter(start - 1) { start -= 1 }
        while end < s.length, !delimiter(end) { end += 1 }
        // Sentence punctuation after it is not part of it (`see src/a.py.`, pytest's `a.py:42:`).
        while end > start, ".,:;!?".utf16.contains(s.character(at: end - 1)) { end -= 1 }
        guard end > start else { return nil }
        let word = s.substring(with: NSRange(location: start, length: end - start))
        // The path, its place and what follows: `:42`, `:42:5`, and a message after a further colon.
        guard let m = word.wholeMatch(of: /(.+?)(?::([0-9]{1,9})(?::([0-9]{1,9}))?)?(?::.*)?/) else { return nil }
        let path = String(m.1)
        guard looksLikePath(path) else { return nil }
        var mention = TerminalPathMention(path: path, line: m.2.flatMap { Int($0) } ?? 0,
                                          column: m.3.flatMap { Int($0) } ?? 0, spans: [])
        // The underline: the path and its place, not a message after them.
        var length = (path as NSString).length
        if let line = m.2 { length += 1 + line.utf16.count }
        if let col = m.3 { length += 1 + col.utf16.count }
        // Places written after the word: `(42,5)` and Python's `", line 42`.
        let after = s.substring(from: start + length)
        if mention.line == 0, start + length == end, let p = after.prefixMatch(of: /\(([0-9]{1,9})(?:, ?([0-9]{1,9}))?\)/) {
            mention.line = Int(p.1) ?? 0
            mention.column = p.2.flatMap { Int($0) } ?? 0
            length += p.0.utf16.count
        } else if mention.line == 0, start > 0, s.character(at: start - 1) == 0x22,
                  let p = after.prefixMatch(of: /", line ([0-9]{1,9})/) {
            mention.line = Int(p.1) ?? 0
        }
        let range = NSRange(location: start, length: length)
        guard range.location <= at, at < range.location + range.length else { return nil } // on the message
        mention.spans = text.spans(of: range, firstLine: firstLine)
        return mention
    }

    /// Whether a word reads as a path: `/` in it, `~` first, or a name with an extension — not an option, a URL, a
    /// number or a version.
    static func looksLikePath(_ word: String) -> Bool {
        guard !word.hasPrefix("-"), !word.contains("://"), word.utf8.count <= maxPathBytes else { return false }
        if word == "~" || word.hasPrefix("~/") || word.contains("/") { return word != "/" && word != "//" }
        // A name with an extension: letters in it, and in the extension (`3.14`, `v1.2` are not names).
        guard let dot = word.lastIndex(of: "."), dot != word.startIndex else { return false }
        let ext = word[word.index(after: dot)...]
        return (1...10).contains(ext.count) && ext.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
            && ext.contains(where: \.isLetter)
    }

    /// The URL without the sentence's punctuation after it, and without a closing bracket it does not open.
    static func trimmed(_ range: NSRange, in text: NSString) -> NSRange {
        var r = range
        func last() -> Character { Character(text.substring(with: NSRange(location: r.location + r.length - 1, length: 1))) }
        func count(_ c: Character) -> Int { text.substring(with: r).filter { $0 == c }.count }
        while r.length > 0 {
            let c = last()
            if ".,;:!?'\"".contains(c) {
                r.length -= 1
            } else if let open: Character = [")": "(", "]": "[", "}": "{"][c], count(c) > count(open) {
                r.length -= 1
            } else {
                break
            }
        }
        return r
    }
}
