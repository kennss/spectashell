//
//  @file        TerminalWindowController.swift
//  @description One terminal window on the Mac: an AppKit window holding a terminal's pane, titled after the program's
//               title, in the system's window tabs (Docs/DESIGN.md §6.1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Windows are AppKit's, not SwiftUI's WindowGroup: they give sdTerm the first responder, tabbing and restoration
//  directly (DESIGN.md §6.1). Every window shares one tabbing identifier, so New Tab (Command-T) and the tab bar's +
//  put a new shell beside it; it starts in the folder of the shell it was opened from.
//
//  Closing a window hangs its shell up, as closing a Terminal window does; quitting the app does not — the shells stay
//  in their keepers for the next launch (DESIGN.md §5.1). AppDelegate.isTerminating tells the two apart.
//
//  M0 holds one terminal per window; splits come with M1.
//

import AppKit
import Observation
import SwiftUI
import TerminalKit

@MainActor
final class TerminalWindowController: NSWindowController, NSWindowDelegate {
    private(set) var handle: TerminalHandle
    private let session: TerminalSession
    private let find = TerminalFind()
    /// Asked to open a window beside this one (New Tab), and told when this one closed.
    private let windows: TerminalWindows

    init(handle: TerminalHandle, session: TerminalSession, windows: TerminalWindows) {
        self.handle = handle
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
        find.terminals = { [weak self] in self.map { [$0.handle.model] } ?? [] }
        show(handle)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Shows handle's pane in this window, in place of what it showed.
    private func show(_ handle: TerminalHandle) {
        self.handle = handle
        let content = PaneContent(handle: handle, session: session, find: find) { [weak self] in
            self?.takeBack()
        }
        window?.contentView = NSHostingView(rootView: content)
        followTitle()
    }

    /// Keeps the window's title the program's (OSC 0/2), else the shell's folder.
    private func followTitle() {
        let handle = self.handle
        withObservationTracking {
            let title = handle.title.isEmpty ? (handle.directory as NSString).lastPathComponent : handle.title
            window?.title = title.isEmpty ? "sdTerm" : title
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.handle === handle else { return }
                    self.followTitle()
                }
            }
        }
    }

    private func takeBack() {
        if let fresh = session.reattach(handle) { show(fresh) }
    }

    /// New Tab, and the tab bar's +: a new shell in this shell's folder, in a tab beside this window.
    override func newWindowForTab(_ sender: Any?) {
        windows.openNew(directory: handle.directory.isEmpty ? nil : handle.directory, besides: window)
    }

    func windowWillClose(_ notification: Notification) {
        if !AppDelegate.isTerminating {
            session.close(handle)
        }
        windows.closed(self)
    }
}

/// Opens terminal windows, and keeps their controllers alive while they are open.
@MainActor
final class TerminalWindows {
    private let session: TerminalSession
    private var controllers: [TerminalWindowController] = []

    init(session: TerminalSession) {
        self.session = session
    }

    var isEmpty: Bool { controllers.isEmpty }

    /// A window for a new local shell in `directory` (nil: home), tabbed beside `window` when given.
    func openNew(directory: String? = nil, besides window: NSWindow? = nil) {
        show(session.openLocal(directory: directory), besides: window)
    }

    /// A window for a shell left in its keeper.
    func openKept(_ keeperID: String) {
        show(session.openLocal(adopt: keeperID), besides: nil)
    }

    /// Closes the window of a terminal whose program exited normally.
    func finished(_ handle: TerminalHandle) {
        controllers.first { $0.handle === handle }?.window?.performClose(nil)
    }

    func closed(_ controller: TerminalWindowController) {
        controllers.removeAll { $0 === controller }
    }

    private func show(_ handle: TerminalHandle, besides window: NSWindow?) {
        let controller = TerminalWindowController(handle: handle, session: session, windows: self)
        controllers.append(controller)
        if let window, let new = controller.window {
            window.addTabbedWindow(new, ordered: .above)
            new.makeKeyAndOrderFront(nil)
        } else {
            controller.window?.center()
            controller.showWindow(nil)
        }
    }
}
