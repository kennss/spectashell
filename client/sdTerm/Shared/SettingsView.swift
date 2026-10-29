//
//  @file        SettingsView.swift
//  @description Settings (Docs/design/04-APP.md §3, design ROUND3.md §9): the terminal's text with a preview in its
//               font, the colour schemes as swatches, the keyboard (the key row on the iPad and iPhone), the bell and
//               scroll bar, the shell's integration and when a long command's end is told, the triggers, how coding
//               agents use the pages beside their shells, and syncing through this device's name and iCloud — in the
//               platform's own forms: the Mac's Settings window in tabs (MacSettings), a form sheet on the iPad, the
//               Settings tab on the iPhone (after its Connections, PhoneWindow.swift).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Written after the logic of SiliconDesk's Terminal Options (client/SiliconDesk/Desktop/StyleManager.swift, its
//  Terminal section): the fonts offered — SF Mono, D2Coding, the Mac's installed monospaced fonts — the text size in
//  TerminalPreferences' steps, each colour scheme with a preview of its colours, and D2Coding's licence, which its OFL
//  asks to be shown with the font. The schemes keep the terminal's own names (04-APP.md §1), drawn as round 3's
//  swatches. A trigger's pattern is checked with the core (RE2) before it is kept (TriggerEditorSheet).
//

import Sync
import SwiftUI
import TerminalKit
import Triggers

/// The Settings' parts: the Mac's tabs, in order; on the iPad, the form's sections.
enum SettingsPane: String, CaseIterable, Identifiable {
    case text, colours, keyboard, shell, triggers, agents, iCloud

    var id: String { rawValue }

    var title: String {
        switch self {
        case .text: "Text"
        case .colours: "Colours"
        case .keyboard: "Keyboard"
        case .shell: "Shell"
        case .triggers: "Triggers"
        case .agents: "Agents"
        case .iCloud: "This Device"
        }
    }

    var symbol: String {
        switch self {
        case .text: "textformat.size"
        case .colours: "paintpalette"
        case .keyboard: "keyboard"
        case .shell: "terminal"
        case .triggers: "bolt"
        case .agents: "sparkles"
        case .iCloud: "ipad.and.iphone"
        }
    }
}

/// The settings of `panes`, as one grouped form, after `leading` (the iPhone's Connections, ROUND3.md §9).
struct SettingsView<Leading: View>: View {
    @Bindable var store: TerminalSettingsStore
    var sync: AppSync?
    let triggers: TriggersModel
    var panes: [SettingsPane] = SettingsPane.allCases
    @ViewBuilder var leading: () -> Leading
    @State private var showsLicence = false
    @State private var triggerEditing: TriggerEditorItem?

    init(store: TerminalSettingsStore, sync: AppSync?, triggers: TriggersModel,
         panes: [SettingsPane] = SettingsPane.allCases, @ViewBuilder leading: @escaping () -> Leading) {
        self.store = store
        self.sync = sync
        self.triggers = triggers
        self.panes = panes
        self.leading = leading
    }

    var body: some View {
        Form {
            leading()
            ForEach(panes) { pane in
                switch pane {
                case .text: textSection
                case .colours: SchemeSwatches(store: store)
                case .keyboard: keyboardSection
                case .shell:
                    bellSection
                    shellSection
                case .triggers:
                    #if os(macOS)
                    TriggerSections(triggers: triggers) { triggerEditing = $0 }
                    #else
                    Section {
                        NavigationLink {
                            TriggersPage(triggers: triggers)
                        } label: {
                            LabeledContent("Triggers", value: "\(triggers.book.active.count) on")
                        }
                    }
                    #endif
                case .agents:
                    AgentPagesSection()
                case .iCloud:
                    DeviceNameSection()
                    if let sync { SyncSection(sync: sync) }
                }
            }
        }
        .formStyle(.grouped)
        .sheet(isPresented: $showsLicence) { LicenceView(dismiss: { showsLicence = false }) }
        // On the form, not on a section: a list unloads a section scrolled out of view, and a sheet on it would not open.
        .sheet(item: $triggerEditing) { item in
            TriggerEditorSheet(triggers: triggers, trigger: item.trigger, isNew: item.isNew) { triggerEditing = nil }
        }
    }

    // MARK: Text

    private var textSection: some View {
        Section {
            Picker("Font", selection: $store.font) {
                ForEach(fonts, id: \.self) { choice in
                    Text(choice.name).tag(choice)
                }
            }
            LabeledContent("Size") {
                Stepper("\(Int(store.fontSize)) pt", value: $store.fontSize, in: TerminalPreferences.fontSizes, step: 1)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("stan@gpu-box:~$ ls -la")
                Text("한글 입력 · 0O 1lI {}[] ->")
            }
            .font(Font(TerminalFonts.previewFont(store.font, size: CGFloat(store.fontSize))))
            .foregroundStyle(SD.termFg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.termBg))
        } header: {
            Text("Text")
        } footer: {
            // Beside the text in the Mac's wide form; under it on iOS, where beside it squeezed the text into a narrow
            // column on an iPhone.
            #if os(macOS)
            HStack(spacing: 4) { fontNote }
            #else
            VStack(alignment: .leading, spacing: 4) { fontNote }
            #endif
        }
    }

    @ViewBuilder private var fontNote: some View {
        Text("D2Coding is the default when Korean is one of this device's languages. SIL Open Font License 1.1.")
        Button("Licence…") { showsLicence = true }.linkButton()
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

    // MARK: Keyboard, bell, shell

    private var keyboardSection: some View {
        Section("Keyboard") {
            #if os(iOS)
            NavigationLink {
                KeyRowPage(store: store)
            } label: {
                LabeledContent("Key Row", value: "\(store.keyRow.count) keys")
            }
            Toggle("Show the Key Row with a Hardware Keyboard", isOn: $store.keyRowWithKeyboard)
            #endif
            Toggle("Use Option as Meta", isOn: $store.optionAsMeta)
        }
    }

    private var bellSection: some View {
        Section("Bell and Scrolling") {
            Picker("Bell", selection: $store.bell) {
                ForEach(TerminalBell.available) { Text($0.name).tag($0) }
            }
            Picker("Scroll Bar", selection: $store.scrollBar) {
                ForEach(TerminalScrollBarSetting.available) { Text($0.name).tag($0) }
            }
        }
    }

    private var shellSection: some View {
        Section {
            Toggle("Shell Integration", isOn: $store.shellIntegration)
            Toggle("Open Web Links Beside the Shell", isOn: $store.webLinksBeside)
            Picker("Search With", selection: $store.searchEngine) {
                ForEach(SearchEngine.allCases) { Text($0.name).tag($0) }
            }
            Picker("Notify When a Command Ends", selection: $store.commandNotice) {
                ForEach(CommandNotice.allCases) { Text($0.name).tag($0) }
            }
            .disabled(!store.shellIntegration)
        } header: {
            Text("Shell")
        } footer: {
            Text("Marks prompts and commands and reports the folder. It is injected when a shell starts; your shell files "
                 + "are not changed. Search With is what a page's address bar searches when what you type is not an "
                 + "address.")
        }
    }
}

// MARK: - Colours

/// The colour schemes as swatches (ROUND3.md §9): each a two-line sample in its own colours; Automatic half dark,
/// half light; the chosen one ringed in tint.
private struct SchemeSwatches: View {
    @Bindable var store: TerminalSettingsStore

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
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                ForEach(TerminalColorScheme.allCases) { scheme in swatch(scheme) }
            }
            .padding(.vertical, 4)
        } header: {
            Text("Colours")
        } footer: {
            #if os(macOS)
            Text("Appearance makes \(AppName.shown) light or dark, or follows the system. The terminal's Automatic scheme "
                 + "follows it; the others keep their own colours. Sidebar sets the size of \(AppName.shown)'s sidebar; "
                 + "Automatic follows System Settings › Appearance › Sidebar icon size.")
            #else
            Text("Appearance makes \(AppName.shown) light or dark, or follows the system. The terminal's Automatic scheme "
                 + "follows it; the others keep their own colours.")
            #endif
        }
    }

    private func swatch(_ scheme: TerminalColorScheme) -> some View {
        let chosen = store.colorScheme == scheme
        return Button { store.colorScheme = scheme } label: {
            VStack(alignment: .leading, spacing: 6) {
                Group {
                    if scheme == .automatic {
                        HStack(spacing: 0) {
                            sample(scheme.preview(dark: true))
                            sample(scheme.preview(dark: false))
                        }
                    } else {
                        sample(scheme.preview(dark: true))
                    }
                }
                .frame(height: 50)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(chosen ? SD.tint : SD.sep, lineWidth: chosen ? 2 : 1))
                Text(scheme.name).font(.system(size: 12, weight: chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? SD.tint : SD.sub)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    private func sample(_ colours: (background: CGColor, foreground: CGColor, colors: [CGColor])) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 0) {
                Text("stan").foregroundStyle(Color(cgColor: colours.colors[1]))
                Text(":~$ ").foregroundStyle(Color(cgColor: colours.foreground))
                Text("ls").foregroundStyle(Color(cgColor: colours.colors[3]))
            }
            HStack(spacing: 3) {
                ForEach(Array(colours.colors.enumerated()), id: \.offset) { _, colour in
                    Circle().fill(Color(cgColor: colour)).frame(width: 7, height: 7)
                }
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        // Automatic's halves are narrower than the sample: it is cut at their edge, never wrapped.
        .clipped()
        .background(Color(cgColor: colours.background))
    }
}

// MARK: - Key row (iPad, iPhone)

#if os(iOS)
/// The keys of the key row, chosen from the palette and kept in its order (sdterm.md §2.12).
private struct KeyRowPage: View {
    @Bindable var store: TerminalSettingsStore

    var body: some View {
        Form {
            Section {
                ForEach(TerminalRowKey.allCases) { key in
                    Toggle(key.name, isOn: Binding(
                        get: { store.keyRow.contains(key) },
                        set: { on in
                            var chosen = Set(store.keyRow)
                            if on { chosen.insert(key) } else { chosen.remove(key) }
                            store.keyRow = TerminalRowKey.allCases.filter(chosen.contains)
                        }))
                }
            } footer: {
                Text("The keys are shown in this order above the on-screen keyboard.")
            }
            Section {
                Button("Restore the Default Keys") { store.keyRow = TerminalRowKey.defaults }
            }
        }
        .navigationTitle("Key Row")
    }
}
#endif

// MARK: - Triggers

/// The Triggers page (iOS, pushed from Settings): the sections in a form, which shows the editor.
struct TriggersPage: View {
    let triggers: TriggersModel
    @State private var editing: TriggerEditorItem?

    var body: some View {
        Form { TriggerSections(triggers: triggers) { editing = $0 } }
            .formStyle(.grouped)
            .navigationTitle("Triggers")
            .sheet(item: $editing) { item in
                TriggerEditorSheet(triggers: triggers, trigger: item.trigger, isNew: item.isNew) { editing = nil }
            }
    }
}

/// One section per trigger — its pattern, highlight and notify — then New Trigger (ROUND3.md §9.2). The form holding
/// them shows the editor (`edit`).
struct TriggerSections: View {
    let triggers: TriggersModel
    let edit: (TriggerEditorItem) -> Void

    var body: some View {
        ForEach(triggers.book.triggers) { trigger in
            Section {
                LabeledContent("Pattern") {
                    Text(trigger.pattern).font(.system(size: 12, design: .monospaced)).lineLimit(2)
                        .truncationMode(.middle).textSelection(.enabled)
                }
                Toggle("Highlight the Line", isOn: binding(trigger, \.highlight))
                Toggle("Notify", isOn: binding(trigger, \.notify))
                Button(trigger.isDefault ? "Edit…" : "Edit or Delete…") {
                    edit(TriggerEditorItem(trigger: trigger, isNew: false))
                }
                .accessibilityIdentifier("trigger.edit.\(trigger.title)")
            } header: {
                Text(trigger.title)
            }
        }
        Section {
            Button("New Trigger") { edit(TriggerEditorItem(trigger: Trigger(), isNew: true)) }
        } footer: {
            Text("A trigger watches every line a shell prints. A notification for a pane not in front goes to "
                 + "Notification Centre. Patterns are RE2, as Go's regexp reads them.")
        }
    }

    private func binding(_ trigger: Trigger, _ key: WritableKeyPath<Trigger, Bool>) -> Binding<Bool> {
        Binding(get: { triggers.book[trigger.id]?[keyPath: key] ?? false }, set: { on in
            guard var changed = triggers.book[trigger.id] else { return }
            changed[keyPath: key] = on
            triggers.save(changed)
        })
    }
}

struct TriggerEditorItem: Identifiable {
    let trigger: Trigger
    let isNew: Bool
    var id: String { trigger.id }
}

/// New Trigger and Edit Trigger: name, pattern (checked by the core before it is kept), highlight, notify; Delete for
/// the user's own.
struct TriggerEditorSheet: View {
    let triggers: TriggersModel
    let isNew: Bool
    let done: () -> Void
    @State private var trigger: Trigger
    @State private var problem = ""
    @State private var checking = false
    @State private var deleting = false

    init(triggers: TriggersModel, trigger: Trigger, isNew: Bool, done: @escaping () -> Void) {
        self.triggers = triggers
        self.isNew = isNew
        self.done = done
        _trigger = State(initialValue: trigger)
    }

    var body: some View {
        SDSheet(title: isNew ? "New Trigger" : "Edit Trigger", confirm: "Save", canConfirm: canSave, onConfirm: save,
                onCancel: done) {
            FormSection(footer: problem.isEmpty ? "RE2, matched against each line a shell prints, as Go's regexp reads it."
                        : "") {
                FormRow(label: "Name") {
                    FormField(prompt: "Optional: the pattern names it", text: $trigger.name)
                        .accessibilityIdentifier("trigger.name")
                }
                FormRow(label: "Pattern") {
                    FormField(prompt: "CUDA out of memory|Killed", text: $trigger.pattern, mono: true)
                        .accessibilityIdentifier("trigger.pattern")
                }
                if !problem.isEmpty {
                    Text("RE2 cannot read it: \(problem)").font(.system(size: 12.5)).foregroundStyle(SD.red)
                        .accessibilityIdentifier("trigger.problem")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14).padding(.vertical, 9)
                        .background(SD.redSoft)
                }
            }
            FormSection {
                switchRow("Highlight the line", $trigger.highlight)
                switchRow("Notify", $trigger.notify)
            }
            if !isNew && !trigger.isDefault {
                FormSection {
                    FormDestructiveRow(title: "Delete Trigger") { deleting = true }.accessibilityIdentifier("trigger.delete")
                }
            }
        }
        .onChange(of: trigger.pattern) { problem = "" }
        .confirmationDialog("Delete \(trigger.title)?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Trigger", role: .destructive) {
                triggers.remove(trigger.id)
                done()
            }
        } message: {
            Text("It is deleted on all your devices.")
        }
    }

    private func switchRow(_ title: String, _ on: Binding<Bool>) -> some View {
        HStack {
            Text(title).font(.system(size: FormRow<EmptyView>.textSize))
            Spacer(minLength: 10)
            Toggle("", isOn: on).labelsHidden().toggleStyle(.switch)
        }
        .padding(.horizontal, 14).frame(minHeight: FormRow<EmptyView>.rowHeight)
    }

    private var canSave: Bool {
        !trigger.pattern.trimmingCharacters(in: .whitespaces).isEmpty && problem.isEmpty && !checking
    }

    /// Kept only once the core says RE2 reads the pattern.
    private func save() {
        checking = true
        triggers.check(trigger.pattern) { error in
            checking = false
            guard error.isEmpty else {
                problem = error
                return
            }
            trigger.name = trigger.name.trimmingCharacters(in: .whitespaces)
            triggers.save(trigger)
            done()
        }
    }
}

// MARK: - This device

/// This device's name (DeviceName.swift): what other devices and hosts call it.
/// How a coding agent uses the pages beside its shell (05-WINDOWS.md §3): the keeper program's MCP server, added to
/// Claude Code or Codex in a shell where the agent runs — on a host whose shells are kept, or on this Mac — and its
/// page command for any other agent.
struct AgentPagesSection: View {
    /// The keeper program on every host whose shells are kept: the link to the build last put there (02-CONNECTIONS.md
    /// §3).
    static let hostProgram = "~/.local/share/spectashell/current/spectashell-keeper"

    #if os(macOS)
    /// The Mac's own, in the app.
    static var macProgram: String {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/spectashell-keeper").path
            .replacingOccurrences(of: " ", with: "\\ ")
    }
    #endif

    /// The commands that add the pages to agents, for the keeper program at `program`.
    static func commands(_ program: String) -> [(agent: String, command: String)] {
        [("Claude Code", "claude mcp add --scope user spectashell -- \(program) mcp"),
         ("Codex", "codex mcp add spectashell -- \(program) mcp"),
         ("Any other", "\(program) page --help")]
    }

    var body: some View {
        Section {
            Text("An agent in a kept shell can open the page of a server it started beside its shell, read it, click "
                 + "and type in it, and see its console and a picture of it — on the page you see. Run one of these "
                 + "once in a shell where the agent runs.")
                .font(.callout).foregroundStyle(SD.sub)
            commands(title: "On a host whose shells are kept", Self.hostProgram)
            #if os(macOS)
            commands(title: "On this Mac", Self.macProgram)
            #endif
        } header: {
            Text("Pages for Agents")
        } footer: {
            Text("A host's agents can be kept off this device's pages in the host's menu. Nothing listens on a port: "
                 + "the commands come over the shell's own connection.")
        }
    }

    private func commands(title: String, _ program: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.subheadline.weight(.semibold))
            ForEach(Self.commands(program), id: \.agent) { item in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(item.agent).font(.caption).foregroundStyle(SD.sub).frame(width: 78, alignment: .leading)
                    Text(verbatim: item.command).font(.system(size: 11.5, design: .monospaced))
                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                    CopyButton { item.command }
                        .buttonStyle(.borderless)
                        .accessibilityIdentifier("agents.copy.\(item.agent)")
                }
            }
        }
        .padding(.vertical, 2)
    }
}

private struct DeviceNameSection: View {
    @Bindable private var name = DeviceName.shared

    var body: some View {
        Section {
            TextField("Name", text: $name.custom, prompt: Text(DeviceName.defaultName))
                .accessibilityIdentifier("settings.deviceName")
        } header: {
            Text("This Device")
        } footer: {
            Text("What your other devices call this one when it holds a shell (\u{201C}on \(name.current)\u{201D}), and "
                 + "the name on its key in hosts' authorized_keys. Empty: \(DeviceName.defaultName).")
        }
    }
}

// MARK: - iCloud

/// Syncing through iCloud: the switch, how it stands, and Sync Now (ROUND3.md §9.3).
private struct SyncSection: View {
    @Bindable var sync: AppSync

    var body: some View {
        Section {
            if let cloud = sync.cloud {
                Toggle("Sync Through iCloud", isOn: $sync.isEnabled)
                LabeledContent("Status") {
                    let (text, colour) = status(cloud)
                    Text(text).foregroundStyle(colour)
                }
                if sync.keysWaitForICloud {
                    // A device that has not read its teams yet puts no key on any host by itself (07-TEAMS.md §1).
                    LabeledContent("Keys on Hosts") {
                        Text("Waiting for iCloud").foregroundStyle(SD.amber)
                    }
                    .help("Until iCloud is read, \(AppName.shown) puts no key on a host by itself, so it never writes "
                          + "to a teammate's account it does not know of yet.")
                }
                Button("Sync Now") { cloud.syncNow() }
                    .disabled(!sync.isEnabled || cloud.phase == .off || cloud.phase == .noAccount)
            } else {
                Text("This build of \(AppName.shown) is not signed for iCloud.").foregroundStyle(.secondary)
            }
        } header: {
            Text("iCloud")
        } footer: {
            // All that syncs (06-SYNC.md §1); until 2026-10-29 it named the first five only.
            Text("Hosts and groups, snippets, triggers, saved forwards, favourite folders, clouds' machines, trusted "
                 + "host keys and your devices' public keys. This device's key and your passwords never leave it.")
        }
    }

    private func status(_ cloud: CloudSync) -> (String, Color) {
        guard sync.isEnabled else { return ("Off", SD.faint) }
        switch cloud.phase {
        case .off: return ("Off", SD.faint)
        case .noAccount: return ("Not signed in to iCloud", SD.amber)
        case .working: return ("Syncing…", SD.sub)
        case .upToDate:
            return (cloud.lastSynced.map { "Up to date · \($0.formatted(date: .omitted, time: .shortened))" } ?? "Up to date",
                    SD.tint)
        case .problem(let sentence): return (sentence, SD.red)
        }
    }
}

// MARK: - Licence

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

extension SettingsView where Leading == EmptyView {
    /// The settings alone (the Mac's tabs, the iPad's sheet).
    init(store: TerminalSettingsStore, sync: AppSync?, triggers: TriggersModel,
         panes: [SettingsPane] = SettingsPane.allCases) {
        self.init(store: store, sync: sync, triggers: triggers, panes: panes) { EmptyView() }
    }
}
