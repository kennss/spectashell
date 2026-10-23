//
//  @file        SnippetEditorSheet.swift
//  @description New Snippet and Edit Snippet (design ROUND3.md §3.2): its name, its text in a terminal-coloured block,
//               whether Run presses Return after it, where it shows (all hosts, or chosen ones as chips), its group,
//               and Delete Snippet — in the same sheet as the host editor.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The chosen hosts are the app's hosts and, on the Mac, those of ~/.ssh/config (by alias). A group is a name: one of
//  the groups the snippets have, or a new one typed in.
//

import Hosts
import Snippets
import SwiftUI

struct SnippetEditorSheet: View {
    let snippets: SnippetsModel
    let connect: ConnectModel
    let isNew: Bool
    let done: () -> Void
    @State private var snippet: Snippet
    @State private var chosen: Bool
    @State private var newGroup = ""
    @State private var naming = false
    @State private var deleting = false

    init(snippets: SnippetsModel, connect: ConnectModel, snippet: Snippet, isNew: Bool, done: @escaping () -> Void) {
        self.snippets = snippets
        self.connect = connect
        self.isNew = isNew
        self.done = done
        _snippet = State(initialValue: snippet)
        _chosen = State(initialValue: !snippet.hosts.isEmpty)
    }

    var body: some View {
        SDSheet(title: isNew ? "New Snippet" : "Edit Snippet", confirm: "Save", canConfirm: canSave, onConfirm: save,
                onCancel: done) {
            FormSection {
                FormRow(label: "Name") {
                    FormField(prompt: "Optional: the first line names it", text: $snippet.name)
                        .accessibilityIdentifier("snippet.name")
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("Text").font(.system(size: FormRow<EmptyView>.textSize))
                    TextEditor(text: $snippet.text)
                        .font(.system(size: 12.5, design: .monospaced))
                        .lineSpacing(5) // 20 pt lines, as the design draws the block
                        .scrollContentBackground(.hidden)
                        .foregroundStyle(SD.termFg)
                        .plainEntry()
                        .padding(8)
                        .frame(minHeight: 110)
                        .accessibilityIdentifier("snippet.text")
                        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.termBg))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(SD.sep, lineWidth: 1))
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            FormSection(footer: snippet.pressReturn ? "Run sends the text and Return. Paste sends only the text."
                        : "Run and Paste both send only the text.") {
                HStack {
                    Text("Press Return after it").font(.system(size: FormRow<EmptyView>.textSize))
                    Spacer(minLength: 10)
                    Toggle("", isOn: $snippet.pressReturn).labelsHidden().toggleStyle(.switch)
                }
                .padding(.horizontal, 14).frame(minHeight: FormRow<EmptyView>.rowHeight)
            }
            FormSection(title: "Where it shows", footer: whereFooter) {
                FormRow(label: "Hosts") {
                    Picker("", selection: $chosen) {
                        Text("All Hosts").tag(false)
                        Text("Chosen Hosts").tag(true)
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                if chosen {
                    FormRow(label: "Chosen") { chips }
                }
                FormRow(label: "Group") { groupPicker }
            }
            if !isNew {
                FormSection {
                    FormDestructiveRow(title: "Delete Snippet") { deleting = true }.accessibilityIdentifier("snippet.delete")
                }
            }
        }
        .confirmationDialog("Delete \(snippet.title)?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Snippet", role: .destructive) {
                snippets.remove(snippet.id)
                done()
            }
        } message: {
            Text("It is deleted on all your devices.")
        }
        .alert("New Group", isPresented: $naming) {
            TextField("Name", text: $newGroup)
            Button("Cancel", role: .cancel) { newGroup = "" }
            Button("Add") {
                let name = newGroup.trimmingCharacters(in: .whitespaces)
                if !name.isEmpty { snippet.group = name }
                newGroup = ""
            }
        }
    }

    // MARK: Hosts

    private var chips: some View {
        FlowLayout(spacing: 6) {
            ForEach(snippet.hosts, id: \.self) { host in
                Button {
                    snippet.hosts.removeAll { $0 == host }
                } label: {
                    HStack(spacing: 5) {
                        Text(snippets.name(of: host, connect: connect))
                        Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(SD.tint)
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(SD.tintSoft))
                }
                .buttonStyle(.plain)
                .help("Remove")
            }
            Menu {
                ForEach(addable, id: \.0) { host, name in
                    Button(name) { snippet.hosts.append(host) }
                }
            } label: {
                Text("+ Add").font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.sub)
                    .padding(.horizontal, 10).frame(height: 26)
                    .overlay(Capsule().stroke(SD.sub, style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .disabled(addable.isEmpty)
        }
        .padding(.vertical, 8)
    }

    /// The hosts not chosen yet: the app's, then ~/.ssh/config's.
    private var addable: [(SnippetHost, String)] {
        let saved = connect.book.hosts.map { (SnippetHost.saved($0.id), $0.title) }
        let config = connect.configHosts.map { (SnippetHost.named($0.alias), $0.alias) }
        return (saved + config).filter { !snippet.hosts.contains($0.0) }
    }

    private var whereFooter: String {
        guard chosen else { return "Shown in every pane." }
        let names = snippet.hosts.map { snippets.name(of: $0, connect: connect) }
        switch names.count {
        case 0: return "Choose the hosts it shows on."
        case 1: return "Shown only in panes on \(names[0])."
        default: return "Shown only in panes on \(names.dropLast().joined(separator: ", ")) and \(names.last!)."
        }
    }

    // MARK: Group

    private var groupPicker: some View {
        Picker("", selection: Binding(get: { snippet.group }, set: { value in
            if value == Self.newGroupTag { naming = true } else { snippet.group = value }
        })) {
            Text("None").tag("")
            ForEach(groups, id: \.self) { Text($0).tag($0) }
            Divider()
            Text("New Group…").tag(Self.newGroupTag)
        }
        .labelsHidden().fixedSize()
    }

    /// A tag no group can have: groups are trimmed names.
    private static let newGroupTag = " new"

    private var groups: [String] {
        var groups = snippets.book.groups
        if !snippet.group.isEmpty && !groups.contains(snippet.group) { groups.append(snippet.group) }
        return groups
    }

    private var canSave: Bool {
        snippet.isComplete && (!chosen || !snippet.hosts.isEmpty)
    }

    private func save() {
        if !chosen { snippet.hosts = [] }
        snippet.name = snippet.name.trimmingCharacters(in: .whitespaces)
        snippets.save(snippet)
        done()
    }
}

/// Lays its views out in rows, wrapping to the next row when one is full (the editor's host chips).
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let width = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y + (row.height - size.height) / 2), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row {
        var indices: [Int] = []
        var width: CGFloat = 0
        var height: CGFloat = 0
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var row = Row()
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            let needed = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            if needed > width && !row.indices.isEmpty {
                rows.append(row)
                row = Row()
            }
            row.width = row.indices.isEmpty ? size.width : row.width + spacing + size.width
            row.height = max(row.height, size.height)
            row.indices.append(index)
        }
        if !row.indices.isEmpty { rows.append(row) }
        return rows
    }
}
