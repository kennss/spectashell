//
//  @file        FileTextView.swift
//  @description The file manager's text viewer (Docs/design/03-FILES.md §2): a host's script, config file or log, its
//               name whole in the title, coloured in the terminal's own scheme and font, with line numbers, Find, a log
//               opened at its end and Follow, which shows what it grows by as tail -f does, and Edit and Save.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-11-01
//
//  The text is the platform's text view on TextKit 2 (UITextView, NSTextView), which TextKit 2 lays out only near the
//  screen, so an 8 MiB log opens without laying out all of it. Edit makes it take typing, with the platform's own undo;
//  a pause in typing colours the text again and renumbers its lines, off the main thread (`FileRecolor`). Save writes
//  the file back unless it changed on the host since it was read; then the user chooses to reload or save anyway
//  (03-FILES.md §2). Leaving with changes not saved asks first.
//
//  The gutter numbers the file's lines, not the wrapped ones: each number is drawn beside its line's first layout
//  fragment, found from the line starts the model worked out (FileTextBuild.lineStarts) — only for the fragments on
//  screen, so scrolling a large file costs what is shown. When the part shown starts inside the file (a large log's
//  end), the numbers count from that part's start, and the bar above says so.
//

import SDCoreBridge
import SwiftUI
import TerminalKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What the buttons above the text ask of the text view.
@MainActor
final class FileTextController {
    #if os(macOS)
    weak var textView: NSTextView?
    #else
    weak var textView: UITextView?
    #endif

    /// The text as it is in the view now.
    var text: String {
        #if os(macOS)
        textView?.string ?? ""
        #else
        textView?.text ?? ""
        #endif
    }

    func find() {
        #if os(macOS)
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        textView.performTextFinderAction(item)
        #else
        textView?.findInteraction?.presentFindNavigator(showingReplace: false)
        #endif
    }

    func scrollToEnd() {
        guard let textView else { return }
        #if os(macOS)
        textView.scrollToEndOfDocument(nil)
        #else
        let length = textView.textStorage.length
        guard length > 0 else { return }
        textView.scrollRangeToVisible(NSRange(location: length - 1, length: 1))
        #endif
    }

    func scrollToTop() {
        guard let textView else { return }
        #if os(macOS)
        textView.scrollToBeginningOfDocument(nil)
        #else
        textView.setContentOffset(CGPoint(x: 0, y: -textView.adjustedContentInset.top), animated: false)
        #endif
    }
}

struct FileTextView: View {
    @Bindable var model: FileTextModel
    /// Where the file is on the host, written from the home.
    let location: String
    /// Share (the iPad and iPhone) or Download (the Mac), and Quick Look, as the file's menu has them.
    var share: (() -> Void)?
    var quickLook: (() -> Void)?
    let done: () -> Void
    @Environment(TerminalSettingsStore.self) private var settings
    @Environment(\.colorScheme) private var colorScheme
    @State private var controller = FileTextController()
    @State private var dialog: DialogContent?

    /// The viewer's text size, its own (the iPhone's terminal is set small, to hold its columns), kept on the device;
    /// pinched, or ⌘+ and ⌘−.
    @AppStorage("files.viewerTextSize", store: AppDefaults.store) private var textSize = FileTextView.defaultTextSize

    #if os(macOS)
    static let defaultTextSize = 13.0
    #else
    static let defaultTextSize = UIDevice.current.userInterfaceIdiom == .phone ? 15.0 : 16.0
    #endif
    static let textSizes = 9.0...36.0

    private var style: FileTextStyle {
        FileTextStyle(theme: settings.themePair.theme(dark: colorScheme == .dark), font: settings.typeface.font,
                      size: textSize)
    }

    private func zoom(_ size: Double) {
        textSize = min(max(size.rounded(), Self.textSizes.lowerBound), Self.textSizes.upperBound)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let note {
                    Text(note).font(.system(size: 12)).foregroundStyle(SD.sub)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .background(SD.status)
                }
                ZStack {
                    Color(cgColor: FileTextStyle.colour(style.background))
                    if let problem = model.problem {
                        Text(problem).font(.system(size: 14)).foregroundStyle(SD.red).padding(30)
                    } else {
                        FileTextBody(model: model, controller: controller, style: style, zoom: zoom)
                        if model.loading { ProgressView() }
                    }
                }
            }
            .navigationTitle(model.item.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbar }
        }
        .dialogSheet(item: $dialog)
        #if os(iOS)
        .interactiveDismissDisabled(model.dirty)
        #endif
        .onAppear { model.style = style }
        .onChange(of: style) { model.style = style }
        .task { await model.follow() }
        .onChange(of: model.generation) {
            // A log opens at its end; anything else at its start.
            if model.syntax.readsFromTheEnd || model.following { controller.scrollToEnd() }
        }
        .onChange(of: model.appendGeneration) { if model.following { controller.scrollToEnd() } }
        #if os(macOS)
        .frame(minWidth: 760, idealWidth: 960, minHeight: 520, idealHeight: 720)
        #endif
    }

    /// What the part shown leaves out, said above the text.
    private var note: String? {
        let size = FilesView.size(model.size)
        switch (model.cutStart, model.cutEnd) {
        case (true, _): return "Showing the last \(FilesView.size(FileTextModel.readLimit)) of \(size); line numbers count from there."
        case (false, true): return "Showing the first \(FilesView.size(FileTextModel.readLimit)) of \(size)."
        default: return nil
        }
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Done", action: leave).keyboardShortcut(.cancelAction)
        }
        ToolbarItemGroup(placement: .primaryAction) {
            if model.editing {
                Button { save() } label: {
                    if model.saving { ProgressView().controlSize(.small) } else { Label("Save", systemImage: "square.and.arrow.down") }
                }
                .disabled(!model.dirty || model.saving)
                .keyboardShortcut("s", modifiers: .command)
                .accessibilityIdentifier("viewer.save")
            } else if model.editable {
                Button { model.editing = true } label: { Label("Edit", systemImage: "pencil") }
                    .help("Change the file and save it back to the host")
                    .accessibilityIdentifier("viewer.edit")
            }
            if !model.editing {
                Toggle(isOn: $model.following) {
                    Label("Follow", systemImage: "arrow.down.to.line")
                }
                .help("Show what the file grows by, as tail -f does")
                .accessibilityIdentifier("viewer.follow")
            }
            Button { controller.find() } label: { Label("Find", systemImage: "magnifyingglass") }
                .keyboardShortcut("f", modifiers: .command)
            Menu {
                Section {
                    Button("Bigger", systemImage: "textformat.size.larger") { zoom(textSize + 1) }
                        .keyboardShortcut("+", modifiers: .command)
                    Button("Smaller", systemImage: "textformat.size.smaller") { zoom(textSize - 1) }
                        .keyboardShortcut("-", modifiers: .command)
                    Button("Actual Size") { zoom(Self.defaultTextSize) }
                        .keyboardShortcut("0", modifiers: .command)
                }
                Button("Go to Top", systemImage: "arrow.up.to.line") { controller.scrollToTop() }
                Button("Go to End", systemImage: "arrow.down.to.line") { controller.scrollToEnd() }
                if model.editing {
                    Button("Revert to Saved", systemImage: "arrow.uturn.backward") { model.reload() }
                        .disabled(!model.dirty)
                }
                if let share {
                    #if os(macOS)
                    Button("Download to Downloads", systemImage: "arrow.down.circle", action: share)
                    #else
                    Button("Share…", systemImage: "square.and.arrow.up", action: share)
                    #endif
                }
                if let quickLook { Button("Quick Look", systemImage: "eye", action: quickLook) }
                if !model.editable && !model.cutStart && !model.cutEnd && model.problem == nil && !model.loading {
                    Text("Not editable: its bytes are not plain UTF-8 text")
                }
                Text(verbatim: "\(location) · \(FilesView.size(model.size))")
            } label: {
                Label("More", systemImage: "ellipsis.circle")
            }
        }
    }

    /// Saves the text; `then` runs once it is saved (Done after Save).
    private func save(force: Bool = false, then: (() -> Void)? = nil) {
        model.save(controller.text, force: force) { result in
            switch result {
            case .saved:
                then?()
            case .changed:
                dialog = DialogContent(
                    icon: .glyph("!", .neutral),
                    title: "\u{201C}\(model.item.name)\u{201D} changed on the host",
                    kicker: location,
                    paragraphs: ["It was changed since you opened it. Save yours over it, or reload it and lose your changes."],
                    actions: [
                        DialogContent.Action(title: "Cancel", kind: .secondary, run: { _ in }),
                        DialogContent.Action(title: "Reload", kind: .destructiveText, run: { _ in model.reload() }),
                        DialogContent.Action(title: "Save Anyway", kind: .primary, run: { _ in save(force: true, then: then) }),
                    ])
            case .failed(let reason):
                dialog = DialogContent(
                    icon: .glyph("!", .error),
                    title: "\u{201C}\(model.item.name)\u{201D} could not be saved",
                    paragraphs: [reason],
                    actions: [DialogContent.Action(title: "OK", kind: .primary, run: { _ in })])
            }
        }
    }

    /// Done: with changes not saved, asks first.
    private func leave() {
        guard model.dirty else { return done() }
        dialog = DialogContent(
            icon: .glyph("?", .neutral),
            title: "Save the changes to \u{201C}\(model.item.name)\u{201D}?",
            paragraphs: ["They are lost if you don't save them."],
            actions: [
                DialogContent.Action(title: "Don't Save", kind: .destructiveText, run: { _ in done() }),
                DialogContent.Action(title: "Cancel", kind: .secondary, run: { _ in }),
                DialogContent.Action(title: "Save", kind: .primary, run: { _ in save(then: done) }),
            ])
    }
}

// MARK: - Showing it

/// Shows the text viewer over a view, as the platform shows a document: over the whole screen on the iPhone (compact
/// width), as a page sheet on the iPad, as a sheet on the Mac. The SFTP page's files and the paths a pane printed open
/// in it alike (FilesView, PaneContent).
struct FileTextPresenter<Viewer: View>: ViewModifier {
    @Binding var viewing: FileTextModel?
    let viewer: (FileTextModel) -> Viewer
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .fullScreenCover(item: Binding(get: { sizeClass == .compact ? viewing : nil }, set: { viewing = $0 })) {
                viewer($0)
            }
            .sheet(item: Binding(get: { sizeClass == .compact ? nil : viewing }, set: { viewing = $0 })) {
                viewer($0).presentationSizing(.page)
            }
        #else
        content.sheet(item: $viewing) { viewer($0) }
        #endif
    }
}

extension View {
    /// The text viewer over this view while `viewing` is set (FileTextPresenter).
    func fileTextViewer<Viewer: View>(_ viewing: Binding<FileTextModel?>,
                                      viewer: @escaping (FileTextModel) -> Viewer) -> some View {
        modifier(FileTextPresenter(viewing: viewing, viewer: viewer))
    }
}

// MARK: - The text and its gutter

extension Array where Element == Int {
    /// The first index whose element satisfies `belongs`, the elements being ordered so that it holds from there on.
    func partitioningIndex(where belongs: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if belongs(self[mid]) { high = mid } else { low = mid + 1 }
        }
        return low
    }
}

/// The gutter's numbers for the layout fragments on screen: each line's number beside its first fragment, on that
/// fragment's first baseline. The gutter is as wide as the largest number needs (the iPhone's narrow screen gave a fixed
/// 52 points a wide empty margin), and its numbers sit on the text's baselines rather than in the middle of their line's
/// box, where a smaller font looked lower or higher than its line (the iPhone, 2026-10-24).
@MainActor
enum FileGutter {
    /// Space left of the numbers and between them and the text.
    static let leading: CGFloat = 6
    static let trailing: CGFloat = 10

    /// The gutter's width for `lines` lines in `font`: at least two digits' room.
    static func width(lines: Int, font: CTFont) -> CGFloat {
        let digits = max(String(max(lines, 1)).count, 2)
        return ceil(digitWidth(font) * CGFloat(digits)) + leading + trailing
    }

    private static func digitWidth(_ font: CTFont) -> CGFloat {
        var glyph = CGGlyph()
        var zero: UniChar = 48
        CTFontGetGlyphsForCharacters(font, &zero, &glyph, 1)
        var advance = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &advance, 1)
        return advance.width
    }

    /// The numbers' font: the text's size less one, its digits all one width.
    static func numberSize(_ style: FileTextStyle) -> CGFloat { max(CGFloat(style.size) - 1, 9) }

    /// The number and first baseline (in the text container's coordinates) of each line starting in `visible`.
    static func numbers(_ layout: NSTextLayoutManager, lineStarts: [Int], visibleTop: CGFloat,
                        visibleBottom: CGFloat) -> [(number: Int, baseline: CGFloat)] {
        guard let content = layout.textContentManager, !lineStarts.isEmpty else { return [] }
        let documentStart = content.documentRange.location
        var out: [(Int, CGFloat)] = []
        guard let first = layout.textLayoutFragment(for: CGPoint(x: 0, y: max(visibleTop, 0))) else { return [] }
        layout.enumerateTextLayoutFragments(from: first.rangeInElement.location, options: [.ensuresLayout]) { fragment in
            let frame = fragment.layoutFragmentFrame
            if frame.minY > visibleBottom { return false }
            let offset = content.offset(from: documentStart, to: fragment.rangeInElement.location)
            // The line this fragment starts, when it starts one (a fragment is a paragraph in TextKit 2).
            if let index = lineIndex(of: offset, in: lineStarts), lineStarts[index] == offset {
                let baseline: CGFloat
                if let line = fragment.textLineFragments.first {
                    baseline = frame.minY + line.typographicBounds.minY + line.glyphOrigin.y
                } else {
                    baseline = frame.maxY
                }
                out.append((index + 1, baseline))
            }
            return true
        }
        return out
    }

    /// `starts` after an edit: the text now in `range` replaced what was there, `delta` the change in length. A line starts
    /// after each newline, so a start at or before the edit stays, the starts the replaced text made go, those its new
    /// text makes come, and those after it move by `delta` — on every keystroke, without counting the whole text again
    /// (until a recount the numbers after the caret matched no line, and blinked off and on as each key was typed: the
    /// iPad, 2026-10-24).
    static func edited(_ starts: [Int], range: NSRange, delta: Int, in text: NSString) -> [Int] {
        // A line starts at s when there is a character there and s is 0 or follows a newline. Before the edit nothing
        // changed; from its start to the end of its new text, each place is looked at again (the place after a last
        // newline becomes a start once text follows it); after it, the old starts move by delta.
        let location = range.location, end = location + range.length, oldEnd = end - delta
        let length = text.length
        var out = Array(starts[..<starts.partitioningIndex(where: { $0 >= location })])
        out.reserveCapacity(starts.count + 8)
        for place in location...end where place < length && (place == 0 || text.character(at: place - 1) == 10) {
            out.append(place)
        }
        out.append(contentsOf: starts[starts.partitioningIndex(where: { $0 > oldEnd })...].map { $0 + delta })
        return out
    }

    /// The index of the line holding `offset`.
    static func lineIndex(of offset: Int, in starts: [Int]) -> Int? {
        var low = 0, high = starts.count - 1
        guard high >= 0, offset >= starts[0] else { return nil }
        while low < high {
            let mid = (low + high + 1) / 2
            if starts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }
}

/// Colours the text again after the user changed it: a pause in typing, then the spans and line starts worked out off
/// the main thread, and the colours set on the text — only if it was not changed meanwhile.
@MainActor
final class FileRecolor {
    private var task: Task<Void, Never>?
    private var edits = 0

    func edited(_ storage: NSTextStorage, syntax: FileSyntax, style: FileTextStyle, after pause: Duration = .milliseconds(300),
                done: @escaping ([Int]) -> Void) {
        edits += 1
        let mark = edits
        task?.cancel()
        task = Task { @MainActor [weak self, weak storage] in
            if pause > .zero { try? await Task.sleep(for: pause) }
            guard let self, let storage, !Task.isCancelled, mark == self.edits else { return }
            let string = storage.string
            let (spans, starts) = await Task.detached(priority: .userInitiated) {
                let units = Array(string.utf16)
                return (FileHighlighter.spans(units, syntax: syntax), FileTextBuilder.lineStarts(units))
            }.value
            guard mark == self.edits, storage.string == string else { return }
            Self.colour(storage, spans: spans, style: style)
            done(starts)
        }
    }

    private static func colour(_ storage: NSTextStorage, spans: [FileSpan], style: FileTextStyle) {
        #if os(macOS)
        func colour(_ rgb: UInt32) -> NSColor { NSColor(cgColor: FileTextStyle.colour(rgb)) ?? .textColor }
        #else
        func colour(_ rgb: UInt32) -> UIColor { UIColor(cgColor: FileTextStyle.colour(rgb)) }
        #endif
        storage.beginEditing()
        storage.addAttribute(.foregroundColor, value: colour(style.foreground),
                             range: NSRange(location: 0, length: storage.length))
        for span in spans where span.location + span.length <= storage.length {
            storage.addAttribute(.foregroundColor, value: colour(style.colour(span.token)),
                                 range: NSRange(location: span.location, length: span.length))
        }
        storage.endEditing()
    }

    /// The text shown, in `new` rather than `old`, in place: the font set across it (it has one), and the colours made
    /// again at once when the scheme or appearance changed. Nothing is read or built again, so text typed and not saved
    /// stays.
    func restyle(_ storage: NSTextStorage, from old: FileTextStyle, to new: FileTextStyle, syntax: FileSyntax,
                 done: @escaping ([Int]) -> Void) {
        if old.font != new.font || old.size != new.size {
            storage.beginEditing()
            storage.addAttribute(.font, value: Self.typing(new)[.font] as Any,
                                 range: NSRange(location: 0, length: storage.length))
            storage.endEditing()
        }
        if old.theme != new.theme {
            edited(storage, syntax: syntax, style: new, after: .zero, done: done)
        }
    }

    /// What typed text starts as: the terminal's font and the theme's foreground.
    static func typing(_ style: FileTextStyle) -> [NSAttributedString.Key: Any] {
        let font = TerminalFonts.previewFont(style.font, size: CGFloat(style.size))
        #if os(macOS)
        return [.font: font as NSFont, .foregroundColor: NSColor(cgColor: FileTextStyle.colour(style.foreground)) ?? .textColor]
        #else
        return [.font: font as UIFont, .foregroundColor: UIColor(cgColor: FileTextStyle.colour(style.foreground))]
        #endif
    }
}

#if os(iOS)
private struct FileTextBody: UIViewRepresentable {
    let model: FileTextModel
    let controller: FileTextController
    let style: FileTextStyle
    /// A pinch asks for this text size.
    let zoom: (Double) -> Void

    func makeUIView(context: Context) -> FileTextContainer {
        let view = FileTextContainer()
        controller.textView = view.text
        let coordinator = context.coordinator
        view.onLines = { [weak coordinator] starts in coordinator?.model?.edited(lineStarts: starts) }
        view.onPinch = { [weak coordinator] state, scale in coordinator?.pinched(state, scale: scale) }
        view.onEdit = { [weak view] in
            guard let view else { return }
            coordinator.edited(view.text.textStorage) { starts in
                view.gutter.lineStarts = starts
                view.gutter.setNeedsDisplay()
            }
        }
        return view
    }

    func updateUIView(_ view: FileTextContainer, context: Context) {
        let coordinator = context.coordinator
        coordinator.model = model
        coordinator.style = style
        coordinator.zoom = zoom
        if view.text.isEditable != model.editing {
            view.text.isEditable = model.editing
            if model.editing {
                view.text.typingAttributes = FileRecolor.typing(style)
                view.text.becomeFirstResponder()
            }
        }
        view.gutter.lineStarts = model.lines
        view.gutter.style = style
        view.setGutterWidth(FileGutter.width(lines: model.lines.count,
                                             font: UIFont.monospacedDigitSystemFont(ofSize: FileGutter.numberSize(style),
                                                                                    weight: .regular) as CTFont))
        view.text.backgroundColor = UIColor(cgColor: FileTextStyle.colour(style.background))
        if coordinator.generation != model.generation, let content = model.content {
            coordinator.generation = model.generation
            coordinator.appendGeneration = model.appendGeneration
            view.text.textStorage.setAttributedString(content.text)
            coordinator.applied = model.style
        } else if coordinator.appendGeneration != model.appendGeneration, let chunk = model.appended {
            coordinator.appendGeneration = model.appendGeneration
            view.text.textStorage.append(chunk.text)
        }
        if let applied = coordinator.applied, applied != style {
            coordinator.recolor.restyle(view.text.textStorage, from: applied, to: style, syntax: model.syntax) { _ in
                view.gutter.setNeedsDisplay()
            }
            if model.editing { view.text.typingAttributes = FileRecolor.typing(style) }
            coordinator.applied = style
        }
        view.gutter.setNeedsDisplay()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        var generation = -1
        var appendGeneration = -1
        weak var model: FileTextModel?
        var style: FileTextStyle?
        /// The style the text shown is in.
        var applied: FileTextStyle?
        var zoom: ((Double) -> Void)?
        let recolor = FileRecolor()
        private var pinchStart = 0.0

        /// A pinch: the text size it began at, scaled, a whole point at a time.
        func pinched(_ state: UIGestureRecognizer.State, scale: CGFloat) {
            guard let style else { return }
            if state == .began { pinchStart = style.size }
            guard state == .began || state == .changed, pinchStart > 0 else { return }
            let size = (pinchStart * Double(scale)).rounded()
            if size != style.size { zoom?(size) }
        }

        /// The user typed: the file has changes to save, coloured and numbered again after a pause.
        func edited(_ storage: NSTextStorage, renumbered: @escaping ([Int]) -> Void) {
            guard let model, let style else { return }
            model.dirty = true
            recolor.edited(storage, syntax: model.syntax, style: style) { starts in
                model.edited(lineStarts: starts)
                renumbered(starts)
            }
        }
    }
}

/// The text view with its gutter beside it; the gutter is redrawn as the text scrolls, and its line starts follow each
/// edit as it is made (the text storage's own notice, which IME composition reaches too).
final class FileTextContainer: UIView, UITextViewDelegate, @preconcurrency NSTextStorageDelegate {
    let text = UITextView(usingTextLayoutManager: true)
    let gutter = FileGutterView()
    /// The gutter's width, as its largest number needs (FileGutter.width): the text starts after it.
    private(set) var gutterWidth: CGFloat = 40
    private lazy var gutterConstraint = gutter.widthAnchor.constraint(equalToConstant: gutterWidth)

    func setGutterWidth(_ width: CGFloat) {
        guard width != gutterWidth else { return }
        gutterWidth = width
        gutterConstraint.constant = width
        text.textContainerInset.left = width
        gutter.setNeedsDisplay()
    }

    /// The user changed the text; the line starts an edit left, for the model; a pinch and its scale.
    var onEdit: (() -> Void)?
    var onLines: (([Int]) -> Void)?
    var onPinch: ((UIGestureRecognizer.State, CGFloat) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        text.isEditable = false
        text.isSelectable = true
        text.isFindInteractionEnabled = true
        text.alwaysBounceVertical = true
        // A script is typed as it is: no smart quotes or dashes, corrections or capitals.
        text.smartQuotesType = .no
        text.smartDashesType = .no
        text.smartInsertDeleteType = .no
        text.autocorrectionType = .no
        text.autocapitalizationType = .none
        text.spellCheckingType = .no
        text.textContainerInset = UIEdgeInsets(top: 10, left: gutterWidth, bottom: 24, right: 10)
        text.delegate = self
        text.textStorage.delegate = self
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        text.addGestureRecognizer(pinch)
        text.translatesAutoresizingMaskIntoConstraints = false
        gutter.translatesAutoresizingMaskIntoConstraints = false
        gutter.isUserInteractionEnabled = false
        gutter.backgroundColor = .clear
        gutter.text = text
        addSubview(text)
        addSubview(gutter)
        NSLayoutConstraint.activate([
            text.leadingAnchor.constraint(equalTo: leadingAnchor), text.trailingAnchor.constraint(equalTo: trailingAnchor),
            text.topAnchor.constraint(equalTo: topAnchor), text.bottomAnchor.constraint(equalTo: bottomAnchor),
            gutter.leadingAnchor.constraint(equalTo: leadingAnchor), gutterConstraint,
            gutter.topAnchor.constraint(equalTo: topAnchor), gutter.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    func scrollViewDidScroll(_ scrollView: UIScrollView) { gutter.setNeedsDisplay() }

    @objc private func pinched(_ pinch: UIPinchGestureRecognizer) {
        onPinch?(pinch.state, pinch.scale)
    }

    func textViewDidChange(_ textView: UITextView) {
        onEdit?()
        gutter.setNeedsDisplay()
    }

    func textStorage(_ storage: NSTextStorage, didProcessEditing actions: NSTextStorage.EditActions, range: NSRange,
                     changeInLength delta: Int) {
        guard actions.contains(.editedCharacters), text.isEditable else { return }
        gutter.lineStarts = FileGutter.edited(gutter.lineStarts, range: range, delta: delta, in: storage.mutableString)
        onLines?(gutter.lineStarts)
        gutter.setNeedsDisplay()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        gutter.setNeedsDisplay()
    }
}

/// The line numbers, drawn for the lines on screen.
final class FileGutterView: UIView {
    weak var text: UITextView?
    var lineStarts: [Int] = []
    var style: FileTextStyle?

    override func draw(_ rect: CGRect) {
        guard let text, let layout = text.textLayoutManager, let style else { return }
        let top = text.contentOffset.y - text.textContainerInset.top
        let numbers = FileGutter.numbers(layout, lineStarts: lineStarts, visibleTop: top,
                                         visibleBottom: top + bounds.height)
        let font = UIFont.monospacedDigitSystemFont(ofSize: FileGutter.numberSize(style), weight: .regular)
        let colour = UIColor(cgColor: FileTextStyle.colour(style.colour(.comment)))
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colour]
        for (number, baseline) in numbers {
            let label = "\(number)" as NSString
            let size = label.size(withAttributes: attributes)
            // draw(at:) takes the line's top: the baseline is the font's ascender below it.
            label.draw(at: CGPoint(x: bounds.width - FileGutter.trailing - size.width, y: baseline - top - font.ascender),
                       withAttributes: attributes)
        }
    }
}
#else
private struct FileTextBody: NSViewRepresentable {
    let model: FileTextModel
    let controller: FileTextController
    let style: FileTextStyle
    /// A trackpad pinch asks for this text size.
    let zoom: (Double) -> Void

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = true
        let text = NSTextView(usingTextLayoutManager: true)
        text.isEditable = false
        text.isSelectable = true
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.isVerticallyResizable = true
        text.autoresizingMask = [.width]
        text.textContainerInset = NSSize(width: 6, height: 10)
        text.textContainer?.widthTracksTextView = true
        scroll.documentView = text
        let ruler = FileRulerView(scrollView: scroll, text: text)
        scroll.verticalRulerView = ruler
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true
        text.allowsUndo = true
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.delegate = context.coordinator
        text.textStorage?.delegate = context.coordinator
        text.addGestureRecognizer(NSMagnificationGestureRecognizer(target: context.coordinator,
                                                                   action: #selector(Coordinator.magnified(_:))))
        context.coordinator.ruler = ruler
        controller.textView = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let text = scroll.documentView as? NSTextView, let ruler = scroll.verticalRulerView as? FileRulerView
        else { return }
        let coordinator = context.coordinator
        coordinator.model = model
        coordinator.style = style
        coordinator.zoom = zoom
        if text.isEditable != model.editing {
            text.isEditable = model.editing
            if model.editing {
                text.typingAttributes = FileRecolor.typing(style)
                text.window?.makeFirstResponder(text)
            }
        }
        let background = NSColor(cgColor: FileTextStyle.colour(style.background)) ?? .textBackgroundColor
        text.backgroundColor = background
        scroll.backgroundColor = background
        ruler.lineStarts = model.lines
        ruler.style = style
        let rule = FileGutter.width(lines: model.lines.count,
                                    font: NSFont.monospacedDigitSystemFont(ofSize: FileGutter.numberSize(style), weight: .regular) as CTFont)
        if ruler.ruleThickness != rule { ruler.ruleThickness = rule }
        if coordinator.generation != model.generation, let content = model.content {
            coordinator.generation = model.generation
            coordinator.appendGeneration = model.appendGeneration
            text.textStorage?.setAttributedString(content.text)
            coordinator.applied = model.style
        } else if coordinator.appendGeneration != model.appendGeneration, let chunk = model.appended {
            coordinator.appendGeneration = model.appendGeneration
            text.textStorage?.append(chunk.text)
        }
        if let applied = coordinator.applied, applied != style, let storage = text.textStorage {
            coordinator.recolor.restyle(storage, from: applied, to: style, syntax: model.syntax) { _ in
                ruler.needsDisplay = true
            }
            if model.editing { text.typingAttributes = FileRecolor.typing(style) }
            coordinator.applied = style
        }
        ruler.needsDisplay = true
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, @preconcurrency NSTextStorageDelegate {
        var generation = -1
        var appendGeneration = -1
        weak var model: FileTextModel?
        var style: FileTextStyle?
        weak var ruler: FileRulerView?
        /// The style the text shown is in.
        var applied: FileTextStyle?
        var zoom: ((Double) -> Void)?
        let recolor = FileRecolor()
        private var pinchStart = 0.0

        /// A trackpad pinch: the text size it began at, scaled, a whole point at a time.
        @objc func magnified(_ gesture: NSMagnificationGestureRecognizer) {
            guard let style else { return }
            if gesture.state == .began { pinchStart = style.size }
            guard gesture.state == .began || gesture.state == .changed, pinchStart > 0 else { return }
            let size = (pinchStart * (1 + gesture.magnification)).rounded()
            if size != style.size { zoom?(size) }
        }

        /// The line starts follow each edit as it is made (FileGutter.edited), so the numbers never blink.
        func textStorage(_ storage: NSTextStorage, didProcessEditing actions: NSTextStorageEditActions, range: NSRange,
                         changeInLength delta: Int) {
            guard actions.contains(.editedCharacters), model?.editing == true, let ruler else { return }
            ruler.lineStarts = FileGutter.edited(ruler.lineStarts, range: range, delta: delta, in: storage.mutableString)
            model?.edited(lineStarts: ruler.lineStarts)
            ruler.needsDisplay = true
        }

        /// The user typed: the file has changes to save, coloured and numbered again after a pause.
        func textDidChange(_ notification: Notification) {
            guard let model, let style, let text = notification.object as? NSTextView, let storage = text.textStorage
            else { return }
            model.dirty = true
            ruler?.needsDisplay = true
            recolor.edited(storage, syntax: model.syntax, style: style) { [weak self] starts in
                model.edited(lineStarts: starts)
                self?.ruler?.lineStarts = starts
                self?.ruler?.needsDisplay = true
            }
        }
    }
}

/// The line numbers in the scroll view's vertical ruler, redrawn as it scrolls.
final class FileRulerView: NSRulerView {
    weak var text: NSTextView?
    var lineStarts: [Int] = []
    var style: FileTextStyle?

    init(scrollView: NSScrollView, text: NSTextView) {
        self.text = text
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        ruleThickness = 40
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled),
                                               name: NSView.boundsDidChangeNotification, object: scrollView.contentView)
        scrollView.contentView.postsBoundsChangedNotifications = true
    }

    required init(coder: NSCoder) { fatalError("not used") }

    /// Top down, as the text is, so a number's line top is its baseline less the ascender.
    override var isFlipped: Bool { true }

    @objc private func scrolled() { needsDisplay = true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let text, let layout = text.textLayoutManager, let style, let scroll = scrollView else { return }
        let background = NSColor(cgColor: FileTextStyle.colour(style.background)) ?? .textBackgroundColor
        background.setFill()
        rect.fill()
        let origin = text.textContainerOrigin
        let visible = scroll.contentView.bounds
        let numbers = FileGutter.numbers(layout, lineStarts: lineStarts, visibleTop: visible.minY - origin.y,
                                         visibleBottom: visible.maxY - origin.y)
        let font = NSFont.monospacedDigitSystemFont(ofSize: FileGutter.numberSize(style), weight: .regular)
        let colour = NSColor(cgColor: FileTextStyle.colour(style.colour(.comment))) ?? .secondaryLabelColor
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colour]
        for (number, baseline) in numbers {
            let label = "\(number)" as NSString
            let size = label.size(withAttributes: attributes)
            // The ruler is flipped, as the text is: draw(at:) takes the line's top, the ascender above the baseline.
            let point = convert(NSPoint(x: 0, y: baseline + origin.y), from: text)
            label.draw(at: NSPoint(x: ruleThickness - FileGutter.trailing - size.width, y: point.y - font.ascender),
                       withAttributes: attributes)
        }
    }
}
#endif
