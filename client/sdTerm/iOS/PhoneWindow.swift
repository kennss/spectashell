//
//  @file        PhoneWindow.swift
//  @description The iPhone's window (Docs/design/05-WINDOWS.md §1, 04-APP.md §4; design README §6, ROUND3.md §9, §11):
//               a tab bar of Hosts, Snippets and Settings — Settings with its Connections (Keys, Known Hosts, Port
//               Forwarding, History) and Help — and over it the terminal, one pane at a time (PhoneTerminal), and the
//               tab switcher (PhoneSwitcher).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The window is the iPad's (WindowModel), shown another way: WindowView keeps the dialogs, the pickers, connecting and
//  everything the panes ask, and hands this layout what it needs (PhoneWindowActions). The terminal is drawn over the
//  tab bar rather than presented, so the dialogs WindowView presents (a password, a host key) still come up over it,
//  and the tabs keep their place and their pushed pages while a terminal is in front.
//
//  The tab in front and Settings' pushed pages are the window's (`phoneTab`, `settingsPath`), set by
//  WindowModel.showPage, so a port forwarded from a pane or Edit Snippets… opens the right page here as on the iPad.
//

import Hosts
import Layout
import SDCoreBridge
import Snippets
import SwiftUI
import TerminalKit

/// What the iPhone layout asks of its window (WindowView).
struct PhoneWindowActions {
    /// Connect to a host in a new tab (asking about keeping shells the first time).
    let connect: (SCDestination) -> Void
    /// Show a shell open here, or take one kept elsewhere into a new tab.
    let openRunning: (RunningShell) -> Void
    /// Connect a shell open here whose link is lost again, in its pane.
    let reconnect: (RunningShell) -> Void
    /// Open a console (02-CONNECTIONS.md §6) in a new tab.
    let openConsole: (SavedHost) -> Void
    /// Open another device's desk of several shells (05-WINDOWS.md §1), whole: the iPhone shows its panes one at a time.
    let openDesk: (ArrangedDesk, DeskRoom?) -> Void
    /// A new tab on the host of the pane in use, else Hosts.
    let newTab: () -> Void
    /// The pane for a terminal of a tab, wired as the iPad wires it.
    let pane: (TerminalHandle, WindowTab) -> PaneContent
    /// The pane for a page beside a shell of a tab (05-WINDOWS.md §2).
    let page: (WebPage, WindowTab) -> PagePane
}

struct PhoneWindow<Menu: View>: View {
    @Environment(AppModel.self) private var app
    @Environment(TerminalSettingsStore.self) private var settings
    @Bindable var model: WindowModel
    let actions: PhoneWindowActions
    /// The terminal's ⋯ menu (WindowView's).
    @ViewBuilder var menu: () -> Menu
    @State private var snippetSearch = ""
    @State private var knownSearch = ""
    @State private var historySearch = ""
    @State private var helpSearch = ""
    @State private var filesSearch = ""

    var body: some View {
        ZStack {
            tabs
            if !model.hostsInFront, let tab = model.currentTab {
                PhoneTerminal(model: model, tab: tab, actions: actions, menu: menu)
                    .transition(.move(edge: .trailing))
                    .zIndex(1)
            }
            if model.showsSwitcher {
                PhoneSwitcher(model: model, newTab: actions.newTab)
                    .transition(.move(edge: .bottom))
                    .zIndex(2)
            }
        }
        .animation(.snappy(duration: 0.28), value: model.hostsInFront)
        .animation(.snappy(duration: 0.28), value: model.showsSwitcher)
        // The switcher's last tab closed: there is nothing left to switch between.
        .onChange(of: model.tabs.isEmpty) { _, empty in if empty { model.showsSwitcher = false } }
    }

    private var tabs: some View {
        TabView(selection: $model.phoneTab) {
            Tab(PhoneTab.hosts.title, systemImage: "server.rack", value: PhoneTab.hosts) {
                NavigationStack {
                    PhoneHostsView(connect: app.connect, running: app.running, session: app.session,
                                   actions: HostsActions(connect: actions.connect, openRunning: actions.openRunning,
                                                         reconnect: actions.reconnect, openConsole: actions.openConsole,
                                                         openDesk: actions.openDesk))
                    // The notices, as the iPad's and the Mac's tab strips have them: a pushed notification's words
                    // are read here (08-PUSH.md §6).
                    .toolbar {
                        ToolbarItem(placement: .topBarTrailing) {
                            NoticesButton(attention: app.attention, size: 28, textSize: 15)
                        }
                    }
                }
            }
            // The panes waiting for the user (README §6's mark on Hosts, as the tab bar's own badge).
            .badge(waitingCount)
            Tab(PhoneTab.files.title, systemImage: "arrow.up.arrow.down", value: PhoneTab.files) {
                NavigationStack {
                    FilesView(model: model.files, connect: app.connect, search: $filesSearch)
                }
            }
            Tab(PhoneTab.snippets.title, systemImage: "curlybraces", value: PhoneTab.snippets) {
                NavigationStack {
                    SnippetsView(snippets: app.snippets, connect: app.connect, syncing: app.sync.isSyncing,
                                 search: $snippetSearch)
                }
            }
            Tab(PhoneTab.settings.title, systemImage: "gearshape", value: PhoneTab.settings) {
                NavigationStack(path: $model.settingsPath) {
                    SettingsView(store: settings, sync: app.sync, triggers: app.triggers) { connections }
                        .navigationTitle(PhoneTab.settings.title)
                        .navigationBarTitleDisplayMode(.large)
                        .navigationDestination(for: SidebarDestination.self) { page in connectionPage(page) }
                }
            }
        }
        .tint(SD.tint)
    }

    /// The panes of this window waiting for the user.
    private var waitingCount: Int {
        model.tabs.reduce(0) { $0 + $1.handles.values.filter { $0.attention.waiting }.count }
    }

    // MARK: Settings' Connections

    /// Keys, Known Hosts, Port Forwarding and History, which the iPad's sidebar holds (ROUND3.md §9).
    private var connections: some View {
        Section("Connections") {
            connectionRow(.keys, detail: "")
            connectionRow(.knownHosts, detail: app.connect.trustedKeys.isEmpty ? "" : String(app.connect.trustedKeys.count))
            connectionRow(.forwarding, detail: app.forwards.runningCount == 0 ? "" : "\(app.forwards.runningCount) running")
            connectionRow(.history, detail: "")
            // Help, which the iPad's sidebar has at its foot (2026-10-27).
            connectionRow(.help, detail: "")
        }
    }

    private func connectionRow(_ page: SidebarDestination, detail: String) -> some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.tintSoft)
                    .frame(width: 30, height: 30)
                    .overlay(Image(systemName: page.symbol).font(.system(size: 14, weight: .medium))
                        .foregroundStyle(SD.tint))
                Text(page.title)
                Spacer(minLength: 8)
                if !detail.isEmpty { Text(detail).foregroundStyle(SD.sub) }
            }
        }
        .accessibilityIdentifier("settings.\(page.title)")
    }

    @ViewBuilder private func connectionPage(_ page: SidebarDestination) -> some View {
        switch page {
        case .keys:
            KeysView(identity: app.session.identity, session: app.session, records: app.keyRecords, connect: app.connect)
        case .knownHosts:
            KnownHostsView(session: app.session, connect: app.connect, sync: app.sync, records: app.keyRecords,
                           search: $knownSearch)
        case .forwarding:
            PortForwardingView(forwards: app.forwards, connect: app.connect)
        case .history:
            HistoryView(history: app.history, connect: app.connect, search: $historySearch, paneInUse: { model.focused }) { command, pane in
                app.session.send(Snippet(text: command, pressReturn: true), to: pane, run: true)
                model.show(pane)
            }
        case .help:
            HelpView(navigation: model.help, search: $helpSearch)
        case .hosts, .running, .files, .snippets:
            // Tabs of their own, never pushed here.
            EmptyView()
        }
    }
}

/// The iPhone's tab bar (design README §6, ROUND3.md §9): Hosts (Running is its section), SFTP (the file manager),
/// Snippets, and Settings, whose Connections section holds Keys, Known Hosts, Port Forwarding and History.
enum PhoneTab: Hashable {
    case hosts, files, snippets, settings

    /// The tab that shows a sidebar page.
    init(_ destination: SidebarDestination) {
        switch destination {
        case .hosts, .running: self = .hosts
        case .files: self = .files
        case .snippets: self = .snippets
        case .forwarding, .keys, .knownHosts, .history, .help: self = .settings
        }
    }

    var title: String {
        switch self {
        case .hosts: "Hosts"
        case .files: "SFTP"
        case .snippets: "Snippets"
        case .settings: "Settings"
        }
    }
}
