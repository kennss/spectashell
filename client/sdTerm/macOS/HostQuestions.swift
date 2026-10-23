//
//  @file        HostQuestions.swift
//  @description What a connection asks the user, on the Mac (Docs/DESIGN.md §5.2): a host key never seen, a password, a
//               key's passphrase, a host's prompt (a one-time code), and whether to put this Mac's key on a host that
//               took a password — each a sheet on the window of the pane connecting, one at a time.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  A question the core withdraws (its pane was closed, its connection stopped) closes its sheet, or leaves the queue
//  unasked. Nothing typed is kept: it goes to the core in the answer and the field is gone with its alert.
//

import AppKit
import SDCoreBridge

@MainActor
final class HostQuestions {
    /// The window of the pane that asks; nil: the question has no window, and its alert stands alone.
    var window: (TerminalHandle?) -> NSWindow? = { _ in nil }
    /// Sends an answer to the core.
    var answer: (UInt64, (inout SCAnswer) -> Void) -> Void = { _, _ in }

    private var queue: [(question: SCQuestion, handle: TerminalHandle?)] = []
    private var showing: (id: UInt64, alert: NSAlert, window: NSWindow?)?

    func ask(_ question: SCQuestion, for handle: TerminalHandle?) {
        queue.append((question, handle))
        showNext()
    }

    func withdraw(_ id: UInt64) {
        queue.removeAll { $0.question.id == id }
        guard let showing, showing.id == id else { return }
        if let window = showing.window {
            window.endSheet(showing.alert.window, returnCode: .abort)
        } else {
            NSApp.abortModal()
        }
    }

    private func showNext() {
        guard showing == nil, !queue.isEmpty else { return }
        let (question, handle) = queue.removeFirst()
        let (alert, field) = Self.alert(for: question)
        let window = self.window(handle)
        showing = (question.id, alert, window)
        let done: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard let self else { return }
            self.showing = nil
            if response != .abort { self.reply(to: question, response: response, text: field?.stringValue ?? "") }
            self.showNext()
        }
        if let window {
            alert.beginSheetModal(for: window, completionHandler: done)
        } else {
            NSApp.activate()
            done(alert.runModal())
        }
        if let field { alert.window.makeFirstResponder(field) }
    }

    private func reply(to question: SCQuestion, response: NSApplication.ModalResponse, text: String) {
        let first = response == .alertFirstButtonReturn
        switch question.kind {
        case .hostKey:
            answer(question.id) { first ? ($0.yes = true) : ($0.cancel = true) }
        case .secret:
            answer(question.id) { first ? ($0.text = text) : ($0.cancel = true) }
        case .installKey:
            answer(question.id) { $0.yes = first }
        case .sign, nil:
            break
        }
    }

    /// The alert for a question, and its text field when it asks for something typed.
    private static func alert(for question: SCQuestion) -> (NSAlert, NSTextField?) {
        let alert = NSAlert()
        var field: NSTextField?
        switch question.kind {
        case .hostKey(let key):
            alert.messageText = "Trust \(question.host)?"
            alert.informativeText = "sdTerm has not connected to \(question.host) before. It presents this "
                + "\(keyName(key.algorithm)) key:\n\n\(key.fingerprint)\n\nTrust it if it is the host's own: on the host, "
                + "`ssh-keygen -lf` on its /etc/ssh/ssh_host_*_key.pub files shows its keys' fingerprints."
            alert.addButton(withTitle: "Trust and Connect")
            alert.addButton(withTitle: "Cancel")
        case .secret(let secret):
            switch secret.kind {
            case .password:
                alert.messageText = "Password for \(question.host)"
                alert.informativeText = "It is used for this connection only and never kept."
            case .passphrase:
                alert.messageText = "Passphrase for \((secret.prompt as NSString).lastPathComponent)"
                alert.informativeText = "\(question.host) takes the key \(secret.prompt), which is locked with a "
                    + "passphrase."
            default:
                alert.messageText = secret.name.isEmpty ? question.host : secret.name
                let prompt = secret.prompt.trimmingCharacters(in: .whitespaces)
                alert.informativeText = [secret.instruction, prompt].filter { !$0.isEmpty }.joined(separator: "\n\n")
            }
            let input = secret.echo ? NSTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
                : NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 280, height: 24))
            alert.accessoryView = input
            field = input
            alert.addButton(withTitle: "Connect")
            alert.addButton(withTitle: "Cancel")
        case .installKey(let install):
            alert.messageText = "Add this Mac's key to \(question.host)?"
            alert.informativeText = "\(question.host) took a password. With this Mac's key in its "
                + "~/.ssh/authorized_keys, the next connection asks for \(DeviceOwner.checkName) instead.\n\n"
                + "Key: \(install.fingerprint)"
            alert.addButton(withTitle: "Add Key")
            alert.addButton(withTitle: "Not Now")
        case .sign, nil:
            break
        }
        return (alert, field)
    }

    private static func keyName(_ algorithm: String) -> String {
        switch algorithm {
        case "ssh-ed25519": "Ed25519"
        case "ssh-rsa": "RSA"
        case let a where a.hasPrefix("ecdsa-"): "ECDSA"
        default: algorithm
        }
    }
}
