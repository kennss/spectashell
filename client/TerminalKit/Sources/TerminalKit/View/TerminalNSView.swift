//
//  @file        TerminalNSView.swift
//  @description The macOS terminal view: draws through TerminalViewCore and takes keyboard input with the full
//               input-method protocol (NSTextInputClient), so Korean, Japanese and Chinese input compose in the view
//               and only committed text reaches the program. Mouse: selection, word/line selection, scrolling, and mouse
//               reports while the program tracks the mouse; Command-click opens a link (TerminalLinks.swift), underlined
//               while Command is held. The app's menus reach it through the responder chain: Copy, Paste, Select All,
//               and the terminal's own commands (TerminalAction: find, prompts and output, paste history). The
//               margin's marks explain themselves in a tooltip.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-12-13
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalNSView.swift on 2026-10-23.
//  Changed: the view is a pane of a real window and takes the keyboard as any view does (Docs/design/05-WINDOWS.md §1),
//  when clicked or asked to (takeKeyboard); SiliconDesk's keyboard relay for its shared window is not taken. Its
//  commands are `terminal*` actions the app's menu bar sends, with the shortcuts in the menu (TerminalActions.swift),
//  so the view no longer takes Command-F, -G, Shift-Command-Up, -Down, -A and -H itself. Its menus are AppKit's.
//  Covered (setCovered, as TerminalUIView), it lets go of the keyboard and takes none until uncovered.
//
//  Key handling order (keyDown):
//   1. Command shortcuts are left to the menus (Copy, Paste, ...).
//   2. While the input method is composing, every key goes to it first: it commits (insertText) and then passes on
//      keys it does not use (doCommand), e.g. Return after a finished syllable. A key passed on keeps the modifiers it
//      was pressed with (keyFlags): Shift-Return typed at the end of a Korean word is Shift-Return, a new line in
//      Claude Code, where it went as a plain Return and sent the message (Kennt, 2026-10-30; a space typed first,
//      ending the syllable, made it work). Control-keys first commit what is composed, then go to the program.
//      What the input method commits during such a key is held until the key's handling ends (committed): Delete on
//      the last letter composed is, from macOS's Korean input method, the letter committed and Delete passed on
//      (insertText ㅎ, deleteBackward; recorded 2026-12-10), and the two cancel out. Both were sent until then: zsh
//      took the pair as typed, but where Kennt typed, the character before the letter went instead, a space or a
//      letter (2026-12-10). The view shows the composition until the key ends, and to such a client the input method
//      clears it between the two (insertText ㅎ, setMarkedText "", deleteBackward; recorded 2026-12-13, in a window
//      that held it as the view does): build 12 sent the letter on that empty marked text, and the pair went out as
//      before (Kennt, 2026-12-13, the bytes recorded in a local shell). Only a composition begun sends what is held.
//   3. Special keys (arrows, function keys, Return, Tab, Delete, Escape, ...) and Control combinations become
//      TerminalKey; Option-Left/Right send ESC b / ESC f (word left/right in shells), as macOS Terminal does.
//   4. With Option acting as Meta (TerminalPreferences), Option and a character key send the character (Shift applied)
//      with Alt; Option is Alt on special keys too. Otherwise Option types the keyboard's other characters.
//   Control and Meta keys send the key's Latin character (latinCharacters): under a Korean input source the key's own
//   is a jamo.
//   5. Everything else goes through the input method (insertText / setMarkedText).
//  Page Up/Down scroll the history unless the program is full-screen (alternate screen); Shift-Page Up/Down always go
//  to the program.
//
//  Copy is there with a selection, and while the program tracks the mouse even without one: a drag goes to the program
//  then, which selects and copies by itself (Claude Code puts the text on the clipboard, OSC 52), so Command-C, typed
//  from habit after it, found Copy disabled and macOS beeped although the text was copied (Kennt, 2026-11-02). With
//  nothing selected here it copies nothing. In a shell, which leaves the mouse to the view, Copy still needs a
//  selection, and Command-C with none still beeps.
//

#if os(macOS)
import AppKit
import Carbon.HIToolbox

final class TerminalNSView: NSView, @preconcurrency NSTextInputClient, NSMenuItemValidation {
    let core: TerminalViewCore
    private var trackingArea: NSTrackingArea?
    private var mouseButtonDown: TKTerminalMouseButton = .unspecified
    private var blinkTimer: Timer?
    /// Asked to take the keyboard before it was in a window: it takes it when it joins one.
    private var takesKeyboardInWindow = false
    /// Something is drawn over the view (setCovered): it holds no keyboard.
    private var covered = false
    /// The view takes the keyboard back when uncovered.
    private var keyboardOnUncover = false
    /// The view set the cursor last (updateCursor).
    private var ownsCursor = false

    init(fontSize: CGFloat) {
        core = TerminalViewCore(fontSize: fontSize, scale: NSScreen.main?.backingScaleFactor ?? 2)
        super.init(frame: .zero)
        // Since macOS 14 views do not clip by default, and the dirty rect passed to draw(_:) may then reach outside
        // the view: filling it painted over the window's title bar.
        clipsToBounds = true
        core.invalidate = { [weak self] rect in
            guard let self else { return }
            if let rect { self.setNeedsDisplay(rect) } else { self.needsDisplay = true }
        }
        setAccessibilityRole(.textArea)
        setAccessibilityLabel("Terminal")
        core.playAlertSound = { NSSound.beep() }
        core.writeClipboard = { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        core.hoverChanged = { [weak self] in
            guard let self, let window = self.window else { return }
            self.updateCursor(at: window.mouseLocationOutsideOfEventStream)
        }
        core.focusView = { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { !covered }
    override var isOpaque: Bool { true }

    // Covered, it refuses the keyboard: makeFirstResponder asks this, not acceptsFirstResponder (that is for clicks).
    override func becomeFirstResponder() -> Bool {
        guard !covered else { return false }
        core.setFocused(true)
        return true
    }

    override func resignFirstResponder() -> Bool {
        core.commitMarkedText()
        core.setFocused(false)
        return true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard let window else { return }
        core.setFont(size: core.renderer.fontSize, scale: window.backingScaleFactor)
        if takesKeyboardInWindow {
            takesKeyboardInWindow = false
            window.makeFirstResponder(self)
        }
    }

    /// Takes the keyboard (the pane became the one in use): now, or when the view joins a window.
    func takeKeyboard() {
        if covered {
            keyboardOnUncover = true
        } else if let window {
            window.makeFirstResponder(self)
        } else {
            takesKeyboardInWindow = true
        }
    }

    /// Covers or uncovers the view: covered, it gives up the keyboard and takes none; uncovered, it takes the keyboard
    /// back if it held it.
    func setCovered(_ covered: Bool) {
        guard covered != self.covered else { return }
        if covered {
            let held = window?.firstResponder === self
            keyboardOnUncover = held || takesKeyboardInWindow
            takesKeyboardInWindow = false
            self.covered = true
            if held { window?.makeFirstResponder(nil) }
        } else {
            self.covered = false
            guard keyboardOnUncover else { return }
            keyboardOnUncover = false
            takeKeyboard()
        }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        core.setFont(size: core.renderer.fontSize, scale: window?.backingScaleFactor ?? 2)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        core.setBounds(newSize)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow,
                                                         .inVisibleRect, .cursorUpdate],
                                  owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) {
        updateCursor(at: event.locationInWindow)
    }

    /// The pointer is over this view and nothing covers it there. The tracking area reports the pointer over the
    /// view's rectangle even where something is drawn on top of it (a dialog, the launcher), so the view asks the
    /// window what is really under the pointer before it touches the cursor.
    private func isUncovered(at locationInWindow: NSPoint) -> Bool {
        guard let content = window?.contentView else { return false }
        let hit = content.hitTest(content.superview?.convert(locationInWindow, from: nil) ?? locationInWindow)
        return hit === self || hit?.isDescendant(of: self) == true
    }

    /// The text cursor (a hand over a link) where the terminal is uncovered; once the pointer is over something
    /// drawn on top, the arrow again — set once, so the view never fights whatever is on top for the cursor.
    private func updateCursor(at locationInWindow: NSPoint) {
        if isUncovered(at: locationInWindow) {
            (core.hoveredLink != nil ? NSCursor.pointingHand : NSCursor.iBeam).set()
            ownsCursor = true
        } else if ownsCursor {
            NSCursor.arrow.set()
            ownsCursor = false
        }
    }

    /// With Command held, the link under the pointer is underlined and the pointer becomes a hand.
    private func updateHover(at locationInWindow: NSPoint, flags: NSEvent.ModifierFlags) {
        let uncovered = isUncovered(at: locationInWindow)
        let point = convert(locationInWindow, from: nil)
        core.hover(at: flags.contains(.command) && uncovered ? point : nil)
        updateCursor(at: locationInWindow)
        // A command's mark in the margin: what it ran, how it ended and how long it took.
        let help = uncovered ? core.promptMarkHelp(at: point) : nil
        if help != toolTip { toolTip = help }
    }

    override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        guard let window else { return }
        let location = window.mouseLocationOutsideOfEventStream
        guard bounds.contains(convert(location, from: nil)) else { return }
        updateHover(at: location, flags: event.modifierFlags)
    }

    override func mouseExited(with event: NSEvent) {
        core.hover(at: nil)
        if ownsCursor {
            NSCursor.arrow.set()
            ownsCursor = false
        }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        core.draw(in: ctx, dirty: dirtyRect)
        updateBlinkTimer()
    }

    private func updateBlinkTimer() {
        let wantsBlink = core.focused && (core.model?.cursor.blink ?? false)
        if wantsBlink, blinkTimer == nil {
            blinkTimer = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.needsDisplay = true }
            }
        } else if !wantsBlink {
            blinkTimer?.invalidate()
            blinkTimer = nil
        }
    }

    // MARK: Keyboard

    /// The key's character with Shift alone applied, as a Control or Meta key sends it: the event's own when it is
    /// ASCII, else the key's in the ASCII-capable keyboard layout the user has (ABC under 2-Set Korean). A Korean input
    /// source makes the C key's own character ㅊ, and Control-ㅊ is no program's Control-C (Kennt, 2026-11-23: it
    /// typed ㅊ where iTerm2 interrupted). Asking the layout, not the key's place on a US keyboard (TerminalUIView
    /// has no layout to ask), keeps a French keyboard's Control-A its A key.
    static func latinCharacters(_ event: NSEvent) -> String? {
        if let own = event.charactersIgnoringModifiers, !own.isEmpty, own.unicodeScalars.allSatisfy(\.isASCII) {
            return own
        }
        let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return nil }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue()
        guard let bytes = CFDataGetBytePtr(data) else { return nil }
        // Carbon's modifier state is its modifier bits shifted down a byte.
        let shift = event.modifierFlags.contains(.shift) ? UInt32(shiftKey >> 8) & 0xFF : 0
        var deadKeys: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = bytes.withMemoryRebound(to: UCKeyboardLayout.self, capacity: 1) { layout in
            UCKeyTranslate(layout, event.keyCode, UInt16(kUCKeyActionDown), shift, UInt32(LMGetKbdType()),
                           OptionBits(kUCKeyTranslateNoDeadKeysMask), &deadKeys, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }

    private static func modifiers(_ flags: NSEvent.ModifierFlags, optionIsAlt: Bool) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.shift) { m |= UInt32(TKTerminalModifier.shift.rawValue) }
        if flags.contains(.control) { m |= UInt32(TKTerminalModifier.control.rawValue) }
        if optionIsAlt, flags.contains(.option) { m |= UInt32(TKTerminalModifier.alt.rawValue) }
        return m
    }

    // MARK: The terminal's commands (TerminalAction), sent by the app's menus through the responder chain

    /// Opens the group's find bar over this terminal.
    @objc func terminalFind(_ sender: Any?) { core.find?.open(from: core) }
    /// Up, to the older match (opening the bar when it is closed).
    @objc func terminalFindNext(_ sender: Any?) { core.find?.step(older: true, from: core) }
    /// Down, to the newer match.
    @objc func terminalFindPrevious(_ sender: Any?) { core.find?.step(older: false, from: core) }
    @objc func terminalPreviousPrompt(_ sender: Any?) { core.jumpToPrompt(older: true) }
    @objc func terminalNextPrompt(_ sender: Any?) { core.jumpToPrompt(older: false) }
    @objc func terminalSelectOutput(_ sender: Any?) { core.selectOutput() }
    @objc func terminalClearToStart(_ sender: Any?) { core.clearToStart() }
    @objc func terminalCopyOutput(_ sender: Any?) {
        guard let text = core.outputText() else { return }
        core.copy(text)
    }
    /// The paste history's menu, under the cursor (TerminalPasteHistory.swift).
    @objc func terminalPasteHistory(_ sender: Any?) {
        NSMenu(terminalItems: core.pasteHistoryItems()).popUp(positioning: nil, at: core.pasteHistoryPoint, in: self)
    }

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if flags.contains(.command) {
            super.keyDown(with: event)
            return
        }
        if core.hasMarkedText {
            if flags.contains(.control) {
                core.commitMarkedText()
                inputContext?.discardMarkedText()
            } else {
                toInputMethod(event, flags: flags)
                return
            }
        }
        if handleSpecialKey(event, flags: flags) { return }
        if flags.contains(.control), let chars = Self.latinCharacters(event) {
            core.sendKey(.character, modifiers: Self.modifiers(flags, optionIsAlt: core.optionAsMeta),
                         text: chars.lowercased())
            return
        }
        if core.optionAsMeta, flags.contains(.option), let chars = Self.latinCharacters(event) {
            core.sendKey(.character, modifiers: UInt32(TKTerminalModifier.alt.rawValue), text: chars)
            return
        }
        toInputMethod(event, flags: flags)
    }

    /// The modifiers of the key the input method is handling, for the keys it passes back (doCommand); nil outside a
    /// key's handling.
    private var keyFlags: NSEvent.ModifierFlags?
    /// Hands a key to the input method: the input context, or what a test puts in its place.
    var inputMethod: ((NSEvent) -> Void)?

    /// What the input method committed during the key it is handling while composing, held until the key's handling
    /// ends, so a Delete passed on after it takes it back (see the notes); nil when nothing is held back.
    private var committed: String?

    private func toInputMethod(_ event: NSEvent, flags: NSEvent.ModifierFlags) {
        keyFlags = flags
        if core.hasMarkedText { committed = "" }
        defer {
            keyFlags = nil
            sendCommitted()
        }
        if let inputMethod {
            inputMethod(event)
        } else {
            inputContext?.handleEvent(event)
        }
    }

    /// Sends what the input method committed and was held back, before whatever comes after it.
    private func sendCommitted() {
        guard let text = committed else { return }
        committed = nil
        // It is what the composition shown when the key began became, though the input method may have cleared that.
        core.insertText(text, replacingComposition: true)
    }

    /// Keys that are not text. Returns false for anything else.
    private func handleSpecialKey(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        let mods = Self.modifiers(flags, optionIsAlt: core.optionAsMeta)
        let code: TKTerminalKeyCode?
        switch event.keyCode {
        case 36, 76: code = .enter       // Return, keypad Enter
        case 48: code = .tab
        case 51: code = .backspace
        case 53: code = .escape
        default:
            switch event.specialKey {
            case .upArrow?: code = .up
            case .downArrow?: code = .down
            case .leftArrow?, .rightArrow?:
                // Arrow keys carry the function and numeric-pad flags too: only the modifiers the user holds count.
                if flags.intersection([.shift, .control, .option, .command]) == .option {
                    // Word left / right, as macOS Terminal sends it.
                    core.sendKey(.character, modifiers: UInt32(TKTerminalModifier.alt.rawValue),
                                 text: event.specialKey == .leftArrow ? "b" : "f")
                    return true
                }
                code = event.specialKey == .leftArrow ? .left : .right
            case .home?: code = .home
            case .end?: code = .end
            case .pageUp?, .pageDown?:
                let up = event.specialKey == .pageUp
                if !flags.contains(.shift), !(core.model?.alternateScreen ?? false) {
                    core.scroll(lines: (up ? 1 : -1) * max(1, core.grid.rows - 1))
                    return true
                }
                code = up ? .pageUp : .pageDown
                core.sendKey(code!, modifiers: mods & ~UInt32(TKTerminalModifier.shift.rawValue))
                return true
            case .deleteForward?: code = .delete
            case .help?: code = .insert
            default:
                if let special = event.specialKey, let n = Self.functionKeyNumber(special) {
                    code = TKTerminalKeyCode(rawValue: 100 + n)
                } else {
                    code = nil
                }
            }
        }
        guard let code else { return false }
        core.sendKey(code, modifiers: mods)
        return true
    }

    private static func functionKeyNumber(_ key: NSEvent.SpecialKey) -> Int? {
        let keys: [NSEvent.SpecialKey] = [.f1, .f2, .f3, .f4, .f5, .f6, .f7, .f8, .f9, .f10, .f11, .f12, .f13, .f14,
                                          .f15, .f16, .f17, .f18, .f19, .f20]
        return keys.firstIndex(of: key).map { $0 + 1 }
    }

    // MARK: NSTextInputClient

    func insertText(_ string: Any, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        if committed != nil {
            committed! += text
            return
        }
        core.insertText(text)
    }

    override func doCommand(by selector: Selector) {
        // The key passed on is sent with the modifiers it was pressed with; none when no key is being handled.
        let mods = keyFlags.map { Self.modifiers($0, optionIsAlt: core.optionAsMeta) } ?? 0
        if selector == #selector(deleteBackward(_:)), var text = committed, !text.isEmpty {
            // The input method committed the last letter composed and passed Delete on: it takes that letter back.
            text.removeLast()
            committed = text
            if text.isEmpty { core.discardMarkedText() }
            return
        }
        sendCommitted()
        switch selector {
        case #selector(insertNewline(_:)), #selector(insertNewlineIgnoringFieldEditor(_:)):
            core.sendKey(.enter, modifiers: mods)
        case #selector(insertTab(_:)), #selector(insertTabIgnoringFieldEditor(_:)):
            core.sendKey(.tab, modifiers: mods)
        case #selector(insertBacktab(_:)):
            core.sendKey(.tab, modifiers: UInt32(TKTerminalModifier.shift.rawValue))
        case #selector(deleteBackward(_:)):
            core.sendKey(.backspace, modifiers: 0)
        case #selector(deleteForward(_:)):
            core.sendKey(.delete, modifiers: 0)
        case #selector(cancelOperation(_:)):
            core.sendKey(.escape, modifiers: 0)
        case #selector(moveUp(_:)):
            core.sendKey(.up, modifiers: 0)
        case #selector(moveDown(_:)):
            core.sendKey(.down, modifiers: 0)
        case #selector(moveLeft(_:)):
            core.sendKey(.left, modifiers: 0)
        case #selector(moveRight(_:)):
            core.sendKey(.right, modifiers: 0)
        default:
            break
        }
    }

    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        let text = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
        // Only a new composition sends what is held first. An empty one while something is held is the input method
        // clearing the composition the commit replaced, which a client that still shows it hears before the key passed
        // on (recorded 2026-12-13): the commit stays held, so a Delete after it still takes it back.
        if !text.isEmpty, committed?.isEmpty == false { sendCommitted() }
        core.setMarkedText(text)
    }

    func unmarkText() {
        core.commitMarkedText()
    }

    func selectedRange() -> NSRange {
        NSRange(location: core.markedText.utf16.count, length: 0)
    }

    func markedRange() -> NSRange {
        core.hasMarkedText ? NSRange(location: 0, length: core.markedText.utf16.count)
            : NSRange(location: NSNotFound, length: 0)
    }

    func hasMarkedText() -> Bool { core.hasMarkedText }

    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? {
        nil
    }

    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }

    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let window else { return .zero }
        let rect = convert(core.cursorRect, to: nil)
        return window.convertToScreen(rect)
    }

    func characterIndex(for point: NSPoint) -> Int { 0 }

    // MARK: Mouse

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    /// Shift held selects locally even while the program tracks the mouse (TerminalViewCore, as the iPad's pointer).
    private func reportsMouse(_ event: NSEvent) -> Bool {
        core.pointerGoesToProgram(shiftHeld: event.modifierFlags.contains(.shift))
    }

    private func mouse(_ event: NSEvent, _ action: TKTerminalMouseAction, _ button: TKTerminalMouseButton) {
        guard let cell = core.screenCell(at: point(event)) else { return }
        // Mouse reports carry Option as Alt whatever the keyboard setting, as before (xterm's Meta-click).
        core.sendMouse(action, button: button, cell: cell, modifiers: Self.modifiers(event.modifierFlags, optionIsAlt: true))
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        // Command-click opens a link, even in a program that tracks the mouse.
        if event.modifierFlags.contains(.command), core.openLink(at: point(event)) { return }
        if reportsMouse(event) {
            mouseButtonDown = .left
            mouse(event, .press, .left)
            return
        }
        let granularity: TerminalSelection.Granularity = switch event.clickCount {
        case 2: .word
        case 3...: .line
        default: .character
        }
        if granularity == .character, event.modifierFlags.contains(.shift), core.selection != nil {
            core.extendSelection(to: point(event))
        } else {
            core.beginSelection(at: point(event), granularity: granularity)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        if reportsMouse(event) {
            mouse(event, .move, .left)
            return
        }
        core.extendSelection(to: point(event))
    }

    override func mouseUp(with event: NSEvent) {
        if mouseButtonDown != .unspecified, core.programWantsMouse {
            mouseButtonDown = .unspecified
            mouse(event, .release, .left)
            return
        }
        mouseButtonDown = .unspecified
        core.endDrag()
        if core.selectedRange() == nil { core.clearSelection() }
    }

    override func rightMouseDown(with event: NSEvent) {
        if reportsMouse(event) {
            mouse(event, .press, .right)
        } else {
            super.rightMouseDown(with: event)
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        if reportsMouse(event) { mouse(event, .release, .right) } else { super.rightMouseUp(with: event) }
    }

    override func otherMouseDown(with event: NSEvent) {
        if reportsMouse(event) { mouse(event, .press, .middle) }
    }

    override func otherMouseUp(with event: NSEvent) {
        if reportsMouse(event) { mouse(event, .release, .middle) }
    }

    override func mouseMoved(with event: NSEvent) {
        updateHover(at: event.locationInWindow, flags: event.modifierFlags)
        if core.model?.mouseTracking == .motion { mouse(event, .move, .unspecified) }
    }

    override func scrollWheel(with event: NSEvent) {
        let mods = Self.modifiers(event.modifierFlags, optionIsAlt: true)
        if event.hasPreciseScrollingDeltas {
            core.wheel(points: event.scrollingDeltaY, at: point(event), modifiers: mods)
        } else {
            // A wheel that turns in notches: its value is in notches, the system's acceleration in it.
            core.wheel(notches: event.scrollingDeltaY, at: point(event), modifiers: mods)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let items = core.popupMenuItems(at: point(event), copyText: { [weak self] text in self?.core.copy(text) },
                                        canPaste: NSPasteboard.general.string(forType: .string) != nil,
                                        copy: { [weak self] in self?.copy(nil) },
                                        paste: { [weak self] in self?.paste(nil) },
                                        selectAll: { [weak self] in self?.selectAll(nil) })
        return NSMenu(terminalItems: items)
    }

    // MARK: Edit menu

    @objc func copy(_ sender: Any?) {
        guard let text = core.selectedText() else { return }
        core.copy(text)
    }

    @objc func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        core.commitMarkedText()
        core.paste(text)
    }

    @objc override func selectAll(_ sender: Any?) {
        core.selectAll()
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)): core.selectedText() != nil || core.programWantsMouse
        case #selector(paste(_:)): NSPasteboard.general.string(forType: .string) != nil && core.model != nil
        case let action?: core.canPerform(action) ?? true
        default: true
        }
    }
}

#endif
