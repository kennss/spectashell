//
//  @file        QuestionCenter.swift
//  @description What connections ask the user, on the iPad and iPhone (Docs/DESIGN.md §5.2): a host key never seen, a
//               password, a key's passphrase, a host's prompt (a one-time code), and whether to put this device's key on
//               a host that took a password — one at a time, as an alert in the window of the pane connecting.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The Mac's are sheets (HostQuestions.swift); the words are the same. A question the core withdraws (its pane closed)
//  leaves at once. What is typed goes to the core in the answer and is dropped with the alert.
//

import Foundation
import Observation
import SDCoreBridge

@MainActor @Observable
final class QuestionCenter {
    /// The question shown, and the pane that asks (nil: none of a window's own).
    private(set) var current: SCQuestion?
    private(set) var asker: TerminalHandle?
    /// What the user types for a secret.
    var text = ""
    @ObservationIgnored var answer: (UInt64, (inout SCAnswer) -> Void) -> Void = { _, _ in }
    @ObservationIgnored private var queue: [(SCQuestion, TerminalHandle?)] = []

    func ask(_ question: SCQuestion, for handle: TerminalHandle?) {
        queue.append((question, handle))
        showNext()
    }

    func withdraw(_ id: UInt64) {
        queue.removeAll { $0.0.id == id }
        if current?.id == id { finish() }
    }

    /// The user's answer: yes (trust, add the key, or the typed secret) or no.
    func reply(_ yes: Bool) {
        guard let question = current else { return }
        let text = self.text
        switch question.kind {
        case .hostKey:
            answer(question.id) { yes ? ($0.yes = true) : ($0.cancel = true) }
        case .secret:
            answer(question.id) { yes ? ($0.text = text) : ($0.cancel = true) }
        case .installKey:
            answer(question.id) { $0.yes = yes }
        case .sign, nil:
            break
        }
        finish()
    }

    private func finish() {
        current = nil
        asker = nil
        text = ""
        // The next alert comes after this one has gone.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.showNext() } }
    }

    private func showNext() {
        guard current == nil, !queue.isEmpty else { return }
        let (question, handle) = queue.removeFirst()
        asker = handle
        current = question
    }

    // MARK: Words

    var title: String {
        guard let q = current else { return "" }
        switch q.kind {
        case .hostKey: return "Trust \(q.host)?"
        case .secret(let s):
            switch s.kind {
            case .password: return "Password for \(q.host)"
            case .passphrase: return "Passphrase for \((s.prompt as NSString).lastPathComponent)"
            default: return s.name.isEmpty ? q.host : s.name
            }
        case .installKey: return "Add this device's key to \(q.host)?"
        case .sign, nil: return ""
        }
    }

    var message: String {
        guard let q = current else { return "" }
        switch q.kind {
        case .hostKey(let key):
            return "sdTerm has not connected to \(q.host) before. It presents this key:\n\n\(key.fingerprint)\n\n"
                + "Trust it if it is the host's own: on the host, `ssh-keygen -lf` on its /etc/ssh/ssh_host_*_key.pub "
                + "files shows its keys' fingerprints."
        case .secret(let s):
            switch s.kind {
            case .password: return "It is used for this connection only and never kept."
            case .passphrase: return "\(q.host) takes the key \(s.prompt), which is locked with a passphrase."
            default:
                return [s.instruction, s.prompt.trimmingCharacters(in: .whitespaces)].filter { !$0.isEmpty }
                    .joined(separator: "\n\n")
            }
        case .installKey(let install):
            return "\(q.host) took a password. With this device's key in its ~/.ssh/authorized_keys, the next "
                + "connection asks for \(DeviceOwner.checkName) instead.\n\nKey: \(install.fingerprint)"
        case .sign, nil:
            return ""
        }
    }

    /// The question asks for something typed, shown as it is typed or hidden.
    var asksText: Bool { if case .secret = current?.kind { true } else { false } }
    var echo: Bool { if case .secret(let s) = current?.kind { s.echo } else { false } }

    var yesTitle: String {
        switch current?.kind {
        case .hostKey: "Trust and Connect"
        case .installKey: "Add Key"
        default: "Connect"
        }
    }

    var noTitle: String { if case .installKey = current?.kind { "Not Now" } else { "Cancel" } }
}
