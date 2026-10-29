//
//  @file        TerminalModel.swift
//  @description The views' copy of one terminal: screen rows, history, cursor and modes, kept equal to the engine's
//               emulator by applying the TerminalFrames it makes (SiliconDesk's PROTOCOL.md §7.3). Also extracts text
//               for copying.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/SiliconDeskClient/TerminalModel.swift on 2026-10-23. Changed:
//  a terminal is named by its terminal_id alone (TerminalID; SiliconDesk keyed it by app instance too), and `apply` and
//  `markClosed` are public, since the engine's user feeds the frames (Docs/design/01-DESIGN.md §7.2).
//
//  The views never parse terminal output; the model only applies frames, so after each frame the screen equals the
//  emulator's. Section numbers name SiliconDesk's PROTOCOL.md, whose frames the engine's are (Docs/design/01-DESIGN.md
//  §3.1).
//
//  Lines are stored as the runs the emulator sent (text + style + width), each annotated with its first column, so a
//  line costs about as much as its text. A non-cluster run has one cell per Unicode scalar; a cluster run is one cell.
//  Wide runs take two columns per cell.
//
//  Styles are deduplicated into `styles` (index 0 is the default style); frame-local style numbers are mapped on
//  decoding, so a TerminalRun.style is an index into `styles`.
//
//  Line numbering for selection and scrolling: `historyBase` is the number of history line 0. It grows when lines are
//  dropped from the front and shrinks when older lines are prepended, so `historyBase + i` names history line i for as
//  long as that line exists, and screen row r is `historyBase + history.count + r`.
//
//  A line may carry a shell-integration mark (TerminalMark, PROTOCOL.md §7.7): where a prompt, a command's output or
//  its end begins. TerminalCommands.swift reads the commands from them.
//
//  Views learn about changes through observers (not SwiftUI observation): a frame may change one row of a large
//  screen, and a view redraws exactly what changed.
//

import Foundation

/// Names a terminal: the engine's terminal_id (TerminalFrame.terminal_id), chosen by the engine's user — non-zero, never
/// reused while the engine runs.
public struct TerminalID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UInt64

    public init(_ rawValue: UInt64) {
        self.rawValue = rawValue
    }

    public var description: String { String(rawValue) }
}

public enum TerminalColor: Hashable, Sendable {
    /// 0-255: theme colours 0-15, then the xterm cube and grey ramp.
    case index(UInt8)
    /// 0xRRGGBB.
    case rgb(UInt32)

    init?(_ c: TKTerminalColor, present: Bool) {
        guard present else { return nil }
        switch c.kind {
        case .index(let i): self = .index(UInt8(clamping: i))
        case .rgb(let v): self = .rgb(v & 0xFFFFFF)
        case nil: return nil
        }
    }
}

public struct TerminalStyle: Hashable, Sendable {
    public struct Flags: OptionSet, Hashable, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let bold = Flags(rawValue: 1)
        public static let faint = Flags(rawValue: 2)
        public static let italic = Flags(rawValue: 4)
        public static let blink = Flags(rawValue: 8)
        public static let inverse = Flags(rawValue: 16)
        public static let invisible = Flags(rawValue: 32)
        public static let strikethrough = Flags(rawValue: 64)
        public static let overline = Flags(rawValue: 128)
        /// Text a trigger matched (PROTOCOL.md §7.10), drawn in the find highlight's colour.
        public static let highlight = Flags(rawValue: 256)
    }

    public enum Underline: Int, Sendable {
        case none, single, double, curly, dotted, dashed
    }

    public var foreground: TerminalColor?
    public var background: TerminalColor?
    public var underlineColor: TerminalColor?
    public var flags: Flags = []
    public var underline: Underline = .none
    public var link: String = ""

    public init() {}

    init(_ s: TKTerminalStyle) {
        foreground = TerminalColor(s.foreground, present: s.hasForeground)
        background = TerminalColor(s.background, present: s.hasBackground)
        underlineColor = TerminalColor(s.underlineColor, present: s.hasUnderlineColor)
        flags = Flags(rawValue: s.flags)
        underline = Underline(rawValue: s.underline.rawValue) ?? .none
        link = s.link
    }
}

public struct TerminalRun: Sendable {
    public var text: String
    /// Index into TerminalModel.styles.
    public var style: Int
    public var wide: Bool
    public var cluster: Bool
    /// First column.
    public var column: Int
    /// Number of cells (each one or two columns).
    public var cells: Int

    public var columns: Int { cells * (wide ? 2 : 1) }

    public init(text: String, style: Int, wide: Bool, cluster: Bool, column: Int, cells: Int) {
        self.text = text
        self.style = style
        self.wide = wide
        self.cluster = cluster
        self.column = column
        self.cells = cells
    }
}

/// How a command ended (TerminalCommandEnd on the wire).
public struct TerminalCommandEnd: Equatable, Sendable {
    /// The column its output stopped at, on the line of the mark.
    public var column: Int
    /// nil when the shell did not say.
    public var exitCode: Int?
    /// Seconds; nil when not known.
    public var duration: TimeInterval?

    public init(column: Int, exitCode: Int?, duration: TimeInterval?) {
        self.column = column
        self.exitCode = exitCode
        self.duration = duration
    }
}

/// What shell integration says begins or ends on a line (TerminalMark on the wire).
public struct TerminalMark: Equatable, Sendable {
    /// A prompt starts on the line.
    public var prompt = false
    /// A command's output starts on the line at `outputColumn`; `command` is its command line.
    public var output = false
    public var outputColumn = 0
    public var command = ""
    /// A command ended on the line.
    public var end: TerminalCommandEnd?
    /// With `prompt`: the directory the shell reported as the prompt began, where the command after it runs; "" when
    /// not known or on another host (the views ask about printed paths from it, TerminalViewCore.askPaths).
    public var directory = ""

    public init(prompt: Bool = false, output: Bool = false, outputColumn: Int = 0, command: String = "",
                end: TerminalCommandEnd? = nil, directory: String = "") {
        self.prompt = prompt
        self.output = output
        self.outputColumn = outputColumn
        self.command = command
        self.end = end
        self.directory = directory
    }

    init(_ m: TKTerminalMark) {
        prompt = m.prompt
        directory = m.directory
        output = m.output
        outputColumn = Int(m.outputColumn)
        command = m.command
        if m.hasEnd {
            end = TerminalCommandEnd(column: Int(m.end.column), exitCode: m.end.hasExitCode ? Int(m.end.exitCode) : nil,
                                     duration: m.end.hasDurationMs ? TimeInterval(m.end.durationMs) / 1000 : nil)
        }
    }
}

public struct TerminalLine: Sendable {
    public var runs: [TerminalRun] = []
    public var wrapped = false
    /// Shell integration's mark; nil: none.
    public var mark: TerminalMark?

    public static let blank = TerminalLine()

    public init(runs: [TerminalRun] = [], wrapped: Bool = false, mark: TerminalMark? = nil) {
        self.runs = runs
        self.wrapped = wrapped
        self.mark = mark
    }

    /// Columns covered by runs (later columns are blank in the default style).
    public var usedColumns: Int { runs.last.map { $0.column + $0.columns } ?? 0 }

    /// The cell covering `column`: its text ("" when blank), first column and width in columns.
    public func cell(at column: Int) -> (text: String, column: Int, width: Int) {
        for run in runs where run.column <= column && column < run.column + run.columns {
            let step = run.wide ? 2 : 1
            if run.cluster { return (run.text, run.column, step) }
            let index = (column - run.column) / step
            let scalars = run.text.unicodeScalars
            let scalar = scalars[scalars.index(scalars.startIndex, offsetBy: index)]
            return (String(scalar), run.column + index * step, step)
        }
        return ("", column, 1)
    }

    /// The text of columns [from, to), trailing blanks trimmed. A wide character is included when its first column is
    /// in the range.
    public func text(from: Int = 0, to: Int = .max) -> String {
        var out = ""
        for run in runs where run.column < to && run.column + run.columns > from {
            let step = run.wide ? 2 : 1
            if run.cluster {
                if run.column >= from { out += run.text }
                continue
            }
            var col = run.column
            for scalar in run.text.unicodeScalars {
                if col >= to { break }
                if col >= from { out.unicodeScalars.append(scalar) }
                col += step
            }
        }
        while out.last == " " { out.removeLast() }
        return out
    }
}

public enum TerminalMouseTracking: Sendable {
    case none, press, pressRelease, drag, motion
}

public enum TerminalCursorShape: Sendable {
    case block, underline, bar
}

public struct TerminalCursor: Equatable, Sendable {
    public var column = 0
    public var row = 0
    public var hidden = false
    public var shape: TerminalCursorShape = .block
    public var blink = false
}

/// What one frame changed, for views to redraw only that.
public struct TerminalChange: Sendable {
    /// Everything changed (start over, resize).
    public var all = false
    /// Screen rows replaced, after scrolling.
    public var rows = IndexSet()
    /// Lines the screen moved up.
    public var scrolled = 0
    /// History lines were added at the end (`appended`) or front, or the history was cleared.
    public var appended = 0
    public var historyReshaped = false
    public var bells = 0
    public var cursorChanged = false
}

public struct TerminalFrameError: Error, CustomStringConvertible {
    public let description: String
}

@MainActor
public final class TerminalModel {
    public let id: TerminalID
    public private(set) var columns = 80
    public private(set) var rows = 24
    public private(set) var screen: [TerminalLine] = Array(repeating: .blank, count: 24)
    public private(set) var history: [TerminalLine] = []
    public private(set) var historyLimit = 10_000
    /// The number of history line 0 (see the file notes).
    public private(set) var historyBase = 0
    public private(set) var cursor = TerminalCursor()
    public private(set) var mouseTracking: TerminalMouseTracking = .none
    public private(set) var alternateScreen = false
    /// The terminal no longer exists (TerminalClosed, markClosed).
    public private(set) var closed = false
    /// No frame has arrived yet.
    public private(set) var empty = true
    public private(set) var styles: [TerminalStyle] = [TerminalStyle()]
    /// Sequence number of the last applied frame.
    public private(set) var lastSeq: UInt64 = 0

    private var styleIDs: [TerminalStyle: Int] = [TerminalStyle(): 0]
    private var observers: [UUID: (TerminalChange) -> Void] = [:]
    /// The commands read from the marks (TerminalCommands.swift), until the next frame.
    var commandsCache: [TerminalCommand]?

    public init(id: TerminalID) {
        self.id = id
    }

    // MARK: Observers

    public final class Observation {
        fileprivate var cancel: (() -> Void)?
        deinit { cancel?() }
        public func invalidate() { cancel?(); cancel = nil }
    }

    /// Calls `handler` after every applied frame until the returned token is released.
    public func observe(_ handler: @escaping (TerminalChange) -> Void) -> Observation {
        let id = UUID()
        observers[id] = handler
        let token = Observation()
        token.cancel = { [weak self] in
            // Tokens are released by views on the main thread; anything else hops there.
            if Thread.isMainThread {
                MainActor.assumeIsolated { _ = self?.observers.removeValue(forKey: id) }
            } else {
                Task { @MainActor in _ = self?.observers.removeValue(forKey: id) }
            }
        }
        return token
    }

    // MARK: Lines

    /// Total lines: history then screen.
    public var lineCount: Int { history.count + rows }

    /// Line `index` of history + screen (0 = oldest history line).
    public func line(_ index: Int) -> TerminalLine {
        if index < history.count { return index >= 0 ? history[index] : .blank }
        let row = index - history.count
        return row < screen.count ? screen[row] : .blank
    }

    /// The mark of line `index`, read in place.
    func markOfLine(_ index: Int) -> TerminalMark? {
        if index < history.count { return index >= 0 ? history[index].mark : nil }
        let row = index - history.count
        return row < screen.count ? screen[row].mark : nil
    }

    /// Text of the lines between two positions (line index, column), inclusive of the start and exclusive of the end
    /// column, with line breaks except after wrapped lines.
    public func text(from start: (line: Int, column: Int), to end: (line: Int, column: Int)) -> String {
        guard start.line <= end.line else { return "" }
        var out = ""
        for index in start.line...end.line {
            let l = line(index)
            let from = index == start.line ? start.column : 0
            let to = index == end.line ? end.column : Int.max
            out += l.text(from: from, to: to)
            if index != end.line && !l.wrapped { out += "\n" }
        }
        return out
    }

    // MARK: Frames

    /// The terminal no longer exists (TerminalClosed): the views keep its last screen, without a cursor.
    public func markClosed() {
        closed = true
        notify(TerminalChange(all: true))
    }

    /// Applies a frame (PROTOCOL.md §7.3). Throws for a frame out of sequence (the frames must be started over, a
    /// `start_over` frame) or one naming a row the screen does not have.
    public func apply(_ f: TKTerminalFrame) throws {
        if !f.startOver, f.seq != lastSeq + 1 {
            throw TerminalFrameError(description: "terminal frame \(f.seq) after \(lastSeq)")
        }
        var change = TerminalChange()
        lastSeq = f.seq
        commandsCache = nil
        empty = false
        closed = false

        // 1. Start over.
        if f.startOver {
            history = []
            historyBase = 0
            styles = [TerminalStyle()]
            styleIDs = [TerminalStyle(): 0]
            historyLimit = Int(f.historyLimit > 0 ? f.historyLimit : 10_000)
            screen = []
            change.all = true
        }
        let frameStyles = f.styles.map { intern(TerminalStyle($0)) }

        // 2. History cleared.
        if f.historyCleared {
            historyBase += history.count
            history = []
            change.historyReshaped = true
        }

        // 3. Size.
        let newColumns = Int(f.columns), newRows = Int(f.rows)
        if newColumns != columns || newRows != rows || screen.count != newRows {
            columns = max(1, newColumns)
            rows = max(1, newRows)
            screen = Array(repeating: .blank, count: rows)
            change.all = true
        }

        // 4. Scroll and append.
        let shift = Int(min(f.scrolled, UInt64(rows)))
        if shift > 0 {
            screen.removeFirst(shift)
            screen.append(contentsOf: repeatElement(.blank, count: shift))
            change.scrolled = shift
        }
        if !f.historyAppend.isEmpty {
            history.append(contentsOf: f.historyAppend.map { decode($0, frameStyles) })
            change.appended = f.historyAppend.count
        }

        // 5. Older history.
        if !f.historyPrepend.isEmpty {
            history.insert(contentsOf: f.historyPrepend.map { decode($0, frameStyles) }, at: 0)
            historyBase -= f.historyPrepend.count
            change.historyReshaped = true
        }

        // 6. Rows.
        for row in f.changedRows {
            let index = Int(row.index)
            guard index < rows else { throw TerminalFrameError(description: "row \(index) of \(rows)") }
            screen[index] = decode(row.line, frameStyles)
            change.rows.insert(index)
        }

        // 7. Cursor, modes, bells, history limit.
        let c = f.cursor
        let cursor = TerminalCursor(column: min(Int(c.column), columns - 1), row: min(Int(c.row), rows - 1),
                                    hidden: c.hidden, shape: Self.shape(c.shape), blink: c.blink)
        change.cursorChanged = cursor != self.cursor
        self.cursor = cursor
        mouseTracking = Self.mouse(f.modes.mouse)
        alternateScreen = f.modes.alternateScreen
        change.bells = Int(f.bells)
        if history.count > historyLimit {
            let drop = history.count - historyLimit
            history.removeFirst(drop)
            historyBase += drop
            change.historyReshaped = true
        }
        notify(change)
    }

    private func notify(_ change: TerminalChange) {
        for handler in observers.values { handler(change) }
    }

    private func intern(_ style: TerminalStyle) -> Int {
        if let id = styleIDs[style] { return id }
        let id = styles.count
        styles.append(style)
        styleIDs[style] = id
        return id
    }

    private func decode(_ line: TKTerminalLine, _ frameStyles: [Int]) -> TerminalLine {
        var out = TerminalLine(runs: [], wrapped: line.wrapped, mark: line.hasMark ? TerminalMark(line.mark) : nil)
        out.runs.reserveCapacity(line.runs.count)
        var column = 0
        for run in line.runs {
            let style = run.style == 0 ? 0 : (Int(run.style) <= frameStyles.count ? frameStyles[Int(run.style) - 1] : 0)
            let cells = run.cluster ? 1 : run.text.unicodeScalars.count
            guard cells > 0 else { continue }
            out.runs.append(TerminalRun(text: run.text, style: style, wide: run.wide, cluster: run.cluster,
                                        column: column, cells: cells))
            column += cells * (run.wide ? 2 : 1)
        }
        return out
    }

    private static func shape(_ s: TKTerminalCursorShape) -> TerminalCursorShape {
        switch s {
        case .underline: .underline
        case .bar: .bar
        default: .block
        }
    }

    private static func mouse(_ m: TKTerminalMouseTracking) -> TerminalMouseTracking {
        switch m {
        case .press: .press
        case .pressRelease: .pressRelease
        case .drag: .drag
        case .motion: .motion
        default: .none
        }
    }
}
