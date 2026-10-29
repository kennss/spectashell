//
//  @file        PrintedPaths.swift
//  @description Which paths printed in a local terminal name files on this Mac, for the pane to underline and open
//               (TerminalHooks.askPaths): `src/main.py:42`, a name in `ls` output.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Written after SiliconDesk's host/internal/session/termpaths.go (resolvePrinted), which answered the same question
//  on its host (its PROTOCOL.md §7.9): a relative path is read from the folder it was printed in (the prompt's
//  directory, else the terminal's own); `~` and `~/…` are the home folder; a path as `git diff` prints it (`a/x.go`,
//  `b/x.go`) is tried without that prefix when it names nothing as it is. The answer is the path cleaned, a symbolic
//  link not followed. Files on a remote host are the app layer's SSH (SFTP) to answer (Docs/design/03-FILES.md §1).
//

import Foundation

enum PrintedPaths {
    /// The absolute path of each of `paths` that names a file or folder, or "" — read from `directory`, or from
    /// `fallback` (the terminal's folder) when that is empty; nothing is found without either.
    static func resolve(_ paths: [String], in directory: String, fallback: String) -> [String] {
        let base = directory.isEmpty ? fallback : directory
        return paths.map { resolveOne($0, base: base) }
    }

    private static func resolveOne(_ printed: String, base: String) -> String {
        var candidates = [printed]
        if printed.hasPrefix("a/") || printed.hasPrefix("b/") {
            candidates.append(String(printed.dropFirst(2)))
        }
        for candidate in candidates {
            let path: String
            if candidate == "~" {
                path = NSHomeDirectory()
            } else if candidate.hasPrefix("~/") {
                path = NSHomeDirectory() + candidate.dropFirst(1)
            } else if candidate.hasPrefix("/") {
                path = candidate
            } else if !base.isEmpty {
                path = (base as NSString).appendingPathComponent(candidate)
            } else {
                continue
            }
            let clean = (path as NSString).standardizingPath
            // attributesOfItem reads the item itself, a symbolic link without following it.
            if (try? FileManager.default.attributesOfItem(atPath: clean)) != nil {
                return clean
            }
        }
        return ""
    }
}
