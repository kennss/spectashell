//
//  @file        FilesPlaces.swift
//  @description The file manager's places (Docs/design/03-FILES.md §2, after SiliconDesk's sdfile sidebar): the host's
//               home and user folders, its ComfyUI folders and the computer, the user's favourite folders of it, its
//               Trash and its disks — as rows in the window's sidebar under SFTP (the Mac and the iPad) and as the path
//               bar's host menu (every device, the iPhone's only one).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  The design handoff draws no sidebar of the file manager's own (README §5): the window's sidebar takes its places
//  while SFTP is shown with a host open, as the Finder's sidebar lists its places, so the page keeps its path bar and
//  table as drawn. They are set under SFTP's row, indented, headed by the host's tile and name (Kennt, 2026-10-30, a
//  review: at the foot of the list, under Library, they read as the app's own menu). Favourites belong to a host of the book and sync with it (HostBook's SavedFavourite); a host of
//  ~/.ssh/config has none. Items dropped on a place's row go into it (`drop`).
//
//  This device on the iPad and iPhone shows its home (the app's Documents) and, under Folders, the folders the user
//  picked in Files (PickedFolders, 03-FILES.md §2.1), with Add Folder… to pick another and Remove to let one go.
//

import Hosts
import SDCoreBridge
import SwiftUI

/// A row of the places.
struct FilesPlace: Identifiable, Hashable {
    enum Kind: Hashable { case place, favourite(UUID), trash, disk, picked(UUID) }
    let kind: Kind
    let name: String
    let path: String
    let symbol: String

    var id: String { "\(kind)|\(path)" }
}

extension FilesModel {
    /// The places of the host shown, in the sidebar's order and under its headings: places, favourites, the Trash,
    /// then disks.
    func placeRows(favourites: [SavedFavourite]) -> (places: [FilesPlace], favourites: [FilesPlace], disks: [FilesPlace]) {
        var places = self.places.map { FilesPlace(kind: .place, name: $0.name, path: $0.path, symbol: Self.symbol($0.kind)) }
        if !trashFolder.isEmpty {
            places.append(FilesPlace(kind: .trash, name: "Trash", path: trashFolder, symbol: "trash"))
        }
        let favourites = favourites.map { FilesPlace(kind: .favourite($0.id), name: $0.name, path: $0.path, symbol: "folder") }
        var disks = self.disks.map { FilesPlace(kind: .disk, name: $0.name, path: $0.path, symbol: Self.symbol($0.kind)) }
        if isDevice {
            disks += PickedFolders.shared.folders.map {
                FilesPlace(kind: .picked($0.id), name: $0.name, path: $0.path, symbol: "folder")
            }
        }
        return (places, favourites, disks)
    }

    /// The heading of the last rows: this device's folders picked in Files, a host's disks.
    var disksHeading: String { isDevice && Self.picksFolders ? "Folders" : "Disks" }

    /// Whether this device keeps folders picked in Files (iOS: an app reaches nothing else of its own).
    static var picksFolders: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    private static func symbol(_ kind: SCPlace.Kind) -> String {
        switch kind {
        case .home: "house"
        case .desktop: "menubar.dock.rectangle"
        case .documents: "doc"
        case .downloads: "arrow.down.circle"
        case .comfyui: "sparkles"
        case .computer: "desktopcomputer"
        case .network: "network"
        default: "externaldrive"
        }
    }

    /// Whether the folder shown is a favourite of its host.
    func isFavourite(in favourites: [SavedFavourite]) -> Bool {
        favourites.contains { $0.path == path }
    }
}

/// The places as rows of the window's sidebar, under the host's name.
struct FilesPlacesSection: View {
    let model: FilesModel
    let connect: ConnectModel
    /// A row chosen: the window shows the file manager on its folder.
    let open: (String) -> Void
    let rowText: CGFloat
    let rowHeight: CGFloat
    @State private var picking = false

    var body: some View {
        let favourites = model.hostID.map { connect.book.favourites(of: $0) } ?? []
        let rows = model.placeRows(favourites: favourites)
        VStack(alignment: .leading, spacing: 2) {
            // The place's tile beside its name, so the rows read as that host's, not the app's.
            HStack(spacing: 6) {
                HostTile(look: connect.look(of: model.destination), size: 14, radius: 4)
                Text(model.hostName).font(.system(size: 11, weight: .semibold)).foregroundStyle(SD.faint).lineLimit(1)
            }
            .padding(.top, 6).padding(.bottom, 5).padding(.horizontal, 8)
            .accessibilityElement(children: .combine)
            ForEach(rows.places) { row($0) }
            if !rows.favourites.isEmpty {
                heading("Favourites")
                ForEach(rows.favourites) { row($0) }
            }
            if !rows.disks.isEmpty || model.isDevice && FilesModel.picksFolders {
                heading(model.disksHeading)
                ForEach(rows.disks) { row($0) }
            }
            if model.isDevice && FilesModel.picksFolders {
                Button { picking = true } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "folder.badge.plus").font(.system(size: rowText - 1)).foregroundStyle(SD.tint)
                            .frame(width: 18)
                        Text("Add Folder…").font(.system(size: rowText)).foregroundStyle(SD.tint)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 8).frame(height: rowHeight).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("files.addFolder")
            }
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            if case .success(let url) = result {
                PickedFolders.shared.add(url)
                open(url.path(percentEncoded: false))
            }
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(SD.faint).lineLimit(1)
            .padding(.top, 12).padding(.bottom, 5).padding(.horizontal, 8)
    }

    private func row(_ place: FilesPlace) -> some View {
        let selected = model.path == place.path
        return Button { open(place.path) } label: {
            HStack(spacing: 10) {
                Image(systemName: place.symbol)
                    .font(.system(size: rowText - 1))
                    .foregroundStyle(selected ? SD.tint : SD.sub)
                    .frame(width: 18)
                Text(place.name).font(.system(size: rowText)).foregroundStyle(SD.text).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: rowHeight)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? SD.sel : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(model.written(place.path))
        .hostItemDrop(host: model.hostKey) { items, copy in model.drop(items, into: place.path, copy: copy) }
        .contextMenu {
            if case .favourite(let id) = place.kind {
                Button("Remove from Favourites", systemImage: "star.slash") { connect.removeFavourite(id) }
            }
            if place.kind == .trash {
                Button("Open", systemImage: "trash") { open(place.path) }
            }
            if case .picked(let id) = place.kind {
                Button("Remove from Folders", systemImage: "folder.badge.minus") { PickedFolders.shared.remove(id) }
            }
        }
        .accessibilityIdentifier("files.place.\(place.name)")
    }
}

/// The places as a menu's content: the path bar's host menu, and the iPhone's places.
struct FilesPlacesMenu: View {
    let model: FilesModel
    let connect: ConnectModel
    let open: (String) -> Void
    /// Picks a folder in Files for this device's places (the menu cannot present the picker itself).
    var addFolder: (() -> Void)?

    var body: some View {
        let favourites = model.hostID.map { connect.book.favourites(of: $0) } ?? []
        let rows = model.placeRows(favourites: favourites)
        Section(model.hostName) {
            ForEach(rows.places) { place in Button(place.name, systemImage: place.symbol) { open(place.path) } }
        }
        if !rows.favourites.isEmpty {
            Section("Favourites") {
                ForEach(rows.favourites) { place in Button(place.name, systemImage: place.symbol) { open(place.path) } }
            }
        }
        if !rows.disks.isEmpty || addFolder != nil {
            Section(model.disksHeading) {
                ForEach(rows.disks) { place in Button(place.name, systemImage: place.symbol) { open(place.path) } }
                if let addFolder {
                    Button("Add Folder…", systemImage: "folder.badge.plus", action: addFolder)
                }
            }
        }
        Section {
            if let hostID = model.hostID, !model.path.isEmpty {
                if let favourite = favourites.first(where: { $0.path == model.path }) {
                    Button("Remove from Favourites", systemImage: "star.slash") { connect.removeFavourite(favourite.id) }
                } else {
                    Button("Add to Favourites", systemImage: "star") {
                        connect.save(SavedFavourite(hostID: hostID, path: model.path))
                    }
                }
            }
            Button("Choose Another Place", systemImage: "server.rack") { model.close() }
        }
    }
}
