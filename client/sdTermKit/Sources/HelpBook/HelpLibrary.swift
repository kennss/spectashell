//
//  @file        HelpLibrary.swift
//  @description The user help as the Help page reads it (Docs/design/04-APP.md §7): the documents of Docs/help, grouped
//               and ordered by its contents.md, each with its title and the date it is current as of; the search that
//               keeps the documents holding every word typed; and where a link in one leads.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  After SiliconDesk's Help Viewer (sdhelp, its Docs/apps/sdhelp.md): the documents are the repository's Markdown, as
//  GitHub shows them, bundled with the app; a link's `#fragment` is a heading's anchor; a document's third line, the
//  repository's "Author · Created · Last updated" line, is shown as "Calida Lab · For SpectaShell 0.5.0 (1) · Last
//  updated: <date>" — who makes the app, which version the help is of, and how current the page is, not who wrote it
//  when — while the file keeps the line as the repository's rule writes it. The version is the app's, given by it
//  (`version`), and the website's manual says the same (scripts/build-manual.py), so a reader can match the two
//  (Kennt, 2026-10-30); a library given none shows the line without it.
//
//  contents.md is the list: each `##` heading is a group, each link under it a document, in that order. A document it
//  names that is not in the folder is left out, so a build missing one still shows the rest.
//

import Foundation

/// One document of the help.
public struct HelpDocument: Identifiable, Hashable, Sendable {
    /// Its file name in the help folder ("hosts.md").
    public let file: String
    /// Its first line's title.
    public let title: String
    /// The day it is current as of ("2026-10-27"); empty when it has no date line.
    public let updated: String
    /// Its Markdown as shown: the date line made "Calida Lab · For <version> · Last updated: …".
    public let text: String
    public let blocks: [MarkdownBlock]

    public var id: String { file }

    public static func == (a: HelpDocument, b: HelpDocument) -> Bool { a.file == b.file && a.text == b.text }
    public func hash(into hasher: inout Hasher) { hasher.combine(file) }

    /// `source` as the help shows it, named `file`, as the help of `version` ("SpectaShell 0.5.0 (1)"; empty: none
    /// said).
    public init(file: String, source: String, version: String = "") {
        self.file = file
        var lines = source.components(separatedBy: "\n")
        title = lines.first.map { $0.hasPrefix("# ") ? String($0.dropFirst(2)) : $0 }?
            .trimmingCharacters(in: .whitespaces) ?? file
        var updated = ""
        if lines.count > 2, let date = Self.updated(in: lines[2]) {
            updated = date
            lines[2] = version.isEmpty
                ? "> Calida Lab · Last updated: \(date)" : "> Calida Lab · For \(version) · Last updated: \(date)"
        }
        self.updated = updated
        text = lines.joined(separator: "\n")
        blocks = MarkdownDocument.blocks(text)
    }

    /// The date of a repository document's "> Author: … · Created: … · Last updated: <date>" line; nil for any other.
    static func updated(in line: String) -> String? {
        guard line.hasPrefix("> Author:"), let range = line.range(of: "Last updated: ") else { return nil }
        let date = line[range.upperBound...].prefix { $0.isNumber || $0 == "-" }
        return date.isEmpty ? nil : String(date)
    }

    /// Whether every word of `query` is in its title or its text, ignoring case and accents.
    public func holds(everyWordOf query: String) -> Bool {
        let words = query.split(whereSeparator: \.isWhitespace)
        let haystack = title + "\n" + text
        return words.allSatisfy { haystack.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
    }
}

/// A group of the list: a heading of contents.md and its documents.
public struct HelpGroup: Identifiable, Hashable, Sendable {
    public let name: String
    public let documents: [HelpDocument]

    public var id: String { name }
}

/// Where a link in a document leads.
public enum HelpLink: Equatable, Sendable {
    /// A heading of the document it is in.
    case anchor(String)
    /// Another document of the help, at a heading or its top.
    case document(String, anchor: String?)
    /// A Markdown file that is not one of the help's.
    case missing(String)
    /// A web page, or anything else with a scheme (mailto:), for the system to open.
    case outside(URL)
}

public struct HelpLibrary: Sendable {
    /// The list's file in the help folder.
    public static let contentsFile = "contents.md"

    public let groups: [HelpGroup]

    /// The help in `folder`, as its contents.md lists it, the help of `version` (HelpDocument).
    public init(folder: URL, version: String = "") throws {
        let contents = try String(contentsOf: folder.appendingPathComponent(Self.contentsFile), encoding: .utf8)
        groups = Self.listed(in: contents).compactMap { name, files in
            let documents = files.compactMap { file -> HelpDocument? in
                guard let source = try? String(contentsOf: folder.appendingPathComponent(file), encoding: .utf8) else {
                    return nil
                }
                return HelpDocument(file: file, source: source, version: version)
            }
            return documents.isEmpty ? nil : HelpGroup(name: name, documents: documents)
        }
    }

    public init(groups: [HelpGroup]) {
        self.groups = groups
    }

    /// The groups and the files under each, in contents.md's order: `## Name`, then `- [Title](file.md)` lines.
    static func listed(in contents: String) -> [(String, [String])] {
        var out: [(String, [String])] = []
        for line in contents.components(separatedBy: "\n") {
            if line.hasPrefix("## ") {
                out.append((String(line.dropFirst(3)).trimmingCharacters(in: .whitespaces), []))
            } else if line.hasPrefix("- ["), let open = line.range(of: "]("), let close = line.range(of: ")", range:
                        open.upperBound..<line.endIndex), !out.isEmpty {
                out[out.count - 1].1.append(String(line[open.upperBound..<close.lowerBound]))
            }
        }
        return out
    }

    /// Every document, in the list's order.
    public var documents: [HelpDocument] { groups.flatMap(\.documents) }

    /// The page Help opens on: the first document listed.
    public var start: HelpDocument? { documents.first }

    public func document(_ file: String) -> HelpDocument? {
        documents.first { $0.file == file }
    }

    /// The groups with only the documents holding every word of `query`, in their order; an empty query keeps all.
    public func matching(_ query: String) -> [HelpGroup] {
        guard !query.trimmingCharacters(in: .whitespaces).isEmpty else { return groups }
        return groups.compactMap { group in
            let found = group.documents.filter { $0.holds(everyWordOf: query) }
            return found.isEmpty ? nil : HelpGroup(name: group.name, documents: found)
        }
    }

    /// Where `destination`, written in a document, leads.
    public func link(_ destination: String) -> HelpLink? {
        let trimmed = destination.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") {
            let anchor = String(trimmed.dropFirst())
            return anchor.isEmpty ? nil : .anchor(anchor.removingPercentEncoding ?? anchor)
        }
        if let url = URL(string: trimmed), let scheme = url.scheme, !scheme.isEmpty { return .outside(url) }
        var path = trimmed
        var anchor: String?
        if let hash = path.firstIndex(of: "#") {
            let fragment = String(path[path.index(after: hash)...])
            anchor = fragment.isEmpty ? nil : (fragment.removingPercentEncoding ?? fragment)
            path = String(path[..<hash])
        }
        path = path.removingPercentEncoding ?? path
        let file = (path as NSString).lastPathComponent
        guard !file.isEmpty else { return nil }
        return document(file) == nil ? .missing(path) : .document(file, anchor: anchor)
    }
}
