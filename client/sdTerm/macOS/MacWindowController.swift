//
//  @file        MacWindowController.swift
//  @description One Mac window (Docs/design/05-WINDOWS.md §1): an AppKit window holding its tabs as the iPad's window
//               does (WindowModel) — the sidebar's page first, then the terminal tabs, in a strip of the app's own in
//               the title bar's row (WindowTabStrip) — with the sidebar, the page or the tab's panes, and the
//               terminal's right-hand panel as the split view's inspector.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-11-13
//
//  Replaces the system's window tabs (Kennt, 2026-10-25: a title row over a row of full-width tabs was cluttered beside
//  Termius's one row and the iPad's strip). The window is MacChrome.tabbedWindow: an empty toolbar makes its title bar
//  52 points high, the iPad's strip, with the traffic lights in the middle, and the strip lies in that row; the title
//  is not drawn. Nothing goes in the toolbar — its items sit on glass and do not fill the row — and the system's tab
//  bar cannot be hidden while a window has two tabs. The window's title is still set, for the Window menu and Mission
//  Control.
//  The sidebar's and the content's SwiftUI takes no safe area from the title bar (MacChrome.split's `underTitlebar`):
//  with it, a page's scroll view reached up under the strip, and its scroll edge backdrop covered the strip and the
//  sidebar's header (seen in the window's views, 2026-10-25). In full screen the toolbar hides with the menu bar
//  (MacChrome.fullScreenOptions), or its window covers the strip, and the empty toolbar is hidden, so the title bar
//  that comes down is a plain one.
//
//  The rules of panes and tabs are WindowModel's. Closing the window hangs its shells up, as closing a tab does, after
//  the user agrees when it holds a shell; quitting the app leaves them to their keepers (AppDelegate.isTerminating).
//  Command-W closes the pane in use; on the page, with no tab open, the window.
//
//  The window's SwiftUI views hold this controller, which holds them through the window and `split`. Closed, the window
//  lets go of its content (letGoOfContent), or neither it nor the controller was ever freed (MacWindowsTests,
//  2026-10-26: a closed window stayed in the app's window list).
//
//  The sidebar's toggle is in its header, beside the traffic lights, and first in the strip while it is closed, as the
//  iPad's; the right-hand panel's toggle is the strip's last, while a terminal tab is in front.
//

import AppKit
import Hosts
import Layout
import Observation
import SDCoreBridge
import Snippets
import SwiftUI
import TerminalKit

/// What a Mac window's views read that its controller sets.
@MainActor @Observable
final class MacWindowState {
    /// The sidebar is collapsed.
    var sidebarHidden = false
    /// The width the traffic lights take at the window's leading edge, which the strip leaves free while the sidebar is
    /// collapsed: past the zoom button, with a gap.
    var trafficLightsWidth: CGFloat = 78
}

@MainActor
final class MacWindowController: NSWindowController, NSWindowDelegate {
    let model: WindowModel
    let state = MacWindowState()
    let context: MacContext
    let settings: TerminalSettingsStore
    private unowned let windows: MacWindows
    /// Told when a pane is looked at; its notices are under the strip's bell.
    private(set) weak var attention: Attention?
    private var split: NSSplitViewController?
    private var observations: [NSKeyValueObservation] = []
    /// The user agreed to close the window and its shells.
    private var closeAgreed = false


    init(model: WindowModel, windows: MacWindows, context: MacContext, settings: TerminalSettingsStore,
         attention: Attention?) {
        self.model = model
        self.attention = attention
        self.windows = windows
        self.context = context
        self.settings = settings
        let window = MacChrome.tabbedWindow()
        super.init(window: window)
        window.delegate = self
        let content = NSHostingController(rootView: MacWindowContent(controller: self).modifier(TeamInvitationAlert())
            .modifier(DeviceKeyFailureAlert(records: context.records))
            .environment(settings).environment(context.sync).environment(context.push).tint(SD.tint))
        let panel = NSHostingController(rootView: MacSidePanel(controller: self).tint(SD.tint))
        let split = MacChrome.split(sidebar: MacWindowSidebar(controller: self), content: content, collapsed: false,
                                    inspector: panel, inspectorOpen: false, underTitlebar: true)
        self.split = split
        MacChrome.install(split, in: window, size: NSSize(width: 1100, height: 720))
        followSplit()
        followTitle()
        followPanel()
        followTrafficLights()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// The terminal in use of the tab in front.
    var focused: TerminalHandle? { model.focused }

    // MARK: Sidebar and panel

    func toggleSidebar() { split?.toggleSidebar(nil) }

    /// Opens the sidebar (the app opens on Hosts with it open).
    func openSidebar() { split?.splitViewItems.first?.isCollapsed = false }

    /// The right-hand panel, opened or closed; it shows beside a terminal tab only.
    func togglePanel() {
        model.panelOpen.toggle()
    }

    /// Keeps `state.sidebarHidden` the split view's, for the strip and the sidebar's header.
    private func followSplit() {
        guard let side = split?.splitViewItems.first else { return }
        state.sidebarHidden = side.isCollapsed
        observations.append(side.observe(\.isCollapsed, options: [.new]) { [weak self] _, change in
            let collapsed = change.newValue ?? false
            MainActor.assumeIsolated { self?.state.sidebarHidden = collapsed }
        })
        if let inspector = split?.splitViewItems.last, inspector.behavior == .inspector {
            observations.append(inspector.observe(\.isCollapsed, options: [.new]) { [weak self] _, change in
                // The panel closed with its own toggle (View ▸ Show Side Panel) is closed for the model too.
                let collapsed = change.newValue ?? true
                MainActor.assumeIsolated {
                    guard let self, !self.model.hostsInFront, self.model.panelOpen == collapsed else { return }
                    self.model.panelOpen = !collapsed
                }
            })
        }
    }

    /// The panel shows while a terminal tab is in front and the user opened it.
    private func followPanel() {
        withObservationTracking {
            let open = model.panelOpen && !model.hostsInFront
            if let inspector = split?.splitViewItems.last, inspector.behavior == .inspector,
               inspector.isCollapsed == open {
                inspector.animator().isCollapsed = !open
            }
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followPanel() } }
        }
    }

    // MARK: Traffic lights

    /// Keeps `state.trafficLightsWidth` where the traffic lights end, which the strip leaves free while the sidebar is
    /// collapsed; none in full screen, where they are not in the window.
    private func followTrafficLights() {
        guard let window, let width = MacChrome.trafficLightsWidth(of: window) else { return }
        if state.trafficLightsWidth != width { state.trafficLightsWidth = width }
    }

    // MARK: Title

    /// The window's title — not drawn, for the Window menu and Mission Control — the page's or the tab in front's,
    /// with a dot while a tab waits for the user (04-APP.md §5).
    private func followTitle() {
        withObservationTracking {
            let title = if model.hostsInFront { model.page.title }
                else if let tab = model.currentTab { model.title(of: tab) } else { AppName.shown }
            let waiting = model.tabs.contains(where: model.isWaiting)
            window?.title = waiting ? "● " + title : title
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followTitle() } }
        }
    }

    // MARK: Panes

    /// The host of a pane as the user names it.
    func hostName(of handle: TerminalHandle) -> String { model.hostName(of: handle) }

    /// Forgets the key trusted for the host of pane `id`, which presented another, after the user agrees; then
    /// connects again, so the new key is asked about.
    func forgetHostKey(_ id: UInt64) {
        guard let handle = model.allHandles.first(where: { $0.id == id }), let changed = handle.hostKeyChanged,
              let window else { return }
        let confirm = Dialogs.forgetConfirm(host: changed.host) { [weak self] in
            self?.model.forgetHostKeyAndReconnect(id)
        }
        MacDialog.show(Dialogs.keyChanged(changed) { [weak window] in
            // The first sheet closes before its action runs, so the second can take its place.
            DispatchQueue.main.async { MainActor.assumeIsolated { _ = MacDialog.show(confirm, on: window) } }
        }, on: window)
    }

    /// Rename Tab…: the user's name for a tab, kept whatever runs in it; Clear Name names it after its pane again.
    func rename(_ tab: WindowTab) {
        guard let window else { return }
        MacDialog.show(Dialogs.renameTab(name: tab.tab.name, automatic: model.automaticTitle(tab)) { [weak self] name in
            self?.model.rename(tab, to: name)
        }, on: window)
    }

    /// Send File to Host…: files picked in an open panel go to the host of the pane in use, into the user's Downloads
    /// there, and their paths are typed in the pane, as a drop does (HostFiles, 03-FILES.md §1).
    func sendFile() {
        guard let window, let handle = model.focused, model.canSend else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.prompt = "Send"
        panel.message = "Choose files to send to \(model.hostName(of: handle))"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let self else { return }
            HostFiles.upload(HostFiles.stage(picked: panel.urls), to: handle, session: self.context.session)
        }
    }

    /// Find…: the find bar of the pane in use, which holds the keyboard.
    func find() { NSApp.sendAction(TerminalAction.find.selector, to: nil, from: nil) }

    /// New Tab: on the host of the pane in use, else a local shell in its folder; from the page, a local shell at home.
    func newTab() {
        if model.hostsInFront { model.openLocal() } else { model.newTab() }
    }

    // MARK: Menu actions (through the responder chain)

    @objc func splitLeftAndRight(_ sender: Any?) { model.split(along: .horizontal) }

    @objc func splitTopAndBottom(_ sender: Any?) { model.split(along: .vertical) }

    @objc func equalizeSplits(_ sender: Any?) { model.equalizeSplits() }

    @objc func toggleZoomPane(_ sender: Any?) { model.toggleZoom() }

    @objc func openLocation(_ sender: Any?) { model.openLocation() }

    /// New Tab (Command-T): a shell as a tab of the pane in use (2026-10-29); with no desk in front, a new desk.
    @objc func newTabInPane(_ sender: Any?) {
        if model.hostsInFront || model.tabs.isEmpty { newTab() } else { model.newTabInPane() }
    }

    /// Select Next Tab and Select Previous Tab (Control-Tab, Control-Shift-Tab): round the pane in use's tabs.
    @objc func showNextPaneTab(_ sender: Any?) { model.showNeighbourTab(1) }

    @objc func showPreviousPaneTab(_ sender: Any?) { model.showNeighbourTab(-1) }

    /// Command-1 … 9: the desk of that number.
    @objc func selectDesk(_ sender: Any?) {
        guard let item = sender as? NSMenuItem, model.tabs.indices.contains(item.tag) else { return }
        model.selectTab(item.tag)
    }

    /// Command-W: the tab in use of its pane, the pane with its last; on the page, the window when it holds no desk.
    @objc func closePaneInUse(_ sender: Any?) {
        if !model.hostsInFront {
            model.closePaneInUse()
        } else if model.tabs.isEmpty {
            window?.performClose(nil)
        } else {
            NSSound.beep()
        }
    }

    /// Option-Command-W: the desk in front.
    @objc func closeTabInFront(_ sender: Any?) {
        guard !model.hostsInFront else { return }
        model.closeTab(at: model.selected)
    }

    /// End Shell: the shell of the pane in use, which another device started and Close would leave running.
    @objc func endShellInUse(_ sender: Any?) { model.endShellInUse() }

    /// Shift-Command-W: the window, with its tabs.
    @objc func closeWindowGroup(_ sender: Any?) { window?.performClose(nil) }

    @objc func renameTab(_ sender: Any?) {
        if let tab = model.currentTab, !model.hostsInFront { rename(tab) }
    }

    override func newWindowForTab(_ sender: Any?) { newTab() }

    /// The next desk, the page counting as the first (Shift-Command-]).
    @objc func showNextTab(_ sender: Any?) { model.selectNextTab(1) }

    @objc func showPreviousTab(_ sender: Any?) { model.selectNextTab(-1) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(toggleZoomPane(_:)) {
            item.title = model.isZoomed ? "Show All Panes" : "Zoom Pane"
        }
        return switch item.action {
        case #selector(splitLeftAndRight(_:)), #selector(splitTopAndBottom(_:)), #selector(renameTab(_:)),
             #selector(closeTabInFront(_:)):
            !model.hostsInFront
        case #selector(showNextTab(_:)), #selector(showPreviousTab(_:)):
            !model.tabs.isEmpty
        case #selector(showNextPaneTab(_:)), #selector(showPreviousPaneTab(_:)):
            !model.hostsInFront && (model.currentTab.map { $0.tab.tabs(of: $0.tab.focus).count > 1 } ?? false)
        case #selector(selectDesk(_:)):
            model.tabs.indices.contains(item.tag)
        case #selector(equalizeSplits(_:)):
            model.canEqualize
        case #selector(toggleZoomPane(_:)):
            model.canZoom
        case #selector(openLocation(_:)):
            model.canOpenWeb
        case #selector(endShellInUse(_:)):
            model.shellToEndInUse != nil
        default:
            true
        }
    }

    // MARK: Window

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if AppDelegate.isTerminating || closeAgreed || model.tabs.isEmpty { return true }
        let count = model.tabs.count
        let alert = NSAlert()
        alert.messageText = "Close this window?"
        // As closing each desk does (TerminalSession.dismiss): a shell another device started runs on.
        alert.informativeText = (count == 1 ? "Its desk's shells end, as closing the desk ends them."
            : "Its \(count) desks' shells end, as closing each desk ends them.")
            + " Shells another device started keep running."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: sender) { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            self.closeAgreed = true
            self.window?.performClose(nil)
        }
        return false
    }

    func windowWillClose(_ notification: Notification) {
        if AppDelegate.isTerminating {
            model.leavePages()
        } else {
            model.closeAll()
        }
        windows.closed(self)
        letGoOfContent()
    }

    /// Lets go of the window's content, whose views hold this controller: the cycle is broken, and the closed window
    /// and its controller are freed.
    private func letGoOfContent() {
        observations.removeAll()
        split = nil
        window?.contentViewController = nil
    }

    func windowDidMove(_ notification: Notification) { windows.changed() }

    func windowDidResize(_ notification: Notification) { windows.changed() }

    func window(_ window: NSWindow, willUseFullScreenPresentationOptions proposedOptions: NSApplication.PresentationOptions = [])
        -> NSApplication.PresentationOptions {
        MacChrome.fullScreenOptions(proposedOptions)
    }

    /// The empty toolbar only makes the windowed title bar the strip's 52-point row; in full screen the strip is not in
    /// the title bar, which slides down with the menu bar, and with the toolbar it came down 66 points tall (Kennt,
    /// 2026-11-13: "too thick", beside Terminal's). Hidden there, it is a plain title bar's height; it is shown again
    /// once the window is out, when AppKit has given back the title bar (set as it leaves, it was undone).
    func windowWillEnterFullScreen(_ notification: Notification) { window?.toolbar?.isVisible = false }

    func windowDidEnterFullScreen(_ notification: Notification) { followTrafficLights() }

    func windowDidExitFullScreen(_ notification: Notification) {
        window?.toolbar?.isVisible = true
        followTrafficLights()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let focused = model.focusedInView { attention?.seen(focused) }
        windows.becameKey(self)
        windows.changed()
    }
}

/// A window's content: the strip in the title bar's row, then the page or the tab in front's panes.
private struct MacWindowContent: View {
    let controller: MacWindowController

    var body: some View {
        let model = controller.model
        let state = controller.state
        VStack(spacing: 0) {
            WindowTabStrip(model: model, metrics: .mac, sidebarHidden: state.sidebarHidden,
                           toggleSidebar: controller.toggleSidebar,
                           leadingInset: state.trafficLightsWidth,
                           showsPanelToggle: true, panelOpen: model.panelOpen, togglePanel: controller.togglePanel,
                           rename: controller.rename, newTab: controller.newTab, attention: controller.attention) {
                PaneMenu(model: model, rename: controller.rename, sendFile: controller.sendFile, find: controller.find)
            }
            if model.hostsInFront {
                MacPage(controller: controller)
            } else if let tab = model.currentTab {
                MacPanes(controller: controller, tab: tab).id(tab.id)
            }
        }
        .background(SD.win)
    }
}

/// The page shown: the sidebar's, with the window's search and the app's actions.
private struct MacPage: View {
    let controller: MacWindowController

    var body: some View {
        let context = controller.context
        @Bindable var model = controller.model
        let window = controller.window
        switch model.page {
        case .snippets:
            SnippetsView(snippets: context.snippets, connect: context.connect, syncing: context.sync?.isSyncing ?? false,
                         search: $model.search)
        case .files:
            FilesPage(panes: model.filesPanes, connect: context.connect, search: $model.search)
        case .forwarding:
            PortForwardingView(forwards: context.forwards, connect: context.connect)
        case .keys:
            KeysView(identity: context.session.identity, session: context.session, records: context.records,
                     connect: context.connect)
        case .knownHosts:
            KnownHostsView(session: context.session, connect: context.connect, sync: context.sync,
                           records: context.records, search: $model.search)
        case .history:
            HistoryView(history: context.history, connect: context.connect, search: $model.search,
                        paneInUse: context.paneInUse) { command, pane in
                context.session.send(Snippet(text: command, pressReturn: true), to: pane, run: true)
                context.showPane(pane)
            }
        case .help:
            HelpView(navigation: model.help, search: $model.search)
        default:
            HostsView(model: context.connect, running: context.running, session: context.session,
                      actions: HostsActions(connect: { context.connectTo($0, window) },
                                            openRunning: { context.openRunning($0, window) },
                                            reconnect: { context.reconnectRunning($0) },
                                            openConsole: { context.openConsole($0, window) },
                                            openDesk: { context.openDesk($0, $1, window) }),
                      search: $model.search)
        }
    }
}

/// A tab's panes, each wired to the window.
private struct MacPanes: View {
    let controller: MacWindowController
    let tab: WindowTab

    var body: some View {
        let model = controller.model
        let context = controller.context
        PaneSplitView(tree: tab.tab.shownTree, resize: { model.resize(tab, at: $0, to: $1) }) { pane in
            PaneStack(model: model, tab: tab, shown: pane) {
                switch pane {
                case .terminal(let id):
                    if let handle = tab.handles[id] {
                        PaneContent(handle: handle, session: context.session, find: model.find, look: model.look(of: handle),
                                    focusRequest: tab.tab.focusRequests[pane] ?? 0,
                                    focusChanged: { took in if took { model.paneTookKeyboard(pane, in: tab) } },
                                    takeBack: { model.takeBack(id) },
                                    watch: { model.watch(id) },
                                    forgetHostKey: { controller.forgetHostKey(id) },
                                    reopen: { model.reopen(id) },
                                    hostName: model.hostName(of: handle),
                                    forwardPort: { port in context.forwardPort(port, of: handle, window: controller.window) },
                                    openPage: { port, path in model.openPage(port: port, path: path, beside: handle, in: tab) },
                                    openWeb: context.settings.webLinksBeside
                                        ? { url in model.openWeb(url, beside: handle, in: tab) } : nil)
                    }
                case .page(let id):
                    if let page = tab.tab.pages[id] {
                        PagePane(page: page, focusRequest: tab.tab.focusRequests[pane] ?? 0,
                                 tookFocus: { model.paneTookKeyboard(pane, in: tab) },
                                 retry: { context.pages.retry(page) },
                                 openInBrowser: { NSWorkspace.shared.open($0) },
                                 close: { model.close(pane) })
                    }
                }
            }
        }
    }
}

/// The right-hand panel, about the pane in use of the tab in front.
private struct MacSidePanel: View {
    let controller: MacWindowController

    var body: some View {
        @Bindable var model = controller.model
        let context = controller.context
        let handle = model.hostsInFront ? nil : model.focused
        TerminalSidePanel(handle: handle, session: context.session, snippets: context.snippets,
                          connect: context.connect, history: context.history, segment: $model.panelSegment,
                          forwardPort: { port in
                              guard let handle else { return }
                              context.forwardPort(port, of: handle, window: controller.window)
                          })
    }
}

/// The window's sidebar: the page shown selected while it is in front; its header holds its toggle, beside the
/// traffic lights, as the iPad's header does.
private struct MacWindowSidebar: View {
    let controller: MacWindowController

    var body: some View {
        let model = controller.model
        let context = controller.context
        AppSidebar(hostCount: context.connect.book.hosts.count + context.connect.configHostsApart.count,
                   running: context.running, snippetCount: context.snippets.book.snippets.count,
                   knownHostCount: context.connect.trustedKeys.count, forwardCount: context.forwards.runningCount,
                   selection: model.hostsInFront ? model.page : nil, sync: context.sync,
                   open: { model.showPage($0) }, openSettings: context.openSettings, collapse: controller.toggleSidebar,
                   files: model.files, connect: context.connect,
                   openPlace: { path in
                       model.showPage(.files)
                       model.files.go(to: path)
                   })
        .background(SD.side)
    }
}

