//
//  @file        TerminalPaneView.swift
//  @description The engine's terminal pane for SwiftUI: shows a TerminalModel in the platform's terminal view (AppKit
//               on the Mac, UIKit on the iPad and iPhone), drawn as TerminalSettings say, with its scroll bar and find
//               bar, and wired to the engine's user through TerminalHooks — the input and sizes it sends, links, paths
//               to files, the keyboard, the key row's menus, the app's own shortcuts and drops.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-31
//
//  Written after SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalWidget.swift (its `configure`
//  wiring and its two representables), which showed a terminal as a widget of a remote window; here the engine's user
//  places the pane where it likes (a tab, a split) and gives it what SiliconDesk's widget found in its session.
//
//  The pane takes all the space it is offered. Its colours are the settings' pair of themes, the one for the appearance
//  the pane is drawn in (TerminalTheme.swift, Docs/design/09-LOOKS.md §4.1), with the settings' Minimum Contrast; its
//  font, size, ligatures, line spacing and Chinese font are the settings' (TerminalFonts.swift). A
//  change to the settings reaches the pane at once. Until the first frame arrives, the view is blank on the theme
//  background; a pane without a model shows nothing more. What else a pane shows — its terminal closed, a host's
//  colour, a mark when a program wants the user — is the engine's user's to draw around it.
//
//  The keyboard: the view takes it when clicked or tapped, and when `focusRequest` takes a new value
//  (Docs/design/05-WINDOWS.md §1: the pane that becomes the one in use is made first responder); `hooks.focusChanged`
//  says when it takes it or gives it up, so the engine's user knows which pane is in use. While `covered` (something
//  the engine's user draws over the pane, as the iPhone's tab switcher), it gives up the keyboard and takes none, and
//  takes it back when uncovered if it held it: left in the pane, the on-screen keyboard and key row stayed over what
//  covered it.
//
//  Watching (`watching`, 2026-10-26, Docs/design/07-TEAMS.md §1): the terminal shows a shell another client holds, at
//  that client's size; the pane shows the whole screen, scaled down to fit when it is larger
//  (TerminalViewCore.fitsScreen), and what is typed goes nowhere. On the iPad and iPhone it holds no keyboard while it
//  watches, as when covered, so no on-screen keyboard rises for typing that reaches nothing; on the Mac it keeps the
//  keyboard, for Copy and Find.
//
//  Find: the find bar of the pane's group (`find`, TerminalFind.swift) shows over the pane's top-right corner while it
//  is open over this pane, in the platform's look (Docs/design/01-DESIGN.md §6); on the iPhone, Find is the system's
//  find navigator instead (TerminalUIView.usesFindNavigator). The scroll bar shows over the pane's right edge while it
//  scrolls, or stands at its right, as the settings have it (TerminalScrollBar.swift).
//
//  Drops: with `hooks.drop`, the pane takes the items it names and is ringed in the accent colour while something is
//  dragged over it (TerminalDrop.swift); without, it takes none. The drop target is there either way, so giving or
//  taking away the handler never rebuilds the terminal view.
//

import SwiftUI

/// How the views draw and behave: the device's terminal preferences (TerminalPreferences.swift), as the engine's user
/// keeps them.
public struct TerminalSettings: Equatable, Sendable {
    /// Points; clamped to TerminalPreferences.fontSizes when drawn.
    public var fontSize: Double
    public var font: TerminalFontChoice
    /// The light and the dark theme; the pane draws the one for its appearance (09-LOOKS.md §4.1).
    public var themes: TerminalThemePair
    /// The font's ligatures, the line spacing and the Chinese font (09-LOOKS.md §3.3, §3.5, §3.9).
    public var ligatures: Bool
    public var lineSpacing: Double
    public var chineseFont: TerminalFontChoice?
    /// Minimum Contrast's ratio; 1 is off (09-LOOKS.md §5).
    public var minimumContrast: Double
    /// Option with a character key sends it with Alt (ESC and the character), instead of typing Option's character.
    public var optionAsMeta: Bool
    public var bell: TerminalBell
    public var scrollBar: TerminalScrollBarSetting
    /// The iPad's and iPhone's key row, in palette order (TerminalRowKey.resolved).
    public var keyRow: [TerminalRowKey]
    /// The key row shows while a hardware keyboard is connected too.
    public var keyRowWithKeyboard: Bool

    public init(fontSize: Double = TerminalPreferences.defaultFontSize, font: TerminalFontChoice = .automatic,
                themes: TerminalThemePair = .automatic, ligatures: Bool = false, lineSpacing: Double = 1,
                chineseFont: TerminalFontChoice? = nil, minimumContrast: Double = TerminalSettings.defaultMinimumContrast,
                optionAsMeta: Bool = false, bell: TerminalBell = .default,
                scrollBar: TerminalScrollBarSetting = .default, keyRow: [TerminalRowKey] = TerminalRowKey.defaults,
                keyRowWithKeyboard: Bool = false) {
        self.fontSize = fontSize
        self.font = font
        self.themes = themes
        self.ligatures = ligatures
        self.lineSpacing = lineSpacing
        self.chineseFont = chineseFont
        self.minimumContrast = minimumContrast
        self.optionAsMeta = optionAsMeta
        self.bell = bell
        self.scrollBar = scrollBar
        self.keyRow = keyRow
        self.keyRowWithKeyboard = keyRowWithKeyboard
    }

    /// Minimum Contrast's default, 1.5:1 (Kennt, 2026-10-31), and its steps: off, then up to WCAG's AAA for text.
    public static let defaultMinimumContrast = TerminalContrast.defaultMinimum
    public static let minimumContrasts: [Double] = [1, 1.5, 2, 3, 4.5, 7]

    /// How the font is set, for the renderer.
    public var typeface: TerminalTypeface {
        TerminalTypeface(font: font, ligatures: ligatures, lineSpacing: lineSpacing, chinese: chineseFont)
    }
}

/// What a pane asks of the engine's user. Every hook runs on the main actor; the pane reads them again at every update,
/// so they may capture what the user's view has at that moment.
public struct TerminalHooks {
    /// Input for the pane's terminal — text, keys, pastes, mouse actions, focus — for the engine (TerminalInput, its
    /// terminal_id set). Nothing is sent while the pane has no model.
    public var send: @MainActor (TKTerminalInput) -> Void
    /// The size the pane draws its terminal at, in cells, for the engine (TerminalResize, its terminal_id set): when the
    /// pane is first laid out with a model, and at every change of its size or font.
    public var resize: @MainActor (TKTerminalResize) -> Void
    /// The pane took (true) or gave up the keyboard.
    public var focusChanged: @MainActor (Bool) -> Void
    /// A link was opened: Command-click, or Open Link or Open File in the context menu.
    public var openLink: @MainActor (TerminalLinkTarget) -> Void
    /// Which printed paths name files on the terminal's host, relative ones from `directory` ("" for the terminal's
    /// own): `answer` each one's absolute path or "", in order, or nil when no answer will come. A path is underlined
    /// and opens as a link only once answered (TerminalLinks.swift). The default answers nil: no paths are links.
    public var askPaths: @MainActor (_ directory: String, _ paths: [String],
                                     _ answer: @escaping @MainActor ([String]?) -> Void) -> Void
    /// The items of the key row's Snippets and Hosts buttons (TerminalRowKey.snippets, .hosts), read when they open.
    public var snippets: @MainActor () -> [TerminalMenuItem]
    public var hosts: @MainActor () -> [TerminalMenuItem]
    /// Opens the engine's user's own view when the key row's Snippets button is pressed, instead of the menu of
    /// `snippets` (the iPhone's snippets sheet); nil: the menu. Read when the row is built, so whether it is set must
    /// stay the same for the pane's life.
    public var openSnippets: (@MainActor () -> Void)?
    /// Whether a key is one of the app's own shortcuts, by its Latin character (by position, whatever the input
    /// source) and the modifiers held. The iPad's and iPhone's view passes such a key on to the app's key commands
    /// instead of sending it to the program; on the Mac the menu bar takes key equivalents first anyway.
    public var isAppShortcut: @MainActor (_ key: String, _ modifiers: EventModifiers) -> Bool
    /// What the pane takes when something is dropped on it; nil: nothing.
    public var drop: TerminalDropHandler?

    public init(send: @escaping @MainActor (TKTerminalInput) -> Void,
                resize: @escaping @MainActor (TKTerminalResize) -> Void,
                focusChanged: @escaping @MainActor (Bool) -> Void = { _ in },
                openLink: @escaping @MainActor (TerminalLinkTarget) -> Void = { _ in },
                askPaths: @escaping @MainActor (_ directory: String, _ paths: [String],
                                                _ answer: @escaping @MainActor ([String]?) -> Void) -> Void
                    = { _, _, answer in answer(nil) },
                snippets: @escaping @MainActor () -> [TerminalMenuItem] = { [] },
                hosts: @escaping @MainActor () -> [TerminalMenuItem] = { [] },
                openSnippets: (@MainActor () -> Void)? = nil,
                isAppShortcut: @escaping @MainActor (_ key: String, _ modifiers: EventModifiers) -> Bool
                    = { _, _ in false },
                drop: TerminalDropHandler? = nil) {
        self.send = send
        self.resize = resize
        self.focusChanged = focusChanged
        self.openLink = openLink
        self.askPaths = askPaths
        self.snippets = snippets
        self.hosts = hosts
        self.openSnippets = openSnippets
        self.isAppShortcut = isAppShortcut
        self.drop = drop
    }
}

/// A terminal pane (see the file notes).
public struct TerminalPaneView: View {
    private let model: TerminalModel?
    private let settings: TerminalSettings
    private let find: TerminalFind?
    private let focusRequest: Int
    private let covered: Bool
    private let watching: Bool
    private let hooks: TerminalHooks
    @Environment(\.colorScheme) private var appearance
    /// Where the view is scrolled, for the scroll bar; only the bar observes it.
    @State private var scroll = TerminalScrollState()

    /// - Parameters:
    ///   - model: the terminal shown; nil: none (the pane is blank).
    ///   - settings: how it draws and behaves.
    ///   - find: the find state of the pane's window or tab group; nil: the pane has no Find.
    ///   - focusRequest: each new non-zero value makes the pane take the keyboard once (also the value it is first
    ///     shown with).
    ///   - covered: something is drawn over the pane: it holds no keyboard (see the file notes).
    ///   - watching: another client holds the terminal's keyboard: the whole screen shows (see the file notes).
    ///   - hooks: what the pane asks of its user.
    public init(model: TerminalModel?, settings: TerminalSettings = TerminalSettings(), find: TerminalFind? = nil,
                focusRequest: Int = 0, covered: Bool = false, watching: Bool = false, hooks: TerminalHooks) {
        self.model = model
        self.settings = settings
        self.find = find
        self.focusRequest = focusRequest
        self.covered = covered
        self.watching = watching
        self.hooks = hooks
    }

    public var body: some View {
        let theme = settings.themes.theme(dark: appearance == .dark)
        let ink = Color(cgColor: theme.colors.foreground), background = Color(cgColor: theme.colors.background)
        HStack(spacing: 0) {
            TerminalViewRepresentable(model: model, settings: settings, theme: theme, find: find, scroll: scroll,
                                      focusRequest: focusRequest, covered: covered, watching: watching, hooks: hooks)
                .overlay(alignment: .trailing) {
                    if settings.scrollBar == .whileScrolling {
                        TerminalScrollBarSlot(state: scroll, setting: settings.scrollBar, ink: ink,
                                              background: background)
                    }
                }
            // Also before the first frame: the terminal's width must not change once it has one.
            if settings.scrollBar == .shown {
                TerminalScrollBarSlot(state: scroll, setting: settings.scrollBar, ink: ink, background: background)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .modifier(TerminalDropTarget(handler: hooks.drop))
        .overlay(alignment: .topTrailing) {
            if let find, find.shown, let model, find.active == model.id, !Self.usesFindNavigator {
                TerminalFindBar(find: find)
            }
        }
    }

    /// Find is the system's navigator here (the iPhone), not the find bar.
    private static var usesFindNavigator: Bool {
        #if os(iOS)
        TerminalUIView.usesFindNavigator
        #else
        false
        #endif
    }
}

/// Gives the view what the pane holds: the model, the settings and the hooks, at every update.
@MainActor
private func configure(_ core: TerminalViewCore, model: TerminalModel?, settings: TerminalSettings, theme: TerminalTheme,
                       scale: CGFloat, find: TerminalFind?, scroll: TerminalScrollState, hooks: TerminalHooks) {
    core.theme = theme
    if core.minimumContrast != settings.minimumContrast { core.minimumContrast = settings.minimumContrast }
    if core.scrollState !== scroll { core.scrollState = scroll }
    core.drawsScrollPosition = settings.scrollBar == .off
    core.optionAsMeta = settings.optionAsMeta
    core.bell = settings.bell
    core.find = find
    core.focusChanged = { hooks.focusChanged($0) }
    core.openLink = { hooks.openLink($0) }
    core.askPaths = { directory, paths, answer in hooks.askPaths(directory, paths, answer) }
    core.rowMenu = { key in
        switch key {
        case .snippets: hooks.snippets()
        case .hosts: hooks.hosts()
        default: []
        }
    }
    core.rowOpens = { key in
        guard key == .snippets, let open = hooks.openSnippets else { return nil }
        return open
    }
    core.isAppShortcut = { hooks.isAppShortcut($0, $1) }
    core.send = { [weak core] kind in
        guard let id = core?.model?.id else { return }
        hooks.send(TKTerminalInput.with {
            $0.terminalID = id.rawValue
            $0.kind = kind
        })
    }
    core.reportSize = { [weak core] columns, rows in
        guard let id = core?.model?.id else { return }
        hooks.resize(TKTerminalResize.with {
            $0.terminalID = id.rawValue
            $0.columns = UInt32(columns)
            $0.rows = UInt32(rows)
        })
    }
    core.setFont(size: CGFloat(TerminalPreferences.clamped(settings.fontSize)), scale: scale, typeface: settings.typeface)
    core.bind(model)
    find?.attach(core)
    core.invalidate(nil)
}

/// The value of `focusRequest` the view last honoured.
private final class TerminalFocusRequests {
    var honoured = 0
}

#if os(macOS)
private struct TerminalViewRepresentable: NSViewRepresentable {
    let model: TerminalModel?
    let settings: TerminalSettings
    let theme: TerminalTheme
    let find: TerminalFind?
    let scroll: TerminalScrollState
    let focusRequest: Int
    let covered: Bool
    let watching: Bool
    let hooks: TerminalHooks

    func makeCoordinator() -> TerminalFocusRequests { TerminalFocusRequests() }

    func makeNSView(context: Context) -> TerminalNSView {
        TerminalNSView(fontSize: CGFloat(TerminalPreferences.clamped(settings.fontSize)))
    }

    func updateNSView(_ view: TerminalNSView, context: Context) {
        configure(view.core, model: model, settings: settings, theme: theme,
                  scale: view.window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2, find: find,
                  scroll: scroll, hooks: hooks)
        view.core.fitsScreen = watching
        view.setCovered(covered)
        if focusRequest != context.coordinator.honoured {
            context.coordinator.honoured = focusRequest
            view.takeKeyboard()
        }
    }
}
#else
private struct TerminalViewRepresentable: UIViewRepresentable {
    let model: TerminalModel?
    let settings: TerminalSettings
    let theme: TerminalTheme
    let find: TerminalFind?
    let scroll: TerminalScrollState
    let focusRequest: Int
    let covered: Bool
    let watching: Bool
    let hooks: TerminalHooks

    func makeCoordinator() -> TerminalFocusRequests { TerminalFocusRequests() }

    func makeUIView(context: Context) -> TerminalUIView {
        TerminalUIView(fontSize: CGFloat(TerminalPreferences.clamped(settings.fontSize)))
    }

    func updateUIView(_ view: TerminalUIView, context: Context) {
        configure(view.core, model: model, settings: settings, theme: theme, scale: view.traitCollection.displayScale,
                  find: find, scroll: scroll, hooks: hooks)
        view.setKeyRow(settings.keyRow, withKeyboard: settings.keyRowWithKeyboard)
        view.setKeyRowStyle(context.environment.terminalKeyRowStyle)
        view.core.fitsScreen = watching
        view.setCovered(covered || watching)
        if focusRequest != context.coordinator.honoured {
            context.coordinator.honoured = focusRequest
            view.takeKeyboard()
        }
    }
}
#endif

/// The pane as a drop target for the user's handler (TerminalDropHandler), ringed while something is over it.
private struct TerminalDropTarget: ViewModifier {
    let handler: TerminalDropHandler?
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    Rectangle()
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: handler?.types ?? [], isTargeted: $targeted) { providers in
                handler?.perform(providers) ?? false
            }
    }
}

/// The find bar over a terminal, in the platform's look: the query, whether it is a regular expression (.*) and whether
/// every tab is searched (All Tabs), "3 of 12", up (older) and down (newer), and Done. Return goes up, Shift-Return
/// down, Escape closes it and gives the keyboard back to the terminal.
private struct TerminalFindBar: View {
    @Bindable var find: TerminalFind
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("Find", text: $find.query)
                .textFieldStyle(.roundedBorder)
                .focused($focused)
                .frame(width: 180)
                .onChange(of: find.query) { find.queryChanged() }
                .onSubmit {
                    find.step(older: true)
                    focused = true
                }
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    find.step(older: false)
                    return .handled
                }
                .onKeyPress(.escape) {
                    find.close()
                    return .handled
                }
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
            toggle(".*", "Regular Expression", on: $find.regex)
            toggle("All Tabs", "Find in All Tabs", on: $find.allTabs)
            Text(status)
                .font(.caption)
                .foregroundStyle(find.problem == nil ? Color.secondary : Color.red)
                .monospacedDigit()
                .frame(minWidth: 64, alignment: .leading)
            button("chevron.up", "Older match", shortcut: [.command]) { find.step(older: true) }
            button("chevron.down", "Newer match", shortcut: [.command, .shift]) { find.step(older: false) }
            Button("Done") { find.close() }
        }
        .controlSize(.small)
        .padding(8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1))
        }
        .shadow(color: .black.opacity(0.18), radius: 8, y: 2)
        .padding(8)
        .onAppear { focused = true }
        .onChange(of: find.focusRequests) { focused = true }
    }

    private var status: String {
        if let problem = find.problem { return problem }
        if find.query.isEmpty { return "" }
        guard let current = find.current, find.count > 0 else { return "No matches" }
        return "\(current + 1) of \(find.count)"
    }

    /// A button that stays in while its option is on; a change finds again.
    private func toggle(_ title: String, _ label: String, on: Binding<Bool>) -> some View {
        Toggle(title, isOn: on)
            .toggleStyle(.button)
            .onChange(of: on.wrappedValue) { find.optionsChanged() }
            .help(label)
            .accessibilityLabel(label)
    }

    private func button(_ symbol: String, _ label: String, shortcut: EventModifiers,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol) }
            .keyboardShortcut("g", modifiers: shortcut)
            .disabled(find.count == 0)
            .buttonStyle(.borderless)
            .help(label)
            .accessibilityLabel(label)
    }
}
