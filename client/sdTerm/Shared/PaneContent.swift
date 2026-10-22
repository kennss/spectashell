//
//  @file        PaneContent.swift
//  @description What a window shows for one terminal: the engine's pane (TerminalKit's TerminalPaneView), wired to the
//               session, and under it, once the terminal ended, a line saying why — with Take Back for a shell another
//               device took over (sdterm.md §1, Docs/DESIGN.md §5.3).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The settings are the defaults until Settings comes (M1, DESIGN.md §6.3). Links open on this Mac: web pages in the
//  browser, files with their app (local terminals' files are this Mac's).
//

import SwiftUI
import TerminalKit
#if os(macOS)
import AppKit
#endif

struct PaneContent: View {
    let handle: TerminalHandle
    let session: TerminalSession
    let find: TerminalFind
    /// Attaches again to a shell another device took over.
    let takeBack: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            TerminalPaneView(model: handle.model, find: find, focusRequest: 1, hooks: hooks)
            if let line = handle.endLine {
                HStack(spacing: 12) {
                    Text(line)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                    if case .lost(takenOver: true, _) = handle.state {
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
            })
    }

    private func open(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #endif
    }
}
