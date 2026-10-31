//
//  @file        TerminalLicences.swift
//  @description The notices of what TerminalKit bundles — its fonts, the glyph sets of its symbols font and its colour
//               themes — read from Resources/Licences/manifest.json (scripts/make-themes.py), grouped by licence file,
//               for the app's Licences screen (Docs/design/09-LOOKS.md §8).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  One notice per licence file and licence: the symbols font's glyph sets share one file, under four licences; a theme
//  family's variants share theirs. A
//  theme of SpectaShell's own has no licence file and no notice. scripts/check-licences.py holds that every bundled
//  file has an entry and every entry its licence file.
//

import Foundation

public enum TerminalLicences {
    /// One licence and what it covers.
    public struct Notice: Identifiable, Sendable, Equatable {
        public enum Kind: String, Sendable { case font, glyphs, theme }

        public let kind: Kind
        /// The fonts, glyph sets or themes it covers, by name.
        public let names: [String]
        /// SPDX: "OFL-1.1", "MIT", "Apache-2.0", "Unlicense".
        public let licence: String
        public let copyright: [String]
        public let text: String

        public var id: String { kind.rawValue + ":" + names.joined(separator: ",") }
    }

    private struct Entry: Decodable {
        let path: String
        let kind: String
        let name: String
        let licence: String
        let copyright: [String]
        let licenceFile: String?
    }

    /// The notices, fonts first, then glyph sets, then themes, each in the manifest's order.
    public static let notices: [Notice] = {
        guard let url = Bundle.module.url(forResource: "manifest", withExtension: "json", subdirectory: "Licences"),
              let data = try? Data(contentsOf: url), let entries = try? JSONDecoder().decode([Entry].self, from: data)
        else { return [] }
        var order: [String] = []
        var grouped: [String: (entry: Entry, names: [String], copyright: [String])] = [:]
        for entry in entries {
            guard let file = entry.licenceFile else { continue }
            // The symbols font's sets share one licence file but not one licence: a notice per licence.
            let key = entry.kind + "|" + file + "|" + entry.licence
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = (entry, [], [])
            }
            if !grouped[key]!.names.contains(entry.name) { grouped[key]!.names.append(entry.name) }
            for line in entry.copyright where !grouped[key]!.copyright.contains(line) {
                grouped[key]!.copyright.append(line)
            }
        }
        let rank = ["font": 0, "glyphs": 1, "theme": 2]
        return order.compactMap { key -> Notice? in
            guard let group = grouped[key], let file = group.entry.licenceFile,
                  let kind = Notice.Kind(rawValue: group.entry.kind) else { return nil }
            let parts = file.split(separator: "/").map(String.init)
            let name = (parts.last! as NSString).deletingPathExtension
            let folder = parts.dropLast().joined(separator: "/")
            let text = Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: folder)
                .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
            return Notice(kind: kind, names: group.names, licence: group.entry.licence, copyright: group.copyright,
                          text: text)
        }
        .enumerated().sorted { (rank[$0.element.kind.rawValue]!, $0.offset) < (rank[$1.element.kind.rawValue]!, $1.offset) }
        .map(\.element)
    }()
}
