//
//  @file        TerminalTheme.swift
//  @description Terminal colour themes — default foreground/background, cursor, selection and the 16 theme colours;
//               the 256-colour cube and grey ramp are computed as xterm does — and the schemes the user picks from
//               (TerminalColorScheme): Automatic, Basic Light and Dark, CDE, Solarized Light and Dark.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalTheme.swift on 2026-10-23.
//
//  Changed: Automatic follows the system's light and dark appearance (Basic Light or Basic Dark; Docs/design/04-APP.md
//  §3); SiliconDesk's followed its own palette's text areas. CDE stays a scheme: the fixed pale grey of a CDE text
//  area.
//
//  The engine's user tells the emulator the colours the views draw with (TerminalColors, `reported`), so a program that
//  picks its colours from the answer to a colour query matches what is drawn (SiliconDesk's PROTOCOL.md §7.2). Basic
//  Light and Dark are also the emulator's defaults when it is told nothing (engine term/osc.go). With Automatic the
//  answer changes with the appearance: the user tells the emulator again when it does.
//
//  Light uses darker theme colours (based on macOS Terminal's "Basic"), so yellow and cyan stay readable on white;
//  dark uses brighter ones.
//

import CoreGraphics

/// The colour theme the user picks for terminals (TerminalPreferences.colorSchemeKey).
public enum TerminalColorScheme: String, CaseIterable, Identifiable, Sendable {
    case automatic, basicLight, basicDark, cde, solarizedLight, solarizedDark

    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .automatic: "Automatic"
        case .basicLight: "Basic Light"
        case .basicDark: "Basic Dark"
        case .cde: "CDE"
        case .solarizedLight: "Solarized Light"
        case .solarizedDark: "Solarized Dark"
        }
    }

    /// The theme drawn: Automatic resolved for the system's appearance (`dark`).
    func theme(dark: Bool) -> TerminalTheme {
        switch self {
        case .automatic: dark ? .dark : .light
        case .basicLight: .light
        case .basicDark: .dark
        case .cde: .cde
        case .solarizedLight: .solarizedLight
        case .solarizedDark: .solarizedDark
        }
    }

    /// A small sample for choosing: background, foreground and the normal colours 1-6, resolved for the system's
    /// appearance (`dark`).
    public func preview(dark: Bool) -> (background: CGColor, foreground: CGColor, colors: [CGColor]) {
        let theme = theme(dark: dark)
        return (theme.background, theme.foreground, Array(theme.palette[1...6]))
    }

    /// The colours the emulator is told (TerminalColors), resolved for the system's appearance (`dark`).
    public func reported(dark: Bool) -> TKTerminalColors {
        let theme = theme(dark: dark)
        return TKTerminalColors.with {
            $0.foreground = theme.raw.foreground
            $0.background = theme.raw.background
            $0.cursor = theme.raw.cursor
            $0.palette = theme.raw.palette
        }
    }
}

struct TerminalTheme {
    let foreground: CGColor
    let background: CGColor
    let cursor: CGColor
    let selection: CGColor
    let palette: [CGColor]
    /// The same colours as 0xRRGGBB (palette: 0-15), for the emulator.
    let raw: (foreground: UInt32, background: UInt32, cursor: UInt32, palette: [UInt32])

    static let light = TerminalTheme(
        foreground: 0x1D1D1F, background: 0xFFFFFF, cursor: 0x1D1D1F,
        selection: 0xB4D7FF,
        base: [0x000000, 0xB21818, 0x18A218, 0x9A8A00, 0x1E3FC8, 0xA21FA2, 0x0E8A96, 0xB0B0B0,
               0x666666, 0xE01F1F, 0x22C022, 0xB8A400, 0x3B5CFF, 0xD030D0, 0x15A8B8, 0xD8D8D8])

    static let dark = TerminalTheme(
        foreground: 0xE5E5E7, background: 0x1E1E1E, cursor: 0xE5E5E7,
        selection: 0x3A5A8C, base: darkBase)

    static let cde = TerminalTheme(
        foreground: 0x101018, background: 0xE3E5EC, cursor: 0x101018,
        selection: 0xA9B4D6, base: cdeBase)

    /// Theme colours for a dark background: brighter ones.
    private static let darkBase: [UInt32] = [
        0x1E1E1E, 0xF2564D, 0x4FC94F, 0xD9C24A, 0x5C8DF2, 0xD670D6, 0x45C5D6, 0xC8C8C8,
        0x6E6E6E, 0xFF7A70, 0x76E576, 0xF2DE6A, 0x82AAFF, 0xF08CF0, 0x6FE2F0, 0xFFFFFF]

    /// Theme colours for CDE's pale grey: darker ones, so yellow and cyan stay readable.
    private static let cdeBase: [UInt32] = [
        0x000000, 0xB21818, 0x18821C, 0x8A7A00, 0x1E3FA8, 0x922092, 0x0E7A86, 0xA0A2AA,
        0x5B5F70, 0xD02020, 0x22A022, 0xA89400, 0x3B5CE0, 0xC030C0, 0x15A0B0, 0xF2F3F7]

    static let solarizedLight = TerminalTheme(
        foreground: 0x657B83, background: 0xFDF6E3, cursor: 0x586E75,
        selection: 0xE6DFC8, base: solarized)

    static let solarizedDark = TerminalTheme(
        foreground: 0x839496, background: 0x002B36, cursor: 0x93A1A1,
        selection: 0x0A4A5A, base: solarized)

    /// Solarized's 16 colours, the same in light and dark.
    private static let solarized: [UInt32] = [
        0x073642, 0xDC322F, 0x859900, 0xB58900, 0x268BD2, 0xD33682, 0x2AA198, 0xEEE8D5,
        0x002B36, 0xCB4B16, 0x586E75, 0x657B83, 0x839496, 0x6C71C4, 0x93A1A1, 0xFDF6E3]

    private init(foreground: UInt32, background: UInt32, cursor: UInt32, selection: UInt32, base: [UInt32]) {
        self.foreground = Self.rgb(foreground)
        self.background = Self.rgb(background)
        self.cursor = Self.rgb(cursor)
        self.selection = Self.rgb(selection)
        raw = (foreground, background, cursor, base)
        var palette = base.map(Self.rgb)
        for i in 16..<256 { palette.append(Self.rgb(Self.xtermColor(i))) }
        self.palette = palette
    }

    static func rgb(_ v: UInt32) -> CGColor {
        CGColor(srgbRed: CGFloat(v >> 16 & 0xFF) / 255, green: CGFloat(v >> 8 & 0xFF) / 255,
                blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }

    /// xterm's colours 16-255: a 6x6x6 cube, then 24 greys.
    static func xtermColor(_ i: Int) -> UInt32 {
        if i < 232 {
            let v = i - 16
            func level(_ n: Int) -> UInt32 { n == 0 ? 0 : UInt32(55 + 40 * n) }
            return level(v / 36) << 16 | level(v / 6 % 6) << 8 | level(v % 6)
        }
        let g = UInt32(8 + 10 * (i - 232))
        return g << 16 | g << 8 | g
    }

    func color(_ c: TerminalColor?, default fallback: CGColor) -> CGColor {
        switch c {
        case .index(let i): palette[Int(i)]
        case .rgb(let v): Self.rgb(v)
        case nil: fallback
        }
    }

    /// The colours a style draws with: (foreground, background or nil for the default background).
    func colors(for style: TerminalStyle) -> (CGColor, CGColor?) {
        var fg = color(style.foreground, default: foreground)
        var bg: CGColor? = style.background.map { color($0, default: background) }
        if style.flags.contains(.inverse) {
            let newBg = fg
            fg = bg ?? background
            bg = newBg
        }
        if style.flags.contains(.faint) {
            fg = fg.copy(alpha: 0.55) ?? fg
        }
        return (fg, bg)
    }
}
