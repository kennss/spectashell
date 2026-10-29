//
//  @file        SnippetsMenu.swift
//  @description The Mac's Snippets menu (sdterm.md §2.12, Docs/design/04-APP.md §3): the snippets for the host of the
//               pane in use, the first nine with Control-Option-1 … 9, each sent to that pane as a paste with Return
//               when it says so; then Edit Snippets…, which opens the library.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  A key equivalent is matched against the items a menu holds when the key is pressed, so the items are kept current
//  rather than made when the menu opens: they are made again when the snippets change, another window comes to the
//  front, or the front window's pane in use changes (its host decides which snippets show).
//

import AppKit
import Observation
import Snippets

@MainActor
final class SnippetsMenu: NSObject {
    let menu = NSMenu(title: "Snippets")
    private let snippets: SnippetsModel
    private let connect: ConnectModel
    private let session: TerminalSession
    private let showLibrary: () -> Void
    private weak var front: MacWindowController?
    /// Each rebuild's; a change seen by an earlier one's tracking is ignored, so only one tracking runs at a time.
    private var generation = 0

    init(snippets: SnippetsModel, connect: ConnectModel, session: TerminalSession, showLibrary: @escaping () -> Void) {
        self.snippets = snippets
        self.connect = connect
        self.session = session
        self.showLibrary = showLibrary
        super.init()
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) {
            [weak self] note in
            // Read on the main queue, where the observer runs (queue: .main).
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                let controller = window?.windowController as? MacWindowController
                // Another window in front (Settings): no pane, so nothing to send to.
                guard let self else { return }
                self.front = controller
                self.rebuild()
            }
        }
        rebuild()
    }

    /// The pane in use of the window in front, while a terminal tab is in front there.
    private var paneInUse: TerminalHandle? {
        guard let front, !front.model.hostsInFront else { return nil }
        return front.focused
    }

    /// Makes the items again, and again whenever what they show changes.
    private func rebuild() {
        generation += 1
        let current = generation
        withObservationTracking {
            fill()
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.generation == current else { return }
                    self.rebuild()
                }
            }
        }
    }

    private func fill() {
        menu.removeAllItems()
        let handle = paneInUse
        let shown = snippets.shown(for: handle, connect: connect)
        for (index, snippet) in shown.enumerated() {
            let item = NSMenuItem(title: snippet.title, action: #selector(run(_:)), keyEquivalent: index < 9 ? "\(index + 1)" : "")
            item.keyEquivalentModifierMask = [.control, .option]
            item.target = self
            item.representedObject = snippet.id
            item.toolTip = snippet.text
            item.isEnabled = handle != nil
            menu.addItem(item)
        }
        if !shown.isEmpty { menu.addItem(.separator()) }
        let edit = NSMenuItem(title: "Edit Snippets…", action: #selector(edit(_:)), keyEquivalent: "")
        edit.target = self
        menu.addItem(edit)
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? UUID, let snippet = snippets.book[id],
              let handle = paneInUse else { return }
        session.send(snippet, to: handle, run: true)
    }

    @objc private func edit(_ sender: Any?) {
        showLibrary()
    }
}
