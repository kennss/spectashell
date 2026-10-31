//
//  @file        LooksTests.swift
//  @description The looks as the app keeps them (TerminalSettingsStore, LooksLibrary.swift; Docs/design/09-LOOKS.md
//               §3.8, §4, §6): the font and colours kept before they synced are read into the looks once; the themes
//               drawn are Automatic's pair, one theme, or the pair when an id is not found; a Mac's installed font is
//               this device's own, a bundled one synced; imported font files group into a family by name whose id is
//               the same on every device, and a file that comes before its record waits for it; an imported theme is
//               kept and read again.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  Each test keeps its files in a folder of its own and its settings in a defaults suite of its own.
//

import Foundation
import Sync
import Testing
import TerminalKit
@testable import sdTerm

@MainActor
struct LooksTests {
    private func fresh() -> (UserDefaults, URL) {
        let defaults = UserDefaults(suiteName: "looks-\(UUID().uuidString)")!
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("looks-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (defaults, folder)
    }

    @Test func whatWasKeptBeforeIsReadIntoTheLooksOnce() {
        let (defaults, folder) = fresh()
        defaults.set("fira-code", forKey: TerminalPreferences.fontKey)
        defaults.set("solarizedDark", forKey: TerminalPreferences.colorSchemeKey)
        let store = TerminalSettingsStore(defaults: defaults, folder: folder)
        #expect(store.font == .firaCode && store.themeMode == "solarized-dark")
        #expect(store.looks.font?.set == Date(timeIntervalSince1970: 0), "any choice made since wins")
        #expect(defaults.string(forKey: TerminalPreferences.fontKey) == nil)
        #expect(defaults.string(forKey: TerminalPreferences.colorSchemeKey) == nil)
        // Read again: the same.
        #expect(TerminalSettingsStore(defaults: defaults, folder: folder).looks == store.looks)
        // A Mac's installed font stays the device's own; Automatic was never a choice.
        let (other, otherFolder) = fresh()
        other.set("installed:Menlo-Regular", forKey: TerminalPreferences.fontKey)
        other.set("automatic", forKey: TerminalPreferences.colorSchemeKey)
        let mac = TerminalSettingsStore(defaults: other, folder: otherFolder)
        #expect(mac.deviceFont == .installed(postScriptName: "Menlo-Regular") && mac.looks.isEmpty)
    }

    @Test func theThemesDrawnAreThePairOrOneTheme() {
        let (defaults, folder) = fresh()
        let store = TerminalSettingsStore(defaults: defaults, folder: folder)
        #expect(store.looks.isEmpty, "a device that never chose writes nothing")
        #expect(store.themePair == .automatic)
        store.darkTheme = "catppuccin-mocha"
        #expect(store.themePair.dark.id == "catppuccin-mocha" && store.themePair.light.id == "basic-light")
        store.themeMode = "nord"
        #expect(store.themePair.light.id == "nord" && store.themePair.dark.id == "nord")
        // An id not found (an import still syncing): Automatic's pair, the choice kept.
        store.themeMode = "imported-0000000000000000"
        #expect(store.themePair.dark.id == "catppuccin-mocha" && store.themeMode == "imported-0000000000000000")
        store.restoreColourDefaults()
        #expect(store.themePair == .automatic && store.minimumContrast == 1.5)
    }

    @Test func aMacsOwnFontIsThisDevicesAndABundledOneSyncs() {
        let (defaults, folder) = fresh()
        let store = TerminalSettingsStore(defaults: defaults, folder: folder)
        var changes = 0
        store.onLooksChange = { changes += 1 }
        store.font = .installed(postScriptName: "Menlo-Regular")
        #expect(store.deviceFont != nil && store.looks.font == nil && changes == 0)
        store.font = .cascadiaCode
        #expect(store.deviceFont == nil && store.looks.font?.value == "cascadia-code" && changes == 1)
        #expect(store.settings.font == .cascadiaCode)
        // Restore Defaults syncs "no choice", not this device's default, so each device draws its own language's.
        store.restoreTextDefaults()
        #expect(store.looks.font?.value == "" && store.font == .automatic)
    }

    @Test func importedFilesAreAFamilyWhoseIdIsTheSameEverywhere() throws {
        let (_, folder) = fresh()
        let library = FontLibrary(folder: folder)
        let files = ["CascadiaCode-Regular.ttf", "CascadiaCode-Bold.ttf"].map(Self.bundledFont)
        let families = try library.importFiles(files)
        #expect(families.count == 1 && families[0].name == "Cascadia Code" && families[0].files.count == 2)
        #expect(TerminalFonts.isAvailable(families[0].choice))
        // Another device that heard of the same files names the family the same.
        let (_, elsewhere) = fresh()
        let other = FontLibrary(folder: elsewhere)
        // The file comes before its record (CloudKit hands it while the record is read): it waits for it.
        let regular = try Data(contentsOf: files[0])
        let regularFont = library.files.first { $0.postScriptName == "CascadiaCode-Regular" }!
        other.store(regular, hash: regularFont.hash)
        other.receive(library.files, removing: [])
        #expect(other.has(regularFont))
        #expect(other.missing.map(\.hash) == library.files.filter { $0.hash != regularFont.hash }.map(\.hash))
        #expect(other.families.isEmpty, "not offered until it has every file")
        let bold = library.files.first { $0.postScriptName == "CascadiaCode-Bold" }!
        other.store(try Data(contentsOf: files[1]), hash: bold.hash)
        #expect(other.families.map(\.id) == families.map(\.id))
        // A file whose bytes are not its hash is not kept.
        other.store(Data("no".utf8), hash: String(repeating: "0", count: 64))
        // A choice of the family before it gained a file is found by its name.
        #expect(library.family(of: .family(name: "Cascadia Code", id: "older"))?.id == families[0].id)
        library.remove(families[0])
        #expect(library.files.isEmpty && !TerminalFonts.isAvailable(families[0].choice))
        #expect(throws: FontLibrary.ImportError.self) {
            try library.importFiles([folder.appendingPathComponent("fonts.json")])
        }
    }

    @Test func anImportedThemeIsKeptAndReadAgain() throws {
        let (_, folder) = fresh()
        let library = ThemeLibrary(folder: folder)
        var text = (0..<16).map { "palette = \($0)=#1010\(String(format: "%02x", $0))" }.joined(separator: "\n")
        text += "\nbackground = #fafafa\nforeground = #202020\n"
        let read = try library.importTheme(Data(text.utf8), fileName: "Paper")
        #expect(read.theme.appearance == .light && library.theme(read.theme.id)?.name == "Paper")
        #expect(ThemeLibrary(folder: folder).imported == [read.theme])
        library.remove(read.theme.id)
        #expect(ThemeLibrary(folder: folder).imported.isEmpty)
    }

    /// A bundled font file, as a file a user might import.
    private static func bundledFont(_ name: String) -> URL {
        let bundle = Bundle(for: TerminalSettingsStore.self)
        let found = [bundle.resourceURL, Bundle.main.resourceURL].compactMap { $0 }.lazy.compactMap { base in
            FileManager.default.enumerator(at: base, includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.first { $0.lastPathComponent == name }
        }.first
        return found!
    }
}
