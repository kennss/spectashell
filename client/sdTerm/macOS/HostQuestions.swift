//
//  @file        HostQuestions.swift
//  @description What a connection asks the user, on the Mac (Docs/design/02-CONNECTIONS.md §2): a host key never seen,
//               a password, a key's passphrase, a host's prompt (a one-time code), and whether to put this Mac's key on
//               a host that took a password — each a sheet on the window of the pane connecting, one at a time.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Each is sdTerm's dialog (Dialogs.swift, design ROUND3.md §7). A question the core withdraws (its pane was closed,
//  its connection stopped) closes its sheet, or leaves the queue unasked. Nothing typed is kept: it goes to the core in
//  the answer and the field is gone with its dialog.
//

import AppKit
import Hosts
import SDCoreBridge

@MainActor
final class HostQuestions {
    /// The window of the pane that asks; nil: the question has no window, and its dialog stands alone.
    var window: (TerminalHandle?) -> NSWindow? = { _ in nil }
    /// The tile of the host a pane is on, for the dialogs that show it.
    var tile: (TerminalHandle?) -> TileLook = { _ in .kind(.other, HostKind.other.colour) }
    /// Sends an answer to the core.
    var answer: (UInt64, (inout SCAnswer) -> Void) -> Void = { _, _ in }

    private var queue: [(question: SCQuestion, handle: TerminalHandle?)] = []
    private var showing: (id: UInt64, dialog: MacDialog)?

    func ask(_ question: SCQuestion, for handle: TerminalHandle?) {
        queue.append((question, handle))
        showNext()
    }

    func withdraw(_ id: UInt64) {
        queue.removeAll { $0.question.id == id }
        guard let showing, showing.id == id else { return }
        showing.dialog.close()
    }

    private func showNext() {
        guard showing == nil, !queue.isEmpty else { return }
        let (question, handle) = queue.removeFirst()
        guard let content = Dialogs.question(question, tile: tile(handle), answer: { [weak self] id, fill in
            self?.answer(id, fill)
        }) else {
            showNext()
            return
        }
        let dialog = MacDialog.show(content, on: window(handle))
        dialog.onClose = { [weak self] in
            guard let self, self.showing?.id == question.id else { return }
            self.showing = nil
            DispatchQueue.main.async { MainActor.assumeIsolated { self.showNext() } }
        }
        showing = (question.id, dialog)
    }
}
