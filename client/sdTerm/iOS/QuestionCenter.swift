//
//  @file        QuestionCenter.swift
//  @description What connections ask the user, on the iPad and iPhone (Docs/design/02-CONNECTIONS.md §2): a host key
//               never seen, a password, a key's passphrase, a host's prompt (a one-time code), and whether to put this
//               device's key on a host that took a password — one at a time, as sdTerm's dialog in the window of the
//               pane connecting.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The dialogs and their words are Dialogs.swift's, the Mac's too (HostQuestions.swift). A question the core withdraws
//  (its pane closed) leaves at once. What is typed goes to the core in the answer and is dropped with the dialog.
//

import Foundation
import Hosts
import Observation
import SDCoreBridge

@MainActor @Observable
final class QuestionCenter {
    /// The question shown, and the pane that asks (nil: none of a window's own).
    private(set) var current: SCQuestion?
    private(set) var asker: TerminalHandle?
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

    /// The dialog for the question shown (Dialogs.swift, design ROUND3.md §7), with the asking host's tile; answering it
    /// ends it, and the next question follows.
    func dialog(tile: TileLook) -> DialogContent? {
        guard let question = current else { return nil }
        return Dialogs.question(question, tile: tile) { [weak self] id, fill in
            guard let self else { return }
            self.answer(id, fill)
            if self.current?.id == id { self.finish() }
        }
    }

    private func finish() {
        current = nil
        asker = nil
        // The next dialog comes after this one has gone.
        DispatchQueue.main.async { MainActor.assumeIsolated { self.showNext() } }
    }

    private func showNext() {
        guard current == nil, !queue.isEmpty else { return }
        let (question, handle) = queue.removeFirst()
        asker = handle
        current = question
    }
}
