//
//  @file        TerminalPreferences.swift
//  @description The device's terminal preferences: the font size, whether Option acts as Meta (SiliconDesk's
//               PROTOCOL.md §7.5), the keys the font and colours were kept under before they synced, the bell
//               (TerminalBell), the scroll bar
//               (TerminalScrollBarSetting) and the key row (TerminalRowKey) — their ranges, defaults and the
//               UserDefaults keys they are kept under. The engine's user keeps and reads them and hands them to the
//               views (TerminalSettings), so every terminal follows a change at once and it lasts across launches.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-15
//  @lastUpdated 2026-10-31
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalPreferences.swift on 2026-10-23.
//
//  Font sizes are points, within `fontSizes`; Bigger and Smaller step by 1 point up to 16 and by 2 above, as type sizes
//  usually go. The default is 13 on a Mac and 14 on an iPad; on an iPhone it is `phoneFontSize`, which the engine's user
//  picks (the device's idiom is the main actor's to read, and these values are read anywhere).
//
//  Option as Meta: off by default, as in macOS Terminal, so Option types the keyboard's other characters (é, ©, …).
//  On, Option with a character key sends it with Alt, which the emulator turns into ESC and the character (Emacs,
//  shells' word commands). Option-Left/Right move by word either way, as macOS Terminal does.
//

import Foundation

public enum TerminalPreferences {
    public static let fontSizeKey = "terminal.fontSize"
    /// The device's font until 2026-10-31, a TerminalFontChoice raw value: the engine's user reads it once into the
    /// looks it keeps and syncs (Docs/design/09-LOOKS.md §6), then removes it.
    public static let fontKey = "terminal.font"
    public static let optionAsMetaKey = "terminal.optionAsMeta"
    /// The device's colour scheme until 2026-10-31 ("automatic", "basicLight", "cde", "solarizedDark", …): read once
    /// into the looks, as `fontKey` is.
    public static let colorSchemeKey = "terminal.colors"
    /// A TerminalBell raw value; `TerminalBell.default` when absent or unknown.
    public static let bellKey = "terminal.bell"
    /// A TerminalScrollBarSetting raw value; `TerminalScrollBarSetting.default` when absent or unknown.
    public static let scrollBarKey = "terminal.scrollBar"
    /// The iPad's and iPhone's key row: TerminalRowKey raw values, comma-separated; `TerminalRowKey.defaults` when
    /// absent.
    public static let keyRowKey = "terminal.keyRow"
    /// Whether the key row shows while a hardware keyboard is connected too; off when absent (the row is for the
    /// on-screen keyboard: with a hardware one iPadOS puts it alone at the bottom of the screen, where it only takes
    /// room from the terminal).
    public static let keyRowWithKeyboardKey = "terminal.keyRowWithKeyboard"

    public static var defaultFontSize: Double {
        #if os(macOS)
        13
        #else
        14
        #endif
    }

    /// The default on an iPhone (design ROUND3.md §9: 12 pt, chosen on an iPhone 13 held upright in M5): smaller than the
    /// iPad's, so a phone held upright still shows a usable width.
    public static let phoneFontSize: Double = 12

    public static let fontSizes: ClosedRange<Double> = 9...36

    public static func clamped(_ size: Double) -> Double {
        size.isFinite ? min(max(size, fontSizes.lowerBound), fontSizes.upperBound) : defaultFontSize
    }

    /// The next size up, or nil at the largest.
    public static func bigger(_ size: Double) -> Double? {
        let next = clamped(size) + (size < 16 ? 1 : 2)
        return next <= fontSizes.upperBound ? next : nil
    }

    /// The next size down, or nil at the smallest.
    public static func smaller(_ size: Double) -> Double? {
        let next = clamped(size) - (size > 16 ? 2 : 1)
        return next >= fontSizes.lowerBound ? next : nil
    }
}

/// What a terminal does when its program rings the bell (BEL: readline at the end of a line, a failed completion).
public enum TerminalBell: String, CaseIterable, Identifiable, Sendable {
    /// The Mac's alert sound, as macOS Terminal does by default.
    case sound
    /// The terminal lights up for a moment.
    case flash
    case off

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .sound: "Sound"
        case .flash: "Flash"
        case .off: "Off"
        }
    }

    /// The choices this device offers: an iPad has no alert sound to play.
    public static var available: [TerminalBell] {
        #if os(macOS)
        [.sound, .flash, .off]
        #else
        [.flash, .off]
        #endif
    }

    /// Sound on a Mac, Flash on an iPad.
    public static var `default`: TerminalBell {
        #if os(macOS)
        .sound
        #else
        .flash
        #endif
    }

    /// The stored choice, or the default when there is none or this device does not offer it.
    public static func resolved(_ raw: String?) -> TerminalBell {
        raw.flatMap(TerminalBell.init(rawValue:)).flatMap { available.contains($0) ? $0 : nil } ?? .default
    }
}

/// Whether a terminal shows its scroll bar (TerminalScrollBar.swift): over its right edge while it scrolls or is
/// scrolled back (the default, as the Mac's and the iPad's own scroll bars), always at its right as dtterm's, or not.
public enum TerminalScrollBarSetting: String, CaseIterable, Identifiable, Sendable {
    /// Always at the right of the terminal, taking its width.
    case shown
    /// Over the terminal's right edge while it scrolls or is scrolled back.
    case whileScrolling
    case off

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .shown: "Always"
        case .whileScrolling: "While Scrolling"
        case .off: "Off"
        }
    }

    /// The choices, the same on every device.
    public static let available: [TerminalScrollBarSetting] = [.whileScrolling, .shown, .off]

    /// While scrolling: the bar takes no room, so it never changes a terminal's width.
    public static let `default`: TerminalScrollBarSetting = .whileScrolling

    /// The stored choice, or the default when there is none or this device does not offer it.
    public static func resolved(_ raw: String?) -> TerminalScrollBarSetting {
        raw.flatMap(TerminalScrollBarSetting.init(rawValue:)).flatMap { available.contains($0) ? $0 : nil } ?? .default
    }
}
