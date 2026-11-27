//
//  @file        PhoneHostsView.swift
//  @description The iPhone's Hosts tab (design README §6, ROUND3.md §1.2, §2, §12): a large title with Edit and "+",
//               the search, then inset lists — Running (a line per machine, opened to its shells), Groups, and the
//               hosts, each of which connects when tapped and has the host's menu on a long press.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-27
//
//  The iPad's Hosts view (HostsView) laid out as a phone's lists: the same models, the same editors and dialogs, the
//  same quick connection (a "user@host" typed in the search is offered as a row). A group opens as a page of its own.
//  Edit and a swipe remove a host, after the same confirmation as the iPad's menu. "+" opens New Host's menu
//  (HostSources.swift): a host, a group, Import from SSH Config, a cloud; a cloud's group page lists it again when
//  pulled down, and its Edit opens the cloud's sheet.
//

import Hosts
import Layout
import SDCoreBridge
import SwiftUI
import TerminalKit

struct PhoneHostsView: View {
    @Bindable var connect: ConnectModel
    let running: RunningShells
    let session: TerminalSession
    let actions: HostsActions
    @State private var search = ""
    @State private var editing: HostEditorItem?
    @State private var editingGroup: GroupEditorItem?
    @State private var source: HostSource?
    @State private var listing: PhoneListing?
    @State private var removing: SavedHost?
    /// A team's host whose members' keys are being let in (LetInSheet).
    @State private var lettingIn: SavedHost?
    /// A host whose shells to continue, chosen among (more than one kept there).
    @State private var choosing: HostChoice?

    /// The Running rows shown before "All Running Shells" (ROUND3.md §1.2: at most four).
    static let runningRows = 4

    var body: some View {
        Group {
            if connect.book.hosts.isEmpty && running.shells.isEmpty && search.isEmpty {
                ScrollView { PhoneNoHosts(newHost: newHost) }
            } else {
                list
            }
        }
        .background(SD.bg)
        .navigationTitle("Hosts")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $search, prompt: "Search hosts, or type user@host")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) { EditButton() }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("New Host", systemImage: "plus", action: newHost)
                    HostSourceMenu(newGroup: { editingGroup = GroupEditorItem(group: HostGroup(name: ""), isNew: true) },
                                   choose: { source = $0 })
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("Add")
            }
        }
        .navigationDestination(for: PhoneGroupPage.self) { page in
            PhoneGroupView(connect: connect, groupID: page.id, row: hostRow, edit: { editingGroup = $0 },
                           editCloud: { source = .cloud($0.provider, $0) })
        }
        .navigationDestination(for: PhoneRunningPage.self) { _ in
            List {
                // Another device's desks of several shells (05-WINDOWS.md §1), opened whole: the iPhone shows a desk's
                // panes one at a time, a swipe apart (PhoneTerminal).
                let shells = running.shells
                let byKeeper = Dictionary(shells.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let desks = running.desks
                if !desks.isEmpty {
                    Section {
                        ForEach(desks) { desk in
                            let members = desk.members.compactMap { byKeeper[$0] }
                            RunningDeskCard(desk: desk, shells: members, height: 160) {
                                actions.open(desk, members, room: nil)
                            }
                            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                            .listRowBackground(Color.clear)
                        }
                    }
                }
                ForEach(RunningShells.outsideDesks(shells, desks)) { shell in runningRow(shell) }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(SD.bg)
            .navigationTitle("Running")
            .toolbar {
                let ended = RunningShells.removable(running.shells).count
                if ended >= 2 {
                    Button("Remove Ended (\(ended))") { running.removeEnded() }
                        .accessibilityIdentifier("running.removeEnded")
                }
            }
        }
        .onAppear {
            running.shown()
            connect.clouds.listStale()
        }
        .onDisappear { running.hidden() }
        .sheet(item: $editing) { item in
            HostEditorSheet(model: connect, host: item.host, isNew: item.isNew, done: { editing = nil })
        }
        .sheet(item: $editingGroup) { item in
            GroupEditorSheet(model: connect, group: item.group, isNew: item.isNew, done: { editingGroup = nil })
        }
        .hostSourceSheet($source, model: connect, session: session)
        .continueChooser($choosing, actions: actions)
        .dialogSheet(item: Binding(get: { running.removeFailure.map(HostsView.removeFailed) },
                                   set: { if $0 == nil { running.removeFailure = nil } }))
        .sheet(item: $listing) { item in
            let saved = connect.savedHost(item.destination)
            KeptShellsView(destination: item.destination, session: session, hostName: saved?.title ?? item.destination.host,
                           tile: connect.look(of: item.destination),
                           open: { destination, kept, boot in
                listing = nil
                actions.openRunning(RunningShell(id: kept.keeperID, name: kept.program, host: "", folder: "",
                                                 state: .running(since: nil), preview: [], handle: nil,
                                                 destination: destination, kept: kept, hostBoot: boot,
                                                 look: .kind(.other, .gray)))
            }, done: { listing = nil })
        }
        .sheet(item: $lettingIn) { host in
            if connect.book.team(of: host) != nil {
                LetInSheet(host: host, connect: connect, session: session) { lettingIn = nil }
            } else {
                OwnDevicesSheet(host: host, connect: connect, session: session) { lettingIn = nil }
            }
        }
        .confirmationDialog("Remove \(removing?.title ?? "")?", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remove Host", role: .destructive) { if let host = removing { connect.removeHost(host) } }
        } message: {
            Text(removing.map { connect.removalNote($0) } ?? "")
        }
    }

    private var list: some View {
        List {
            if let quick = quickConnect {
                Section {
                    Button { actions.connect(quick) } label: {
                        HStack(spacing: 12) {
                            HostTile(glyph: ">", colour: .hue(160))
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Connect to \(ConnectModel.key(quick))").font(.system(size: 16, weight: .medium))
                                Text("Or add it as a host to keep it").font(.system(size: 12.5)).foregroundStyle(SD.sub)
                            }
                        }
                    }
                    .foregroundStyle(SD.text)
                    Button("Add as Host…") {
                        editing = HostEditorItem(host: SavedHost(address: quick.host, user: quick.user,
                                                                 port: Int(quick.port)), isNew: true)
                    }
                }
                .listRowBackground(SD.card)
            }
            if search.isEmpty { runningSection }
            if search.isEmpty && !connect.book.groups.isEmpty { groupsSection }
            Section("Hosts") {
                if filteredHosts.isEmpty {
                    Text(search.isEmpty ? "Hosts you add are kept here, and on your other devices." : "No host matches.")
                        .font(.system(size: 14)).foregroundStyle(SD.sub)
                        .listRowBackground(SD.card)
                } else {
                    ForEach(filteredHosts) { host in hostRow(host) }
                        .onDelete { offsets in removing = offsets.first.map { filteredHosts[$0] } }
                }
            }
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
    }

    // MARK: Running

    @ViewBuilder private var runningSection: some View {
        let shells = running.shells
        Section("Running") {
            if shells.isEmpty {
                HStack(spacing: 12) {
                    HostTile(glyph: "$_", colour: .hue(160), size: 36, radius: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No shells running").font(.system(size: 15, weight: .semibold))
                        Text("Shells you open on a host that keeps them show here, and stay here after you leave.")
                            .font(.system(size: 12.5)).foregroundStyle(SD.sub)
                    }
                }
                .padding(.vertical, 4)
                .listRowBackground(SD.card)
            } else {
                // One line per machine, opened to its shells (Kennt, 2026-10-29); those needing the user open first.
                ForEach(RunningShells.groups(shells)) { group in
                    let open = running.groupChoices.isOpen(group)
                    RunningGroupLine(group: group, open: open) { running.groupChoices.toggle(group) }
                        .listRowBackground(SD.card)
                    if open {
                        ForEach(group.shells) { shell in runningRow(shell).padding(.leading, 14) }
                    }
                }
                if shells.count > Self.runningRows {
                    NavigationLink(value: PhoneRunningPage()) {
                        Text("All \(shells.count) Running Shells").foregroundStyle(SD.tint)
                    }
                    .listRowBackground(SD.card)
                }
            }
        }
    }

    /// A running shell (README §6): its host's tile with its dot, its host's name, what runs and its folder, and its
    /// state; a waiting one in amber.
    private func runningRow(_ shell: RunningShell) -> some View {
        let waiting = shell.state == .waiting
        return Button { actions.openRunning(shell) } label: {
            HStack(spacing: 11) {
                RunningTile(shell: shell, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(shell.hostTitle).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    ViewThatFits(in: .horizontal) {
                        ForEach(Array(shell.detailLines.enumerated()), id: \.offset) { _, line in
                            Text(line).lineLimit(1)
                        }
                    }
                    .font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.sub)
                }
                .layoutPriority(1)
                Spacer(minLength: 0)
                Text(shell.stateText).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(waiting ? SD.amber : SD.sub).lineLimit(1).fixedSize()
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(SD.text)
        // A waiting shell's row is amber (README §6).
        .listRowBackground(waiting ? SD.amberSoft : SD.card)
        .swipeActions {
            if shell.canBeRemoved {
                Button("Remove", systemImage: "trash", role: .destructive) { running.remove(shell) }
            }
            if shell.canBeReconnected {
                Button("Reconnect", systemImage: "arrow.clockwise") { actions.reconnect(shell) }.tint(SD.tint)
            }
        }
        .contextMenu {
            if shell.canBeWatched { Button("Watch", systemImage: "eye") { actions.openRunning(shell.toWatch()) } }
            if shell.canBeReconnected { Button("Reconnect", systemImage: "arrow.clockwise") { actions.reconnect(shell) } }
            if shell.canBeRemoved { Button("Remove", systemImage: "trash", role: .destructive) { running.remove(shell) } }
        }
        .accessibilityIdentifier("running.\(shell.name)")
    }

    // MARK: Groups

    private var groupsSection: some View {
        Section {
            ForEach(connect.book.groups) { group in
                NavigationLink(value: PhoneGroupPage(id: group.id)) {
                    HStack(spacing: 12) {
                        GroupTile(colour: group.colour, size: 36, provider: connect.book.cloud(ofGroup: group.id)?.provider)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.name).font(.system(size: 16, weight: .medium)).lineLimit(1)
                            Text(group.note(count: connect.book.hosts(in: group.id).count,
                                            team: connect.book.teams[group.id]))
                                .font(.system(size: 12.5)).foregroundStyle(SD.sub).lineLimit(1)
                        }
                    }
                }
                .listRowBackground(SD.card)
            }
        } header: {
            HStack {
                Text("Groups")
                Spacer()
                Button("New Group") { editingGroup = GroupEditorItem(group: HostGroup(name: ""), isNew: true) }
                    .font(.system(size: 13, weight: .medium)).textCase(nil)
            }
        }
    }

    // MARK: Hosts

    private var filteredHosts: [SavedHost] { connect.hosts(matching: search) }

    /// The search text as a host to connect to, when it names one that is not in the book.
    private var quickConnect: SCDestination? {
        let text = search.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, filteredHosts.isEmpty else { return nil }
        return ConnectModel.destination(text)
    }

    /// Opens a host as HostsView's card does: its shell continued, a choice among several, or a new one.
    private func open(_ destination: SCDestination, hostID: String = "") {
        let shells = running.continuable(on: destination, hostID: hostID)
        switch shells.count {
        case 0: actions.connect(destination)
        case 1: actions.openRunning(shells[0])
        default: choosing = HostChoice(destination: destination, shells: shells)
        }
    }

    /// A host (README §6): its 36 pt tile with the keeper badge, its name, what it is or how many shells it keeps, and
    /// a chevron; tapped, it connects; the host's menu on a long press, Edit and Remove on a swipe.
    private func hostRow(_ host: SavedHost) -> some View {
        let destination = connect.destination(host)
        let keeps = connect.keepsShells(destination) == true
        let shells = running.shells(on: destination, hostID: host.id.uuidString).count
        return Button {
            if host.connection == .ssh { open(destination, hostID: host.id.uuidString) } else { actions.openConsole(host) }
        } label: {
            HStack(spacing: 12) {
                HostTile(host: host, keeps: keeps)
                VStack(alignment: .leading, spacing: 2) {
                    Text(host.title).font(.system(size: 16)).lineLimit(1)
                    HostCard<EmptyView>.subtitleText(subtitle(host), kept: shells,
                                                     notKept: connect.keepsShells(destination) == false)
                        .font(.system(size: 12.5)).lineLimit(1)
                }
                Spacer(minLength: 0)
                if let team = TeamMark.of(host, in: connect.book) { team }
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(SD.faint)
            }
            .contentShape(Rectangle())
        }
        .foregroundStyle(SD.text)
        .listRowBackground(SD.card)
        .accessibilityIdentifier("host.\(host.title)")
        .swipeActions(edge: .trailing) {
            // A team's host shared to view only is not changed here (07-TEAMS.md §1).
            if connect.book.canEdit(host) {
                Button("Remove", role: .destructive) { removing = host }
                Button("Edit") { editing = HostEditorItem(host: host, isNew: false) }.tint(SD.sub)
            }
        }
        .contextMenu {
            if host.connection == .ssh {
                Button("New Shell", systemImage: "terminal") { actions.connect(destination) }
                if keeps { Button("Running Shells…", systemImage: "list.bullet") { listing = PhoneListing(destination: destination) } }
                KeepShellsButton(keeps: keeps) { connect.setKeepsShells($0, destination) }
                if keeps {
                    AgentPagesButton(on: connect.agentsUsePages(destination)) { connect.setAgentsUsePages($0, destination) }
                }
            } else {
                Button(host.connection == .serial ? "Open Serial Console" : "Open Telnet Session",
                       systemImage: "terminal") { actions.openConsole(host) }
            }
            Divider()
            Button("Edit…", systemImage: "pencil") { editing = HostEditorItem(host: host, isNew: false) }
                .disabled(!connect.book.canEdit(host))
            if host.connection == .ssh {
                Button("Copy SSH Command", systemImage: "doc.on.doc") { Clipboard.copy(HostsView.sshCommand(destination)) }
            }
            // Who logs in there with their own key: a team's members (07-TEAMS.md §1), or on a host of no team's the
            // user's other devices (06-SYNC.md §1), let in by whoever logs in there.
            if connect.book.canEdit(host) && (connect.book.team(of: host) != nil || host.connection == .ssh) {
                Button("Who May Log In…", systemImage: "person.badge.key") { lettingIn = host }
            }
            Divider()
            Button("Remove", systemImage: "trash", role: .destructive) { removing = host }
                .disabled(!connect.book.canEdit(host))
        }
    }

    /// What a host is: its user, then its jump or its address when it has a name of its own (HostsView's subtitle).
    private func subtitle(_ host: SavedHost) -> String {
        if let console = connect.consoleSubtitle(host) { return console }
        var parts: [String] = []
        let user = host.user.trimmingCharacters(in: .whitespaces)
        if !user.isEmpty { parts.append(user) }
        let jump = connect.book.jump(for: host)
        if !jump.isEmpty {
            parts.append("via " + jump)
        } else if !host.label.trimmingCharacters(in: .whitespaces).isEmpty {
            var address = host.address
            if host.port != 0 && host.port != 22 { address += ":\(host.port)" }
            parts.append(address)
        }
        return parts.joined(separator: " · ")
    }

    private func newHost() {
        editing = HostEditorItem(host: SavedHost(), isNew: true)
    }
}

/// A group's page: its hosts, and Edit Group… — or, for a cloud's group, how its listing went, Refresh by pulling
/// down, and the cloud's sheet.
private struct PhoneGroupView<Row: View>: View {
    @Bindable var connect: ConnectModel
    let groupID: UUID
    let row: (SavedHost) -> Row
    let edit: (GroupEditorItem) -> Void
    let editCloud: (CloudInventory) -> Void
    /// What the team's items in the menu present (TeamPresentations): a menu's item presents nothing itself.
    @State private var teamPresenting: TeamPresentation?

    var body: some View {
        if let group = connect.book.group(groupID) {
            let hosts = connect.book.hosts(in: group.id)
            let cloud = connect.book.cloud(ofGroup: group.id)
            List {
                Section {
                    ForEach(hosts) { host in row(host) }
                } header: {
                    if let cloud { CloudStatusLine(clouds: connect.clouds, cloud: cloud).textCase(nil) }
                } footer: {
                    Text(hosts.isEmpty ? (cloud == nil ? "Choose this group in a host's editor to put the host here."
                                                       : "No \(cloud?.provider.machines ?? "machines") listed.")
                         : group.note(count: hosts.count))
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .background(SD.bg)
            .navigationTitle(group.name)
            .refreshable {
                if let cloud { await connect.clouds.list(cloud.id) }
            }
            .safeAreaInset(edge: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    if let line = teamLine(connect.book.teams[group.id]) {
                        Label(line, systemImage: "person.2.fill").font(.system(size: 13)).foregroundStyle(SD.sub)
                    }
                    if let warning = teamWarning(connect.book.teams[group.id]) {
                        Label(warning, systemImage: "link").font(.system(size: 13)).foregroundStyle(SD.amber)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 20).padding(.top, 6)
            }
            .toolbar {
                if let cloud {
                    Button("Edit") { editCloud(cloud) }
                } else {
                    Menu {
                        TeamActions(group: group, connect: connect, presenting: $teamPresenting)
                        if connect.book.canEdit(group: group.id) {
                            Button("Edit Group…", systemImage: "pencil") { edit(GroupEditorItem(group: group, isNew: false)) }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityIdentifier("group.menu")
                }
            }
            .modifier(TeamPresentations(group: group, connect: connect, presenting: $teamPresenting))
        } else {
            // The group was removed (here or on another device) while its page showed.
            Text("This group was removed.").foregroundStyle(SD.sub)
        }
    }
}

private extension HostGroup {
    /// "3 hosts", or "3 · via bastion" for a group reached through a jump host (as the iPad's group card says).
    func note(count: Int, team: GroupTeam? = nil) -> String {
        let hosts = count == 1 ? "1 host" : "\(count) hosts"
        let trimmed = jump.trimmingCharacters(in: .whitespaces)
        let shared = team.map { $0.share?.openLink == true ? " · link open" : " · shared" } ?? ""
        return (trimmed.isEmpty ? hosts : "\(count) · via \(trimmed)") + shared
    }
}

/// No host yet (ROUND3.md §12.1).
private struct PhoneNoHosts: View {
    let newHost: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            AppMark(size: 72)
            Text("Add your first host").font(.system(size: 22, weight: .bold))
            Text("\(AppName.shown) opens shells on your servers, NAS and routers over SSH. Where it may keep them, shells "
                 + "keep running when you leave and come back with their screen.")
                .font(.system(size: 15)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
            Button(action: newHost) { Label("New Host", systemImage: "plus") }
                .buttonStyle(SDButtonStyle(kind: .primary, height: 44))
            Text("Hosts you add on your other devices arrive here through iCloud.")
                .font(.system(size: 12.5)).foregroundStyle(SD.faint).multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
        .padding(.top, 48)
        .frame(maxWidth: .infinity)
    }
}

/// The pages the Hosts tab pushes.
private struct PhoneGroupPage: Hashable { let id: UUID }
private struct PhoneRunningPage: Hashable {}

private struct PhoneListing: Identifiable {
    let destination: SCDestination
    var id: String { ConnectModel.key(destination) }
}
