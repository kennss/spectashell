//
//  @file        TerminalSidePanel.swift
//  @description The terminal's right-hand panel (design README §3, ROUND3.md §3.4; Mac and iPad landscape): Snippets
//               for the pane's host, to run, paste or edit; History, the commands run in this pane's shell; and Info,
//               what runs in it, where, held by whom, and the ports it listens on.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-01
//
//  Everything is about the pane in use; when the window has none (the Hosts tab) the panel says so. Snippets are sent
//  as one paste (TerminalSession.send), Return after it when Run and the snippet says so. A History row runs its
//  command again the same way, or copies it. Info's values come from the keeper's Info frames (KEEPER.md §6) and the
//  pane; a port's Forward opens it here (Port Forwarding) and shows the list, Open opens a port of this Mac in the
//  browser.
//

import Hosts
import SDCoreBridge
import Snippets
import SwiftUI
import TerminalKit

/// The panel's segments.
enum SidePanelSegment: String, CaseIterable, Codable {
    case snippets, history, info

    var title: String {
        switch self {
        case .snippets: "Snippets"
        case .history: "History"
        case .info: "Info"
        }
    }

    var glyph: String {
        switch self {
        case .snippets: "{}"
        case .history: "↺"
        case .info: "i"
        }
    }
}

struct TerminalSidePanel: View {
    let handle: TerminalHandle?
    let session: TerminalSession
    let snippets: SnippetsModel
    let connect: ConnectModel
    let history: CommandHistory
    @Binding var segment: SidePanelSegment
    /// Opens a port of the pane's host here, or in the browser for a pane on this Mac (Info's ports).
    var forwardPort: (TKTerminalPort) -> Void = { _ in }
    @State private var editing: SnippetEditorItem?

    static let width: CGFloat = 310

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(SD.sep).frame(height: 1)
            Group {
                if let handle {
                    switch segment {
                    case .snippets: SnippetsSegment(handle: handle, session: session, snippets: snippets, connect: connect,
                                                    edit: edit)
                    case .history: HistorySegment(handle: handle, session: session, history: history)
                    case .info: InfoSegment(handle: handle, connect: connect, forward: forwardPort)
                    }
                } else {
                    Text("Open a shell to see its snippets, history and info here.")
                        .font(.system(size: 12.5)).foregroundStyle(SD.faint).multilineTextAlignment(.center)
                        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .frame(width: Self.width)
        .background(SD.side)
        .overlay(alignment: .leading) { Rectangle().fill(SD.sep).frame(width: 1) }
        .sheet(item: $editing) { item in
            SnippetEditorSheet(snippets: snippets, connect: connect, snippet: item.snippet, isNew: item.isNew) {
                editing = nil
            }
        }
    }

    /// Opens the snippet editor on `snippet`, or on a new one for the pane's host.
    private func edit(_ snippet: Snippet?) {
        if let snippet {
            editing = SnippetEditorItem(snippet: snippet, isNew: false)
            return
        }
        var new = Snippet()
        if let destination = handle?.destination {
            new.hosts = [connect.savedHost(destination).map { .saved($0.id) } ?? .named(destination.host)]
        }
        editing = SnippetEditorItem(snippet: new, isNew: true)
    }

    private var header: some View {
        HStack(spacing: 4) {
            ForEach(SidePanelSegment.allCases, id: \.self) { item in
                Button { segment = item } label: {
                    HStack(spacing: 6) {
                        Text(item.glyph).font(.system(size: 12, weight: .bold, design: .monospaced))
                        Text(item.title).font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(segment == item ? SD.tint : SD.sub)
                    .frame(maxWidth: .infinity).frame(height: 30)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(segment == item ? SD.tintSoft : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("panel.segment.\(item.rawValue)")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 46)
    }
}

// MARK: - Snippets

private struct SnippetsSegment: View {
    let handle: TerminalHandle
    let session: TerminalSession
    let snippets: SnippetsModel
    let connect: ConnectModel
    let edit: (Snippet?) -> Void
    @State private var search = ""
    @State private var expanded: UUID?

    var body: some View {
        let shown = snippets.shown(for: handle, connect: connect)
        if shown.isEmpty {
            empty
        } else {
            VStack(spacing: 10) {
                SDSearchField(prompt: "Search snippets", text: $search, height: 30)
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered(shown)) { snippet in card(snippet) }
                    }
                    .padding(.bottom, 12)
                }
            }
            .padding(.horizontal, 12).padding(.top, 12)
        }
    }

    private func filtered(_ shown: [Snippet]) -> [Snippet] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return shown }
        return shown.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.text.localizedCaseInsensitiveContains(query)
                || $0.group.localizedCaseInsensitiveContains(query)
        }
    }

    private func card(_ snippet: Snippet) -> some View {
        let open = expanded == snippet.id
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                expanded = open ? nil : snippet.id
            } label: {
                HStack(spacing: 10) {
                    SnippetTile(size: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snippet.title).font(.system(size: 13, weight: .medium))
                            .foregroundStyle(open ? SD.tint : SD.text).lineLimit(1)
                        Text([snippet.group, snippet.subtitle].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SD.faint).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("panel.snippet.\(snippet.title)")
            if open {
                Text(snippet.text).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(SD.termFg)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.termBg))
                HStack(spacing: 8) {
                    Button("▶ Run") { session.send(snippet, to: handle, run: true) }
                        .buttonStyle(SDButtonStyle(kind: .primary, height: 30))
                        .accessibilityIdentifier("panel.run")
                        .help(snippet.pressReturn ? "Send the text and Return" : "Send the text")
                    Button("Paste") { session.send(snippet, to: handle, run: false) }
                        .buttonStyle(SDButtonStyle(kind: .secondary, height: 30))
                    Button("Edit") { edit(snippet) }
                        .buttonStyle(SDButtonStyle(kind: .secondary, height: 30))
                }
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(open ? SD.tintSoft : SD.card))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(open ? SD.tint : SD.cardBd, lineWidth: 1))
    }

    private var empty: some View {
        VStack(spacing: 10) {
            SnippetTile(size: 44)
            Text("No snippets for \(hostName)").font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.center)
            Text("Save a command you type often, then run it from here.").font(.system(size: 12.5))
                .foregroundStyle(SD.sub).multilineTextAlignment(.center)
            Button("New Snippet") { edit(nil) }.buttonStyle(.sdPrimary)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hostName: String {
        guard let destination = handle.destination else { return "this Mac" }
        return connect.savedHost(destination)?.title ?? handle.hostLabel
    }
}

/// The snippet tile: `{ }` in tint on tintSoft.
struct SnippetTile: View {
    var size: CGFloat = 30

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.27, style: .continuous).fill(SD.tintSoft)
            .frame(width: size, height: size)
            .overlay(Text("{ }").font(.system(size: size * 0.38, weight: .bold, design: .monospaced)).foregroundStyle(SD.tint))
    }
}

// MARK: - History

private struct HistorySegment: View {
    let handle: TerminalHandle
    let session: TerminalSession
    let history: CommandHistory
    @State private var selected: UUID?

    var body: some View {
        let commands = history.commands(of: handle)
        VStack(alignment: .leading, spacing: 8) {
            Text("Commands in this shell, from shell integration").font(.system(size: 11.5)).foregroundStyle(SD.faint)
                .padding(.horizontal, 14).padding(.top, 12)
            if commands.isEmpty && running == nil {
                Text("Commands appear here as they end. A shell without shell integration reports none.")
                    .font(.system(size: 12.5)).foregroundStyle(SD.sub).padding(.horizontal, 14)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if let running {
                        row(mark: "●", colour: handle.attention.waiting ? SD.amber : SD.alive, command: running,
                            trailing: handle.attention.waiting ? "waiting" : "running")
                    }
                    ForEach(commands) { record in
                        VStack(alignment: .leading, spacing: 6) {
                            Button { selected = selected == record.id ? nil : record.id } label: {
                                row(mark: record.failed ? "✗" : "✓", colour: record.failed ? SD.red : SD.alive,
                                    command: record.command, trailing: trailing(record))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("history.\(record.command)")
                            if selected == record.id {
                                HStack(spacing: 8) {
                                    Button("Run Again") { runAgain(record) }
                                        .buttonStyle(SDButtonStyle(kind: .primary, height: 28))
                                    Button("Copy") { Clipboard.copy(record.command) }
                                        .buttonStyle(SDButtonStyle(kind: .secondary, height: 28))
                                }
                                .padding(.leading, 34).padding(.bottom, 8)
                            }
                        }
                        .background(selected == record.id ? SD.sel : .clear)
                    }
                }
            }
        }
    }

    /// What runs in the pane now, when it is not the shell at its prompt.
    private var running: String? {
        let program = handle.info.program
        guard !program.isEmpty, !RunningShells.isShell(program) else { return nil }
        return program
    }

    private func row(mark: String, colour: Color, command: String, trailing: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(mark).font(.system(size: 11, weight: .bold)).foregroundStyle(colour).frame(width: 12)
            Text(command).font(.system(size: 12, design: .monospaced)).lineLimit(2).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(trailing).font(.system(size: 11)).foregroundStyle(SD.faint).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14).padding(.vertical, 7)
        .contentShape(Rectangle())
    }

    /// Its duration when known, else when it ended.
    private func trailing(_ record: CommandRecord) -> String {
        if let ms = record.durationMs { return HistoryView.duration(ms) }
        return record.finished.formatted(date: .omitted, time: .shortened)
    }

    private func runAgain(_ record: CommandRecord) {
        session.send(Snippet(text: record.command, pressReturn: true), to: handle, run: true)
        selected = nil
    }
}

// MARK: - Info

private struct InfoSegment: View {
    let handle: TerminalHandle
    let connect: ConnectModel
    let forward: (TKTerminalPort) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                        if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5) }
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(row.0).font(.system(size: 12)).foregroundStyle(SD.sub).frame(width: 64, alignment: .leading)
                            Text(row.1.isEmpty ? "—" : row.1).font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(row.1.isEmpty ? SD.faint : SD.text)
                                .accessibilityIdentifier("info.\(row.0)")
                                .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                    }
                }
                .sdCard()
                if !handle.info.ports.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        SectionHeading(title: "Listening ports")
                        VStack(spacing: 0) {
                            ForEach(Array(handle.info.ports.enumerated()), id: \.offset) { index, port in
                                if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5) }
                                HStack(spacing: 10) {
                                    Text(":" + String(port.port)).font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(SD.tint)
                                    Text(port.process.isEmpty ? "—" : port.process).font(.system(size: 12))
                                        .foregroundStyle(SD.sub).lineLimit(1)
                                    Spacer(minLength: 0)
                                    if port.everywhere {
                                        Text("all addresses").font(.system(size: 11)).foregroundStyle(SD.faint)
                                    }
                                    Button(handle.isRemote ? "Forward" : "Open") { forward(port) }
                                        .buttonStyle(.plain)
                                        .font(.system(size: 12, weight: .medium)).foregroundStyle(SD.tint)
                                        .help(handle.isRemote ? "Open this port here (Port Forwarding)"
                                              : "Open it in the browser")
                                }
                                .padding(.horizontal, 12).padding(.vertical, 8)
                            }
                        }
                        .sdCard()
                    }
                }
            }
            .padding(12)
        }
    }

    private var rows: [(String, String)] {
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        return [
            ("Program", handle.info.program),
            ("Folder", folder.isEmpty ? "" : handle.tilde(folder)),
            ("Branch", handle.info.branch),
            ("Keeper", keeper),
            ("Held by", heldHere ? TerminalSession.deviceName : ""),
            ("Resume", handle.info.resume),
        ]
    }

    /// The pane's keeper is attached here now.
    private var heldHere: Bool {
        guard !handle.keeperID.isEmpty, case .running = handle.state else { return false }
        return true
    }

    private var keeper: String {
        guard let destination = handle.destination else { return handle.keeperID.isEmpty ? "" : "on this Mac" }
        guard !handle.keeperID.isEmpty else { return "none · a plain shell" }
        return "on " + (connect.savedHost(destination)?.title ?? handle.hostLabel)
    }
}
