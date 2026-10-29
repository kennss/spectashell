//
//  @file        MarkdownDocument.swift
//  @description A Help document's Markdown (Docs/design/04-APP.md §7), parsed by swift-markdown (CommonMark with
//               GitHub's tables, task lists, strikethrough and autolinks) into blocks of styled runs that the app's
//               Help page draws. Nothing here is SwiftUI: swift-markdown's node types share SwiftUI's names (Text,
//               Image, Table), so the two are kept apart.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-16
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Widgets/MarkdownDocument.swift (2026-10-27), its
//  types made public for the app.
//
//  Smart punctuation is off, as on GitHub: quotes and dashes are shown as written. Raw HTML is never interpreted: an
//  HTML block is shown as its source, inline HTML as its text.
//
//  A paragraph made only of images (and links around them), like a row of badges, is a block of images; an image
//  inside running text is shown as its alt text, since text and pictures do not flow together in one line here.
//
//  Headings carry GitHub's anchors (`#install`, `#install-1` for the second one of that name), so a link to a heading
//  scrolls to it; `index(of:in:)` finds the top-level block that holds an anchor, which a lazy stack can scroll to
//  before the heading itself is drawn.
//

import Foundation
@preconcurrency import Markdown

/// A run of inline text and how it is styled.
public struct MarkdownRun: Equatable, Sendable {
    public var text: String
    public var strong = false
    public var emphasis = false
    public var code = false
    public var strikethrough = false
    /// The link's destination as written (resolved when it is followed).
    public var link: String?

    public init(text: String, strong: Bool = false, emphasis: Bool = false, code: Bool = false,
                strikethrough: Bool = false, link: String? = nil) {
        self.text = text
        self.strong = strong
        self.emphasis = emphasis
        self.code = code
        self.strikethrough = strikethrough
        self.link = link
    }
}

/// A picture of the document: its source as written, its alt text, and the link around it.
public struct MarkdownImage: Equatable, Sendable {
    public let source: String
    public let alt: String
    public let link: String?
}

/// One item of a list: its check box (a task list) and its blocks.
public struct MarkdownItem: Equatable, Sendable {
    /// nil: not a task; true or false: checked or not.
    public let checked: Bool?
    public let blocks: [MarkdownBlock]
}

public enum MarkdownAlignment: Sendable {
    case leading, center, trailing
}

public indirect enum MarkdownBlock: Equatable, Sendable {
    case paragraph([MarkdownRun])
    case heading(level: Int, runs: [MarkdownRun], anchor: String)
    case images([MarkdownImage])
    case quote([MarkdownBlock])
    case list(ordered: Bool, start: Int, items: [MarkdownItem])
    case code(language: String?, text: String)
    case rule
    case table(alignments: [MarkdownAlignment], head: [[MarkdownRun]], rows: [[[MarkdownRun]]])
    /// Raw HTML, shown as its source.
    case html(String)
}

public enum MarkdownDocument {
    /// The index of the top-level block that holds the heading of `anchor` (as a link's fragment: without `#`,
    /// percent-encoded or not, in any case); nil when no heading has it.
    public static func index(of anchor: String, in blocks: [MarkdownBlock]) -> Int? {
        var name = anchor.hasPrefix("#") ? String(anchor.dropFirst()) : anchor
        name = (name.removingPercentEncoding ?? name).lowercased()
        guard !name.isEmpty else { return nil }
        return blocks.firstIndex { holds(name, $0) }
    }

    private static func holds(_ anchor: String, _ block: MarkdownBlock) -> Bool {
        switch block {
        case .heading(_, _, let own): own == anchor
        case .quote(let inner): inner.contains { holds(anchor, $0) }
        case .list(_, _, let items): items.contains { $0.blocks.contains { holds(anchor, $0) } }
        default: false
        }
    }

    /// The blocks of `source`.
    public static func blocks(_ source: String) -> [MarkdownBlock] {
        parse(source).blocks
    }

    /// The top-level blocks of `source`, with the source lines of each: [start, end) counted from 0.
    static func parse(_ source: String) -> (blocks: [MarkdownBlock], spans: [Range<Int>]) {
        var anchors = AnchorNames()
        var blocks: [MarkdownBlock] = []
        var spans: [Range<Int>] = []
        for child in Document(parsing: source, options: [.disableSmartOpts]).children {
            guard let block = block(child, anchors: &anchors) else { continue }
            let after = spans.last?.upperBound ?? 0
            blocks.append(block)
            spans.append(child.range.map(lines) ?? after..<after + 1)
        }
        return (blocks, spans)
    }

    /// The lines of a source range, counted from 0: its end is exclusive, so one ending at a line's first column ends
    /// on the line before.
    static func lines(_ range: SourceRange) -> Range<Int> {
        let start = range.lowerBound.line - 1
        let end = range.upperBound.column > 1 ? range.upperBound.line : range.upperBound.line - 1
        return start..<max(end, start + 1)
    }

    private static func blocks(of container: some Markup, anchors: inout AnchorNames) -> [MarkdownBlock] {
        container.children.compactMap { block($0, anchors: &anchors) }
    }

    private static func block(_ markup: Markup, anchors: inout AnchorNames) -> MarkdownBlock? {
        switch markup {
        case let paragraph as Paragraph:
            if let images = images(paragraph) { return .images(images) }
            return .paragraph(runs(paragraph))
        case let heading as Heading:
            return .heading(level: heading.level, runs: runs(heading), anchor: anchors.next(heading.plainText))
        case let quote as BlockQuote:
            return .quote(blocks(of: quote, anchors: &anchors))
        case let list as OrderedList:
            return .list(ordered: true, start: Int(list.startIndex), items: items(list, anchors: &anchors))
        case let list as UnorderedList:
            return .list(ordered: false, start: 1, items: items(list, anchors: &anchors))
        case let code as CodeBlock:
            let text = code.code.hasSuffix("\n") ? String(code.code.dropLast()) : code.code
            return .code(language: code.language.flatMap { $0.isEmpty ? nil : $0 }, text: text)
        case is ThematicBreak:
            return .rule
        case let table as Markdown.Table:
            let alignments: [MarkdownAlignment] = table.columnAlignments.map {
                switch $0 {
                case .center: .center
                case .right: .trailing
                default: .leading
                }
            }
            return .table(alignments: alignments, head: table.head.cells.map { runs($0) },
                          rows: table.body.rows.map { row in row.cells.map { runs($0) } })
        case let html as HTMLBlock:
            let text = html.rawHTML.hasSuffix("\n") ? String(html.rawHTML.dropLast()) : html.rawHTML
            return .html(text)
        default:
            // Directives and other extensions are not parsed (no options ask for them); anything else shows its text.
            let text = markup.format().trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : .paragraph([MarkdownRun(text: text)])
        }
    }

    private static func items(_ list: some ListItemContainer, anchors: inout AnchorNames) -> [MarkdownItem] {
        list.listItems.map { item in
            let checked: Bool? = switch item.checkbox {
            case .checked: true
            case .unchecked: false
            case nil: nil
            }
            return MarkdownItem(checked: checked, blocks: blocks(of: item, anchors: &anchors))
        }
    }

    /// The images of a paragraph that holds nothing else (whitespace and line breaks aside); nil otherwise.
    private static func images(_ paragraph: Paragraph) -> [MarkdownImage]? {
        var found: [MarkdownImage] = []
        for child in paragraph.children {
            switch child {
            case let image as Markdown.Image:
                found.append(MarkdownImage(source: image.source ?? "", alt: image.plainText, link: nil))
            case let link as Markdown.Link:
                let inner = Array(link.children)
                guard inner.count == 1, let image = inner[0] as? Markdown.Image else { return nil }
                found.append(MarkdownImage(source: image.source ?? "", alt: image.plainText, link: link.destination))
            case is SoftBreak, is LineBreak:
                continue
            case let text as Markdown.Text where text.string.allSatisfy(\.isWhitespace):
                continue
            default:
                return nil
            }
        }
        return found.isEmpty ? nil : found
    }

    /// The styled runs of inline content.
    static func runs(_ container: some Markup) -> [MarkdownRun] {
        var out: [MarkdownRun] = []
        append(container, style: MarkdownRun(text: ""), into: &out)
        return out
    }

    private static func append(_ markup: some Markup, style: MarkdownRun, into out: inout [MarkdownRun]) {
        for child in markup.children {
            var run = style
            switch child {
            case let text as Markdown.Text:
                run.text = text.string
                emit(run, into: &out)
            case let code as InlineCode:
                run.text = code.code
                run.code = true
                emit(run, into: &out)
            case is SoftBreak:
                run.text = " "
                emit(run, into: &out)
            case is LineBreak:
                run.text = "\n"
                emit(run, into: &out)
            case let html as InlineHTML:
                run.text = html.rawHTML
                emit(run, into: &out)
            case let image as Markdown.Image:
                // An image within running text: its alt text.
                run.text = image.plainText.isEmpty ? (image.source ?? "") : image.plainText
                emit(run, into: &out)
            case is Strong:
                run.strong = true
                append(child, style: run, into: &out)
            case is Emphasis:
                run.emphasis = true
                append(child, style: run, into: &out)
            case is Strikethrough:
                run.strikethrough = true
                append(child, style: run, into: &out)
            case let link as Markdown.Link:
                run.link = link.destination
                append(child, style: run, into: &out)
            case let symbol as SymbolLink:
                run.text = symbol.destination ?? ""
                run.code = true
                emit(run, into: &out)
            default:
                append(child, style: run, into: &out)
            }
        }
    }

    /// Adds a run, joined to the one before when it is styled the same.
    private static func emit(_ run: MarkdownRun, into out: inout [MarkdownRun]) {
        guard !run.text.isEmpty else { return }
        if var last = out.last, last.strong == run.strong, last.emphasis == run.emphasis, last.code == run.code,
           last.strikethrough == run.strikethrough, last.link == run.link {
            last.text += run.text
            out[out.count - 1] = last
        } else {
            out.append(run)
        }
    }
}

/// GitHub's heading anchors: lower case, punctuation dropped, spaces as hyphens; a repeated name takes `-1`, `-2`.
public struct AnchorNames {
    private var used: [String: Int] = [:]

    public static func slug(_ text: String) -> String {
        var slug = ""
        for character in text.lowercased() {
            if character.isLetter || character.isNumber || character == "-" || character == "_" {
                slug.append(character)
            } else if character == " " {
                slug.append("-")
            }
        }
        return slug
    }

    mutating func next(_ text: String) -> String {
        let base = Self.slug(text)
        let count = used[base, default: 0]
        used[base] = count + 1
        return count == 0 ? base : "\(base)-\(count)"
    }
}
