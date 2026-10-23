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
//  The settings are the device's (TerminalSettingsStore, from the environment). Links open on this device: web pages
//  in the browser; a local terminal's files with their app; a host's files downloaded and shown in Quick Look, which
//  offers their app, Share and Save to Files (DESIGN.md §5.5). A file dropped on a pane on a host is uploaded into the
//  user's Downloads there and its path typed (HostFiles.swift); its progress shows under the pane.
//

import QuickLook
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
    /// A host's file downloaded to be shown.
    @State private var preview: URL?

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
            if !handle.transfers.isEmpty {
                TransfersLine(handle: handle, session: session)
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
        .quickLookPreview($preview)
    }

    private var hooks: TerminalHooks {
        TerminalHooks(
            send: { [session] input in session.send(input) },
            resize: { [session] resize in session.resize(resize) },
            focusChanged: focusChanged,
            openLink: { [session, handle] target in
                switch target {
                case .web(let url):
                    open(url)
                case .hostFile(let uri):
                    guard let url = URL(string: uri.split(separator: "#").first.map(String.init) ?? uri) else { return }
                    if handle.isRemote {
                        HostFiles.open(url.path, of: handle, session: session) { preview = $0 }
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

/// The pane's files on their way to or from its host: each with its progress and Cancel; one that failed says why,
/// until dismissed.
private struct TransfersLine: View {
    let handle: TerminalHandle
    let session: TerminalSession

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(handle.transfers) { transfer in
                HStack(spacing: 8) {
                    Image(systemName: transfer.isUpload ? "arrow.up.circle" : "arrow.down.circle")
                        .foregroundStyle(.secondary)
                    Text(transfer.name).lineLimit(1).truncationMode(.middle)
                    switch transfer.state {
                    case .failed(let reason):
                        Text(reason).foregroundStyle(.red).lineLimit(1)
                        Spacer(minLength: 0)
                        Button("Dismiss") { session.dismiss(transfer, from: handle) }
                            .linkButton()
                    default:
                        if let fraction = transfer.fraction {
                            ProgressView(value: fraction).frame(maxWidth: 160)
                            Text(ByteCountFormatter.string(fromByteCount: transfer.total, countStyle: .file))
                                .foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                        Spacer(minLength: 0)
                        Button("Cancel") { session.cancel(transfer) }
                            .linkButton()
                    }
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
        .background(.bar)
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
