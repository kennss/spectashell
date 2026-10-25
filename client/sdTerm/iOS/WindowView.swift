//
//  @file        WindowView.swift
//  @description An iPad window, and the iPhone's through PhoneWindow (Docs/DESIGN.md §6.1, §6.4; design README §1, §3, ROUND3.md §1.4, §3): the sidebar, the
//               tab strip — the sidebar's page first (Hosts or Snippets), always there, then the terminal tabs with
//               their host's tile and status dot — and the tab in front: that page, or the tab's panes with the
//               right-hand panel beside them in landscape; the terminal's ⋯ menu; the key row's snippets; and sdTerm's
//               dialogs for what connections ask, keeping shells on a host, Rename Tab and a changed host key.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-25
//
//  Send to Host uploads files picked from Files or photos from the library into the user's Downloads on the host of
//  the pane in use, and types their paths there, as a drop does (HostFiles.swift, DESIGN.md §5.5) — on an iPad a
//  drag needs a second app on the screen. Photos come in a compatible encoding (JPEG, not HEIC), which a program on
//  the host, Claude Code among them, can read.
//
//  The sidebar is the system's split view: beside the content in landscape, over it in portrait (README §1). Its
//  toggles are sdTerm's, as the navigation bar is hidden: at the right of the sidebar's header, and first in the tab strip
//  while it is closed; a window remembers it closed (its scene storage). The iPhone, and an iPad window of compact width
//  (beside another app, or in Slide Over), take the iPhone's layout instead (PhoneWindow.swift): a tab bar, and one pane
//  at a time. An iPhone keeps it in landscape too, where the largest are of regular width.
//
//  The window's id lives in its scene storage, so iPadOS's own restoration of the scene brings its tabs back
//  (AppModel.window). The keys of the window's commands are TerminalCommands', through the focused window.
//

import Hosts
import Layout
import PhotosUI
import SDCoreBridge
import Snippets
import SwiftUI
import TerminalKit

struct WindowView: View {
    @Environment(AppModel.self) private var app
    @Environment(TerminalSettingsStore.self) private var settings
    @Environment(\.scenePhase) private var phase
    @SceneStorage("sdTerm.window") private var windowID = ""
    @State private var model: WindowModel?

    var body: some View {
        Group {
            if let model {
                WindowContent(model: model)
                    .focusedSceneValue(\.window, model)
            } else {
                Color.clear
            }
        }
        // The app's light or dark (Settings ▸ Colours), for the window and every sheet shown from it.
        .preferredColorScheme(settings.appearance.colorScheme)
        // The panes' key row in sdTerm's colours and sizes (README §4).
        .environment(\.terminalKeyRowStyle, SD.keyRowStyle(phone: UIDevice.current.userInterfaceIdiom == .phone))
        .onAppear {
            if windowID.isEmpty { windowID = UUID().uuidString }
            model = app.window(windowID)
        }
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: app.becameActive(windowID)
            case .background: app.wentAway()
            default: break
            }
        }
    }
}

private struct WindowContent: View {
    @Environment(AppModel.self) private var app
    @Environment(TerminalSettingsStore.self) private var settings
    @Environment(\.horizontalSizeClass) private var sizeClass
    /// The window's appearance, after the app's choice: the colours the core answers programs with follow it.
    @Environment(\.colorScheme) private var colorScheme
    @Bindable var model: WindowModel
    @State private var columns = NavigationSplitViewVisibility.all
    /// The sidebar was closed with its toggle: remembered per window (README §1), so the window comes back that way.
    @SceneStorage("sdTerm.sidebarClosed") private var sidebarClosed = false
    /// The window is wider than tall: the iPad in landscape, or a wide window beside another app.
    @State private var isLandscape = false
    @State private var showsSettings = false
    @State private var search = ""
    /// The dialog shown, and the question it answers when it is one.
    @State private var dialog: DialogContent?
    @State private var dialogQuestion: UInt64?
    /// Send to Host: the pane the files go to, and the pickers.
    @State private var sendTarget: TerminalHandle?
    @State private var pickingFiles = false
    @State private var pickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    /// A page beside a shell opened in Safari inside the app (its Open in Browser): Safari itself would put the app
    /// in the background and stop the forward (DESIGN.md §5.7).
    @State private var browsing: BrowsedPage?

    var body: some View {
        Group {
            if usesPhoneLayout {
                PhoneWindow(model: model, actions: PhoneWindowActions(connect: connect, openRunning: openRunning,
                                                                      newTab: newTab, pane: pane, page: page),
                            menu: { terminalMenu })
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar.toolbar(.hidden, for: .navigationBar)
                } detail: {
                    detail.toolbar(.hidden, for: .navigationBar)
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isLandscape = $0 }
        .onAppear { if sidebarClosed { columns = .detailOnly } }
        // A program asking the terminal's colours (OSC 10, 11) is told the ones the panes draw with, as on the Mac.
        .onChange(of: TerminalColorsKey(scheme: settings.colorScheme, dark: colorScheme == .dark), initial: true) {
            _, key in app.session.setColors(key.scheme.reported(dark: key.dark))
        }
        // A dialog swiped away cancels its own question (SDDialog), not whichever is shown by then; the next one comes in
        // a sheet of its own once this one has gone (DialogSheet).
        .dialogSheet(item: $dialog)
        .fullScreenCover(item: $browsing) { page in
            InAppSafari(url: page.url) { browsing = nil }.ignoresSafeArea()
        }
        .sheet(isPresented: $showsSettings) {
            NavigationStack {
                SettingsView(store: settings, sync: app.sync, triggers: app.triggers)
                    .navigationTitle("Settings")
                    .toolbar { Button("Done") { showsSettings = false } }
            }
        }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let handle = sendTarget, case .success(let urls) = result else { return }
            HostFiles.upload(HostFiles.stage(picked: urls), to: handle, session: app.session)
        }
        .photosPicker(isPresented: $pickingPhotos, selection: $photos, maxSelectionCount: 20,
                      matching: .any(of: [.images, .videos]), preferredItemEncoding: .compatible)
        .onChange(of: photos) {
            guard let handle = sendTarget, !photos.isEmpty else { return }
            let picked = photos
            photos = []
            Task { @MainActor in
                var files: [StagedFile] = []
                for item in picked {
                    if let file = try? await item.loadTransferable(type: PickedFile.self) { files.append(file.staged) }
                }
                HostFiles.upload(files, to: handle, session: app.session)
            }
        }
        .onChange(of: app.questions.current?.id, initial: true) { showQuestion() }
        .onChange(of: model.renaming?.id) {
            guard let tab = model.renaming else { return }
            model.renaming = nil
            rename(tab)
        }
        .onReceive(NotificationCenter.default.publisher(for: .sdTermNewConnection)) { note in
            if note.object as? String == model.id { model.showPage(.hosts) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .sdTermSettings)) { note in
            guard note.object as? String == model.id else { return }
            if usesPhoneLayout {
                // The iPhone's Settings is a tab of its own.
                model.showsHosts = true
                model.phoneTab = .settings
                model.settingsPath = []
            } else {
                showsSettings = true
            }
        }
    }

    // MARK: Sidebar and content

    private var sidebar: some View {
        AppSidebar(hostCount: app.connect.book.hosts.count, running: app.running,
                   snippetCount: app.snippets.book.snippets.count, knownHostCount: app.connect.trustedKeys.count,
                   forwardCount: app.forwards.runningCount,
                   selection: model.hostsInFront ? model.page : nil, sync: app.sync,
                   open: { destination in
                       model.showPage(destination)
                       if UIDevice.current.orientation.isPortrait { columns = .detailOnly }
                   },
                   openSettings: { showsSettings = true },
                   collapse: { setSidebar(open: false) },
                   files: model.files, connect: app.connect,
                   openPlace: { path in
                       model.showPage(.files)
                       model.files.go(to: path)
                       if UIDevice.current.orientation.isPortrait { columns = .detailOnly }
                   })
    }

    private var detail: some View {
        VStack(spacing: 0) {
            TabStrip(model: model, app: app, sidebarHidden: columns == .detailOnly,
                     toggleSidebar: { setSidebar(open: columns == .detailOnly) },
                     showsPanelToggle: showsPanel,
                     rename: rename, newTab: newTab, menu: { terminalMenu })
            if model.hostsInFront {
                switch model.page {
                case .snippets:
                    SnippetsView(snippets: app.snippets, connect: app.connect, syncing: app.sync.isSyncing,
                                 search: $search)
                case .files:
                    FilesPage(panes: model.filesPanes, connect: app.connect, search: $search)
                case .forwarding:
                    PortForwardingView(forwards: app.forwards, connect: app.connect)
                case .keys:
                    KeysView(identity: app.session.identity, session: app.session, records: app.keyRecords, connect: app.connect)
                case .knownHosts:
                    KnownHostsView(session: app.session, connect: app.connect, sync: app.sync, records: app.keyRecords,
                                   search: $search)
                case .history:
                    HistoryView(history: app.history, connect: app.connect, search: $search, paneInUse: { model.focused }) { command, pane in
                        app.session.send(Snippet(text: command, pressReturn: true), to: pane, run: true)
                        model.show(pane)
                    }
                default:
                    HostsView(model: app.connect, running: app.running, session: app.session,
                              actions: HostsActions(connect: connect, openRunning: openRunning), search: $search)
                }
            } else if let tab = model.currentTab {
                HStack(spacing: 0) {
                    panes(tab).id(tab.id)
                    if showsPanel && model.panelOpen {
                        TerminalSidePanel(handle: tab.focused, session: app.session, snippets: app.snippets,
                                          connect: app.connect, history: app.history, segment: $model.panelSegment,
                                          forwardPort: { port in
                                              if let handle = tab.focused { forward(port, of: handle) }
                                          })
                    }
                }
            }
        }
        .background(SD.win)
        .onChange(of: model.page) { search = "" }
    }

    /// The right-hand panel fits beside the panes: the iPad in landscape (README §3; portrait has the key row only).
    private var showsPanel: Bool {
        sizeClass == .regular && isLandscape
    }

    /// Opens or closes the sidebar with its toggles (the sidebar's header, the tab strip), and remembers it.
    private func setSidebar(open: Bool) {
        columns = open ? .all : .detailOnly
        sidebarClosed = !open
    }

    /// The iPhone's layout: on an iPhone, and in a window of compact width.
    private var usesPhoneLayout: Bool {
        UIDevice.current.userInterfaceIdiom == .phone || sizeClass == .compact
    }

    private func panes(_ tab: WindowTab) -> some View {
        PaneSplitView(tree: tab.tab.tree, resize: { model.resize(tab, at: $0, to: $1) }) { pane in
            switch pane {
            case .terminal(let id):
                if let handle = tab.handles[id] { self.pane(handle, of: tab) }
            case .page(let id):
                if let page = tab.tab.pages[id] { self.page(page, of: tab) }
            }
        }
    }

    /// A page beside a shell of a tab (DESIGN.md §6.1.1), wired to the window.
    private func page(_ page: WebPage, of tab: WindowTab) -> PagePane {
        let pane = PaneID.page(page.id)
        return PagePane(page: page, focusRequest: tab.tab.focusRequests[pane] ?? 0,
                        tookFocus: { model.paneTookKeyboard(pane, in: tab) },
                        retry: { app.pages.retry(page) },
                        openInBrowser: { browsing = BrowsedPage(url: $0) },
                        close: { model.close(pane) })
    }

    /// A terminal of a tab, wired to the window: the iPad's split view and the iPhone's single pane draw the same.
    private func pane(_ handle: TerminalHandle, of tab: WindowTab) -> PaneContent {
        let id = handle.id
        return PaneContent(handle: handle, session: app.session, find: tab.find,
                           focusRequest: tab.tab.focusRequests[.terminal(id)] ?? 0,
                           focusChanged: { took in if took { model.paneTookKeyboard(.terminal(id), in: tab) } },
                           takeBack: { model.takeBack(id) },
                           forgetHostKey: { forgetKey(id) },
                           reopen: { model.reopen(id) },
                           hostName: model.hostName(of: handle),
                           forwardPort: { port in forward(port, of: handle) },
                           openPage: { port, path in model.openPage(port: port, path: path, beside: handle, in: tab) },
                           snippetMenu: { snippetMenu(for: handle) })
    }

    /// The terminal's ⋯ menu (ROUND3.md §1.4).
    @ViewBuilder private var terminalMenu: some View {
        if let tab = model.currentTab {
            Button("Rename Tab…", systemImage: "pencil") { rename(tab) }
            Button("Send File to Host…", systemImage: "doc") { send { pickingFiles = true } }.disabled(!canSend)
            Button("Send Photo to Host…", systemImage: "photo") { send { pickingPhotos = true } }.disabled(!canSend)
            Divider()
            if !usesPhoneLayout {
                Button("Split Left and Right", systemImage: "rectangle.split.2x1") { model.split(along: .horizontal) }
                    .disabled(model.focused?.destination == nil)
                Button("Split Top and Bottom", systemImage: "rectangle.split.1x2") { model.split(along: .vertical) }
                    .disabled(model.focused?.destination == nil)
            }
            Button("Open Folder in SFTP", systemImage: "arrow.up.arrow.down") {
                if let handle = model.focused { model.openFolder(of: handle) }
            }
            .disabled(model.focused?.destination == nil)
            Button("Find…", systemImage: "magnifyingglass") {
                UIApplication.shared.sendAction(TerminalAction.find.selector, to: nil, from: nil, for: nil)
            }
            Divider()
            Button("Close Pane", systemImage: "xmark", role: .destructive) { model.closePaneInUse() }
        }
    }

    /// A port a pane's program listens on, opened here and the Port Forwarding page shown (ROUND3.md §5).
    private func forward(_ port: TKTerminalPort, of handle: TerminalHandle) {
        guard var destination = handle.destination else { return }
        destination.keeper = false
        app.forwards.start(destination, remotePort: Int(port.port), process: port.process)
        model.showPage(.forwarding)
    }

    /// The key row's { } menu: the snippets for the pane's host, each run in it; then Edit Snippets….
    private func snippetMenu(for handle: TerminalHandle) -> [TerminalMenuItem] {
        let shown = app.snippets.shown(for: handle, connect: app.connect)
        var items = shown.map { snippet in
            TerminalMenuItem(snippet.title) { app.session.send(snippet, to: handle, run: true) }
        }
        if !items.isEmpty { items.append(TerminalMenuItem.divider) }
        items.append(TerminalMenuItem("Edit Snippets…") { model.showPage(.snippets) })
        return items
    }

    // MARK: Actions

    /// Connects to a host in a new tab, asking first whether to keep its shells running (ROUND3.md §2.6).
    private func connect(_ destination: SCDestination) {
        if let keep = app.connect.keepsShells(destination) {
            var destination = destination
            destination.keeper = keep
            model.open(destination)
            return
        }
        let saved = app.connect.savedHost(destination)
        dialogQuestion = nil
        dialog = Dialogs.keepShells(host: saved?.title ?? destination.host, account: ConnectModel.key(destination),
                                    tile: tile(destination)) { keep in
            guard let keep else { return }
            app.connect.setKeepsShells(keep, destination)
            var destination = destination
            destination.keeper = keep
            model.open(destination)
        }
    }

    /// A running shell: its pane, in whichever window holds it; else taken into a new tab here.
    private func openRunning(_ shell: RunningShell) {
        if let handle = shell.handle {
            if let window = app.windows.values.first(where: { $0.holds(handle) }) { window.show(handle) }
        } else if var destination = shell.destination, let kept = shell.kept {
            destination.keeper = true
            model.adopt(destination, kept, hostBoot: shell.hostBoot)
        }
    }

    /// "+": a new tab on the host of the pane in use, else Hosts.
    private func newTab() {
        if !model.hostsInFront, model.newTabOnSameHost() { return }
        model.showPage(.hosts)
    }

    private func rename(_ tab: WindowTab) {
        dialogQuestion = nil
        dialog = Dialogs.renameTab(name: tab.tab.name, automatic: model.automaticTitle(tab)) { name in
            model.rename(tab, to: name)
        }
    }

    private func forgetKey(_ id: UInt64) {
        guard let handle = model.tabs.lazy.compactMap({ $0.handles[id] }).first, let changed = handle.hostKeyChanged
        else { return }
        dialogQuestion = nil
        dialog = Dialogs.keyChanged(changed) {
            // The first dialog has gone before its action runs; the confirmation follows it.
            DispatchQueue.main.async {
                dialog = Dialogs.forgetConfirm(host: changed.host) { model.forgetHostKeyAndReconnect(id) }
            }
        }
    }

    /// Shows the question in front when it is this window's (its pane asks, or no window holds the pane and this one is
    /// active), and takes a withdrawn one away.
    private func showQuestion() {
        guard let question = app.questions.current else {
            if dialogQuestion != nil {
                dialog = nil
                dialogQuestion = nil
            }
            return
        }
        guard questionIsMine, dialogQuestion != question.id else { return }
        guard let content = app.questions.dialog(tile: tile(app.questions.asker?.destination)) else { return }
        dialogQuestion = question.id
        dialog = content
    }

    private var questionIsMine: Bool {
        if let asker = app.questions.asker, app.windows.values.contains(where: { $0.holds(asker) }) {
            return model.holds(asker)
        }
        return app.activeWindow == model.id
    }

    private func tile(_ destination: SCDestination?) -> TileLook {
        guard let destination else { return .kind(.other, HostKind.other.colour) }
        return app.connect.look(of: destination)
    }

    /// Whether the pane in use is a running shell on a host, which files can be sent to.
    private var canSend: Bool {
        guard let handle = model.focused, handle.isRemote else { return false }
        return handle.state == .running
    }

    /// Opens a picker for the pane in use.
    private func send(_ pick: () -> Void) {
        sendTarget = model.focused
        pick()
    }
}

/// The tab strip (README §1): the sidebar toggle when the sidebar is hidden, the sidebar's page (Hosts or Snippets),
/// then a pill per terminal tab — its host's tile, its title, its status dot — then "+", and at the right the terminal's
/// ⋯ menu and, in landscape, the right-hand panel's toggle (tint while open).
private struct TabStrip<Menu: View>: View {
    @Bindable var model: WindowModel
    let app: AppModel
    let sidebarHidden: Bool
    let toggleSidebar: () -> Void
    let showsPanelToggle: Bool
    let rename: (WindowTab) -> Void
    let newTab: () -> Void
    @ViewBuilder var menu: () -> Menu

    var body: some View {
        HStack(spacing: 6) {
            if sidebarHidden {
                Button(action: toggleSidebar) {
                    Image(systemName: "sidebar.left").font(.system(size: 17)).foregroundStyle(SD.tint)
                        .frame(width: 38, height: 34)
                }
                .buttonStyle(.plain)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // A page's name is short and fixed ("Port Forwarding"): it takes its own width, on one line.
                    pill(selected: model.hostsInFront, maxWidth: nil) {
                        Image(systemName: model.page.symbol).font(.system(size: 12)).foregroundStyle(SD.sub)
                        Text(model.page.title).lineLimit(1)
                    }
                    .onTapGesture { model.showsHosts = true }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("tab.page")
                    ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                        pill(selected: !model.hostsInFront && index == model.selected, maxWidth: 210) {
                            HostTile(look: model.tile(of: tab), size: 18, radius: 5)
                            Text(model.title(of: tab)).lineLimit(1)
                            TabMarkView(marks: model.marks(of: tab))
                        }
                        .onTapGesture { model.selectTab(index) }
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("tab.\(index)")
                        .contextMenu {
                            Button("Rename Tab…", systemImage: "pencil") { rename(tab) }
                            Button("Close Tab", systemImage: "xmark", role: .destructive) { model.closeTab(at: index) }
                            if model.tabs.count > 1 {
                                Button("Close Other Tabs", role: .destructive) {
                                    for other in model.tabs.indices.reversed() where other != index { model.closeTab(at: other) }
                                }
                            }
                        }
                    }
                    Button(action: newTab) {
                        Image(systemName: "plus").font(.system(size: 15, weight: .medium)).foregroundStyle(SD.sub)
                            .frame(width: 34, height: 34)
                    }
                    .buttonStyle(.plain)
                }
            }
            if !model.hostsInFront {
                SwiftUI.Menu { menu() } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold)).foregroundStyle(SD.sub)
                        .frame(width: 38, height: 34)
                }
                if showsPanelToggle {
                    Button { model.panelOpen.toggle() } label: {
                        Image(systemName: "sidebar.right").font(.system(size: 17))
                            .foregroundStyle(model.panelOpen ? SD.tint : SD.sub)
                            .frame(width: 38, height: 34)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(model.panelOpen ? "Hide Side Panel" : "Show Side Panel")
                    .accessibilityIdentifier("tab.panel")
                }
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 52)
        .background(SD.win)
        .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    private func pill(selected: Bool, maxWidth: CGFloat?, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 7) { content() }
            .font(.system(size: 14))
            .foregroundStyle(selected ? SD.text : SD.sub)
            .padding(.horizontal, 12)
            .frame(maxWidth: maxWidth, minHeight: 36)
            .fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? SD.sel : .clear))
            .contentShape(Rectangle())
    }

}

extension Notification.Name {
    /// Shows Hosts in the window whose id is the notification's object (New Connection's key).
    static let sdTermNewConnection = Notification.Name("sdTerm.newConnection")
    static let sdTermSettings = Notification.Name("sdTerm.settings")
}

extension FocusedValues {
    /// The window in front, for the keyboard's commands.
    @Entry var window: WindowModel?
}

/// What the colours the core answers with depend on: the scheme, and whether the window is dark.
private struct TerminalColorsKey: Equatable {
    let scheme: TerminalColorScheme
    let dark: Bool
}
