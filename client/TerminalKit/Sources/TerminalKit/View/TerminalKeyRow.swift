//
//  @file        TerminalKeyRow.swift
//  @description The iPad's and iPhone's terminal key row (SiliconDesk's Docs/SDTERM-2.md §8.2): the row above the
//               software keyboard with the keys it lacks, chosen per device in the settings from a palette — esc, tab,
//               ctrl, alt, the arrows, Home, End, Page Up and Down, | ~ / - `, Control-C, -D, -R — and two buttons that
//               open menus the engine's user gives: Snippets and Hosts (sdterm's Snippets and Connect to).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-20
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalKeyRow.swift on 2026-10-23.
//  Changed: the Snippets and Hosts buttons show the items the engine's user gives (TerminalViewCore.rowMenu), not the
//  menus of a SiliconDesk window; the keys and whether the row shows with a hardware keyboard come with the settings
//  (TerminalSettings, TerminalUIView.setKeyRow) instead of being read from UserDefaults; the row scrolls sideways when
//  its keys do not fit (Docs/design/04-APP.md §4: eleven keys do not fit across a phone held upright), and a row with
//  no keys is not shown. The Snippets button opens the engine's user's own view instead of a menu when it gives one
//  (TerminalHooks.openSnippets: the iPhone's snippets sheet, design ROUND3.md §3.3).
//
//  The keys are kept in palette order whatever order they were chosen in, so the row always reads the same way: the
//  design's (README §4), ⌨ esc tab ctrl ↑ ↓ ← → { } | ~ / -, which is also the default. ⌨ hides the on-screen keyboard
//  and leaves the row docked at the bottom, the terminal taking the height (the view's input view becomes an empty
//  one); ⌨ again, or a tap on the terminal, brings it back.
//
//  How the row looks is the engine's user's (TerminalKeyRowStyle, through the SwiftUI environment): sdTerm's colours,
//  heights and radii; the system's buttons without one.
//
//  With a hardware keyboard connected (GameController's GCKeyboard) the row is not shown unless the settings say so
//  (TerminalPreferences.keyRowWithKeyboardKey) or the on-screen keyboard is up all the same: iPadOS shows an input
//  accessory view with a hardware keyboard too, alone at the bottom of the screen, and the terminal gave up its height
//  (Kennt, iPad Pro M5 with the Magic Keyboard, 2026-10-21). The on-screen keyboard can be up with a hardware keyboard
//  connected (an iPad set to show it, the iPad Pro of the 2nd generation on 2026-10-21: a 387-point keyboard with
//  GCKeyboard connected), and it still lacks the row's keys: whether it is up is read from the keyboard's frame
//  (`SoftwareKeyboard`, taller than any bar). The terminal view asks `TerminalKeyRowVisibility.shown(withKeyboard:)` and
//  reloads its input views when that changes (`TerminalKeyRowVisibility.changed`).
//
//  ctrl and alt latch for one key (the next key or character goes with them, and the latch lets go); an arrow, Page Up
//  or Page Down held repeats, as a hardware key does. The row follows a change of the setting at once.
//
//  Scrolling: the keys fill the row's width when they fit, and keep their own widths and scroll sideways when they do
//  not. An edge with more keys beyond it fades out (`fade`), so the key cut there reads as more to scroll to, not as a
//  row drawn too wide (Kennt, iPhone 13, 2026-10-24). While the row can scroll, a press waits a moment (the scroll view's delay) so a drag across the keys scrolls
//  instead of pressing one; while it cannot, keys answer at once.
//

import Foundation
import SwiftUI

/// A key the row can hold.
public enum TerminalRowKey: String, CaseIterable, Identifiable, Sendable {
    // In the order the row shows them (design README §4: ⌨ esc tab ctrl ↑ ↓ ← → { } | ~ / -), then the rest.
    case keyboard
    case escape = "esc"
    case tab
    case control = "ctrl"
    case alt
    case up, down, left, right
    case snippets
    case pipe = "|"
    case tilde = "~"
    case slash = "/"
    case dash = "-"
    case backtick = "`"
    case home, end
    case pageUp = "pgup"
    case pageDown = "pgdn"
    case controlC = "^C"
    case controlD = "^D"
    case controlR = "^R"
    case hosts

    public var id: String { rawValue }

    /// The key's face.
    public var title: String {
        switch self {
        case .up: "↑"
        case .down: "↓"
        case .left: "←"
        case .right: "→"
        case .home: "home"
        case .end: "end"
        case .pageUp: "pg↑"
        case .pageDown: "pg↓"
        case .keyboard: "⌨"
        case .snippets: "{ }"
        case .hosts: "Hosts"
        default: rawValue
        }
    }

    /// What it is, for the setting's list and for VoiceOver.
    public var name: String {
        switch self {
        case .keyboard: "Show or Hide the Keyboard"
        case .escape: "Escape"
        case .tab: "Tab"
        case .control: "Control (for the next key)"
        case .alt: "Alt (for the next key)"
        case .up: "Up Arrow"
        case .down: "Down Arrow"
        case .left: "Left Arrow"
        case .right: "Right Arrow"
        case .home: "Home"
        case .end: "End"
        case .pageUp: "Page Up"
        case .pageDown: "Page Down"
        case .pipe: "Vertical Bar |"
        case .tilde: "Tilde ~"
        case .slash: "Slash /"
        case .dash: "Hyphen -"
        case .backtick: "Backtick `"
        case .controlC: "Control-C (interrupt)"
        case .controlD: "Control-D (end of input)"
        case .controlR: "Control-R (search history)"
        case .snippets: "Snippets (a menu)"
        case .hosts: "Hosts (a menu)"
        }
    }

    /// A key that repeats while held.
    public var repeats: Bool { [.up, .down, .left, .right, .pageUp, .pageDown].contains(self) }

    /// A button that opens a menu (its items are the engine's user's) rather than a key.
    public var opensMenu: Bool { self == .snippets || self == .hosts }

    /// The design's row (README §4): the keyboard's key, esc, tab, ctrl, the arrows, snippets, | ~ / -.
    public static let defaults: [TerminalRowKey] = [.keyboard, .escape, .tab, .control, .up, .down, .left, .right,
                                                    .snippets, .pipe, .tilde, .slash, .dash]

    /// A key drawn in the row's accent (the keyboard's and the snippets' keys, README §4).
    var accented: Bool { self == .keyboard || self == .snippets }

    /// What is stored for a row with no keys (an empty value is no choice yet: the defaults).
    static let noKeys = "none"

    /// The stored choice (comma-separated raw values) in palette order; the defaults when there is none.
    public static func resolved(_ raw: String?) -> [TerminalRowKey] {
        guard let raw, !raw.isEmpty else { return defaults }
        if raw == noKeys { return [] }
        let chosen = Set(raw.split(separator: ",").compactMap { TerminalRowKey(rawValue: String($0)) })
        return allCases.filter(chosen.contains)
    }

    /// keys as stored.
    public static func stored(_ keys: [TerminalRowKey]) -> String {
        keys.isEmpty ? noKeys : allCases.filter(keys.contains).map(\.rawValue).joined(separator: ",")
    }
}

/// How the key row looks, given by the engine's user (`terminalKeyRowStyle` in the SwiftUI environment). A colour left
/// nil is the system's; the row's height and its keys' are points.
public struct TerminalKeyRowStyle: Equatable, Sendable {
    public var background: Color?
    public var key: Color?
    public var text: Color?
    /// The keyboard's and the snippets' keys' text, and a latched modifier's background.
    public var accent: Color?
    /// A latched modifier's text.
    public var onAccent: Color?
    /// The line along the row's top.
    public var separator: Color?
    /// The 1-point shadow under each key.
    public var keyShadow: Color?
    public var rowHeight: CGFloat = 44
    public var keyHeight: CGFloat = 34
    public var keyRadius: CGFloat = 8
    /// The least width of a key, and of one whose face has three letters or more ("esc", "ctrl").
    public var keyWidth: CGFloat = 40
    public var wordKeyWidth: CGFloat = 50
    public var fontSize: CGFloat = 13.5

    public init(background: Color? = nil, key: Color? = nil, text: Color? = nil, accent: Color? = nil,
                onAccent: Color? = nil, separator: Color? = nil, keyShadow: Color? = nil, rowHeight: CGFloat = 44,
                keyHeight: CGFloat = 34, keyRadius: CGFloat = 8, keyWidth: CGFloat = 40, wordKeyWidth: CGFloat = 50,
                fontSize: CGFloat = 13.5) {
        self.background = background
        self.key = key
        self.text = text
        self.accent = accent
        self.onAccent = onAccent
        self.separator = separator
        self.keyShadow = keyShadow
        self.rowHeight = rowHeight
        self.keyHeight = keyHeight
        self.keyRadius = keyRadius
        self.keyWidth = keyWidth
        self.wordKeyWidth = wordKeyWidth
        self.fontSize = fontSize
    }

    /// The system's look: no colours of the engine's user.
    var isSystem: Bool { background == nil && key == nil }
}

extension EnvironmentValues {
    /// The key row's look in the panes below (TerminalKeyRowStyle).
    @Entry public var terminalKeyRowStyle = TerminalKeyRowStyle()
}

#if os(iOS)
import GameController
import UIKit

/// Whether the key row is shown: always with the on-screen keyboard; with a hardware keyboard, only when chosen
/// (`withKeyboard`, the settings' TerminalSettings.keyRowWithKeyboard).
@MainActor enum TerminalKeyRowVisibility {
    /// Posted when what `shown` says may have changed: a keyboard came or went, or the on-screen keyboard rose or fell.
    /// A constant name, read from the keyboard notifications' Sendable closures too.
    nonisolated static let changed = Notification.Name("TerminalKit.keyRowVisibility")

    static func shown(withKeyboard: Bool) -> Bool {
        GCKeyboard.coalesced == nil || SoftwareKeyboard.shared.isUp || withKeyboard
    }
}

/// Whether the on-screen keyboard is up, from the keyboard's frame as UIKit announces it: a frame taller than
/// `minimumHeight` is the keyboard itself; a shorter one is only a bar (the key row, or the system's shortcuts bar with
/// a hardware keyboard). Starts watching when first asked.
@MainActor final class SoftwareKeyboard {
    static let shared = SoftwareKeyboard()
    /// Taller than the key row (44 points) and the shortcuts bar, shorter than any on-screen keyboard (the smallest,
    /// an iPad's floating one, is over 200).
    static let minimumHeight: CGFloat = 150

    private(set) var isUp = false

    private init() {
        let center = NotificationCenter.default
        for name in [UIResponder.keyboardWillShowNotification, UIResponder.keyboardWillChangeFrameNotification] {
            center.addObserver(forName: name, object: nil, queue: .main) { note in
                let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect) ?? .zero
                MainActor.assumeIsolated { SoftwareKeyboard.shared.set(frame.height > Self.minimumHeight) }
            }
        }
        center.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { SoftwareKeyboard.shared.set(false) }
        }
        for name in [Notification.Name.GCKeyboardDidConnect, .GCKeyboardDidDisconnect] {
            center.addObserver(forName: name, object: nil, queue: .main) { _ in
                NotificationCenter.default.post(name: TerminalKeyRowVisibility.changed, object: nil)
            }
        }
    }

    private func set(_ up: Bool) {
        guard up != isUp else { return }
        isUp = up
        NotificationCenter.default.post(name: TerminalKeyRowVisibility.changed, object: nil)
    }
}

/// The row itself: a button per key the setting holds, rebuilt when it changes, in a scroll view.
final class TerminalKeyRowBar: UIInputView, UIScrollViewDelegate {
    /// A key was pressed; a repeating key held calls `repeatStart` with what to repeat, and `repeatEnd` when let go.
    private let onKey: (TerminalRowKey) -> Void
    private let repeatStart: (TerminalRowKey) -> Void
    private let repeatEnd: () -> Void
    /// The items of a menu button's menu (Snippets, Hosts), read when it opens.
    private let menu: @MainActor (TerminalRowKey) -> [TerminalMenuItem]
    /// What a menu button does instead of its menu, when the engine's user has a view of its own for it.
    private let opens: @MainActor (TerminalRowKey) -> (@MainActor () -> Void)?
    private let scroll = TerminalKeyRowScrollView()
    private let stack = UIStackView()
    /// The scroll view's mask: an edge with keys beyond it fades over `fadeWidth` points.
    private let fade = CAGradientLayer()
    private static let fadeWidth: CGFloat = 28
    private var buttons: [TerminalRowKey: UIButton] = [:]
    private var shown: [TerminalRowKey] = []
    private var latched: Set<TerminalRowKey> = []
    /// The look the row was made with (a change makes a new row: TerminalUIView), and its top line.
    let style: TerminalKeyRowStyle
    private let separator = UIView()
    /// The on-screen keyboard is up (⌨'s face says what pressing it does).
    private var keyboardShown = true

    init(keys: [TerminalRowKey], style: TerminalKeyRowStyle = TerminalKeyRowStyle(),
         onKey: @escaping (TerminalRowKey) -> Void,
         repeatStart: @escaping (TerminalRowKey) -> Void, repeatEnd: @escaping () -> Void,
         menu: @escaping @MainActor (TerminalRowKey) -> [TerminalMenuItem],
         opens: @escaping @MainActor (TerminalRowKey) -> (@MainActor () -> Void)? = { _ in nil }) {
        self.onKey = onKey
        self.repeatStart = repeatStart
        self.repeatEnd = repeatEnd
        self.menu = menu
        self.opens = opens
        self.style = style
        super.init(frame: CGRect(x: 0, y: 0, width: 0, height: style.rowHeight),
                   inputViewStyle: style.isSystem ? .keyboard : .default)
        allowsSelfSizing = true
        if let background = style.background { backgroundColor = UIColor(background) }
        if let line = style.separator {
            separator.backgroundColor = UIColor(line)
            separator.translatesAutoresizingMaskIntoConstraints = false
            addSubview(separator)
            NSLayoutConstraint.activate([
                separator.topAnchor.constraint(equalTo: topAnchor),
                separator.leadingAnchor.constraint(equalTo: leadingAnchor),
                separator.trailingAnchor.constraint(equalTo: trailingAnchor),
                separator.heightAnchor.constraint(equalToConstant: 1),
            ])
        }
        scroll.showsHorizontalScrollIndicator = false
        scroll.alwaysBounceHorizontal = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.delegate = self
        fade.startPoint = CGPoint(x: 0, y: 0.5)
        fade.endPoint = CGPoint(x: 1, y: 0.5)
        scroll.layer.mask = fade
        addSubview(scroll)
        stack.axis = .horizontal
        stack.spacing = 6
        stack.distribution = .fillProportionally
        stack.translatesAutoresizingMaskIntoConstraints = false
        scroll.addSubview(stack)
        // The keys fill the row when they fit (the low-priority equal width gives way to the buttons' own widths when
        // they do not), and the scroll view's content is the stack.
        let fill = stack.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor)
        fill.priority = .defaultLow
        // The keys centred in the row's height: (row - key) / 2 above and below.
        let inset = max(2, (style.rowHeight - style.keyHeight) / 2)
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: topAnchor, constant: inset),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -inset),
            stack.leadingAnchor.constraint(equalTo: scroll.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scroll.contentLayoutGuide.trailingAnchor),
            stack.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
            stack.heightAnchor.constraint(equalTo: scroll.frameLayoutGuide.heightAnchor),
            stack.widthAnchor.constraint(greaterThanOrEqualTo: scroll.frameLayoutGuide.widthAnchor),
            fill,
        ])
        show(keys)
        // A shadow's colour is a CGColor, fixed when made: light and dark each have their own.
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (bar: TerminalKeyRowBar, _: UITraitCollection) in
            for button in bar.buttons.values { bar.shade(button) }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        // The keys laid out first, so the content's width is known for what follows.
        scroll.layoutIfNeeded()
        // A press waits to tell a tap from a drag only while there is something to scroll.
        scroll.delaysContentTouches = scroll.contentSize.width > scroll.bounds.width + 0.5
        updateFade()
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { updateFade() }

    /// Fades the edges with keys beyond them; an edge at the end of the keys stays sharp.
    private func updateFade() {
        let width = scroll.bounds.width
        guard width > 0 else { return }
        let more = scroll.contentSize.width - width
        let before = scroll.contentOffset.x > 0.5
        let after = more > 0.5 && scroll.contentOffset.x < more - 0.5
        let edge = min(Self.fadeWidth / width, 0.5)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // In the scroll view's own coordinates, which move with its offset.
        fade.frame = scroll.bounds
        fade.colors = [before ? UIColor.clear : UIColor.black, .black, .black, after ? UIColor.clear : UIColor.black]
            .map(\.cgColor)
        fade.locations = [0, NSNumber(value: Double(edge)), NSNumber(value: Double(1 - edge)), 1]
        CATransaction.commit()
    }

    /// Shows `keys` (the settings' choice), rebuilding the row when they changed.
    func show(_ keys: [TerminalRowKey]) {
        guard keys != shown || buttons.isEmpty else { return }
        shown = keys
        for view in stack.arrangedSubviews { view.removeFromSuperview() }
        buttons = [:]
        for key in shown {
            let button = UIButton(configuration: configuration(key, latched: latched.contains(key)))
            button.accessibilityLabel = key.name
            if !style.isSystem {
                button.translatesAutoresizingMaskIntoConstraints = false
                let least = key.title.count >= 3 ? style.wordKeyWidth : style.keyWidth
                NSLayoutConstraint.activate([
                    button.heightAnchor.constraint(equalToConstant: style.keyHeight),
                    button.widthAnchor.constraint(greaterThanOrEqualToConstant: least),
                ])
                shade(button)
            }
            button.accessibilityIdentifier = "keyrow.\(key.rawValue)"
            if key.opensMenu, let open = opens(key) {
                // The engine's user's own view (the iPhone's snippets sheet) instead of a menu, named as what it opens.
                button.accessibilityLabel = key.title
                button.addAction(UIAction { _ in open() }, for: .primaryActionTriggered)
            } else if key.opensMenu {
                // The engine's user's items, read when the menu opens.
                button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
                    MainActor.assumeIsolated {
                        let items = self?.menu(key) ?? []
                        completion(items.isEmpty ? [UIAction(title: "Nothing here", attributes: .disabled) { _ in }]
                                                 : UIMenu.terminal(items).children)
                    }
                }])
                button.showsMenuAsPrimaryAction = true
            } else if key.repeats {
                button.addAction(UIAction { [weak self] _ in self?.onKey(key); self?.repeatStart(key) }, for: .touchDown)
                for event: UIControl.Event in [.touchUpInside, .touchUpOutside, .touchCancel] {
                    button.addAction(UIAction { [weak self] _ in self?.repeatEnd() }, for: event)
                }
            } else {
                button.addAction(UIAction { [weak self] _ in self?.onKey(key) }, for: .primaryActionTriggered)
            }
            buttons[key] = button
            stack.addArrangedSubview(button)
        }
        setNeedsLayout()
    }

    private func configuration(_ key: TerminalRowKey, latched: Bool) -> UIButton.Configuration {
        let keyboardSymbol = keyboardShown ? "keyboard.chevron.compact.down" : "keyboard"
        guard !style.isSystem else {
            var config = latched ? UIButton.Configuration.filled() : UIButton.Configuration.gray()
            if key == .keyboard { config.image = UIImage(systemName: keyboardSymbol) } else { config.title = key.title }
            config.buttonSize = .small
            return config
        }
        var config = UIButton.Configuration.plain()
        let text = latched ? style.onAccent : key.accented ? style.accent : style.text
        config.baseForegroundColor = text.map(UIColor.init) ?? .label
        config.background.backgroundColor = (latched ? style.accent : style.key).map(UIColor.init)
        config.background.cornerRadius = style.keyRadius
        config.cornerStyle = .fixed
        config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 10, bottom: 0, trailing: 10)
        if key == .keyboard {
            config.image = UIImage(systemName: keyboardSymbol)
            config.preferredSymbolConfigurationForImage = UIImage.SymbolConfiguration(pointSize: style.fontSize + 1,
                                                                                     weight: .medium)
        } else {
            var title = AttributedString(key.title)
            title.font = UIFont.monospacedSystemFont(ofSize: style.fontSize, weight: .medium)
            config.attributedTitle = title
        }
        return config
    }

    /// The 1-point shadow under a key (README §4's keyShadow), in the appearance the row is shown in.
    private func shade(_ button: UIButton) {
        guard let shadow = style.keyShadow else { return }
        button.layer.shadowColor = UIColor(shadow).resolvedColor(with: traitCollection).cgColor
        button.layer.shadowOffset = CGSize(width: 0, height: 1)
        button.layer.shadowRadius = 0
        button.layer.shadowOpacity = 1
    }

    /// The on-screen keyboard rose or fell: ⌨ shows what pressing it does next.
    func setKeyboardShown(_ shownNow: Bool) {
        guard shownNow != keyboardShown else { return }
        keyboardShown = shownNow
        buttons[.keyboard]?.configuration = configuration(.keyboard, latched: false)
    }

    /// ctrl or alt is latched for the next key (drawn filled), or let go.
    func setLatched(_ key: TerminalRowKey, _ on: Bool) {
        if on { latched.insert(key) } else { latched.remove(key) }
        buttons[key]?.configuration = configuration(key, latched: on)
    }
}

/// The row's scroll view: a drag that starts on a key scrolls the row (UIScrollView leaves a touch on a control to the
/// control unless told otherwise).
private final class TerminalKeyRowScrollView: UIScrollView {
    override func touchesShouldCancel(in view: UIView) -> Bool { true }
}
#endif
