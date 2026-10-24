//
//  @file        FilesPlaces.swift
//  @description The file manager's places (Docs/DESIGN.md §5.6, after SiliconDesk's sdfile sidebar): the host's home and
//               user folders, its ComfyUI folders and the computer, the user's favourite folders of it, its Trash and
//               its disks — as rows in the window's sidebar under SFTP (the Mac and the iPad) and as the path bar's
//               host menu (every device, the iPhone's only one).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-24
//
//  The design handoff draws no sidebar of the file manager's own (README §5): the window's sidebar takes its places
//  while SFTP is shown with a host open, as the Finder's sidebar lists its places, so the page keeps its path bar and
//  table as drawn. Favourites belong to a host of the book and sync with it (HostBook's SavedFavourite); a host of
//  ~/.ssh/config has none. Items dropped on a place's row go into it (`drop`).
//

import Hosts
import SDCoreBridge
import SwiftUI

/// A row of the places.
struct FilesPlace: Identifiable, Hashable {
    enum Kind: Hashable { case place, favourite(UUID), trash, disk }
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
        let disks = self.disks.map { FilesPlace(kind: .disk, name: $0.name, path: $0.path, symbol: Self.symbol($0.kind)) }
        return (places, favourites, disks)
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

    var body: some View {
        let favourites = model.hostID.map { connect.book.favourites(of: $0) } ?? []
        let rows = model.placeRows(favourites: favourites)
        VStack(alignment: .leading, spacing: 2) {
            heading(model.hostName)
            ForEach(rows.places) { row($0) }
            if !rows.favourites.isEmpty {
                heading("Favourites")
                ForEach(rows.favourites) { row($0) }
            }
            if !rows.disks.isEmpty {
                heading("Disks")
                ForEach(rows.disks) { row($0) }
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
        }
        .accessibilityIdentifier("files.place.\(place.name)")
    }
}

/// The places as a menu's content: the path bar's host menu, and the iPhone's places.
struct FilesPlacesMenu: View {
    let model: FilesModel
    let connect: ConnectModel
    let open: (String) -> Void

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
        if !rows.disks.isEmpty {
            Section("Disks") {
                ForEach(rows.disks) { place in Button(place.name, systemImage: place.symbol) { open(place.path) } }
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
            Button("Choose Another Host", systemImage: "server.rack") { model.close() }
        }
    }
}
