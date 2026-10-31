//
//  @file        AppLibraries.swift
//  @description The libraries linked into the app — the Go modules in its core and keeper, the Swift packages — with
//               their licences' texts, as scripts/make-notices.py writes them (Libraries.json), for the Licences screen
//               (Docs/design/09-LOOKS.md §8): their BSD, MIT and Apache licences ask for their notices in the
//               materials that ship with them.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  scripts/check-licences.py holds that the file lists the libraries the app links now, each under an allowed licence.
//

import Foundation

struct AppLibrary: Decodable, Identifiable, Sendable {
    let name: String
    let version: String
    /// SPDX.
    let licence: String
    let url: String
    let text: String
    /// An Apache-2.0 library's NOTICE file, when it has one.
    let notice: String?

    var id: String { name }
}

enum AppLibraries {
    /// The libraries, by name; empty in a build without the file.
    static let all: [AppLibrary] = {
        guard let url = Bundle.main.url(forResource: "Libraries", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([AppLibrary].self, from: data)) ?? []
    }()
}
