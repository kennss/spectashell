//
//  @file        HelpMarkdown.swift
//  @description A Help document drawn (Docs/design/04-APP.md §7): HelpBook's Markdown blocks — headings, paragraphs,
//               lists, quotes, code, tables, rules and pictures — in sdTerm's colours, its text drawn by the platform's
//               text view so it can be selected and its links look and act as links do on the device.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client: DeskRender/Widgets/MarkdownWidget.swift (the blocks, the table, the pictures) and
//  MarkdownText.swift (the platform text views), 2026-10-27 — in the design's tokens instead of the desktop's Motif
//  palette, with the system font, and without the parts only SiliconDesk's widget needs (its app events, its editor's
//  linked scrolling, its host files' thumbnails). A link is handed to the environment's openURL, which the Help page
//  sets; a picture is a file of the help folder (`base`).
//
//  Why a platform view: SwiftUI's Text with text selection on keeps the I-beam over its links and gives no way to tell
//  where a link is in it. The platform's text view knows which character is under the pointer and reports a click on a
//  link. On the Mac it sets the pointer itself, on each move: the pointing hand over a link, the I-beam over the rest
//  of the text, the arrow where another view covers it — cursor rects did not take effect inside SwiftUI windows in
//  SiliconDesk.
//
//  Its first baseline is given to SwiftUI (the font's), so a list's marker sits on the item's first line; and with no
//  width offered (a cell of a table that scrolls sideways) it takes its text's own width, unwrapped.
//

import HelpBook
import SwiftUI
#if os(macOS)
import AppKit
typealias PlatformFont = NSFont
typealias PlatformColor = NSColor
#else
import UIKit
typealias PlatformFont = UIFont
typealias PlatformColor = UIColor
#endif

/// Sizes and colours of a Help document.
enum HelpMarkdownStyle {
    static let body: CGFloat = 13.5

    /// Heading sizes, level 1 to 6.
    static func heading(_ level: Int) -> CGFloat {
        switch level {
        case 1: 24
        case 2: 18
        case 3: 15
        default: 13.5
        }
    }

    static func mono(_ size: CGFloat = 12.5) -> Font { .system(size: size, design: .monospaced) }

    /// The runs as platform attributed text, at a size and weight.
    @MainActor static func platformText(_ runs: [MarkdownRun], size: CGFloat, bold: Bool,
                                        colour: Color = SD.text) -> NSAttributedString {
        let text = NSMutableAttributedString()
        let ink = PlatformColor(colour)
        for run in runs {
            var attributes: [NSAttributedString.Key: Any] = [.foregroundColor: ink]
            if run.code {
                attributes[.font] = PlatformFont.monospacedSystemFont(ofSize: size - 1, weight: .regular)
                attributes[.backgroundColor] = PlatformColor(SD.field)
            } else {
                attributes[.font] = font(size, bold: bold || run.strong, italic: run.emphasis)
            }
            if run.strikethrough { attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
            if let link = run.link, let url = URL(string: link) ?? URL(string: link.addingPercentEncoding(
                withAllowedCharacters: .urlFragmentAllowed) ?? "") {
                attributes[.link] = url
            }
            text.append(NSAttributedString(string: run.text, attributes: attributes))
        }
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 2
        text.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0, length: text.length))
        return text
    }

    /// Links' look in the platform text view: the tint, not underlined.
    @MainActor static var linkAttributes: [NSAttributedString.Key: Any] {
        [.foregroundColor: PlatformColor(SD.tint)]
    }

    private static func font(_ size: CGFloat, bold: Bool, italic: Bool) -> PlatformFont {
        let base = PlatformFont.systemFont(ofSize: size, weight: bold ? .semibold : .regular)
        guard italic else { return base }
        #if os(macOS)
        return NSFont(descriptor: base.fontDescriptor.withSymbolicTraits(.italic), size: size) ?? base
        #else
        return base.fontDescriptor.withSymbolicTraits(.traitItalic).map { UIFont(descriptor: $0, size: size) } ?? base
        #endif
    }
}

/// One block, and the blocks inside it.
struct HelpBlockView: View {
    let block: MarkdownBlock
    let depth: Int
    /// The help folder, for pictures.
    let base: URL?

    var body: some View {
        switch block {
        case .paragraph(let runs):
            HelpText(text: HelpMarkdownStyle.platformText(runs, size: HelpMarkdownStyle.body, bold: false))
                .fixedSize(horizontal: false, vertical: true)
        case .heading(let level, let runs, _):
            VStack(alignment: .leading, spacing: 6) {
                HelpText(text: HelpMarkdownStyle.platformText(runs, size: HelpMarkdownStyle.heading(level), bold: true))
                    .fixedSize(horizontal: false, vertical: true)
                if level == 1 { Rectangle().fill(SD.sep).frame(height: 1) }
            }
            .padding(.top, level <= 2 ? 10 : 4)
        case .images(let images):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(images.enumerated()), id: \.offset) { _, image in
                    HelpPicture(image: image, base: base)
                }
            }
        case .quote(let blocks):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(SD.cardBd).frame(width: 3)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(blocks.enumerated()), id: \.offset) { _, inner in
                        HelpBlockView(block: inner, depth: depth, base: base)
                    }
                }
                .opacity(0.75)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .list(let ordered, let start, let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { n, item in
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        marker(ordered: ordered, number: start + n, item: item)
                            .frame(minWidth: 16, alignment: .trailing)
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(item.blocks.enumerated()), id: \.offset) { _, inner in
                                HelpBlockView(block: inner, depth: depth + 1, base: base)
                            }
                        }
                    }
                }
            }
        case .code(_, let text):
            ScrollView(.horizontal) {
                Text(verbatim: text)
                    .font(HelpMarkdownStyle.mono())
                    .foregroundStyle(SD.text)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(10)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.field))
        case .rule:
            Rectangle().fill(SD.sep).frame(height: 1).padding(.vertical, 4)
        case .table(let alignments, let head, let rows):
            ScrollView(.horizontal) {
                HelpTable(alignments: alignments, head: head, rows: rows).padding(1)
            }
        case .html(let source):
            Text(verbatim: source)
                .font(HelpMarkdownStyle.mono())
                .foregroundStyle(SD.sub)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func marker(ordered: Bool, number: Int, item: MarkdownItem) -> some View {
        if let checked = item.checked {
            Image(systemName: checked ? "checkmark.square" : "square")
                .font(.system(size: HelpMarkdownStyle.body))
                .foregroundStyle(SD.sub)
                .accessibilityLabel(checked ? "Done" : "Not done")
        } else {
            Text(verbatim: ordered ? "\(number)." : ["•", "◦", "▪"][depth % 3])
                .font(.system(size: HelpMarkdownStyle.body))
                .foregroundStyle(SD.faint)
        }
    }
}

private struct HelpTable: View {
    let alignments: [MarkdownAlignment]
    let head: [[MarkdownRun]]
    let rows: [[[MarkdownRun]]]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
            GridRow {
                ForEach(Array(head.enumerated()), id: \.offset) { column, cell in
                    self.cell(cell, column: column, bold: true).background(SD.field)
                }
            }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(0..<max(head.count, row.count), id: \.self) { column in
                        cell(column < row.count ? row[column] : [], column: column, bold: false)
                    }
                }
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(SD.cardBd, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func cell(_ runs: [MarkdownRun], column: Int, bold: Bool) -> some View {
        let alignment: Alignment = switch column < alignments.count ? alignments[column] : .leading {
        case .leading: .leading
        case .center: .center
        case .trailing: .trailing
        }
        return HelpText(text: HelpMarkdownStyle.platformText(runs, size: HelpMarkdownStyle.body - 0.5, bold: bold))
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: alignment)
            .overlay(Rectangle().strokeBorder(SD.cardBd.opacity(0.6), lineWidth: 0.5))
            .gridColumnAlignment(alignment.horizontal)
    }
}

/// A picture of the help folder, at most its own size and as wide as the text.
private struct HelpPicture: View {
    let image: MarkdownImage
    let base: URL?
    @Environment(\.displayScale) private var scale

    var body: some View {
        if let base, let picture = Self.load(base.appendingPathComponent(image.source)) {
            picture.image.resizable().aspectRatio(contentMode: .fit)
                .frame(maxWidth: picture.pixels.width / scale)
                .accessibilityLabel(image.alt)
        } else {
            Text(verbatim: image.alt.isEmpty ? image.source : image.alt)
                .font(.system(size: HelpMarkdownStyle.body - 1)).foregroundStyle(SD.faint)
        }
    }

    private static func load(_ url: URL) -> (image: Image, pixels: CGSize)? {
        #if os(macOS)
        guard let ns = NSImage(contentsOf: url), let rep = ns.representations.first else { return nil }
        return (Image(nsImage: ns), CGSize(width: rep.pixelsWide, height: rep.pixelsHigh))
        #else
        guard let ui = UIImage(contentsOfFile: url.path) else { return nil }
        return (Image(uiImage: ui), CGSize(width: ui.size.width * ui.scale, height: ui.size.height * ui.scale))
        #endif
    }
}

/// Text of a document drawn by the platform's text view; links followed through the environment's openURL.
struct HelpText: View {
    let text: NSAttributedString
    @Environment(\.openURL) private var openURL

    var body: some View {
        let baseline = Self.firstBaseline(of: text)
        HelpTextView(text: text, follow: { openURL($0) })
            .alignmentGuide(.firstTextBaseline) { _ in baseline }
    }

    /// Where the first line's baseline is, from the top: the first font's, as the text view lays it out.
    private static func firstBaseline(of text: NSAttributedString) -> CGFloat {
        guard text.length > 0, let font = text.attribute(.font, at: 0, effectiveRange: nil) as? PlatformFont else {
            return 0
        }
        #if os(macOS)
        return NSLayoutManager().defaultBaselineOffset(for: font)
        #else
        return font.ascender
        #endif
    }
}

#if os(macOS)
private struct HelpTextView: NSViewRepresentable {
    let text: NSAttributedString
    let follow: (URL) -> Void

    func makeNSView(context: Context) -> HelpNSTextView {
        let view = HelpNSTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.isRichText = true
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.delegate = context.coordinator
        return view
    }

    func updateNSView(_ view: HelpNSTextView, context: Context) {
        context.coordinator.follow = follow
        view.linkTextAttributes = HelpMarkdownStyle.linkAttributes
        if view.textStorage?.isEqual(to: text) != true { view.textStorage?.setAttributedString(text) }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: HelpNSTextView, context: Context) -> CGSize? {
        guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
        let offered = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        container.containerSize = NSSize(width: offered ?? .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        return CGSize(width: offered ?? ceil(used.width), height: ceil(used.height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(follow: follow) }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var follow: (URL) -> Void

        init(follow: @escaping (URL) -> Void) { self.follow = follow }

        func textView(_ textView: NSTextView, clickedOnLink link: Any, at charIndex: Int) -> Bool {
            if let url = link as? URL { follow(url) } else if let s = link as? String, let url = URL(string: s) { follow(url) }
            return true
        }
    }
}

/// NSTextView setting its own pointer: the pointing hand over a link, the I-beam over the rest of the text, the arrow
/// where another view covers it.
final class HelpNSTextView: NSTextView {
    private var trackingArea: NSTrackingArea?

    override func resetCursorRects() {}

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow,
                                                         .inVisibleRect, .cursorUpdate], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(event) }
    override func mouseMoved(with event: NSEvent) { updateCursor(event) }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }

    private func updateCursor(_ event: NSEvent) {
        guard let content = window?.contentView else { return }
        let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow)
        guard hit === self || hit?.isDescendant(of: self) == true else {
            NSCursor.arrow.set()
            return
        }
        (link(at: convert(event.locationInWindow, from: nil)) ? NSCursor.pointingHand : NSCursor.iBeam).set()
    }

    /// Whether a link is drawn at this point (in the view's coordinates).
    private func link(at point: NSPoint) -> Bool {
        guard let layout = layoutManager, let container = textContainer, let storage = textStorage,
              storage.length > 0 else { return false }
        let inContainer = NSPoint(x: point.x - textContainerOrigin.x, y: point.y - textContainerOrigin.y)
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: inContainer, in: container, fractionOfDistanceThroughGlyph: &fraction)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            .contains(inContainer) else { return false }
        let index = layout.characterIndexForGlyph(at: glyph)
        return index < storage.length && storage.attribute(.link, at: index, effectiveRange: nil) != nil
    }
}
#else
private struct HelpTextView: UIViewRepresentable {
    let text: NSAttributedString
    let follow: (URL) -> Void

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.isSelectable = true
        view.isScrollEnabled = false
        view.backgroundColor = .clear
        view.textContainerInset = .zero
        view.textContainer.lineFragmentPadding = 0
        view.delegate = context.coordinator
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.follow = follow
        view.linkTextAttributes = HelpMarkdownStyle.linkAttributes
        if view.attributedText?.isEqual(to: text) != true { view.attributedText = text }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView view: UITextView, context: Context) -> CGSize? {
        let offered = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        let size = view.sizeThatFits(CGSize(width: offered ?? .greatestFiniteMagnitude, height: .greatestFiniteMagnitude))
        return CGSize(width: offered ?? ceil(size.width), height: ceil(size.height))
    }

    func makeCoordinator() -> Coordinator { Coordinator(follow: follow) }

    final class Coordinator: NSObject, UITextViewDelegate {
        var follow: (URL) -> Void

        init(follow: @escaping (URL) -> Void) { self.follow = follow }

        func textView(_ textView: UITextView, primaryActionFor textItem: UITextItem,
                      defaultAction: UIAction) -> UIAction? {
            guard case .link(let url) = textItem.content else { return defaultAction }
            return UIAction { [weak self] _ in self?.follow(url) }
        }
    }
}
#endif
