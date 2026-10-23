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
//  Around the panes (design ROUND3.md §1.1, MacChrome.swift): the sidebar, collapsed at first; the right-hand panel
//  (TerminalSidePanel: snippets, history and info of the pane in use) as the window's inspector, closed at first; and
//  the toolbar with the tab's title and a subtitle saying where the pane in use runs ("keeper on gpu-box · ~/comfy"),
//  "+" (New Tab) and the panel's toggle. The tab shows the host's tile before its title.
//

import AppKit
import Hosts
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
    let context: MacContext
    private var toolbarDelegate: WindowToolbar?

    init(tree: PaneTree<UInt64>, focus: UInt64, handles: [UInt64: TerminalHandle], session: TerminalSession,
         settings: TerminalSettingsStore, windows: TerminalWindows, context: MacContext) {
        self.tab = TabModel(tree: tree, focus: focus)
        self.handles = handles
        self.session = session
        self.windows = windows
        self.context = context
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 480),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.toolbarStyle = .unified
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "sdTerm.terminal"
        window.minSize = NSSize(width: 280, height: 160)
        window.title = AppName.shown
        super.init(window: window)
        window.delegate = self
        find.terminals = { [weak self] in
            guard let self else { return [] }
            return self.tab.tree.leaves.compactMap { self.handles[$0]?.model }
        }
        find.showTerminal = { [weak self] id in self?.tab.requestFocus(id.rawValue) }
        let panes = NSHostingController(rootView: TabContent(controller: self).environment(settings).tint(SD.tint))
        let panel = NSHostingController(rootView: SidePanelContent(controller: self, context: context).tint(SD.tint))
        window.contentViewController = MacChrome.split(sidebar: MacSidebar(context: context, window: window),
                                                       content: panes, collapsed: true, inspector: panel)
        window.setContentSize(NSSize(width: 740, height: 480))
        let toolbar = WindowToolbar(id: "sdTerm.terminal", showsSearch: false, showsInspector: true, addHelp: "New Tab",
                                    onAdd: { [weak self] in self?.newWindowForTab(nil) })
        toolbarDelegate = toolbar
        window.toolbar = toolbar.toolbar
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
        let confirm = Dialogs.forgetConfirm(host: changed.host) { [weak self] in
            self?.session.forgetHostKey(changed.host)
            self?.takeBack(id)
        }
        MacDialog.show(Dialogs.keyChanged(changed) { [weak window] in
            // The first sheet closes before its action runs, so the second can take its place.
            DispatchQueue.main.async { MainActor.assumeIsolated { MacDialog.show(confirm, on: window) } }
        }, on: window)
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

    /// Keeps the window's title the tab's — the user's name for it, else its pane in use's (TabModel.title) — with the
    /// host's tile on the tab, and the subtitle saying where the pane in use runs.
    private func followTitle() {
        guard let handle = focused else { return }
        withObservationTracking {
            let title = tab.title(focused: handle, hostName: hostName(of: handle))
            window?.title = title
            let (letter, colour) = tile(of: handle)
            window?.tab.attributedTitle = TabTitle.attributed(title, letter: letter, colour: colour)
            window?.subtitle = subtitle(of: handle)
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

    /// The pane's host as the user names it: a saved host's name, else as it was connected to.
    func hostName(of handle: TerminalHandle) -> String {
        handle.destination.flatMap { context.connect.savedHost($0)?.title } ?? handle.hostLabel
    }

    /// The tile of the pane's host: a saved host's kind and colour; the Mac's for a local shell.
    private func tile(of handle: TerminalHandle) -> (String, TileColour) {
        guard let destination = handle.destination else { return ("M", .gray) }
        if let host = context.connect.savedHost(destination) {
            return (host.shownKind.letter(for: host.title), host.shownColour)
        }
        let kind = HostKind(system: handle.hostSystem) ?? .other
        return (kind.letter(for: destination.host), kind.colour)
    }

    /// "keeper on gpu-box · ~/comfy", "gpu-box · ~/comfy", "this Mac · ~/sdTerm".
    private func subtitle(of handle: TerminalHandle) -> String {
        var place = "this Mac"
        if let destination = handle.destination {
            let name = context.connect.savedHost(destination)?.title ?? handle.hostLabel
            place = handle.keeperID.isEmpty ? name : "keeper on \(name)"
        }
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        if !folder.isEmpty { place += " · " + handle.tilde(folder) }
        return place
    }

    /// Keeps the tab's status dot (ROUND3.md §1.1, 7 pt): amber while a pane waits for the user (DESIGN.md §6.5), tint
    /// while a shell runs in a keeper, faint for an idle local shell.
    private func followMarks() {
        withObservationTracking {
            let panes = tab.tree.leaves.compactMap { handles[$0] }
            let waiting = panes.contains { $0.attention.waiting }
            let kept = panes.contains { !$0.keeperID.isEmpty && $0.state == .running }
            let colour: SDToken = waiting ? SDToken(dark: SD.amberDark, light: SD.amberLight)
                : kept ? SDToken(dark: SD.tintDark, light: SD.tintLight)
                : SDToken(dark: SDRGB(0x6e737c), light: SDRGB(0x8e8e93))
            let image = NSImage(systemSymbolName: "circle.fill", accessibilityDescription: waiting ? "Waiting" : "Running")
            mark.image = image?.withSymbolConfiguration(.init(pointSize: 7, weight: .regular))
            mark.contentTintColor = colour.platform
            mark.isHidden = panes.isEmpty
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followMarks() } }
        }
    }

    // MARK: Menu actions (through the responder chain)

    @objc func splitLeftAndRight(_ sender: Any?) { split(along: .horizontal) }

    @objc func splitTopAndBottom(_ sender: Any?) { split(along: .vertical) }

    @objc func closePaneInUse(_ sender: Any?) { closePane(tab.focus) }

    /// Rename Tab…: the user's name for this tab, kept whatever runs in it; Clear Name names it after its pane again.
    @objc func renameTab(_ sender: Any?) {
        guard let window else { return }
        let automatic = TabModel.automaticTitle(focused, hostName: focused.map(hostName(of:)) ?? "")
        MacDialog.show(Dialogs.renameTab(name: tab.name, automatic: automatic) { [weak self] name in
            guard let self else { return }
            self.tab.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            self.changed()
        }, on: window)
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
        windows.becameKey(self)
        windows.changed()
    }
}

/// The right-hand panel, about the pane in use.
private struct SidePanelContent: View {
    let controller: TerminalWindowController
    let context: MacContext
    @State private var segment = SidePanelSegment.snippets

    var body: some View {
        let focus = controller.tab.focus
        let handle = controller.handle(focus)
        TerminalSidePanel(handle: handle, session: controller.session, snippets: context.snippets,
                          connect: context.connect, history: context.history, segment: $segment,
                          forwardPort: { port in
                              guard let handle else { return }
                              context.forwardPort(port, of: handle, window: controller.window)
                          })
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
                            reopen: { controller.reopen(id) },
                            hostName: controller.hostName(of: handle),
                            forwardPort: { port in
                                controller.context.forwardPort(port, of: handle, window: controller.window)
                            })
            }
        }
    }
}
