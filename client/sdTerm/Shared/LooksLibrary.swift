//
//  @file        LooksLibrary.swift
//  @description What the user imported for the terminal's looks (Docs/design/09-LOOKS.md §3.8, §4.6): themes
//               (ThemeLibrary) — `.itermcolors` and Ghostty files read into TerminalKit's TerminalTheme and kept as its
//               file — and fonts (FontLibrary), several files at once grouped into families; both kept in the app's
//               folder and synced (AppSync), the fonts' files as their records' assets.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  Fonts are read from their files, never registered with the system (no entitlement). A file is kept as
//  `<sha256>.<ext>` in Fonts/, its facts in fonts.json (SyncedFont, as it syncs): the same file imported on two devices
//  is one. A family's id is a SHA-256 of its files' hashes, sorted, so every device names it the same once it has heard
//  of the same files; a family that gains a file gets a new id, and a choice of it is found again by its name
//  (`family(named:)`). A file larger than CloudKit's asset limit stays on its device and says so.
//
//  Until 2026-10-31 the iPad and iPhone kept a font added from Files as one file in Application Support/TerminalFonts,
//  chosen as `file:<name>`; those files are imported as families here once (`migrateLegacy`) and the choice follows.
//
//  Notes:
//  - Themes/imported.json and Fonts/fonts.json are lists of the synced values, mode 0600; a theme's file is its JSON.
//  - A font record can arrive before its file, or without it (a read of the whole zone leaves files out): such a font
//    is `missing` until AppSync fetches its file; its family is not offered until it has every file.
//

import CryptoKit
import Foundation
import Observation
import Sync
import TerminalKit

// MARK: - Themes

@MainActor @Observable
final class ThemeLibrary {
    /// The imported themes, as they sync, in the order imported.
    private(set) var synced: [SyncedTheme] = []
    /// The same, read.
    private(set) var imported: [TerminalTheme] = []
    @ObservationIgnored private let file: URL
    /// Something changed here (an import, a removal): sync sends it.
    @ObservationIgnored var onChange: () -> Void = {}

    init(folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        file = folder.appendingPathComponent("imported.json")
        if let data = try? Data(contentsOf: file), let list = try? JSONDecoder().decode([SyncedTheme].self, from: data) {
            set(list)
        }
    }

    /// Every theme: the bundled, then the imported.
    var all: [TerminalTheme] { TerminalThemes.bundled + imported }

    func theme(_ id: String) -> TerminalTheme? {
        TerminalThemes.bundled(id) ?? imported.first { $0.id == id }
    }

    /// Reads a theme file and keeps it; what it ignored is returned to be said. The same file again is the same theme.
    func importTheme(_ data: Data, fileName: String) throws -> TerminalThemeFiles.Imported {
        let read = try TerminalThemeFiles.read(data, fileName: fileName)
        let text = String(decoding: read.theme.json(), as: UTF8.self)
        var list = synced.filter { $0.id != read.theme.id }
        list.append(SyncedTheme(id: read.theme.id, file: text, modified: .now))
        set(list)
        save()
        onChange()
        return read
    }

    func remove(_ id: String) {
        guard synced.contains(where: { $0.id == id }) else { return }
        set(synced.filter { $0.id != id })
        save()
        onChange()
    }

    /// Another device's changes.
    func receive(_ changed: [SyncedTheme], removing: [String]) {
        var list = synced.filter { theme in !removing.contains(theme.id) && !changed.contains { $0.id == theme.id } }
        list += changed
        set(list)
        save()
    }

    private func set(_ list: [SyncedTheme]) {
        synced = list
        imported = list.compactMap { try? TerminalTheme(json: Data($0.file.utf8)) }
    }

    private func save() {
        do {
            try JSONEncoder().encode(synced).write(to: file, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
            NSLog("sdTerm: the imported themes could not be saved: %@", String(describing: error))
        }
    }
}

// MARK: - Fonts

@MainActor @Observable
final class FontLibrary {
    /// A family of imported files.
    struct Family: Identifiable, Equatable {
        let name: String
        let files: [SyncedFont]
        /// A SHA-256 of its files' hashes (header).
        var id: String { FontLibrary.familyID(files.map(\.hash)) }
        var choice: TerminalFontChoice { .family(name: name, id: id) }
    }

    /// Every imported file, as it syncs.
    private(set) var files: [SyncedFont] = []
    @ObservationIgnored let folder: URL
    @ObservationIgnored private let index: URL
    /// Something changed here: sync sends it.
    @ObservationIgnored var onChange: () -> Void = {}

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        index = folder.appendingPathComponent("fonts.json")
        if let data = try? Data(contentsOf: index), let list = try? JSONDecoder().decode([SyncedFont].self, from: data) {
            files = list
        }
        publish()
    }

    /// Where a file is kept.
    func url(_ font: SyncedFont) -> URL {
        let ext = (font.fileName as NSString).pathExtension.lowercased()
        return folder.appendingPathComponent(font.hash + "." + (ext.isEmpty ? "ttf" : ext))
    }

    func has(_ font: SyncedFont) -> Bool { FileManager.default.fileExists(atPath: url(font).path) }

    /// Files whose records came without them: AppSync fetches them.
    var missing: [SyncedFont] { files.filter { !has($0) && $0.size <= SyncedFont.largestFile } }

    /// The files that sync: all but those over CloudKit's asset limit, which stay on their device (09-LOOKS.md §6).
    var syncing: [SyncedFont] { files.filter { $0.size <= SyncedFont.largestFile } }

    /// The families, each with all its files here, by name.
    var families: [Family] {
        Dictionary(grouping: files, by: \.family)
            .filter { $0.value.allSatisfy(has) }
            .map { Family(name: $0.key, files: $0.value.sorted { $0.postScriptName < $1.postScriptName }) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// A family chosen on another device, or before it gained a file: by its id, else by its name.
    func family(of choice: TerminalFontChoice) -> Family? {
        guard case .family(let name, let id) = choice else { return nil }
        let all = families
        return all.first { $0.id == id } ?? all.first { $0.name == name }
    }

    /// Whether a family's files stay on this device (one is over CloudKit's limit).
    func staysHere(_ family: Family) -> Bool { family.files.contains { $0.size > SyncedFont.largestFile } }

    nonisolated static func familyID(_ hashes: [String]) -> String {
        SHA256.hash(data: Data(hashes.sorted().joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }
            .joined()
    }

    /// Why an import was refused.
    struct ImportError: LocalizedError {
        let errorDescription: String?
    }

    /// Imports font files the user picked (security-scoped URLs from a picker or a drop): each copied by its hash,
    /// grouped by family. Returns the families they made or grew.
    @discardableResult
    func importFiles(_ urls: [URL]) throws -> [Family] {
        var names: Set<String> = []
        var refused: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url), let font = try add(data, fileName: url.lastPathComponent) else {
                refused.append(url.lastPathComponent)
                continue
            }
            names.insert(font.family)
        }
        if !names.isEmpty {
            save()
            onChange()
        }
        if names.isEmpty && !refused.isEmpty {
            throw ImportError(errorDescription: "\(refused.joined(separator: ", ")) holds no font.")
        }
        return families.filter { names.contains($0.name) }
    }

    /// Keeps a font file's bytes; nil when they hold no font.
    private func add(_ data: Data, fileName: String) throws -> SyncedFont? {
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let temporary = folder.appendingPathComponent(".import-" + hash)
        try data.write(to: temporary, options: .atomic)
        defer { try? FileManager.default.removeItem(at: temporary) }
        guard let first = TerminalFonts.fonts(inFile: temporary).first else { return nil }
        let font = SyncedFont(hash: hash, family: first.family, postScriptName: first.postScriptName,
                              fileName: fileName, size: data.count, added: .now)
        if !has(font) { try FileManager.default.copyItem(at: temporary, to: url(font)) }
        files.removeAll { $0.hash == hash }
        files.append(font)
        publish()
        return font
    }

    /// Removes a family here and, synced, everywhere.
    func remove(_ family: Family) {
        let hashes = Set(family.files.map(\.hash))
        for font in family.files { try? FileManager.default.removeItem(at: url(font)) }
        files.removeAll { hashes.contains($0.hash) }
        save()
        publish()
        onChange()
    }

    // MARK: Sync

    /// Another device's changes.
    func receive(_ changed: [SyncedFont], removing: [String]) {
        for hash in removing {
            if let font = files.first(where: { $0.hash == hash }) { try? FileManager.default.removeItem(at: url(font)) }
        }
        files.removeAll { font in removing.contains(font.hash) || changed.contains { $0.hash == font.hash } }
        files += changed
        // A file that came before its record waits under its hash alone.
        for font in changed where !has(font) {
            let waiting = folder.appendingPathComponent(".incoming-" + font.hash)
            if FileManager.default.fileExists(atPath: waiting.path) {
                try? FileManager.default.moveItem(at: waiting, to: url(font))
            }
        }
        save()
        publish()
    }

    /// A file that came with its record (CloudKit's copy is temporary): kept now, under its record's hash.
    func received(file: URL, hash: String) {
        guard let data = try? Data(contentsOf: file) else { return }
        store(data, hash: hash)
    }

    /// A file fetched or received: kept when it is the file its hash names.
    func store(_ data: Data, hash: String) {
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == hash else { return }
        if let font = files.first(where: { $0.hash == hash }) {
            try? data.write(to: url(font), options: .atomic)
            publish()
        } else {
            try? data.write(to: folder.appendingPathComponent(".incoming-" + hash), options: .atomic)
        }
    }

    // MARK: Before families

    /// Imports the fonts the iPad and iPhone kept before families (header), once; returns the choice each file name
    /// becomes.
    func migrateLegacy(from legacy: URL) -> [String: TerminalFontChoice] {
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: legacy.path) else { return [:] }
        var choices: [String: TerminalFontChoice] = [:]
        for name in names where ["ttf", "otf", "ttc"].contains((name as NSString).pathExtension.lowercased()) {
            let url = legacy.appendingPathComponent(name)
            guard let data = try? Data(contentsOf: url), let font = try? add(data, fileName: name) else { continue }
            choices[name] = families.first { $0.name == font.family }?.choice
        }
        if !choices.isEmpty {
            save()
            onChange()
        }
        try? FileManager.default.removeItem(at: legacy)
        return choices
    }

    // MARK: Keeping

    /// Tells TerminalKit which files make each family.
    private func publish() {
        var map: [String: [URL]] = [:]
        for family in families { map[family.id] = family.files.map(url) }
        TerminalFonts.setImportedFamilies(map)
    }

    private func save() {
        do {
            try JSONEncoder().encode(files).write(to: index, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: index.path)
        } catch {
            NSLog("sdTerm: the imported fonts could not be saved: %@", String(describing: error))
        }
    }
}
