//
//  @file        PaneContent.swift
//  @description What a window shows for one terminal: the engine's pane (TerminalKit's TerminalPaneView), wired to the
//               session, and under it, once the terminal ended, a line saying why — with Take Back for a shell another
//               device took over, Reconnect for a shell on a host, and Forget Old Key for a host whose key changed
//               (sdterm.md §1, Docs/DESIGN.md §5.2, §5.3).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The settings are the device's (TerminalSettingsStore, from the environment). Links open on this Mac: web pages in
//  the browser, files with their app (local terminals' files are this Mac's).
//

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
    /// Each new value makes the pane take the keyboard once (TerminalPaneView.focusRequest).
    var focusRequest = 1
    /// The pane took the keyboard (true) or gave it up.
    var focusChanged: @MainActor (Bool) -> Void = { _ in }
    /// Attaches again to a shell another device took over, or connects again to a host.
    let takeBack: () -> Void
    /// Forgets the key trusted for a host whose key changed, then connects again.
    var forgetHostKey: () -> Void = {}
    /// Opens the shell again on its host, after the host restarted.
    var reopen: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            TerminalPaneView(model: handle.model, settings: store.settings, find: find, focusRequest: focusRequest,
                             hooks: hooks)
                // A pane that wants the user is ringed in the accent colour until it is looked at (DESIGN.md §6.5).
                .overlay {
                    if handle.attention.waiting {
                        Rectangle().strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false)
                    }
                }
            if store.showStatusLine && handle.endLine == nil && !handle.summary.isEmpty {
                StatusLine(handle: handle, open: open)
            }
            if let line = handle.endLine {
                HStack(spacing: 12) {
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if handle.isRemote {
                        switch (handle.gone, handle.state) {
                        case (.hostRestarted, _):
                            Button("Reopen", action: reopen)
                        case (.ended, _), (nil, .reconnecting):
                            EmptyView()
                        case (nil, .lost(takenOver: true, _)):
                            Button("Take Back", action: takeBack)
                        default:
                            if handle.hostKeyChanged != nil {
                                Button("Forget Old Key…", action: forgetHostKey)
                            }
                            Button("Reconnect", action: takeBack)
                        }
                    } else if case .lost(takenOver: true, _) = handle.state {
                        Button("Take Back", action: takeBack)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.bar)
            }
        }
    }

    private var hooks: TerminalHooks {
        TerminalHooks(
            send: { [session] input in session.send(input) },
            resize: { [session] resize in session.resize(resize) },
            focusChanged: focusChanged,
            openLink: { target in
                switch target {
                case .web(let url):
                    open(url)
                case .hostFile(let uri):
                    if let url = URL(string: uri.split(separator: "#").first.map(String.init) ?? uri) { open(url) }
                }
            },
            askPaths: { [handle] directory, paths, answer in
                answer(PrintedPaths.resolve(paths, in: directory, fallback: handle.directory))
            },
            // A pane on a host takes no drop yet: a Mac's path means nothing there, and uploading the file to the
            // host comes with SFTP (Docs/DESIGN.md §5.5).
            drop: handle.isRemote ? nil : TerminalDropHandler(types: [.fileURL]) { [session, handle] providers in
                typeDroppedFiles(providers, into: handle, session: session)
            })
    }

    /// Files dropped on a local pane are typed as their paths, quoted for the shell, as macOS Terminal does
    /// (sdterm.md §2.5); a host's pane will upload them first (Docs/DESIGN.md §5.5).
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

    private func open(_ url: URL) {
        openURL(url)
    }
}

/// A pane's status line (sdterm's, SDTERM-2.md §6): what runs in it, then each port it listens on — on this Mac a link
/// to http://localhost:<port>; on a host only its number, since localhost here is not the host.
private struct StatusLine: View {
    let handle: TerminalHandle
    let open: (URL) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(handle.summary)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            ForEach(handle.info.ports, id: \.port) { port in
                if handle.isRemote {
                    // The host's port, not this device's: localhost here is another machine. Opening it needs the
                    // port carried over SSH, which is not there yet.
                    Text(":" + String(port.port))
                        .foregroundStyle(.secondary)
                        .help(port.process.isEmpty ? "Listens on \(handle.hostLabel)"
                              : "\(port.process) listens on \(handle.hostLabel)")
                } else {
                    Button(":" + String(port.port)) {
                        if let url = URL(string: "http://localhost:\(port.port)") { open(url) }
                    }
                    .linkButton()
                    .help(port.process.isEmpty ? "Open in the browser" : "\(port.process) — open in the browser")
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 3)
        .background(.bar)
    }
}
