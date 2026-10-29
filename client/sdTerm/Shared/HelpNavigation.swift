//
//  @file        HelpNavigation.swift
//  @description Where a window's Help page is (Docs/design/04-APP.md §7): the document and heading shown, Back and
//               Forward as a browser keeps them, and what following a link in a document does; and the help the app
//               carries, Docs/help bundled as its `help` folder.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  As SiliconDesk's Help Viewer keeps it (its Docs/apps/sdhelp.md): Back and Forward keep the heading as well as the
//  document; a document chosen in the list opens at its top; showing a place bumps `serial`, so the same heading can
//  be scrolled to again after the reader scrolled away. The window keeps it (WindowModel.help), so the page is where it
//  was left when the window comes back to Help.
//

import Foundation
import HelpBook
import Observation

/// A document of the help, at a heading or (nil) its top.
struct HelpPlace: Hashable {
    let file: String
    let anchor: String?
}

@MainActor @Observable
final class HelpNavigation {
    /// The place shown; nil: the help's start page.
    private(set) var place: HelpPlace?
    private(set) var back: [HelpPlace] = []
    private(set) var forward: [HelpPlace] = []
    /// Counts the places shown: a new value scrolls the page to the place's heading, or its top.
    private(set) var serial = 0
    /// A link to a Markdown file that is not one of the help's, to say so.
    var missing: String?

    /// The place shown in `library`: the one asked for, or the start page.
    func current(in library: HelpLibrary) -> HelpPlace? {
        place ?? library.start.map { HelpPlace(file: $0.file, anchor: nil) }
    }

    /// Shows `place`, the one before kept for Back.
    func show(_ place: HelpPlace, in library: HelpLibrary) {
        if let current = current(in: library), current != place { back.append(current) }
        forward = []
        self.place = place
        serial += 1
    }

    func goBack(in library: HelpLibrary) {
        guard let previous = back.popLast() else { return }
        if let current = current(in: library) { forward.append(current) }
        place = previous
        serial += 1
    }

    func goForward(in library: HelpLibrary) {
        guard let next = forward.popLast() else { return }
        if let current = current(in: library) { back.append(current) }
        place = next
        serial += 1
    }

    /// Follows a link of the document shown: a heading of it or of another document is shown here; a web page — any
    /// address with a scheme — is the system's to open, and is returned; a Markdown file the help does not hold is said
    /// so (`missing`).
    func follow(_ destination: String, in library: HelpLibrary) -> URL? {
        switch library.link(destination) {
        case .anchor(let anchor):
            if let current = current(in: library) { show(HelpPlace(file: current.file, anchor: anchor), in: library) }
        case .document(let file, let anchor):
            show(HelpPlace(file: file, anchor: anchor), in: library)
        case .missing(let path):
            missing = path
        case .outside(let url):
            return url
        case nil:
            break
        }
        return nil
    }
}

/// The help the app carries: Docs/help, bundled as the `help` folder (client/project.yml).
enum BundledHelp {
    static let folder = Bundle.main.url(forResource: "help", withExtension: nil)
    static let library: HelpLibrary? = folder.flatMap { try? HelpLibrary(folder: $0, version: AppName.version) }
}
