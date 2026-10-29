//
//  @file        TerminalSettingsStore.swift
//  @description The device's terminal settings (Docs/design/04-APP.md §3), kept in UserDefaults under TerminalKit's
//               keys (TerminalPreferences) and handed to every pane as TerminalSettings: a change shows in every pane
//               at once.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The engine reads no UserDefaults (TerminalKit's TerminalPaneView takes its settings); the keys are its conventions,
//  so the app and the engine name each setting the same way. Settings stay on the device: fonts and sizes differ by
//  device, so they are not synced (06-SYNC.md §1).
//
//  `shellIntegration` and `commandNotice` are the app's own: whether new local shells start with shell integration, and
//  after how long a command's end is announced (sdterm's Options ▸ Shell Integration, Notify When a Command Ends); and
//  `webLinksBeside`, whether a link of the web a shell prints opens in a page beside it (05-WINDOWS.md §2); and
//  `searchEngine`, what a page's address field searches with.
//
//  `appearance` is the app's light or dark, or the system's (Settings ▸ Colours): the windows and sheets take it, and the
//  terminal's Automatic scheme follows it, since that scheme follows the view's appearance (TerminalKit's TerminalTheme).
//
//  The text size starts at the device's default (`defaultFontSize`): the engine's for the Mac and the iPad, and its
//  smaller iPhone size on an iPhone, so a phone held upright shows a usable width (04-APP.md §4).
//

import Foundation
import Observation
import SwiftUI
import TerminalKit
#if os(iOS)
import UIKit
#endif

@MainActor @Observable
final class TerminalSettingsStore {
    static let shellIntegrationKey = "terminal.shellIntegration"

    private let defaults: UserDefaults

    var fontSize: Double { didSet { defaults.set(fontSize, forKey: TerminalPreferences.fontSizeKey) } }
    var font: TerminalFontChoice { didSet { defaults.set(font.rawValue, forKey: TerminalPreferences.fontKey) } }
    var colorScheme: TerminalColorScheme {
        didSet { defaults.set(colorScheme.rawValue, forKey: TerminalPreferences.colorSchemeKey) }
    }
    var optionAsMeta: Bool { didSet { defaults.set(optionAsMeta, forKey: TerminalPreferences.optionAsMetaKey) } }
    var bell: TerminalBell { didSet { defaults.set(bell.rawValue, forKey: TerminalPreferences.bellKey) } }
    var scrollBar: TerminalScrollBarSetting {
        didSet { defaults.set(scrollBar.rawValue, forKey: TerminalPreferences.scrollBarKey) }
    }
    var shellIntegration: Bool { didSet { defaults.set(shellIntegration, forKey: Self.shellIntegrationKey) } }
    var commandNotice: CommandNotice { didSet { defaults.set(commandNotice.rawValue, forKey: CommandNotice.key) } }
    /// A line under each pane: the program in front, its folder, its branch and its ports (View ▸ Show Status Line).
    var showStatusLine: Bool { didSet { defaults.set(showStatusLine, forKey: Self.statusLineKey) } }
    static let statusLineKey = "terminal.statusLine"
    /// The iPad's and iPhone's key row, in the palette's order, and whether it shows with a hardware keyboard too
    /// (TerminalPreferences' keys).
    var keyRow: [TerminalRowKey] {
        didSet { defaults.set(TerminalRowKey.stored(keyRow), forKey: TerminalPreferences.keyRowKey) }
    }
    var keyRowWithKeyboard: Bool {
        didSet { defaults.set(keyRowWithKeyboard, forKey: TerminalPreferences.keyRowWithKeyboardKey) }
    }
    /// The app's light or dark, or the system's.
    var appearance: AppAppearance { didSet { defaults.set(appearance.rawValue, forKey: AppAppearance.key) } }
    /// A link of the web a shell prints opens in a page beside it, not in the system's browser (05-WINDOWS.md §2): on
    /// by default on the iPad and iPhone, where going to Safari and back is what the pane spares (Kennt, 2026-10-27),
    /// off on the Mac, whose browser is a window beside.
    var webLinksBeside: Bool { didSet { defaults.set(webLinksBeside, forKey: Self.webLinksBesideKey) } }
    static let webLinksBesideKey = "terminal.webLinksBeside"
    /// What a page's address field searches with (WebPage.typedURL).
    var searchEngine: SearchEngine { didSet { defaults.set(searchEngine.rawValue, forKey: SearchEngine.key) } }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let size = defaults.object(forKey: TerminalPreferences.fontSizeKey) as? Double
        fontSize = TerminalPreferences.clamped(size ?? Self.defaultFontSize)
        font = defaults.string(forKey: TerminalPreferences.fontKey).map(TerminalFontChoice.init(rawValue:)) ?? .automatic
        colorScheme = defaults.string(forKey: TerminalPreferences.colorSchemeKey)
            .flatMap(TerminalColorScheme.init(rawValue:)) ?? .automatic
        optionAsMeta = defaults.bool(forKey: TerminalPreferences.optionAsMetaKey)
        bell = TerminalBell.resolved(defaults.string(forKey: TerminalPreferences.bellKey))
        scrollBar = TerminalScrollBarSetting.resolved(defaults.string(forKey: TerminalPreferences.scrollBarKey))
        shellIntegration = defaults.object(forKey: Self.shellIntegrationKey) as? Bool ?? true
        commandNotice = defaults.string(forKey: CommandNotice.key).flatMap(CommandNotice.init(rawValue:)) ?? .default
        showStatusLine = defaults.object(forKey: Self.statusLineKey) as? Bool ?? true
        keyRow = TerminalRowKey.resolved(defaults.string(forKey: TerminalPreferences.keyRowKey))
        keyRowWithKeyboard = defaults.bool(forKey: TerminalPreferences.keyRowWithKeyboardKey)
        appearance = defaults.string(forKey: AppAppearance.key).flatMap(AppAppearance.init(rawValue:)) ?? .system
        searchEngine = defaults.string(forKey: SearchEngine.key).flatMap(SearchEngine.init(rawValue:)) ?? .default
        #if os(macOS)
        webLinksBeside = defaults.object(forKey: Self.webLinksBesideKey) as? Bool ?? false
        #else
        webLinksBeside = defaults.object(forKey: Self.webLinksBesideKey) as? Bool ?? true
        #endif
    }

    /// What the panes draw with.
    var settings: TerminalSettings {
        TerminalSettings(fontSize: fontSize, font: font, colorScheme: colorScheme, optionAsMeta: optionAsMeta,
                         bell: bell, scrollBar: scrollBar, keyRow: keyRow, keyRowWithKeyboard: keyRowWithKeyboard)
    }

    // MARK: Text size (View menu)

    var canMakeBigger: Bool { TerminalPreferences.bigger(fontSize) != nil }
    var canMakeSmaller: Bool { TerminalPreferences.smaller(fontSize) != nil }

    func makeBigger() {
        if let size = TerminalPreferences.bigger(fontSize) { fontSize = size }
    }

    func makeSmaller() {
        if let size = TerminalPreferences.smaller(fontSize) { fontSize = size }
    }

    func actualSize() {
        fontSize = Self.defaultFontSize
    }

    /// This device's default text size: the iPhone's own, else the engine's (the Mac's, the iPad's).
    static var defaultFontSize: Double {
        #if os(iOS)
        if UIDevice.current.userInterfaceIdiom == .phone { return TerminalPreferences.phoneFontSize }
        #endif
        return TerminalPreferences.defaultFontSize
    }
}

/// The app's appearance: the system's light or dark, or one of them always (Settings ▸ Colours ▸ Appearance).
enum AppAppearance: String, CaseIterable, Identifiable {
    case system, light, dark

    static let key = "app.appearance"

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "Automatic"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    /// What a window is told to be; nil: the system's.
    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
