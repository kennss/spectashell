//
//  @file        TerminalSettingsStore.swift
//  @description The device's terminal settings (Docs/DESIGN.md §6.3), kept in UserDefaults under TerminalKit's keys
//               (TerminalPreferences) and handed to every pane as TerminalSettings: a change shows in every pane at
//               once.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The engine reads no UserDefaults (TerminalKit's TerminalPaneView takes its settings); the keys are its conventions,
//  so the app and the engine name each setting the same way. Settings stay on the device: fonts and sizes differ by
//  device, so they are not synced (DESIGN.md §6.7).
//
//  `shellIntegration` and `commandNotice` are the app's own: whether new local shells start with shell integration, and
//  after how long a command's end is announced (sdterm's Options ▸ Shell Integration, Notify When a Command Ends).
//

import Foundation
import Observation
import TerminalKit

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

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let size = defaults.object(forKey: TerminalPreferences.fontSizeKey) as? Double
        fontSize = TerminalPreferences.clamped(size ?? TerminalPreferences.defaultFontSize)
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
        fontSize = TerminalPreferences.defaultFontSize
    }
}
