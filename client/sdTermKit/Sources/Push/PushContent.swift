//
//  @file        PushContent.swift
//  @description What a host's notification shows on the device (Docs/design/08-PUSH.md §6): the title from the
//               device's own record of the host and the shell the keeper named, the body from the state in the app's
//               words, then the program's own text, as the program's — never a title, since any output can send one.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  The words are Attention's for a pane's status (Attention.statusNote): "Needs your permission", "Has a question for
//  you", "Needs you to sign in", "Finished", with the program named first when the keeper named one.
//
//  `threadIdentifier` groups a host's notifications; `targetContentIdentifier` is the keeper's id, which a tap opens and
//  which a local notification of the same keeper shares (Attention), so one replaces the other.
//

import Foundation

public struct PushContent: Equatable, Sendable {
    public var title: String
    public var body: String
    public var threadIdentifier: String
    public var targetContentIdentifier: String
    /// Unix seconds, for the extension's record of the last shown.
    public var at: Int64

    /// The notification `note` from `host`, as the device recorded it.
    public init(_ note: PushNotification, from host: PushHost) {
        let shell = note.shell?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        title = shell.isEmpty ? host.title : "\(host.title) · \(shell)"
        let program = Self.programName(note.program?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
        var line = Self.stateLine(state: note.state, kind: note.kind)
        if !program.isEmpty { line = "\(program): \(line)" }
        let text = note.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        body = text.isEmpty ? line : "\(line)\n“\(text)”"
        threadIdentifier = host.hostRef
        targetContentIdentifier = note.keeper
        at = note.at
    }

    /// A program as people name it: the id an agent reports itself by (OSC 7501's `app`) for the ones known — "Claude
    /// Code", not "claude-code" (Kennt, 2026-10-30) — and any other as it said.
    public static func programName(_ app: String) -> String {
        switch app.lowercased() {
        case "claude-code", "claude", "claude_code": "Claude Code"
        case "codex", "codex-cli": "Codex"
        case "gemini", "gemini-cli": "Gemini CLI"
        case "opencode": "OpenCode"
        case "aider": "Aider"
        case "cursor-agent": "Cursor Agent"
        case "qwen-code": "Qwen Code"
        default: app
        }
    }

    /// The state in the app's words.
    public static func stateLine(state: String, kind: String?) -> String {
        switch (state, kind ?? "") {
        case ("blocked", "permission"): "Needs your permission"
        case ("blocked", "question"): "Has a question for you"
        case ("blocked", "auth"): "Needs you to sign in"
        case ("blocked", _): "Is waiting for you"
        case ("done", _): "Finished"
        case ("command", _): "A command finished"
        case ("notify", _): "Sent a notification"
        default: "Wants you"
        }
    }
}
