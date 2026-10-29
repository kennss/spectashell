//
//  @file        HostFiles.swift
//  @description Files between this device and a pane's host (Docs/design/03-FILES.md §1): what is dropped or picked for
//               a pane on a host is uploaded into the user's Downloads there and its path typed, as sdterm types a
//               dropped file's path; a path printed in such a pane is checked on the host and opened by downloading it.
//               A transfer's progress, for the pane's status line.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The core reads and writes the files on this device by path (Upload.local_path, Download.local_path). A file dropped
//  from the Finder is read where it is; anything else — a photo, a file from another app on the iPad — is first copied
//  by the system into a place it gives for the moment, then by this app into its caches (`stage`), and removed once its
//  upload ended. Downloads go to the caches too, a folder per download so two files of one name do not meet; the system
//  clears caches when it needs room.
//
//  Paths are typed once every upload of the drop ended, in the drop's order, those that failed left out, so a command
//  being written gets them in one go.
//

import CoreTransferable
import Foundation
import Observation
import SDCoreBridge
import TerminalKit
import UniformTypeIdentifiers

/// One file on its way to or from a host.
@MainActor @Observable
final class FileTransfer: Identifiable {
    enum State: Equatable {
        case running
        case done(remotePath: String)
        case failed(String)
        case cancelled
    }

    let id: UInt64
    let name: String
    let isUpload: Bool
    var done: Int64 = 0
    /// The file's size; 0 while not known.
    var total: Int64 = 0
    var state = State.running

    init(id: UInt64, name: String, isUpload: Bool) {
        self.id = id
        self.name = name
        self.isUpload = isUpload
    }

    /// How far it is, 0…1; nil while the size is not known.
    var fraction: Double? {
        total > 0 ? min(1, Double(done) / Double(total)) : nil
    }
}

/// A file of this device ready to upload: where the core reads it, its name, and whether it is the app's copy to remove.
struct StagedFile: Sendable {
    let url: URL
    let name: String
    let isCopy: Bool
}

@MainActor
enum HostFiles {
    /// The app's caches for files on their way: Uploads/ and Downloads/.
    nonisolated static func cacheFolder(_ name: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sdTerm-\(name)", isDirectory: true)
    }

    /// The files in what was dropped: a file of this Mac as it is, anything else copied into the caches. Text is not
    /// taken (sdterm.md §2.5: a text file cannot be told from plain text; paste does that job).
    static func stage(_ providers: [NSItemProvider]) async -> [StagedFile] {
        var out: [StagedFile] = []
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier),
               let url = await fileURL(provider) {
                out.append(StagedFile(url: url, name: url.lastPathComponent, isCopy: false))
                continue
            }
            guard let type = provider.registeredTypeIdentifiers.compactMap(UTType.init).first(where: {
                $0.conforms(to: .data) && !$0.conforms(to: .text)
            }) else { continue }
            if let staged = await copy(provider, type: type) { out.append(staged) }
        }
        return out
    }

    /// Files picked from another app (the iPad's Files): each copied into the caches while the app may read it.
    static func stage(picked urls: [URL]) -> [StagedFile] {
        urls.compactMap { url in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let folder = cacheFolder("Uploads").appendingPathComponent(UUID().uuidString, isDirectory: true)
            let target = folder.appendingPathComponent(url.lastPathComponent)
            do {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: url, to: target)
            } catch {
                return nil
            }
            return StagedFile(url: target, name: url.lastPathComponent, isCopy: true)
        }
    }

    private static func fileURL(_ provider: NSItemProvider) async -> URL? {
        let item = try? await provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier)
        if let url = item as? URL { return url }
        if let data = item as? Data { return URL(dataRepresentation: data, relativeTo: nil) }
        return nil
    }

    /// Copies a provider's file representation into the caches; the system's copy lasts only for its callback.
    private static func copy(_ provider: NSItemProvider, type: UTType) async -> StagedFile? {
        let folder = cacheFolder("Uploads").appendingPathComponent(UUID().uuidString, isDirectory: true)
        let suggested = provider.suggestedName
        return await withCheckedContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type.identifier) { url, _ in
                guard let url else {
                    continuation.resume(returning: nil)
                    return
                }
                var name = url.lastPathComponent
                if let suggested, !suggested.isEmpty {
                    // A photo's suggested name has no extension; the file the system made has the type's.
                    name = (suggested as NSString).pathExtension.isEmpty && !url.pathExtension.isEmpty
                        ? suggested + "." + url.pathExtension : suggested
                }
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let target = folder.appendingPathComponent(name)
                    try FileManager.default.copyItem(at: url, to: target)
                    continuation.resume(returning: StagedFile(url: target, name: name, isCopy: true))
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    /// Uploads `files` to `handle`'s host, then types the paths they got there, in their order.
    static func upload(_ files: [StagedFile], to handle: TerminalHandle, session: TerminalSession) {
        guard !files.isEmpty else { return }
        var paths = [String?](repeating: nil, count: files.count)
        var left = files.count
        for (index, file) in files.enumerated() {
            session.upload(file.url, name: file.name, to: handle) { transfer in
                if case .done(let remote) = transfer.state { paths[index] = remote }
                if file.isCopy { try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent()) }
                left -= 1
                guard left == 0 else { return }
                let typed = paths.compactMap { $0 }
                guard !typed.isEmpty else { return }
                session.send(TKTerminalInput.with {
                    $0.terminalID = handle.id
                    $0.paste = TerminalDrop.typed(typed)
                })
            }
        }
    }

    /// Downloads `remotePath` from `handle`'s host into the caches, then hands the local file to `open`.
    static func open(_ remotePath: String, of handle: TerminalHandle, session: TerminalSession,
                     open: @escaping (URL) -> Void) {
        let folder = cacheFolder("Downloads").appendingPathComponent(UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            return
        }
        let local = folder.appendingPathComponent((remotePath as NSString).lastPathComponent)
        session.download(remotePath, of: handle, to: local) { transfer in
            if case .done = transfer.state { open(local) }
        }
    }
}

/// A photo or video picked from the library (PhotosPicker), received as a file the app copies into its caches.
struct PickedFile: Transferable {
    let staged: StagedFile

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in try PickedFile(received.file) }
        FileRepresentation(importedContentType: .movie) { received in try PickedFile(received.file) }
    }

    /// The system's file lasts only while it is handed over: it is copied.
    private init(_ file: URL) throws {
        let folder = HostFiles.cacheFolder("Uploads").appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let target = folder.appendingPathComponent(file.lastPathComponent)
        try FileManager.default.copyItem(at: file, to: target)
        staged = StagedFile(url: target, name: file.lastPathComponent, isCopy: true)
    }
}
