//
//  @file        SnippetsModel.swift
//  @description The user's snippets in the app (Docs/design/04-APP.md §3, design ROUND3.md §3): the book, kept in a
//               file and synced through iCloud, with what each screen asks of it — the library's sections, the snippets
//               for a pane's host, and the names a snippet's hosts are shown by.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Kept in Application Support/sdTerm/snippets.json (Snippets' SnippetBookStore). A change made here is told to
//  `onChange`, for the sync to send; one from another device comes to `receive`. A host removed from the book is taken
//  out of the snippets that named it (`forgetHost`), so a snippet never names a host that is gone.
//

import Hosts
import SDCoreBridge
import Snippets
import SwiftUI

@MainActor @Observable
final class SnippetsModel {
    private(set) var book: SnippetBook
    /// The user changed a snippet here (not another device): for the sync to send.
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let store: SnippetBookStore

    init(store: SnippetBookStore) {
        self.store = store
        self.book = store.load()
    }

    func save(_ snippet: Snippet) {
        book.add(snippet)
        persist()
    }

    func remove(_ id: UUID) {
        book.remove(id)
        persist()
    }

    /// Dragged before `before` (nil: the end) in the section of `group`.
    func move(_ id: UUID, before: UUID?, group: String) {
        book.move(id, before: before, group: group)
        persist()
    }

    /// A host the snippets may name was removed.
    func forgetHost(_ host: SnippetHost) {
        let before = book
        book.forgetHost(host)
        if book != before { persist() }
    }

    /// Snippets another device added, changed or removed.
    func receive(_ snippets: [Snippet], removing removed: [UUID]) {
        for snippet in snippets { book.receive(snippet) }
        for id in removed { book.remove(id) }
        save(notify: false)
    }

    /// The snippets shown in `handle`'s pane: those for every host, and those for its host. A pane on this Mac shows
    /// those for every host.
    func shown(for handle: TerminalHandle?, connect: ConnectModel) -> [Snippet] {
        guard let destination = handle?.destination else { return book.shown(on: nil, named: "") }
        let saved = connect.savedHost(destination)
        return book.shown(on: saved?.id, named: saved == nil ? destination.host : "")
    }

    /// How a snippet's hosts are named: "All hosts", or their names, a saved host by its title.
    func hostsText(_ snippet: Snippet, connect: ConnectModel) -> String {
        guard !snippet.hosts.isEmpty else { return "All hosts" }
        return snippet.hosts.map { name(of: $0, connect: connect) }.joined(separator: ", ")
    }

    func name(of host: SnippetHost, connect: ConnectModel) -> String {
        switch host {
        case .saved(let id): connect.book[id]?.title ?? "a removed host"
        case .named(let name): name
        }
    }

    private func persist() {
        save(notify: true)
    }

    private func save(notify: Bool) {
        do {
            try store.save(book)
        } catch {
            NSLog("sdTerm: the snippets could not be saved: %@", String(describing: error))
        }
        if notify { onChange?() }
    }
}
