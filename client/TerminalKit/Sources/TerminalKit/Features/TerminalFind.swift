//
//  @file        TerminalFind.swift
//  @description Finding text in a terminal (Command-F): the search over the history and the screen (TerminalSearch),
//               and the find bar's state (TerminalFind) — one per window or tab group, owned by the engine's user and
//               shared by its terminals' views, so a search can run over every terminal there (All Tabs) and move from
//               one to another.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-15
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalFind.swift on 2026-10-23. Changed:
//  the engine's user makes a TerminalFind for each window or tab group and gives it to that group's panes
//  (TerminalPaneView), and tells it the group's terminals and how to show one (`terminals`, `showTerminal`); SiliconDesk
//  kept one in each of its window models.
//
//  The model has the whole history (SiliconDesk's PROTOCOL.md §7.3), so finding never asks the emulator. Plain text
//  ignores case and diacritics; a regular expression (the bar's .* button, ICU's syntax) ignores case. A line the
//  terminal wrapped is searched as one line, so a match may run from one row onto the next; a match never spans two
//  lines the program printed. Matches are kept in absolute line numbers (TerminalModel.historyBase + index), so they stay on their text
//  while output scrolls; new output finds again a moment later, not on every frame.
//
//  Direction: a terminal is searched from the bottom up, as what you look for is usually something that went by.
//  Typing selects the most recent match of the terminal the bar is over; Return and Command-G go up (older),
//  Shift-Return and Shift-Command-G down.
//
//  All Tabs (SiliconDesk's Docs/SDTERM-2.md §9.3): the group's terminals, in the order its tabs and panes are, are
//  searched as one list; moving past a terminal's matches goes on into the next one's, and shows its tab as picking it
//  would (`showTerminal`) — its view scrolls to the match when it appears. A terminal's output changing while the bar is
//  open finds again in that terminal only.
//
import Foundation
import Observation

/// A match: the columns [start, end) it covers on each absolute line, top to bottom — two or more when it runs on
/// across a row the terminal wrapped.
struct TerminalMatch: Equatable {
    typealias Span = TerminalLink.Span
    var spans: [Span]
    /// The line it starts on.
    var line: Int { spans[0].line }
}

/// A terminal's matches, oldest first, and their spans by line for drawing.
struct TerminalMatches {
    let matches: [TerminalMatch]
    /// Every span in line order, with the index of its match.
    let rows: [(span: TerminalMatch.Span, match: Int)]

    init(_ matches: [TerminalMatch]) {
        self.matches = matches
        rows = matches.enumerated().flatMap { i, m in m.spans.map { ($0, i) } }.sorted { $0.span.line < $1.span.line }
    }

    /// The spans on absolute line `line`, with their matches' indexes.
    func spans(on line: Int) -> ArraySlice<(span: TerminalMatch.Span, match: Int)> {
        var low = 0, high = rows.count
        while low < high {
            let mid = (low + high) / 2
            if rows[mid].span.line < line { low = mid + 1 } else { high = mid }
        }
        var end = low
        while end < rows.count, rows[end].span.line == line { end += 1 }
        return rows[low..<end]
    }
}

enum TerminalSearch {
    /// The most rows of one wrapped line searched as one (a screen of wrapped output is not one line).
    static let wrappedRows = 64

    /// What a query matches: its text, ignoring case and diacritics, or a regular expression, ignoring case.
    enum Matcher {
        case text(String)
        case pattern(NSRegularExpression)

        /// Throws for a regular expression that cannot be read.
        init(query: String, regex: Bool) throws {
            self = regex ? .pattern(try NSRegularExpression(pattern: query, options: [.caseInsensitive])) : .text(query)
        }

        /// The non-empty ranges it matches in `text`, in order.
        func ranges(in text: NSString) -> [NSRange] {
            let all = NSRange(location: 0, length: text.length)
            switch self {
            case .pattern(let re):
                return re.matches(in: text as String, range: all).map(\.range).filter { $0.length > 0 }
            case .text(let query):
                var out: [NSRange] = []
                var from = 0
                while from < text.length {
                    let found = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                           range: NSRange(location: from, length: text.length - from))
                    guard found.location != NSNotFound, found.length > 0 else { break }
                    out.append(found)
                    from = found.location + found.length
                }
                return out
            }
        }
    }

    /// Every match in the model's lines, oldest first; a line the terminal wrapped is searched whole.
    @MainActor static func matches(_ matcher: Matcher, in model: TerminalModel) -> [TerminalMatch] {
        var out: [TerminalMatch] = []
        var index = 0
        while index < model.lineCount {
            var last = index
            while last + 1 < model.lineCount, last - index < wrappedRows - 1, model.line(last).wrapped { last += 1 }
            let lines = (index...last).map(model.line)
            if lines.contains(where: { !$0.runs.isEmpty }) {
                let text = Joined(lines)
                for range in matcher.ranges(in: text.string) {
                    out.append(TerminalMatch(spans: text.spans(of: range, firstLine: model.historyBase + index)))
                }
            }
            index = last + 1
        }
        return out
    }

    /// The rows of a wrapped line as one text, and back from it to columns.
    struct Joined {
        let texts: [LineText]
        let bases: [Int]
        let string: NSString

        init(_ lines: [TerminalLine]) {
            texts = lines.map(LineText.init)
            var bases: [Int] = []
            let joined = NSMutableString()
            for text in texts {
                bases.append(joined.length)
                joined.append(text.text as String)
            }
            self.bases = bases
            string = joined
        }

        /// Where the cell at `column` of `row` is in the text; nil past the row's text.
        func offset(row: Int, column: Int) -> Int? {
            texts[row].offset(ofColumn: column).map { bases[row] + $0 }
        }

        /// The columns a range of the text covers, one span per row.
        func spans(of range: NSRange, firstLine: Int) -> [TerminalLink.Span] {
            var spans: [TerminalLink.Span] = []
            for (r, text) in texts.enumerated() {
                let own = NSRange(location: bases[r], length: text.text.length)
                let part = NSIntersectionRange(range, own)
                guard part.length > 0 else { continue }
                let (start, end) = text.columns(of: NSRange(location: part.location - bases[r], length: part.length))
                spans.append(TerminalLink.Span(line: firstLine + r, start: start, end: end))
            }
            return spans
        }
    }

    /// A line's text cell by cell: each cell's UTF-16 offset in `text` and its columns [start, end), so a range of
    /// the text maps back to columns (`columns(of:)`).
    struct LineText {
        let text: NSString
        let offsets: [Int]
        let columns: [(Int, Int)]

        init(_ line: TerminalLine) {
            var text = ""
            var offsets: [Int] = []
            var columns: [(Int, Int)] = []
            var utf16 = 0
            var column = 0
            while column < line.usedColumns {
                let cell = line.cell(at: column)
                let glyph = cell.text.isEmpty ? " " : cell.text
                offsets.append(utf16)
                columns.append((cell.column, cell.column + cell.width))
                text += glyph
                utf16 += glyph.utf16.count
                column = cell.column + cell.width
            }
            self.text = text as NSString
            self.offsets = offsets
            self.columns = columns
        }

        /// Where the cell at `column` starts in `text`; nil past the line's text.
        func offset(ofColumn column: Int) -> Int? {
            columns.firstIndex { $0.0 <= column && column < $0.1 }.map { offsets[$0] }
        }

        /// The columns [start, end) a non-empty range of `text` covers.
        func columns(of range: NSRange) -> (Int, Int) {
            let first = TerminalSearch.cellIndex(containing: range.location, offsets: offsets)
            let last = TerminalSearch.cellIndex(containing: range.location + range.length - 1, offsets: offsets)
            return (columns[first].0, columns[last].1)
        }
    }

    /// The column ranges of `query` in one line.
    static func matches(of query: String, in line: TerminalLine) -> [(Int, Int)] {
        let lineText = LineText(line)
        let ns = lineText.text
        var out: [(Int, Int)] = []
        var from = 0
        while from < ns.length {
            let found = ns.range(of: query, options: [.caseInsensitive, .diacriticInsensitive],
                                 range: NSRange(location: from, length: ns.length - from))
            guard found.location != NSNotFound, found.length > 0 else { break }
            out.append(lineText.columns(of: found))
            from = found.location + found.length
        }
        return out
    }

    /// The cell whose text holds UTF-16 offset `offset`.
    static func cellIndex(containing offset: Int, offsets: [Int]) -> Int {
        var low = 0, high = offsets.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if offsets[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }
}

/// The find bar of a window or tab group: what it shows, the matches in the terminals it searches, and the commands it
/// gives their views (TerminalViewCore draws a terminal's matches and scrolls to the current one). The engine's user
/// makes one for each group and gives it to the group's panes.
@MainActor @Observable
public final class TerminalFind {
    /// The bar is open (Find…, TerminalAction.find, opens it in the pane that has the keyboard).
    public internal(set) var shown = false
    var query = ""
    /// The query is a regular expression.
    var regex = false
    /// Every terminal of the window is searched, not only the one the bar is over.
    var allTabs = false
    /// Matches found, and which one is current (0-based), for "3 of 12".
    private(set) var count = 0
    private(set) var current: Int?
    /// Why the query finds nothing: a regular expression that cannot be read.
    private(set) var problem: String?
    /// Bumped to put the keyboard in the find field.
    private(set) var focusRequests = 0
    /// The terminal the bar is over: the one it was opened in, or the current match's.
    private(set) var active: TerminalID?

    /// The group's terminals, in the order of its tabs and panes; set by the engine's user.
    @ObservationIgnored public var terminals: @MainActor () -> [TerminalModel] = { [] }
    /// Shows a terminal: picks its tab (and pane), as the user would; set by the engine's user.
    @ObservationIgnored public var showTerminal: @MainActor (TerminalID) -> Void = { _ in }

    public init() {}

    private final class WeakCore {
        weak var core: TerminalViewCore?
        init(_ core: TerminalViewCore) { self.core = core }
    }

    @ObservationIgnored private var cores: [TerminalID: WeakCore] = [:]
    @ObservationIgnored private var matcher: TerminalSearch.Matcher?
    /// The terminals searched, in order, and their matches.
    @ObservationIgnored private var order: [TerminalID] = []
    @ObservationIgnored private var results: [TerminalID: TerminalMatches] = [:]
    @ObservationIgnored private var observations: [TerminalID: TerminalModel.Observation] = [:]
    @ObservationIgnored private var refindScheduled: Set<TerminalID> = []
    /// A terminal whose view is to scroll to the current match when it appears (its tab was not shown).
    @ObservationIgnored private var pendingReveal: TerminalID?

    /// A terminal view of the window, showing its terminal now: it draws that terminal's matches.
    func attach(_ core: TerminalViewCore) {
        guard let key = core.model?.id else { return }
        cores[key] = WeakCore(core)
        if pendingReveal == key, let match = currentMatch(), match.key == key {
            pendingReveal = nil
            core.reveal(match.match)
        }
    }

    func open(from core: TerminalViewCore) {
        attach(core)
        active = core.model?.id
        shown = true
        focusRequests += 1
        search(keepCurrent: false)
    }

    /// Closes the bar: nothing is highlighted, and the keyboard goes back to the terminal it was over.
    public func close() {
        let core = active.flatMap { cores[$0]?.core }
        shown = false
        search(keepCurrent: false)
        core?.focusView()
    }

    func queryChanged() { search(keepCurrent: false) }

    func optionsChanged() { search(keepCurrent: false) }

    /// `older`: up the history (and back through the terminals); otherwise down. Opens the bar first when it is closed.
    func step(older: Bool, from core: TerminalViewCore) {
        if !shown { open(from: core) }
        step(older: older)
    }

    /// The bar's own up and down.
    func step(older: Bool) {
        guard shown, count > 0 else { return }
        if let i = current {
            current = older ? (i - 1 + count) % count : (i + 1) % count
        } else {
            current = count - 1
        }
        reveal()
    }

    /// A terminal's matches, for its view to draw; nil when it has none or is not searched.
    func matches(for key: TerminalID) -> TerminalMatches? { results[key] }

    /// The index, among `key`'s matches, of the current match when it is there.
    func currentIndex(for key: TerminalID) -> Int? {
        guard let match = currentMatch(), match.key == key else { return nil }
        return match.index
    }

    // MARK: Searching

    private func search(keepCurrent: Bool) {
        let previous = keepCurrent ? currentMatch() : nil
        observations = [:]
        results = [:]
        order = []
        matcher = nil
        problem = nil
        if shown, !query.isEmpty {
            do {
                matcher = try TerminalSearch.Matcher(query: query, regex: regex)
            } catch {
                problem = "Not a regular expression"
            }
        }
        if let matcher {
            let models = terminals().filter { allTabs || $0.id == active }
            for model in models {
                let key = model.id
                order.append(key)
                results[key] = TerminalMatches(TerminalSearch.matches(matcher, in: model))
                observations[key] = model.observe { [weak self] _ in
                    MainActor.assumeIsolated { self?.outputChanged(key) }
                }
            }
        }
        count = order.reduce(0) { $0 + (results[$1]?.matches.count ?? 0) }
        if let previous, let i = globalIndex(previous.key, previous.match) {
            current = i
        } else {
            current = latestInActive()
        }
        reveal()
    }

    /// The most recent match of the terminal the bar is over, else the most recent of all.
    private func latestInActive() -> Int? {
        guard count > 0 else { return nil }
        if let active, let n = results[active]?.matches.count, n > 0, let base = offset(of: active) {
            return base + n - 1
        }
        return count - 1
    }

    /// Output changed in a terminal searched: find again there a moment later (once for a burst of frames).
    private func outputChanged(_ key: TerminalID) {
        guard !refindScheduled.contains(key) else { return }
        refindScheduled.insert(key)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refindScheduled.remove(key)
                self.refind(key)
            }
        }
    }

    private func refind(_ key: TerminalID) {
        guard shown, let matcher, results[key] != nil,
              let model = terminals().first(where: { $0.id == key }) else { return }
        let previous = currentMatch()
        results[key] = TerminalMatches(TerminalSearch.matches(matcher, in: model))
        count = order.reduce(0) { $0 + (results[$1]?.matches.count ?? 0) }
        // The same match when it is still there (output below it), else the most recent.
        if let previous, let i = globalIndex(previous.key, previous.match) {
            current = i
        } else {
            current = latestInActive()
        }
        report()
    }

    // MARK: The current match

    private func offset(of key: TerminalID) -> Int? {
        var base = 0
        for k in order {
            if k == key { return base }
            base += results[k]?.matches.count ?? 0
        }
        return nil
    }

    private func globalIndex(_ key: TerminalID, _ match: TerminalMatch) -> Int? {
        guard let base = offset(of: key), let i = results[key]?.matches.firstIndex(of: match) else { return nil }
        return base + i
    }

    private func currentMatch() -> (key: TerminalID, index: Int, match: TerminalMatch)? {
        guard var i = current else { return nil }
        for key in order {
            let matches = results[key]?.matches ?? []
            if i < matches.count { return (key, i, matches[i]) }
            i -= matches.count
        }
        return nil
    }

    /// Shows the current match: its terminal's tab picked when it is another terminal's, and its view scrolled to it.
    private func reveal() {
        if let match = currentMatch() {
            if match.key != active {
                active = match.key
                showTerminal(match.key)
            }
            if let core = cores[match.key]?.core, core.model?.id == match.key {
                core.reveal(match.match)
            } else {
                pendingReveal = match.key
            }
        }
        report()
    }

    /// Redraws the views that show matches.
    private func report() {
        for weak in cores.values { weak.core?.invalidate(nil) }
    }
}
