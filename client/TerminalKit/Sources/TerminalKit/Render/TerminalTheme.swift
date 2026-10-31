//
//  @file        TerminalTheme.swift
//  @description A terminal colour theme as a value (Docs/design/09-LOOKS.md §4.1): its id, name, family and appearance,
//               default foreground and background, an optional cursor and selection, and 16 colours — read from the
//               same small JSON file for the bundled themes (Resources/Themes, made by scripts/make-themes.py) and the
//               imported ones; the bundled themes (TerminalThemes); the pair a pane draws with (TerminalThemePair).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-10-31
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalTheme.swift on 2026-10-23.
//
//  2026-10-31: the six schemes written into the code (TerminalColorScheme) gave way to themes as data, so a bundled theme
//  and an imported one are the same thing (09-LOOKS.md §4.1). Basic Light, Basic Dark and CDE keep their colours, now in
//  their files. Which theme is chosen is the engine's user's (09-LOOKS.md §4.1): it hands the pane a pair, the light
//  and the dark one, and the pane draws the one for its appearance — the same theme twice when one theme is chosen.
//
//  The engine's user tells the emulator the colours the views draw with (TerminalColors, `reported`), so a program that
//  picks its colours from the answer to a colour query matches what is drawn (SiliconDesk's PROTOCOL.md §7.2). Basic
//  Light and Dark are also the emulator's defaults when it is told nothing (engine term/osc.go).
//
//  Notes:
//  - Colours are sRGB 0xRRGGBB. A file's `#RRGGBBAA` is blended over the theme's background once, when it is read
//    (Night Owl's and Ayu's selections), so every colour kept is opaque.
//  - A missing cursor (nil) draws the block in the cell's own foreground, its text in the cell's own background; asked
//    for (OSC 12), it answers the foreground. A missing selection swaps each selected cell's colours
//    (TerminalRenderer.drawSelection).
//  - Colours 16-255 are xterm's cube and grey ramp in every theme: a program that chose them chose them.
//  - CGColors are made once per theme (TerminalThemeColors), never per draw; equality is the values', not the colours'.
//

import CoreGraphics
import Foundation

/// A colour theme (see the file notes).
public struct TerminalTheme: Identifiable, Sendable {
    public enum Appearance: String, Sendable { case light, dark }

    public let id: String
    public let name: String
    public let family: String
    public let appearance: Appearance
    public let background: UInt32
    public let foreground: UInt32
    public let cursor: UInt32?
    /// The character under a block cursor; nil: the cell's own background.
    public let cursorText: UInt32?
    public let selectionBackground: UInt32?
    public let selectionForeground: UInt32?
    /// Colours 0-15.
    public let ansi: [UInt32]
    /// Where its colours were taken from, and when they were converted (the bundled themes' notice, 09-LOOKS.md §4.2).
    public let source: String
    public let converted: String

    let colors: TerminalThemeColors

    public init(id: String, name: String, family: String, appearance: Appearance, background: UInt32,
                foreground: UInt32, cursor: UInt32? = nil, cursorText: UInt32? = nil,
                selectionBackground: UInt32? = nil, selectionForeground: UInt32? = nil, ansi: [UInt32],
                source: String = "", converted: String = "") {
        precondition(ansi.count == 16, "a theme has 16 colours")
        self.id = id
        self.name = name
        self.family = family
        self.appearance = appearance
        self.background = background
        self.foreground = foreground
        self.cursor = cursor
        self.cursorText = cursorText
        self.selectionBackground = selectionBackground
        self.selectionForeground = selectionForeground
        self.ansi = ansi
        self.source = source
        self.converted = converted
        colors = TerminalThemeColors(foreground: foreground, background: background, cursor: cursor,
                                     cursorText: cursorText, selection: selectionBackground,
                                     selectionText: selectionForeground, ansi: ansi)
    }

    // MARK: The file

    /// Why a theme file was refused.
    public struct FileError: Error, Equatable, CustomStringConvertible {
        public let description: String
        public init(_ description: String) { self.description = description }
    }

    /// A theme read from its file (09-LOOKS.md §4.1); refused without exactly 16 colours or with a malformed one.
    public init(json data: Data) throws {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw FileError("not a theme file")
        }
        func string(_ key: String) throws -> String {
            guard let value = object[key] as? String, !value.isEmpty else { throw FileError("no \(key)") }
            return value
        }
        let background = try Self.color(string("background"), key: "background")
        func colour(_ key: String) throws -> UInt32? {
            guard let value = object[key], !(value is NSNull) else { return nil }
            guard let text = value as? String else { throw FileError("\(key) is not a colour") }
            return try Self.color(text, over: background, key: key)
        }
        guard let ansi = object["ansi"] as? [String], ansi.count == 16 else {
            throw FileError("ansi is not 16 colours")
        }
        guard let appearance = Appearance(rawValue: try string("appearance")) else {
            throw FileError("appearance is neither light nor dark")
        }
        try self.init(id: string("id"), name: string("name"), family: object["family"] as? String ?? "",
                      appearance: appearance, background: background,
                      foreground: Self.color(string("foreground"), over: background, key: "foreground"),
                      cursor: colour("cursor"), cursorText: colour("cursorText"),
                      selectionBackground: colour("selectionBackground"),
                      selectionForeground: colour("selectionForeground"),
                      ansi: ansi.enumerated().map { try Self.color($1, over: background, key: "ansi \($0)") },
                      source: object["source"] as? String ?? "", converted: object["converted"] as? String ?? "")
    }

    /// The theme as its file, keys in the file's order (an imported theme is kept so).
    public func json() -> Data {
        func hex(_ v: UInt32?) -> String { v.map { "\"\(Self.hex($0))\"" } ?? "null" }
        func text(_ s: String) -> String {
            String(data: try! JSONSerialization.data(withJSONObject: s, options: .fragmentsAllowed), encoding: .utf8)!
        }
        let lines = [
            "  \"id\": \(text(id))", "  \"name\": \(text(name))", "  \"family\": \(text(family))",
            "  \"appearance\": \"\(appearance.rawValue)\"", "  \"background\": \(hex(background))",
            "  \"foreground\": \(hex(foreground))", "  \"cursor\": \(hex(cursor))", "  \"cursorText\": \(hex(cursorText))",
            "  \"selectionBackground\": \(hex(selectionBackground))",
            "  \"selectionForeground\": \(hex(selectionForeground))",
            "  \"ansi\": [\n" + ansi.map { "    \"\(Self.hex($0))\"" }.joined(separator: ",\n") + "\n  ]",
            "  \"source\": \(text(source))", "  \"converted\": \(text(converted))",
        ]
        return Data(("{\n" + lines.joined(separator: ",\n") + "\n}\n").utf8)
    }

    /// The same theme under another id and name (an import kept beside a theme of the same id).
    public func renamed(id: String, name: String) -> TerminalTheme {
        TerminalTheme(id: id, name: name, family: family, appearance: appearance, background: background,
                      foreground: foreground, cursor: cursor, cursorText: cursorText,
                      selectionBackground: selectionBackground, selectionForeground: selectionForeground, ansi: ansi,
                      source: source, converted: converted)
    }

    /// `#rrggbb`, `rrggbb`, or `#rrggbbaa` blended over `background` (09-LOOKS.md §4.1).
    static func color(_ text: String, over background: UInt32? = nil, key: String) throws -> UInt32 {
        var hex = text.trimmingCharacters(in: .whitespaces)
        if hex.hasPrefix("#") { hex.removeFirst() }
        guard hex.count == 6 || (hex.count == 8 && background != nil), let value = UInt32(hex, radix: 16) else {
            throw FileError("\(key) is not a colour: \(text)")
        }
        guard hex.count == 8, let background else { return value }
        let alpha = Double(value & 0xFF) / 255
        func channel(_ shift: UInt32) -> UInt32 {
            let fg = Double(value >> (shift + 8) & 0xFF), bg = Double(background >> shift & 0xFF)
            return UInt32((fg * alpha + bg * (1 - alpha)).rounded())
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    static func hex(_ v: UInt32) -> String { String(format: "#%06x", v & 0xFFFFFF) }

    // MARK: What it draws with

    /// A small sample for choosing: background, foreground and the normal colours 1-6.
    public var preview: (background: CGColor, foreground: CGColor, colors: [CGColor]) {
        (colors.background, colors.foreground, Array(colors.palette[1...6]))
    }

    /// The colours the emulator is told (TerminalColors): a missing cursor answers the foreground (§4.1).
    public var reported: TKTerminalColors {
        TKTerminalColors.with {
            $0.foreground = foreground
            $0.background = background
            $0.cursor = cursor ?? foreground
            $0.palette = ansi
        }
    }

    /// Whether white text reads better than black on `background`: a relative luminance under about 0.18, where the
    /// two contrasts are equal (09-LOOKS.md §4.6) — an imported theme's appearance.
    public static func isDark(background: UInt32) -> Bool {
        TerminalContrast.luminance(background) < 0.1791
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
        case .index(let i): colors.palette[Int(i)]
        case .rgb(let v): Self.rgb(v)
        case nil: fallback
        }
    }

    /// The colours a style draws with: (foreground, background or nil for the default background). Faint is applied
    /// by the renderer, after Minimum Contrast (TerminalContrast).
    func colors(for style: TerminalStyle) -> (CGColor, CGColor?) {
        var fg = color(style.foreground, default: colors.foreground)
        var bg: CGColor? = style.background.map { color($0, default: colors.background) }
        if style.flags.contains(.inverse) {
            let newBg = fg
            fg = bg ?? colors.background
            bg = newBg
        }
        return (fg, bg)
    }
}

extension TerminalTheme: Equatable {
    public static func == (a: TerminalTheme, b: TerminalTheme) -> Bool {
        a.id == b.id && a.name == b.name && a.family == b.family && a.appearance == b.appearance
            && a.background == b.background && a.foreground == b.foreground && a.cursor == b.cursor
            && a.cursorText == b.cursorText && a.selectionBackground == b.selectionBackground
            && a.selectionForeground == b.selectionForeground && a.ansi == b.ansi
    }
}

/// A theme's colours as CGColors, made once (CGColor is immutable, so sharing it between threads is safe).
final class TerminalThemeColors: @unchecked Sendable {
    let foreground: CGColor
    let background: CGColor
    let cursor: CGColor?
    let cursorText: CGColor?
    let selection: CGColor?
    let selectionText: CGColor?
    /// 0-15 the theme's, 16-255 xterm's.
    let palette: [CGColor]

    init(foreground: UInt32, background: UInt32, cursor: UInt32?, cursorText: UInt32?, selection: UInt32?,
         selectionText: UInt32?, ansi: [UInt32]) {
        self.foreground = TerminalTheme.rgb(foreground)
        self.background = TerminalTheme.rgb(background)
        self.cursor = cursor.map(TerminalTheme.rgb)
        self.cursorText = cursorText.map(TerminalTheme.rgb)
        self.selection = selection.map(TerminalTheme.rgb)
        self.selectionText = selectionText.map(TerminalTheme.rgb)
        palette = ansi.map(TerminalTheme.rgb) + (16..<256).map { TerminalTheme.rgb(TerminalTheme.xtermColor($0)) }
    }
}

/// The themes in the app's bundle (Resources/Themes, scripts/make-themes.py), read once.
public enum TerminalThemes {
    public static let bundled: [TerminalTheme] = {
        let urls = Bundle.module.urls(forResourcesWithExtension: "json", subdirectory: "Themes") ?? []
        return urls.compactMap { try? TerminalTheme(json: Data(contentsOf: $0)) }
            .sorted { ($0.family, $0.name) < ($1.family, $1.name) }
    }()

    public static func bundled(_ id: String) -> TerminalTheme? { bundled.first { $0.id == id } }

    /// Automatic's pair when nothing else is chosen, and what an id not found draws with (09-LOOKS.md §4.1).
    public static let basicLight = bundled("basic-light")!
    public static let basicDark = bundled("basic-dark")!
}

/// The light and the dark theme a pane draws with, by its appearance; the same theme twice when one is chosen.
public struct TerminalThemePair: Equatable, Sendable {
    public var light: TerminalTheme
    public var dark: TerminalTheme

    public init(light: TerminalTheme, dark: TerminalTheme) {
        self.light = light
        self.dark = dark
    }

    public init(_ theme: TerminalTheme) {
        self.init(light: theme, dark: theme)
    }

    public static let automatic = TerminalThemePair(light: TerminalThemes.basicLight, dark: TerminalThemes.basicDark)

    public func theme(dark: Bool) -> TerminalTheme { dark ? self.dark : light }
}
