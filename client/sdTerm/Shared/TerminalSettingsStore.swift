//
//  @file        TerminalSettingsStore.swift
//  @description The device's terminal settings (Docs/design/04-APP.md §3), kept in UserDefaults under TerminalKit's
//               keys (TerminalPreferences) and handed to every pane as TerminalSettings: a change shows in every pane
//               at once.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-07
//
//  The engine reads no UserDefaults (TerminalKit's TerminalPaneView takes its settings); the keys are its conventions,
//  so the app and the engine name each setting the same way. Settings stay on the device (06-SYNC.md §1) — the text
//  size too, as an iPhone's 12 pt is not an iPad's 14 — but for the looks (Docs/design/09-LOOKS.md §6).
//
//  The looks — the font, the Chinese font, ligatures, line spacing, Minimum Contrast and the themes chosen — are one
//  synced value (Sync's Looks), each field with the time it was set, merged field by field with other devices'. A
//  device that never chose writes no field and keeps its default, computed from its languages. Above it, this
//  device's own (`deviceFont`): a Mac's installed font chosen and not taken to every device, which the iPad could not
//  load; choosing a font every device can load clears it. The host's own theme, a layer above both, has its place in
//  09-LOOKS.md §4.1 and nothing sets it yet.
//
//  The looks before 2026-10-31 were this device's alone (terminal.font, terminal.colors): read once into the looks,
//  timed at 1970 so that any choice made since, on any device, wins; a font added on the iPad or iPhone becomes an
//  imported family (FontLibrary.migrateLegacy).
//
//  `shellIntegration` is the app's own: whether new local shells start with shell integration (sdterm's Options ▸ Shell
//  Integration) — after how long a command's end is announced is one of the user's rules, synced, since 2026-10-30
//  (Settings ▸ Notifications, 08-PUSH.md §3.3); and `webLinksBeside`, whether a link of the web a shell prints opens in a page beside it (05-WINDOWS.md §2); and
//  `searchEngine`, what a page's address field searches with.
//
//  `appearance` is the app's light or dark, or the system's (Settings ▸ Colours): the windows and sheets take it, and the
//  terminal's Automatic follows it, since the pane draws the theme of its view's appearance (TerminalKit's
//  TerminalThemePair).
//
//  The text size starts at the device's default (`defaultFontSize`): the engine's for the Mac and the iPad, and its
//  smaller iPhone size on an iPhone, so a phone held upright shows a usable width (04-APP.md §4).
//

import Foundation
import Observation
import SwiftUI
import Sync
import TerminalKit
#if os(iOS)
import UIKit
#endif

@MainActor @Observable
final class TerminalSettingsStore {
    static let shellIntegrationKey = "terminal.shellIntegration"

    private let defaults: UserDefaults

    var fontSize: Double { didSet { defaults.set(fontSize, forKey: TerminalPreferences.fontSizeKey) } }

    // MARK: The looks (see the file notes)

    static let looksKey = "terminal.looks"
    static let deviceFontKey = "terminal.deviceFont"

    /// The looks as they sync.
    var looks: Looks {
        didSet {
            guard looks != oldValue else { return }
            if let data = try? JSONEncoder().encode(looks) { defaults.set(data, forKey: Self.looksKey) }
            onLooksChange()
        }
    }
    /// This device's own font, above the synced one: a Mac's installed font not taken to every device.
    var deviceFont: TerminalFontChoice? {
        didSet { defaults.set(deviceFont?.rawValue, forKey: Self.deviceFontKey) }
    }
    /// The looks changed here: sync sends them.
    @ObservationIgnored var onLooksChange: () -> Void = {}
    /// The imported themes and fonts.
    let themes: ThemeLibrary
    let fonts: FontLibrary

    /// The font chosen: this device's own, the synced one, or the device's default.
    var font: TerminalFontChoice {
        get { deviceFont ?? looks.font.map { TerminalFontChoice(rawValue: $0.value) } ?? .automatic }
        set {
            if Self.isDeviceOnly(newValue) {
                deviceFont = newValue
            } else {
                deviceFont = nil
                looks.font = .init(newValue.rawValue, set: .now)
            }
        }
    }

    /// Whether a font is this device's alone: the Mac's installed fonts are not on the iPad.
    static func isDeviceOnly(_ choice: TerminalFontChoice) -> Bool {
        if case .installed = choice { return true }
        return false
    }

    /// The font Chinese ideographs fall back to; nil: the system's (09-LOOKS.md §3.3).
    var chineseFont: TerminalFontChoice? {
        get { looks.chineseFont.flatMap { $0.value.isEmpty ? nil : TerminalFontChoice(rawValue: $0.value) } }
        set { looks.chineseFont = .init(newValue?.rawValue ?? "", set: .now) }
    }
    var ligatures: Bool {
        get { looks.ligatures?.value ?? false }
        set { looks.ligatures = .init(newValue, set: .now) }
    }
    var lineSpacing: Double {
        get { looks.lineSpacing?.value ?? 1 }
        set { looks.lineSpacing = .init(newValue, set: .now) }
    }
    var minimumContrast: Double {
        get { looks.minimumContrast?.value ?? TerminalSettings.defaultMinimumContrast }
        set { looks.minimumContrast = .init(newValue, set: .now) }
    }
    /// Automatic, or one theme by id (09-LOOKS.md §4.1).
    var themeMode: String {
        get { looks.themeMode?.value ?? Self.automaticThemes }
        set { looks.themeMode = .init(newValue, set: .now) }
    }
    static let automaticThemes = "automatic"
    var lightTheme: String {
        get { looks.lightTheme?.value ?? TerminalThemes.basicLight.id }
        set { looks.lightTheme = .init(newValue, set: .now) }
    }
    var darkTheme: String {
        get { looks.darkTheme?.value ?? TerminalThemes.basicDark.id }
        set { looks.darkTheme = .init(newValue, set: .now) }
    }

    /// Text's choices back to their defaults (Restore Defaults, 09-LOOKS.md §4.5): the device's default font again.
    func restoreTextDefaults() {
        deviceFont = nil
        let now = Date.now
        // No font, as a device that never chose has: each device then draws its own language's default (09-LOOKS.md §3.1,
        // §6). Until 2026-10-31 this wrote the default resolved here, so an English Mac's Restore Defaults gave a Korean
        // iPad JetBrains Mono.
        looks.font = .init("", set: now)
        looks.chineseFont = .init("", set: now)
        looks.ligatures = .init(false, set: now)
        looks.lineSpacing = .init(1, set: now)
        fontSize = Self.defaultFontSize
    }

    /// Colours' choices back to their defaults.
    func restoreColourDefaults() {
        let now = Date.now
        looks.themeMode = .init(Self.automaticThemes, set: now)
        looks.lightTheme = .init(TerminalThemes.basicLight.id, set: now)
        looks.darkTheme = .init(TerminalThemes.basicDark.id, set: now)
        looks.minimumContrast = .init(TerminalSettings.defaultMinimumContrast, set: now)
    }

    /// The themes drawn: Automatic's pair, or one theme twice; an id not found (an imported theme still syncing, or
    /// removed) draws with Automatic's pair, without changing what is stored (09-LOOKS.md §4.1).
    var themePair: TerminalThemePair {
        let light = themes.theme(lightTheme) ?? TerminalThemes.basicLight
        let dark = themes.theme(darkTheme) ?? TerminalThemes.basicDark
        if themeMode != Self.automaticThemes, let theme = themes.theme(themeMode) { return TerminalThemePair(theme) }
        return TerminalThemePair(light: light, dark: dark)
    }

    /// The font drawn: an imported family found by id or name, else the choice when it loads, else the device's
    /// default — and why, to say under the font's name.
    var drawnFont: (choice: TerminalFontChoice, missing: Bool) {
        let chosen = font
        if case .family = chosen {
            if let family = fonts.family(of: chosen) { return (family.choice, false) }
            return (.automatic, true)
        }
        return TerminalFonts.isAvailable(chosen) ? (chosen, false) : (.automatic, true)
    }

    /// How the text is set, for the panes and for sizing a desk.
    var typeface: TerminalTypeface {
        let chinese = chineseFont.map { fonts.family(of: $0)?.choice ?? $0 }
        return TerminalTypeface(font: drawnFont.choice, ligatures: ligatures, lineSpacing: lineSpacing, chinese: chinese)
    }
    var optionAsMeta: Bool { didSet { defaults.set(optionAsMeta, forKey: TerminalPreferences.optionAsMetaKey) } }
    var bell: TerminalBell { didSet { defaults.set(bell.rawValue, forKey: TerminalPreferences.bellKey) } }
    var scrollBar: TerminalScrollBarSetting {
        didSet { defaults.set(scrollBar.rawValue, forKey: TerminalPreferences.scrollBarKey) }
    }
    var shellIntegration: Bool { didSet { defaults.set(shellIntegration, forKey: Self.shellIntegrationKey) } }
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
    /// The Mac asks before it quits (⌘Q): on by default (Kennt, 2026-11-07). Quitting leaves every shell in its keeper,
    /// but closes every window, which a slip of ⌘W's neighbour should not.
    var askBeforeQuitting: Bool { didSet { defaults.set(askBeforeQuitting, forKey: Self.askBeforeQuittingKey) } }
    static let askBeforeQuittingKey = "app.askBeforeQuitting"
    /// What a page's address field searches with (WebPage.typedURL).
    var searchEngine: SearchEngine { didSet { defaults.set(searchEngine.rawValue, forKey: SearchEngine.key) } }

    init(defaults: UserDefaults = AppDefaults.store, folder: URL = AppFolders.support) {
        self.defaults = defaults
        themes = ThemeLibrary(folder: folder.appendingPathComponent("Themes", isDirectory: true))
        fonts = FontLibrary(folder: folder.appendingPathComponent("Fonts", isDirectory: true))
        let size = defaults.object(forKey: TerminalPreferences.fontSizeKey) as? Double
        fontSize = TerminalPreferences.clamped(size ?? Self.defaultFontSize)
        looks = defaults.data(forKey: Self.looksKey).flatMap { try? JSONDecoder().decode(Looks.self, from: $0) } ?? Looks()
        deviceFont = defaults.string(forKey: Self.deviceFontKey).map(TerminalFontChoice.init(rawValue:))
        optionAsMeta = defaults.bool(forKey: TerminalPreferences.optionAsMetaKey)
        bell = TerminalBell.resolved(defaults.string(forKey: TerminalPreferences.bellKey))
        scrollBar = TerminalScrollBarSetting.resolved(defaults.string(forKey: TerminalPreferences.scrollBarKey))
        shellIntegration = defaults.object(forKey: Self.shellIntegrationKey) as? Bool ?? true
        showStatusLine = defaults.object(forKey: Self.statusLineKey) as? Bool ?? true
        keyRow = TerminalRowKey.resolved(defaults.string(forKey: TerminalPreferences.keyRowKey))
        keyRowWithKeyboard = defaults.bool(forKey: TerminalPreferences.keyRowWithKeyboardKey)
        appearance = defaults.string(forKey: AppAppearance.key).flatMap(AppAppearance.init(rawValue:)) ?? .system
        searchEngine = defaults.string(forKey: SearchEngine.key).flatMap(SearchEngine.init(rawValue:)) ?? .default
        askBeforeQuitting = defaults.object(forKey: Self.askBeforeQuittingKey) as? Bool ?? true
        #if os(macOS)
        webLinksBeside = defaults.object(forKey: Self.webLinksBesideKey) as? Bool ?? false
        #else
        webLinksBeside = defaults.object(forKey: Self.webLinksBesideKey) as? Bool ?? true
        #endif
        migrateLooks()
    }

    /// The font and colours kept before the looks synced (file notes), read into them once.
    private func migrateLooks() {
        let epoch = Date(timeIntervalSince1970: 0)
        if let raw = defaults.string(forKey: TerminalPreferences.fontKey) {
            if raw.hasPrefix("file:") {
                let legacy = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                    .appendingPathComponent("TerminalFonts", isDirectory: true)
                if let choice = fonts.migrateLegacy(from: legacy)[String(raw.dropFirst(5))] {
                    looks.font = .init(choice.rawValue, set: epoch)
                }
            } else {
                let choice = TerminalFontChoice(rawValue: raw)
                if Self.isDeviceOnly(choice) { deviceFont = choice } else { looks.font = .init(raw, set: epoch) }
            }
            defaults.removeObject(forKey: TerminalPreferences.fontKey)
        }
        if let raw = defaults.string(forKey: TerminalPreferences.colorSchemeKey) {
            let ids = ["basicLight": "basic-light", "basicDark": "basic-dark", "cde": "cde",
                       "solarizedLight": "solarized-light", "solarizedDark": "solarized-dark"]
            if let id = ids[raw] { looks.themeMode = .init(id, set: epoch) }
            defaults.removeObject(forKey: TerminalPreferences.colorSchemeKey)
        }
    }

    /// What the panes draw with.
    var settings: TerminalSettings {
        let typeface = typeface
        return TerminalSettings(fontSize: fontSize, font: typeface.font, themes: themePair, ligatures: ligatures,
                                lineSpacing: lineSpacing, chineseFont: typeface.chinese,
                                minimumContrast: minimumContrast, optionAsMeta: optionAsMeta, bell: bell,
                                scrollBar: scrollBar, keyRow: keyRow, keyRowWithKeyboard: keyRowWithKeyboard)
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
