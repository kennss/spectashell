//
//  @file        SDDialog.swift
//  @description The one dialog of design round 3 (ROUND3.md §2.6), used for the keep-shells question, a connection's
//               questions (§7), Rename Tab (§1.4), the file manager's name taken (03-FILES.md §2) and later the trial
//               and purchase (ROUND3.md §10): an icon tile, a title with a kicker, paragraphs, a block of details, an
//               optional field, an optional check ("Apply to All"), buttons and a foot note.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-02
//
//  Its layout follows the device: on the Mac a 470 pt card, its buttons in a row at the right with the default
//  rightmost; on the iPad a 450 pt card; on the iPhone a bottom sheet whose buttons stack full width, default first.
//  The details block shows every value whole, wrapping anywhere, so a fingerprint is never cut. A dialog with a field
//  hands what was typed to the button chosen.
//
//  A dialog that goes without a button — swiped down, or replaced by the next one — runs its own `cancel`, which answers
//  its own question. The window once cancelled "the question shown" when a sheet's dismissal ended instead; but on a
//  fast host the next question (Add Key, after the password) was shown before the password's sheet had finished
//  going, and its late dismissal answered Add Key with no: the key was never added, and the dialog's Add Key then
//  answered a question that had ended (2026-10-24, the M5 iPad and the iPhone).
//
//  On the iPad and iPhone a dialog takes the keyboard focus into its sheet: its field, or, without one, a holder that
//  asks for no keyboard (DialogFocusHolder). A sheet that took none left the focus where it was, so the terminal's
//  on-screen keyboard and key row stayed up over the iPhone's half-height sheet and covered its buttons — the host key
//  question's Trust and Connect on a first connection (the website's recording, 2026-10-31). The terminal giving the
//  keyboard up as the dialog came was not enough: UIKit keeps the keyboard of a presentation's start whoever holds it
//  (probe, 2026-11-02). When the sheet goes, UIKit gives the focus back to the terminal, its keyboard with it.
//
//  A secret's field takes the system's AutoFill (Field.Content): the user's own password manager — Passwords,
//  1Password — fills it after its own Face ID, and SpectaShell still stores nothing (Kennt, 2026-11-01). The field had
//  been given the names' setting, which turns AutoFill off (`.textContentType(.none)`), so a password was always typed.
//

import SwiftUI
import Hosts

/// What a dialog says and offers.
struct DialogContent: Identifiable {
    enum Icon {
        /// A host's tile.
        case tile(TileLook)
        /// A glyph on a tone: neutral (`field`), tint, error (`redSoft`).
        case glyph(String, Tone)
    }

    enum Tone { case neutral, tint, error }

    struct Detail {
        let key: String
        let value: String
        var red = false
    }

    struct Field {
        /// What a field holds, for the system's AutoFill: a secret the user's password manager may fill, a one-time
        /// code (iOS offers one from Messages or Passwords), or text nothing fills (a name).
        enum Content { case text, password, oneTimeCode }

        let label: String
        var secure = true
        var mono = false
        var initial = ""
        var prompt = ""
        /// nil: a secure field holds a password, any other text.
        var content: Content? = nil

        var filledAs: Content { content ?? (secure ? .password : .text) }
    }

    /// A check box above the buttons; the buttons read it from its box when chosen.
    struct Check {
        let label: String
        let box: CheckBox
    }

    /// What a Check holds, read by the dialog's buttons.
    final class CheckBox {
        var on = false
    }

    struct Action {
        enum Kind { case primary, secondary, destructiveFill, destructiveText }
        let title: String
        var kind = Kind.secondary
        /// Gets what the field holds ("" without one).
        let run: (String) -> Void
    }

    let id = UUID()
    let icon: Icon
    let title: String
    var kicker = ""
    var paragraphs: [String] = []
    /// A box of the host's own words (keyboard-interactive's name and instruction), shown as sent.
    var quote = ""
    var details: [Detail] = []
    var field: Field?
    var check: Check?
    /// In the order the Mac lays them out, left to right; the last is the default. The iPhone stacks them reversed.
    let actions: [Action]
    var foot = ""
    /// Run when the dialog is dismissed without a button (Escape, a swipe down).
    var cancel: () -> Void = {}
}

struct SDDialog: View {
    let content: DialogContent
    let dismiss: () -> Void
    @State private var text: String
    @FocusState private var fieldFocused: Bool
    /// A button or Escape answered it; going without one cancels it.
    @State private var answered = false
    @State private var checked = false

    init(content: DialogContent, dismiss: @escaping () -> Void) {
        self.content = content
        self.dismiss = dismiss
        _text = State(initialValue: content.field?.initial ?? "")
    }

    private var isPhone: Bool {
        #if os(iOS)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            ForEach(Array(content.paragraphs.enumerated()), id: \.offset) { _, paragraph in
                Text(paragraph).font(.system(size: 14)).lineSpacing(4).foregroundStyle(SD.sub)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !content.quote.isEmpty {
                Text(content.quote).font(.system(size: 13, design: .monospaced)).foregroundStyle(SD.text)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(SD.sheetField))
            }
            if !content.details.isEmpty { details }
            if let field = content.field { fieldView(field) }
            if let check = content.check {
                Toggle(check.label, isOn: Binding(get: { checked }, set: { checked = $0; check.box.on = $0 }))
                    .font(.system(size: 13.5))
                    #if os(macOS)
                    .toggleStyle(.checkbox)
                    #endif
            }
            buttons
            if !content.foot.isEmpty {
                // It wraps as the paragraphs do: in the iPhone's half-height sheet it was cut to one line ("…so they
                // will not as…", the simulator, 2026-11-02).
                Text(content.foot).font(.system(size: 12)).foregroundStyle(SD.faint)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity).multilineTextAlignment(.center)
            }
        }
        .padding(isPhone ? EdgeInsets(top: 24, leading: 22, bottom: 40, trailing: 22) : EdgeInsets(top: 22, leading: 24, bottom: 20, trailing: 24))
        .frame(width: isPhone ? nil : Self.cardWidth)
        .background(SD.sheetCard)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dialog.card")
        #if os(iOS)
        .background { if content.field == nil { DialogFocusHolder() } }
        #endif
        .onAppear { fieldFocused = content.field != nil }
        .onDisappear { if !answered { content.cancel() } }
        .onExitCommandIfMac {
            answered = true
            content.cancel()
            dismiss()
        }
    }

    #if os(macOS)
    private static let cardWidth: CGFloat? = 470
    #else
    private static let cardWidth: CGFloat? = 450
    #endif

    private var header: some View {
        HStack(alignment: .center, spacing: 14) {
            icon
            VStack(alignment: .leading, spacing: 3) {
                Text(content.title).font(.system(size: 18, weight: .bold)).fixedSize(horizontal: false, vertical: true)
                if !content.kicker.isEmpty {
                    Text(content.kicker).font(.system(size: 12.5)).foregroundStyle(SD.sub)
                }
            }
        }
    }

    private var icon: some View {
        iconTile.accessibilityElement().accessibilityIdentifier("dialog.icon")
    }

    @ViewBuilder private var iconTile: some View {
        switch content.icon {
        case .tile(let look):
            HostTile(look: look, size: 44, radius: 12)
        case .glyph(let glyph, let tone):
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tone == .error ? SD.redSoft : (tone == .tint ? SD.tintSoft : SD.sheetField))
                .frame(width: 44, height: 44)
                .overlay(Text(glyph).font(.system(size: 18, weight: .bold, design: .monospaced))
                    .foregroundStyle(tone == .error ? SD.red : (tone == .tint ? SD.tint : SD.sub)))
        }
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(content.details.enumerated()), id: \.offset) { _, detail in
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(detail.key).font(.system(size: 12.5)).foregroundStyle(SD.sub).frame(width: 88, alignment: .leading)
                    Text(detail.value).font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(detail.red ? SD.red : SD.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.sheetField))
    }

    private func fieldView(_ field: DialogContent.Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(field.label).font(.system(size: 12.5)).foregroundStyle(SD.sub)
            Group {
                if field.secure {
                    SecureField(field.prompt, text: $text)
                } else {
                    TextField(field.prompt, text: $text)
                }
            }
            .textFieldStyle(.plain)
            .font(field.mono ? .system(size: 14, design: .monospaced) : .system(size: 15))
            .entry(field.filledAs)
            .focused($fieldFocused)
            .onSubmit { choose(defaultAction) }
            .padding(.horizontal, 12)
            .frame(height: 42)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.sheetField))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(fieldFocused ? SD.tint : .clear, lineWidth: 1.5))
        }
    }

    private var defaultAction: DialogContent.Action? { content.actions.last }

    @ViewBuilder private var buttons: some View {
        if isPhone {
            VStack(spacing: 10) {
                ForEach(Array(content.actions.reversed().enumerated()), id: \.offset) { _, action in
                    button(action, height: 48, radius: 12).frame(maxWidth: .infinity)
                }
            }
        } else {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                ForEach(Array(content.actions.enumerated()), id: \.offset) { index, action in
                    button(action, height: 32, radius: 8)
                        .keyboardShortcut(index == content.actions.count - 1 ? .defaultAction : nil)
                }
            }
        }
    }

    private func button(_ action: DialogContent.Action, height: CGFloat, radius: CGFloat) -> some View {
        Button { choose(action) } label: {
            Text(action.title)
                .font(.system(size: 13.5, weight: action.kind == .primary || action.kind == .destructiveFill ? .semibold : .medium))
                .padding(.horizontal, 14)
                .frame(maxWidth: isPhone ? .infinity : nil, minHeight: height)
                .foregroundStyle(foreground(action.kind))
                .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(background(action.kind)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("dialog.button.\(action.title)")
    }

    private func choose(_ action: DialogContent.Action?) {
        guard let action else { return }
        answered = true
        dismiss()
        action.run(text)
    }

    private func foreground(_ kind: DialogContent.Action.Kind) -> Color {
        switch kind {
        case .primary: SD.onTint
        case .secondary: SD.text
        case .destructiveFill: .white
        case .destructiveText: SD.red
        }
    }

    private func background(_ kind: DialogContent.Action.Kind) -> Color {
        switch kind {
        case .primary: SD.tint
        case .secondary, .destructiveText: SD.sheetField
        case .destructiveFill: SD.red
        }
    }
}

#if os(iOS)
/// Holds the keyboard focus for a dialog with no field, and asks for no keyboard: what had the focus behind the sheet
/// — a terminal, with its on-screen keyboard and key row — lets it go, and has it back when the sheet has gone.
private struct DialogFocusHolder: UIViewRepresentable {
    func makeUIView(context: Context) -> Holder { Holder() }
    func updateUIView(_ view: Holder, context: Context) {}

    final class Holder: UIView {
        override var canBecomeFirstResponder: Bool { true }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard window != nil else { return }
            isAccessibilityElement = false
            // UIKit refuses the first responder until the move has finished.
            DispatchQueue.main.async { [weak self] in _ = self?.becomeFirstResponder() }
        }
    }
}
#endif

private extension View {
    /// Escape cancels on the Mac (the iPad's hardware keyboard reaches the sheet's own dismissal).
    @ViewBuilder func onExitCommandIfMac(_ perform: @escaping () -> Void) -> some View {
        #if os(macOS)
        onExitCommand(perform: perform)
        #else
        self
        #endif
    }
}

/// SDDialog in a sheet sized to it; on the iPhone a bottom sheet that stops at half height. One dialog is on screen at a
/// time: a dialog asked for while another's sheet is on screen, or still going, waits for that sheet's end and comes in a
/// sheet of its own. A sheet fitted to the first dialog kept its size when the next took its place while it was going:
/// the Add Key question, after the shorter password question, was cut at the top and the bottom (the M5 iPad,
/// 2026-10-24; DialogLayoutTests).
struct DialogSheet: ViewModifier {
    @Binding var item: DialogContent?
    /// The dialog in the sheet now, and whether a sheet is on screen or still going.
    @State private var shown: DialogContent?
    @State private var onScreen = false
    @State private var shownID: UUID?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    func body(content: Content) -> some View {
        content
            .sheet(item: $shown, onDismiss: ended) { dialog in
                SDDialog(content: dialog, dismiss: { if item?.id == dialog.id { item = nil } })
                    .presentationSizing(.fitted)
                    .presentationBackground(SD.sheetCard)
                    #if os(iOS)
                    .presentationDetents(phoneLayout ? [.medium, .large] : [.large])
                    #endif
            }
            .onChange(of: item?.id, initial: true) { asked() }
    }

    #if os(iOS)
    /// The iPhone's bottom sheet: a phone, or a window as narrow as one.
    private var phoneLayout: Bool { UIDevice.current.userInterfaceIdiom == .phone || sizeClass == .compact }
    #endif

    /// The dialog asked for changed: shown at once when no sheet is up, else after the one up has gone.
    private func asked() {
        guard let item else {
            shown = nil
            return
        }
        if !onScreen {
            present(item)
        } else if shownID != item.id {
            shown = nil // its end (ended) brings the one asked for
        }
    }

    private func present(_ dialog: DialogContent) {
        shown = dialog
        shownID = dialog.id
        onScreen = true
    }

    /// A sheet has gone: the dialog asked for meanwhile comes now; one swiped away is no longer asked for.
    private func ended() {
        let was = shownID
        onScreen = false
        shownID = nil
        guard let item else { return }
        if item.id != was {
            present(item)
        } else {
            self.item = nil
        }
    }
}

extension View {
    /// Shows `item`, when there is one, in SDDialog in a sheet of its own (DialogSheet).
    func dialogSheet(item: Binding<DialogContent?>) -> some View {
        modifier(DialogSheet(item: item))
    }
}

extension View {
    /// A dialog's field: a name as plainEntry() makes it; a password or a one-time code with no capitals or corrections,
    /// marked for AutoFill.
    @ViewBuilder func entry(_ content: DialogContent.Field.Content) -> some View {
        switch content {
        case .text:
            plainEntry()
        case .password:
            #if os(iOS)
            textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
            #else
            autocorrectionDisabled().textContentType(.password)
            #endif
        case .oneTimeCode:
            #if os(iOS)
            textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.oneTimeCode)
            #else
            autocorrectionDisabled().textContentType(.oneTimeCode)
            #endif
        }
    }
}
