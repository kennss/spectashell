//
//  @file        TerminalDrop.swift
//  @description Files dropped on a terminal are typed as their paths: each path quoted for a POSIX shell and followed by a
//               space, as macOS Terminal types dropped files, and sent to the terminal as a paste — ready for a command
//               line or a coding assistant running in it. What a drop takes and which paths it types are the engine's
//               user's (TerminalDropHandler): a Mac file dropped on a local shell is its own path, one dropped on a
//               remote shell is uploaded first (Docs/design/03-FILES.md §1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-16
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalDrop.swift on 2026-10-23. Changed:
//  SiliconDesk's drop target, which read host items and uploaded device files through its session, is not taken; the
//  pane view takes drops through the user's TerminalDropHandler (TerminalPaneView.swift).
//
//  Quoting: characters the shell treats specially get a backslash, as macOS Terminal does; a name with control characters
//  (a newline) is put in single quotes instead, since a backslash before a newline continues the line.
//

import Foundation
import UniformTypeIdentifiers

/// How dropped paths are typed into a terminal.
public enum TerminalDrop {
    /// Characters a POSIX shell gives a meaning to in a word.
    private static let special = Set(" \t!\"#$&'()*,;<=>?[\\]^`{|}~")

    /// A path as a shell word.
    public static func quoted(_ path: String) -> String {
        if path.unicodeScalars.contains(where: { $0.properties.generalCategory == .control }) {
            return "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
        }
        var out = ""
        for character in path {
            if special.contains(character) { out.append("\\") }
            out.append(character)
        }
        return out
    }

    /// What a drop of these paths types: each quoted, each followed by a space (sent as a paste).
    public static func typed(_ paths: [String]) -> String {
        paths.map { quoted($0) + " " }.joined()
    }
}

/// What a terminal pane takes when something is dropped on it: the kinds of item, and what to do with them — typically
/// find their paths (uploading a file first where the terminal is on another machine) and send
/// `TerminalDrop.typed(paths)` as a paste. `perform` returns whether the drop is taken.
public struct TerminalDropHandler {
    public var types: [UTType]
    public var perform: @MainActor ([NSItemProvider]) -> Bool

    public init(types: [UTType], perform: @escaping @MainActor ([NSItemProvider]) -> Bool) {
        self.types = types
        self.perform = perform
    }
}
