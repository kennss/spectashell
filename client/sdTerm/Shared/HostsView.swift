//
//  @file        HostsView.swift
//  @description The Hosts view (design README §2, ROUND3.md §1.2, §2, §12): running shells, groups, the app's hosts
//               and, on the Mac, those of ~/.ssh/config — each host a card that connects, with its menu; a group opened
//               in place; a text that names a host offered as a connection.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-12-13
//
//  Running cards come two ways (RunningShells.swift): a shell open here is a tall card with its last lines; one kept
//  elsewhere is a short card with what runs in it. Two short cards stack beside one tall card, so a mix fills rows
//  evenly (ROUND3.md §1.2). The grid has three columns where it is wide, two or one where it is not.
//
//  It replaces New Connection: typing "user@host" (or a name from ~/.ssh/config on the Mac) in the search field offers
//  it as a card to connect to, as the old field did.
//
//  New Host has a menu beside it (HostSources.swift, 06-SYNC.md §2): New Group, Import from SSH Config, and the
//  clouds. A cloud's group wears its logo, says how its listing went, and offers Refresh and the cloud's sheet; its
//  hosts, removed, are not listed again. The clouds are listed again when the page shows (CloudInventories.listStale).
//

import Hosts
import Layout
import SDCoreBridge
import SwiftUI
import TerminalKit
import UniformTypeIdentifiers

/// What the Hosts view asks of its window.
struct HostsActions {
    /// Connect to a host: a new tab with a shell there (asking about keeping shells the first time).
    var connect: (SCDestination) -> Void
    /// Show a shell open here; take one another device took over back in its pane here (RunningShell.takenFrom); or
    /// take one kept elsewhere into a new tab — joined to watch, when the shell `joins`.
    var openRunning: (RunningShell) -> Void
    /// Connect a shell open here whose link is lost again, in its pane, as the pane's Reconnect does.
    var reconnect: (RunningShell) -> Void
    /// Open a console — a serial port or a telnet session (02-CONNECTIONS.md §6) — in a new tab.
    var openConsole: (SavedHost) -> Void = { _ in }
    /// Open another device's desk of several shells whole (05-WINDOWS.md §1), fitted to `DeskRoom` — nil: unfitted,
    /// the iPhone showing a desk's panes one at a time.
    var openDesk: (ArrangedDesk, DeskRoom?) -> Void = { _, _ in }

    /// A desk card's tap (RunningDeskCard): this device's own desk to the front, each of its shells taken back in its
    /// pane, the first last so it is in front; another device's opened whole, fitted to `room`.
    @MainActor func open(_ desk: ArrangedDesk, _ shells: [RunningShell], room: @autoclosure () -> DeskRoom?) {
        if RunningDeskCard.isHere(shells) {
            for shell in shells.reversed() { openRunning(shell) }
        } else {
            openDesk(desk, room())
        }
    }
}

struct HostsView: View {
    @Bindable var model: ConnectModel
    let running: RunningShells
    let session: TerminalSession
    let actions: HostsActions
    /// The search text, the window's.
    @Binding var search: String

    /// The font a desk opened from Running is fitted in (DeskRoom).
    @Environment(TerminalSettingsStore.self) private var settings
    @Environment(\.displayScale) private var displayScale
    @State private var editing: HostEditorItem?
    /// A new host as typed in the panel, shown among the hosts.
    @State private var draft: SavedHost?
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @State private var editingGroup: GroupEditorItem?
    /// Import, or a cloud's sheet, from New Host's menu or a cloud's group.
    @State private var source: HostSource?
    @State private var openGroup: UUID?
    @State private var listing: SCDestination?
    @State private var removing: SavedHost?
    /// A team's host whose members' keys are being let in (LetInSheet).
    @State private var lettingIn: SavedHost?
    /// What a group's team actions present (TeamPresentations).
    @State private var teamPresenting: TeamPresentation?
    /// A host whose shells to continue, chosen among (more than one kept there).
    @State private var choosing: HostChoice?
    @State private var dropTarget: UUID?
    /// A host is being dragged over the group page's way back, to leave the group.
    @State private var leaving = false

    /// Whether the host editor is a panel beside the hosts (the Mac, an iPad at a regular width), else a sheet.
    private var editsBeside: Bool {
        #if os(macOS)
        true
        #else
        sizeClass == .regular
        #endif
    }

    var body: some View {
        HStack(spacing: 0) {
            hostsPage
            if editsBeside, let item = editing {
                HostEditorPanel(model: model, host: item.host, isNew: item.isNew,
                                onDraft: { draft = item.isNew ? $0 : nil },
                                connect: { host, destination in open(host, destination) },
                                done: { editing = nil; draft = nil })
                    .id(item.id)
                    .transition(.move(edge: .trailing))
            }
        }
        .animation(.snappy(duration: 0.25), value: editing?.id)
        .onAppear {
            running.shown()
            model.clouds.listStale()
        }
        .onDisappear { running.hidden() }
        .sheet(item: Binding(get: { editsBeside ? nil : editing }, set: { editing = $0 })) { item in
            HostEditorSheet(model: model, host: item.host, isNew: item.isNew, done: { editing = nil })
        }
        .sheet(item: $editingGroup) { item in
            GroupEditorSheet(model: model, group: item.group, isNew: item.isNew, done: { editingGroup = nil })
        }
        .hostSourceSheet($source, model: model, session: session, added: { openGroup = $0.groupID })
        .continueChooser($choosing, actions: actions)
        .dialogSheet(item: Binding(get: { running.removeFailure.map(Self.removeFailed) },
                                   set: { if $0 == nil { running.removeFailure = nil } }))
        .sheet(item: Binding(get: { listing.map(ListingItem.init) }, set: { if $0 == nil { listing = nil } })) { item in
            let saved = model.savedHost(item.destination)
            KeptShellsView(destination: item.destination, session: session, hostName: saved?.title ?? item.destination.host,
                           tile: model.look(of: item.destination),
                           open: { destination, kept, boot in
                listing = nil
                actions.openRunning(RunningShell(id: kept.keeperID, name: kept.program, host: "", folder: "",
                                                 state: .running(since: nil), preview: [], handle: nil,
                                                 destination: destination, kept: kept, hostBoot: boot,
                                                 look: .kind(.other, .gray)))
            }, done: { listing = nil })
        }
        .sheet(item: $lettingIn) { host in
            if model.book.team(of: host) != nil {
                LetInSheet(host: host, connect: model, session: session) { lettingIn = nil }
            } else {
                OwnDevicesSheet(host: host, connect: model, session: session) { lettingIn = nil }
            }
        }
        .confirmationDialog("Remove \(removing?.title ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove Host", role: .destructive) { if let host = removing { model.removeHost(host) } }
        } message: {
            Text(removing.map { model.removalNote($0) } ?? "")
        }
    }

    /// The narrowest and widest a card of the grids is, points: a window wider than the design's (README §4: three
    /// columns) gets more columns, not wider cards (Kennt, 2026-10-25: on a wide Mac the cards grew without end).
    static let cardWidths: ClosedRange<CGFloat> = 255...360
    static let cardGap: CGFloat = 10

    /// The columns of the grids in a page `width` points wide (the groups' has one more): as few as keep each card at
    /// most `cardWidths`' widest, never so many that one is narrower than its narrowest.
    static func columns(for width: CGFloat) -> Int {
        let most = max(1, Int((width + cardGap) / (cardWidths.lowerBound + cardGap)))
        let fewest = Int(((width + cardGap) / (cardWidths.upperBound + cardGap)).rounded(.up))
        return min(max(fewest, 1), most)
    }

    /// The hosts: search, Running, groups, the book's hosts and ~/.ssh/config's.
    private var hostsPage: some View {
        GeometryReader { geometry in
            // The page's width less its margins (22 points each side, below).
            let columns = Self.columns(for: geometry.size.width - 44)
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    searchRow
                    if let group = openGroup.flatMap(model.book.group) {
                        groupPage(group, columns: columns)
                    } else if model.book.hosts.isEmpty && model.configHosts.isEmpty && running.shells.isEmpty
                                && search.isEmpty && draft == nil {
                        noHosts
                    } else {
                        if let quick = quickConnect { quickCard(quick) }
                        runningSection(columns: columns, area: geometry.size)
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
    }

    // MARK: Search and New Host

    private var searchRow: some View {
        HStack(spacing: 10) {
            SDSearchField(prompt: ConnectModel.needsUser ? "Search hosts, or type user@host"
                          : "Search hosts, or type user@host or a ~/.ssh/config name", text: $search, height: 38)
            newHostButton
        }
    }

    private var newHostButton: some View {
        NewHostButton(newHost: { editing = HostEditorItem(host: SavedHost(), isNew: true) },
                      newGroup: { editingGroup = GroupEditorItem(group: HostGroup(name: ""), isNew: true) },
                      choose: { source = $0 })
    }

    /// The search text as a host to connect to, when it names one that is not in the book.
    private var quickConnect: SCDestination? {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, filteredHosts.isEmpty, filteredConfigHosts.isEmpty else { return nil }
        return ConnectModel.destination(text)
    }

    /// The card answers Return (`defaultAction`), so its action reads the field as it is when pressed: the shortcut
    /// kept the action of the card as it first appeared, and Return after typing "kennt@100.64.0.20" connected to
    /// "kennt@1" (2026-10-25).
    private func quickCard(_ destination: SCDestination) -> some View {
        Button { if let typed = quickConnect { actions.connect(typed) } } label: {
            HStack(spacing: 12) {
                HostTile(glyph: ">", colour: .hue(160))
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

    /// The Running section; `area` is the page's size, the room a desk opened from it has, as the desk takes its place.
    private func runningSection(columns: Int, area: CGSize) -> some View {
        let shells = running.shells
        let desks = running.desks
        let byKeeper = Dictionary(shells.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Running", note: shells.isEmpty ? "" : "the last lines of each, wherever it is open") {
                let ended = RunningShells.removable(shells).count
                // Ended shells stay to be seen until removed, or a day after they end; several go at once.
                if ended >= 2 {
                    Button("Remove Ended (\(ended))") { running.removeEnded() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(SD.tint)
                        .accessibilityIdentifier("running.removeEnded")
                }
            }
            if shells.isEmpty {
                VStack(spacing: 6) {
                    HostTile(glyph: "$_", colour: .hue(160), size: 40, radius: 11)
                    Text("No shells running").font(.system(size: 14, weight: .semibold))
                    Text("Shells you open on a host that keeps them show here, and stay here after you leave.")
                        .font(.system(size: 12)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 88)
                .padding(.vertical, 10)
                .sdCard(radius: 14, dashed: true)
            } else {
                // One line per machine, opened to its shells (Kennt, 2026-10-29); those needing the user open first.
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(RunningShells.groups(shells)) { group in
                        let open = running.groupChoices.isOpen(group)
                        RunningGroupLine(group: group, open: open) { running.groupChoices.toggle(group) }
                        if open {
                            // A desk's shells are drawn in its card alone (RunningDeskCard), two cards wide and a
                            // tall card high (Kennt, 2026-10-30: across the Mac's whole page it was too large).
                            let groupDesks = RunningShells.desks(desks, of: group)
                            if !groupDesks.isEmpty {
                                LazyVGrid(columns: deskColumns(columns, width: area.width - 44), alignment: .leading,
                                          spacing: Self.runningGap) {
                                    ForEach(groupDesks) { desk in
                                        let members = desk.members.compactMap { byKeeper[$0] }
                                        RunningDeskCard(desk: desk, shells: members,
                                                        height: Self.runningRow * 2 + Self.runningGap) {
                                            actions.open(desk, members, room: DeskRoom(
                                                size: area, fontSize: settings.fontSize, typeface: settings.typeface,
                                                scale: displayScale))
                                        }
                                    }
                                }
                            }
                            runningGrid(RunningShells.outsideDesks(group.shells, groupDesks), columns: columns)
                                .padding(.bottom, 6)
                        }
                    }
                }
            }
        }
    }

    /// A short Running card's height, and the gap between cards, points.
    static let runningRow: CGFloat = 62
    static let runningGap: CGFloat = 12

    /// The columns of desk cards: each two of the page's `columns` wide, the page `width` points; one across all of a
    /// page of one column.
    private func deskColumns(_ columns: Int, width: CGFloat) -> [GridItem] {
        guard columns > 1 else { return [GridItem(.flexible())] }
        let cell = (width - Self.runningGap * CGFloat(columns - 1)) / CGFloat(columns)
        return Array(repeating: GridItem(.fixed(cell * 2 + Self.runningGap), spacing: Self.runningGap),
                     count: max(columns / 2, 1))
    }

    /// Tall cards one to a cell, short cards two to a cell (ROUND3.md §1.2).
    private func runningGrid(_ shells: [RunningShell], columns: Int) -> some View {
        var cells: [[RunningShell]] = []
        var pendingShort: RunningShell?
        for shell in shells {
            if shell.showsScreen {
                cells.append([shell])
            } else if let first = pendingShort {
                cells.append([first, shell])
                pendingShort = nil
            } else {
                pendingShort = shell
            }
        }
        if let last = pendingShort { cells.append([last]) }
        let rowHeight = Self.runningRow, gap = Self.runningGap
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns), spacing: gap) {
            ForEach(Array(cells.enumerated()), id: \.offset) { _, cell in
                VStack(spacing: gap) {
                    ForEach(cell) { shell in
                        RunningCard(shell: shell, inGroup: true,
                                    height: shell.showsScreen ? rowHeight * 2 + gap : rowHeight,
                                    remove: { running.remove(shell) }, watch: { actions.openRunning(shell.toWatch()) },
                                    reconnect: { actions.reconnect(shell) }) {
                            actions.openRunning(shell)
                        }
                        // The phone's card has it too (PhoneHostsView), so a test finds a shell the same way on both.
                        .accessibilityIdentifier("running.\(shell.name)")
                    }
                    if cell.count == 1 && !cell[0].showsScreen { Spacer(minLength: 0) }
                }
                .frame(height: rowHeight * 2 + gap, alignment: .top)
            }
        }
    }

    /// Opens a saved host as its card's tap does: a console as a console (02-CONNECTIONS.md §6), else its shells.
    private func open(_ host: SavedHost, _ destination: SCDestination) {
        if host.connection == .ssh {
            open(destination, hostID: host.id.uuidString)
        } else {
            actions.openConsole(host)
        }
    }

    /// Opens a host as its card's tap does: its shell continued — here, or taken over from the device that holds it —
    /// rather than a second one started beside it; a choice when it keeps several; a new shell when it keeps none.
    private func open(_ destination: SCDestination, hostID: String = "") {
        let shells = running.continuable(on: destination, hostID: hostID)
        switch shells.count {
        case 0: actions.connect(destination)
        case 1: actions.openRunning(shells[0])
        default: choosing = HostChoice(destination: destination, shells: shells)
        }
    }

    /// A removal of an ended shell that did not happen, and why.
    static func removeFailed(_ reason: String) -> DialogContent {
        DialogContent(icon: .glyph("!", .error), title: "The shell was not removed", paragraphs: [reason],
                      actions: [DialogContent.Action(title: "OK", kind: .primary, run: { _ in })])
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
        let cloud = model.book.cloud(ofGroup: group.id)
        return Button { openGroup = group.id } label: {
            HStack(spacing: 11) {
                GroupTile(colour: group.colour, provider: cloud?.provider)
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
        var note = jump.isEmpty ? hosts : "\(count) · via \(jump)"
        if let team = model.book.teams[group.id] { note += team.share?.openLink == true ? " · link open" : " · shared" }
        guard let cloud = model.book.cloud(ofGroup: group.id) else { return note }
        let status = model.clouds.status[cloud.id]
        if status?.listing == true { return "\(cloud.provider.name) · listing…" }
        if status?.error != nil { return "\(cloud.provider.name) · could not list" }
        return "\(cloud.provider.name) · \(note)"
    }

    private func moveHosts(_ ids: [String], to group: UUID?) -> Bool {
        var moved = false
        // A team's group, or its hosts, shared to view only, is not changed here (07-TEAMS.md §1).
        guard group.map(model.book.canEdit(group:)) ?? true else { return false }
        for id in ids.compactMap(UUID.init(uuidString:)) {
            guard var host = model.book[id], model.book.canEdit(host) else { continue }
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
                // A host dropped on the way back leaves the group, as one dropped on a group joins it.
                Button { openGroup = nil } label: {
                    Label(leaving ? "Take out of \(group.name)" : "Hosts", systemImage: "chevron.left")
                        .padding(.horizontal, leaving ? 8 : 0).padding(.vertical, leaving ? 4 : 0)
                        .background(RoundedRectangle(cornerRadius: 7).fill(leaving ? SD.tintSoft : .clear))
                }
                .buttonStyle(.plain).foregroundStyle(SD.tint)
                .dropDestination(for: String.self) { ids, _ in moveHosts(ids, to: nil) } isTargeted: { leaving = $0 }
                .accessibilityIdentifier("hosts.group.back")
                Spacer()
            }
            let cloud = model.book.cloud(ofGroup: group.id)
            HStack(spacing: 14) {
                GroupTile(colour: group.colour, size: 40, provider: cloud?.provider)
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.name).font(.system(size: 22, weight: .bold))
                    Text(groupNote(group, count: hosts.count)).font(.system(size: 12.5)).foregroundStyle(SD.sub)
                }
                Spacer()
                if let cloud {
                    CloudRefreshButton(clouds: model.clouds, cloud: cloud)
                    Button("Edit \(cloud.provider.name)…") { source = .cloud(cloud.provider, cloud) }
                        .buttonStyle(.sdSecondary)
                } else {
                    TeamActions(group: group, connect: model, presenting: $teamPresenting)
                        .labelStyle(.titleOnly)
                        .buttonStyle(.sdSecondary)
                    if model.book.canEdit(group: group.id) {
                        Button("Edit Group…") { editingGroup = GroupEditorItem(group: group, isNew: false) }
                            .buttonStyle(.sdSecondary)
                    }
                }
            }
            if let line = teamLine(model.book.teams[group.id]) {
                Label(line, systemImage: "person.2.fill").font(.system(size: 12.5)).foregroundStyle(SD.sub)
            }
            if let warning = teamWarning(model.book.teams[group.id]) {
                Label(warning, systemImage: "link").font(.system(size: 12.5)).foregroundStyle(SD.amber)
                    .accessibilityIdentifier("group.openLink")
            }
            if let cloud { CloudStatusLine(clouds: model.clouds, cloud: cloud) }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                ForEach(hosts) { host in hostCard(host, onItsGroupsPage: true) }
                Text("Drag hosts here")
                    .font(.system(size: 12.5)).foregroundStyle(SD.faint)
                    .frame(maxWidth: .infinity).frame(height: 60)
                    .sdCard(highlighted: dropTarget == group.id, dashed: dropTarget != group.id)
                    .dropDestination(for: String.self) { ids, _ in moveHosts(ids, to: group.id) } isTargeted: {
                        dropTarget = $0 ? group.id : nil
                    }
            }
        }
        .modifier(TeamPresentations(group: group, connect: model, presenting: $teamPresenting))
    }

    // MARK: Hosts

    private var filteredHosts: [SavedHost] { model.hosts(matching: search) }

    private var filteredConfigHosts: [SCConfigHost] {
        let text = search.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return model.configHostsApart }
        return model.configHostsApart.filter {
            $0.alias.lowercased().contains(text) || $0.hostName.lowercased().contains(text)
        }
    }

    private func hostsSection(_ hosts: [SavedHost], columns: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionHeading(title: "Hosts")
            if hosts.isEmpty && draft == nil {
                Text(search.isEmpty ? "Hosts you add are kept here, and on your other devices." : "No host matches.")
                    .font(.system(size: 13)).foregroundStyle(SD.sub)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: columns), spacing: 10) {
                    if let draft { draftCard(draft) }
                    ForEach(hosts) { host in hostCard(host) }
                }
            }
        }
    }

    /// The new host being typed in the editor beside, as its card will be (Termius shows it so).
    private func draftCard(_ host: SavedHost) -> some View {
        let address = host.address.trimmingCharacters(in: .whitespaces)
        return HStack(spacing: 12) {
            HostTile(host: host)
            VStack(alignment: .leading, spacing: 2) {
                Text(address.isEmpty ? "Enter IP or host name…" : host.title)
                    .font(.system(size: 14, weight: .medium)).foregroundStyle(address.isEmpty ? SD.faint : SD.text)
                    .lineLimit(1)
                Text(host.user.isEmpty ? "ssh" : "ssh, " + host.user).font(.system(size: 11.5)).foregroundStyle(SD.sub)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 60)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SD.card))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SD.tint, lineWidth: 1.5))
    }

    /// A host's card; `onItsGroupsPage`, under its group's heading, which names its team already.
    private func hostCard(_ host: SavedHost, onItsGroupsPage: Bool = false) -> some View {
        let destination = model.destination(host)
        let keeps = model.keepsShells(destination) == true
        let shells = running.shells(on: destination, hostID: host.id.uuidString).count
        return HostCard(tile: HostTile(host: host, keeps: keeps), title: host.title,
                        subtitle: hostSubtitle(host), kept: shells, notKept: model.keepsShells(destination) == false,
                        team: TeamMark.of(host, in: model.book, named: !onItsGroupsPage),
                        connect: { open(host, destination) }) {
            if host.connection == .ssh {
                Button("New Shell") { actions.connect(destination) }
                if keeps { Button("Running Shells…") { listing = destination } }
                KeepShellsButton(keeps: keeps) { model.setKeepsShells($0, destination) }
                if keeps {
                    AgentPagesButton(on: model.agentsUsePages(destination)) { model.setAgentsUsePages($0, destination) }
                }
            } else {
                Button(host.connection == .serial ? "Open Serial Console" : "Open Telnet Session") {
                    actions.openConsole(host)
                }
            }
            Divider()
            // A team's host shared to view only is not changed here (07-TEAMS.md §1).
            let editable = model.book.canEdit(host)
            Button("Edit…") { editing = HostEditorItem(host: host, isNew: false) }
                .disabled(!editable)
            if !model.book.groups.isEmpty && editable {
                Menu("Move to Group") {
                    ForEach(model.book.groups.filter { model.book.canEdit(group: $0.id) }) { group in
                        Button(group.name) { _ = moveHosts([host.id.uuidString], to: group.id) }
                            .disabled(host.groupID == group.id)
                    }
                    if host.groupID != nil {
                        Divider()
                        Button("Remove from Group") { _ = moveHosts([host.id.uuidString], to: nil) }
                    }
                }
            }
            if host.connection == .ssh {
                Button("Copy SSH Command") { Clipboard.copy(Self.sshCommand(destination)) }
            }
            // Who logs in there with their own key: a team's members (07-TEAMS.md §1), or on a host of no team's the
            // user's other devices (06-SYNC.md §1), let in by whoever logs in there.
            if editable && (model.book.team(of: host) != nil || host.connection == .ssh) {
                Button("Who May Log In…") { lettingIn = host }
            }
            Divider()
            Button("Remove", role: .destructive) { removing = host }
                .disabled(!editable)
        }
        .draggable(host.id.uuidString)
    }

    private func hostSubtitle(_ host: SavedHost) -> String {
        if let console = model.consoleSubtitle(host) { return console }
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
        return HostCard(tile: HostTile(look: model.look(of: destination), keeps: keeps),
                        title: host.alias, subtitle: detail, notKept: model.keepsShells(destination) == false,
                        monoTitle: true, tag: "config", dashed: true, connect: { open(destination) }) {
            Button("New Shell") { actions.connect(destination) }
            if keeps { Button("Running Shells…") { listing = destination } }
            KeepShellsButton(keeps: keeps) { model.setKeepsShells($0, destination) }
            if keeps {
                AgentPagesButton(on: model.agentsUsePages(destination)) { model.setAgentsUsePages($0, destination) }
            }
            Divider()
            Button("Copy SSH Command") { Clipboard.copy("ssh " + host.alias) }
        }
    }

    // MARK: Empty

    private var noHosts: some View {
        VStack(spacing: 12) {
            AppMark(size: 72)
            Text("Add your first host").font(.system(size: 22, weight: .bold))
            Text("\(AppName.shown) opens shells on your servers, NAS and routers over SSH. Where it may keep them, shells keep "
                 + "running when you leave and come back with their screen.")
                .font(.system(size: 14)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
            newHostButton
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

/// The host menu's choice of keeping its shells, said as what it does — not a check mark, whose absence was all that
/// told a host's shells were not kept (Kennt, 2026-10-25).
/// A host's agents and this device's pages beside their shells (05-WINDOWS.md §3), in the host's menu while its shells
/// are kept: what the button does, as Keep Shells says it.
struct AgentPagesButton: View {
    let on: Bool
    let set: (Bool) -> Void

    var body: some View {
        if on {
            Button("Keep Agents Off Pages", systemImage: "hand.raised") { set(false) }
        } else {
            Button("Let Agents Use Pages", systemImage: "sparkles") { set(true) }
        }
    }
}

struct KeepShellsButton: View {
    let keeps: Bool
    let set: (Bool) -> Void

    var body: some View {
        if keeps {
            Button("Stop Keeping Shells", systemImage: "stop.circle") { set(false) }
        } else {
            Button("Keep Shells Running", systemImage: "checkmark.circle") { set(true) }
        }
    }
}

/// A host card (README §2, 60 pt): tile, name, subtitle, and ••• with the host's menu; tapped, it connects. Its shells
/// kept there are said in front of its address, which stays (a review of 2026-10-25: "1 shell kept" took its place).
struct HostCard<Menu: View>: View {
    let tile: HostTile
    let title: String
    let subtitle: String
    /// The shells kept on it, said first in `tint`.
    var kept = 0
    /// Its shells are not kept (the user said so): said first, faint, so the card tells how it opens.
    var notKept = false
    var monoTitle = false
    var tag = ""
    /// The mark of a host shared with a team (TeamMark); nil for one that is not.
    var team: TeamMark?
    var dashed = false
    let connect: () -> Void
    @ViewBuilder var menu: () -> Menu
    @State private var hovering = false

    /// "1 shell kept · kennt · 100.64.0.40", or "not kept · 100.64.0.30" for a host whose shells end with their
    /// connection: that first, so a line too long gives up its address's end.
    static func subtitleText(_ subtitle: String, kept: Int, notKept: Bool = false) -> Text {
        let first: Text
        if kept > 0 {
            first = Text(kept == 1 ? "1 shell kept" : "\(kept) shells kept").foregroundStyle(SD.alive)
        } else if notKept {
            first = Text("not kept").foregroundStyle(SD.faint)
        } else {
            return Text(subtitle).foregroundStyle(SD.sub)
        }
        return subtitle.isEmpty ? first : first + Text(" · " + subtitle).foregroundStyle(SD.sub)
    }

    var body: some View {
        HStack(spacing: 12) {
            tile
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(monoTitle ? .system(size: 13, design: .monospaced) : .system(size: 14, weight: .medium))
                    .lineLimit(1)
                Self.subtitleText(subtitle, kept: kept, notKept: notKept).font(.system(size: 11.5)).lineLimit(1)
            }
            Spacer(minLength: 0)
            if let team { team }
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

/// A host shared with a team, as its card or row says it (a review of 2026-10-29: two hosts in the Team Test group
/// looked like any other on the Hosts page): the people symbol with the team's name — its group's — tinted; the symbol
/// alone where its group's heading names the team already. Its tooltip and VoiceOver say who shares it.
struct TeamMark: View {
    let name: String
    /// Whose team it is: empty when this user shared it.
    let owner: String
    /// Shared with this user to view only.
    let viewOnly: Bool
    var named = true

    /// `host`'s mark in `book`; nil when its group is shared with no team.
    @MainActor static func of(_ host: SavedHost, in book: HostBook, named: Bool = true) -> TeamMark? {
        guard let id = host.groupID, let team = book.team(of: host) else { return nil }
        return TeamMark(name: book.group(id)?.name ?? "Team", owner: team.owner, viewOnly: !team.canEdit,
                        named: named)
    }

    /// The words of its tooltip and VoiceOver: "Shared with the team Team Test", "Kennt's team Team Test, view only".
    var words: String {
        let whose = owner.isEmpty ? "Shared with the team \(name)" : "\(owner)'s team \(name)"
        return viewOnly ? whose + ", view only" : whose
    }

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "person.2.fill").font(.system(size: 9.5))
            if named { Text(name).font(.system(size: 10.5, weight: .medium)).lineLimit(1) }
            if viewOnly { Image(systemName: "eye").font(.system(size: 9)) }
        }
        .foregroundStyle(SD.tint)
        .padding(.horizontal, 6).padding(.vertical, 3)
        .background(Capsule().fill(SD.tintSoft))
        .fixedSize()
        .help(words)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(words)
    }
}

/// A machine's line in Running: its tile with the dot of its most pressing shell, its name, how many shells and how many
/// wait or need the user, and the chevron that opens it to its shells.
struct RunningGroupLine: View {
    let group: RunningGroup
    let open: Bool
    let toggle: () -> Void

    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 10) {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(SD.faint)
                    .rotationEffect(.degrees(open ? 90 : 0))
                    .frame(width: 14)
                HostTile(look: group.look, size: 26, radius: 7)
                Text(group.host).font(.system(size: 14, weight: .semibold)).foregroundStyle(SD.text).lineLimit(1)
                Image(systemName: AppSidebar.symbol(of: group.mark))
                    .font(.system(size: group.mark == .trouble ? 11 : 7))
                    .foregroundStyle(AppSidebar.colour(of: group.mark))
                Text(group.summary).font(.system(size: 12.5))
                    .foregroundStyle(group.mark == .trouble ? SD.red : group.mark == .waiting ? SD.amber : SD.sub)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(group.host), \(group.summary)")
        .accessibilityValue(open ? "open" : "closed")
        .accessibilityIdentifier("running.group.\(group.host)")
    }
}

/// A desk of several shells (05-WINDOWS.md §1): its panes drawn as they are split, each with its shell's last lines,
/// above its name and what a tap does (Kennt, 2026-10-30: a card of the desk above a card of each of its shells said the
/// same shells twice). Another device's opens whole ("Open as on MacBook Pro"), a pane taken out of it afterwards, in the
/// desk (Move to New Desk); this device's own comes to the front ("Show Desk"), its shells taken back first where
/// another device took them over ("Take Back"). Its shells have no cards of their own.
struct RunningDeskCard: View {
    let desk: ArrangedDesk
    /// Its shells as Running lists them, in its reading order.
    let shells: [RunningShell]
    /// The card's height, points: the panes' and the 52 of its name.
    var height: CGFloat = 200
    let open: () -> Void

    /// The desk's name: the one the user gave it, else its first shell's folder, as a desk is named.
    private var title: String {
        if !desk.arrangement.tab.name.isEmpty { return desk.arrangement.tab.name }
        guard let first = shells.first else { return "Desk" }
        let folder = (first.folder as NSString).lastPathComponent
        return folder.isEmpty ? first.name : folder
    }

    private var detail: String {
        "\(shells.count) shells · " + shells.map(\.name).joined(separator: ", ")
    }

    private var waiting: Bool { shells.contains { $0.state == .waiting } }

    /// Whether a desk's shells are all in panes here, open or taken over from them: this device's own desk, which the
    /// card brings to the front.
    static func isHere(_ shells: [RunningShell]) -> Bool { !shells.isEmpty && shells.allSatisfy(\.isInPaneHere) }

    /// What a tap does, on the card's right: this device's own desk is shown, its shells taken back first when another
    /// device took any over; another device's is opened as that device has it.
    static func action(_ desk: ArrangedDesk, _ shells: [RunningShell]) -> String {
        guard isHere(shells) else { return "Open as on \(desk.arrangement.device)" }
        return shells.contains { $0.takenFrom != nil } ? "Take Back" : "Show Desk"
    }

    private var action: String { Self.action(desk, shells) }

    var body: some View {
        let byKeeper = Dictionary(shells.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        Button(action: open) {
            VStack(spacing: 0) {
                Group {
                    if let tree = desk.arrangement.tab.root.tree {
                        DeskMiniature(tree: tree, shells: byKeeper)
                    } else {
                        SD.termBg
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
                HStack(spacing: 10) {
                    Image(systemName: "rectangle.split.3x1")
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(SD.tint)
                        .frame(width: 30, height: 30)
                        .background(SD.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(1)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(action)
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(SD.tint)
                        .lineLimit(1)
                }
                .padding(.horizontal, 12)
                .frame(height: 52)
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .sdCard(radius: 14, waiting: waiting)
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(title), \(detail)")
        .accessibilityHint(!Self.isHere(shells) ? "Opens the desk as on \(desk.arrangement.device)"
                           : shells.contains { $0.takenFrom != nil } ? "Takes the desk's shells back" : "Shows the desk")
        .accessibilityIdentifier("running.desk")
    }
}

/// A desk's panes as its device split them, each its shell's last lines (RunningDeskCard): a pane of several tabs shows
/// the one it shows, and how many it has; a pane whose shell is not listed here — ended, or open here — stays empty.
private struct DeskMiniature: View {
    let tree: PaneTree<SavedPane>
    let shells: [String: RunningShell]

    var body: some View { node(tree) }

    /// A split's children laid along its axis at their shares, a point apart; a leaf, its pane. Type-erased, as the
    /// tree is drawn recursively.
    private func node(_ tree: PaneTree<SavedPane>) -> AnyView {
        switch tree {
        case .leaf(let pane):
            return AnyView(paneView(pane))
        case .split(let axis, let children, let fractions):
            return AnyView(GeometryReader { geometry in
                let along = axis == .horizontal ? geometry.size.width : geometry.size.height
                let room = max(along - CGFloat(children.count - 1), 0)
                let layout = axis == .horizontal ? AnyLayout(HStackLayout(spacing: 1)) : AnyLayout(VStackLayout(spacing: 1))
                layout {
                    ForEach(children.indices, id: \.self) { index in
                        let length = room * fractions[index]
                        node(children[index])
                            .frame(width: axis == .horizontal ? length : nil, height: axis == .vertical ? length : nil)
                    }
                }
            }
            .background(SD.sep))
        }
    }

    private func paneView(_ pane: SavedPane) -> some View {
        let members = pane.members
        let shown = pane.tabs.isEmpty ? pane : pane.tabs[min(max(pane.selected, 0), pane.tabs.count - 1)]
        let shell = shells[shown.keeper]
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array((shell?.preview ?? []).enumerated()), id: \.offset) { _, line in
                Text(line.isEmpty ? " " : line).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 9.5, design: .monospaced))
        .foregroundStyle(SD.termDim)
        .padding(.horizontal, 9).padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SD.termBg)
        .overlay(alignment: .topTrailing) {
            HStack(spacing: 4) {
                if members.count > 1 {
                    Text("\(members.count) tabs").font(.system(size: 9.5, weight: .medium)).foregroundStyle(SD.faint)
                }
                if shell?.state == .waiting { StatusDot(colour: SD.amber, size: 6) }
            }
            .padding(6)
        }
        .clipped()
    }
}

/// A Running card: tall with its screen's last lines when they are known — a pane's here, its keeper's elsewhere — else
/// short, for a keeper from before 2026-10-25.
struct RunningCard: View {
    let shell: RunningShell
    /// Under its machine's line (RunningGroupLine): named by what runs in it, the machine said above it.
    var inGroup = false

    /// The card's action, beside its host: Reconnect for a lost link, Remove for an ended shell; nil for none.
    private var actionTitle: String? {
        shell.canBeReconnected ? "Reconnect" : shell.canBeRemoved ? "Remove" : nil
    }

    /// The detail lines, with the state first when the action takes its place on the right: "connection lost" beside
    /// both left the host "t…" (2026-10-27).
    private var detailLines: [String] {
        let lines = inGroup ? shell.detailLinesInGroup : shell.detailLines
        guard actionTitle != nil else { return lines }
        let state = shell.stateText
        return lines.map { $0.isEmpty ? state : state + " · " + $0 } + [state]
    }
    let height: CGFloat
    /// Removes an ended shell (its keeper ends).
    var remove: () -> Void = {}
    /// Opens a shell kept elsewhere to watch it, taking it from no one (07-TEAMS.md §1).
    var watch: () -> Void = {}
    /// Connects a pane here whose link is lost again, as its pane's Reconnect does.
    var reconnect: () -> Void = {}
    let open: () -> Void

    var body: some View {
        let waiting = shell.state == .waiting
        Button(action: open) {
            VStack(spacing: 0) {
                if shell.showsScreen && shell.fullScreen {
                    // A full-screen program's last lines are a piece of its interface: what it is doing says more.
                    VStack(alignment: .leading, spacing: 4) {
                        Text(shell.screenTitle.isEmpty ? shell.name : shell.screenTitle)
                            .font(.system(size: 12.5, weight: .medium)).foregroundStyle(SD.text).lineLimit(2)
                        Text("\(shell.name) · full screen").font(.system(size: 10.5)).foregroundStyle(SD.faint)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 11).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .background(SD.termBg)
                    .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
                } else if shell.showsScreen {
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
                HStack(spacing: 10) {
                    RunningTile(shell: shell, size: 30)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(inGroup ? shell.titleInGroup : shell.hostTitle).font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        // The host and the time stay whole; a folder that does not fit gives way to its last
                        // name, then goes. Cut short in place, it showed only "…" (2026-10-23).
                        ViewThatFits(in: .horizontal) {
                            ForEach(Array(detailLines.enumerated()), id: \.offset) { _, line in
                                Text(line).lineLimit(1)
                            }
                        }
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(SD.sub)
                    }
                    // Before the spacer, which otherwise shared the card's width with it and cut "MacBook pro" and
                    // "3 h 50 m" short beside empty space (2026-10-23).
                    .layoutPriority(1)
                    Spacer(minLength: 0)
                    if let action = actionTitle {
                        // Room for the action, laid over the card, not inside it: inside the card's button it was no
                        // button of its own to VoiceOver, and pressing it pressed the card (2026-10-27).
                        Text(action).font(.system(size: 12, weight: .semibold)).fixedSize().hidden()
                    } else {
                        Text(shell.stateText).font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(waiting ? SD.amber : SD.sub)
                            .lineLimit(1).fixedSize()
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 52)
            }
            .frame(height: height)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .sdCard(radius: 14, waiting: waiting)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .bottomTrailing) {
            if let action = actionTitle {
                // What the user wants first of a lost link is it back; of an ended shell, it gone (a review of
                // 2026-10-27).
                Button(action, action: shell.canBeReconnected ? reconnect : remove)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(SD.tint)
                    .fixedSize()
                    .frame(height: 52)
                    .padding(.trailing, 12)
                    .accessibilityIdentifier(shell.canBeReconnected ? "running.reconnect" : "running.remove")
            }
        }
        .contextMenu {
            if shell.canBeWatched { Button("Watch", systemImage: "eye", action: watch) }
            if shell.canBeReconnected { Button("Reconnect", systemImage: "arrow.clockwise", action: reconnect) }
            if shell.canBeRemoved { Button("Remove", systemImage: "trash", role: .destructive, action: remove) }
        }
    }
}

/// A running shell's host tile, its kind at a glance (Kennt, 2026-10-25), with the shell's state as its badge.
struct RunningTile: View {
    let shell: RunningShell
    var size: CGFloat = 30

    var body: some View {
        HostTile(look: shell.look, size: size, radius: size * 0.27)
            .overlay(alignment: .bottomTrailing) {
                // Trouble has its own shape, not red alone: red and green are the pair most often told apart badly.
                Circle().fill(shell.dotColour).frame(width: shell.isTrouble ? 13 : 10, height: shell.isTrouble ? 13 : 10)
                    .overlay {
                        if shell.isTrouble {
                            Text("!").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                        }
                    }
                    .overlay(Circle().stroke(SD.card, lineWidth: 2))
                    .offset(x: 3, y: 3)
                    .help(shell.dotHelp)
            }
    }
}

/// How a running shell is described, on a Running card and in the iPhone's Running list.
extension RunningShell {
    var dotColour: Color {
        if isTrouble { return SD.red }
        switch state {
        case .waiting: return SD.amber
        case .ended, .reconnecting: return SD.faint
        default: return SD.alive
        }
    }

    /// What the dot means, for its tooltip: the dot is the shell's, not whether its host can be reached (a review of
    /// 2026-10-27 read it so).
    var dotHelp: String {
        switch state {
        case .waiting: "This shell waits for you"
        case .running, .atPrompt: "This shell is running"
        case .heldElsewhere(let device): "This shell is running, held by \(device)"
        case .reconnecting: "Reconnecting to this shell's keeper"
        case .stillTrying: "This shell's host has not been reached for over a minute. Still trying"
        case .lost(let reason):
            "The connection to this shell ended\(reason.isEmpty ? "" : ": \(Sentence.of(reason).dropLast())"). "
                + "Reconnect in its pane"
        case .ended(let code, let signal):
            isTrouble ? "This shell's program ended by \(signal): it crashed or was killed"
                : signal.isEmpty ? "This shell ended, exit \(code)" : "This shell ended by \(signal)"
        }
    }

    /// What runs in it, unless it is the shell itself at its prompt, which says nothing the state does not: "claude".
    var program: String? { RunningShells.isShell(name) || name == "shell" ? nil : name }

    /// The detail line under the host's name, longest first: what runs, folder and time; then the folder's last name
    /// only; then no folder. The host is the title: which server it is matters more than that it runs bash (Kennt,
    /// 2026-10-25).
    var detailLines: [String] {
        let line = { (folder: String?) in [program, folder, duration].compactMap { $0 }.joined(separator: " · ") }
        guard !folder.isEmpty else { return [line(nil)] }
        let last = (folder as NSString).lastPathComponent
        var lines = [line(folder)]
        if last != folder, !last.isEmpty { lines.append(line("…/" + last)) }
        lines.append(line(nil))
        return lines
    }

    /// Its card's title under its machine's line: its folder's last name — the project it works on ("sdterm",
    /// "ktop"), "~" for its home — else what runs in it, else "shell"; with its number when another there reads alike.
    /// What runs was the title until a review of 2026-10-29: five cards all read "claude --resume …" in bold, and the
    /// session id after it means nothing to a person.
    var titleInGroup: String {
        let last = (folder as NSString).lastPathComponent
        let title = last.isEmpty ? (command ?? "shell") : last
        return number > 1 ? "\(title) · \(number)" : title
    }

    /// The detail line under its title, longest first: what runs and its time; then what runs alone. The folder is the
    /// title, so it is said only when the title had to be something else.
    var detailLinesInGroup: [String] {
        let what = (folder as NSString).lastPathComponent.isEmpty ? nil : command
        let full = [what, duration].compactMap { $0 }.joined(separator: " · ")
        return what == nil || duration == nil ? [full] : [full, what!]
    }

    /// What runs in it as a person reads it: its command line without the arguments that are ids — a session's
    /// UUID, a long hex digest — which tell one run from another to a program, not to the user ("claude --resume").
    var command: String? { program.map(Self.readable) }

    /// `commandLine` with its id-like arguments left out.
    static func readable(_ commandLine: String) -> String {
        commandLine.split(separator: " ").filter { !isID($0) }.joined(separator: " ")
    }

    /// Whether `word` is an id: a UUID, or 12 or more hex digits (dashes aside) with a digit among them, so a word
    /// such as "deadbeefcafe" spelled in letters only stays.
    private static func isID(_ word: Substring) -> Bool {
        if UUID(uuidString: String(word)) != nil { return true }
        let digits = word.filter { $0 != "-" }
        return digits.count >= 12 && digits.allSatisfy(\.isHexDigit) && digits.contains(where: \.isNumber)
    }

    /// How long a shell elsewhere has run (one open here shows it on the right instead).
    private var duration: String? {
        guard !isOpenHere else { return nil }
        switch state {
        case .running(let since?), .atPrompt(let since?): return durationText(since: since)
        default: return nil
        }
    }

    /// Whether the shell ended and is kept elsewhere only for its end to be seen: Remove ends its keeper. One open here
    /// is closed with its pane.
    var canBeRemoved: Bool {
        guard case .ended = state else { return false }
        return !isOpenHere && kept != nil
    }

    /// The state on the right: "Waiting", how long it has run here, "on Mac", "at prompt", "ended · exit 0",
    /// "reconnecting…", "connection lost".
    var stateText: String {
        switch state {
        case .waiting: return "Waiting"
        case .running(let since): return isOpenHere ? since.map { durationText(since: $0) } ?? "" : ""
        case .heldElsewhere(let device): return "on \(device)"
        case .atPrompt: return "at prompt"
        case .ended(let code, let signal): return signal.isEmpty ? "ended · exit \(code)" : "ended · \(signal)"
        case .reconnecting: return "reconnecting…"
        case .stillTrying: return "host not reached"
        case .lost: return "connection lost"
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
        model.save(SavedHost(label: "gpu-box", address: "100.88.12.4", user: "stan", system: "Linux", platform: "gpu",
                             os: "ubuntu", groupID: lab.id))
        model.save(SavedHost(label: "nas", address: "nas.local", user: "stan", system: "Linux", platform: "nas", os: "synology",
                             groupID: lab.id))
        model.save(SavedHost(label: "router", address: "192.168.1.1", user: "admin", kind: .router, os: "openwrt"))
        model.save(SavedHost(label: "mac-mini", address: "mac-mini", user: "stan", system: "Darwin", os: "macos"))
        model.save(SavedHost(label: "build-01", address: "10.0.4.11", user: "ci", system: "Linux", os: "debian", groupID: work.id))
        model.save(SavedHost(label: "db-replica", address: "10.0.4.20", user: "postgres", kind: .database, os: "rocky",
                             groupID: work.id))
        model.setKeepsShells(true, model.destination(model.book.hosts[0]))
        return model
    }
}

#Preview("Hosts", traits: .fixedLayout(width: 1060, height: 720)) {
    @Previewable @State var search = ""
    let model = PreviewHosts.model()
    let session = TerminalSession()
    HostsView(model: model, running: RunningShells(session: session, connect: model), session: session,
              actions: HostsActions(connect: { _ in }, openRunning: { _ in }, reconnect: { _ in }), search: $search)
}
#endif

/// A host keeping several shells, for the user to choose which to continue, or a new one.
struct HostChoice: Identifiable {
    let destination: SCDestination
    let shells: [RunningShell]
    var id: String { ConnectModel.key(destination) }
}

extension View {
    /// Asks which of a host's shells to continue (HostChoice), or to start a new one.
    func continueChooser(_ choice: Binding<HostChoice?>, actions: HostsActions) -> some View {
        confirmationDialog("Continue a shell", isPresented: Binding(get: { choice.wrappedValue != nil },
                                                                    set: { if !$0 { choice.wrappedValue = nil } }),
                           titleVisibility: .visible, presenting: choice.wrappedValue) { item in
            ForEach(item.shells) { shell in
                Button(([shell.program, shell.folder].compactMap { $0 }.filter { !$0.isEmpty } + [shell.stateText])
                    .filter { !$0.isEmpty }.joined(separator: " · ")) { actions.openRunning(shell) }
            }
            Button("New Shell") { actions.connect(item.destination) }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            Text("\(item.shells.count) shells are kept on this host. Continue one, or start a new one.")
        }
    }
}
