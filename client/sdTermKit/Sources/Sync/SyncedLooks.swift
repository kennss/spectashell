//
//  @file        SyncedLooks.swift
//  @description The terminal's looks as they sync (Docs/design/09-LOOKS.md §6): the choices (Looks, one record, each
//               field with its own time), an imported theme (SyncedTheme, its file), and an imported font file
//               (SyncedFont, its fields; the file itself goes as the record's asset).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  Field by field (§6): of two devices' changes the later wins per field, so a theme changed on the iPad and Ligatures
//  on the Mac at once both stay (`merged`, which SyncLedger uses where the rest of the items take the later whole). A
//  device that never chose writes no field: its default is computed from its languages, and a Korean iPad must not
//  take an English Mac's JetBrains Mono. Once a field is set, every device follows it.
//
//  The values are text and numbers, not TerminalKit's types, so the sync layer depends on nothing of the terminal: a
//  font is TerminalFontChoice's raw value, a theme its id; the Chinese font "" is the system's.
//
//  A font's file is never in the ledger, which keeps fields only; the whole-zone read leaves it out
//  (SyncedItem.readKeys), and a device fetches it by its record when its hash is new to it (CloudSync.fetchFile).
//

import Foundation

/// The looks chosen, as they sync.
public struct Looks: Codable, Hashable, Sendable {
    /// A value and when it was set.
    public struct Field<Value: Codable & Hashable & Sendable>: Codable, Hashable, Sendable {
        public var value: Value
        public var set: Date

        public init(_ value: Value, set: Date) {
            self.value = value
            self.set = set
        }
    }

    public var font: Field<String>?
    /// "" is the system's Chinese font.
    public var chineseFont: Field<String>?
    public var ligatures: Field<Bool>?
    public var lineSpacing: Field<Double>?
    public var minimumContrast: Field<Double>?
    /// "automatic", or a theme's id.
    public var themeMode: Field<String>?
    public var lightTheme: Field<String>?
    public var darkTheme: Field<String>?

    public init(font: Field<String>? = nil, chineseFont: Field<String>? = nil, ligatures: Field<Bool>? = nil,
                lineSpacing: Field<Double>? = nil, minimumContrast: Field<Double>? = nil,
                themeMode: Field<String>? = nil, lightTheme: Field<String>? = nil, darkTheme: Field<String>? = nil) {
        self.font = font
        self.chineseFont = chineseFont
        self.ligatures = ligatures
        self.lineSpacing = lineSpacing
        self.minimumContrast = minimumContrast
        self.themeMode = themeMode
        self.lightTheme = lightTheme
        self.darkTheme = darkTheme
    }

    /// Whether no field has been set: nothing to sync.
    public var isEmpty: Bool { modified == nil }

    /// The latest field's time.
    public var modified: Date? {
        [font?.set, chineseFont?.set, ligatures?.set, lineSpacing?.set, minimumContrast?.set, themeMode?.set,
         lightTheme?.set, darkTheme?.set].compactMap { $0 }.max()
    }

    /// Each field the later of the two (09-LOOKS.md §6).
    public func merged(with other: Looks) -> Looks {
        func later<V>(_ a: Field<V>?, _ b: Field<V>?) -> Field<V>? {
            guard let a else { return b }
            guard let b else { return a }
            return b.set > a.set ? b : a
        }
        return Looks(font: later(font, other.font), chineseFont: later(chineseFont, other.chineseFont),
                     ligatures: later(ligatures, other.ligatures), lineSpacing: later(lineSpacing, other.lineSpacing),
                     minimumContrast: later(minimumContrast, other.minimumContrast),
                     themeMode: later(themeMode, other.themeMode), lightTheme: later(lightTheme, other.lightTheme),
                     darkTheme: later(darkTheme, other.darkTheme))
    }
}

/// An imported theme: its id and its file (TerminalKit's TerminalTheme.json), as text.
public struct SyncedTheme: Codable, Hashable, Sendable {
    public var id: String
    public var file: String
    public var modified: Date

    public init(id: String, file: String, modified: Date) {
        self.id = id
        self.file = file
        self.modified = modified
    }
}

/// An imported font file: what it is, by its hash; the file is the record's asset (header).
public struct SyncedFont: Codable, Hashable, Sendable {
    /// SHA-256 of the file, hex: the same file imported on two devices is one record.
    public var hash: String
    public var family: String
    public var postScriptName: String
    /// Its file's name, as imported.
    public var fileName: String
    /// Bytes.
    public var size: Int
    public var added: Date

    public init(hash: String, family: String, postScriptName: String, fileName: String, size: Int, added: Date) {
        self.hash = hash
        self.family = family
        self.postScriptName = postScriptName
        self.fileName = fileName
        self.size = size
        self.added = added
    }

    /// CloudKit's limit for an asset: a larger file stays on its device (09-LOOKS.md §6).
    public static let largestFile = 50 * 1_000_000
}
