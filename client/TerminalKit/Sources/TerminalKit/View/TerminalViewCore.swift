//
//  @file        TerminalViewCore.swift
//  @description Everything a terminal view does that does not depend on AppKit or UIKit: which lines are visible
//               (scrolling through the history), selection and copying, input-method marked text, mapping points to
//               cells, reporting the grid size, turning user actions into TerminalInput, links, the context menu's
//               items, and drawing.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-12-13
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalViewCore.swift on 2026-10-23.
//  Changed: what SiliconDesk's widget and session did is the engine's user's, through the hooks the pane view sets
//  (TerminalPaneView.swift): sending input and sizes, opening links, asking about paths, the key row's menus and the
//  app's own shortcuts. Menus are the platform's (TerminalMenuItem), not Motif's. A link opens one way (`openLink`):
//  SiliconDesk's choice between its own browser and the device's is not taken.
//
//  `scrollOffset` is how many lines the view is scrolled up from the live screen (0 = following output). While
//  scrolled up, new output does not move the view: the offset grows by the lines appended to the history. Where the
//  view is goes to the scroll bar (TerminalScrollState, publishScroll) at every change; without a bar the position is
//  drawn over the text while scrolled up. On the alternate screen the view never scrolls: a full-screen program has
//  no history of its own there, and the main screen's history shown above its screen mixed the two (*Bug fixed*,
//  2026-10-20: a selection dragged past the top of Claude Code's full-screen pane scrolled into the shell's `ls`
//  output above it). Entering it puts the view back at the bottom.
//
//  A scroll gesture moves the text by its points, to the device pixel (`scroll(points:)`, 2026-11-22): the view sits
//  `scrollFraction` points below `scrollOffset`'s line, its rows drawn that much higher and the row under the grid's
//  last showing its top. Until then the points were gathered until they made a line and the text jumped a line at a
//  time: a trackpad, a Magic Mouse and a mouse that scrolls smoothly send a few points an event, so a slow scroll
//  stood still and then stepped, unevenly (Kennt, 2026-11-21: the Mac's scrolling stuttered beside other terminals;
//  his mouse's slow notch came as 1, 2 and 3 points 30 ms apart, a line being more than that). `scrollFraction` is 0
//  at the live screen, so a view following output sits on its lines and `scrollOffset > 0` still means scrolled
//  back. A program tracking the mouse gets whole lines (wheel reports) as before, its glide too (the Mac's momentum
//  events, the iPad's and iPhone's TerminalFling): Kennt, 2026-11-22, kept it so, for Claude Code's full-screen mode
//  tracks the mouse and a long conversation is flicked through there; a program that moves too far on it (vim) is
//  for him to report. Turning back starts the gathered points afresh. A mouse wheel that turns in notches scrolls
//  `linesPerNotch` lines a notch, more as the system accelerates it (`wheel(notches:)`); until then every notch was
//  three lines however fast the wheel turned.
//
//  Selecting (2026-11-23, set beside iTerm2): a triple-click takes the whole line a program printed, every row it was
//  wrapped onto, where it took one row; a drag held past the top or bottom edge keeps scrolling, faster the farther
//  past (`autoscrollTick`), where it scrolled a line for each move of the pointer and stopped while it stood still.
//
//  Paths to host files (TerminalLinks.pathMention) are links once the engine's user says they name a file: a path under
//  the pointer (Command held) or clicked is asked about (askPaths) from the directory of the prompt above its line —
//  where the command that printed it ran — and the answer is kept a while (pathAnswerLife; a path that names nothing,
//  less, since the file may be made). A line under a prompt that has no directory (a shell on another host) has no
//  paths: the files it names are not on the terminal's host. Above the first prompt, or with no shell integration, the
//  terminal's own directory is used ("": the user knows it).
//
//  Positions (selection) are absolute line numbers (TerminalModel.historyBase + index), so they stay on the same text
//  while output scrolls.
//
//  The grid the view reports (TerminalResize) is what fits its bounds minus `inset`; until the emulator applies it,
//  the screen may have a different size: a smaller view shows the bottom rows (where the cursor usually is), a larger
//  one leaves the rest blank.
//
//  Fitting the screen (`fitsScreen`, 2026-10-26): while the terminal watches a shell another client holds, the screen
//  keeps that client's size, which no report of this view's changes (Docs/design/07-TEAMS.md §1). The view then shows
//  the whole screen, scaled down to fit when it is larger (`zoom`), so an iPhone watching a Mac's wide shell sees all
//  of it; its points are mapped through the same scale, so selecting and links work as before. It still reports the
//  grid that fits it, for when the terminal takes the keyboard.
//
//  Input rules (SiliconDesk's PROTOCOL.md §7.5): committed text and special keys go to the emulator; marked text never
//  does. Mouse
//  actions go to the program only while it tracks the mouse (wheel also on the alternate screen); otherwise they
//  select and scroll locally. Holding Shift always selects locally (xterm's convention).
//
//  Text the input method commits stays drawn until the program shows it (`unechoed`, 2026-11-10). Composed text is
//  drawn by the view; committed, it goes to the program and comes back in a frame as the program echoes it. The view
//  stopped drawing it at the commit, so the syllable vanished until the echo came and then reappeared: the last
//  Korean syllable blinked out on Return and Shift-Return (Kennt), where English, never drawn by the view, did not.
//  It is now drawn where it was composed, plain, until a frame moves the cursor past it (each syllable echoed drops
//  off its front), or moves the cursor anywhere else, or after a key, changes the cursor's row (the echo and what the
//  key did, at once); and at most `unechoedLife` with no sign of the echo, for a program that echoes nothing (a
//  password). Text typed while some waits joins it, so it is drawn in order. What is being composed is drawn after
//  it, where the cursor will be.
//

import CoreGraphics
import Foundation
import OSLog
import SwiftUI

/// Debug-level diagnostics of terminal views (not kept on disk unless streamed): focus changes and the grid sizes
/// reported. Logged under the app's own subsystem (its bundle identifier), category TerminalKit.
let terminalLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "TerminalKit", category: "TerminalKit")

/// A selection between two positions; `anchor` is where the drag began.
struct TerminalSelection: Equatable {
    struct Position: Comparable {
        var line: Int // absolute line number
        var column: Int
        static func < (a: Position, b: Position) -> Bool { (a.line, a.column) < (b.line, b.column) }
    }
    enum Granularity { case character, word, line }

    var anchor: Position
    var head: Position
    var granularity: Granularity = .character
}

@MainActor
final class TerminalViewCore {
    var renderer: TerminalRenderer
    var theme: TerminalTheme = TerminalThemes.basicLight
    /// Minimum Contrast's ratio (TerminalContrast.swift); 1 is off.
    var minimumContrast = TerminalContrast.defaultMinimum {
        didSet { renderer.minimumContrast = minimumContrast }
    }
    /// Option acts as Meta: with a character key it sends Alt (TerminalPreferences).
    var optionAsMeta = false
    /// What the bell does (TerminalPreferences).
    var bell = TerminalBell.default
    /// Plays the device's alert sound (the view sets it; nothing on a device without one).
    var playAlertSound: () -> Void = {}
    private var lastBeep = Date.distantPast
    /// The group's find bar (TerminalFind.swift); nil until the pane configures the view, or when it has none.
    weak var find: TerminalFind?
    /// Puts the keyboard back in the terminal view (after the find bar closes).
    var focusView: () -> Void = {}
    /// The view took (true) or gave up the keyboard; the pane tells the engine's user.
    var focusChanged: (Bool) -> Void = { _ in }
    /// The items of the key row's menu buttons, Snippets and Hosts (TerminalKeyRow.swift); the engine's user's.
    var rowMenu: @MainActor (TerminalRowKey) -> [TerminalMenuItem] = { _ in [] }
    /// What a menu button of the key row does instead of opening its menu, when the engine's user gives it a view of its
    /// own (TerminalHooks.openSnippets); nil: the menu.
    var rowOpens: @MainActor (TerminalRowKey) -> (@MainActor () -> Void)? = { _ in nil }
    /// Whether a key is one of the app's own shortcuts, by its Latin character and the modifiers held: the iPad's and
    /// iPhone's view passes it on to the app's key commands instead of sending it to the program (sdterm's snippets
    /// are Control-Option-1 … 9, keys a terminal would otherwise take).
    var isAppShortcut: @MainActor (_ key: String, _ modifiers: EventModifiers) -> Bool = { _, _ in false }
    /// Opens a link (TerminalLinks.swift).
    var openLink: (TerminalLinkTarget) -> Void = { _ in }
    /// Asks the engine's user which printed paths name files on the terminal's host, relative ones from a directory (""
    /// the terminal's): each one's absolute path or "", in order; nil when no answer will come.
    var askPaths: (_ directory: String, _ paths: [String], _ answer: @escaping @MainActor ([String]?) -> Void) -> Void
        = { _, _, answer in answer(nil) }
    /// The link under the pointer changed after the pointer stopped (a path's answer came): the view updates its
    /// pointer.
    var hoverChanged: () -> Void = {}
    /// The link under the pointer while Command is held, underlined.
    private(set) var hoveredLink: TerminalLink?
    /// Where the pointer is while Command is held, to look again when a path's answer comes.
    private var hoverPoint: CGPoint?
    /// The answers about printed paths, by directory and path (pathKey): the file, or nil for none.
    private var pathAnswers: [String: (file: String?, at: Date)] = [:]
    private var pathsAsked: Set<String> = []
    /// A path clicked before its answer came: opened when it names a file.
    private var openWhenAnswered: (key: String, mention: TerminalPathMention)?
    let inset = TerminalGrid.inset

    private(set) var model: TerminalModel?
    private var observation: TerminalModel.Observation?
    /// Set here and by moving between prompts (TerminalPrompts.swift); the scroll bar hears of every change.
    var scrollOffset = 0 {
        didSet {
            // Back at the live screen, the view sits on its lines.
            if scrollOffset == 0 { scrollFraction = 0 }
            if scrollOffset != oldValue { publishScroll() }
        }
    }
    /// Points the text is drawn above where `scrollOffset` puts it, towards the live screen: 0 ..< cellHeight, on whole
    /// device pixels; 0 at the live screen (see the notes). Moving to a line (a prompt, a match, the scroll bar) sets it
    /// to 0, so that line is at the top.
    var scrollFraction: CGFloat = 0
    /// What a scroll gesture moved less than a device pixel, kept for the next one.
    private var scrollResidue: CGFloat = 0
    /// Where the view is scrolled, for the scroll bar (TerminalScrollBar.swift); nil: none listens.
    var scrollState: TerminalScrollState? {
        didSet {
            guard scrollState !== oldValue else { return }
            scrollState?.scrollBy = { [weak self] lines in self?.scroll(lines: lines) }
            scrollState?.scrollTo = { [weak self] top in self?.scrollTo(top: top) }
            publishScroll()
        }
    }
    /// Draws the scroll position over the text while scrolled back: only when no scroll bar shows it.
    var drawsScrollPosition = true
    /// The prompt last moved to (an absolute line), while the view stays there (TerminalPrompts.swift).
    var jumpedPrompt: Int?
    var selection: TerminalSelection?
    private(set) var markedText = ""
    /// Committed text the program has not shown yet, drawn where it was composed (see the notes).
    private(set) var unechoed: Unechoed?
    var focused = false
    private(set) var bellUntil: Date?
    private var wheelRemainder: CGFloat = 0
    private var lastReported: (columns: Int, rows: Int)?
    private var lastCursorRow = 0
    /// The zoom the screen was last drawn at (fitsScreen).
    private var drawnZoom: CGFloat = 1
    private(set) var bounds: CGSize = .zero

    /// Redraw: nil = everything.
    var invalidate: (CGRect?) -> Void = { _ in }
    var send: (TKTerminalInput.OneOf_Kind) -> Void = { _ in }
    var reportSize: (Int, Int) -> Void = { _, _ in }

    init(fontSize: CGFloat, scale: CGFloat) {
        // The default typeface, as TerminalGrid sizes a view, until the pane sets the settings' (setFont).
        renderer = TerminalRenderer(fontSize: fontSize, scale: scale, typeface: TerminalTypeface())
    }

    // MARK: Binding

    func bind(_ model: TerminalModel?) {
        guard model !== self.model else { return }
        self.model = model
        scrollOffset = 0
        jumpedPrompt = nil
        selection = nil
        lastReported = nil
        forgetUnechoed()
        observation = model?.observe { [weak self] change in self?.modelChanged(change) }
        if model != nil { reportGrid() }
        publishScroll()
        invalidate(nil)
    }

    /// Draws with `typeface` at `size` (the device's terminal font and how it is set; the current one when nil).
    func setFont(size: CGFloat, scale: CGFloat, typeface: TerminalTypeface? = nil) {
        let typeface = typeface ?? renderer.typeface
        guard size != renderer.fontSize || typeface != renderer.typeface || abs(scale - lastScale) > 0.01 else {
            return
        }
        lastScale = scale
        renderer = TerminalRenderer(fontSize: size, scale: scale, typeface: typeface)
        renderer.minimumContrast = minimumContrast
        // Points within a line of the old size: the view goes to its line's top.
        scrollFraction = 0
        scrollResidue = 0
        reportGrid()
        publishScroll()
        invalidate(nil)
    }
    private var lastScale: CGFloat = 0

    func setBounds(_ size: CGSize) {
        guard size != bounds else { return }
        bounds = size
        reportGrid()
        publishScroll()
        invalidate(nil)
    }

    private func modelChanged(_ change: TerminalChange) {
        guard let model else { return }
        if unechoed != nil { followEcho(change, cursor: model.cursor) }
        if model.alternateScreen {
            if scrollOffset != 0 { scrollOffset = 0 }
            jumpedPrompt = nil
        } else if scrollOffset > 0 {
            scrollOffset = min(scrollOffset + change.appended, model.history.count)
        }
        publishScroll()
        let flashes = change.bells > 0 && ring()
        // A screen of another size, fitted, is drawn at another scale: all of it again.
        let z = zoom, rescaled = z != drawnZoom
        drawnZoom = z
        if change.all || change.scrolled > 0 || change.historyReshaped || scrollOffset > 0 || flashes || rescaled {
            invalidate(nil)
            return
        }
        var rows = change.rows
        rows.insert(lastCursorRow)
        rows.insert(model.cursor.row)
        lastCursorRow = model.cursor.row
        for row in rows {
            if let rect = rectForScreenRow(row) { invalidate(rect) }
        }
    }

    // MARK: Geometry

    /// The grid that fits the view: what it reports.
    var grid: (columns: Int, rows: Int) {
        let w = bounds.width - 2 * inset, h = bounds.height - 2 * inset
        // A cell of a third of a point (scale 3) is not exact in binary: 60 cells' width divided back gave 59.999…, so
        // a thousandth of a cell is allowed (TerminalGrid sizes a view to exactly so many cells).
        func count(_ length: CGFloat, _ cell: CGFloat) -> Int { max(1, Int(length / cell + 0.001)) }
        return (count(w, renderer.cellWidth), count(h, renderer.cellHeight))
    }

    /// Shows the whole screen, scaled down to fit when it is larger than the view (see the file notes).
    var fitsScreen = false {
        didSet {
            guard fitsScreen != oldValue else { return }
            publishScroll()
            invalidate(nil)
        }
    }

    /// How much the text is scaled to show the whole screen (fitsScreen): at most 1; 1 when not fitting. The inset is
    /// scaled with the text, as it is drawn, so the screen and its inset fill the view.
    var zoom: CGFloat {
        guard fitsScreen, let model, model.columns > 0, model.rows > 0, bounds.width > 0, bounds.height > 0 else { return 1 }
        let w = bounds.width / (CGFloat(model.columns) * renderer.cellWidth + 2 * inset)
        let h = bounds.height / (CGFloat(model.rows) * renderer.cellHeight + 2 * inset)
        return max(0.05, min(1, w, h))
    }

    /// The cells the view shows: the grid that fits it, or, fitting the screen, at least the screen's, at the zoom.
    var shown: (columns: Int, rows: Int) {
        guard fitsScreen, let model else { return grid }
        let z = zoom
        let w = bounds.width / z - 2 * inset, h = bounds.height / z - 2 * inset
        return (max(model.columns, Int(w / renderer.cellWidth)), max(model.rows, Int(h / renderer.cellHeight)))
    }

    /// A point of the view in the text's own space, which the zoom scales.
    private func unzoomed(_ point: CGPoint) -> CGPoint {
        let z = zoom
        return z == 1 ? point : CGPoint(x: point.x / z, y: point.y / z)
    }

    /// A rect of the text's own space in the view.
    private func zoomed(_ rect: CGRect) -> CGRect {
        let z = zoom
        return z == 1 ? rect : CGRect(x: rect.minX * z, y: rect.minY * z, width: rect.width * z, height: rect.height * z)
    }

    private func reportGrid() {
        guard model != nil, bounds.width > 0, bounds.height > 0 else { return }
        let g = grid
        if let last = lastReported, last == g { return }
        lastReported = g
        terminalLog.debug("terminal \(self.model?.id.rawValue ?? 0) reports \(g.columns)x\(g.rows) bounds \(self.bounds.width)x\(self.bounds.height)")
        reportSize(g.columns, g.rows)
    }

    /// Combined line index (history + screen) of the top visible row.
    var topLine: Int {
        guard let model else { return 0 }
        let rowsShown = shown.rows
        let screenTop = model.history.count + max(0, model.rows - rowsShown)
        return model.alternateScreen ? screenTop : max(0, screenTop - scrollOffset)
    }

    private func rectForScreenRow(_ row: Int) -> CGRect? {
        guard let model else { return nil }
        let viewRow = model.history.count + row - topLine
        guard viewRow >= 0, viewRow < shown.rows + 1 else { return nil }
        let rect = zoomed(CGRect(x: 0, y: rowY(viewRow), width: 0, height: renderer.cellHeight))
        return CGRect(x: 0, y: rect.minY, width: bounds.width, height: rect.height)
    }

    /// The top of a row of the view, in the text's own space: the rows sit `scrollFraction` above their lines. This
    /// and `viewRow(at:)` are the only ways between rows and points: drawing, hitting, the cursor and invalidating all
    /// use them, so none can be off by the fraction.
    func rowY(_ viewRow: Int) -> CGFloat {
        inset + CGFloat(viewRow) * renderer.cellHeight - scrollFraction
    }

    /// The row of the view at `y`, in the text's own space (rowY's inverse). A third of a point (scale 3) is not exact
    /// in binary, so a row's own top divided back came out a hair above it, in the row before: a thousandth of a cell
    /// is allowed, far less than a pixel (as `grid`).
    func viewRow(at y: CGFloat) -> Int {
        Int(floor((y - inset + scrollFraction) / renderer.cellHeight + 0.001))
    }

    /// The cell under a point: absolute line and column, clamped to the text area.
    func position(at point: CGPoint) -> TerminalSelection.Position {
        let point = unzoomed(point)
        let g = shown
        let column = max(0, min(Int((point.x - inset) / renderer.cellWidth), g.columns))
        let row = viewRow(at: point.y)
        return .init(line: (model?.historyBase ?? 0) + topLine + row, column: column)
    }

    /// The screen cell under a point (for mouse reports), or nil outside the screen.
    func screenCell(at point: CGPoint) -> (column: Int, row: Int)? {
        guard let model else { return nil }
        let point = unzoomed(point)
        let column = Int((point.x - inset) / renderer.cellWidth)
        let viewRow = self.viewRow(at: point.y)
        let row = topLine + viewRow - model.history.count
        guard column >= 0, column < model.columns, row >= 0, row < model.rows else { return nil }
        return (column, row)
    }

    /// Where the input method's candidate window should appear: the cursor cell, in view coordinates.
    var cursorRect: CGRect {
        guard let model else { return CGRect(x: inset, y: inset, width: renderer.cellWidth, height: renderer.cellHeight) }
        let viewRow = model.history.count + model.cursor.row - topLine
        // After the committed text still drawn there (unechoed): where the composing text is.
        let column = model.cursor.column + (unechoed.map { TerminalWidth.of($0.text) } ?? 0)
        return zoomed(CGRect(x: inset + CGFloat(column) * renderer.cellWidth, y: rowY(viewRow),
                             width: renderer.cellWidth, height: renderer.cellHeight))
    }

    // MARK: Scrolling

    /// Whether wheel and drag actions go to the program instead of scrolling and selecting.
    var programWantsMouse: Bool { (model?.mouseTracking ?? .none) != .none }

    /// Whether a pointer's press, drag or release goes to the program: only while it tracks the mouse, and never with
    /// Shift held — Shift always selects locally (xterm's convention), with the Mac's mouse and an iPad's trackpad or
    /// mouse alike. Touch has no Shift and does not ask.
    func pointerGoesToProgram(shiftHeld: Bool) -> Bool { programWantsMouse && !shiftHeld }

    /// Scrolls the history by `delta` lines (positive = towards older lines).
    func scroll(lines delta: Int) {
        guard let model, delta != 0, !model.alternateScreen else { return }
        jumpedPrompt = nil
        scrollState?.movedAt = Date()
        let offset = max(0, min(scrollOffset + delta, model.history.count))
        if offset != scrollOffset {
            scrollOffset = offset
            invalidate(nil)
        }
    }

    /// Scrolls so that line `top` (history then screen) is at the view's top, as far as there is history (the scroll
    /// bar's slider).
    func scrollTo(top: Int) {
        guard let model, !model.alternateScreen else { return }
        let liveTop = model.history.count + max(0, model.rows - shown.rows)
        let offset = max(0, min(liveTop - top, model.history.count))
        jumpedPrompt = nil
        scrollState?.movedAt = Date()
        if offset != scrollOffset || scrollFraction != 0 {
            scrollOffset = offset
            scrollFraction = 0
            invalidate(nil)
        }
    }

    /// Tells the scroll bar where the view is (a no-op when nothing changed, so it costs nothing per frame).
    func publishScroll() {
        guard let state = scrollState else { return }
        let rows = shown.rows
        let liveTop = model.map { $0.history.count + max(0, $0.rows - rows) } ?? 0
        let top = model == nil ? 0 : topLine
        let alternate = model?.alternateScreen ?? false
        if state.rows != rows { state.rows = rows }
        if state.liveTop != liveTop { state.liveTop = liveTop }
        if state.top != top { state.top = top }
        if state.alternate != alternate { state.alternate = alternate }
    }

    func scrollToBottom() {
        jumpedPrompt = nil
        if scrollOffset != 0 {
            scrollOffset = 0
            invalidate(nil)
        }
    }

    /// A scroll gesture of `points` (positive = content moves down, i.e. towards older lines) at `point`: a trackpad's,
    /// a finger's, a mouse's that scrolls smoothly. Goes to the program when it tracks the mouse or is on the alternate
    /// screen, a wheel report for each line's worth; otherwise scrolls the history by the points themselves.
    func wheel(points: CGFloat, at point: CGPoint, modifiers: UInt32) {
        guard let model else { return }
        guard programWantsMouse || model.alternateScreen else {
            scroll(points: points)
            return
        }
        // Turning back starts afresh: what was gathered the other way would swallow the first line of it.
        if wheelRemainder != 0, (wheelRemainder < 0) != (points < 0) { wheelRemainder = 0 }
        wheelRemainder += points
        let lines = Int(wheelRemainder / renderer.cellHeight)
        wheelRemainder -= CGFloat(lines) * renderer.cellHeight
        guard lines != 0 else { return }
        let cell = screenCell(at: point) ?? (0, 0)
        for _ in 0..<abs(lines) {
            sendMouse(lines > 0 ? .wheelUp : .wheelDown, button: .unspecified, cell: cell, modifiers: modifiers)
        }
    }

    /// Lines a mouse wheel's notch scrolls, as in most terminals.
    static let linesPerNotch = 3

    /// A mouse wheel that turns in notches: `notches` as the system gives them (positive = towards older lines), more
    /// for each notch the faster the wheel turns (its acceleration). Each is `linesPerNotch` lines, and a notch never
    /// scrolls less than one, however small the value it comes with.
    func wheel(notches: CGFloat, at point: CGPoint, modifiers: UInt32) {
        guard notches != 0 else { return }
        let lines = (notches < 0 ? -1 : 1) * max(1, abs(notches)) * CGFloat(Self.linesPerNotch)
        wheel(points: lines * renderer.cellHeight, at: point, modifiers: modifiers)
    }

    /// Scrolls the history by `points` (positive = towards older lines): the text moves by them, to the device pixel,
    /// not a line at a time (see the notes). What is less than a pixel waits for the next gesture.
    func scroll(points: CGFloat) {
        guard let model, points != 0, !model.alternateScreen else { return }
        let height = renderer.cellHeight
        let pixel = renderer.pixel
        // Where the view is, in points above the live screen, and where the gesture takes it.
        let from = CGFloat(scrollOffset) * height - scrollFraction
        let wanted = from + points + scrollResidue
        let to = max(0, min(wanted, CGFloat(model.history.count) * height))
        let snapped = (to / pixel).rounded() * pixel
        // Past either end nothing is kept: turning back moves at once.
        scrollResidue = to == wanted ? to - snapped : 0
        guard snapped != from else { return }
        jumpedPrompt = nil
        scrollState?.movedAt = Date()
        // The line above the view's top, and how far the text is drawn above it; a hair under a line is that line.
        var lines = Int((snapped / height).rounded(.up))
        var fraction = CGFloat(lines) * height - snapped
        if fraction > height - pixel / 2 {
            lines -= 1
            fraction = 0
        }
        scrollOffset = lines
        scrollFraction = lines == 0 ? 0 : max(0, fraction)
        publishScroll()
        invalidate(nil)
    }

    // MARK: Selection

    func beginSelection(at point: CGPoint, granularity: TerminalSelection.Granularity) {
        let p = position(at: point)
        selection = TerminalSelection(anchor: p, head: p, granularity: granularity)
        invalidate(nil)
    }

    func extendSelection(to point: CGPoint) {
        guard selection != nil else { return }
        dragPoint = point
        if autoscrollLines(at: point) != 0 {
            // Past the top or bottom edge: the view scrolls now, and on while the pointer stays there (endDrag stops it).
            if autoscrollTimer == nil {
                autoscrollTick()
                autoscrollTimer = Timer.scheduledTimer(withTimeInterval: Self.autoscrollInterval, repeats: true) {
                    [weak self] _ in MainActor.assumeIsolated { self?.autoscrollTick() }
                }
            }
            return
        }
        stopAutoscroll()
        selection?.head = position(at: point)
        invalidate(nil)
    }

    /// A drag that selects ended (or was cancelled): the scrolling past an edge stops.
    func endDrag() {
        stopAutoscroll()
    }

    /// How often a drag held past an edge scrolls, and how many lines a step at most.
    static let autoscrollInterval: TimeInterval = 0.05
    static let autoscrollMaxLines = 8
    /// Scrolls while a selecting drag is held past an edge (extendSelection); nil otherwise.
    private var autoscrollTimer: Timer?
    /// Where the selecting drag is.
    private var dragPoint = CGPoint.zero
    var isAutoscrolling: Bool { autoscrollTimer != nil }

    /// The lines a step of a drag at `point` scrolls: up (positive) past the top edge, down past the bottom, one more
    /// for each line's height farther past, so the farther the pointer the faster; 0 inside.
    func autoscrollLines(at point: CGPoint) -> Int {
        let h = renderer.cellHeight
        if point.y < inset {
            return min(Self.autoscrollMaxLines, 1 + Int((inset - point.y) / h))
        }
        if point.y > bounds.height - inset {
            return -min(Self.autoscrollMaxLines, 1 + Int((point.y - (bounds.height - inset)) / h))
        }
        return 0
    }

    /// A step of the scrolling past an edge: the view scrolls, and the selection reaches the row shown at that edge
    /// (never a line above the history's first or below the screen's last).
    func autoscrollTick() {
        let lines = autoscrollLines(at: dragPoint)
        guard selection != nil, lines != 0 else {
            stopAutoscroll()
            return
        }
        scroll(lines: lines)
        let y = min(max(dragPoint.y, inset), bounds.height - inset - 1)
        selection?.head = position(at: CGPoint(x: dragPoint.x, y: y))
        invalidate(nil)
    }

    private func stopAutoscroll() {
        autoscrollTimer?.invalidate()
        autoscrollTimer = nil
    }

    func clearSelection() {
        if selection != nil {
            selection = nil
            invalidate(nil)
        }
    }

    /// Clear to Start (Command-K): the engine erases the history and the screen above the cursor's line, which moves
    /// to the top, and tells the views as a cleared history; the view goes back to following output.
    func clearToStart() {
        clearSelection()
        scrollToBottom()
        send(.clear(true))
    }

    func selectAll() {
        guard let model else { return }
        let last = model.historyBase + model.lineCount - 1
        selection = TerminalSelection(anchor: .init(line: model.historyBase, column: 0),
                                      head: .init(line: last, column: model.columns))
        invalidate(nil)
    }

    /// The selection's range expanded to its granularity: [start, end) in (absolute line, column).
    func selectedRange() -> (start: TerminalSelection.Position, end: TerminalSelection.Position)? {
        guard let selection, let model else { return nil }
        var start = min(selection.anchor, selection.head)
        var end = max(selection.anchor, selection.head)
        switch selection.granularity {
        case .character:
            if start == end { return nil }
        case .line:
            // The whole line a program printed, every row the terminal wrapped it onto (iTerm2's and macOS
            // Terminal's triple-click; it took one row, Kennt 2026-11-23).
            var first = start.line, last = end.line
            let lastLine = model.historyBase + model.lineCount - 1
            while first > model.historyBase, model.line(first - 1 - model.historyBase).wrapped { first -= 1 }
            while last < lastLine, model.line(last - model.historyBase).wrapped { last += 1 }
            start = .init(line: first, column: 0)
            end = .init(line: last, column: model.columns)
        case .word:
            start.column = wordBoundary(line: start.line, column: start.column, forward: false)
            end.column = wordBoundary(line: end.line, column: end.column, forward: true)
        }
        return (start, end)
    }

    /// The first column of the word at `column` (or the column after it, going forward). Words are letters, digits
    /// and the characters common in paths and addresses, so a double-click selects a whole path or URL.
    private func wordBoundary(line: Int, column: Int, forward: Bool) -> Int {
        guard let model else { return column }
        let l = model.line(line - model.historyBase)
        func isWord(_ text: String) -> Bool {
            guard let s = text.unicodeScalars.first else { return false }
            return s.properties.isAlphabetic || s.properties.numericType != nil
                || "-_./~:@%+#=?&".unicodeScalars.contains(s)
        }
        let here = l.cell(at: column)
        guard isWord(here.text) else { return forward ? here.column + here.width : here.column }
        if forward {
            var c = here.column + here.width
            while c < model.columns {
                let next = l.cell(at: c)
                guard isWord(next.text) else { break }
                c = next.column + next.width
            }
            return c
        }
        var c = here.column
        while c > 0 {
            let previous = l.cell(at: c - 1)
            guard isWord(previous.text) else { break }
            c = previous.column
        }
        return c
    }

    func selectedText() -> String? {
        guard let model, let range = selectedRange() else { return nil }
        let text = model.text(from: (range.start.line - model.historyBase, range.start.column),
                              to: (range.end.line - model.historyBase, range.end.column))
        return text.isEmpty ? nil : text
    }

    // MARK: Marked text (input methods)

    var hasMarkedText: Bool { !markedText.isEmpty }

    func setMarkedText(_ text: String) {
        markedText = text
        invalidate(nil)
    }

    /// Ends composition, sending what was composed (the input method's "accept as typed").
    func commitMarkedText() {
        guard !markedText.isEmpty else { return }
        insertText(markedText)
    }

    func discardMarkedText() {
        if !markedText.isEmpty {
            markedText = ""
            invalidate(nil)
        }
    }

    // MARK: Committed text, until the program shows it

    /// Text the input method committed, drawn from `start` until the program's echo is on the screen (see the notes).
    struct Unechoed {
        var text: String
        /// The cursor's cell when it was committed: where the program will show it.
        var start: (column: Int, row: Int)
        /// A key or a paste went after it: its echo may come with their effect, in the same frame.
        var keysAfter = false
    }

    /// The longest committed text is drawn with no sign of its echo — none of it echoed, nothing more typed: a program
    /// that echoes nothing (a password prompt) leaves the screen as it was.
    static let unechoedLife: TimeInterval = 1
    /// Counts the waits' deadlines, so that only the latest ends the wait.
    private var unechoedDeadline = 0

    /// What the view draws at the cursor: the committed text waiting for its echo, then what is being composed.
    var shownInput: String { (unechoed?.text ?? "") + markedText }

    /// Keeps `text`, just sent, drawn until it is echoed.
    private func awaitEcho(_ text: String) {
        guard let model else { return }
        if var waiting = unechoed, !waiting.keysAfter {
            waiting.text += text
            unechoed = waiting
        } else {
            unechoed = Unechoed(text: text, start: (model.cursor.column, model.cursor.row))
        }
        extendUnechoed()
    }

    /// Ends the wait `unechoedLife` from now, unless it moves on before.
    private func extendUnechoed() {
        unechoedDeadline += 1
        let deadline = unechoedDeadline
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.unechoedLife) { [weak self] in
            guard let self, self.unechoedDeadline == deadline else { return }
            self.forgetUnechoed()
        }
    }

    /// A frame came: drops what it echoed (see the notes).
    private func followEcho(_ change: TerminalChange, cursor: TerminalCursor) {
        guard var waiting = unechoed else { return }
        let moved = cursor.column != waiting.start.column || cursor.row != waiting.start.row
        if waiting.keysAfter {
            if moved || change.all || change.scrolled > 0 || change.rows.contains(waiting.start.row) {
                forgetUnechoed()
            }
            return
        }
        guard moved else { return }
        // The cursor after a whole number of the waiting characters: those were echoed.
        var width = 0
        for (i, ch) in waiting.text.enumerated() {
            width += TerminalWidth.of(String(ch))
            if cursor.row == waiting.start.row, cursor.column == waiting.start.column + width {
                let rest = String(waiting.text.dropFirst(i + 1))
                if rest.isEmpty {
                    forgetUnechoed()
                } else {
                    waiting.text = rest
                    waiting.start = (cursor.column, cursor.row)
                    unechoed = waiting
                    extendUnechoed()
                }
                return
            }
        }
        forgetUnechoed()
    }

    private func forgetUnechoed() {
        guard unechoed != nil else { return }
        unechoed = nil
        invalidate(nil)
    }

    // MARK: Input

    /// Sends text typed or committed. `replacingComposition`: it is what a composition the view drew became, though
    /// the marked text may be gone already (TerminalNSView holds what a key commits until the key ends).
    func insertText(_ text: String, replacingComposition: Bool = false) {
        guard !text.isEmpty else { return }
        // Text that replaces what the view drew, or follows text still waiting, is drawn until echoed.
        let drawn = replacingComposition || !markedText.isEmpty || unechoed?.keysAfter == false
        markedText = ""
        scrollToBottom()
        clearSelection()
        // Line breaks from text input (software keyboards) are the Return key.
        var buffer = ""
        for ch in text {
            if ch == "\n" || ch == "\r" || ch == "\r\n" {
                if !buffer.isEmpty { send(.text(buffer)); buffer = "" }
                sendKey(.enter, modifiers: 0)
            } else {
                buffer.append(ch)
            }
        }
        if !buffer.isEmpty {
            send(.text(buffer))
            if drawn, !text.contains(where: { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }) { awaitEcho(buffer) }
        }
        invalidate(nil)
    }

    func sendKey(_ code: TKTerminalKeyCode, modifiers: UInt32, text: String = "") {
        scrollToBottom()
        unechoed?.keysAfter = true
        send(.key(TKTerminalKey.with {
            $0.code = code
            $0.modifiers = modifiers
            $0.text = text
        }))
    }

    func paste(_ text: String) {
        guard !text.isEmpty else { return }
        TerminalPasteHistory.shared.add(text)
        scrollToBottom()
        unechoed?.keysAfter = true
        send(.paste(text))
    }

    /// Puts text on the device's clipboard (the view sets it: the platform's pasteboard).
    var writeClipboard: (String) -> Void = { _ in }

    /// Copies text from this terminal: onto the clipboard, and into the paste history.
    func copy(_ text: String) {
        TerminalPasteHistory.shared.add(text)
        writeClipboard(text)
    }

    /// Edit ▸ Paste from History…'s menu: the texts copied and pasted in terminals, newest first, each pasting itself
    /// here; then Clear History.
    func pasteHistoryItems() -> [TerminalMenuItem] {
        let history = TerminalPasteHistory.shared
        var items = history.texts.map { text in
            TerminalMenuItem(TerminalPasteHistory.label(text)) { [weak self] in self?.paste(text) }
        }
        if items.isEmpty {
            items = [TerminalMenuItem("Nothing Copied or Pasted Yet", enabled: false) {}]
        }
        return items + [TerminalMenuItem.divider, TerminalMenuItem("Clear History", enabled: !history.texts.isEmpty) {
            history.clear()
        }]
    }

    /// Where the paste history's menu opens: under the cursor.
    var pasteHistoryPoint: CGPoint { CGPoint(x: cursorRect.minX, y: cursorRect.maxY) }

    func sendMouse(_ action: TKTerminalMouseAction, button: TKTerminalMouseButton, cell: (column: Int, row: Int),
                   modifiers: UInt32) {
        send(.mouse(TKTerminalMouse.with {
            $0.action = action
            $0.button = button
            $0.column = UInt32(cell.column)
            $0.row = UInt32(cell.row)
            $0.modifiers = modifiers
        }))
    }

    func setFocused(_ focused: Bool) {
        guard focused != self.focused else { return }
        terminalLog.debug("focus \(focused) terminal \(self.model?.id.rawValue ?? 0)")
        self.focused = focused
        if model != nil { send(.focus(focused)) }
        focusChanged(focused)
        invalidate(nil)
    }

    // MARK: Bell

    /// Rings the bell as the user chose (TerminalBell); true when the view flashes and must redraw whole.
    private func ring() -> Bool {
        switch bell {
        case .off:
            return false
        case .sound:
            // A burst of bells (readline at the end of a long line) sounds once.
            let now = Date()
            if now.timeIntervalSince(lastBeep) > 0.15 {
                lastBeep = now
                playAlertSound()
            }
            return false
        case .flash:
            bellUntil = Date().addingTimeInterval(0.12)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) { [weak self] in self?.invalidate(nil) }
            return true
        }
    }

    // MARK: Links

    /// The longest wrapped line read for a link, in rows: a URL is never longer, and a screen of wrapped output is not
    /// read whole on every pointer move.
    private static let linkRows = 32

    /// How long an answer about a path is kept: a file that was there, and one that was not.
    private static let pathAnswerLife: (found: TimeInterval, missing: TimeInterval) = (60, 5)
    /// The most path answers kept.
    private static let pathAnswersKept = 512

    /// The whole wrapped line around the line a point is on: its rows, the first's absolute number, and the point's row
    /// and column in it; nil off the text.
    private func wrappedLine(at point: CGPoint) -> (lines: [TerminalLine], first: Int, row: Int, column: Int)? {
        guard let model else { return nil }
        let p = position(at: point)
        let index = p.line - model.historyBase
        guard index >= 0, index < model.lineCount, p.column < model.columns else { return nil }
        var first = index, last = index
        while first > 0, index - first < Self.linkRows, model.line(first - 1).wrapped { first -= 1 }
        while last + 1 < model.lineCount, last - index < Self.linkRows, model.line(last).wrapped { last += 1 }
        return ((first...last).map(model.line), model.historyBase + first, index - first, p.column)
    }

    /// The link under a point, if any: read from the whole wrapped line the point is on (TerminalLinks) — a path once
    /// the engine's user has said it names a file (asking when it has not).
    func link(at point: CGPoint) -> TerminalLink? {
        guard let model, let at = wrappedLine(at: point) else { return nil }
        if let link = TerminalLinks.link(in: at.lines, firstLine: at.first, row: at.row, column: at.column,
                                         styles: model.styles) {
            return link
        }
        guard let (key, mention) = pathMention(at: point), let answer = pathAnswer(key) else { return nil }
        return answer.map { fileLink($0, mention) }
    }

    /// The path printed under a point and its answer's key, when its line can have paths.
    private func pathMention(at point: CGPoint) -> (key: String, mention: TerminalPathMention)? {
        guard let at = wrappedLine(at: point),
              let mention = TerminalLinks.pathMention(in: at.lines, firstLine: at.first, row: at.row, column: at.column),
              let directory = pathDirectory(line: at.first) else { return nil }
        return (directory + "\u{0}" + mention.path, mention)
    }

    /// Where the paths printed on an absolute line are read from: the directory of the prompt above it, "" for the
    /// terminal's own when no prompt is above it, nil when the prompt has none (a shell on another host).
    private func pathDirectory(line: Int) -> String? {
        guard let model else { return nil }
        var index = line - model.historyBase
        while index >= 0 {
            if let mark = model.line(index).mark, mark.prompt {
                return mark.directory.isEmpty ? nil : mark.directory
            }
            index -= 1
        }
        return ""
    }

    /// The answer about a path: the file (Optional(nil): it names nothing), or nil when not known yet — and then it is
    /// asked.
    private func pathAnswer(_ key: String) -> String?? {
        if let answer = cachedAnswer(key) { return answer }
        ask(key)
        return nil
    }

    /// The answer about a path while it is kept: the file, Optional(nil) when it names nothing.
    private func cachedAnswer(_ key: String) -> String?? {
        guard let answer = pathAnswers[key] else { return nil }
        let life = answer.file == nil ? Self.pathAnswerLife.missing : Self.pathAnswerLife.found
        if Date().timeIntervalSince(answer.at) < life { return .some(answer.file) }
        pathAnswers[key] = nil
        return nil
    }

    private func ask(_ key: String) {
        guard !pathsAsked.contains(key), let split = key.firstIndex(of: "\u{0}") else { return }
        pathsAsked.insert(key)
        let directory = String(key[..<split]), path = String(key[key.index(after: split)...])
        askPaths(directory, [path]) { [weak self] found in
            guard let self else { return }
            self.pathsAsked.remove(key)
            guard let found, found.count == 1 else {
                if self.openWhenAnswered?.key == key { self.openWhenAnswered = nil }
                return
            }
            if self.pathAnswers.count >= Self.pathAnswersKept { self.pathAnswers.removeAll() }
            let file = found[0].isEmpty ? nil : found[0]
            self.pathAnswers[key] = (file, Date())
            if let waiting = self.openWhenAnswered, waiting.key == key {
                self.openWhenAnswered = nil
                if let file { self.openLink(TerminalLinkTarget.file(file, waiting.mention)) } else {
                    self.playAlertSound()
                }
            }
            if let point = self.hoverPoint {
                let before = self.hoveredLink
                self.hover(at: point)
                if self.hoveredLink != before { self.hoverChanged() }
            }
        }
    }

    /// Whether a path is printed at a point that has not been answered about yet.
    func pathUnanswered(at point: CGPoint) -> Bool {
        guard let (key, _) = pathMention(at: point) else { return false }
        return cachedAnswer(key) == nil
    }

    /// The link to a printed path's file, at its place.
    private func fileLink(_ file: String, _ mention: TerminalPathMention) -> TerminalLink {
        TerminalLink(url: TerminalLinkTarget.fileURI(file, mention), spans: mention.spans, file: file)
    }

    /// Opens the link under a point; false when there is none. A printed path opens the file it names — asked about
    /// first when not answered yet, and opened when the answer comes — or beeps when it names nothing.
    @discardableResult
    func openLink(at point: CGPoint) -> Bool {
        if let model, let at = wrappedLine(at: point),
           let link = TerminalLinks.link(in: at.lines, firstLine: at.first, row: at.row, column: at.column,
                                         styles: model.styles),
           let target = TerminalLinkTarget(link.url) {
            openLink(target)
            return true
        }
        guard let (key, mention) = pathMention(at: point) else { return false }
        switch cachedAnswer(key) {
        case .some(.some(let file)):
            openLink(TerminalLinkTarget.file(file, mention))
        case .some(.none):
            playAlertSound()
        case .none:
            openWhenAnswered = (key, mention)
            ask(key)
        }
        return true
    }

    /// Underlines the link under `point` (nil: none).
    func hover(at point: CGPoint?) {
        hoverPoint = point
        let link = point.flatMap { self.link(at: $0) }
        guard link != hoveredLink else { return }
        hoveredLink = link
        invalidate(nil)
    }

    // MARK: Finding

    /// Scrolls a match of this terminal into view (the group's find bar moved to it, TerminalFind.swift) and redraws.
    func reveal(_ match: TerminalMatch) {
        // On the alternate screen the view stays on the live screen (see the file notes).
        if let model, !model.alternateScreen {
            let index = match.line - model.historyBase
            let rows = shown.rows
            let liveTop = model.history.count + max(0, model.rows - rows)
            if index < topLine || index >= topLine + rows {
                // Put the match a third of the way down the view.
                let top = max(0, min(liveTop, index - rows / 3))
                scrollOffset = max(0, min(liveTop - top, model.history.count))
                scrollFraction = 0
            }
        }
        invalidate(nil)
    }

    // MARK: Drawing

    /// Find highlights, the same in every theme (as in the Finder and Safari): yellow, the current one orange. Text a
    /// trigger matched is yellow too.
    private static let matchColor = CGColor(srgbRed: 1, green: 0.906, blue: 0.416, alpha: 0.75)
    private static let currentMatchColor = CGColor(srgbRed: 1, green: 0.624, blue: 0.039, alpha: 0.9)

    func draw(in ctx: CGContext, dirty requested: CGRect) {
        var dirty = requested.intersection(CGRect(origin: .zero, size: bounds))
        guard !dirty.isNull else { return }
        ctx.setFillColor(theme.colors.background)
        ctx.fill(dirty)
        guard let model, !model.empty else { return }
        // Fitting the screen, the text is drawn in its own space, scaled into the view.
        let z = zoom
        var space = bounds
        if z != 1 {
            ctx.saveGState()
            ctx.scaleBy(x: z, y: z)
            dirty = CGRect(x: dirty.minX / z, y: dirty.minY / z, width: dirty.width / z, height: dirty.height / z)
            space = CGSize(width: bounds.width / z, height: bounds.height / z)
        }
        defer { if z != 1 { ctx.restoreGState() } }
        let g = shown
        let cellHeight = renderer.cellHeight
        let top = topLine
        let range = selectedRange()
        let found = find?.shown == true ? find?.matches(for: model.id) : nil
        let currentFound = find?.currentIndex(for: model.id)
        // Rows sit scrollFraction above their lines (see the notes): the row below the grid then shows its top.
        let firstRow = max(0, viewRow(at: dirty.minY))
        let lastRow = min(g.rows, viewRow(at: dirty.maxY))
        guard firstRow <= lastRow else { return }
        for viewRow in firstRow...lastRow {
            let index = top + viewRow
            guard index < model.lineCount else { break }
            let line = model.line(index)
            let y = rowY(viewRow)
            renderer.drawBackgrounds(line, styles: model.styles, theme: theme, y: y, inset: inset,
                                     columns: model.columns, in: ctx)
            // Text a trigger matched (sdterm's triggers): marked as a find match is.
            for run in line.runs where model.styles.indices.contains(run.style)
                && model.styles[run.style].flags.contains(.highlight) {
                ctx.setFillColor(Self.matchColor)
                ctx.fill(CGRect(x: renderer.columnX(run.column, inset: inset), y: y,
                                width: CGFloat(run.columns) * renderer.cellWidth, height: cellHeight))
            }
            var selected: Range<Int>?
            if let range {
                let abs = model.historyBase + index
                if abs >= range.start.line, abs <= range.end.line {
                    let from = abs == range.start.line ? range.start.column : 0
                    let to = abs == range.end.line ? range.end.column : model.columns
                    if to > from {
                        selected = from..<to
                        renderer.drawSelection(line, styles: model.styles, theme: theme, columns: from..<to, y: y,
                                               inset: inset, in: ctx)
                    }
                }
            }
            if let found {
                // The group's find bar: this line's spans of matches (a match may run on from the row above).
                for (span, match) in found.spans(on: model.historyBase + index) {
                    ctx.setFillColor(match == currentFound ? Self.currentMatchColor : Self.matchColor)
                    ctx.fill(CGRect(x: renderer.columnX(span.start, inset: inset), y: y,
                                    width: CGFloat(span.end - span.start) * renderer.cellWidth, height: cellHeight))
                }
            }
            // The cursor's line is split at the cursor while ligatures are on (09-LOOKS.md §3.5).
            let cursorColumn = index == model.history.count + model.cursor.row && !model.cursor.hidden
                ? model.cursor.column : nil
            renderer.drawText(line, styles: model.styles, theme: theme, y: y, inset: inset, columns: model.columns,
                              selected: selected, cursor: cursorColumn, in: ctx)
            if line.mark?.prompt == true { drawPromptMark(line: index, y: y, in: ctx) }
            if let span = hoveredLink?.spans.first(where: { $0.line == model.historyBase + index }) {
                ctx.setFillColor(theme.colors.foreground)
                ctx.fill(CGRect(x: renderer.columnX(span.start, inset: inset), y: y + cellHeight - 1.5,
                                width: CGFloat(span.end - span.start) * renderer.cellWidth, height: 1))
            }
        }
        // Cursor and marked text, on the live screen.
        let cursorViewRow = model.history.count + model.cursor.row - top
        let cursorShown = cursorViewRow < g.rows || (cursorViewRow == g.rows && scrollFraction > 0)
        if cursorViewRow >= 0, cursorShown, !model.closed {
            let y = rowY(cursorViewRow)
            // Committed text waiting for its echo, plain, then what is being composed (or the cursor) after it.
            var cursor = model.cursor
            if let waiting = unechoed, waiting.start.row == cursor.row {
                renderer.drawMarkedText(waiting.text, at: cursor, underlined: false, theme: theme, y: y, inset: inset,
                                        in: ctx)
                cursor.column += TerminalWidth.of(waiting.text)
            }
            if hasMarkedText {
                renderer.drawMarkedText(markedText, at: cursor, theme: theme, y: y, inset: inset, in: ctx)
            } else if !cursor.hidden {
                renderer.drawCursor(cursor, line: model.screen[cursor.row], styles: model.styles,
                                    theme: theme, y: y, inset: inset, columns: model.columns, focused: focused,
                                    in: ctx)
            }
        }
        // Scroll position, while scrolled up, when no scroll bar shows it.
        if drawsScrollPosition, scrollOffset > 0, model.lineCount > g.rows {
            let height = space.height - 2 * inset
            let knob = max(24, height * CGFloat(g.rows) / CGFloat(model.lineCount))
            let fraction = (CGFloat(top) + scrollFraction / cellHeight) / CGFloat(max(1, model.lineCount - g.rows))
            ctx.setFillColor(theme.colors.foreground.copy(alpha: 0.35) ?? theme.colors.foreground)
            let rect = CGRect(x: space.width - 6, y: inset + (height - knob) * fraction, width: 3, height: knob)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
            ctx.fillPath()
        }
        // Visual bell.
        if let until = bellUntil, until > Date() {
            ctx.setFillColor(theme.colors.foreground.copy(alpha: 0.08) ?? theme.colors.foreground)
            ctx.fill(CGRect(origin: .zero, size: space))
        }
    }
}

// MARK: - The context menu

extension TerminalViewCore {
    /// The items for the link at `point`, first in the context menu (both platforms'): open and copy a link, or a host
    /// file a printed path names; for a path not answered yet (asked now), Open File, which opens it if it names one.
    func linkItems(at point: CGPoint, copyText: @escaping @MainActor (String) -> Void) -> [TerminalMenuItem] {
        if let link = link(at: point), let target = TerminalLinkTarget(link.url) {
            if let file = link.file {
                return [TerminalMenuItem("Open File") { [weak self] in self?.openLink(target) },
                        TerminalMenuItem("Copy Path") { copyText(file) }]
            }
            return [TerminalMenuItem("Open Link") { [weak self] in self?.openLink(target) },
                    TerminalMenuItem("Copy Link") { copyText(link.url) }]
        }
        if pathUnanswered(at: point) {
            return [TerminalMenuItem("Open File") { [weak self] in _ = self?.openLink(at: point) }]
        }
        return []
    }

    /// The terminal's context menu at `point`: over a link, opening and copying it; then the editing actions, which the
    /// view does; then the output of the command there. Both platforms' views show these items.
    func popupMenuItems(at point: CGPoint, copyText: @escaping @MainActor (String) -> Void, canPaste: Bool,
                        copy: @escaping @MainActor () -> Void, paste: @escaping @MainActor () -> Void,
                        selectAll: @escaping @MainActor () -> Void) -> [TerminalMenuItem] {
        let links = linkItems(at: point, copyText: copyText)
        return TerminalMenu.items {
            if !links.isEmpty {
                links
                TerminalMenuItem.divider
            }
            TerminalMenuItem("Copy", enabled: selectedText() != nil, action: copy)
            TerminalMenuItem("Paste", enabled: canPaste && model != nil, action: paste)
            TerminalMenuItem.divider
            TerminalMenuItem("Select All", enabled: model != nil, action: selectAll)
            // The command under the pointer, when shell integration marked one with output.
            if let output = outputText(at: point) {
                TerminalMenuItem.divider
                TerminalMenuItem("Select Output") { [weak self] in self?.selectOutput(at: point) }
                TerminalMenuItem("Copy Output") { copyText(output) }
            }
        }
    }
}
