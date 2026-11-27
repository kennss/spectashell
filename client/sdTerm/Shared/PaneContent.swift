//
//  @file        PaneContent.swift
//  @description What a window shows for one terminal: the engine's pane (TerminalKit's TerminalPaneView), wired to the
//               session, and under it, once the terminal ended, a line saying why — with Take Back or Watch for a shell
//               another device took over, Reconnect for a shell on a host, and Forget Old Key for a host whose key
//               changed (sdterm.md §1, Docs/design/02-CONNECTIONS.md §2, 02-CONNECTIONS.md §3), and Copy Public Key for
//               a host that does not hold this device's key (06-SYNC.md §1); while a shell on a host
//               first connects, how far it has come (ConnectingView), and its connection's log on Show Logs; while it
//               watches a shell another client holds, who holds it, with Take Keyboard, its whole screen shown
//               (07-TEAMS.md §1).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-27
//
//  The settings are the device's (TerminalSettingsStore, from the environment). Links open on this device: a page on
//  the shell's own machine (`http://localhost:8188`) in a pane beside it (05-WINDOWS.md §2, `openPage`), other web
//  pages beside it too where the setting says so (`openWeb`, on the iPad by default), else in the browser; a local
//  terminal's files with their app; a host's files as the SFTP page shows them — text in the text viewer, read from the
//  host, with its line numbers, colours, Find, Follow and Edit; anything else downloaded and shown in Quick Look, which
//  offers their app, Share and Save to Files (03-FILES.md §1). Until 2026-10-26 every one went to Quick Look, which the
//  text viewer was never wired to (Kennt on the iPhone: "isn't the latest code here?"). A file dropped on a pane on a
//  host is uploaded into the user's Downloads there and its path typed (HostFiles.swift); its progress shows under the
//  pane. A command the shell did not find, typed with the Korean input on ("ㅣㄴ"), is offered back as the keys it was
//  meant as ("ls"), to run with one tap (HangulKeys.swift).
//

import QuickLook
import Snippets
import SwiftUI
import TerminalKit
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif

struct PaneContent: View {
    @Environment(TerminalSettingsStore.self) private var store
    @Environment(\.openURL) private var openURL
    let handle: TerminalHandle
    let session: TerminalSession
    let find: TerminalFind
    /// The pane's host tile, for the view shown while it connects.
    var look: TileLook = .glyph("?", .gray)
    /// Each new value makes the pane take the keyboard once (TerminalPaneView.focusRequest).
    var focusRequest = 1
    /// Something is drawn over the pane (the iPhone's tab switcher): it holds no keyboard (TerminalPaneView.covered).
    var covered = false
    /// The pane took the keyboard (true) or gave it up.
    var focusChanged: @MainActor (Bool) -> Void = { _ in }
    /// Attaches again to a shell another device took over, or connects again to a host.
    let takeBack: () -> Void
    /// Joins a shell another device took over, to watch it there (07-TEAMS.md §1).
    let watch: () -> Void
    /// Forgets the key trusted for a host whose key changed, then connects again.
    var forgetHostKey: () -> Void = {}
    /// Opens the shell again on its host, after the host restarted.
    var reopen: () -> Void = {}
    /// The pane's host as the user names it ("gpu-box"); empty: as it was connected to.
    var hostName = ""
    /// Opens a port of the pane's host here (the status line's ports; Port Forwarding).
    var forwardPort: (TKTerminalPort) -> Void = { _ in }
    /// Opens a page of the pane's machine, its port and path, in a pane beside it (05-WINDOWS.md §2); nil: in the
    /// browser.
    var openPage: ((Int, String) -> Void)?
    /// Opens a link of the web in a page beside the pane (the setting, TerminalSettingsStore.webLinksBeside); nil: in
    /// the system's browser.
    var openWeb: ((URL) -> Void)?
    /// The key row's { } menu (the snippets for the pane's host), made when it opens.
    var snippetMenu: @MainActor () -> [TerminalMenuItem] = { [] }
    /// The key row's Hosts menu (the iPad and iPhone): the hosts of the book, each opened in a new tab. Until
    /// 2026-10-28 nothing was passed, and the key opened an empty menu.
    var hostMenu: @MainActor () -> [TerminalMenuItem] = { [] }
    /// The key row's { } opens this instead of the menu (the iPhone's snippets sheet); nil: the menu.
    var openSnippets: (@MainActor () -> Void)?
    /// A host's file downloaded to be shown.
    @State private var preview: URL?
    /// A host's text file shown in the text viewer.
    @State private var viewing: FileTextModel?
    /// The connection's log is shown (ConnectLog.swift).
    @State private var showsLog = false

    var body: some View {
        let host = hostName.isEmpty ? handle.hostLabel : hostName
        let state = PaneState.of(handle, hostName: host)
        VStack(spacing: 0) {
            TerminalPaneView(model: handle.model, settings: store.settings, find: find, focusRequest: focusRequest,
                             covered: covered, watching: handle.watching, hooks: hooks)
                // A pane that wants the user is ringed in amber until it is looked at (04-APP.md §5); in red when it
                // needs them to act on its link or its end, as its tab is marked.
                .overlay {
                    if handle.attention.waiting {
                        Rectangle().strokeBorder(handle.needsUser ? SD.red : SD.amber, lineWidth: 2)
                            .allowsHitTesting(false)
                    }
                }
                // Behind a state line, the last screen dims (round 3 §8).
                .overlay {
                    if let state, state.dim > 0 {
                        Rectangle().fill(SD.termBg.opacity(state.dim)).allowsHitTesting(state.dim >= 1)
                    }
                }
                // A shell on a host connecting shows how far it has come, over the hidden screen.
                .overlay {
                    if connecting {
                        ConnectingView(handle: handle, hostName: host, look: look) { showsLog = true }
                    }
                }
            if let state, !connecting {
                StateLine(state: state) { action in
                    switch action {
                    case .takeBack, .reconnect: takeBack()
                    case .watch: watch()
                    case .takeKeyboard: session.take(handle)
                    case .reopen: reopen()
                    case .forgetKey: forgetHostKey()
                    case .copyKey:
                        if let line = session.identity?.authorizedKeysLine { Clipboard.copy(line) }
                    case .showLog: showsLog = true
                    }
                }
            } else if !connecting {
                if !handle.transfers.isEmpty { TransfersLine(handle: handle, session: session) }
                if let slip = handle.typedInKorean { koreanLine(slip) }
                if store.showStatusLine && !handle.summary.isEmpty {
                    StatusLine(handle: handle, place: place(host), open: open, forward: forwardPort,
                               openPage: openPage.map { open in { port in open(Int(port.port), "/") } })
                }
            }
        }
        .quickLookPreview($preview)
        .fileTextViewer($viewing) { viewer in
            FileTextView(model: viewer, location: handle.tilde(viewer.item.location), share: nil,
                         quickLook: { viewing = nil; quickLook(viewer.item.path) }) { viewing = nil }
        }
        .sheet(isPresented: $showsLog) {
            ConnectLogView(handle: handle, hostName: host) { showsLog = false }
        }
    }

    /// Shows a file of the pane's host as the SFTP page does (FilesView.isText): text in the text viewer, anything else
    /// in Quick Look; a name that says nothing is asked of the host.
    private func openHostFile(_ path: String) {
        let item = FileItem(file: path)
        guard let destination = handle.destination, FilesView.isText(item) != false else { return quickLook(path) }
        let viewer = FileTextModel(item: item, session: session, destination: destination)
        if FilesView.isText(item) == true {
            viewer.load()
            viewing = viewer
        } else {
            viewer.load { text in if text { viewing = viewer } else { quickLook(path) } }
        }
    }

    /// Downloads a file of the pane's host and shows it in Quick Look.
    private func quickLook(_ path: String) {
        HostFiles.open(path, of: handle, session: session) { preview = $0 }
    }

    /// The pane's shell is on a host and connecting for the first time (connecting again keeps the last screen, under
    /// its state line).
    private var connecting: Bool { handle.isRemote && handle.state == .opening }

    /// "ㅣㄴ was typed with the Korean input on. Run ls?" with Run and ×.
    private func koreanLine(_ slip: (typed: String, meant: String)) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "keyboard").foregroundStyle(SD.amber)
            (Text(slip.typed).font(.system(size: 12, design: .monospaced))
                + Text(" was typed with the Korean input on. Run ")
                + Text(slip.meant).font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.text)
                + Text("?"))
                .lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Button("Run") {
                handle.typedInKorean = nil
                session.send(Snippet(text: slip.meant, pressReturn: true), to: handle, run: true)
            }
            .buttonStyle(.plain).font(.system(size: 12, weight: .semibold)).foregroundStyle(SD.tint)
            .accessibilityIdentifier("pane.korean.run")
            Button { handle.typedInKorean = nil } label: { Image(systemName: "xmark") }
                .buttonStyle(.plain).foregroundStyle(SD.faint).accessibilityLabel("Dismiss")
        }
        .font(.system(size: 12)).foregroundStyle(SD.sub)
        .padding(.horizontal, 12).frame(height: 30)
        .background(SD.status)
        .overlay(alignment: .top) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    private var hooks: TerminalHooks {
        TerminalHooks(
            send: { [session] input in session.send(input) },
            resize: { [session] resize in session.resize(resize) },
            focusChanged: focusChanged,
            openLink: { [handle] target in
                switch target {
                case .web(let url):
                    if let page = LocalPage(url), let openPage {
                        openPage(page.port, page.path)
                    } else if LocalPage(url) == nil, let openWeb, ["http", "https"].contains(url.scheme?.lowercased()) {
                        openWeb(url)
                    } else {
                        open(url)
                    }
                case .hostFile(let uri):
                    guard let url = URL(string: uri.split(separator: "#").first.map(String.init) ?? uri) else { return }
                    if handle.isRemote {
                        openHostFile(url.path)
                    } else {
                        open(url)
                    }
                }
            },
            askPaths: { [session, handle] directory, paths, answer in
                guard handle.isRemote else {
                    answer(PrintedPaths.resolve(paths, in: directory, fallback: handle.directory))
                    return
                }
                // While the shell runs ssh to yet another host, what it prints is that host's: nothing is found
                // (sdterm.md §2.13).
                guard handle.info.remote.isEmpty else {
                    answer(paths.map { _ in "" })
                    return
                }
                session.findRemotePaths(handle, directory: directory.isEmpty ? handle.directory : directory,
                                        paths: paths, answer: answer)
            },
            snippets: snippetMenu,
            hosts: hostMenu,
            openSnippets: openSnippets,
            // Control-Option-1 … 9 run the snippets (the app's Snippets menu), not the program's keys.
            isAppShortcut: { key, modifiers in
                modifiers == [.control, .option] && key.count == 1 && "123456789".contains(key)
            },
            drop: handle.isRemote
                ? TerminalDropHandler(types: [.fileURL, .data]) { [session, handle] providers in
                    uploadDroppedFiles(providers, to: handle, session: session)
                }
                : TerminalDropHandler(types: [.fileURL]) { [session, handle] providers in
                    typeDroppedFiles(providers, into: handle, session: session)
                })
    }

    /// Files dropped on a pane on a host go into the user's Downloads there, and their paths are typed once there.
    private func uploadDroppedFiles(_ providers: [NSItemProvider], to handle: TerminalHandle,
                                    session: TerminalSession) -> Bool {
        let taken = providers.filter { provider in
            provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
                || provider.registeredTypeIdentifiers.compactMap(UTType.init).contains {
                    $0.conforms(to: .data) && !$0.conforms(to: .text)
                }
        }
        guard !taken.isEmpty else { return false }
        Task { @MainActor in
            HostFiles.upload(await HostFiles.stage(taken), to: handle, session: session)
        }
        return true
    }

    /// Files dropped on a local pane are typed as their paths, quoted for the shell, as macOS Terminal does
    /// (sdterm.md §2.5); a host's pane will upload them first (Docs/design/03-FILES.md §1).
    private func typeDroppedFiles(_ providers: [NSItemProvider], into handle: TerminalHandle,
                                  session: TerminalSession) -> Bool {
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }
        Task { @MainActor in
            var paths: [String] = []
            for provider in fileProviders {
                if let url = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? URL {
                    paths.append(url.path)
                } else if let data = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                          let url = URL(dataRepresentation: data, relativeTo: nil) {
                    paths.append(url.path)
                }
            }
            guard !paths.isEmpty else { return }
            session.send(TKTerminalInput.with {
                $0.terminalID = handle.id
                $0.paste = TerminalDrop.typed(paths)
            })
        }
        return true
    }

    /// Where the pane runs, for its status line: "keeper on gpu-box", "gpu-box", "this Mac".
    /// Where the shell runs, and for a shell on a host whether it outlives its connection: "keeper on GPU Box", or
    /// "plain SSH on MacbookPro · ends with the connection" (Kennt, 2026-10-25: a gray dot alone did not say it).
    private func place(_ host: String) -> String {
        guard handle.isRemote else { return "this Mac" }
        return handle.keeperID.isEmpty ? "plain SSH on \(host) · ends with the connection" : "keeper on \(host)"
    }

    private func open(_ url: URL) {
        openURL(url)
    }
}
