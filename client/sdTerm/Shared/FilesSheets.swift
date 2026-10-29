//
//  @file        FilesSheets.swift
//  @description The file manager's sheets and questions (Docs/design/03-FILES.md §2, after SiliconDesk's sdfile): a
//               name taken where items go (Replace, Keep Both, Skip, Stop, Apply to All), the questions before deleting
//               for good, New Folder and Rename, Move To… and Copy To… a folder, and Get Info with its permissions.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  The questions are round 3's one dialog (SDDialog). The name taken says both items' size and date, as the Finder's
//  does, and offers Apply to All when items are left to place; going without an answer stops the change, as Stop.
//
//  Get Info follows sdfile's info.py: the kind, a folder's size counted as it grows, where it is, its dates, its owner
//  and group, what a link points to, and the nine rwx bits, which Apply sets as one change that can be undone.
//

import SDCoreBridge
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Questions

enum FilesQuestions {
    /// The question about a name taken where items go.
    @MainActor static func nameTaken(_ q: NameTakenQuestion, model: FilesModel) -> DialogContent {
        let box = DialogContent.CheckBox()
        let folder = (q.folder as NSString).lastPathComponent
        let answer = { (choice: SCAnswerNameTaken.Choice) in
            { (_: String) in model.answer(q, choice, forAll: box.on) }
        }
        return DialogContent(
            icon: .glyph("?", .neutral),
            title: "\u{201C}\(q.existing.name)\u{201D} is already in \u{201C}\(folder.isEmpty ? "/" : folder)\u{201D}",
            kicker: model.written(q.folder),
            paragraphs: ["Replace it with the one you're \(q.doing)? The one there goes to the Trash, so this can be undone."],
            details: [
                DialogContent.Detail(key: "There now", value: describe(q.existing)),
                DialogContent.Detail(key: q.doing.prefix(1).uppercased() + q.doing.dropFirst(), value: describe(q.incoming)),
            ],
            check: q.remaining > 0
                ? DialogContent.Check(label: "Apply to All (\(q.remaining) more)", box: box) : nil,
            actions: [
                DialogContent.Action(title: "Stop", kind: .secondary, run: answer(.stop)),
                DialogContent.Action(title: "Skip", kind: .secondary, run: answer(.skip)),
                DialogContent.Action(title: "Keep Both", kind: .secondary, run: answer(.keepBoth)),
                DialogContent.Action(title: "Replace", kind: .primary, run: answer(.replace)),
            ],
            cancel: { model.answer(q, .stop, forAll: false) })
    }

    private static func describe(_ item: FileItem) -> String {
        let size = item.folder ? "Folder" : FilesView.size(item.size)
        return "\(size) · \(item.modified.formatted(date: .abbreviated, time: .shortened))"
    }

    /// Delete Immediately: asked first, as it cannot be undone.
    @MainActor static func deleteImmediately(_ items: [FileItem], model: FilesModel) -> DialogContent {
        let what = items.count == 1 ? "\u{201C}\(items[0].name)\u{201D}" : "these \(items.count) items"
        return DialogContent(
            icon: .glyph("!", .error),
            title: "Delete \(what) immediately?",
            paragraphs: ["It is deleted for good from \(model.hostName). This cannot be undone."],
            actions: [
                DialogContent.Action(title: "Cancel", kind: .secondary, run: { _ in }),
                DialogContent.Action(title: "Delete", kind: .destructiveFill, run: { _ in model.deleteImmediately(items) }),
            ])
    }

    /// Empty Trash: asked first.
    @MainActor static func emptyTrash(model: FilesModel) -> DialogContent {
        DialogContent(
            icon: .glyph("!", .error),
            title: "Empty the Trash on \(model.hostName)?",
            paragraphs: ["Everything in it is deleted for good. This cannot be undone."],
            actions: [
                DialogContent.Action(title: "Cancel", kind: .secondary, run: { _ in }),
                DialogContent.Action(title: "Empty Trash", kind: .destructiveFill, run: { _ in model.emptyTrash() }),
            ])
    }

    /// New Folder and Rename: a name, in the dialog's field.
    @MainActor static func name(_ question: NameQuestion, model: FilesModel) -> DialogContent {
        DialogContent(
            icon: .glyph(question.glyph, .tint),
            title: question.title,
            kicker: model.shownPath,
            field: DialogContent.Field(label: "Name", secure: false, initial: question.initial),
            actions: [
                DialogContent.Action(title: "Cancel", kind: .secondary, run: { _ in }),
                DialogContent.Action(title: question.action, kind: .primary, run: { text in
                    let name = text.trimmingCharacters(in: .whitespaces)
                    guard !name.isEmpty else { return }
                    switch question.kind {
                    case .newFolder: model.newFolder(named: name)
                    case .rename(let item): model.rename(item, to: name)
                    }
                }),
            ])
    }
}

/// A name asked for: a new folder's, or an item's new one.
struct NameQuestion {
    enum Kind { case newFolder, rename(FileItem) }
    let kind: Kind

    static var newFolder: NameQuestion { NameQuestion(kind: .newFolder) }
    static func rename(_ item: FileItem) -> NameQuestion { NameQuestion(kind: .rename(item)) }

    var title: String {
        switch kind {
        case .newFolder: "New Folder"
        case .rename(let item): "Rename \u{201C}\(item.name)\u{201D}"
        }
    }

    var glyph: String {
        switch kind {
        case .newFolder: "+"
        case .rename: "Aa"
        }
    }

    var initial: String {
        switch kind {
        case .newFolder: "untitled folder"
        case .rename(let item): item.name
        }
    }

    var action: String {
        switch kind {
        case .newFolder: "Create"
        case .rename: "Rename"
        }
    }
}

// MARK: - Move To… and Copy To…

/// Items to move or copy, and which.
struct PlaceQuestion: Identifiable {
    let id = UUID()
    let items: [FileItem]
    let move: Bool
}

/// Where items go (Move To…, Copy To…): the host's folders from the one shown, opened one by one, and the button that
/// moves or copies there.
struct FolderChooser: View {
    let model: FilesModel
    let question: PlaceQuestion
    let done: () -> Void
    @State private var path = ""
    @State private var folders: [FileItem] = []
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                if let up = path == "/" || path.isEmpty ? nil : (path as NSString).deletingLastPathComponent {
                    Button { show(up) } label: { Label("Enclosing Folder", systemImage: "arrow.up") }
                }
                ForEach(folders) { folder in
                    Button { show(folder.path) } label: {
                        HStack(spacing: 10) {
                            FileIcon(item: folder, size: 22)
                            Text(folder.name).foregroundStyle(SD.text)
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(SD.faint)
                        }
                    }
                    .disabled(question.items.contains { $0.path == folder.path })
                }
                if let problem { Text(problem).foregroundStyle(SD.red) }
            }
            .navigationTitle((path as NSString).lastPathComponent.isEmpty ? "/" : (path as NSString).lastPathComponent)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: done) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(question.move ? "Move Here" : "Copy Here") {
                        model.place(question.items, into: path, move: question.move)
                        done()
                    }
                    .disabled(path.isEmpty)
                }
            }
        }
        .frame(minWidth: 380, minHeight: 440)
        .onAppear { show(model.path) }
    }

    private func show(_ folder: String) {
        model.folders(in: folder) { resolved, found, error in
            path = resolved
            folders = found
            problem = error
        }
    }
}

// MARK: - Get Info

/// Get Info of one item.
struct FileInfoSheet: View {
    let files: FilesModel
    @Bindable var info: FileInfoModel
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 14) {
                FileIcon(item: info.item, size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    Text(info.item.name).font(.system(size: 18, weight: .bold)).lineLimit(2).textSelection(.enabled)
                    Text(kind).font(.system(size: 12.5)).foregroundStyle(SD.sub)
                }
            }
            VStack(alignment: .leading, spacing: 8) {
                row("Size", sizeText)
                row("Where", files.written(info.item.location))
                if info.item.link { row("Links to", info.item.linkTarget) }
                row("Modified", info.item.modified.formatted(date: .abbreviated, time: .standard))
                if let changed = info.changed { row("Changed", changed.formatted(date: .abbreviated, time: .standard)) }
                if let trashedAt = info.item.trashedAt {
                    row("Deleted", trashedAt.formatted(date: .abbreviated, time: .standard))
                }
                if !info.item.trashedFrom.isEmpty { row("Was in", files.written(info.item.trashedFrom)) }
                if !info.owner.isEmpty { row("Owner", info.owner) }
                if !info.group.isEmpty { row("Group", info.group) }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.sheetField))
            permissions
            if let problem = info.problem {
                Text(problem).font(.system(size: 12.5)).foregroundStyle(SD.red)
            }
            HStack {
                Spacer()
                Button("Done") { close() }
                    .buttonStyle(.sdSecondary)
                    .keyboardShortcut(.cancelAction)
                Button("Apply") {
                    let (old, new) = (info.applied, info.mode)
                    files.setMode(info.item, from: old, to: new) { ok in if ok { info.applied = new } }
                }
                .buttonStyle(.sdPrimary)
                .disabled(info.mode == info.applied || files.running != nil)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(minWidth: 380)
        .background(SD.sheetCard)
        .onDisappear { info.stop() }
    }

    private var kind: String {
        let item = info.item
        if item.link { return item.broken ? "Broken link" : (item.folder ? "Link to Folder" : "Link") }
        if item.folder { return "Folder" }
        return item.type.localizedDescription ?? "Document"
    }

    private var sizeText: String {
        guard let size = info.size else { return info.counting ? "Counting…" : "—" }
        var text = FilesView.size(size)
        if let count = info.count { text += " · \(FilesModel.count(Int(count)))" }
        if info.counting { text += " · counting…" }
        return text
    }

    private func row(_ key: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(key).font(.system(size: 12.5)).foregroundStyle(SD.sub).frame(width: 78, alignment: .leading)
            Text(value).font(.system(size: 12.5)).foregroundStyle(SD.text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// The nine rwx bits: Owner, Group and Everyone by Read, Write and Execute, and the octal chmod takes.
    private var permissions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Permissions").font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(verbatim: String(info.mode & 0o7777, radix: 8)).font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(SD.sub)
            }
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 6) {
                GridRow {
                    Text("")
                    ForEach(["Read", "Write", "Execute"], id: \.self) { Text($0).font(.system(size: 11.5)).foregroundStyle(SD.faint) }
                }
                ForEach(Array(["Owner", "Group", "Everyone"].enumerated()), id: \.offset) { index, who in
                    GridRow {
                        Text(who).font(.system(size: 12.5)).foregroundStyle(SD.sub)
                        ForEach([4, 2, 1], id: \.self) { bit in
                            Toggle("", isOn: binding(UInt32(bit) << UInt32(3 * (2 - index))))
                                .labelsHidden()
                                #if os(macOS)
                                .toggleStyle(.checkbox)
                                #endif
                        }
                    }
                }
            }
        }
    }

    private func binding(_ bit: UInt32) -> Binding<Bool> {
        Binding(get: { info.mode & bit != 0 }, set: { on in info.mode = on ? info.mode | bit : info.mode & ~bit })
    }

    private func close() {
        info.stop()
        done()
    }
}
