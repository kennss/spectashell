//
//  @file        FileSyntax.swift
//  @description The text viewer's colours (Docs/design/03-FILES.md §2): which syntax a host's file is written in —
//               shell, Python, JSON, YAML, a config file or a log — by its name or its first line, and the pieces of it
//               to colour: comments, strings, numbers, keywords, keys, variables, and a log's levels and times.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  A small scanner per syntax, not a parser: it reads the text once, by UTF-16 unit (NSString's and TextKit's ranges),
//  and never backtracks, so an 8 MiB log is scanned off the main thread in a fraction of a second (FileTextModel). What
//  it cannot tell it leaves uncoloured: a wrong colour is worse than none.
//
//  Kinds are coloured from the terminal's own scheme (FileTextColours, the ANSI palette 0-15), so a file reads as the
//  same shell does.
//

import Foundation

/// The syntax a file is written in.
enum FileSyntax: String, Sendable, CaseIterable {
    case shell, python, json, yaml, config, log, dockerfile, plain

    /// Written as a shell is: $ variables, backquotes, names with dashes, strings over lines (a Dockerfile's RUN lines
    /// are shell).
    var isShellLike: Bool { self == .shell || self == .dockerfile }

    /// The syntax of a file named `name` whose text starts with `head` (its first line holds a #! for a script).
    static func of(name: String, head: String = "") -> FileSyntax {
        let lower = name.lowercased()
        let ext = (lower as NSString).pathExtension
        switch ext {
        case "sh", "bash", "zsh", "ksh", "command": return .shell
        case "py", "pyw", "pyi": return .python
        case "json", "jsonl", "geojson", "ipynb": return .json
        case "yaml", "yml": return .yaml
        case "conf", "cfg", "ini", "toml", "env", "properties", "service", "desktop": return .config
        case "log", "out", "err": return .log
        default: break
        }
        if lower == "dockerfile" || lower == "containerfile" || lower.hasPrefix("dockerfile.") || ext == "dockerfile"
            || ext == "containerfile" {
            return .dockerfile // Dockerfile, Dockerfile.jetson, app.dockerfile
        }
        if [".bashrc", ".zshrc", ".profile", ".bash_profile", ".bash_logout", ".zprofile", ".zshenv"].contains(lower) {
            return .shell
        }
        if lower.hasSuffix(".log") || lower.contains(".log.") || lower == "syslog" || lower == "messages" { return .log }
        if lower == ".env" || lower.hasSuffix("config") || lower == "authorized_keys" { return .config }
        let first = head.prefix { $0 != "\n" }
        if first.hasPrefix("#!") {
            if first.contains("python") { return .python }
            if first.contains("sh") { return .shell }
        }
        return .plain
    }

    /// Whether the end of a file in this syntax is what is read first (a log's newest lines).
    var readsFromTheEnd: Bool { self == .log }
}

/// What a piece of text is, for its colour.
enum FileToken: UInt8, Sendable {
    case comment, string, number, keyword, key, variable, error, warning, info, debug, time
}

/// A coloured piece: its UTF-16 range and kind.
struct FileSpan: Sendable, Equatable {
    let location: Int
    let length: Int
    let token: FileToken
}

/// The scanner (see the file's notes).
enum FileHighlighter {
    /// The pieces of `text` (UTF-16 units) to colour in `syntax`, in order.
    static func spans(_ text: [UInt16], syntax: FileSyntax) -> [FileSpan] {
        var s = Scanner(text: text, syntax: syntax)
        switch syntax {
        case .plain: return []
        case .log: s.scanLog()
        default: s.scanCode()
        }
        return s.spans
    }

    static func spans(_ text: String, syntax: FileSyntax) -> [FileSpan] {
        spans(Array(text.utf16), syntax: syntax)
    }

    private static let shellWords: Set<String> = ["if", "then", "else", "elif", "fi", "for", "while", "until", "do",
        "done", "case", "esac", "in", "function", "return", "local", "export", "select", "readonly", "declare", "set",
        "unset", "shift", "exit", "source", "trap", "break", "continue", "eval", "exec"]
    /// A Dockerfile's instructions, a keyword when one starts a line (in any case, as Docker reads them).
    private static let dockerWords: Set<String> = ["FROM", "RUN", "CMD", "LABEL", "MAINTAINER", "EXPOSE", "ENV", "ADD",
        "COPY", "ENTRYPOINT", "VOLUME", "USER", "WORKDIR", "ARG", "ONBUILD", "STOPSIGNAL", "HEALTHCHECK", "SHELL", "AS"]
    private static let pythonWords: Set<String> = ["False", "None", "True", "and", "as", "assert", "async", "await",
        "break", "class", "continue", "def", "del", "elif", "else", "except", "finally", "for", "from", "global", "if",
        "import", "in", "is", "lambda", "nonlocal", "not", "or", "pass", "raise", "return", "try", "while", "with",
        "yield", "match", "case", "self"]
    private static let literalWords: Set<String> = ["true", "false", "null", "yes", "no", "on", "off", "True", "False",
        "Null", "NULL", "TRUE", "FALSE", "~"]

    private struct Scanner {
        let text: [UInt16]
        let syntax: FileSyntax
        var i = 0
        var spans: [FileSpan] = []
        /// At the start of a line, its indentation and a YAML list's "- " passed.
        var lineStart = true

        init(text: [UInt16], syntax: FileSyntax) {
            self.text = text
            self.syntax = syntax
            spans.reserveCapacity(text.count / 16)
        }

        private func at(_ k: Int) -> UInt16 { k >= 0 && k < text.count ? text[k] : 0 }
        private mutating func add(_ from: Int, _ to: Int, _ token: FileToken) {
            if to > from { spans.append(FileSpan(location: from, length: to - from, token: token)) }
        }

        private static func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
        private static func isWordStart(_ c: UInt16) -> Bool { c == 95 || (c >= 65 && c <= 90) || (c >= 97 && c <= 122) }
        private static func isWord(_ c: UInt16) -> Bool { isWordStart(c) || isDigit(c) }
        private static func isSpace(_ c: UInt16) -> Bool { c == 32 || c == 9 }
        private static let newline: UInt16 = 10

        private func word(_ from: Int, _ to: Int) -> String {
            String(decoding: text[from..<to], as: UTF16.self)
        }

        // MARK: Code

        mutating func scanCode() {
            let hashComments = syntax != .json
            while i < text.count {
                let c = text[i]
                if c == Self.newline {
                    lineStart = true
                    i += 1
                    continue
                }
                if Self.isSpace(c) {
                    i += 1
                    continue
                }
                let startsLine = lineStart
                lineStart = false
                // A comment: # at a line's start or after a space (not "$#" or "a#b"); ; in an ini file.
                if hashComments && (c == 35 || (c == 59 && syntax == .config && startsLine))
                    && (i == 0 || Self.isSpace(at(i - 1)) || at(i - 1) == Self.newline) {
                    let from = i
                    while i < text.count && text[i] != Self.newline { i += 1 }
                    add(from, i, .comment)
                    continue
                }
                if startsLine && (syntax == .yaml || syntax == .config), keyAhead() { continue }
                if c == 34 || c == 39 || (c == 96 && syntax.isShellLike) {
                    scanString(quote: c)
                    continue
                }
                if c == 36 && (syntax.isShellLike || syntax == .config) {
                    scanVariable()
                    continue
                }
                if c == 64 && syntax == .python && startsLine {
                    let from = i
                    i += 1
                    while i < text.count && (Self.isWord(text[i]) || text[i] == 46) { i += 1 }
                    add(from, i, .variable)
                    continue
                }
                if (c == 38 || c == 42) && syntax == .yaml && Self.isWordStart(at(i + 1)) {
                    let from = i
                    i += 1
                    while i < text.count && (Self.isWord(text[i]) || text[i] == 45) { i += 1 }
                    add(from, i, .variable)
                    continue
                }
                if Self.isDigit(c) || (c == 45 && Self.isDigit(at(i + 1)) && !Self.isWord(at(i - 1))) {
                    if i > 0 && (Self.isWord(at(i - 1)) || at(i - 1) == 46) {
                        i += 1
                        continue
                    }
                    let from = i
                    i += 1
                    while i < text.count && (Self.isWord(text[i]) || text[i] == 46) { i += 1 }
                    add(from, i, .number)
                    continue
                }
                if Self.isWordStart(c) {
                    let from = i
                    while i < text.count && (Self.isWord(text[i]) || (syntax.isShellLike && text[i] == 45)) { i += 1 }
                    // Part of a longer name (a path, a.b): not a keyword.
                    if from > 0 && (at(from - 1) == 46 || at(from - 1) == 47 || at(from - 1) == 45) { continue }
                    let w = word(from, i)
                    switch syntax {
                    case .shell where FileHighlighter.shellWords.contains(w): add(from, i, .keyword)
                    case .dockerfile where (startsLine && FileHighlighter.dockerWords.contains(w.uppercased())) || w == "AS",
                         .dockerfile where FileHighlighter.shellWords.contains(w):
                        add(from, i, .keyword)
                    case .python where FileHighlighter.pythonWords.contains(w): add(from, i, .keyword)
                    case .json, .yaml, .config:
                        if FileHighlighter.literalWords.contains(w) && !Self.isWord(at(i)) && at(i) != 46 {
                            add(from, i, .keyword)
                        }
                    default: break
                    }
                    continue
                }
                i += 1
            }
        }

        /// A YAML or config key at a line's start: a name followed by ":" and a space or the line's end (YAML), or
        /// "=" (a config file); a YAML list's "- " before it.
        mutating func keyAhead() -> Bool {
            var k = i
            if syntax == .yaml && at(k) == 45 && Self.isSpace(at(k + 1)) {
                k += 2
                while Self.isSpace(at(k)) { k += 1 }
            }
            let from = k
            if at(k) == 91 { // [section]
                guard syntax == .config else { return false }
                while k < text.count && text[k] != 93 && text[k] != Self.newline { k += 1 }
                guard at(k) == 93 else { return false }
                add(from, k + 1, .key)
                i = k + 1
                return true
            }
            while k < text.count {
                let c = text[k]
                if Self.isWord(c) || c == 45 || c == 46 || c == 47 || c == 64 { k += 1 } else { break }
            }
            guard k > from else { return false }
            var end = k
            while Self.isSpace(at(end)) { end += 1 }
            let sep = at(end)
            let isKey = syntax == .yaml
                ? sep == 58 && (Self.isSpace(at(end + 1)) || at(end + 1) == Self.newline || end + 1 >= text.count)
                : sep == 61 || (sep == 58 && Self.isSpace(at(end + 1)))
            guard isKey else { return false }
            add(from, k, .key)
            i = end + 1
            return true
        }

        mutating func scanString(quote: UInt16) {
            let from = i
            // Python's triple quotes run across lines.
            let triple = syntax == .python && at(i + 1) == quote && at(i + 2) == quote
            i += triple ? 3 : 1
            while i < text.count {
                let c = text[i]
                if c == 92 && quote != 39 || (c == 92 && syntax == .python) {
                    i += 2
                    continue
                }
                if triple {
                    if c == quote && at(i + 1) == quote && at(i + 2) == quote {
                        i += 3
                        break
                    }
                } else if c == quote {
                    i += 1
                    break
                } else if c == Self.newline && !syntax.isShellLike {
                    break // an unclosed string ends with its line, so one stray quote colours one line only
                }
                i += 1
            }
            // A JSON string followed by ":" is a key.
            if syntax == .json {
                var k = i
                while Self.isSpace(at(k)) || at(k) == Self.newline { k += 1 }
                if at(k) == 58 {
                    add(from, i, .key)
                    return
                }
            }
            add(from, i, .string)
        }

        mutating func scanVariable() {
            let from = i
            i += 1
            if at(i) == 123 { // ${…}
                while i < text.count && text[i] != 125 && text[i] != Self.newline { i += 1 }
                if at(i) == 125 { i += 1 }
            } else if Self.isWordStart(at(i)) {
                while i < text.count && Self.isWord(text[i]) { i += 1 }
            } else if Self.isDigit(at(i)) || [64, 42, 35, 63, 36, 33, 45].contains(at(i)) { // $1 $@ $* $# $? $$ $! $-
                i += 1
            } else {
                return
            }
            add(from, i, .variable)
        }

        // MARK: Logs

        mutating func scanLog() {
            while i < text.count {
                let c = text[i]
                if c == Self.newline {
                    i += 1
                    lineStart = true
                    continue
                }
                if lineStart, scanSyslogTime() {
                    lineStart = false
                    continue
                }
                lineStart = false
                if Self.isDigit(c) && !Self.isWord(at(i - 1)) && scanTime() { continue }
                if c == 34 {
                    scanString(quote: c)
                    continue
                }
                if Self.isWordStart(c) && (i == 0 || !Self.isWord(at(i - 1))) {
                    let from = i
                    while i < text.count && Self.isWord(text[i]) { i += 1 }
                    // Only a word that may be a level is made a String: most of a log's words are not.
                    if (3...9).contains(i - from), Self.levelInitials.contains(c | 0x20),
                       let level = Self.level(word(from, i)) {
                        add(from, i, level)
                    }
                    continue
                }
                i += 1
            }
        }

        /// The first letters of the level words, lower case.
        private static let levelInitials: Set<UInt16> = Set("efcpwindta".utf16)

        private static func level(_ w: String) -> FileToken? {
            switch w.lowercased() {
            case "error", "err", "fatal", "critical", "crit", "panic", "failed", "failure", "exception", "traceback",
                 "emerg", "alert":
                .error
            case "warn", "warning": .warning
            case "info", "notice": .info
            case "debug", "trace": .debug
            default: nil
            }
        }

        /// Whether `n` digits start at `k`.
        private func digits(at k: Int, _ n: Int) -> Bool {
            (0..<n).allSatisfy { Self.isDigit(at(k + $0)) }
        }

        /// A date or time: 2026-10-24, 2026-10-24T13:20:01.123Z, 2026-10-24 13:20:01+07:00, 13:20:01.
        mutating func scanTime() -> Bool {
            let from = i
            var k = i
            var date = false
            if digits(at: k, 4), at(k + 4) == 45, digits(at: k + 5, 2), at(k + 7) == 45, digits(at: k + 8, 2) {
                date = true
                k += 10
                // Its time, after a T or a space.
                if (at(k) == 84 || at(k) == 32) && digits(at: k + 1, 2) && at(k + 3) == 58 { k += 1 }
            }
            if digits(at: k, 2), at(k + 2) == 58, digits(at: k + 3, 2), at(k + 5) == 58, digits(at: k + 6, 2) {
                k += 8
                if at(k) == 46 || at(k) == 44 { // fractions
                    k += 1
                    while Self.isDigit(at(k)) { k += 1 }
                }
                if at(k) == 90 { k += 1 } // Z
                if (at(k) == 43 || at(k) == 45) && digits(at: k + 1, 2) { // +07:00, -0500
                    k += 3
                    if at(k) == 58 { k += 1 }
                    while Self.isDigit(at(k)) { k += 1 }
                }
            } else if !date {
                return false
            } else {
                k = from + 10
            }
            i = k
            add(from, i, .time)
            return true
        }

        private static let months: Set<String> = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct",
                                                  "Nov", "Dec"]

        /// syslog's "Oct 24 13:20:01" at a line's start.
        mutating func scanSyslogTime() -> Bool {
            guard i + 15 <= text.count, Self.months.contains(word(i, i + 3)), at(i + 3) == 32 else { return false }
            var k = i + 4
            if at(k) == 32 { k += 1 }
            guard Self.isDigit(at(k)) else { return false }
            while Self.isDigit(at(k)) { k += 1 }
            guard at(k) == 32 else { return false }
            let from = i
            i = k + 1
            guard Self.isDigit(at(i)), scanTime() else {
                i = from
                return false
            }
            spans[spans.count - 1] = FileSpan(location: from, length: i - from, token: .time)
            return true
        }
    }
}
