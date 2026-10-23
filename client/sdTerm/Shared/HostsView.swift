//
//  @file        HostsView.swift
//  @description The Hosts view (design README §2, ROUND3.md §1.2, §2, §12): running shells, groups, the app's hosts
//               and, on the Mac, those of ~/.ssh/config — each host a card that connects, with its menu; a group opened
//               in place; a text that names a host offered as a connection.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Running cards come two ways (RunningShells.swift): a shell open here is a tall card with its last lines; one kept
//  elsewhere is a short card with what runs in it. Two short cards stack beside one tall card, so a mix fills rows
//  evenly (ROUND3.md §1.2). The grid has three columns where it is wide, two or one where it is not.
//
//  It replaces New Connection: typing "user@host" (or a name from ~/.ssh/config on the Mac) in the search field offers
//  it as a card to connect to, as the old field did.
//

import Hosts
import SDCoreBridge
import SwiftUI
import TerminalKit
import UniformTypeIdentifiers

/// What the Hosts view asks of its window.
struct HostsActions {
    /// Connect to a host: a new tab with a shell there (asking about keeping shells the first time).
    var connect: (SCDestination) -> Void
    /// Show a shell open here, or take one kept elsewhere into a new tab.
    var openRunning: (RunningShell) -> Void
}

struct HostsView: View {
    @Bindable var model: ConnectModel
    let running: RunningShells
    let session: TerminalSession
    let actions: HostsActions
    /// The search text: the Mac's toolbar field, or the view's own on iOS.
    @Binding var search: String
    /// Draws the search row with New Host (iPad and iPhone; the Mac's are in its toolbar).
    var showsSearchRow = true
    /// Asks for New Host from outside (the Mac's toolbar "+"); each change opens it.
    var newHostRequest = 0

    @State private var editing: HostEditorItem?
    @State private var editingGroup: GroupEditorItem?
    @State private var openGroup: UUID?
    @State private var listing: SCDestination?
    @State private var removing: SavedHost?
    @State private var dropTarget: UUID?

    var body: some View {
        GeometryReader { geometry in
            let columns = geometry.size.width >= 820 ? 3 : (geometry.size.width >= 520 ? 2 : 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if showsSearchRow { searchRow }
                    if let group = openGroup.flatMap(model.book.group) {
                        groupPage(group, columns: columns)
                    } else if model.book.hosts.isEmpty && model.configHosts.isEmpty && running.shells.isEmpty
                                && search.isEmpty {
                        noHosts
                    } else {
                        if let quick = quickConnect { quickCard(quick) }
                        runningSection(columns: columns)
                        if !model.book.groups.isEmpty || !model.book.hosts.isEmpty { groupsSection(columns: columns) }
                        hostsSection(filteredHosts, columns: columns)
                        if !filteredConfigHosts.isEmpty { configSection(columns: columns) }
                    }
                }
                .padding(.horizontal, 22)
                .padding(.vertical, 18)
            }
            .background(SD.bg)
        }
        .onAppear { running.shown() }
        .onDisappear { running.hidden() }
        .onChange(of: newHostRequest) { editing = HostEditorItem(host: SavedHost(), isNew: true) }
        .sheet(item: $editing) { item in
            HostEditorSheet(model: model, host: item.host, isNew: item.isNew, done: { editing = nil })
        }
        .sheet(item: $editingGroup) { item in
            GroupEditorSheet(model: model, group: item.group, isNew: item.isNew, done: { editingGroup = nil })
        }
        .sheet(item: Binding(get: { listing.map(ListingItem.init) }, set: { if $0 == nil { listing = nil } })) { item in
            let saved = model.savedHost(item.destination)
            KeptShellsView(destination: item.destination, session: session, hostName: saved?.title ?? item.destination.host,
                           tile: saved.map { ($0.shownKind.letter(for: $0.title), $0.shownColour) }
                               ?? ("$", HostKind.other.colour),
                           open: { destination, kept, boot in
                listing = nil
                actions.openRunning(RunningShell(id: kept.keeperID, name: kept.program, host: "", folder: "",
                                                 state: .running(since: nil), preview: [], handle: nil,
                                                 destination: destination, kept: kept, hostBoot: boot,
                                                 kind: .other, colour: .gray))
            }, done: { listing = nil })
        }
        .confirmationDialog("Remove \(removing?.title ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove Host", role: .destructive) { if let host = removing { model.remove(host.id) } }
        } message: {
            Text("It is removed on all your devices. Shells running there keep running.")
        }
    }

    // MARK: Search and New Host

    private var searchRow: some View {
        HStack(spacing: 10) {
            SDSearchField(prompt: ConnectModel.needsUser ? "Search hosts, or type user@host"
                          : "Search hosts, or type user@host or a ~/.ssh/config name", text: $search, height: 38)
            Button { editing = HostEditorItem(host: SavedHost(), isNew: true) } label: {
                Label("New Host", systemImage: "plus")
            }
            .buttonStyle(SDButtonStyle(kind: .primary, height: 38))
        }
    }

    /// The search text as a host to connect to, when it names one that is not in the book.
    private var quickConnect: SCDestination? {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, filteredHosts.isEmpty, filteredConfigHosts.isEmpty else { return nil }
        return ConnectModel.destination(text)
    }

    private func quickCard(_ destination: SCDestination) -> some View {
        Button { actions.connect(destination) } label: {
            HStack(spacing: 12) {
                HostTile(letter: ">", colour: .hue(160))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connect to \(ConnectModel.key(destination))").font(.system(size: 14, weight: .medium))
                    Text("Press Return, or add it as a host to keep it").font(.system(size: 11.5)).foregroundStyle(SD.sub)
                }
                Spacer()
                Button("Add as Host…") {
                    editing = HostEditorItem(host: SavedHost(address: destination.host, user: destination.user,
                                                             port: Int(destination.port)), isNew: true)
                }
                .buttonStyle(.sdSecondary)
            }
            .padding(.horizontal, 12)
            .frame(height: 60)
            .sdCard(highlighted: true)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }

    // MARK: Running

    private func runningSection(columns: Int) -> some View {
        let shells = running.shells
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Running", note: shells.isEmpty ? "" : "open here: its screen · elsewhere: what runs in it")
            if shells.isEmpty {
                VStack(spacing: 6) {
                    HostTile(letter: "$_", colour: .hue(160), size: 40, radius: 11)
                    Text("No shells running").font(.system(size: 14, weight: .semibold))
                    Text("Shells you open on a host that keeps them show here, and stay here after you leave.")
                        .font(.system(size: 12)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 88)
                .padding(.vertical, 10)
                .sdCard(radius: 14, dashed: true)
            } else {
                runningGrid(shells, columns: columns)
            }
        }
    }

    /// Tall cards one to a cell, short cards two to a cell (ROUND3.md §1.2).
    private func runningGrid(_ shells: [RunningShell], columns: Int) -> some View {
        var cells: [[RunningShell]] = []
        var pendingShort: RunningShell?
        for shell in shells {
            if shell.isOpenHere {
                cells.append([shell])
            } else if let first = pendingShort {
                cells.append([first, shell])
                pendingShort = nil
            } else {
                pendingShort = shell
            }
        }
        if let last = pendingShort { cells.append([last]) }
        let rowHeight: CGFloat = 62, gap: CGFloat = 12
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: gap) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                VStack(spacing: gap) {
                    ForEach(cell) { shell in
                        RunningCard(shell: shell, height: shell.isOpenHere ? rowHeight * 2 + gap : rowHeight) {
                            actions.openRunning(shell)
                        }
                    }
                    if cell.count == 1 && !cell[0].isOpenHere { Spacer(minLength: 0) }
                }
                .frame(height: rowHeight * 2 + gap, alignment: .top)
            }
        }
    }

    // MARK: Groups

    private func groupsSection(columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Groups") {
                Button("New Group") { editingGroup = GroupEditorItem(group: HostGroup(name: ""), isNew: true) }
                    .buttonStyle(.plain)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(SD.tint)
            }
            if !model.book.groups.isEmpty {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: columns + 1), spacing: 12) {
                    ForEach(model.book.groups) { group in groupCard(group) }
                }
            }
        }
    }

    private func groupCard(_ group: HostGroup) -> some View {
        let count = model.book.hosts(in: group.id).count
        let target = dropTarget == group.id
        return Button { openGroup = group.id } label: {
            HStack(spacing: 11) {
                GroupTile(colour: group.colour)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(target ? "Move here" : groupNote(group, count: count))
                        .font(.system(size: 11.5)).foregroundStyle(target ? SD.tint : SD.sub).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(height: 56)
            .sdCard(highlighted: target)
        }
        .buttonStyle(.plain)
        .dropDestination(for: String.self) { ids, _ in
            moveHosts(ids, to: group.id)
        } isTargeted: { dropTarget = $0 ? group.id : (dropTarget == group.id ? nil : dropTarget) }
    }

    private func groupNote(_ group: HostGroup, count: Int) -> String {
        let hosts = count == 1 ? "1 host" : "\(count) hosts"
        let jump = group.jump.trimmingCharacters(in: .whitespaces)
        return jump.isEmpty ? hosts : "\(count) · via \(jump)"
    }

    private func moveHosts(_ ids: [String], to group: UUID?) -> Bool {
        var moved = false
        for id in ids.compactMap(UUID.init(uuidString:)) {
            guard var host = model.book[id] else { continue }
            host.groupID = group
            model.save(host)
            moved = true
        }
        return moved
    }

    private func groupPage(_ group: HostGroup, columns: Int) -> some View {
        let hosts = model.book.hosts(in: group.id)
        return VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Button { openGroup = nil } label: { Label("Hosts", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(SD.tint)
                Spacer()
            }
            HStack(spacing: 14) {
                GroupTile(colour: group.colour, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).font(.system(size: 22, weight: .bold))
                    Text(groupNote(group, count: hosts.count)).font(.system(size: 12.5)).foregroundStyle(SD.sub)
                }
                Spacer()
                Button("Edit Group…") { editingGroup = GroupEditorItem(group: group, isNew: false) }
                    .buttonStyle(.sdSecondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(hosts) { host in hostCard(host) }
                Text("Drag hosts here")
                    .font(.system(size: 12.5)).foregroundStyle(SD.faint)
                    .frame(maxWidth: .infinity).frame(height: 60)
                    .sdCard(highlighted: dropTarget == group.id, dashed: dropTarget != group.id)
                    .dropDestination(for: String.self) { ids, _ in moveHosts(ids, to: group.id) } isTargeted: {
                        dropTarget = $0 ? group.id : nil
                    }
            }
        }
    }

    // MARK: Hosts

    private var filteredHosts: [SavedHost] {
        let text = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return model.book.hosts }
        return model.book.hosts.filter {
            $0.title.lowercased().contains(text) || $0.address.lowercased().contains(text)
                || $0.user.lowercased().contains(text)
        }
    }

    private var filteredConfigHosts: [SCConfigHost] {
        let text = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return model.configHosts }
        return model.configHosts.filter {
            $0.alias.lowercased().contains(text) || $0.hostName.lowercased().contains(text)
        }
    }

    private func hostsSection(_ hosts: [SavedHost], columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Hosts")
            if hosts.isEmpty {
                Text(search.isEmpty ? "Hosts you add are kept here, and on your other devices." : "No host matches.")
                    .font(.system(size: 13)).foregroundStyle(SD.sub)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                    ForEach(hosts) { host in hostCard(host) }
                }
            }
        }
    }

    private func hostCard(_ host: SavedHost) -> some View {
        let destination = model.destination(host)
        let keeps = model.keepsShells(destination) == true
        let shells = running.shells.filter { $0.destination.map(ConnectModel.key) == ConnectModel.key(destination) }.count
        return HostCard(tile: HostTile(host: host, keeps: keeps), title: host.title,
                        subtitle: shells > 0 ? (shells == 1 ? "1 shell kept" : "\(shells) shells kept") : hostSubtitle(host),
                        live: shells > 0, connect: { actions.connect(destination) }) {
            Button("Connect") { actions.connect(destination) }
            if keeps { Button("Running Shells…") { listing = destination } }
            Toggle("Keep Shells Running", isOn: Binding(get: { keeps }, set: { model.setKeepsShells($0, destination) }))
            Divider()
            Button("Edit…") { editing = HostEditorItem(host: host, isNew: false) }
            Button("Copy SSH Command") { Clipboard.copy(Self.sshCommand(destination)) }
            Divider()
            Button("Remove", role: .destructive) { removing = host }
        }
        .draggable(host.id.uuidString)
    }

    private func hostSubtitle(_ host: SavedHost) -> String {
        var parts: [String] = []
        let user = host.user.trimmingCharacters(in: .whitespaces)
        if !user.isEmpty { parts.append(user) }
        let jump = model.book.jump(for: host)
        if !jump.isEmpty {
            parts.append("via " + jump)
        } else if !host.label.trimmingCharacters(in: .whitespaces).isEmpty {
            var address = host.address
            if host.port != 0 && host.port != 22 { address += ":\(host.port)" }
            parts.append(address)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: ~/.ssh/config (Mac)

    private func configSection(columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "From ~/.ssh/config", note: "read from the file, never written · not synced")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(filteredConfigHosts, id: \.alias) { host in
                    if let destination = ConnectModel.destination(host.alias) {
                        configCard(host, destination: destination)
                    }
                }
            }
        }
    }

    private func configCard(_ host: SCConfigHost, destination: SCDestination) -> some View {
        let keeps = model.keepsShells(destination) == true
        let detail = [host.hostName, host.user].filter { !$0.isEmpty }.joined(separator: " · ")
        return HostCard(tile: HostTile(letter: HostKind.other.letter(for: host.alias), colour: HostKind.other.colour,
                                       keeps: keeps),
                        title: host.alias, subtitle: detail, live: false, monoTitle: true, tag: "config", dashed: true,
                        connect: { actions.connect(destination) }) {
            Button("Connect") { actions.connect(destination) }
            if keeps { Button("Running Shells…") { listing = destination } }
            Toggle("Keep Shells Running", isOn: Binding(get: { keeps }, set: { model.setKeepsShells($0, destination) }))
            Divider()
            Button("Copy SSH Command") { Clipboard.copy("ssh " + host.alias) }
        }
    }

    // MARK: Empty

    private var noHosts: some View {
        VStack(spacing: 12) {
            HostTile(letter: "$_", colour: .hue(160), size: 64, radius: 18)
            Text("Add your first host").font(.system(size: 22, weight: .bold))
            Text("\(AppName.shown) opens shells on your servers, NAS and routers over SSH. Where it may keep them, shells keep "
                 + "running when you leave and come back with their screen.")
                .font(.system(size: 14)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
            Button { editing = HostEditorItem(host: SavedHost(), isNew: true) } label: { Label("New Host", systemImage: "plus") }
                .buttonStyle(SDButtonStyle(kind: .primary, height: 38))
            Text("Hosts you add on your other devices arrive here through iCloud.")
                .font(.system(size: 12)).foregroundStyle(SD.faint)
        }
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity)
        .padding(.top, 60)
    }

    /// The command that reaches a host from a shell: `ssh [-p port] [-J jump] [user@]host`.
    static func sshCommand(_ d: SCDestination) -> String {
        var parts = ["ssh"]
        if d.port != 0 && d.port != 22 { parts += ["-p", String(d.port)] }
        if !d.jump.isEmpty { parts += ["-J", d.jump] }
        parts.append(d.user.isEmpty ? d.host : "\(d.user)@\(d.host)")
        return parts.joined(separator: " ")
    }
}

/// A host card (README §2, 60 pt): tile, name, subtitle, and ••• with the host's menu; tapped, it connects.
struct HostCard<Menu: View>: View {
    let tile: HostTile
    let title: String
    let subtitle: String
    var live = false
    var monoTitle = false
    var tag = ""
    var dashed = false
    let connect: () -> Void
    @ViewBuilder var menu: () -> Menu
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 12) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(monoTitle ? .system(size: 13, design: .monospaced) : .system(size: 14, weight: .medium))
                    .lineLimit(1)
                Text(subtitle).font(.system(size: 11.5)).foregroundStyle(live ? SD.tint : SD.sub).lineLimit(1)
            }
            Spacer(minLength: 0)
            if !tag.isEmpty {
                Text(tag)
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(SD.sub)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(SD.cardBd, lineWidth: 1))
            }
            SwiftUI.Menu {
                menu()
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 13, weight: .semibold)).foregroundStyle(SD.sub)
                    .frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.horizontal, 12)
        .frame(height: 60)
        .sdCard(highlighted: false, dashed: dashed)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(hovering ? SD.tint : .clear, lineWidth: 1))
        .onHover { hovering = $0 }
        .onTapGesture(perform: connect)
        .contextMenu { menu() }
    }
}

/// A Running card: tall with the last lines for a shell open here; short with what runs in it elsewhere.
struct RunningCard: View {
    let shell: RunningShell
    let height: CGFloat
    let open: () -> Void

    var body: some View {
        let waiting = shell.state == .waiting
        Button(action: open) {
            VStack(spacing: 0) {
                if shell.isOpenHere {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(shell.preview.enumerated()), id: \.offset) { _, line in
                            Text(line.isEmpty ? " " : line).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .font(.system(size: 9.5, design: .monospaced))
                    .foregroundStyle(SD.termDim)
                    .padding(.horizontal, 11).padding(.vertical, 9)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(SD.termBg)
                    .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
                }
                HStack(spacing: 9) {
                    StatusDot(colour: shell.dotColour)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(shell.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        // The host and the time stay whole; a folder that does not fit gives way to its last
                        // name, then goes. Cut short in place, it showed only "…" (2026-10-23).
                        ViewThatFits(in: .horizontal) {
                            ForEach(Array(shell.detailLines.enumerated()), id: \.offset) { _, line in
                                Text(line).lineLimit(1)
                            }
                        }
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(SD.sub)
                    }
                    // Before the spacer, which otherwise shared the card's width with it and cut "MacBook pro" and
                    // "3 h 50 m" short beside empty space (2026-10-23).
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(shell.stateText).font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(waiting ? SD.amber : SD.sub)
                        .lineLimit(1).fixedSize()
                }
                .padding(.horizontal, 12)
                .frame(height: 52)
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .sdCard(radius: 14, waiting: waiting)
        }
        .buttonStyle(.plain)
    }
}

/// How a running shell is described, on a Running card and in the iPhone's Running list.
extension RunningShell {
    var dotColour: Color {
        switch state {
        case .waiting: SD.amber
        case .ended: SD.faint
        default: SD.tint
        }
    }

    /// The detail line, longest first: host, folder and time; then the folder's last name only; then no folder.
    var detailLines: [String] {
        let line = { (folder: String?) in ([host] + [folder, duration].compactMap { $0 }).joined(separator: " · ") }
        guard !folder.isEmpty else { return [line(nil)] }
        let last = (folder as NSString).lastPathComponent
        var lines = [line(folder)]
        if last != folder, !last.isEmpty { lines.append(line("…/" + last)) }
        lines.append(line(nil))
        return lines
    }

    /// How long a shell elsewhere has run (one open here shows it on the right instead).
    private var duration: String? {
        guard !isOpenHere else { return nil }
        switch state {
        case .running(let since?), .atPrompt(let since?): return durationText(since: since)
        default: return nil
        }
    }

    /// The state on the right: "Waiting", how long it has run here, "on Mac", "at prompt", "ended · exit 0".
    var stateText: String {
        switch state {
        case .waiting: return "Waiting"
        case .running(let since): return isOpenHere ? since.map { durationText(since: $0) } ?? "" : ""
        case .heldElsewhere(let device): return "on \(device)"
        case .atPrompt: return "at prompt"
        case .ended(let code, let signal): return signal.isEmpty ? "ended · exit \(code)" : "ended · \(signal)"
        }
    }
}

struct HostEditorItem: Identifiable {
    let host: SavedHost
    let isNew: Bool
    var id: UUID { host.id }
}

struct GroupEditorItem: Identifiable {
    let group: HostGroup
    let isNew: Bool
    var id: UUID { group.id }
}

private struct ListingItem: Identifiable {
    let destination: SCDestination
    var id: String { ConnectModel.key(destination) }
}

/// The system clipboard.
enum Clipboard {
    static func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}

#if DEBUG
/// Sample hosts for the previews: no file, no core started.
@MainActor
enum PreviewHosts {
    static func model() -> ConnectModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("preview-hosts-\(UUID().uuidString).json")
        let model = ConnectModel(store: HostBookStore(url: url))
        let lab = HostGroup(name: "Home lab", colour: .hue(160))
        let work = HostGroup(name: "Work", colour: .hue(250), jump: "bastion")
        model.save(lab)
        model.save(work)
        model.save(SavedHost(label: "gpu-box", address: "100.88.12.4", user: "stan", system: "Linux", groupID: lab.id))
        model.save(SavedHost(label: "nas", address: "nas.local", user: "stan", kind: .nas, groupID: lab.id))
        model.save(SavedHost(label: "router", address: "192.168.1.1", user: "admin", kind: .router))
        model.save(SavedHost(label: "mac-mini", address: "mac-mini", user: "stan", system: "Darwin"))
        model.save(SavedHost(label: "build-01", address: "10.0.4.11", user: "ci", system: "Linux", groupID: work.id))
        model.save(SavedHost(label: "db-replica", address: "10.0.4.20", user: "postgres", kind: .database, groupID: work.id))
        model.setKeepsShells(true, model.destination(model.book.hosts[0]))
        return model
    }
}

#Preview("Hosts", traits: .fixedLayout(width: 1060, height: 720)) {
    @Previewable @State var search = ""
    let model = PreviewHosts.model()
    let session = TerminalSession()
    HostsView(model: model, running: RunningShells(session: session, connect: model), session: session,
              actions: HostsActions(connect: { _ in }, openRunning: { _ in }), search: $search)
}
#endif
