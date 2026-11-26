//
//  @file        TerminalUIView.swift
//  @description The iPadOS and iOS terminal view: draws through TerminalViewCore and takes keyboard input through
//               UITextInput, so input methods (Korean, Japanese, Chinese) compose in the view and only committed text
//               reaches the program. Hardware keyboards: special keys and Control combinations with key repeat.
//               Software keyboard: the key row above it, as the settings choose (TerminalKeyRow.swift). Touch: drag
//               scrolls and glides on when let go (TerminalFling.swift), long-press selects and offers Copy/Paste (and Open Link over a link, Select and Copy Output
//               over a command); a trackpad pointer selects by dragging (with Shift, even while the program tracks the
//               mouse); Command-tap opens a link. The app's key commands reach it through the responder chain: the
//               terminal's own commands (TerminalAction: find, prompts and output, paste history). On the iPhone, Find
//               is the system's find navigator (UIFindInteraction).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-11-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalUIView.swift on 2026-10-23.
//  Changed: the view is a pane of a real window and takes the keyboard as any view does (Docs/design/05-WINDOWS.md §1),
//  when tapped or asked to (takeKeyboard); SiliconDesk's keyboard relay for its shared window is not taken. Its
//  commands are `terminal*` actions the app's key commands send (TerminalActions.swift), so the view has no key
//  commands of its own. Covered (setCovered: the iPhone's tab switcher over it), it lets go of the keyboard and takes
//  none until uncovered. The keys it passes on are the app's (isAppShortcut), not SiliconDesk's desktop keys. The key
//  row's keys and menus come from the engine's user (setKeyRow, TerminalViewCore.rowMenu). The scale is the view's
//  display's, not the main screen's. On the iPhone, sdterm's find bar is too wide: Find is UIFindInteraction's
//  navigator (Docs/design/04-APP.md §4, TerminalFindSession below).
//
//  UITextInput "document": only the marked text. Positions are UTF-16 offsets into it; with nothing composed the
//  document is empty. insertText replaces the marked text (the input method's final text), unmarkText accepts the
//  marked text as typed — the two ways UIKit ends a composition — so composed text is sent exactly once.
//
//  The iPhone's and iPad's on-screen Korean keyboard does not compose in marked text: each key is a delete and the
//  syllable again (ㅎ, ⌫ 하, ⌫ 한), and a final consonant that moves on is ⌫ and two syllables (값, ⌫ 갑스). Sent as
//  they came, a syllable cost three to five round trips and the screen showed each delete before the syllable came
//  back — the flicker Kennt saw on one bar of signal (2026-10-31; measured: 25 deletes and 30 inserts for ten
//  syllables). So the last Hangul inserted is held here, drawn where marked text is (`hangulHeld`) and sent once it is
//  final: when the next syllable begins, or anything else is typed, or the view lets the keyboard go. A delete with a
//  syllable held takes the held one back without sending; with none it is Backspace. UIKit is never shown it as marked
//  text, so the keyboard keeps composing as it does.
//
//  Hardware keys are handled in pressesBegan only when they are not text: arrows, function and navigation keys, Escape,
//  Tab, forward delete, Return and Delete with a modifier (Shift-Return, which programs may tell from Return), anything
//  with Control but the app's own shortcuts (TerminalViewCore.isAppShortcut: sdterm's snippets, Control-Option-1 … 9),
//  which go on to the app's key commands, and anything with Option while it acts as Meta (TerminalPreferences). Control
//  and Meta keys send the key's own character when it is ASCII, else a letter or digit key's Latin one by its position
//  (keyCharacter): a Korean input source gave ㅊ for C, and a French keyboard's A sits where a US one has Q.
//  Bugs fixed in SiliconDesk (2026-10-19, on the iPad): its desktop's Control-1 … 9 went to the program as digits, and
//  Control-U under the Korean input source sent ㅕ; (2026-10-20) sdterm's snippet keys, Control-Option-1 … 9, went to
//  the program instead of its Snippets menu. Everything else goes to super and the text system (insertText /
//  setMarkedText), which is where input methods live. UIKit does not repeat keys handled in pressesBegan, so held keys
//  repeat through `repeater` (0.4 s delay, 20 per second, like the system default).
//
//  The key row is the input accessory view, left out while a hardware keyboard is connected and the on-screen keyboard
//  is down, unless the settings keep it (TerminalKeyRow.swift), and when it has no keys; a change of either, or of the
//  setting, reloads the input views.
//
//  A drag let go at speed glides on, slowing as a scroll view does (TerminalFling, stepped by a display link), and so
//  does a trackpad's two-finger scroll; a mouse wheel's notches do not, as on a Mac. A touch stops a glide, and the
//  tap that stopped it does nothing else, as on a scroll view. Until 2026-11-21 a drag scrolled only as far as the
//  finger moved (Kennt, on the iPhone: no glide after a flick). The text follows the finger and the glide point by
//  point, not a line at a time (TerminalViewCore.scroll(points:), 2026-11-22).
//
//  A trackpad's or mouse's presses are TerminalPointerRecognizer's alone; the other gestures take only a finger's.
//  Bugs fixed: (2026-10-20) the tap recognizer took a trackpad's click too, so a program tracking the mouse got press,
//  press, release for one click, and a double-click's word selection was cleared by the tap that followed; (2026-10-21)
//  the view's own touch methods, which had the pointer's presses then, never got them — SiliconDesk's window's
//  bring-to-front gesture cancelled them first — so a click could not move the keyboard to another pane
//  (TerminalPointerRecognizer).
//

#if os(iOS)
import SwiftUI
import UIKit

private final class TextPosition: UITextPosition {
    let offset: Int
    init(_ offset: Int) { self.offset = offset }
}

private final class TextRange: UITextRange {
    let from: TextPosition
    let to: TextPosition
    init(_ from: Int, _ to: Int) {
        self.from = TextPosition(min(from, to))
        self.to = TextPosition(max(from, to))
    }
    override var start: UITextPosition { from }
    override var end: UITextPosition { to }
    override var isEmpty: Bool { from.offset == to.offset }
}

final class TerminalUIView: UIView, UITextInput, UIGestureRecognizerDelegate, @MainActor UIEditMenuInteractionDelegate,
    @MainActor UIFindInteractionDelegate {
    let core: TerminalViewCore
    private var markedSelection = NSRange(location: 0, length: 0)
    /// The marked text is Hangul the on-screen keyboard inserted, held until it is final (header), not an input
    /// method's composition: UIKit is not told of it.
    private var hangulHeld = false
    private var repeater: Timer?
    private var controlLatched = false
    private var accessory: TerminalKeyRowBar?
    /// The key row's keys and whether it shows with a hardware keyboard too (setKeyRow).
    private var rowKeys = TerminalRowKey.defaults
    private var rowWithKeyboard = false
    /// Whether the key row was shown when the input views were last loaded (rowVisible).
    private var rowShown = false
    /// The key row's look (setKeyRowStyle).
    private var rowStyle = TerminalKeyRowStyle()
    /// ⌨ put the on-screen keyboard away; the input view that keeps it away (inputView), made for the row's look.
    private var softKeyboardAway = false
    private var noKeyboard: TerminalKeyboardStandIn?
    /// The key row's alt is latched for the next key (ctrl's is controlLatched).
    private var altLatched = false
    private var editMenu: UIEditMenuInteraction?
    /// A trackpad or mouse press is under way (TerminalPointerRecognizer's press to release).
    private var pointerSelecting = false
    /// That press goes to the program, as decided when it began: the program tracks the mouse and Shift was not held.
    private var pointerReports = false
    /// That press was a Command-click that opened a link: the rest of it does nothing.
    private var pointerOpenedLink = false
    /// Something is drawn over the view (setCovered): it holds no keyboard.
    private var covered = false
    /// The view takes the keyboard back when uncovered, its on-screen keyboard put away (true) or not; nil: it does not.
    private var keyboardOnUncover: Bool?
    /// Asked to take the keyboard before it was in a window: it takes it when it joins one.
    private var takesKeyboardInWindow = false
    /// The system's find navigator, on the iPhone (`usesFindNavigator`).
    private var findInteraction: UIFindInteraction?

    /// Find is the system's find navigator on the iPhone, where the find bar is too wide (Docs/design/04-APP.md §4).
    static var usesFindNavigator: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    init(fontSize: CGFloat) {
        // The display's scale is known once the view is in a window (didMoveToWindow, and a change of display).
        core = TerminalViewCore(fontSize: fontSize, scale: UITraitCollection.current.displayScale)
        super.init(frame: .zero)
        isOpaque = true
        contentMode = .redraw
        core.invalidate = { [weak self] rect in
            guard let self else { return }
            if let rect { self.setNeedsDisplay(rect) } else { self.setNeedsDisplay() }
        }
        isAccessibilityElement = true
        accessibilityLabel = "Terminal"
        accessibilityTraits = .allowsDirectInteraction
        // Hangul held (header) goes before the app does: it is not left unsent while the app is away.
        NotificationCenter.default.addObserver(self, selector: #selector(appWillResignActive),
                                               name: UIApplication.willResignActiveNotification, object: nil)

        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        tap.delegate = self
        addGestureRecognizer(tap)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        pan.delegate = self
        addGestureRecognizer(pan)
        let scroll = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        scroll.allowedScrollTypesMask = .continuous
        scroll.allowedTouchTypes = []
        addGestureRecognizer(scroll)
        wheelPan.addTarget(self, action: #selector(panned(_:)))
        wheelPan.allowedScrollTypesMask = .discrete
        wheelPan.allowedTouchTypes = []
        addGestureRecognizer(wheelPan)
        let press = UILongPressGestureRecognizer(target: self, action: #selector(longPressed(_:)))
        press.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        addGestureRecognizer(press)
        let pointer = TerminalPointerRecognizer()
        pointer.began = { [weak self] touch, flags in self?.pointerBegan(touch, flags) }
        pointer.moved = { [weak self] touch in self?.pointerMoved(touch) }
        pointer.ended = { [weak self] touch in self?.pointerEnded(touch) }
        pointer.cancelled = { [weak self] touch in self?.pointerCancelled(touch) }
        addGestureRecognizer(pointer)
        let menu = UIEditMenuInteraction(delegate: self)
        addInteraction(menu)
        editMenu = menu
        if Self.usesFindNavigator {
            let find = UIFindInteraction(sessionDelegate: self)
            addInteraction(find)
            findInteraction = find
        }
        core.focusView = { [weak self] in _ = self?.becomeFirstResponder() }
        _ = SoftwareKeyboard.shared
        rowShown = rowVisible
        NotificationCenter.default.addObserver(self, selector: #selector(keyRowMayChange),
                                               name: TerminalKeyRowVisibility.changed, object: nil)
        core.writeClipboard = { UIPasteboard.general.string = $0 }
        registerForTraitChanges([UITraitDisplayScale.self]) { (view: TerminalUIView, _) in
            view.core.setFont(size: view.core.renderer.fontSize, scale: view.traitCollection.displayScale)
        }
    }

    // MARK: The terminal's commands (TerminalAction), sent by the app's key commands through the responder chain

    /// Opens the group's find bar over this terminal (on the iPhone, the system's find navigator).
    @objc func terminalFind(_ sender: Any?) {
        core.find?.open(from: core)
        presentFindNavigator()
    }
    /// Up, to the older match (opening the bar when it is closed).
    @objc func terminalFindNext(_ sender: Any?) {
        core.find?.step(older: true, from: core)
        presentFindNavigator()
    }
    /// Down, to the newer match.
    @objc func terminalFindPrevious(_ sender: Any?) {
        core.find?.step(older: false, from: core)
        presentFindNavigator()
    }
    @objc func terminalPreviousPrompt(_ sender: Any?) { core.jumpToPrompt(older: true) }
    @objc func terminalNextPrompt(_ sender: Any?) { core.jumpToPrompt(older: false) }
    @objc func terminalSelectOutput(_ sender: Any?) { core.selectOutput() }
    @objc func terminalClearToStart(_ sender: Any?) { core.clearToStart() }
    @objc func terminalCopyOutput(_ sender: Any?) {
        if let text = core.outputText() { core.copy(text) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    // Covered, it refuses the keyboard however it comes: a tap, takeKeyboard, or UIKit giving it back after a sheet.
    override var canBecomeFirstResponder: Bool { !covered }

    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { core.setFocused(true) }
        return ok
    }

    override func resignFirstResponder() -> Bool {
        commitComposition()
        let ok = super.resignFirstResponder()
        if ok {
            core.setFocused(false)
            // The next time the view takes the keyboard, it comes with its on-screen keyboard.
            softKeyboardAway = false
        }
        return ok
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else {
            stopFling()
            return
        }
        core.setFont(size: core.renderer.fontSize, scale: traitCollection.displayScale)
        if takesKeyboardInWindow {
            takesKeyboardInWindow = false
            // UIKit refuses the first responder until the move has finished.
            DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
        }
    }

    /// Takes the keyboard (the pane became the one in use): now, or when the view joins a window; covered, when it is
    /// uncovered.
    func takeKeyboard() {
        if covered {
            // Held when covered, it keeps the on-screen keyboard as it was then (the resign showed it again).
            keyboardOnUncover = keyboardOnUncover ?? softKeyboardAway
        } else if window != nil {
            _ = becomeFirstResponder()
        } else {
            takesKeyboardInWindow = true
        }
    }

    /// Covers or uncovers the view. Covered, it gives up the keyboard — the on-screen keyboard and its key row would
    /// stay over what covers it — and takes none; uncovered, it takes the keyboard back if it held it, the on-screen
    /// keyboard shown or put away as it was. The keyboard is the view's to give up: a resign sent down the responder
    /// chain does not reach it, as canPerformAction declines what the view has no menu item for.
    func setCovered(_ covered: Bool) {
        guard covered != self.covered else { return }
        if covered {
            stopFling()
            keyboardOnUncover = isFirstResponder || takesKeyboardInWindow ? softKeyboardAway : nil
            takesKeyboardInWindow = false
            self.covered = true
            if isFirstResponder { _ = resignFirstResponder() }
        } else {
            self.covered = false
            guard let away = keyboardOnUncover else { return }
            keyboardOnUncover = nil
            setSoftKeyboardAway(away)
            takeKeyboard()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        core.setBounds(bounds.size)
        // Turned, the home indicator's strip changes height: the stand-in follows it, and the input views are laid out
        // again, as a stand-in's height is read only when they are.
        if softKeyboardAway, let noKeyboard, noKeyboard.setHeight(window?.safeAreaInsets.bottom ?? 0), isFirstResponder {
            reloadInputViews()
        }
    }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        core.draw(in: ctx, dirty: rect)
    }

    // MARK: Input traits

    var autocorrectionType: UITextAutocorrectionType = .no
    var autocapitalizationType: UITextAutocapitalizationType = .none
    var spellCheckingType: UITextSpellCheckingType = .no
    var smartQuotesType: UITextSmartQuotesType = .no
    var smartDashesType: UITextSmartDashesType = .no
    var smartInsertDeleteType: UITextSmartInsertDeleteType = .no
    var inlinePredictionType: UITextInlinePredictionType = .no
    var keyboardType: UIKeyboardType = .default
    var keyboardAppearance: UIKeyboardAppearance = .default
    var returnKeyType: UIReturnKeyType = .default

    /// The key row's keys and whether it shows while a hardware keyboard is connected too (the settings'); the row
    /// follows a change at once.
    func setKeyRow(_ keys: [TerminalRowKey], withKeyboard: Bool) {
        guard keys != rowKeys || withKeyboard != rowWithKeyboard else { return }
        rowKeys = keys
        rowWithKeyboard = withKeyboard
        accessory?.show(keys)
        keyRowMayChange()
    }

    /// Whether the key row shows: it has keys, and TerminalKeyRowVisibility says so.
    private var rowVisible: Bool {
        !rowKeys.isEmpty && TerminalKeyRowVisibility.shown(withKeyboard: rowWithKeyboard)
    }

    /// A hardware keyboard came or went, the on-screen keyboard rose or fell, or the setting changed: the key row is
    /// shown or taken away at once.
    @objc private func keyRowMayChange() {
        MainActor.assumeIsolated {
            let shown = rowVisible
            guard shown != rowShown else { return }
            rowShown = shown
            if isFirstResponder { reloadInputViews() }
        }
    }

    /// The key row's look (the engine's user's, TerminalKeyRowStyle); a change makes the row again.
    func setKeyRowStyle(_ style: TerminalKeyRowStyle) {
        guard style != rowStyle else { return }
        rowStyle = style
        guard accessory != nil else { return }
        accessory = nil
        if isFirstResponder { reloadInputViews() }
    }

    /// ⌨ put the on-screen keyboard away: the view's input is then a stand-in, so the keyboard goes and the key row
    /// stays, docked at the bottom, while the view keeps the keyboard's focus (a hardware keyboard still types). The
    /// stand-in is as tall as the home indicator's strip, as a keyboard is, so the row sits above it: an empty one put
    /// the row on the screen's bottom edge, where a sideways drag on the row was the system's switch to another app
    /// (Kennt, iPhone 13, 2026-10-31: the row scrolled once, then a drag on it left the app).
    override var inputView: UIView? {
        guard softKeyboardAway else { return nil }
        if noKeyboard?.matches(rowStyle) != true { noKeyboard = TerminalKeyboardStandIn(style: rowStyle) }
        _ = noKeyboard?.setHeight(window?.safeAreaInsets.bottom ?? 0)
        return noKeyboard
    }

    /// Shows or puts away the on-screen keyboard (⌨, a tap on the terminal).
    private func setSoftKeyboardAway(_ away: Bool) {
        guard away != softKeyboardAway else { return }
        softKeyboardAway = away
        accessory?.setKeyboardShown(!away)
        if isFirstResponder { reloadInputViews() }
    }

    override var inputAccessoryView: UIView? {
        guard rowVisible else { return nil }
        if accessory == nil {
            accessory = TerminalKeyRowBar(
                keys: rowKeys, style: rowStyle,
                onKey: { [weak self] key in self?.rowKey(key) },
                repeatStart: { [weak self] key in self?.startRepeating { [weak self] in self?.rowKey(key) } },
                repeatEnd: { [weak self] in self?.stopRepeating() },
                menu: { [weak self] key in self?.core.rowMenu(key) ?? [] },
                opens: { [weak self] key in self?.core.rowOpens(key) })
        }
        accessory?.setKeyboardShown(!softKeyboardAway)
        return accessory
    }

    override var inputAssistantItem: UITextInputAssistantItem {
        let item = super.inputAssistantItem
        item.leadingBarButtonGroups = []
        item.trailingBarButtonGroups = []
        return item
    }

    // MARK: UIKeyInput

    var hasText: Bool { true }

    func insertText(_ text: String) {
        if (controlLatched || altLatched), let first = text.first, text.count == 1 {
            let mods = latchedModifiers()
            if hangulHeld { commitComposition() } else { core.discardMarkedText() }
            core.sendKey(.character, modifiers: mods, text: controlLatched ? String(first).lowercased() : String(first))
            return
        }
        // Hangul from a keyboard that does not mark it: all but the last syllable are final; the last is held.
        if !core.hasMarkedText || hangulHeld, let (final, last) = Self.heldHangul(text) {
            if hangulHeld { core.commitMarkedText() } // no delete came first: a new syllable began
            if !final.isEmpty { core.insertText(final) }
            core.setMarkedText(last)
            hangulHeld = true
            return
        }
        if hangulHeld {
            core.commitMarkedText()
            hangulHeld = false
        }
        core.insertText(text) // replaces any marked text
        markedSelection = NSRange(location: 0, length: 0)
    }

    /// `text` split into the syllables already final and the last one, still composing, when it is all Hangul
    /// (syllables or the letters alone); nil otherwise.
    static func heldHangul(_ text: String) -> (final: String, last: String)? {
        guard let last = text.last else { return nil }
        let isHangul = { (c: Character) in
            c.unicodeScalars.allSatisfy { (0xAC00...0xD7A3).contains($0.value) || (0x3131...0x318E).contains($0.value) }
        }
        guard text.allSatisfy(isHangul) else { return nil }
        return (String(text.dropLast()), String(last))
    }

    func deleteBackward() {
        if core.hasMarkedText {
            core.discardMarkedText()
            hangulHeld = false
            return
        }
        core.sendKey(.backspace, modifiers: 0)
    }

    // MARK: UITextInput — the document is the marked text

    weak var inputDelegate: UITextInputDelegate?
    lazy var tokenizer: UITextInputTokenizer = UITextInputStringTokenizer(textInput: self)
    var markedTextStyle: [NSAttributedString.Key: Any]?

    private var documentLength: Int { hangulHeld ? 0 : core.markedText.utf16.count }

    func text(in range: UITextRange) -> String? {
        guard let r = range as? TextRange else { return nil }
        let utf16 = hangulHeld ? [] : Array(core.markedText.utf16)
        let from = max(0, min(r.from.offset, utf16.count)), to = max(from, min(r.to.offset, utf16.count))
        return String(utf16CodeUnits: Array(utf16[from..<to]), count: to - from)
    }

    func replace(_ range: UITextRange, withText text: String) {
        insertText(text)
    }

    var selectedTextRange: UITextRange? {
        get { TextRange(markedSelection.location, markedSelection.location + markedSelection.length) }
        set {
            guard let r = newValue as? TextRange else { return }
            markedSelection = NSRange(location: r.from.offset, length: r.to.offset - r.from.offset)
        }
    }

    var markedTextRange: UITextRange? {
        core.hasMarkedText && !hangulHeld ? TextRange(0, documentLength) : nil
    }

    func setMarkedText(_ markedText: String?, selectedRange: NSRange) {
        if hangulHeld { commitComposition() } // an input method composes after Hangul held: that is final
        core.setMarkedText(markedText ?? "")
        markedSelection = selectedRange
    }

    func unmarkText() {
        core.commitMarkedText()
        markedSelection = NSRange(location: 0, length: 0)
    }

    /// Ends a composition from our side (focus loss, Control keys), telling UIKit the document changed.
    private func commitComposition() {
        guard core.hasMarkedText else { return }
        if hangulHeld {
            // UIKit never knew of it: nothing to tell.
            core.commitMarkedText()
            hangulHeld = false
            return
        }
        inputDelegate?.textWillChange(self)
        core.commitMarkedText()
        markedSelection = NSRange(location: 0, length: 0)
        inputDelegate?.textDidChange(self)
    }

    var beginningOfDocument: UITextPosition { TextPosition(0) }
    var endOfDocument: UITextPosition { TextPosition(documentLength) }

    func textRange(from fromPosition: UITextPosition, to toPosition: UITextPosition) -> UITextRange? {
        guard let a = fromPosition as? TextPosition, let b = toPosition as? TextPosition else { return nil }
        return TextRange(a.offset, b.offset)
    }

    func position(from position: UITextPosition, offset: Int) -> UITextPosition? {
        guard let p = position as? TextPosition else { return nil }
        let o = p.offset + offset
        return (0...documentLength).contains(o) ? TextPosition(o) : nil
    }

    func position(from position: UITextPosition, in direction: UITextLayoutDirection, offset: Int) -> UITextPosition? {
        switch direction {
        case .left, .up: self.position(from: position, offset: -offset)
        default: self.position(from: position, offset: offset)
        }
    }

    func compare(_ position: UITextPosition, to other: UITextPosition) -> ComparisonResult {
        let a = (position as? TextPosition)?.offset ?? 0, b = (other as? TextPosition)?.offset ?? 0
        return a < b ? .orderedAscending : (a > b ? .orderedDescending : .orderedSame)
    }

    func offset(from: UITextPosition, to: UITextPosition) -> Int {
        ((to as? TextPosition)?.offset ?? 0) - ((from as? TextPosition)?.offset ?? 0)
    }

    func position(within range: UITextRange, farthestIn direction: UITextLayoutDirection) -> UITextPosition? {
        guard let r = range as? TextRange else { return nil }
        switch direction {
        case .left, .up: return r.from
        default: return r.to
        }
    }

    func characterRange(byExtending position: UITextPosition, in direction: UITextLayoutDirection) -> UITextRange? {
        guard let p = position as? TextPosition else { return nil }
        switch direction {
        case .left, .up: return TextRange(0, p.offset)
        default: return TextRange(p.offset, documentLength)
        }
    }

    func baseWritingDirection(for position: UITextPosition, in direction: UITextStorageDirection)
        -> NSWritingDirection { .leftToRight }

    func setBaseWritingDirection(_ writingDirection: NSWritingDirection, for range: UITextRange) {}

    func firstRect(for range: UITextRange) -> CGRect { core.cursorRect }

    func caretRect(for position: UITextPosition) -> CGRect {
        let r = core.cursorRect
        return CGRect(x: r.minX, y: r.minY, width: 2, height: r.height)
    }

    func selectionRects(for range: UITextRange) -> [UITextSelectionRect] { [] }

    func closestPosition(to point: CGPoint) -> UITextPosition? { TextPosition(documentLength) }

    func closestPosition(to point: CGPoint, within range: UITextRange) -> UITextPosition? { range.end }

    func characterRange(at point: CGPoint) -> UITextRange? { nil }

    // MARK: Hardware keys

    private static func modifiers(_ flags: UIKeyModifierFlags, optionIsAlt: Bool) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.shift) { m |= UInt32(TKTerminalModifier.shift.rawValue) }
        if flags.contains(.control) { m |= UInt32(TKTerminalModifier.control.rawValue) }
        if optionIsAlt, flags.contains(.alternate) { m |= UInt32(TKTerminalModifier.alt.rawValue) }
        return m
    }

    /// The modifiers held, as SwiftUI names them (for TerminalViewCore.isAppShortcut).
    private static func eventModifiers(_ flags: UIKeyModifierFlags) -> EventModifiers {
        var m: EventModifiers = []
        if flags.contains(.command) { m.insert(.command) }
        if flags.contains(.control) { m.insert(.control) }
        if flags.contains(.shift) { m.insert(.shift) }
        if flags.contains(.alternate) { m.insert(.option) }
        return m
    }

    /// The Latin letter or digit of a letter or digit key, by its position (US layout), or nil.
    private static func latinCharacter(_ key: UIKey) -> String? {
        let usage = key.keyCode.rawValue
        let a = UIKeyboardHIDUsage.keyboardA.rawValue, z = UIKeyboardHIDUsage.keyboardZ.rawValue
        let one = UIKeyboardHIDUsage.keyboard1.rawValue, nine = UIKeyboardHIDUsage.keyboard9.rawValue
        if (a...z).contains(usage), let scalar = Unicode.Scalar(UInt32(0x61 + usage - a)) { return String(scalar) }
        if (one...nine).contains(usage) { return String(usage - one + 1) }
        if usage == UIKeyboardHIDUsage.keyboard0.rawValue { return "0" }
        return nil
    }

    /// The key's character for a Control or Meta key: its own when it is ASCII (a Latin layout's, so a French
    /// keyboard's Control-A is its A key, which sits where a US keyboard has Q), else a letter or digit key's by its
    /// position (a Korean input source's own is a jamo), else its own (Control-[, Control-/).
    private static func keyCharacter(_ key: UIKey) -> String? {
        let own = key.charactersIgnoringModifiers
        if !own.isEmpty, own.unicodeScalars.allSatisfy(\.isASCII) { return own }
        return latinCharacter(key) ?? (own.isEmpty ? nil : own)
    }

    /// Return (or the keypad's Enter) and Delete: keys the text system takes without their modifiers.
    private static func modifiableTextKey(_ key: UIKey) -> TKTerminalKeyCode? {
        switch key.keyCode {
        case .keyboardReturnOrEnter, .keypadEnter: .enter
        case .keyboardDeleteOrBackspace: .backspace
        default: nil
        }
    }

    /// The action for a hardware key that is not text, or nil.
    private typealias KeyAction = @MainActor @Sendable () -> Void

    private func keyAction(_ key: UIKey) -> KeyAction? {
        let flags = key.modifierFlags
        if flags.contains(.command) { return nil }
        // The app's own shortcuts (sdterm's snippets, Control-Option-1 … 9) are not the program's: passed on, they reach
        // the app's key commands. Taken here they went to the program as plain digits.
        if let latin = Self.latinCharacter(key), core.isAppShortcut(latin, Self.eventModifiers(flags)) { return nil }
        let mods = Self.modifiers(flags, optionIsAlt: core.optionAsMeta)
        let code: TKTerminalKeyCode? = switch key.keyCode {
        case .keyboardUpArrow: .up
        case .keyboardDownArrow: .down
        case .keyboardLeftArrow: .left
        case .keyboardRightArrow: .right
        case .keyboardHome: .home
        case .keyboardEnd: .end
        case .keyboardPageUp: .pageUp
        case .keyboardPageDown: .pageDown
        case .keyboardDeleteForward: .delete
        case .keyboardInsert: .insert
        case .keyboardEscape: .escape
        case .keyboardTab: .tab
        case .keyboardF1: .f1
        case .keyboardF2: .f2
        case .keyboardF3: .f3
        case .keyboardF4: .f4
        case .keyboardF5: .f5
        case .keyboardF6: .f6
        case .keyboardF7: .f7
        case .keyboardF8: .f8
        case .keyboardF9: .f9
        case .keyboardF10: .f10
        case .keyboardF11: .f11
        case .keyboardF12: .f12
        default: nil
        }
        // Return and Delete reach the program through the text system (insertText, deleteBackward), which drops their
        // modifiers; with one held they are sent as keys.
        if mods != 0, let plain = Self.modifiableTextKey(key) {
            return { [weak self] in self?.core.sendKey(plain, modifiers: mods) }
        }
        if let code {
            // Arrow keys may carry the numeric-pad flag too: only the modifiers the user holds count.
            if (code == .left || code == .right), flags.intersection([.shift, .control, .alternate, .command]) == .alternate {
                let letter = code == .left ? "b" : "f"
                return { [weak self] in
                    self?.core.sendKey(.character, modifiers: UInt32(TKTerminalModifier.alt.rawValue), text: letter)
                }
            }
            if (code == .pageUp || code == .pageDown), !flags.contains(.shift),
               !(core.model?.alternateScreen ?? false) {
                return { [weak self] in
                    guard let self else { return }
                    self.core.scroll(lines: (code == .pageUp ? 1 : -1) * max(1, self.core.grid.rows - 1))
                }
            }
            return { [weak self] in self?.core.sendKey(code, modifiers: mods) }
        }
        // Control with a key: its Latin character (keyCharacter) — the input source's would turn Control-C into
        // Control-ㅊ under a Korean one, which no program reads as Control-C.
        if flags.contains(.control), let text = Self.keyCharacter(key)?.lowercased() {
            return { [weak self] in self?.core.sendKey(.character, modifiers: mods, text: text) }
        }
        // Option acting as Meta: the character with Alt (Shift applied to letters), instead of Option's own character,
        // and the key's Latin one (keyCharacter): a Korean input source would make B ㅠ.
        if core.optionAsMeta, flags.contains(.alternate), let base = Self.keyCharacter(key) {
            let text = flags.contains(.shift) ? base.uppercased() : base.lowercased()
            return { [weak self] in
                self?.core.sendKey(.character, modifiers: UInt32(TKTerminalModifier.alt.rawValue), text: text)
            }
        }
        return nil
    }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        var unhandled = Set<UIPress>()
        for press in presses {
            guard let key = press.key, let action = keyAction(key) else {
                unhandled.insert(press)
                continue
            }
            if hangulHeld {
                commitComposition()
            } else if core.hasMarkedText {
                if key.modifierFlags.contains(.control) || Self.modifiableTextKey(key) != nil {
                    commitComposition()
                } else {
                    unhandled.insert(press) // the input method sees navigation keys while composing
                    continue
                }
            }
            action()
            startRepeating(action)
        }
        if !unhandled.isEmpty { super.pressesBegan(unhandled, with: event) }
    }

    override func pressesEnded(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        stopRepeating()
        super.pressesEnded(presses, with: event)
    }

    override func pressesCancelled(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        stopRepeating()
        super.pressesCancelled(presses, with: event)
    }

    private func startRepeating(_ action: @escaping KeyAction) {
        stopRepeating()
        repeater = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.repeater = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                    MainActor.assumeIsolated { action() }
                }
            }
        }
    }

    private func stopRepeating() {
        repeater?.invalidate()
        repeater = nil
    }

    // MARK: Accessory bar

    /// The modifiers ctrl and alt latched on the key row, letting go of them (they hold for one key).
    private func latchedModifiers() -> UInt32 {
        var mods: UInt32 = 0
        if controlLatched { mods |= UInt32(TKTerminalModifier.control.rawValue) }
        if altLatched { mods |= UInt32(TKTerminalModifier.alt.rawValue) }
        controlLatched = false
        altLatched = false
        accessory?.setLatched(.control, false)
        accessory?.setLatched(.alt, false)
        return mods
    }

    /// A key of the key row (TerminalKeyRow.swift); not private, so tests press the keys.
    func rowKey(_ key: TerminalRowKey) {
        commitComposition()
        let special: [TerminalRowKey: TKTerminalKeyCode] = [.escape: .escape, .tab: .tab, .up: .up, .down: .down,
                                                            .left: .left, .right: .right, .home: .home, .end: .end,
                                                            .pageUp: .pageUp, .pageDown: .pageDown]
        switch key {
        case .control:
            controlLatched.toggle()
            accessory?.setLatched(.control, controlLatched)
        case .alt:
            altLatched.toggle()
            accessory?.setLatched(.alt, altLatched)
        case .controlC, .controlD, .controlR:
            _ = latchedModifiers()
            core.sendKey(.character, modifiers: UInt32(TKTerminalModifier.control.rawValue),
                         text: String(key.rawValue.last!).lowercased())
        case .pipe, .tilde, .slash, .dash, .backtick:
            insertText(key.rawValue)
        case .keyboard:
            setSoftKeyboardAway(!softKeyboardAway)
        case .snippets, .hosts:
            break // their buttons open menus
        default:
            if let code = special[key] { core.sendKey(code, modifiers: latchedModifiers()) }
        }
    }

    // MARK: Touch

    @objc private func appWillResignActive() {
        if hangulHeld { commitComposition() }
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) {
        // The tap that stopped a glide was only that, as on a scroll view.
        if touchStoppedFling {
            touchStoppedFling = false
            return
        }
        if !isFirstResponder { _ = becomeFirstResponder() }
        // A click goes to the program after what was typed before it.
        if hangulHeld { commitComposition() }
        // A tap brings back the on-screen keyboard ⌨ put away, as tapping a text view brings it up.
        setSoftKeyboardAway(false)
        // Command-tap (a hardware keyboard) opens a link.
        if g.modifierFlags.contains(.command), core.openLink(at: g.location(in: self)) { return }
        core.clearSelection()
        if core.pointerGoesToProgram(shiftHeld: false), let cell = core.screenCell(at: g.location(in: self)) {
            core.sendMouse(.press, button: .left, cell: cell, modifiers: 0)
            core.sendMouse(.release, button: .left, cell: cell, modifiers: 0)
        }
    }

    private var lastPan: CGFloat = 0
    /// A mouse wheel's notches: they scroll, but never glide.
    private let wheelPan = UIPanGestureRecognizer()
    /// The glide after a drag or a trackpad scroll let go (TerminalFling), the display link that steps it, the time
    /// of its last step and where it scrolls (a program tracking the mouse gets its wheel there).
    private var fling: TerminalFling?
    private var flingLink: CADisplayLink?
    private var flingTime: CFTimeInterval = 0
    private var flingPoint: CGPoint = .zero
    /// The touch now down stopped a glide: its tap does nothing else.
    private var touchStoppedFling = false

    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let y = g.translation(in: self).y
        switch g.state {
        case .began:
            stopFling()
            lastPan = 0
        case .changed:
            core.wheel(points: y - lastPan, at: g.location(in: self), modifiers: 0)
            lastPan = y
        case .ended where g !== wheelPan:
            startFling(velocity: g.velocity(in: self).y, at: g.location(in: self))
        default:
            break
        }
    }

    private func startFling(velocity: CGFloat, at point: CGPoint) {
        stopFling()
        guard let glide = TerminalFling(velocity: velocity) else { return }
        fling = glide
        flingPoint = point
        flingTime = CACurrentMediaTime()
        let link = CADisplayLink(target: self, selector: #selector(flingStep(_:)))
        link.add(to: .main, forMode: .common)
        flingLink = link
    }

    @objc private func flingStep(_ link: CADisplayLink) {
        let seconds = link.timestamp - flingTime
        guard seconds > 0 else { return }
        flingTime = link.timestamp
        guard let distance = fling?.step(seconds) else {
            stopFling()
            return
        }
        core.wheel(points: distance, at: flingPoint, modifiers: 0)
    }

    /// Ends a glide; the display link, which holds the view, is let go with it.
    private func stopFling() {
        flingLink?.invalidate()
        flingLink = nil
        fling = nil
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchStoppedFling = fling != nil
        stopFling()
        super.touchesBegan(touches, with: event)
    }

    @objc private func longPressed(_ g: UILongPressGestureRecognizer) {
        let p = g.location(in: self)
        switch g.state {
        case .began:
            core.beginSelection(at: p, granularity: .word)
        case .changed:
            core.extendSelection(to: p)
        case .ended:
            core.endDrag()
            showEditMenu(at: p)
        default:
            core.endDrag()
        }
    }

    // A trackpad or mouse pointer selects by dragging, like on a Mac — and as on a Mac, while the program tracks the
    // mouse its presses go to the program unless Shift is held (the event's modifier flags, iPadOS 13.4 and later),
    // decided at the press for the whole drag. Shift-click extends the selection; Command-click opens a link. A finger's
    // touches are the gestures' (above), unchanged. The pointer's presses are
    // TerminalPointerRecognizer's alone (see there why not the view's touches): a tap recognizer that took them too
    // would act on the click again — a second press to the program, a double-click's word selection cleared.
    private func pointerBegan(_ touch: UITouch, _ flags: UIKeyModifierFlags) {
        pointerSelecting = true
        if !isFirstResponder { _ = becomeFirstResponder() }
        let p = touch.location(in: self)
        pointerOpenedLink = flags.contains(.command) && core.openLink(at: p)
        if pointerOpenedLink {
            pointerReports = false
            return
        }
        let shift = flags.contains(.shift)
        pointerReports = core.pointerGoesToProgram(shiftHeld: shift)
        let granularity: TerminalSelection.Granularity = touch.tapCount >= 3 ? .line
            : (touch.tapCount == 2 ? .word : .character)
        if pointerReports, let cell = core.screenCell(at: p) {
            core.sendMouse(.press, button: .left, cell: cell, modifiers: 0)
        } else if granularity == .character, shift, core.selection != nil {
            core.extendSelection(to: p)
        } else {
            core.beginSelection(at: p, granularity: granularity)
        }
    }

    private func pointerMoved(_ touch: UITouch) {
        guard pointerSelecting, !pointerOpenedLink else { return }
        let p = touch.location(in: self)
        if pointerReports, core.programWantsMouse, let cell = core.screenCell(at: p) {
            core.sendMouse(.move, button: .left, cell: cell, modifiers: 0)
        } else {
            core.extendSelection(to: p)
        }
    }

    private func pointerEnded(_ touch: UITouch) {
        guard pointerSelecting else { return }
        pointerSelecting = false
        core.endDrag()
        if pointerOpenedLink { return }
        let p = touch.location(in: self)
        if pointerReports, core.programWantsMouse, let cell = core.screenCell(at: p) {
            core.sendMouse(.release, button: .left, cell: cell, modifiers: 0)
        } else if core.selectedRange() == nil {
            core.clearSelection()
        }
    }

    private func pointerCancelled(_ touch: UITouch) {
        // A press the program got is released, so it is not left holding the button.
        if pointerSelecting, !pointerOpenedLink, pointerReports, core.programWantsMouse,
           let cell = core.screenCell(at: touch.location(in: self)) {
            core.sendMouse(.release, button: .left, cell: cell, modifiers: 0)
        }
        pointerSelecting = false
        core.endDrag()
    }

    /// The tap and the drag that scrolls take only a finger's touches; a trackpad's or mouse's are
    /// TerminalPointerRecognizer's.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.type == .direct
    }

    // MARK: Edit menu

    /// The edit menu configuration that shows the paste history.
    private static let pasteHistoryMenu = "pasteHistory"

    /// The paste history's menu, under the cursor (TerminalPasteHistory.swift).
    @objc func terminalPasteHistory(_ sender: Any?) {
        editMenu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: Self.pasteHistoryMenu as NSString,
                                                                sourcePoint: core.pasteHistoryPoint))
    }

    private func showEditMenu(at point: CGPoint) {
        editMenu?.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: point))
    }

    /// Over a link, the menu opens or copies it first; over a printed path to a host file, opens the file or copies its
    /// path. Over a command that shell integration marked, it selects or copies the command's output last.
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration,
                             suggestedActions: [UIMenuElement]) -> UIMenu? {
        let point = configuration.sourcePoint
        var children = suggestedActions
        if (configuration.identifier as? String) == Self.pasteHistoryMenu {
            return UIMenu(children: UIMenu.terminal(core.pasteHistoryItems()).children)
        }
        let links = core.linkItems(at: point) { [weak self] in self?.core.copy($0) }
        if !links.isEmpty {
            children.insert(UIMenu(options: .displayInline, children: UIMenu.terminal(links).children), at: 0)
        }
        if let output = core.outputText(at: point) {
            children.append(UIMenu(options: .displayInline, children: [
                UIAction(title: "Select Output") { [weak self] _ in self?.core.selectOutput(at: point) },
                UIAction(title: "Copy Output") { [weak self] _ in self?.core.copy(output) },
            ]))
        }
        return UIMenu(children: children)
    }

    override func canPerformAction(_ action: Selector, withSender sender: Any?) -> Bool {
        switch action {
        case #selector(copy(_:)): core.selectedText() != nil
        case #selector(paste(_:)): UIPasteboard.general.hasStrings && core.model != nil
        case #selector(selectAll(_:)): core.model != nil
        default: core.canPerform(action) ?? false
        }
    }

    override func copy(_ sender: Any?) {
        if let text = core.selectedText() { core.copy(text) }
    }

    override func paste(_ sender: Any?) {
        guard let text = UIPasteboard.general.string else { return }
        commitComposition()
        core.paste(text)
    }

    override func selectAll(_ sender: Any?) {
        core.selectAll()
    }

    // MARK: Find on the iPhone

    /// Shows the system's find navigator over the group's find state, on the iPhone (`usesFindNavigator`).
    private func presentFindNavigator() {
        guard let findInteraction, let find = core.find, find.shown, !findInteraction.isFindNavigatorVisible else {
            return
        }
        findInteraction.searchText = find.query
        findInteraction.presentFindNavigator(showingReplace: false)
    }

    func findInteraction(_ interaction: UIFindInteraction, sessionFor view: UIView) -> UIFindSession? {
        guard let find = core.find else { return nil }
        return TerminalFindSession(find: find, core: core)
    }

    func findInteraction(_ interaction: UIFindInteraction, didEnd session: UIFindSession) {
        core.find?.close()
    }
}

/// The system's find navigator over a group's TerminalFind (the iPhone's Find). Its results are numbered newest first,
/// and "next" (the navigator's down chevron and Return) goes on to older output, as Command-G and Return do in the find
/// bar: a terminal is searched from the bottom up. The navigator has no regular expressions or All Tabs; what the find
/// state has set for them stays.
final class TerminalFindSession: UIFindSession {
    private weak var find: TerminalFind?
    private weak var core: TerminalViewCore?

    init(find: TerminalFind, core: TerminalViewCore) {
        self.find = find
        self.core = core
        super.init()
    }

    override var resultCount: Int { find?.count ?? 0 }

    override var highlightedResultIndex: Int {
        guard let find, let current = find.current else { return NSNotFound }
        return find.count - 1 - current
    }

    override var supportsReplacement: Bool { false }

    override func performSearch(query: String, options: UITextSearchOptions?) {
        guard let find else { return }
        if !find.shown, let core { find.open(from: core) }
        // The navigator searches again for the text it shows when it opens: the current match is kept then.
        guard query != find.query else { return }
        find.query = query
        find.queryChanged()
    }

    override func highlightNextResult(in direction: UITextStorageDirection) {
        find?.step(older: direction == .forward)
    }

    /// The find state finds again by itself when output changes (TerminalFind.outputChanged).
    override func invalidateFoundResults() {}
}

/// What stands in for the on-screen keyboard while ⌨ put it away (TerminalUIView.inputView): the home indicator's
/// strip, in the key row's background, with the row above it.
///
/// Its height is its frame's, not an intrinsic size: the system sizes an input view by its frame unless it sizes itself
/// with Auto Layout (`allowsSelfSizing`), and a self-sizing one with only an intrinsic height was laid out as none — on
/// the iPhone 13 the row sat on the screen's bottom edge, and in the iPhone simulator it was not shown at all
/// (2026-10-31).
private final class TerminalKeyboardStandIn: UIInputView {
    private let style: TerminalKeyRowStyle

    init(style: TerminalKeyRowStyle) {
        self.style = style
        super.init(frame: .zero, inputViewStyle: style.isSystem ? .keyboard : .default)
        allowsSelfSizing = false
        autoresizingMask = .flexibleWidth
        if let background = style.background { backgroundColor = UIColor(background) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Makes it `height` points tall — the window's bottom safe area: 34 on an iPhone with Face ID held upright, none
    /// on one with a Home button. Answers whether that changed it, for the input views to be laid out again.
    func setHeight(_ height: CGFloat) -> Bool {
        guard frame.height != height else { return false }
        frame.size.height = height
        return true
    }

    /// Whether it was made for `style`'s look.
    func matches(_ style: TerminalKeyRowStyle) -> Bool { style == self.style }
}
#endif
