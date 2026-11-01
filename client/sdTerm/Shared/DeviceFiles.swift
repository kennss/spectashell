//
//  @file        DeviceFiles.swift
//  @description This device's own files in the file manager (Docs/design/03-FILES.md §2.1): the place a pane opens
//               beside a host — the Mac's home, or on the iPad and iPhone the app's Documents (Files' On My iPad ›
//               SpectaShell) and the folders the user picked in Files — reached by the core without SSH
//               (Destination.this_device).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-11-01
//
//  The core does the work on these files as on a host's (core/internal/files' Device); the app tells it the folders at
//  Start (`home`, `downloads`, `trash`).
//
//  iOS lets an app reach no files but its own and those the user gives it: a folder picked in Files (iCloud Drive, a
//  drive on USB, another app's) is kept as a security-scoped bookmark — this device's, never synced, a bookmark naming
//  a place on one device — and the app keeps access to it from launch until it is removed, so the core's reads and
//  writes there are allowed. A bookmark found stale (the folder moved) is made again from where it now is; one that no
//  longer resolves is dropped.
//

import Foundation
import Observation
import SDCoreBridge

/// This device's own files.
enum DeviceFiles {
    /// The file manager's destination for them.
    static let destination = SCDestination.with { $0.thisDevice = true }

    /// What a pane showing them is called.
    @MainActor static var name: String {
        #if os(macOS)
        "This Mac"
        #else
        UIDeviceKind.isPad ? "This iPad" : "This iPhone"
        #endif
    }

    /// The symbol of the device.
    @MainActor static var symbol: String {
        #if os(macOS)
        "laptopcomputer"
        #else
        UIDeviceKind.isPad ? "ipad" : "iphone"
        #endif
    }

    /// The home the pane opens at: the user's on the Mac (the app is not sandboxed there), the app's Documents on the
    /// iPad and iPhone, which Files shows as the app's folder.
    static var home: URL {
        #if os(macOS)
        DemoMode.subfolder("home") ?? FileManager.default.homeDirectoryForCurrentUser
        #else
        URL.documentsDirectory
        #endif
    }

    /// Where a drop on a pane's terminal goes on this device: the Mac's Downloads, the app's Documents elsewhere.
    static var downloads: URL {
        #if os(macOS)
        home.appendingPathComponent("Downloads", isDirectory: true)
        #else
        URL.documentsDirectory
        #endif
    }

    /// `downloads` as a sentence names it: "Downloads" on the Mac; elsewhere the app's folder as Files shows it. A page
    /// said "Saved … to Downloads" on the iPad until 2026-10-29, where no Downloads folder had it.
    static var downloadsName: String {
        #if os(macOS)
        "Downloads"
        #else
        "the \(AppName.shown) folder in Files"
        #endif
    }

    /// The folder of the Trash the core keeps where no command runs (the iPad and iPhone): a hidden `.Trash` in the
    /// app's Documents, which Files does not show, whose records of items there are relative to Documents, as iOS may
    /// move the app's folder at an update; nil on the Mac, whose Trash is the Finder's.
    static var trash: URL? {
        #if os(macOS)
        nil
        #else
        URL.documentsDirectory.appendingPathComponent(".Trash", isDirectory: true)
        #endif
    }
}

#if os(iOS)
import UIKit

/// Whether this is an iPad, for names.
enum UIDeviceKind {
    @MainActor static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
}
#endif

/// A folder the user picked in Files, kept for this device's pane.
struct PickedFolder: Identifiable, Hashable {
    let id: UUID
    let url: URL
    var name: String { url.lastPathComponent }
    var path: String { url.path(percentEncoded: false) }
}

/// The folders picked in Files, held open from launch (see the file's notes). The Mac reaches every folder of its own,
/// so it keeps none.
@MainActor @Observable
final class PickedFolders {
    static let shared = PickedFolders()
    static let key = "files.pickedFolders"

    private(set) var folders: [PickedFolder] = []

    private init() {
        #if os(iOS)
        let saved = AppDefaults.store.array(forKey: Self.key) as? [Data] ?? []
        var changed = false
        for data in saved {
            var stale = false
            guard let url = try? URL(resolvingBookmarkData: data, bookmarkDataIsStale: &stale),
                  url.startAccessingSecurityScopedResource() else {
                changed = true
                continue
            }
            if stale { changed = true }
            folders.append(PickedFolder(id: UUID(), url: url))
        }
        if changed { save() }
        #endif
    }

    /// Keeps a folder picked in Files, and access to it; one kept already is not kept twice.
    func add(_ url: URL) {
        #if os(iOS)
        guard !folders.contains(where: { $0.url.standardizedFileURL == url.standardizedFileURL }),
              url.startAccessingSecurityScopedResource() else { return }
        folders.append(PickedFolder(id: UUID(), url: url))
        save()
        #endif
    }

    /// Lets a folder go.
    func remove(_ id: UUID) {
        guard let index = folders.firstIndex(where: { $0.id == id }) else { return }
        folders[index].url.stopAccessingSecurityScopedResource()
        folders.remove(at: index)
        save()
    }

    /// The folder picked that holds `path`, if any.
    func folder(holding path: String) -> PickedFolder? {
        folders.first { path == $0.path || path.hasPrefix($0.path.hasSuffix("/") ? $0.path : $0.path + "/") }
    }

    private func save() {
        let bookmarks = folders.compactMap { try? $0.url.bookmarkData() }
        AppDefaults.store.set(bookmarks, forKey: Self.key)
    }
}
