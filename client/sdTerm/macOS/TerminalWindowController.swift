//
//  @file        TerminalWindowController.swift
//  @description One terminal tab on the Mac — an AppKit window in the system's window tabs — holding a tree of panes
//               split side by side or stacked, each a shell (Docs/DESIGN.md §6.1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Windows are AppKit's, not SwiftUI's WindowGroup: they give sdTerm the first responder, tabbing and restoration
//  directly (DESIGN.md §6.1). Every window shares one tabbing identifier, so New Tab and the tab bar's + put a new shell
//  beside it.
//
//  sdterm's rules (sdterm.md §2.3), with the tree's own in Layout's PaneTree: New Tab and a split start in the folder of
//  the pane in use (its shell's last OSC 7) — or, from a shell on a host, on the same host, over the same connection
//  (Docs/DESIGN.md §5.2); a split goes beside that pane; the pane that closes gives the keyboard to
//  the one before it; a shell that exits with 0 closes its pane, the tab with its last pane; any other end keeps the
//  pane, with a line saying why. The window is titled after the pane in use.
//
//  Closing a pane or a tab hangs its shells up, as closing a Terminal window does; quitting the app does not — the
//  shells stay in their keepers for the next launch (DESIGN.md §5.1). AppDelegate.isTerminating tells the two apart.
//
//  Every change — a split, a closed pane, the pane in use, a divider, the window's frame — asks TerminalWindows to
//  save the layout (Layout's SavedLayout).
//

import AppKit
import Layout
import Observation
import SwiftUI
import TerminalKit

@MainActor
final class TerminalWindowController: NSWindowController, NSWindowDelegate {
    let tab: TabModel
    private(set) var handles: [UInt64: TerminalHandle]
    let session: TerminalSession
    /// Find's state for this tab's panes.
    let find = TerminalFind()
    private unowned let windows: TerminalWindows
    /// Told when a pane is looked at.
    weak var attention: Attention?
    /// The mark on this window's tab: a dot while a pane wants the user, a smaller one while a program works.
    private let mark = NSImageView()

    init(tree: PaneTree<UInt64>, focus: UInt64, handles: [UInt64: TerminalHandle], session: TerminalSession,
         settings: TerminalSettingsStore, windows: TerminalWindows) {
        self.tab = TabModel(tree: tree, focus: focus)
        self.handles = handles
        self.session = session
        self.windows = windows
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 480),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "sdTerm.terminal"
        window.minSize = NSSize(width: 280, height: 160)
        window.title = "sdTerm"
        super.init(window: window)
        window.delegate = self
        find.terminals = { [weak self] in
            guard let self else { return [] }
            return self.tab.tree.leaves.compactMap { self.handles[$0]?.model }
        }
        find.showTerminal = { [weak self] id in self?.tab.requestFocus(id.rawValue) }
        window.contentView = NSHostingView(rootView: TabContent(controller: self).environment(settings))
        window.tab.accessoryView = mark
        followTitle()
        followMarks()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// The pane in use.
    var focused: TerminalHandle? { handles[tab.focus] }

    // MARK: Panes

    func handle(_ id: UInt64) -> TerminalHandle? { handles[id] }

    /// A new shell beside the pane in use: in its folder, or on its host.
    func split(along axis: SplitAxis) {
        let new = if let destination = focused?.destination {
            session.openHost(destination)
        } else {
            session.openLocal(directory: focused.flatMap { $0.directory.isEmpty ? nil : $0.directory })
        }
        handles[new.id] = new
        tab.tree = tab.tree.splitting(tab.focus, with: new.id, along: axis)
        tab.requestFocus(new.id)
        changed()
    }

    /// Closes pane `id`, hanging its shell up; the tab closes with its last pane.
    func closePane(_ id: UInt64) {
        guard let handle = handles[id] else { return }
        let neighbour = tab.tree.neighbour(of: id)
        guard let rest = tab.tree.removing(id), let neighbour else {
            window?.performClose(nil)
            return
        }
        session.close(handle)
        handles[id] = nil
        tab.tree = rest
        if tab.focus == id { tab.requestFocus(neighbour) }
        changed()
    }

    /// The divider of the split at `path` moved.
    func resize(at path: [Int], to fractions: [Double]) {
        tab.tree = tab.tree.resizing(at: path, to: fractions)
        changed()
    }

    /// The pane `id` took the keyboard.
    func paneTookKeyboard(_ id: UInt64) {
        if window?.isKeyWindow == true, let handle = handles[id] { attention?.seen(handle) }
        guard tab.focus != id else { return }
        tab.focus = id
        followTitle()
        changed()
    }

    /// Forgets the key trusted for the host of pane `id`, which presented another, after the user agrees; then
    /// connects again, so the new key is asked about.
    func forgetHostKey(_ id: UInt64) {
        guard let handle = handles[id], let changed = handle.hostKeyChanged, let window else { return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = "Forget the key trusted for \(handle.hostLabel)?"
        alert.informativeText = "\(handle.hostLabel) presented a different key:\n\(changed.fingerprint)\n\ninstead of the one "
            + "trusted:\n\(changed.trustedFingerprint)\n\nForget the old key only if you know why it changed — the host "
            + "was reinstalled, say. Someone between you and the host would present a different key too."
        alert.addButton(withTitle: "Forget and Reconnect")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.session.forgetHostKey(changed.host)
            self.takeBack(id)
        }
    }

    /// Opens pane `id` again on its host, which restarted: a new shell in its saved folder, with what resumes its
    /// coding agent typed in, run only with Return (sdterm.md §2.3).
    func reopen(_ id: UInt64) {
        guard let old = handles[id], let destination = old.destination else { return }
        let directory = old.savedDirectory.isEmpty ? old.directory : old.savedDirectory
        let fresh = session.openHost(destination, directory: directory.isEmpty ? nil : directory)
        session.typeAtFirstPrompt(fresh, old.savedResume)
        session.close(old)
        handles[id] = nil
        handles[fresh.id] = fresh
        tab.tree = tab.tree.replacing(id, with: fresh.id)
        if tab.focus == id { tab.requestFocus(fresh.id) }
        changed()
    }

    /// Attaches pane `id` again to its shell, which another device took over — or connects again to its host.
    func takeBack(_ id: UInt64) {
        guard let old = handles[id], let fresh = session.reattach(old) else { return }
        handles[id] = nil
        handles[fresh.id] = fresh
        tab.tree = tab.tree.replacing(id, with: fresh.id)
        if tab.focus == id { tab.requestFocus(fresh.id) }
        changed()
    }

    /// Asks for the layout to be saved, and keeps the title the pane in use's.
    func changed() {
        followTitle()
        windows.changed()
    }

    /// Keeps the window's title the tab's: the user's name for it, else its pane in use's (TabModel.title).
    private func followTitle() {
        guard let handle = focused else { return }
        withObservationTracking {
            window?.title = tab.title(focused: handle)
            _ = handle.keeperID // a shell's keeper becomes known after it opens, and the layout names it
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.focused === handle else { return }
                    self.changed()
                }
            }
        }
    }

    /// Keeps the tab's mark: the accent dot while a pane wants the user (sdterm's waiting mark, DESIGN.md §6.1), a grey
    /// one while a program says it works.
    private func followMarks() {
        withObservationTracking {
            let panes = tab.tree.leaves.compactMap { handles[$0] }
            let waiting = panes.contains { $0.attention.waiting }
            let busy = panes.contains { $0.attention.busy }
            if waiting || busy {
                let image = NSImage(systemSymbolName: "circle.fill",
                                    accessibilityDescription: waiting ? "Waiting" : "Working")
                mark.image = image?.withSymbolConfiguration(.init(pointSize: waiting ? 8 : 6, weight: .regular))
                mark.contentTintColor = waiting ? .controlAccentColor : .secondaryLabelColor
                mark.isHidden = false
            } else {
                mark.isHidden = true
            }
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followMarks() } }
        }
    }

    // MARK: Menu actions (through the responder chain)

    @objc func splitLeftAndRight(_ sender: Any?) { split(along: .horizontal) }

    @objc func splitTopAndBottom(_ sender: Any?) { split(along: .vertical) }

    @objc func closePaneInUse(_ sender: Any?) { closePane(tab.focus) }

    /// Rename Tab…: the user's name for this tab, kept whatever runs in it; an empty one names it after its pane again.
    @objc func renameTab(_ sender: Any?) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = "Rename Tab"
        alert.informativeText = "Leave it empty to name the tab after what runs in it."
        let field = NSTextField(string: tab.name)
        field.placeholderString = TabModel.automaticTitle(focused)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Rename")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { [weak self] response in
            MainActor.assumeIsolated {
                guard response == .alertFirstButtonReturn, let self else { return }
                self.tab.name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
                self.changed()
            }
        }
    }

    /// Closes every tab of this window (Close Window); the window's close button closes one.
    @objc func closeWindowGroup(_ sender: Any?) {
        for window in window?.tabbedWindows ?? [window].compactMap({ $0 }) {
            window.performClose(nil)
        }
    }

    /// New Tab, and the tab bar's +: a new shell in the folder of the pane in use — or on its host — in a tab beside
    /// this one.
    override func newWindowForTab(_ sender: Any?) {
        if let destination = focused?.destination {
            windows.openHost(destination, besides: window)
            return
        }
        let directory = focused.flatMap { $0.directory.isEmpty ? nil : $0.directory }
        windows.openNew(directory: directory, besides: window)
    }

    // MARK: Window

    func windowWillClose(_ notification: Notification) {
        if !AppDelegate.isTerminating {
            for handle in handles.values { session.close(handle) }
        }
        windows.closed(self)
    }

    func windowDidMove(_ notification: Notification) { windows.changed() }

    func windowDidResize(_ notification: Notification) { windows.changed() }

    func windowDidBecomeKey(_ notification: Notification) {
        if let focused { attention?.seen(focused) }
        windows.changed()
    }
}

/// A tab's content: its panes, each wired to the controller.
private struct TabContent: View {
    let controller: TerminalWindowController

    var body: some View {
        let tab = controller.tab
        PaneSplitView(tree: tab.tree, resize: { controller.resize(at: $0, to: $1) }) { id in
            if let handle = controller.handle(id) {
                PaneContent(handle: handle, session: controller.session, find: controller.find,
                            focusRequest: tab.focusRequests[id] ?? 0,
                            focusChanged: { took in if took { controller.paneTookKeyboard(id) } },
                            takeBack: { controller.takeBack(id) },
                            forgetHostKey: { controller.forgetHostKey(id) },
                            reopen: { controller.reopen(id) })
            }
        }
    }
}
