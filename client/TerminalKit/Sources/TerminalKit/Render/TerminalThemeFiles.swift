//
//  @file        TerminalThemeFiles.swift
//  @description Reads the colour scheme files other terminals use into a TerminalTheme (Docs/design/09-LOOKS.md §4.6):
//               iTerm2's `.itermcolors` and Ghostty's theme files. Terminal formats, naming no app.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  `.itermcolors` is a property list of colours, each with its colour space — `sRGB`, `Calibrated` (generic RGB), `P3`,
//  or none, which iTerm2 reads as calibrated — converted to sRGB before it is kept: read as sRGB, Dracula's calibrated
//  background came out #1e1f29 for #282a36. Read: Ansi 0-15, Background, Foreground, Cursor, Cursor Text, Selection,
//  Selected Text. Ignored, and said so: Bold, Link, Cursor Guide and Badge colours (§3.6).
//
//  Ghostty's files are `key = value` lines: `palette = N=#rrggbb`, `background`, `foreground`, `cursor-color`,
//  `cursor-text`, `selection-background`, `selection-foreground`; a colour as `#rrggbb` or `rrggbb`. An X11 colour name
//  is refused; another key is ignored, and the import says which.
//
//  Notes:
//  - The theme's id is "imported-" and the first 16 hex digits of its file's SHA-256, so the same file imported on two
//    devices is one theme when it syncs; its name is the file's, without its extension.
//  - Its appearance is by contrast (TerminalTheme.isDark), not by a 0.5 cut: at 0.5, #a0a0a0 would have been dark.
//

import CoreGraphics
import CryptoKit
import Foundation

public enum TerminalThemeFiles {
    /// A theme read from a file, and what in it was not used, to tell the user.
    public struct Imported: Sendable {
        public let theme: TerminalTheme
        public let ignored: [String]
    }

    /// The extensions the importer offers.
    public static let extensions = ["itermcolors", "conf", "theme", "txt", ""]

    /// Reads `data`, a file named `fileName`: `.itermcolors` by its extension or its property list, else Ghostty's.
    public static func read(_ data: Data, fileName: String) throws -> Imported {
        let name = (fileName as NSString).deletingPathExtension
        let id = "imported-" + SHA256.hash(data: data).prefix(8).map { String(format: "%02x", $0) }.joined()
        if (fileName as NSString).pathExtension.lowercased() == "itermcolors"
            || (try? PropertyListSerialization.propertyList(from: data, format: nil)) is [String: Any] {
            return try iTerm(data, id: id, name: name)
        }
        return try ghostty(data, id: id, name: name)
    }

    // MARK: .itermcolors

    static func iTerm(_ data: Data, id: String, name: String) throws -> Imported {
        guard let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            throw TerminalTheme.FileError("not an .itermcolors property list")
        }
        func colour(_ key: String) throws -> UInt32? {
            guard let entry = plist[key] else { return nil }
            guard let dict = entry as? [String: Any] else { throw TerminalTheme.FileError("\(key) is not a colour") }
            return try sRGB(dict, key: key)
        }
        var ansi: [UInt32] = []
        for i in 0..<16 {
            guard let c = try colour("Ansi \(i) Color") else { throw TerminalTheme.FileError("no Ansi \(i) Color") }
            ansi.append(c)
        }
        guard let background = try colour("Background Color"), let foreground = try colour("Foreground Color") else {
            throw TerminalTheme.FileError("no Background Color or Foreground Color")
        }
        let read: Set<String> = Set((0..<16).map { "Ansi \($0) Color" } + [
            "Background Color", "Foreground Color", "Cursor Color", "Cursor Text Color", "Selection Color",
            "Selected Text Color"])
        let theme = TerminalTheme(
            id: id, name: name, family: "", appearance: TerminalTheme.isDark(background: background) ? .dark : .light,
            background: background, foreground: foreground, cursor: try colour("Cursor Color"),
            cursorText: try colour("Cursor Text Color"), selectionBackground: try colour("Selection Color"),
            selectionForeground: try colour("Selected Text Color"), ansi: ansi, source: name + ".itermcolors")
        return Imported(theme: theme, ignored: plist.keys.filter { !read.contains($0) }.sorted())
    }

    /// An `.itermcolors` colour in sRGB: its components in its own colour space, converted.
    static func sRGB(_ dict: [String: Any], key: String) throws -> UInt32 {
        func component(_ name: String) throws -> CGFloat {
            guard let v = dict["\(name) Component"] as? NSNumber else {
                throw TerminalTheme.FileError("\(key) has no \(name) Component")
            }
            return CGFloat(truncating: v)
        }
        let r = try component("Red"), g = try component("Green"), b = try component("Blue")
        let space: CFString = switch (dict["Color Space"] as? String)?.lowercased() {
        case "srgb": CGColorSpace.sRGB
        case "p3": CGColorSpace.displayP3
        // "Calibrated", or none, as iTerm2 reads it: Generic RGB, whose name constant Swift marks unavailable.
        default: "kCGColorSpaceGenericRGB" as CFString
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let source = CGColorSpace(name: space), let made = CGColor(colorSpace: source, components: [r, g, b, 1]),
              let converted = made.converted(to: srgb, intent: .defaultIntent, options: nil) else {
            throw TerminalTheme.FileError("\(key) cannot be converted to sRGB")
        }
        return TerminalContrast.rgb(converted)
    }

    // MARK: Ghostty

    static func ghostty(_ data: Data, id: String, name: String) throws -> Imported {
        guard let text = String(data: data, encoding: .utf8) else {
            throw TerminalTheme.FileError("neither an .itermcolors file nor a Ghostty theme")
        }
        var values: [String: UInt32] = [:]
        var palette: [Int: UInt32] = [:]
        var ignored: [String] = []
        let keys = ["background": "background", "foreground": "foreground", "cursor-color": "cursor",
                    "cursor-text": "cursorText", "selection-background": "selectionBackground",
                    "selection-foreground": "selectionForeground"]
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#"), let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces)
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if key == "palette" {
                let parts = value.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard parts.count == 2, let n = Int(parts[0]), (0..<256).contains(n) else {
                    throw TerminalTheme.FileError("palette = \(value) is not N=colour")
                }
                // Colours 16-255 stay xterm's in every theme (§4.1).
                if n < 16 { palette[n] = try ghosttyColour(parts[1], key: "palette \(n)") }
                else { ignored.append("palette \(n)") }
            } else if let field = keys[key] {
                values[field] = try ghosttyColour(value, key: key)
            } else {
                ignored.append(key)
            }
        }
        guard palette.count == 16 else { throw TerminalTheme.FileError("palette is not colours 0 to 15") }
        guard let background = values["background"], let foreground = values["foreground"] else {
            throw TerminalTheme.FileError("no background or foreground")
        }
        let theme = TerminalTheme(
            id: id, name: name, family: "", appearance: TerminalTheme.isDark(background: background) ? .dark : .light,
            background: background, foreground: foreground, cursor: values["cursor"], cursorText: values["cursorText"],
            selectionBackground: values["selectionBackground"], selectionForeground: values["selectionForeground"],
            ansi: (0..<16).map { palette[$0]! }, source: name)
        return Imported(theme: theme, ignored: Array(Set(ignored)).sorted())
    }

    /// `#rrggbb` or `rrggbb`; an X11 colour name is refused.
    static func ghosttyColour(_ text: String, key: String) throws -> UInt32 {
        let hex = text.hasPrefix("#") ? String(text.dropFirst()) : text
        guard hex.count == 6, hex.allSatisfy(\.isHexDigit), let v = UInt32(hex, radix: 16) else {
            throw TerminalTheme.FileError("\(key) = \(text) is not a #rrggbb colour")
        }
        return v
    }
}
