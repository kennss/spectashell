//
//  @file        WindowView.swift
//  @description An iPad window, and the iPhone's through PhoneWindow (Docs/design/05-WINDOWS.md §1, 04-APP.md §4;
//               design README §1, §3, ROUND3.md §1.4, §3): the sidebar, the tab strip (WindowTabStrip, the Mac's too) —
//               the sidebar's page first (Hosts or Snippets), always there, then the terminal tabs with their host's
//               tile and status dot — and the tab in front: that page, or the tab's panes with the right-hand panel
//               beside them in landscape; the terminal's ⋯ menu; the key row's snippets; and sdTerm's dialogs for what
//               connections ask, keeping shells on a host, Rename Tab and a changed host key.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-02
//
//  Send to Host uploads files picked from Files or photos from the library into the user's Downloads on the host of
//  the pane in use, and types their paths there, as a drop does (HostFiles.swift, 03-FILES.md §1) — on an iPad a
//  drag needs a second app on the screen. Photos come in a compatible encoding (JPEG, not HEIC), which a program on
//  the host, Claude Code among them, can read.
//
//  The sidebar is the system's split view: beside the content in landscape, over it in portrait (README §1). Its
//  toggles are sdTerm's, as the navigation bar is hidden: at the right of the sidebar's header, and first in the tab strip
//  while it is closed; a window remembers it closed (its scene storage). The iPhone, and an iPad window of compact width
//  (beside another app, or in Slide Over), take the iPhone's layout instead (PhoneWindow.swift): a tab bar, and one pane
//  at a time. An iPhone keeps it in landscape too, where the largest are of regular width.
//
//  The sidebar is 220 points at its narrowest and 240 at first (Kennt, 2026-10-30: the system's ~280 was too wide):
//  measured that day, its header — "SpectaShell" at 20 points bold, 113, and its two buttons — takes 217, and its widest
//  row, "Port Forwarding" with its count, 191. A desk of several panes brought to the front closes it, as its panes
//  need the width (Kennt, 2026-10-30); the strip's toggle opens it again.
//
//  The window's id lives in its scene storage, so iPadOS's own restoration of the scene brings its tabs back
//  (AppModel.window); the window tells AppModel the scene session it lives in (SceneSessionReader), so a scene closed
//  for good forgets its window. The keys of the window's commands are TerminalCommands', through the focused window.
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
        .background(SceneSessionReader { app.window(windowID, livesIn: $0) })
        .onChange(of: phase) { _, phase in
            switch phase {
            case .active: app.becameActive(windowID)
            case .inactive: app.becameInactive(windowID)
            case .background:
                app.becameInactive(windowID)
                app.wentAway()
            @unknown default: app.becameInactive(windowID)
            }
        }
    }
}

/// Reads the scene session the view's window lives in, once the view is in a window.
private struct SceneSessionReader: UIViewRepresentable {
    let found: (String) -> Void

    func makeUIView(context: Context) -> ReaderView { ReaderView(found: found) }
    func updateUIView(_ view: ReaderView, context: Context) { view.found = found }

    final class ReaderView: UIView {
        var found: (String) -> Void

        init(found: @escaping (String) -> Void) {
            self.found = found
            super.init(frame: .zero)
            isUserInteractionEnabled = false
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError("not used") }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if let scene = window?.windowScene { found(scene.session.persistentIdentifier) }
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
    /// The window's size, points: the room a desk of several panes has, as it closes the sidebar (deskRoom).
    @State private var windowSize = CGSize.zero
    @Environment(\.displayScale) private var displayScale
    @State private var showsSettings = false
    /// The dialog shown, and the question it answers when it is one.
    @State private var dialog: DialogContent?
    @State private var dialogQuestion: UInt64?
    /// Send to Host: the pane the files go to, and the pickers.
    @State private var sendTarget: TerminalHandle?
    @State private var pickingFiles = false
    @State private var pickingPhotos = false
    @State private var photos: [PhotosPickerItem] = []
    /// A page beside a shell opened in Safari inside the app (its Open in Browser): Safari itself would put the app
    /// in the background and stop the forward (02-CONNECTIONS.md §5).
    @State private var browsing: BrowsedPage?

    var body: some View {
        Group {
            if usesPhoneLayout {
                PhoneWindow(model: model, actions: PhoneWindowActions(connect: connect, openRunning: openRunning,
                                                                      reconnect: reconnect, openConsole: openConsole,
                                                                      openDesk: openDesk,
                                                                      newTab: newTab,
                                                                      pane: pane, page: page),
                            menu: { terminalMenu })
            } else {
                NavigationSplitView(columnVisibility: $columns) {
                    sidebar.toolbar(.hidden, for: .navigationBar)
                        .navigationSplitViewColumnWidth(min: 220, ideal: 240, max: 360)
                } detail: {
                    detail.toolbar(.hidden, for: .navigationBar)
                }
                .navigationSplitViewStyle(.balanced)
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width > $0.size.height } action: { isLandscape = $0 }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { windowSize = $0 }
        // The room a desk opened or merged here is fitted to (WindowModel.deskRoom).
        .onChange(of: DeskRoomInputs(size: windowSize, panel: showsPanel && model.panelOpen, fontSize: settings.fontSize,
                                     typeface: settings.typeface, scale: displayScale, phone: usesPhoneLayout),
                  initial: true) { _, inputs in model.deskRoom = deskRoom(inputs) }
        .onChange(of: usesPhoneLayout, initial: true) { _, phone in model.showsPanesOneAtATime = phone }
        .onAppear { if sidebarClosed { columns = .detailOnly } }
        // A desk of several panes brought to the front — tapped in the strip, opened from Running, moved — closes the
        // sidebar, which its panes need the width of; it opens again from the strip.
        .onChange(of: model.hostsInFront ? nil : model.currentTab?.id) { _, front in
            guard front != nil, !usesPhoneLayout, columns != .detailOnly,
                  model.currentTab?.tab.tree.hasSplit == true else { return }
            setSidebar(open: false)
        }
        // So does a desk merged into the one in front (Merge Into).
        .onChange(of: model.deskRearranged) {
            guard !usesPhoneLayout, columns != .detailOnly, model.currentTab?.tab.tree.hasSplit == true else { return }
            setSidebar(open: false)
        }
        // A program asking the terminal's colours (OSC 10, 11) is told the ones the panes draw with, as on the Mac.
        .onChange(of: settings.themePair.theme(dark: colorScheme == .dark), initial: true) {
            _, theme in app.session.setColors(theme.reported)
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
            WindowTabStrip(model: model, metrics: .pad, sidebarHidden: columns == .detailOnly,
                           toggleSidebar: { setSidebar(open: columns == .detailOnly) },
                           showsPanelToggle: showsPanel, panelOpen: model.panelOpen,
                           togglePanel: { model.panelOpen.toggle() },
                           rename: rename, newTab: newTab, attention: app.attention, menu: { terminalMenu })
            if model.hostsInFront {
                switch model.page {
                case .snippets:
                    SnippetsView(snippets: app.snippets, connect: app.connect, syncing: app.sync.isSyncing,
                                 search: $model.search)
                case .files:
                    FilesPage(panes: model.filesPanes, connect: app.connect, search: $model.search)
                case .forwarding:
                    PortForwardingView(forwards: app.forwards, connect: app.connect)
                case .keys:
                    KeysView(identity: app.session.identity, session: app.session, records: app.keyRecords, connect: app.connect)
                case .knownHosts:
                    KnownHostsView(session: app.session, connect: app.connect, sync: app.sync, records: app.keyRecords,
                                   search: $model.search)
                case .history:
                    HistoryView(history: app.history, connect: app.connect, search: $model.search, paneInUse: { model.focused }) { command, pane in
                        app.session.send(Snippet(text: command, pressReturn: true), to: pane, run: true)
                        model.show(pane)
                    }
                case .help:
                    HelpView(navigation: model.help, search: $model.search)
                default:
                    HostsView(model: app.connect, running: app.running, session: app.session,
                              actions: HostsActions(connect: connect, openRunning: openRunning, reconnect: reconnect,
                                                    openConsole: openConsole, openDesk: openDesk),
                              search: $model.search)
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
                        .transition(.move(edge: .trailing))
                    }
                }
                // The panel slides in and out, as the Mac's inspector does, whichever control toggles it (the strip, the
                // View menu); the panes narrow and widen with it, a shell told each new size on the way, as on the Mac.
                .animation(.smooth(duration: 0.25), value: model.panelOpen)
                .clipped()
            }
        }
        .background(SD.win)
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
        PaneSplitView(tree: tab.tab.shownTree, resize: { model.resize(tab, at: $0, to: $1) }) { pane in
            PaneStack(model: model, tab: tab, shown: pane) {
                switch pane {
                case .terminal(let id):
                    if let handle = tab.handles[id] { self.pane(handle, of: tab) }
                case .page(let id):
                    if let page = tab.tab.pages[id] { self.page(page, of: tab) }
                }
            }
        }
    }

    /// A page beside a shell of a tab (05-WINDOWS.md §2), wired to the window.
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
        return PaneContent(handle: handle, session: app.session, find: model.find, look: model.look(of: handle),
                           focusRequest: tab.tab.focusRequests[.terminal(id)] ?? 0,
                           focusChanged: { took in if took { model.paneTookKeyboard(.terminal(id), in: tab) } },
                           takeBack: { model.takeBack(id) },
                           watch: { model.watch(id) },
                           forgetHostKey: { forgetKey(id) },
                           reopen: { model.reopen(id) },
                           hostName: model.hostName(of: handle),
                           forwardPort: { port in forward(port, of: handle) },
                           openPage: { port, path in model.openPage(port: port, path: path, beside: handle, in: tab) },
                           openWeb: app.settings.webLinksBeside ? { url in model.openWeb(url, beside: handle, in: tab) } : nil,
                           snippetMenu: { snippetMenu(for: handle) },
                           hostMenu: { hostMenu })
    }

    /// The ⋯ menu of the pane in use (PaneMenu; ROUND3.md §1.4).
    private var terminalMenu: some View {
        PaneMenu(model: model, rename: rename, sendFile: { send { pickingFiles = true } },
                 sendPhoto: { send { pickingPhotos = true } },
                 find: { UIApplication.shared.sendAction(TerminalAction.find.selector, to: nil, from: nil, for: nil) })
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

    /// The key row's Hosts menu: the hosts of the book, each opened in a new tab as a card on Hosts opens it; then
    /// All Hosts, the Hosts page.
    private var hostMenu: [TerminalMenuItem] {
        var items = app.connect.book.hosts.map { host in
            TerminalMenuItem(host.title) { connect(app.connect.destination(host)) }
        }
        if !items.isEmpty { items.append(TerminalMenuItem.divider) }
        items.append(TerminalMenuItem("All Hosts…") { model.showPage(.hosts) })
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

    /// A console (02-CONNECTIONS.md §6) in a new tab; why not, in a dialog, when it cannot be opened here.
    private func openConsole(_ host: SavedHost) {
        if let problem = model.openConsole(host) {
            dialogQuestion = nil
            dialog = Dialogs.consoleUnavailable(host: host.title, reason: problem)
        }
    }

    /// A running shell: its pane, in whichever window holds it; taken back, or watched, in the pane another device
    /// took it over from; else taken into a new tab here.
    private func openRunning(_ shell: RunningShell) {
        if let handle = shell.handle {
            if let window = app.windows.values.first(where: { $0.holds(handle) }) { window.show(handle) }
        } else if let pane = shell.takenFrom {
            takeBack(pane, joining: shell.joins)
        } else if var destination = shell.destination, let kept = shell.kept {
            destination.keeper = true
            model.adopt(destination, kept, hostBoot: shell.hostBoot, join: shell.joins)
        }
    }

    /// Another device's desk of several shells, opened whole in a new desk here (05-WINDOWS.md §1), fitted to the
    /// window's room (deskRoom) rather than Hosts' own: a desk of several panes closes the sidebar as it comes to the
    /// front.
    private func openDesk(_ desk: ArrangedDesk, room: DeskRoom?) {
        model.openDesk(desk, shells: app.running.byKeeper, room: room == nil ? nil : model.deskRoom ?? room)
    }

    /// The room a desk of this window has: the window's width, less the right-hand panel when it is open, as the
    /// sidebar closes for a desk of several panes; its height, less the desk strip. None in the iPhone's layout, which
    /// shows a desk's panes one at a time, or before the window is measured.
    private func deskRoom(_ inputs: DeskRoomInputs) -> DeskRoom? {
        guard !inputs.phone, inputs.size.width > 0 else { return nil }
        let size = CGSize(width: inputs.size.width - (inputs.panel ? TerminalSidePanel.width : 0),
                          height: inputs.size.height - TabStripMetrics.pad.height)
        return DeskRoom(size: size, fontSize: inputs.fontSize, typeface: inputs.typeface, scale: inputs.scale)
    }

    /// A running shell open here whose link is lost, connected again in its pane, in whichever window holds it.
    private func reconnect(_ shell: RunningShell) {
        if let handle = shell.handle { takeBack(handle) }
    }

    /// `handle`'s shell taken back in its pane, in whichever window holds it — or watched there, `joining` — as the
    /// pane's Take Back and Watch do; a lost link connected again. Shows the pane.
    private func takeBack(_ handle: TerminalHandle, joining: Bool = false) {
        guard let window = app.windows.values.first(where: { $0.holds(handle) }) else { return }
        // Its tab first: the new pane takes the old one's place.
        window.show(handle)
        if joining { window.watch(handle.id) } else { window.takeBack(handle.id) }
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
    /// Opens a picker for the pane in use.
    private func send(_ pick: () -> Void) {
        sendTarget = model.focused
        pick()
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

/// What the room of a window's desks is made of (WindowContent.deskRoom), to make it again when one changes.
private struct DeskRoomInputs: Equatable {
    var size: CGSize
    var panel: Bool
    var fontSize: Double
    var typeface: TerminalTypeface
    var scale: CGFloat
    var phone: Bool
}
