//
//  @file        SnippetsView.swift
//  @description The snippet library (design ROUND3.md §3.1, §3.4; Mac and iPad): a header with the count, a search
//               field and New Snippet; one section per group, each row with its handle, tile, name and first line,
//               the hosts it shows on, whether Run presses Return, and Edit; snippets reordered by dragging, into
//               another group too; and the empty library.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  A row dropped on another goes just before it, into its group; dropped on a section's foot, it goes to that group's
//  end (SnippetBook.move). While a search is typed the library is filtered and not reordered. The editor opens as a
//  sheet over the library (SnippetEditorSheet).
//

import Hosts
import Snippets
import SwiftUI
import UniformTypeIdentifiers

/// The snippet the editor is open on.
struct SnippetEditorItem: Identifiable {
    let snippet: Snippet
    let isNew: Bool
    var id: UUID { snippet.id }
}

struct SnippetsView: View {
    let snippets: SnippetsModel
    let connect: ConnectModel
    let syncing: Bool
    /// The search: the header's field on the iPad, the toolbar's on the Mac (`showsHeaderSearch` false).
    @Binding var search: String
    var showsHeaderSearch = true
    /// Bumped by the Mac toolbar's "+".
    var newSnippetRequest = 0
    @State private var editing: SnippetEditorItem?
    @State private var target: DropTarget?

    /// Where a dragged snippet would land: before a row, or at a section's end.
    private enum DropTarget: Hashable {
        case row(UUID)
        case foot(String)
    }

    var body: some View {
        Group {
            if snippets.book.snippets.isEmpty {
                empty
            } else {
                library
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(SD.bg)
        .onChange(of: newSnippetRequest) { newSnippet() }
        .sheet(item: $editing) { item in
            SnippetEditorSheet(snippets: snippets, connect: connect, snippet: item.snippet, isNew: item.isNew) {
                editing = nil
            }
        }
    }

    private func newSnippet() {
        editing = SnippetEditorItem(snippet: Snippet(), isNew: true)
    }

    // MARK: Library

    private var library: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 16)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 22) {
                    ForEach(sections, id: \.group) { section in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                Text((section.group.isEmpty ? "No group" : section.group).uppercased())
                                    .font(.system(size: 12, weight: .semibold)).tracking(0.5).foregroundStyle(SD.sub)
                                Text("\(section.snippets.count)").font(.system(size: 12)).foregroundStyle(SD.faint)
                            }
                            .padding(.leading, 4)
                            VStack(spacing: 0) {
                                ForEach(Array(section.snippets.enumerated()), id: \.element.id) { index, snippet in
                                    if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5).padding(.leading, 54) }
                                    row(snippet, group: section.group)
                                }
                                if search.isEmpty { sectionFoot(section.group) }
                            }
                            .sdCard()
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 24)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Snippets").font(.system(size: 22, weight: .bold))
                Text(countText).font(.system(size: 12.5)).foregroundStyle(SD.sub)
            }
            Spacer(minLength: 12)
            if showsHeaderSearch {
                SDSearchField(prompt: "Search snippets", text: $search, height: 34).frame(width: 240)
                Button(action: newSnippet) {
                    Label("New Snippet", systemImage: "plus")
                }
                .buttonStyle(.sdPrimary)
                .accessibilityIdentifier("snippets.new")
            }
        }
    }

    private var countText: String {
        let count = snippets.book.snippets.count
        let noun = count == 1 ? "snippet" : "snippets"
        return syncing ? "\(count) \(noun) · synced through iCloud" : "\(count) \(noun) · on this device"
    }

    private var sections: [(group: String, snippets: [Snippet])] {
        let query = search.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return snippets.book.sections }
        return snippets.book.sections.compactMap { section in
            let found = section.snippets.filter {
                $0.title.localizedCaseInsensitiveContains(query) || $0.text.localizedCaseInsensitiveContains(query)
                    || section.group.localizedCaseInsensitiveContains(query)
            }
            return found.isEmpty ? nil : (section.group, found)
        }
    }

    private func row(_ snippet: Snippet, group: String) -> some View {
        HStack(spacing: 12) {
            Text("≡").font(.system(size: 15)).foregroundStyle(SD.faint).frame(width: 12)
                .opacity(search.isEmpty ? 1 : 0)
            SnippetTile(size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(snippet.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                if !snippet.subtitle.isEmpty {
                    Text(snippet.subtitle).font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Text(snippets.hostsText(snippet, connect: connect)).font(.system(size: 12)).foregroundStyle(SD.sub)
                .lineLimit(1).truncationMode(.tail).frame(width: 150, alignment: .leading)
            Text(snippet.pressReturn ? "↵ Run" : "Paste only").font(.system(size: 12, weight: .medium))
                .foregroundStyle(snippet.pressReturn ? SD.tint : SD.faint).frame(width: 84, alignment: .leading)
            Button("Edit") { editing = SnippetEditorItem(snippet: snippet, isNew: false) }
                .buttonStyle(SDButtonStyle(kind: .secondary, height: 28))
                .accessibilityIdentifier("snippets.edit.\(snippet.title)")
        }
        .padding(.horizontal, 14)
        .frame(height: 54)
        .overlay(alignment: .top) { if target == .row(snippet.id) { Rectangle().fill(SD.tint).frame(height: 2) } }
        .contentShape(Rectangle())
        .draggable(snippet.id.uuidString) { lifted(snippet) }
        .dropDestination(for: String.self) { ids, _ in
            drop(ids, before: snippet.id, group: group)
        } isTargeted: { over in
            if over { target = .row(snippet.id) } else if target == .row(snippet.id) { target = nil }
        }
        .contextMenu {
            Button("Edit…") { editing = SnippetEditorItem(snippet: snippet, isNew: false) }
            Button("Copy Text") { Clipboard.copy(snippet.text) }
        }
    }

    /// The end of a section: a snippet dropped here goes last in its group.
    private func sectionFoot(_ group: String) -> some View {
        let id = DropTarget.foot(group)
        return Rectangle().fill(target == id ? SD.tint : .clear).frame(height: 2)
            .frame(maxWidth: .infinity).frame(height: 10)
            .contentShape(Rectangle())
            .dropDestination(for: String.self) { ids, _ in
                drop(ids, before: next(after: group), group: group)
            } isTargeted: { over in
                if over { target = id } else if target == id { target = nil }
            }
    }

    /// The first snippet after `group`'s last one in the library's order, so a drop at its foot lands at its end.
    private func next(after group: String) -> UUID? {
        let all = snippets.book.snippets
        guard let last = all.lastIndex(where: { $0.group == group }), last + 1 < all.count else { return nil }
        return all[last + 1].id
    }

    private func drop(_ ids: [String], before: UUID?, group: String) -> Bool {
        target = nil
        guard search.isEmpty, let first = ids.first, let id = UUID(uuidString: first), snippets.book[id] != nil,
              id != before else { return false }
        snippets.move(id, before: before, group: group)
        return true
    }

    /// The row as it is dragged (ROUND3.md §3.1): lifted on the card colour, ringed in tint, tilted.
    private func lifted(_ snippet: Snippet) -> some View {
        HStack(spacing: 12) {
            SnippetTile(size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(snippet.title).font(.system(size: 13.5, weight: .medium)).lineLimit(1)
                if !snippet.subtitle.isEmpty {
                    Text(snippet.subtitle).font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(1)
                }
            }
        }
        .padding(.horizontal, 14).frame(width: 360, height: 54, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SD.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SD.tint, lineWidth: 1))
        .shadow(color: .black.opacity(0.25), radius: 16, y: 14)
        .rotationEffect(.degrees(-0.6))
    }

    // MARK: Empty

    private var empty: some View {
        VStack(spacing: 14) {
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(SD.tintSoft).frame(width: 64, height: 64)
                .overlay(Text("{ }").font(.system(size: 24, weight: .bold, design: .monospaced)).foregroundStyle(SD.tint))
            Text("No snippets yet").font(.system(size: 22, weight: .bold))
            Text("Save the commands you type often. Run one from the terminal's side panel or the key row's { } key. "
                 + "Snippets sync to your other devices.")
                .font(.system(size: 14)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
            Button(action: newSnippet) { Label("New Snippet", systemImage: "plus") }.buttonStyle(.sdPrimary)
                .accessibilityIdentifier("snippets.new")
        }
        .frame(maxWidth: 440)
        .padding(24)
    }
}
