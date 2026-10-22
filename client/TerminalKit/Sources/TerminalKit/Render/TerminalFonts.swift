//
//  @file        TerminalFonts.swift
//  @description The terminal's font (a device setting, SiliconDesk's Docs/SDTERM-2.md §5.1): SF Mono, the bundled
//               D2Coding, a font installed on the Mac, or one the user added on the iPad or iPhone — and the four faces
//               (regular, bold, italic, bold italic) the renderer draws with.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-19
//  @lastUpdated 2026-10-23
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
//  Notes:
//  - `TerminalFontChoice` is stored as text under TerminalPreferences.fontKey: "sf-mono", "d2coding",
//    "installed:<PostScript name>" (the Mac), "file:<file name>" (a font added on the iPad or iPhone, in
//    importedDirectory).
//  - Fonts added on the iPad or iPhone are copied into Application Support/TerminalFonts; the file is the font from then
//    on.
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
    /// A font installed on the Mac, by its regular face's PostScript name.
    case installed(postScriptName: String)
    /// A font file the user added on the iPad or iPhone, by its name in TerminalFonts.importedDirectory.
    case file(name: String)

    public init(rawValue: String) {
        switch rawValue {
        case "sf-mono": self = .sfMono
        case "d2coding": self = .d2Coding
        case let raw where raw.hasPrefix("installed:"): self = .installed(postScriptName: String(raw.dropFirst(10)))
        case let raw where raw.hasPrefix("file:"): self = .file(name: String(raw.dropFirst(5)))
        default: self = Self.automatic
        }
    }

    public var rawValue: String {
        switch self {
        case .sfMono: "sf-mono"
        case .d2Coding: "d2coding"
        case .installed(let name): "installed:\(name)"
        case .file(let name): "file:\(name)"
        }
    }

    /// The choice for a device that has made none: D2Coding when Korean is among its preferred languages, else SF
    /// Mono.
    public static var automatic: TerminalFontChoice {
        automatic(languages: Locale.preferredLanguages)
    }

    static func automatic(languages: [String]) -> TerminalFontChoice {
        languages.contains { $0 == "ko" || $0.hasPrefix("ko-") } ? .d2Coding : .sfMono
    }

    /// The stored setting's default, for @AppStorage.
    public static var automaticRawValue: String { automatic.rawValue }

    /// The name shown in the app's settings.
    public var name: String {
        switch self {
        case .sfMono: "SF Mono"
        case .d2Coding: "D2Coding"
        case .installed(let postScriptName):
            (CTFontCopyFamilyName(CTFontCreateWithName(postScriptName as CFString, 12, nil)) as String?) ?? postScriptName
        case .file(let name): (name as NSString).deletingPathExtension
        }
    }
}

public enum TerminalFonts {
    /// The bundled D2Coding collection and its licence.
    public static var d2CodingURL: URL? { Bundle.module.url(forResource: "D2Coding", withExtension: "ttc",
                                                           subdirectory: "Fonts") }
    public static var d2CodingLicenseURL: URL? {
        Bundle.module.url(forResource: "D2Coding-OFL", withExtension: "txt", subdirectory: "Fonts")
    }

    /// Where fonts added on the iPad or iPhone are kept.
    public static var importedDirectory: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("TerminalFonts", isDirectory: true)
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
        case .installed(let name): installedFaces(postScriptName: name, size: 12) != nil
        case .file(let name): faces(fromFile: importedDirectory.appendingPathComponent(name), size: 12) != nil
        }
    }

    /// Regular, bold, italic and bold italic faces of the choice at `size`; SF Mono's when it cannot be loaded.
    static func faces(_ choice: TerminalFontChoice, size: CGFloat) -> [CTFont] {
        switch choice {
        case .sfMono:
            return systemFaces(size: size)
        case .d2Coding:
            return d2CodingURL.flatMap { faces(fromFile: $0, size: size) } ?? systemFaces(size: size)
        case .installed(let name):
            return installedFaces(postScriptName: name, size: size) ?? systemFaces(size: size)
        case .file(let name):
            return faces(fromFile: importedDirectory.appendingPathComponent(name), size: size) ?? systemFaces(size: size)
        }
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

    /// Fonts the user added on the iPad or iPhone, by file name.
    public static func imported() -> [TerminalFontChoice] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: importedDirectory.path)) ?? []
        return files.filter { ["ttf", "otf", "ttc"].contains(($0 as NSString).pathExtension.lowercased()) }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .map { TerminalFontChoice.file(name: $0) }
    }

    /// Adds a font file the user picked (a security-scoped URL from the document picker): copies it into
    /// importedDirectory and returns its choice, or nil when it holds no font.
    public static func importFont(from url: URL) throws -> TerminalFontChoice? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard faces(fromFile: url, size: 12) != nil else { return nil }
        try FileManager.default.createDirectory(at: importedDirectory, withIntermediateDirectories: true)
        var target = importedDirectory.appendingPathComponent(url.lastPathComponent)
        var n = 2
        let stem = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        while FileManager.default.fileExists(atPath: target.path) {
            target = importedDirectory.appendingPathComponent("\(stem) \(n).\(ext)")
            n += 1
        }
        try FileManager.default.copyItem(at: url, to: target)
        return .file(name: target.lastPathComponent)
    }

    /// Removes a font the user added; a terminal using it falls back to SF Mono until another is chosen.
    public static func removeImported(_ choice: TerminalFontChoice) {
        guard case .file(let name) = choice else { return }
        let url = importedDirectory.appendingPathComponent(name)
        descriptorCache.removeObject(forKey: url as NSURL)
        try? FileManager.default.removeItem(at: url)
    }
}
