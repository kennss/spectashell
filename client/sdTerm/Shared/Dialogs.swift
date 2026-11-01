//
//  @file        Dialogs.swift
//  @description What each dialog says (design ROUND3.md §2.6, §7, §1.4): keeping shells on a host, a connection's
//               questions (a new host key, a changed one and forgetting it, a password, a passphrase, a host's own
//               prompt, adding this device's key), and Rename Tab — as DialogContent for SDDialog, on every platform.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-01
//
//  The keep-shells question names no system or size: it is asked before connecting (04-APP.md §1, decided 2026-10-23).
//  A secret is never stored; the dialogs say so. Its field takes the system's AutoFill (SDDialog.swift), so the user's
//  own password manager can fill it; a host's question is a one-time code when its prompt names one (asksForCode).
//

import Foundation
import Hosts
import SDCoreBridge

@MainActor
enum Dialogs {
    /// Keep shells running on a host? (§2.6) `answer` gets the choice; nil when the user cancelled.
    static func keepShells(host: String, account: String, tile: TileLook,
                           answer: @escaping (Bool?) -> Void) -> DialogContent {
        DialogContent(
            icon: .tile(tile),
            title: "Keep shells running on \(host)?",
            kicker: "First connection · \(account)",
            paragraphs: ["\(AppName.shown) can put a small program, spectashell-keeper, in ~/.local/share/spectashell on the host. Its shells "
                         + "then keep running when the connection drops or \(AppName.shown) leaves the screen, and come back with "
                         + "their screen. Without it, a shell there ends with its connection."],
            details: [.init(key: "Program", value: "spectashell-keeper"),
                      .init(key: "Goes in", value: "~/.local/share/spectashell"),
                      .init(key: "Shell files", value: "not changed")],
            actions: [.init(title: "Plain Shells") { _ in answer(false) },
                      .init(title: "Keep Shells Running", kind: .primary) { _ in answer(true) }],
            foot: "Asked once for this host. Change it in the host's editor.",
            cancel: { answer(nil) })
    }

    /// A connection's question (§7), answered through `answer`.
    static func question(_ q: SCQuestion, tile: TileLook,
                         answer: @escaping (UInt64, (inout SCAnswer) -> Void) -> Void) -> DialogContent? {
        let cancel = { answer(q.id) { $0.cancel = true } }
        switch q.kind {
        case .hostKey(let key):
            // A key trusted already for another name is most likely the machine by another address: said so, the
            // warning of a key no one has seen keeps its weight (a review of 2026-10-27).
            let known = key.knownAs.joined(separator: ", ")
            return DialogContent(
                icon: .glyph(known.isEmpty ? "?" : "✓", .neutral),
                title: "Trust \(q.host)?",
                kicker: known.isEmpty ? "First connection" : "Already known key",
                paragraphs: known.isEmpty
                    ? ["\(AppName.shown) has not connected to \(q.host) before. If you can, check this key against the one "
                       + "\(q.host) shows for itself (ssh-keygen -lf on its /etc/ssh/ssh_host_*_key.pub)."]
                    : ["This key is already trusted for \(known): most likely the same machine, reached by another "
                       + "address. Trust it for \(q.host) too if that is what you expect."],
                details: [.init(key: "Key type", value: KeyText.algorithm(key.algorithm)),
                          .init(key: "Fingerprint", value: key.fingerprint)],
                actions: [.init(title: "Cancel") { _ in cancel() },
                          .init(title: "Trust and Connect", kind: .primary) { _ in answer(q.id) { $0.yes = true } }],
                foot: "A trusted key syncs to your other devices, so they will not ask again.",
                cancel: cancel)
        case .secret(let secret):
            let send: (String) -> Void = { text in answer(q.id) { $0.text = text } }
            switch secret.kind {
            case .password:
                return DialogContent(
                    icon: .glyph("•••", .neutral), title: "Password for \(q.host)", paragraphs: ["Not stored anywhere."],
                    field: .init(label: "Password"),
                    actions: [.init(title: "Cancel") { _ in cancel() }, .init(title: "Continue", kind: .primary, run: send)],
                    cancel: cancel)
            case .passphrase:
                let file = (secret.prompt as NSString).lastPathComponent
                return DialogContent(
                    icon: .glyph("⚷", .neutral), title: "Passphrase for \(file)",
                    kicker: "\(TerminalHandle.tilde(secret.prompt, home: NSHomeDirectory())) · \(q.host) accepts this key",
                    paragraphs: ["Not stored anywhere."], field: .init(label: "Passphrase"),
                    actions: [.init(title: "Cancel") { _ in cancel() }, .init(title: "Continue", kind: .primary, run: send)],
                    cancel: cancel)
            default:
                let host = q.host.split(separator: "@").last.map(String.init) ?? q.host
                let quote = [secret.name, secret.instruction].filter { !$0.isEmpty }.joined(separator: "\n")
                return DialogContent(
                    icon: .glyph("#", .neutral), title: "\(host) asks", kicker: q.host, quote: quote,
                    field: .init(label: secret.prompt.trimmingCharacters(in: .whitespaces), secure: !secret.echo,
                                 mono: secret.echo,
                                 content: Self.asksForCode(secret.prompt) ? .oneTimeCode : secret.echo ? .text : .password),
                    actions: [.init(title: "Cancel") { _ in cancel() }, .init(title: "Continue", kind: .primary, run: send)],
                    foot: "What \(host) asks is shown as it sends it. Nothing is stored.", cancel: cancel)
            }
        case .installKey(let install):
            return DialogContent(
                icon: .tile(tile),
                title: "Log in to \(q.host) with this device's key from now on?",
                paragraphs: ["\(AppName.shown) adds this device's public key to ~/.ssh/authorized_keys on \(q.host), and removes "
                             + "this device's earlier keys there."],
                details: [.init(key: "Fingerprint", value: install.fingerprint),
                          .init(key: "Comment", value: TerminalSession.deviceKeyComment)],
                actions: [.init(title: "Not Now") { _ in answer(q.id) { $0.yes = false } },
                          .init(title: "Add Key", kind: .primary) { _ in answer(q.id) { $0.yes = true } }],
                cancel: { answer(q.id) { $0.yes = false } })
        case .sign, nil:
            return nil
        }
    }

    /// Whether a host's own question asks for a one-time code rather than a password, by its prompt's words: PAM's
    /// "Verification code:" (Google Authenticator), "OTP", "Token code:", "Duo two-factor" and the like. Such a field
    /// is a one-time code for AutoFill; any other secret is a password.
    static func asksForCode(_ prompt: String) -> Bool {
        let words = prompt.lowercased()
        return ["code", "otp", "token", "one-time", "one time", "two-factor", "2fa", "authenticator", "passcode"]
            .contains { words.contains($0) }
    }

    /// A host key that changed (§7.2): the connection was refused; Forget Old Key… asks again (§7.2b).
    static func keyChanged(_ changed: SCHostKeyChanged, forget: @escaping () -> Void) -> DialogContent {
        DialogContent(
            icon: .glyph("✕", .error),
            title: "\(changed.host)'s host key changed",
            kicker: "\(AppName.shown) refused the connection",
            paragraphs: ["Someone between you and \(changed.host) could be presenting a different key, or the host was "
                         + "reinstalled. If you did not expect this, do not connect; ask whoever runs \(changed.host) "
                         + "for its fingerprint."],
            details: [.init(key: "Presented", value: changed.fingerprint, red: true),
                      .init(key: "Trusted", value: changed.trustedFingerprint)],
            actions: [.init(title: "Forget Old Key…", kind: .destructiveText) { _ in forget() },
                      .init(title: "Cancel", kind: .primary) { _ in }])
    }

    /// A console that cannot be opened from this device, and why (02-CONNECTIONS.md §6).
    static func consoleUnavailable(host: String, reason: String) -> DialogContent {
        DialogContent(icon: .glyph("!", .error), title: "\(host) cannot be opened here", paragraphs: [reason],
                      actions: [.init(title: "OK", kind: .primary) { _ in }])
    }

    /// Forget the old key? (§7.2b)
    static func forgetConfirm(host: String, forget: @escaping () -> Void) -> DialogContent {
        DialogContent(
            icon: .glyph("✕", .error),
            title: "Forget \(host)'s old key?",
            paragraphs: ["The next connection will ask you to trust the key \(host) presents now. The old key is "
                         + "forgotten on all your devices."],
            actions: [.init(title: "Cancel") { _ in }, .init(title: "Forget Key", kind: .destructiveFill) { _ in forget() }])
    }

    /// Rename Tab (§1.4): Rename, Clear Name, Cancel.
    static func renameTab(name: String, automatic: String, rename: @escaping (String) -> Void) -> DialogContent {
        DialogContent(
            icon: .glyph("✎", .tint),
            title: "Rename Desk",
            paragraphs: ["The name stays whatever runs on the desk, until you clear it. Empty: the desk is named after "
                         + "what runs on it."],
            field: .init(label: "Name", secure: false, initial: name, prompt: automatic),
            actions: [.init(title: "Cancel") { _ in },
                      .init(title: "Clear Name") { _ in rename("") },
                      .init(title: "Rename", kind: .primary) { text in rename(text) }])
    }

}
