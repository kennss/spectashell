//
//  @file        HelpBookTests.swift
//  @description The user help (Docs/design/04-APP.md §7): a help folder read as its contents.md lists it, the date line
//               shown as Calida Lab's, the search by every word, where a link leads; and the repository's own help —
//               every document listed and every one listed there, each in the documents' form, every link leading to a
//               document and heading that exist, prose wrapped at 100 columns and no code span broken.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//

import Foundation
import Testing
@testable import HelpBook

struct HelpBookTests {
    /// A help folder of `files`, removed after.
    private func folder(_ files: [String: String]) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("help-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: url.appendingPathComponent(name), atomically: true, encoding: .utf8) }
        return url
    }

    private static let line = "> Author: Kennt Kim · Created: 2026-10-20 · Last updated: 2026-10-27"

    @Test func aFolderIsReadAsItsContentsListsIt() throws {
        let url = try folder([
            "contents.md": "# Help\n\n\(Self.line)\n\n## Start\n\n- [Start](start.md)\n\n## Guides\n\n- [B](b.md)\n"
                + "- [Gone](gone.md)\n- [A](a.md)\n\n## Empty\n\n- [Gone](gone.md)\n",
            "start.md": "# Using It\n\n\(Self.line)\n\nWelcome.\n",
            "a.md": "# Alpha\n\n\(Self.line)\n\nThe keeper holds a shell.\n\n## Install it\n",
            "b.md": "# Beta\n\nNo date line here.\n",
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let help = try HelpLibrary(folder: url)
        // A document listed but missing is left out, and a group with none left goes too.
        #expect(help.groups.map(\.name) == ["Start", "Guides"])
        #expect(help.groups[1].documents.map(\.file) == ["b.md", "a.md"])
        #expect(help.start?.title == "Using It")

        let alpha = try #require(help.document("a.md"))
        #expect(alpha.title == "Alpha" && alpha.updated == "2026-10-27")
        #expect(alpha.text.contains("> Calida Lab · Last updated: 2026-10-27") && !alpha.text.contains("Author:"))
        #expect(help.document("b.md")?.updated == "")
    }

    /// Given the app's version, a document says which version it is the help of, as the website's manual does.
    @Test func aDocumentSaysTheVersionItIsTheHelpOf() throws {
        let url = try folder([
            "contents.md": "# Help\n\n\(Self.line)\n\n## Start\n\n- [A](a.md)\n",
            "a.md": "# Alpha\n\n\(Self.line)\n\nText.\n",
        ])
        defer { try? FileManager.default.removeItem(at: url) }
        let help = try HelpLibrary(folder: url, version: "SpectaShell 0.5.0 (1)")
        let alpha = try #require(help.document("a.md"))
        #expect(alpha.text.contains("> Calida Lab · For SpectaShell 0.5.0 (1) · Last updated: 2026-10-27"))
    }

    @Test func searchKeepsTheDocumentsHoldingEveryWord() {
        let help = HelpLibrary(groups: [
            HelpGroup(name: "Guides", documents: [
                HelpDocument(file: "a.md", source: "# Keepers\n\nA keeper holds the shell.\n"),
                HelpDocument(file: "b.md", source: "# Teams\n\nA shell watched by a teammate.\n"),
            ]),
        ])
        #expect(help.matching("SHELL").flatMap(\.documents).map(\.file) == ["a.md", "b.md"])
        #expect(help.matching("shell keeper").flatMap(\.documents).map(\.file) == ["a.md"])
        #expect(help.matching("teams").flatMap(\.documents).map(\.file) == ["b.md"])
        #expect(help.matching("nothing").isEmpty)
        #expect(help.matching("  ").map(\.name) == ["Guides"])
    }

    @Test func aLinkLeadsToAHeadingADocumentOrOutside() {
        let help = HelpLibrary(groups: [
            HelpGroup(name: "Guides", documents: [HelpDocument(file: "hosts.md", source: "# Hosts\n")]),
        ])
        #expect(help.link("#adding-a-host") == .anchor("adding-a-host"))
        #expect(help.link("hosts.md#adding-a-host") == .document("hosts.md", anchor: "adding-a-host"))
        #expect(help.link("hosts.md") == .document("hosts.md", anchor: nil))
        #expect(help.link("../DESIGN.md#5-connections") == .missing("../DESIGN.md"))
        #expect(help.link("https://calidalab.ai") == .outside(URL(string: "https://calidalab.ai")!))
    }

    // MARK: The repository's help

    /// Docs/help of this repository.
    private static let repositoryHelp = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Docs/help")

    @Test func everyDocumentIsListedAndEveryOneListedIsThere() throws {
        let help = try HelpLibrary(folder: Self.repositoryHelp)
        let listed = HelpLibrary.listed(in: try String(contentsOf: Self.repositoryHelp
            .appendingPathComponent(HelpLibrary.contentsFile), encoding: .utf8)).flatMap(\.1)
        let files = try FileManager.default.contentsOfDirectory(atPath: Self.repositoryHelp.path)
            .filter { $0.hasSuffix(".md") && $0 != HelpLibrary.contentsFile }
        let missing = Set(listed).subtracting(files).sorted(), unlisted = Set(files).subtracting(listed).sorted()
        #expect(missing.isEmpty, "listed in contents.md but not in Docs/help: \(missing)")
        #expect(unlisted.isEmpty, "in Docs/help but not listed in contents.md: \(unlisted)")
        #expect(help.documents.count == listed.count)
        #expect(help.start?.file == "spectashell.md")
    }

    @Test func everyDocumentHasTheDocumentsForm() throws {
        for document in try HelpLibrary(folder: Self.repositoryHelp).documents {
            let source = try String(contentsOf: Self.repositoryHelp.appendingPathComponent(document.file), encoding: .utf8)
            let lines = source.components(separatedBy: "\n")
            #expect(lines[0].hasPrefix("# ") && lines[1].isEmpty, "\(document.file): a title, then an empty line")
            #expect(lines[2].range(of: #"^> Author: Kennt Kim · Created: \d{4}-\d{2}-\d{2} · Last updated: \d{4}-\d{2}-\d{2}$"#,
                                   options: .regularExpression) != nil, "\(document.file): the author line")
        }
    }

    @Test func everyLinkLeadsToADocumentAndHeadingThatExist() throws {
        let help = try HelpLibrary(folder: Self.repositoryHelp)
        for document in help.documents {
            for destination in Self.links(in: document.blocks) {
                switch help.link(destination) {
                case .anchor(let anchor):
                    #expect(MarkdownDocument.index(of: anchor, in: document.blocks) != nil,
                            "\(document.file): no heading #\(anchor)")
                case .document(let file, let anchor):
                    if let anchor, let target = help.document(file) {
                        #expect(MarkdownDocument.index(of: anchor, in: target.blocks) != nil,
                                "\(document.file): \(file) has no heading #\(anchor)")
                    }
                case .missing(let path):
                    Issue.record("\(document.file): \(path) is not a document of the help")
                case .outside, nil:
                    break
                }
            }
        }
    }

    /// Prose is wrapped at 100 columns, and a code span is never broken across lines (AGENTS.md, Writing documents);
    /// tables and code blocks are left as they are, and a line may run longer where it starts with a link.
    @Test func proseIsWrappedAndNoCodeSpanIsBroken() throws {
        for document in try HelpLibrary(folder: Self.repositoryHelp).documents {
            let source = try String(contentsOf: Self.repositoryHelp.appendingPathComponent(document.file), encoding: .utf8)
            var inCode = false
            for (number, line) in source.components(separatedBy: "\n").enumerated() {
                if line.hasPrefix("```") { inCode.toggle(); continue }
                if inCode || line.hasPrefix("|") { continue }
                let body = line.drop { $0 == " " || $0 == "-" || $0 == ">" }
                if line.count > 100 && !body.hasPrefix("[") && !body.hasPrefix("<") {
                    Issue.record("\(document.file):\(number + 1) is \(line.count) columns")
                }
                #expect(!Self.leavesACodeSpanOpen(line), "\(document.file):\(number + 1) breaks a code span")
            }
        }
    }

    /// Whether `line` opens a code span it does not close: a span opens with a run of backticks and closes with the
    /// next run of the same length (CommonMark), so `` ` `` is one span holding a backtick.
    static func leavesACodeSpanOpen(_ line: String) -> Bool {
        var open: Int?
        var index = line.startIndex
        while index < line.endIndex {
            guard line[index] == "`" else {
                index = line.index(after: index)
                continue
            }
            let run = line[index...].prefix { $0 == "`" }.count
            if let length = open {
                if run == length { open = nil }
            } else {
                open = run
            }
            index = line.index(index, offsetBy: run)
        }
        return open != nil
    }

    @Test func aCodeSpanIsOpenOnlyUntilARunOfItsLength() {
        #expect(!Self.leavesACodeSpanOpen("the backtick (`` ` ``), and `ls`"))
        #expect(Self.leavesACodeSpanOpen("it is `/tmp/spectashell-<your user"))
        #expect(!Self.leavesACodeSpanOpen("no code here"))
    }

    /// Every link destination in `blocks`, nested blocks and tables included.
    private static func links(in blocks: [MarkdownBlock]) -> [String] {
        blocks.flatMap { block -> [String] in
            switch block {
            case .paragraph(let runs), .heading(_, let runs, _): runs.compactMap(\.link)
            case .quote(let inner): links(in: inner)
            case .list(_, _, let items): items.flatMap { links(in: $0.blocks) }
            case .table(_, let head, let rows): (head + rows.flatMap { $0 }).flatMap { $0.compactMap(\.link) }
            case .images(let images): images.compactMap(\.link)
            case .code, .rule, .html: []
            }
        }
    }
}
