//
//  @file        TerminalFonts.swift
//  @description The terminal's font (a device setting, SiliconDesk's Docs/SDTERM-2.md §5.1; Docs/design/09-LOOKS.md
//               §3): the bundled JetBrains Mono, Fira Code, Cascadia Code, UDEV Gothic or D2Coding, SF Mono, a font
//               installed on the Mac, or one the user added on the iPad or iPhone — and the four faces
//               (regular, bold, italic, bold italic) the renderer draws with.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-19
//  @lastUpdated 2026-10-31
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalFonts.swift on 2026-10-23.
//
//  Why D2Coding: SF Mono has no Hangul, so CoreText draws it with Apple SD Gothic Neo, whose syllables fill only 66 % of
//  two cells — Hangul looks widely spaced (SiliconDesk's apps/sdterm.md §2.6). D2Coding 1.4.0 (NAVER, 2026-10-03) is a
//  terminal font whose Hangul is exactly twice its Latin (1000 and 500 units, every syllable U+AC00–D7A3 measured), so
//  it fills its two cells. It is the default on a device that has Korean among its preferred languages; SF Mono
//  elsewhere (Kennt, 2026-10-19). Any position, not only the first: Kennt's Mac lists English (Korea) first and Korean
//  second — the user reads Hangul either way, and Hangul is what the default is for.
//
//  Licence: D2Coding is under the SIL Open Font License 1.1 with the Reserved Font Name "D2Coding". It ships whole and
//  unmodified (a subset would be a modification, which a reserved name forbids under the same name), as
//  Resources/Fonts/D2Coding.ttc (the release's regular and bold collection) with its licence beside it
//  (D2Coding-OFL.txt), which the app's settings show (d2CodingLicenseURL).
//
//  Loading: fonts are read from their files with CTFontManagerCreateFontDescriptorsFromURL and never registered, so
//  nothing is added to the process's or the system's fonts and no entitlement is needed (on the iPad too). A face the
//  font lacks is made from the others: bold from regular when there is no bold (drawn as it is), italic by slanting
//  the upright face, as CoreText does for fonts without italics. A choice that cannot be loaded (an uninstalled font,
//  a removed file) falls back to SF Mono.
//
//  Imported fonts (Docs/design/09-LOOKS.md §3.8) are families: the app imports and keeps the files, syncs them, and
//  tells this engine which files make each family (`setImportedFamilies`); the engine never knows where they came from.
//  Until 2026-10-31 a font added on the iPad or iPhone was one file, `file:<name>`, whose bold was made up; the app
//  turns those into families of one.
//
//  Notes:
//  - `TerminalFontChoice` is stored as text: "sf-mono", "d2coding", "jetbrains-mono", "fira-code", "cascadia-code",
//    "udev-gothic", "vt323", "installed:<PostScript name>" (the Mac's own), "family:<id>:<family name>" (imported; the id is a
//    SHA-256 of its files, hex, the same on every device).
//

import CoreText
import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Which font the device's terminals draw with.
public enum TerminalFontChoice: Hashable, Sendable {
    case sfMono
    case d2Coding
    /// The bundled text fonts (Docs/design/09-LOOKS.md §3.1): the default, ligatures, Windows Terminal's, Japanese.
    case jetBrainsMono
    case firaCode
    case cascadiaCode
    case udevGothic
    /// VT323, a DEC VT320's face: the Phosphor themes' (Docs/design/09-LOOKS.md §4.4); one face, Regular.
    case vt323
    /// A font installed on the Mac, by its regular face's PostScript name.
    case installed(postScriptName: String)
    /// A family the user imported, its files the app's (TerminalFonts.setImportedFamilies): its family name, and an id
    /// made from its files' hashes.
    case family(name: String, id: String)

    public init(rawValue: String) {
        switch rawValue {
        case "sf-mono": self = .sfMono
        case "d2coding": self = .d2Coding
        case "jetbrains-mono": self = .jetBrainsMono
        case "fira-code": self = .firaCode
        case "cascadia-code": self = .cascadiaCode
        case "udev-gothic": self = .udevGothic
        case "vt323": self = .vt323
        case let raw where raw.hasPrefix("installed:"): self = .installed(postScriptName: String(raw.dropFirst(10)))
        case let raw where raw.hasPrefix("family:"):
            let rest = raw.dropFirst(7)
            guard let colon = rest.firstIndex(of: ":") else { self = Self.automatic; return }
            self = .family(name: String(rest[rest.index(after: colon)...]), id: String(rest[..<colon]))
        default: self = Self.automatic
        }
    }

    public var rawValue: String {
        switch self {
        case .sfMono: "sf-mono"
        case .d2Coding: "d2coding"
        case .jetBrainsMono: "jetbrains-mono"
        case .firaCode: "fira-code"
        case .cascadiaCode: "cascadia-code"
        case .udevGothic: "udev-gothic"
        case .vt323: "vt323"
        case .installed(let name): "installed:\(name)"
        case .family(let name, let id): "family:\(id):\(name)"
        }
    }

    /// The choice for a device that has made none (09-LOOKS.md §3.1): D2Coding when Korean is among its preferred
    /// languages, UDEV Gothic when Japanese is — whichever is listed first — else JetBrains Mono. Any position, not only
    /// the first: Kennt's Mac lists English (Korea) first and Korean second.
    public static var automatic: TerminalFontChoice {
        automatic(languages: Locale.preferredLanguages)
    }

    static func automatic(languages: [String]) -> TerminalFontChoice {
        for language in languages {
            if language == "ko" || language.hasPrefix("ko-") { return .d2Coding }
            if language == "ja" || language.hasPrefix("ja-") { return .udevGothic }
        }
        return .jetBrainsMono
    }

    /// The stored setting's default, for @AppStorage.
    public static var automaticRawValue: String { automatic.rawValue }

    /// The name shown in the app's settings.
    public var name: String {
        switch self {
        case .sfMono: "SF Mono"
        case .d2Coding: "D2Coding"
        case .jetBrainsMono: "JetBrains Mono"
        case .firaCode: "Fira Code"
        case .cascadiaCode: "Cascadia Code"
        case .udevGothic: "UDEV Gothic"
        case .vt323: "VT323"
        case .installed(let postScriptName):
            (CTFontCopyFamilyName(CTFontCreateWithName(postScriptName as CFString, 12, nil)) as String?) ?? postScriptName
        case .family(let name, _): name
        }
    }
}

/// How the chosen font is set (Docs/design/09-LOOKS.md §3.3, §3.5, §3.9): its ligatures, the line spacing, and the
/// font Chinese ideographs fall back to. The renderer is made for one; any change makes a new one.
public struct TerminalTypeface: Hashable, Sendable {
    public var font: TerminalFontChoice
    /// The font's ligatures; off by default (Kennt, 2026-10-31).
    public var ligatures: Bool
    /// The cell's height as a multiple of the font's line, within `lineSpacings`.
    public var lineSpacing: Double
    /// The font Chinese ideographs fall back to on a device whose first East Asian language is Chinese; nil: the
    /// system's PingFang.
    public var chinese: TerminalFontChoice?

    public init(font: TerminalFontChoice = .automatic, ligatures: Bool = false, lineSpacing: Double = 1,
                chinese: TerminalFontChoice? = nil) {
        self.font = font
        self.ligatures = ligatures
        self.lineSpacing = lineSpacing
        self.chinese = chinese
    }

    /// Line Spacing's range and step (§3.9): at 0.9 JetBrains Mono's line is near SF Mono's.
    public static let lineSpacings: ClosedRange<Double> = 0.9...1.2
    public static let lineSpacingStep = 0.05

    static func clampedSpacing(_ v: Double) -> Double {
        v.isFinite ? min(max(v, lineSpacings.lowerBound), lineSpacings.upperBound) : 1
    }
}

public enum TerminalFonts {
    /// The bundled D2Coding collection and its licence.
    public static var d2CodingURL: URL? { Bundle.module.url(forResource: "D2Coding", withExtension: "ttc",
                                                           subdirectory: "Fonts") }
    public static var d2CodingLicenseURL: URL? {
        Bundle.module.url(forResource: "D2Coding-OFL", withExtension: "txt", subdirectory: "Fonts")
    }

    /// A bundled font file, by name ("UDEVGothic-Regular.ttf").
    static func bundled(_ file: String) -> URL? {
        let name = (file as NSString).deletingPathExtension, ext = (file as NSString).pathExtension
        return Bundle.module.url(forResource: name, withExtension: ext, subdirectory: "Fonts")
    }

    /// A bundled family's files, one a face, as fetch-fonts.py puts them (static faces, never a variable file).
    static func bundledFiles(_ choice: TerminalFontChoice) -> [URL] {
        let names: [String] = switch choice {
        case .jetBrainsMono: ["JetBrainsMono-Regular", "JetBrainsMono-Bold", "JetBrainsMono-Italic",
                              "JetBrainsMono-BoldItalic"]
        case .firaCode: ["FiraCode-Regular", "FiraCode-Bold"]
        case .cascadiaCode: ["CascadiaCode-Regular", "CascadiaCode-Bold", "CascadiaCode-Italic",
                             "CascadiaCode-BoldItalic"]
        case .udevGothic: ["UDEVGothic-Regular", "UDEVGothic-Bold"]
        case .vt323: ["VT323-Regular"]
        default: []
        }
        return names.compactMap { bundled($0 + ".ttf") }
    }

    /// UDEV Gothic's regular and bold (Docs/design/09-LOOKS.md §3.1): the kana and kanji fallback, and a Japanese
    /// device's default; nil in a build without it.
    static func udevGothicFaces(size: CGFloat) -> [CTFont]? {
        let urls = bundledFiles(.udevGothic)
        return urls.isEmpty ? nil : faces(fromFiles: urls, size: size)
    }

    /// SpectaShell Symbols (§3.7): the Nerd Fonts' icons, never a font to choose; nil in a build without it.
    static func symbolsFace(size: CGFloat) -> CTFont? {
        bundled("SpectaShellSymbols.ttf").flatMap { faces(fromFile: $0, size: size)?.first }
    }

    /// A system font's regular and bold, by PostScript name (PingFang, Hiragino); nil when the system lacks it.
    static func systemFaces(named regular: String, bold: String, size: CGFloat) -> [CTFont]? {
        let faces = [regular, bold].map { CTFontCreateWithName($0 as CFString, size, nil) }
        // CoreText answers an unknown name with a fallback font; it is not the one asked for.
        guard (CTFontCopyPostScriptName(faces[0]) as String) == regular else { return nil }
        let boldFace = (CTFontCopyPostScriptName(faces[1]) as String) == bold ? faces[1] : faces[0]
        return [faces[0], boldFace]
    }

    /// The four faces of a family made of several files — one a face, as JetBrains Mono, Fira Code and UDEV Gothic
    /// ship (§3.1) — sorted by their traits; a face missing is made as `faces(fromFile:)` makes it.
    static func faces(fromFiles urls: [URL], size: CGFloat) -> [CTFont]? {
        let fonts = urls.compactMap { descriptors($0) }.flatMap { $0 }.map { CTFontCreateWithFontDescriptor($0, size, nil) }
        let isBold = { (font: CTFont) in CTFontGetSymbolicTraits(font).contains(.traitBold) }
        let isItalic = { (font: CTFont) in CTFontGetSymbolicTraits(font).contains(.traitItalic) }
        guard let regular = fonts.first(where: { !isBold($0) && !isItalic($0) }) ?? fonts.first else { return nil }
        let bold = fonts.first(where: { isBold($0) && !isItalic($0) }) ?? regular
        let italic = fonts.first(where: { !isBold($0) && isItalic($0) }) ?? slanted(regular)
        let boldItalic = fonts.first(where: { isBold($0) && isItalic($0) }) ?? slanted(bold)
        return [regular, bold, italic, boldItalic]
    }

    /// The imported families' files, by id, as the app last told (`setImportedFamilies`).
    nonisolated(unsafe) private static var families: [String: [URL]] = [:]
    private static let familiesLock = NSLock()

    /// Tells the engine which files make each imported family, by id (09-LOOKS.md §3.8): every family, each time one is
    /// added or removed.
    public static func setImportedFamilies(_ files: [String: [URL]]) {
        familiesLock.withLock { families = files }
    }

    static func importedFiles(_ id: String) -> [URL]? {
        familiesLock.withLock { families[id] }
    }

    /// What a font file is, for importing it: its family, its first face's PostScript name, and its faces' styles.
    public struct FileFont: Sendable, Equatable {
        public let family: String
        public let postScriptName: String
        public let bold: Bool
        public let italic: Bool
    }

    /// The faces of a font file (a collection may hold several); empty when it holds no font.
    public static func fonts(inFile url: URL) -> [FileFont] {
        guard let found = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor] else {
            return []
        }
        return found.map { descriptor in
            let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
            let traits = CTFontGetSymbolicTraits(font)
            return FileFont(family: CTFontCopyFamilyName(font) as String,
                            postScriptName: CTFontCopyPostScriptName(font) as String,
                            bold: traits.contains(.traitBold), italic: traits.contains(.traitItalic))
        }
    }

    #if os(macOS)
    /// The files of an installed font's family, for Use on All Devices (09-LOOKS.md §3.8); empty when it may not go to
    /// other devices: the system's own (in /System, Apple's downloadable fonts among them), and a font whose OS/2
    /// fsType marks a restricted licence (bit 1).
    public static func shareableFiles(ofInstalled postScriptName: String) -> [URL] {
        let regular = CTFontCreateWithName(postScriptName as CFString, 12, nil)
        guard (CTFontCopyPostScriptName(regular) as String) == postScriptName else { return [] }
        let family = CTFontCopyFamilyName(regular)
        let query = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        let matches = CTFontDescriptorCreateMatchingFontDescriptors(query, nil) as? [CTFontDescriptor] ?? []
        var urls: [URL] = []
        for descriptor in matches {
            guard let url = CTFontDescriptorCopyAttribute(descriptor, kCTFontURLAttribute) as? URL else { return [] }
            let font = CTFontCreateWithFontDescriptor(descriptor, 12, nil)
            guard !url.path.hasPrefix("/System/"), !isRestricted(font) else { return [] }
            if !urls.contains(url) { urls.append(url) }
        }
        return urls
    }
    #endif

    /// Whether a font's OS/2 table marks it Restricted License embedding (fsType bit 1): not to be copied elsewhere.
    static func isRestricted(_ font: CTFont) -> Bool {
        guard let table = CTFontCopyTable(font, CTFontTableTag(kCTFontTableOS2), []) as Data?, table.count >= 10 else {
            return false
        }
        let fsType = UInt16(table[table.startIndex + 8]) << 8 | UInt16(table[table.startIndex + 9])
        return fsType & 0x0002 != 0
    }

    /// The choice's regular face at `size`, for a preview (SF Mono's when it cannot be loaded).
    public static func previewFont(_ choice: TerminalFontChoice, size: CGFloat) -> CTFont {
        faces(choice, size: size)[0]
    }

    /// Whether the choice can be drawn: false for an installed font since removed, or an added file gone.
    public static func isAvailable(_ choice: TerminalFontChoice) -> Bool {
        switch choice {
        case .sfMono: true
        case .d2Coding: d2CodingURL != nil
        case .jetBrainsMono, .firaCode, .cascadiaCode, .udevGothic, .vt323: !bundledFiles(choice).isEmpty
        case .installed(let name): installedFaces(postScriptName: name, size: 12) != nil
        case .family(_, let id): importedFiles(id).flatMap { faces(fromFiles: $0, size: 12) } != nil
        }
    }

    /// Regular, bold, italic and bold italic faces of the choice at `size`; SF Mono's when it cannot be loaded.
    static func faces(_ choice: TerminalFontChoice, size: CGFloat) -> [CTFont] {
        loadedFaces(choice, size: size) ?? systemFaces(size: size)
    }

    /// The choice's four faces at `size`, or nil when it cannot be loaded.
    static func loadedFaces(_ choice: TerminalFontChoice, size: CGFloat) -> [CTFont]? {
        switch choice {
        case .sfMono:
            return systemFaces(size: size)
        case .d2Coding:
            return d2CodingURL.flatMap { faces(fromFile: $0, size: size) }
        case .jetBrainsMono, .firaCode, .cascadiaCode, .udevGothic, .vt323:
            let urls = bundledFiles(choice)
            return urls.isEmpty ? nil : faces(fromFiles: urls, size: size)
        case .installed(let name):
            return installedFaces(postScriptName: name, size: size)
        case .family(_, let id):
            return importedFiles(id).flatMap { faces(fromFiles: $0, size: size) }
        }
    }

    /// Whether a font has the CJK ideographs, to be offered as Settings ▸ Text ▸ Chinese (§3.3): 漢, 们 and 這 — a
    /// Japanese or Korean font has the first only.
    public static func hasChinese(_ choice: TerminalFontChoice) -> Bool {
        guard choice != .sfMono, let face = loadedFaces(choice, size: 12)?.first else { return false }
        let set = CTFontCopyCharacterSet(face)
        return [0x6F22, 0x4EEC, 0x9019].allSatisfy { CFCharacterSetIsLongCharacterMember(set, $0) }
    }

    /// A file's font descriptors, read once per file (a font file is parsed only when it is first used: D2Coding's
    /// collection is 8.5 MB, and previews ask often). NSCache is safe from any thread.
    nonisolated(unsafe) private static let descriptorCache = NSCache<NSURL, NSArray>()

    private static func descriptors(_ url: URL) -> [CTFontDescriptor]? {
        if let cached = descriptorCache.object(forKey: url as NSURL) { return cached as? [CTFontDescriptor] }
        guard FileManager.default.fileExists(atPath: url.path),
              let found = CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor],
              !found.isEmpty else { return nil }
        descriptorCache.setObject(found as NSArray, forKey: url as NSURL)
        return found
    }

    /// The faces of a font file (a collection may hold several), without registering it.
    static func faces(fromFile url: URL, size: CGFloat) -> [CTFont]? {
        guard let descriptors = descriptors(url) else { return nil }
        let fonts = descriptors.map { CTFontCreateWithFontDescriptor($0, size, nil) }
        let isBold = { (font: CTFont) in CTFontGetSymbolicTraits(font).contains(.traitBold) }
        let isItalic = { (font: CTFont) in CTFontGetSymbolicTraits(font).contains(.traitItalic) }
        guard let regular = fonts.first(where: { !isBold($0) && !isItalic($0) }) ?? fonts.first else { return nil }
        let bold = fonts.first(where: { isBold($0) && !isItalic($0) }) ?? regular
        let italic = fonts.first(where: { !isBold($0) && isItalic($0) }) ?? slanted(regular)
        let boldItalic = fonts.first(where: { isBold($0) && isItalic($0) }) ?? slanted(bold)
        return [regular, bold, italic, boldItalic]
    }

    /// An installed font's faces, by its regular face's PostScript name; nil when it is not installed.
    static func installedFaces(postScriptName: String, size: CGFloat) -> [CTFont]? {
        let regular = CTFontCreateWithName(postScriptName as CFString, size, nil)
        // CoreText answers an unknown name with a fallback font; it is not the one asked for.
        guard (CTFontCopyPostScriptName(regular) as String) == postScriptName else { return nil }
        let bold = CTFontCreateCopyWithSymbolicTraits(regular, size, nil, .traitBold, .traitBold) ?? regular
        let italic = CTFontCreateCopyWithSymbolicTraits(regular, size, nil, .traitItalic, .traitItalic)
            ?? slanted(regular)
        let boldItalic = CTFontCreateCopyWithSymbolicTraits(bold, size, nil, .traitItalic, .traitItalic)
            ?? slanted(bold)
        return [regular, bold, italic, boldItalic]
    }

    /// `font` with its ligatures off (Docs/design/09-LOOKS.md §3.5): the OpenType features `liga`, `calt` and `dlig`
    /// disabled — `calt` too, as JetBrains Mono's, Fira Code's and Cascadia Code's programming ligatures are
    /// contextual alternates, which `kCTLigatureAttributeName` never reached. Set on the chosen faces alone, never on
    /// a fallback, so a script that needs its contextual forms (Arabic, Devanagari) keeps them.
    static func withoutLigatures(_ font: CTFont) -> CTFont {
        let off = ["liga", "calt", "dlig"].map {
            [kCTFontOpenTypeFeatureTag: $0, kCTFontOpenTypeFeatureValue: 0] as CFDictionary
        }
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute: off] as CFDictionary)
        return CTFontCreateCopyWithAttributes(font, CTFontGetSize(font), nil, descriptor)
    }

    /// An upright face slanted as an oblique (about 12°), for a font without italics.
    static func slanted(_ font: CTFont) -> CTFont {
        var matrix = CGAffineTransform(a: 1, b: 0, c: 0.21, d: 1, tx: 0, ty: 0)
        return CTFontCreateCopyWithAttributes(font, CTFontGetSize(font), &matrix, nil)
    }

    /// The system monospaced face (SF Mono) in the four variants a terminal uses.
    static func systemFaces(size: CGFloat) -> [CTFont] {
        [systemFace(size: size, bold: false, italic: false), systemFace(size: size, bold: true, italic: false),
         systemFace(size: size, bold: false, italic: true), systemFace(size: size, bold: true, italic: true)]
    }

    private static func systemFace(size: CGFloat, bold: Bool, italic: Bool) -> CTFont {
        #if os(macOS)
        var font = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        if italic {
            let descriptor = font.fontDescriptor.withSymbolicTraits(.italic)
            font = NSFont(descriptor: descriptor, size: size) ?? font
        }
        return font as CTFont
        #else
        var font = UIFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        if italic, let descriptor = font.fontDescriptor.withSymbolicTraits(.traitItalic) {
            font = UIFont(descriptor: descriptor, size: size)
        }
        return font as CTFont
        #endif
    }

    #if os(macOS)
    /// The Mac's installed monospaced fonts, one per family (its regular face), by family name — for the app's
    /// settings.
    public static func installedMonospaced() -> [TerminalFontChoice] {
        let names = NSFontManager.shared.availableFontNames(with: .fixedPitchFontMask) ?? []
        var byFamily: [String: String] = [:]
        for name in names {
            let font = CTFontCreateWithName(name as CFString, 12, nil)
            let traits = CTFontGetSymbolicTraits(font)
            guard !traits.contains(.traitBold), !traits.contains(.traitItalic),
                  let family = CTFontCopyFamilyName(font) as String?, !family.hasPrefix(".") else { continue }
            // The family's plainest face: its shortest regular name ("Menlo-Regular" over "Menlo-RegularX").
            if byFamily[family].map({ name.count < $0.count }) ?? true { byFamily[family] = name }
        }
        return byFamily.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map { TerminalFontChoice.installed(postScriptName: $0.value) }
    }
    #endif
}
