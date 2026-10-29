//
//  @file        CommandHistory.swift
//  @description The commands run in the panes open on this device (Docs/design/04-APP.md §1, design ROUND3.md §6), as
//               shell integration reports each one ended — what it was, how it ended, how long it ran, on which host
//               and in which folder — kept on this device for 30 days, for the terminal's History panel and the History
//               screen.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Kept on the device only and never synced: a command line can hold a token (decided 2026-10-23). The file is
//  Application Support/sdTerm/history.json, mode 0600, written a moment after the last change (saveDelay) so a burst
//  of commands is one write. Entries older than `keepFor` are dropped when the file is read and as commands are added;
//  at most `limit` are kept, the oldest going first.
//
//  A pane's commands are those recorded under its keeper (the shell's own id, the same after a reconnect or on
//  another tab); a pane without a keeper (a plain SSH shell) is recorded under its terminal, for this run only.
//

import Foundation
import Observation
import SDCoreBridge
import TerminalKit

/// One command that ended.
struct CommandRecord: Codable, Hashable, Identifiable, Sendable {
    let id: UUID
    let command: String
    /// Nil when the shell did not say.
    let exitCode: Int32?
    /// How long it ran, in milliseconds; nil when not known.
    let durationMs: UInt64?
    let finished: Date
    /// Where it ran: the host as the app names it ("GPU Box", "this Mac"), the app's host's id when it is one, and the
    /// folder, its home written as ~.
    let host: String
    let hostID: UUID?
    let folder: String
    /// The pane's shell: its keeper's id, or "t<terminal id>" for a shell without one.
    let pane: String

    var failed: Bool { (exitCode ?? 0) != 0 }
}

@MainActor @Observable
final class CommandHistory {
    /// Oldest first.
    private(set) var records: [CommandRecord] = []
    @ObservationIgnored private let url: URL
    @ObservationIgnored private var pendingSave: DispatchWorkItem?

    static let keepFor: TimeInterval = 30 * 24 * 3600
    static let limit = 10_000
    private static let saveDelay: TimeInterval = 1

    init(url: URL) {
        self.url = url
        if let data = try? Data(contentsOf: url),
           let saved = try? JSONDecoder().decode([CommandRecord].self, from: data) {
            records = Self.trimmed(saved.sorted { $0.finished < $1.finished })
        }
    }

    /// The pane id `handle`'s commands are recorded under.
    static func pane(of handle: TerminalHandle) -> String {
        handle.keeperID.isEmpty ? "t\(handle.id)" : handle.keeperID
    }

    /// A command ended in `handle`'s pane, on the host named `host`.
    func add(_ command: TKTerminalCommandFinished, in handle: TerminalHandle, host: String, hostID: UUID?) {
        let text = command.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        records.append(CommandRecord(id: UUID(), command: text, exitCode: command.hasExitCode ? command.exitCode : nil,
                                     durationMs: command.hasDurationMs ? command.durationMs : nil, finished: .now,
                                     host: host, hostID: hostID, folder: handle.tilde(folder), pane: Self.pane(of: handle)))
        records = Self.trimmed(records)
        scheduleSave()
    }

    /// The commands of `handle`'s pane, newest first.
    func commands(of handle: TerminalHandle) -> [CommandRecord] {
        let pane = Self.pane(of: handle)
        return records.reversed().filter { $0.pane == pane }
    }

    /// Clear History (Settings): every command goes, from the file too.
    func clear() {
        records = []
        saveNow()
    }

    private static func trimmed(_ records: [CommandRecord]) -> [CommandRecord] {
        let since = Date.now.addingTimeInterval(-keepFor)
        let kept = records.drop { $0.finished < since }
        return Array(kept.suffix(limit))
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.saveNow() } }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.saveDelay, execute: work)
    }

    func saveNow() {
        pendingSave?.cancel()
        pendingSave = nil
        do {
            try JSONEncoder().encode(records).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("sdTerm: the command history could not be saved: %@", String(describing: error))
        }
    }
}
