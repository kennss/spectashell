//
//  @file        HostsWindowController.swift
//  @description The Hosts tab on the Mac (design README §2, ROUND3.md §1.1, §3.1): an ordinary window in the system's
//               tab group, with the sidebar open, and the sidebar's pages — the Hosts view (Hosts, Running) and the
//               snippet library — with the toolbar's search and "+" (New Host, New Snippet) for the page shown.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
//
//  There is one: the sidebar's rows, and ⇧⌘K, bring it to the front of the tab group they are asked from, on the page
//  they name, adding it there when it is not open. It closes like any other tab, and is not saved with the layout (it
//  holds no shell). Its title is the page's.
//

import AppKit
import SDCoreBridge
import Snippets
import SwiftUI

/// What the Hosts tab's view reads that its toolbar and sidebar set.
@MainActor @Observable
final class HostsWindowState {
    /// The page shown: Hosts (Running is its section), or Snippets.
    var page = SidebarDestination.hosts
    var search = ""
    var newHostRequest = 0
    var newSnippetRequest = 0
    var newForwardRequest = 0
    /// The window's file manager (the SFTP page): one pane or two (DESIGN.md §5.6.1).
    let filesPanes: FilesPanes
    /// The pane in focus, which the sidebar's places and the subtitle are of.
    var files: FilesModel { filesPanes.focused }

    init(session: TerminalSession) {
        filesPanes = FilesPanes(session: session)
    }
}

@MainActor
final class HostsWindowController: NSWindowController, NSWindowDelegate {
    let state: HostsWindowState
    private let context: MacContext
    private var toolbarDelegate: WindowToolbar?
    /// The page the toolbar was last set for.
    private var shownPage: SidebarDestination?
    var onClose: () -> Void = {}

    init(context: MacContext) {
        self.context = context
        state = HostsWindowState(session: context.session)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "sdTerm.terminal"
        window.minSize = NSSize(width: 560, height: 360)
        window.title = "Hosts"
        window.toolbarStyle = .unified
        super.init(window: window)
        window.delegate = self
        let state = state
        let content = NSHostingController(rootView: HostsContent(context: context, state: state, window: window).tint(SD.tint))
        MacChrome.install(MacChrome.split(sidebar: HostsSidebar(context: context, state: state, window: window),
                                          content: content, collapsed: false),
                          in: window, size: NSSize(width: 1100, height: 720))
        // The pages' own headers search and add, as on the iPad (Kennt, 2026-10-25): the toolbar has the sidebar's toggle.
        let toolbar = WindowToolbar(id: "sdTerm.hosts", showsSearch: false, showsAdd: false, addHelp: "New Host",
                                    onAdd: { [state] in
                                        switch state.page {
                                        case .snippets: state.newSnippetRequest += 1
                                        case .forwarding: state.newForwardRequest += 1
                                        default: state.newHostRequest += 1
                                        }
                                    },
                                    onSearch: { [state] in state.search = $0 })
        toolbarDelegate = toolbar
        window.toolbar = toolbar.toolbar
        followPage()
    }

    /// Opens the sidebar. A window's tabs share their sidebar's state, as the Finder's do: the Hosts tab added beside a
    /// terminal tab restored with its sidebar closed took the closed state (HostsSidebarTests), so the app, opening on
    /// Hosts, opens it once Hosts has joined its tabs.
    func openSidebar() {
        (window?.contentViewController as? NSSplitViewController)?.splitViewItems.first?.isCollapsed = false
    }

    /// Shows a sidebar page.
    func show(_ page: SidebarDestination) {
        state.page = page.page
    }

    /// The window's title, toolbar and subtitle follow the page shown.
    private func followPage() {
        withObservationTracking {
            let page = state.page
            window?.title = page.title
            window?.tab.attributedTitle = TabTitle.attributed(page.title, look: nil)
            let add = switch page {
            case .snippets: "New Snippet"
            case .forwarding: "New Forward"
            case .keys, .knownHosts, .history, .files: ""
            default: "New Host"
            }
            if toolbarDelegate?.addHelp != add || shownPage != page {
                shownPage = page
                toolbarDelegate?.addHelp = add
                toolbarDelegate?.setSearches(page != .keys)
                toolbarDelegate?.clearSearch()
                state.search = ""
            }
            switch page {
            case .snippets:
                let count = context.snippets.book.snippets.count
                window?.subtitle = "\(count) snippet\(count == 1 ? "" : "s")"
            case .forwarding:
                let count = context.forwards.runningCount
                window?.subtitle = "\(count) running here"
            case .keys:
                window?.subtitle = "This device's key, and yours"
            case .knownHosts:
                let count = context.connect.trustedKeys.count
                window?.subtitle = "\(count) trusted host key\(count == 1 ? "" : "s")"
            case .history:
                let count = context.history.records.count
                window?.subtitle = "\(count) command\(count == 1 ? "" : "s") · kept on this Mac for 30 days"
            case .files:
                window?.subtitle = state.files.destination == nil ? "Choose a place"
                    : "\(state.files.hostName) · \(state.files.shownPath)"
            default:
                let hosts = context.connect.book.hosts.count + context.connect.configHostsApart.count
                let shells = context.running.shells.count
                window?.subtitle = "\(hosts) host\(hosts == 1 ? "" : "s") · \(shells) shell\(shells == 1 ? "" : "s") running"
            }
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.followPage() } }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    func windowWillClose(_ notification: Notification) { onClose() }
}

/// The page shown, with the window's toolbar state and the app's actions.
private struct HostsContent: View {
    let context: MacContext
    @Bindable var state: HostsWindowState
    weak var window: NSWindow?

    var body: some View {
        // The terminal's settings for every page, not one: the SFTP page's text viewer reads them, and opening it
        // without them ended the app (the Mac, 2026-10-24: only the Hosts page had them).
        page.environment(context.settings)
    }

    @ViewBuilder private var page: some View {
        switch state.page {
        case .snippets:
            SnippetsView(snippets: context.snippets, connect: context.connect, syncing: context.sync?.isSyncing ?? false,
                         search: $state.search, newSnippetRequest: state.newSnippetRequest)
        case .files:
            FilesPage(panes: state.filesPanes, connect: context.connect, search: $state.search)
        case .forwarding:
            PortForwardingView(forwards: context.forwards, connect: context.connect,
                               newForwardRequest: state.newForwardRequest)
        case .keys:
            KeysView(identity: context.session.identity, session: context.session, records: context.records, connect: context.connect)
        case .knownHosts:
            KnownHostsView(session: context.session, connect: context.connect, sync: context.sync,
                           records: context.records, search: $state.search)
        case .history:
            HistoryView(history: context.history, connect: context.connect, search: $state.search,
                        paneInUse: context.paneInUse) { command, pane in
                context.session.send(Snippet(text: command, pressReturn: true), to: pane, run: true)
                context.showPane(pane)
            }
        default:
            HostsView(model: context.connect, running: context.running, session: context.session,
                      actions: HostsActions(connect: { context.connectTo($0, window) },
                                            openRunning: { context.openRunning($0, window) }),
                      search: $state.search, newHostRequest: state.newHostRequest)
        }
    }
}

/// The Hosts tab's sidebar, its row the page shown.
private struct HostsSidebar: View {
    let context: MacContext
    let state: HostsWindowState
    weak var window: NSWindow?

    var body: some View {
        MacSidebar(context: context, window: window, selection: state.page, files: state.files) { path in
            state.page = .files
            state.files.go(to: path)
        }
    }
}
