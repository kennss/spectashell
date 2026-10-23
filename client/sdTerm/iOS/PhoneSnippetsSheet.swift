//
//  @file        PhoneSnippetsSheet.swift
//  @description The iPhone's snippets sheet (design ROUND3.md §3.3), which the key row's { } opens over the terminal: a
//               medium-detent sheet titled Snippets with Done and a search, the snippets for the pane's host in lists
//               by group, and a tapped snippet opened to its full text with Run, Paste and Edit.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The iPad's side panel does this beside the terminal (TerminalSidePanel's Snippets); a phone has no room beside it,
//  and a menu, as the key row's { } is on the iPad, shows a snippet's name but not its text. Run and Paste send the
//  snippet as one paste (TerminalSession.send) and close the sheet, so the terminal and what the snippet did show.
//

import Hosts
import Snippets
import SwiftUI
import TerminalKit

struct PhoneSnippetsSheet: View {
    @Environment(\.dismiss) private var dismiss
    let handle: TerminalHandle
    let session: TerminalSession
    let snippets: SnippetsModel
    let connect: ConnectModel
    @State private var search = ""
    @State private var expanded: UUID?
    @State private var editing: SnippetEditorItem?

    /// ROUND3.md §3.3: 64% of the screen, over the terminal.
    static let detent = PresentationDetent.fraction(0.64)

    var body: some View {
        NavigationStack {
            Group {
                if shown.isEmpty {
                    empty
                } else {
                    list
                }
            }
            .background(SD.bg)
            .navigationTitle("Snippets")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search snippets")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { edit(nil) } label: { Image(systemName: "plus") }.accessibilityLabel("New Snippet")
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.fontWeight(.semibold) }
            }
        }
        .presentationDetents([Self.detent, .large])
        .presentationDragIndicator(.visible)
        .sheet(item: $editing) { item in
            SnippetEditorSheet(snippets: snippets, connect: connect, snippet: item.snippet, isNew: item.isNew) {
                editing = nil
            }
        }
    }

    private var shown: [Snippet] { snippets.shown(for: handle, connect: connect) }

    private var list: some View {
        List {
            ForEach(groups, id: \.name) { group in
                Section(group.name.isEmpty ? "Snippets" : group.name) {
                    ForEach(group.snippets) { snippet in row(snippet) }
                }
            }
            Section {} footer: {
                Text("Snippets for \(hostName) and for all hosts.")
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .overlay {
            if groups.isEmpty { ContentUnavailableView.search(text: search) }
        }
    }

    /// The shown snippets that match the search, by group in the order the groups first come.
    private var groups: [(name: String, snippets: [Snippet])] {
        let query = search.trimmingCharacters(in: .whitespaces)
        var out: [(name: String, snippets: [Snippet])] = []
        for snippet in shown where query.isEmpty || snippet.title.localizedCaseInsensitiveContains(query)
            || snippet.text.localizedCaseInsensitiveContains(query) || snippet.group.localizedCaseInsensitiveContains(query) {
            if let index = out.firstIndex(where: { $0.name == snippet.group }) {
                out[index].snippets.append(snippet)
            } else {
                out.append((snippet.group, [snippet]))
            }
        }
        return out
    }

    /// A snippet: its tile, name and first line; tapped, its full text and Run, Paste, Edit.
    private func row(_ snippet: Snippet) -> some View {
        let open = expanded == snippet.id
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.snappy(duration: 0.2)) { expanded = open ? nil : snippet.id }
            } label: {
                HStack(spacing: 12) {
                    SnippetTile(size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(snippet.title).font(.system(size: 16, weight: .medium))
                            .foregroundStyle(open ? SD.tint : SD.text).lineLimit(1)
                        Text(verbatim: snippet.subtitle).font(.system(size: 12, design: .monospaced))
                            .foregroundStyle(SD.sub).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("sheet.snippet.\(snippet.title)")
            if open {
                Text(verbatim: snippet.text).font(.system(size: 12.5, design: .monospaced)).foregroundStyle(SD.termFg)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.termBg))
                HStack(spacing: 8) {
                    Button("▶ Run") { send(snippet, run: true) }
                        .buttonStyle(SDButtonStyle(kind: .primary, height: 34))
                        .accessibilityIdentifier("sheet.run")
                    Button("Paste") { send(snippet, run: false) }
                        .buttonStyle(SDButtonStyle(kind: .secondary, height: 34))
                    Button("Edit") { edit(snippet) }
                        .buttonStyle(SDButtonStyle(kind: .secondary, height: 34))
                }
            }
        }
        .padding(.vertical, 4)
        .listRowBackground(SD.card)
    }

    private var empty: some View {
        VStack(spacing: 10) {
            SnippetTile(size: 48)
            Text("No snippets for \(hostName)").font(.system(size: 17, weight: .semibold)).multilineTextAlignment(.center)
            Text("Save a command you type often, then run it from here.").font(.system(size: 14))
                .foregroundStyle(SD.sub).multilineTextAlignment(.center)
            Button("New Snippet") { edit(nil) }.buttonStyle(SDButtonStyle(kind: .primary, height: 40))
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var hostName: String {
        guard let destination = handle.destination else { return "this device" }
        return connect.savedHost(destination)?.title ?? handle.hostLabel
    }

    private func send(_ snippet: Snippet, run: Bool) {
        session.send(snippet, to: handle, run: run)
        dismiss()
    }

    /// The editor on `snippet`, or on a new one for the pane's host (as the side panel's New Snippet).
    private func edit(_ snippet: Snippet?) {
        if let snippet {
            editing = SnippetEditorItem(snippet: snippet, isNew: false)
            return
        }
        var new = Snippet()
        if let destination = handle.destination {
            new.hosts = [connect.savedHost(destination).map { .saved($0.id) } ?? .named(destination.host)]
        }
        editing = SnippetEditorItem(snippet: new, isNew: true)
    }
}
