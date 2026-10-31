//
//  @file        LooksSettings.swift
//  @description Settings' Text and Colours (Docs/design/09-LOOKS.md §3, §4.5, §5): the font with Add Font… and the
//               imported families, Use on All Devices for a Mac's own font that may go, the size, line spacing,
//               ligatures and the Chinese font, a preview; the theme as three rows — Theme, When Light, When Dark —
//               each opening a list of themes with a search field, grouped by family; Minimum Contrast; Import
//               Theme…; Restore Defaults under each. And the Licences screen (§8): every notice SpectaShell ships.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  The lists are pushed on the iPad and iPhone and shown in a sheet on the Mac, whose Settings tabs have no navigation
//  (§4.5); a grid of some forty swatches inline in the form would be an iPhone's whole screen.
//
//  Choosing a family's variant for one side of Automatic offers the family's other side for the other ("Use
//  Catppuccin Latte when light?"), as most people want the pair. Choosing a theme of a family made for a font offers
//  that font ("Use VT323 too?" for Green or Amber Phosphor, 09-LOOKS.md §4.4; Kennt, 2026-10-31): a theme stays colours
//  alone, and the font stays the user's to keep.
//

import Sync
import SwiftUI
import TerminalKit
import UniformTypeIdentifiers

// MARK: - Text

struct TextSettingsSection: View {
    @Bindable var store: TerminalSettingsStore
    let showLicences: () -> Void
    @State private var addingFonts = false
    @State private var problem: String?

    var body: some View {
        Section {
            Picker("Font", selection: fontChoice) {
                ForEach(fonts, id: \.self) { Text($0.name).tag($0) }
            }
            .accessibilityIdentifier("settings.font")
            #if os(macOS)
            useOnAllDevices
            #endif
            LabeledContent("Size") {
                Stepper("\(Int(store.fontSize)) pt", value: $store.fontSize, in: TerminalPreferences.fontSizes, step: 1)
            }
            LabeledContent("Line Spacing") {
                Stepper(store.lineSpacing.formatted(.number.precision(.fractionLength(2))), value: $store.lineSpacing,
                        in: TerminalTypeface.lineSpacings, step: TerminalTypeface.lineSpacingStep)
            }
            Toggle("Ligatures", isOn: $store.ligatures)
                .accessibilityIdentifier("settings.ligatures")
            Picker("Chinese", selection: $store.chineseFont) {
                Text("System").tag(TerminalFontChoice?.none)
                ForEach(chineseFonts, id: \.self) { Text($0.name).tag(TerminalFontChoice?.some($0)) }
            }
            preview
            ForEach(store.fonts.families) { family in
                LabeledContent {
                    Button("Remove", role: .destructive) { remove(family) }.buttonStyle(.borderless)
                } label: {
                    Text(family.name)
                    Text(store.fonts.staysHere(family) ? "Too large for iCloud: on this device only"
                         : "\(family.files.count) file\(family.files.count == 1 ? "" : "s"), on all your devices")
                }
            }
            HStack {
                Button("Add Font…") { addingFonts = true }
                Spacer()
                Button("Restore Defaults") { store.restoreTextDefaults() }
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Text")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if store.drawnFont.missing {
                    Text("\(store.font.name) is not on this device; \(TerminalFontChoice.automatic.name) is used until it is.")
                        .foregroundStyle(SD.amber)
                }
                if let problem { Text(problem).foregroundStyle(SD.red) }
                Text("JetBrains Mono is the default; D2Coding when Korean is one of this device's languages, UDEV Gothic "
                     + "when Japanese is. Hangul, Japanese and Nerd Font icons are drawn in every font. Fonts you add "
                     + "go to all your devices. Chinese: the font Chinese characters are drawn in when Chinese is this "
                     + "device's first East Asian language" + (Self.readsChinese ? "; Help ▸ Terminal says how to add one."
                                                                                     : "."))
                Button("Licences…", action: showLicences).linkButton()
            }
        }
        .fileImporter(isPresented: $addingFonts, allowedContentTypes: [.font], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls):
                do {
                    let added = try store.fonts.importFiles(urls)
                    problem = nil
                    if let first = added.first { store.font = first.choice }
                } catch {
                    problem = error.localizedDescription
                }
            case .failure(let error):
                problem = error.localizedDescription
            }
        }
    }

    /// The font, as the picker shows it: a family chosen elsewhere shows as the family here.
    private var fontChoice: Binding<TerminalFontChoice> {
        Binding(get: { store.fonts.family(of: store.font)?.choice ?? store.font }, set: { store.font = $0 })
    }

    /// The bundled fonts, SF Mono, the Mac's installed monospaced fonts and the imported families; an installed copy of
    /// a bundled or imported family is not listed twice.
    private var fonts: [TerminalFontChoice] {
        var out: [TerminalFontChoice] = [.jetBrainsMono, .firaCode, .cascadiaCode, .d2Coding, .udevGothic, .vt323, .sfMono]
        out += store.fonts.families.map(\.choice)
        #if os(macOS)
        let listed = Set(out.map(\.name))
        out += TerminalFonts.installedMonospaced().filter { !listed.contains($0.name) }
        #endif
        let current = store.fonts.family(of: store.font)?.choice ?? store.font
        if !out.contains(current) { out.append(current) }
        return out
    }

    /// The fonts with Chinese ideographs: imported families, and on the Mac installed ones (§3.3).
    private var chineseFonts: [TerminalFontChoice] {
        var out = store.fonts.families.map(\.choice).filter(TerminalFonts.hasChinese)
        #if os(macOS)
        out += TerminalFonts.installedMonospaced().filter(TerminalFonts.hasChinese)
        #endif
        if let chosen = store.chineseFont, !out.contains(chosen) { out.append(chosen) }
        return out
    }

    /// Whether the device's first East Asian language is Chinese: the note points to the help's page (§3.3).
    private static var readsChinese: Bool {
        for language in Locale.preferredLanguages.map({ $0.lowercased() }) {
            if language.hasPrefix("ja") || language.hasPrefix("ko") { return false }
            if language.hasPrefix("zh") { return true }
        }
        return false
    }

    private var preview: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("stan@gpu-box:~$ ls -la")
            Text("한글 · かな · 漢字 · 0O 1lI {}[] -> != ")
        }
        .font(Font(TerminalFonts.previewFont(store.typeface.font, size: CGFloat(store.fontSize))))
        .foregroundStyle(SD.termFg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.termBg))
    }

    private func remove(_ family: FontLibrary.Family) {
        store.fonts.remove(family)
    }

    #if os(macOS)
    /// A Mac's own font goes to the iPad and iPhone only when it may (§3.8): not the system's, not a restricted one.
    @ViewBuilder private var useOnAllDevices: some View {
        if case .installed(let name) = store.font {
            let files = TerminalFonts.shareableFiles(ofInstalled: name)
            if files.isEmpty {
                Text("\(store.font.name) is this Mac's own: it stays on this Mac.").font(.caption).foregroundStyle(SD.sub)
            } else {
                LabeledContent {
                    Button("Use on All Devices") {
                        do {
                            if let family = try store.fonts.importFiles(files).first { store.font = family.choice }
                            problem = nil
                        } catch {
                            problem = error.localizedDescription
                        }
                    }
                } label: {
                    Text("On This Mac Only")
                    Text("For fonts you may use on all your devices.")
                }
            }
        }
    }
    #endif
}

// MARK: - Colours

struct ColourSettingsSection: View {
    @Bindable var store: TerminalSettingsStore
    let showLicences: () -> Void
    @State private var importing = false
    @State private var message: String?
    @State private var listing: ThemeSide?

    var body: some View {
        Section {
            Picker("Appearance", selection: $store.appearance) {
                ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.appearance")
            #if os(macOS)
            Picker("Sidebar", selection: Bindable(SidebarMetrics.shared).size) {
                ForEach(SidebarSize.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .accessibilityIdentifier("settings.sidebarSize")
            #endif
            row(.theme)
            if store.themeMode == TerminalSettingsStore.automaticThemes {
                row(.light)
                row(.dark)
            }
            Picker("Minimum Contrast", selection: $store.minimumContrast) {
                ForEach(TerminalSettings.minimumContrasts, id: \.self) { ratio in
                    Text(ratio == 1 ? "Off" : "\(ratio.formatted(.number.precision(.fractionLength(0...1)))):1")
                        .tag(ratio)
                }
            }
            ForEach(store.themes.imported) { theme in
                LabeledContent {
                    Button("Remove", role: .destructive) { store.themes.remove(theme.id) }.buttonStyle(.borderless)
                } label: {
                    Text(theme.name)
                    Text("Imported").foregroundStyle(SD.sub)
                }
            }
            HStack {
                Button("Import Theme…") { importing = true }
                Spacer()
                Button("Restore Defaults") { store.restoreColourDefaults() }
            }
            .buttonStyle(.borderless)
        } header: {
            Text("Colours")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let message { Text(message) }
                Text("Appearance makes \(AppName.shown) light or dark, or follows the system; Automatic draws the "
                     + "terminal in When Light's or When Dark's theme as it does. Minimum Contrast draws text too close "
                     + "to its background lighter or darker. Themes import from .itermcolors and Ghostty theme files.")
                Button("Licences…", action: showLicences).linkButton()
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .propertyList, .plainText],
                      allowsMultipleSelection: false) { result in
            guard case .success(let urls) = result, let url = urls.first else { return }
            importTheme(url)
        }
        #if os(macOS)
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            _ = providers.first?.loadObject(ofClass: URL.self) { url, _ in
                guard let url else { return }
                Task { @MainActor in importTheme(url) }
            }
            return true
        }
        .sheet(item: $listing) { side in
            NavigationStack {
                ThemeList(store: store, side: side) { listing = nil }
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { listing = nil } } }
            }
            .frame(minWidth: 460, minHeight: 520)
        }
        #endif
    }

    @ViewBuilder private func row(_ side: ThemeSide) -> some View {
        let value = side.name(of: store)
        #if os(macOS)
        LabeledContent(side.title) {
            Button(value) { listing = side }
        }
        #else
        NavigationLink {
            ThemeList(store: store, side: side) {}
        } label: {
            LabeledContent(side.title, value: value)
        }
        #endif
    }

    private func importTheme(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let read = try store.themes.importTheme(Data(contentsOf: url), fileName: url.lastPathComponent)
            message = "Imported \(read.theme.name)."
                + (read.ignored.isEmpty ? "" : " Not used: \(read.ignored.joined(separator: ", ")).")
        } catch {
            message = "\(url.lastPathComponent) could not be read: \(error)."
        }
    }
}

/// Which theme a list chooses.
enum ThemeSide: String, Identifiable {
    case theme, light, dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .theme: "Theme"
        case .light: "When Light"
        case .dark: "When Dark"
        }
    }

    @MainActor func name(of store: TerminalSettingsStore) -> String {
        switch self {
        case .theme:
            store.themeMode == TerminalSettingsStore.automaticThemes ? "Automatic"
                : store.themes.theme(store.themeMode)?.name ?? "Automatic"
        case .light: store.themes.theme(store.lightTheme)?.name ?? TerminalThemes.basicLight.name
        case .dark: store.themes.theme(store.darkTheme)?.name ?? TerminalThemes.basicDark.name
        }
    }
}

/// The themes to choose from (§4.5): a search field, grouped by family, the imported under their own heading; from
/// When Light only the light ones, from When Dark the dark.
struct ThemeList: View {
    @Bindable var store: TerminalSettingsStore
    let side: ThemeSide
    let chosen: () -> Void
    @State private var search = ""
    @State private var pairing: TerminalTheme?
    /// The font the chosen theme's family was made for, offered once the theme is chosen.
    @State private var familyFont: FontOffer?

    struct FontOffer: Identifiable {
        let font: TerminalFontChoice
        var id: String { font.rawValue }
    }

    /// Theme families made for a font (09-LOOKS.md §4.4).
    static let familyFonts: [String: TerminalFontChoice] = ["Phosphor": .vt323]

    var body: some View {
        List {
            if side == .theme && search.isEmpty {
                Section {
                    themeRow(name: "Automatic", preview: nil, chosen: store.themeMode == TerminalSettingsStore.automaticThemes) {
                        store.themeMode = TerminalSettingsStore.automaticThemes
                        chosen()
                    }
                } footer: {
                    Text("When Light's theme in light, When Dark's in dark.")
                }
            }
            ForEach(groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.themes) { theme in
                        themeRow(name: theme.name, preview: theme.preview, chosen: isChosen(theme)) { choose(theme) }
                    }
                }
            }
        }
        .searchable(text: $search)
        .navigationTitle(side.title)
        .alert(item: $pairing) { other in
            Alert(title: Text("Use \(other.name) when \(other.appearance == .light ? "light" : "dark")?"),
                  primaryButton: .default(Text("Use \(other.name)")) {
                      if other.appearance == .light { store.lightTheme = other.id } else { store.darkTheme = other.id }
                      chosen()
                  },
                  secondaryButton: .cancel(Text("Keep \(ThemeSide(rawValue: other.appearance.rawValue)!.name(of: store))")) {
                      chosen()
                  })
        }
        .alert(item: $familyFont) { offer in
            let font = offer.font
            return Alert(title: Text("Use \(font.name) too?"),
                  message: Text("These themes were made for \(font.name), the font of the terminals they recall."),
                  primaryButton: .default(Text("Use \(font.name)")) {
                      store.font = font
                      chosen()
                  },
                  secondaryButton: .cancel(Text("Keep \(store.font.name)")) { chosen() })
        }
    }

    private var groups: [(title: String, themes: [TerminalTheme])] {
        let wanted: [TerminalTheme] = (TerminalThemes.bundled + store.themes.imported).filter { theme in
            switch side {
            case .theme: true
            case .light: theme.appearance == .light
            case .dark: theme.appearance == .dark
            }
        }.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search)
            || $0.family.localizedCaseInsensitiveContains(search) }
        let importedIDs = Set(store.themes.imported.map(\.id))
        var order: [String] = []
        var byGroup: [String: [TerminalTheme]] = [:]
        for theme in wanted {
            let title = importedIDs.contains(theme.id) ? "Imported" : theme.family
            if byGroup[title] == nil { order.append(title) }
            byGroup[title, default: []].append(theme)
        }
        return order.map { ($0, byGroup[$0]!) }
    }

    private func isChosen(_ theme: TerminalTheme) -> Bool {
        switch side {
        case .theme: store.themeMode == theme.id
        case .light: store.lightTheme == theme.id
        case .dark: store.darkTheme == theme.id
        }
    }

    private func choose(_ theme: TerminalTheme) {
        // A family made for a font offers it, unless it is the font already (the pair below never applies to such a
        // family: its themes are all dark).
        if let font = Self.familyFonts[theme.family], store.font != font, TerminalFonts.isAvailable(font) {
            switch side {
            case .theme: store.themeMode = theme.id
            case .light: store.lightTheme = theme.id
            case .dark: store.darkTheme = theme.id
            }
            familyFont = FontOffer(font: font)
            return
        }
        switch side {
        case .theme:
            store.themeMode = theme.id
            chosen()
        case .light, .dark:
            if side == .light { store.lightTheme = theme.id } else { store.darkTheme = theme.id }
            // The family's other side, for the other appearance, when it has one not chosen already.
            let other = TerminalThemes.bundled.first {
                !theme.family.isEmpty && $0.family == theme.family && $0.appearance != theme.appearance
            }
            if let other, other.id != (side == .light ? store.darkTheme : store.lightTheme) {
                pairing = other
            } else {
                chosen()
            }
        }
    }

    private func themeRow(name: String, preview: (background: CGColor, foreground: CGColor, colors: [CGColor])?,
                          chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                swatch(preview)
                Text(name).foregroundStyle(SD.text)
                Spacer()
                if chosen { Image(systemName: "checkmark").foregroundStyle(SD.tint) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    /// The theme's background, foreground and six colours (§4.5); Automatic's, half its light and half its dark.
    @ViewBuilder private func swatch(_ preview: (background: CGColor, foreground: CGColor, colors: [CGColor])?)
        -> some View {
        Group {
            if let preview {
                sample(preview)
            } else {
                HStack(spacing: 0) {
                    sample(store.themePair.light.preview)
                    sample(store.themePair.dark.preview)
                }
            }
        }
        .frame(width: 96, height: 30)
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(SD.sep, lineWidth: 1))
    }

    private func sample(_ colours: (background: CGColor, foreground: CGColor, colors: [CGColor])) -> some View {
        HStack(spacing: 3) {
            Text("A").font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color(cgColor: colours.foreground))
            ForEach(Array(colours.colors.enumerated()), id: \.offset) { _, colour in
                Circle().fill(Color(cgColor: colour)).frame(width: 6, height: 6)
            }
        }
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .clipped()
        .background(Color(cgColor: colours.background))
    }
}

// MARK: - Licences

/// Every notice SpectaShell ships (§8): the fonts and the symbols font's glyph sets, the themes, and the libraries in
/// the app.
struct LicencesList: View {
    var body: some View {
        let notices = TerminalLicences.notices
        noticeSection("Fonts", notices.filter { $0.kind == .font })
        noticeSection("SpectaShell Symbols", notices.filter { $0.kind == .glyphs },
                      footer: "The brand icons are trademarks of their owners, drawn to name them.")
        noticeSection("Themes", notices.filter { $0.kind == .theme },
                      footer: "GitHub Theme by projekt0n, not affiliated with GitHub.")
        if !AppLibraries.all.isEmpty {
            Section("Libraries") {
                ForEach(AppLibraries.all) { library in
                    DisclosureGroup {
                        licenceText(library.text + (library.notice.map { "\n\n" + $0 } ?? ""))
                    } label: {
                        LabeledContent(library.name, value: "\(library.version) · \(library.licence)")
                    }
                }
            }
        }
        Section {
            EmptyView()
        } footer: {
            Text("These are licensed by their authors under the licences shown, and neither \(AppName.shown)'s terms nor "
                 + "the App Store's restrict them. Theme and font names are their owners'; \(AppName.shown) is not "
                 + "affiliated with them.")
        }
    }

    private func noticeSection(_ title: String, _ notices: [TerminalLicences.Notice], footer: String? = nil)
        -> some View {
        Section {
            ForEach(notices) { notice in
                DisclosureGroup {
                    licenceText(notice.text)
                } label: {
                    LabeledContent(notice.names.joined(separator: ", "), value: notice.licence)
                }
            }
        } header: {
            Text(title)
        } footer: {
            if let footer { Text(footer) }
        }
    }

    private func licenceText(_ text: String) -> some View {
        Text(text).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The Licences screen on its own, from Text and Colours.
struct LicencesPage: View {
    var body: some View {
        Form { LicencesList() }
            .formStyle(.grouped)
            .navigationTitle("Licences")
    }
}
