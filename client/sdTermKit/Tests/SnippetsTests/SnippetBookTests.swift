//
//  @file        SnippetBookTests.swift
//  @description The user's snippets (SnippetBook.swift): what a snippet is called and where it shows; the library's
//               order, groups and sections; moving one by dragging, with only it changed while there is room and every
//               one numbered again when there is not; another device's changes in their order; a host taken out of
//               the snippets that named it; and the book surviving its file, private to the user, with a host this
//               build cannot read dropped.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//

import Foundation
import Testing
@testable import Snippets

struct SnippetBookTests {
    @Test func aSnippetIsCalledAndShowsWhereItShould() {
        let gpu = UUID()
        let watch = Snippet(name: " ", text: "\n  watch -n1 nvidia-smi \\\n  --format=csv")
        #expect(watch.title == "watch -n1 nvidia-smi \\" && watch.isComplete)
        #expect(watch.subtitle.isEmpty, "a nameless snippet's first line is its title, not repeated under it")
        #expect(Snippet(name: "Watch", text: "watch -n1 nvidia-smi").subtitle == "watch -n1 nvidia-smi")
        #expect(!Snippet(text: " \n ").isComplete)
        #expect(watch.shows(on: nil, named: "") && watch.shows(on: gpu, named: "gpu-box"))
        let onGPU = Snippet(text: "nvtop", hosts: [.saved(gpu), .named("lab")])
        #expect(onGPU.shows(on: gpu, named: "anything"))
        #expect(onGPU.shows(on: nil, named: "lab"))
        #expect(!onGPU.shows(on: UUID(), named: "gpu-box"))
        #expect(!onGPU.shows(on: nil, named: ""), "a pane on this Mac shows only the snippets for every host")
        #expect(SnippetHost(field: SnippetHost.saved(gpu).field) == .saved(gpu))
        #expect(SnippetHost(field: "name:lab") == .named("lab") && SnippetHost(field: "name:") == nil)
        #expect(SnippetHost(field: "id:not-a-uuid") == nil)
    }

    @Test func theLibraryKeepsItsOrderAndGroups() {
        var book = SnippetBook()
        let a = Snippet(name: "a", text: "a", group: "GPU")
        let b = Snippet(name: "b", text: "b")
        let c = Snippet(name: "c", text: "c", group: "Git")
        let d = Snippet(name: "d", text: "d", group: "GPU")
        for s in [a, b, c, d] { book.add(s) }
        #expect(book.snippets.map(\.name) == ["a", "b", "c", "d"])
        #expect(book.groups == ["GPU", "Git"])
        #expect(book.sections.map(\.group) == ["GPU", "Git", ""])
        #expect(book.sections[0].snippets.map(\.name) == ["a", "d"])
        let gpu = UUID()
        book.add(Snippet(id: b.id, name: "b", text: "b", hosts: [.saved(gpu)], order: book[b.id]!.order))
        #expect(book.shown(on: UUID(), named: "x").map(\.name) == ["a", "c", "d"])
        #expect(book.shown(on: gpu, named: "x").map(\.name) == ["a", "b", "c", "d"])
        book.forgetHost(.saved(gpu))
        #expect(book[b.id]!.hosts.isEmpty)
        book.remove(c.id)
        #expect(book.groups == ["GPU"])
    }

    @Test func movingASnippetChangesOnlyItWhileThereIsRoom() throws {
        var book = SnippetBook()
        let names = ["a", "b", "c"]
        let ids = names.map { _ in UUID() }
        for (i, name) in names.enumerated() { book.add(Snippet(id: ids[i], name: name, text: name)) }
        let before = book.snippets
        book.move(ids[2], before: ids[0], group: "Top")
        #expect(book.snippets.map(\.name) == ["c", "a", "b"])
        #expect(book[ids[2]]!.group == "Top")
        #expect(book[ids[0]] == before[0] && book[ids[1]] == before[1], "only the moved snippet changed")
        book.move(ids[2], before: nil, group: "")
        #expect(book.snippets.map(\.name) == ["a", "b", "c"])
        // Moved between the same two again and again, the orders meet; then every snippet is numbered anew.
        for _ in 0..<80 {
            book.move(ids[2], before: ids[1], group: "")
            book.move(ids[1], before: ids[2], group: "")
        }
        #expect(book.snippets.map(\.name) == ["a", "b", "c"])
        #expect(Set(book.snippets.map(\.order)).count == 3)
    }

    @Test func changesFromAnotherDeviceTakeTheirPlace() {
        var book = SnippetBook()
        let early = Snippet(name: "early", text: "1", order: 1)
        let late = Snippet(name: "late", text: "3", order: 3)
        book.receive(late)
        book.receive(early)
        book.receive(Snippet(name: "middle", text: "2", order: 2, modified: Date(timeIntervalSince1970: 5)))
        #expect(book.snippets.map(\.name) == ["early", "middle", "late"])
        #expect(book.snippets[1].modified == Date(timeIntervalSince1970: 5), "another device's date is kept")
    }

    @Test func theBookSurvivesItsFile() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SnippetBookStore(url: folder.appendingPathComponent("snippets.json"))
        #expect(store.load() == SnippetBook())
        var book = SnippetBook()
        book.add(Snippet(name: "w", text: "watch -n1 nvidia-smi", pressReturn: false, hosts: [.named("lab")],
                         group: "GPU"))
        try store.save(book)
        #expect(store.load() == book)
        let mode = try FileManager.default.attributesOfItem(atPath: store.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        let json = #"{"snippets":[{"id":"5D2B7C4E-5B8A-4E57-9A35-2E4C1C0F2A11","text":"ls","hosts":["id:x","name:lab"]}]}"#
        let older = try JSONDecoder().decode(SnippetBook.self, from: Data(json.utf8))
        #expect(older.snippets[0].hosts == [.named("lab")] && older.snippets[0].pressReturn)
        #expect(older.snippets[0].modified == Date(timeIntervalSince1970: 0))
    }
}
