//
//  @file        SettingsView.swift
//  @description The Settings window (Mac) and screen (iPad, iPhone): the terminal's text, colours, keyboard, bell,
//               scroll bar and shell integration (Docs/DESIGN.md §6.3), and syncing through iCloud (§6.7), in the
//               platform's own form.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Written after the logic of SiliconDesk's Terminal Options (client/SiliconDesk/Desktop/StyleManager.swift, its
//  Terminal section): the fonts offered — SF Mono, D2Coding, the Mac's installed monospaced fonts — the text size in
//  TerminalPreferences' steps, each colour scheme with a preview of its colours, and D2Coding's licence, which its OFL
//  asks to be shown with the font. Drawn here with the platform's controls instead of Motif's.
//

import Sync
import SwiftUI
import TerminalKit

struct SettingsView: View {
    @Bindable var store: TerminalSettingsStore
    var sync: AppSync?
    @Environment(\.colorScheme) private var appearance
    @State private var showsLicence = false

    var body: some View {
        Form {
            Section("Text") {
                Picker("Font", selection: $store.font) {
                    ForEach(fonts, id: \.self) { choice in
                        Text(choice.name).tag(choice)
                    }
                }
                LabeledContent("Size") {
                    Stepper("\(Int(store.fontSize)) pt", value: $store.fontSize,
                            in: TerminalPreferences.fontSizes, step: 1)
                }
                Button("D2Coding Licence…") { showsLicence = true }
                    .linkButton()
            }
            Section("Colours") {
                Picker("Scheme", selection: $store.colorScheme) {
                    ForEach(TerminalColorScheme.allCases) { scheme in
                        HStack {
                            SchemeSwatch(scheme: scheme, dark: appearance == .dark)
                            Text(scheme.name)
                        }
                        .tag(scheme)
                    }
                }
                .pickerStyle(.inline)
            }
            Section("Keyboard") {
                Toggle("Use Option as Meta", isOn: $store.optionAsMeta)
            }
            Section("Bell and Scrolling") {
                Picker("Bell", selection: $store.bell) {
                    ForEach(TerminalBell.available) { Text($0.name).tag($0) }
                }
                Picker("Scroll Bar", selection: $store.scrollBar) {
                    ForEach(TerminalScrollBarSetting.available) { Text($0.name).tag($0) }
                }
            }
            Section {
                Toggle("Shell Integration", isOn: $store.shellIntegration)
                Picker("Notify When a Command Ends", selection: $store.commandNotice) {
                    ForEach(CommandNotice.allCases) { Text($0.name).tag($0) }
                }
                .disabled(!store.shellIntegration)
            } header: {
                Text("Shell")
            } footer: {
                Text("New shells mark their prompts and commands, so you can move between prompts, copy a command's "
                     + "output and hear when a long one ends. Your shell's own files are not changed.")
            }
            if let sync { SyncSection(sync: sync) }
        }
        .formStyle(.grouped)
        .frame(minWidth: 460)
        .sheet(isPresented: $showsLicence) { LicenceView(dismiss: { showsLicence = false }) }
    }

    /// SF Mono, D2Coding, and the Mac's installed monospaced fonts (on the iPad and iPhone, the fonts added from Files).
    private var fonts: [TerminalFontChoice] {
        var out: [TerminalFontChoice] = [.sfMono, .d2Coding]
        #if os(macOS)
        out += TerminalFonts.installedMonospaced()
        #else
        out += TerminalFonts.imported()
        #endif
        if !out.contains(store.font) { out.append(store.font) }
        return out
    }
}

/// Syncing through iCloud: the switch, how it stands, and Sync Now.
private struct SyncSection: View {
    @Bindable var sync: AppSync

    var body: some View {
        Section {
            if let cloud = sync.cloud {
                Toggle("Sync Through iCloud", isOn: $sync.isEnabled)
                if sync.isEnabled {
                    LabeledContent("Status", value: status(cloud))
                    Button("Sync Now") { cloud.syncNow() }
                        .disabled(cloud.phase == .off || cloud.phase == .noAccount)
                }
            } else {
                Text("This build of sdTerm is not signed for iCloud.").foregroundStyle(.secondary)
            }
        } header: {
            Text("iCloud")
        } footer: {
            Text("Your hosts and the host keys you trust follow you to your other devices. This device's own key and "
                 + "your passwords never leave it.")
        }
    }

    private func status(_ cloud: CloudSync) -> String {
        switch cloud.phase {
        case .off: "Off"
        case .noAccount: "Not signed in to iCloud"
        case .working: "Syncing…"
        case .upToDate:
            cloud.lastSynced.map { "Up to date, \($0.formatted(date: .omitted, time: .shortened))" } ?? "Up to date"
        case .problem(let sentence): sentence
        }
    }
}

/// A scheme's background with its first colours on it.
private struct SchemeSwatch: View {
    let scheme: TerminalColorScheme
    let dark: Bool

    var body: some View {
        let preview = scheme.preview(dark: dark)
        HStack(spacing: 2) {
            ForEach(Array(preview.colors.prefix(6).enumerated()), id: \.offset) { _, color in
                Rectangle().fill(Color(cgColor: color)).frame(width: 6, height: 10)
            }
        }
        .padding(4)
        .background(Color(cgColor: preview.background), in: RoundedRectangle(cornerRadius: 3))
    }
}

/// D2Coding's licence, as its OFL asks it to be shown with the font.
private struct LicenceView: View {
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("D2Coding — SIL Open Font License 1.1").font(.headline)
            ScrollView {
                Text(licence).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack {
                Spacer()
                Button("Done", action: dismiss).keyboardShortcut(.defaultAction)
            }
        }
        .padding()
        .frame(minWidth: 520, minHeight: 420)
    }

    private var licence: String {
        TerminalFonts.d2CodingLicenseURL.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
