//
//  @file        AppSidebar.swift
//  @description The window's sidebar (design README §1, ROUND3.md §1.3): Connections and Library rows with their
//               counts, and at its foot Help (HelpView) over this device with its iCloud state, which opens Settings.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-01
//
//  A row is shown only once its screen exists (04-APP.md §1): Hosts, Running, SFTP (the file manager, M7), Port
//  Forwarding, Snippets, Keys, Known Hosts and History. The trial card waits for the purchase (§8.3) and is never on
//  the Mac. While SFTP shows a host, the host's places follow, after Library so that the rows above never move
//  (FilesPlaces.swift, 03-FILES.md §2). Rows take the size chosen on the Mac (SidebarMetrics); the colour is the
//  design's `side` on every device, its edge a line of the cards' border colour, as a terminal's colour scheme may be
//  near the sidebar's. Running is a section of Hosts, so its row is set in under Hosts' title, as a part of
//  it (Kennt, 2026-10-25: level with the others it read as a page of its own).
//
//  The Running row's dot says what the shells do (Kennt, 2026-10-27): grey with none running, green with some, amber
//  while one waits for the user — the colours the tabs' marks and the bell use — and red with a mark of its own while
//  one needs the user: its connection ended for good, or a crash ended it (a review that day). It was green always,
//  with nothing running too. Its tooltip and VoiceOver say it in words (RunningShells.summary): a review read the green
//  dots as "the host can be reached". Which device holds a shell is the Running cards' to say.
//

import SwiftUI
import Sync

/// What the sidebar opens.
enum SidebarDestination: Hashable {
    case hosts, running, files, forwarding, snippets, keys, knownHosts, history, help

    /// The page showing it: Running is a section of Hosts.
    var page: SidebarDestination { self == .running ? .hosts : self }

    var title: String {
        switch self {
        case .hosts: "Hosts"
        case .running: "Running"
        case .files: "SFTP"
        case .forwarding: "Port Forwarding"
        case .snippets: "Snippets"
        case .keys: "Keys"
        case .knownHosts: "Known Hosts"
        case .history: "History"
        case .help: "Help"
        }
    }

    var symbol: String {
        switch self {
        case .hosts: "server.rack"
        case .running: "circle.fill"
        case .files: "arrow.up.arrow.down"
        case .forwarding: "arrow.left.arrow.right"
        case .snippets: "curlybraces"
        case .keys: "key"
        case .knownHosts: "checkmark.shield"
        case .history: "clock.arrow.circlepath"
        case .help: "questionmark.circle"
        }
    }
}

struct AppSidebar: View {
    let hostCount: Int
    /// The Running row's count; the sidebar keeps it listed while it shows.
    let running: RunningShells
    let snippetCount: Int
    let knownHostCount: Int
    /// The forwards running now.
    let forwardCount: Int
    var selection: SidebarDestination?
    let sync: AppSync?
    let open: (SidebarDestination) -> Void
    let openSettings: () -> Void
    /// Collapses the sidebar: the header's toggle (README §1) — on the Mac, at the right of the title bar's row, beside
    /// the traffic lights; nil: none (the iPhone's layout).
    var collapse: (() -> Void)?
    /// The window's file manager and the host book, whose places show while SFTP shows a host; a place chosen.
    var files: FilesModel?
    var connect: ConnectModel?
    var openPlace: ((String) -> Void)?
    private var metrics: SidebarMetrics { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            #if os(iOS)
            HStack(spacing: 8) {
                Text(AppName.shown).font(.system(size: 20, weight: .bold)).tracking(-0.2)
                Spacer(minLength: 0)
                Button(action: openSettings) {
                    Image(systemName: "gearshape").font(.system(size: 17)).foregroundStyle(SD.tint)
                        .frame(width: 32, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("sidebar.settings")
                if let collapse {
                    Button(action: collapse) {
                        Image(systemName: "sidebar.left").font(.system(size: 17)).foregroundStyle(SD.tint)
                            .frame(width: 32, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide Sidebar")
                    .accessibilityIdentifier("sidebar.collapse")
                }
            }
            .padding(.horizontal, 12).frame(height: 52)
            #else
            if let collapse {
                HStack {
                    Spacer(minLength: 0)
                    Button(action: collapse) {
                        Image(systemName: "sidebar.left").font(.system(size: 15)).foregroundStyle(SD.tint)
                            .frame(width: 30, height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Hide Sidebar")
                    .accessibilityIdentifier("sidebar.collapse")
                    .help("Hide Sidebar")
                }
                .padding(.horizontal, 10)
                .frame(height: TabStripMetrics.mac.height)
            }
            #endif
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    heading("Connections")
                    row(.hosts, symbol: "server.rack", title: "Hosts", count: hostCount)
                    row(.running, symbol: Self.symbol(of: running.mark), title: "Running", count: running.shells.count,
                        dot: Self.colour(of: running.mark), indented: true,
                        waiting: RunningShells.waitingBehind(running.shells))
                        .accessibilityValue(RunningShells.summary(of: running.shells))
                        .help("Running: " + RunningShells.summary(of: running.shells))
                    row(.files, symbol: "arrow.up.arrow.down", title: "SFTP", count: 0)
                    // The places of the pane in use, under SFTP as a part of it, as Running is of Hosts: at the foot
                    // of the list under the host's name alone, they read as the app's own (Kennt, 2026-10-30, a review).
                    if selection == .files, let files, files.destination != nil, let connect, let openPlace {
                        FilesPlacesSection(model: files, connect: connect, open: openPlace, rowText: metrics.text,
                                           rowHeight: metrics.rowHeight)
                            .padding(.leading, 18)
                            .padding(.bottom, 6)
                    }
                    row(.forwarding, symbol: "arrow.left.arrow.right", title: "Port Forwarding", count: forwardCount)
                    heading("Library")
                    row(.snippets, symbol: "curlybraces", title: "Snippets", count: snippetCount)
                    row(.keys, symbol: "key", title: "Keys", count: 0)
                    row(.knownHosts, symbol: "checkmark.shield", title: "Known Hosts", count: knownHostCount)
                    row(.history, symbol: "clock.arrow.circlepath", title: "History", count: 0)
                }
                .padding(.horizontal, 10)
            }
            Spacer(minLength: 0)
            // Help, at the foot over this device (Kennt, 2026-10-27).
            row(.help, symbol: SidebarDestination.help.symbol, title: SidebarDestination.help.title, count: 0)
                .padding(.horizontal, 10)
            deviceRow
        }
        .padding(.bottom, 12)
        .onAppear { running.shown() }
        .onDisappear { running.hidden() }
        // The design's sidebar colour on the Mac too, under the title bar, not the system's sidebar material, which took
        // the desktop picture's colour and made the Mac's sidebar another colour than the iPad's (Kennt, 2026-10-25).
        .background(SD.side.ignoresSafeArea())
        // Its edge is drawn: beside a terminal whose colour scheme is near the sidebar's colour, the two read as one
        // (Kennt, 2026-10-25).
        .overlay(alignment: .trailing) {
            Rectangle().fill(SD.cardBd).frame(width: 1).ignoresSafeArea()
        }
    }

    private func heading(_ title: String) -> some View {
        Text(title).font(.system(size: metrics.heading, weight: .semibold)).foregroundStyle(SD.faint)
            .padding(.top, 12).padding(.bottom, 5).padding(.horizontal, 8)
    }

    /// The Running dot's colour: grey with no shell running, green with some, amber while one waits for the user, red
    /// while one needs the user (its connection lost, or a crash).
    static func colour(of mark: RunningShells.Mark) -> Color {
        switch mark {
        case .none: SD.faint
        case .running: SD.alive
        case .waiting: SD.amber
        case .trouble: SD.red
        }
    }

    /// The dot's shape: trouble's has a mark of its own, not its colour alone.
    static func symbol(of mark: RunningShells.Mark) -> String {
        mark == .trouble ? "exclamationmark.circle.fill" : "circle.fill"
    }

    /// A row; `dot`, a small dot of that colour in place of the symbol's own; `indented`, a part of the row above, set in
    /// by that row's symbol and its gap, so its own symbol stands under the title above; `waiting`, how many shells wait
    /// behind a red dot, said in amber before the count.
    private func row(_ destination: SidebarDestination, symbol: String, title: String, count: Int,
                     dot: Color? = nil, indented: Bool = false, waiting: Int = 0) -> some View {
        let selected = selection == destination
        return Button { open(destination) } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: dot == nil ? metrics.text - 1 : symbol == "circle.fill" ? 8 : 11))
                    .foregroundStyle(dot ?? (selected ? SD.tint : SD.sub))
                    .frame(width: 18)
                Text(title).font(.system(size: metrics.text)).foregroundStyle(SD.text).lineLimit(1)
                Spacer(minLength: 0)
                // Shells waiting behind a red dot, in amber, before the count of all.
                if waiting > 0 {
                    Text("\(waiting)").font(.system(size: metrics.count, weight: .semibold)).foregroundStyle(SD.amber)
                }
                if count > 0 { Text("\(count)").font(.system(size: metrics.count)).foregroundStyle(SD.faint) }
            }
            .padding(.horizontal, 8)
            .frame(height: metrics.rowHeight)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(selected ? SD.sel : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.leading, indented ? 18 + 10 : 0)
        .accessibilityIdentifier("sidebar.\(destination)")
    }

    private var deviceRow: some View {
        Button(action: openSettings) {
            HStack(spacing: 10) {
                Circle().fill(SD.tintSoft).frame(width: 28, height: 28)
                    .overlay(Text(Self.initials).font(.system(size: 11, weight: .semibold)).foregroundStyle(SD.tint))
                VStack(alignment: .leading, spacing: 1) {
                    Text(TerminalSession.deviceName).font(.system(size: 13)).lineLimit(1)
                    // iCloud as its symbol, not its name: the words left the time cut ("synced 2 mi…", a review of
                    // 2026-10-25).
                    HStack(spacing: 4) {
                        Image(systemName: syncLine.symbol).font(.system(size: 10))
                        Text(syncLine.text).font(.system(size: 11)).lineLimit(1)
                    }
                    .foregroundStyle(syncLine.colour)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("iCloud, " + syncLine.text)
                    // Until iCloud is read in this run, no key goes on any host by itself (07-TEAMS.md §1).
                    if sync?.keysWaitForICloud == true {
                        HStack(spacing: 4) {
                            Image(systemName: "key").font(.system(size: 10))
                            Text("Keys wait for iCloud").font(.system(size: 11)).lineLimit(1)
                        }
                        .foregroundStyle(SD.amber)
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("sidebar.keysWait")
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.top, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("sidebar.device")
    }

    /// The device row's second line (ROUND3.md §1.3): iCloud's symbol and its state, the time short ("2 min. ago").
    private var syncLine: (symbol: String, text: String, colour: Color) {
        guard let sync, let cloud = sync.cloud, sync.isEnabled else { return ("icloud.slash", "Sync is off", SD.faint) }
        switch cloud.phase {
        case .noAccount: return ("icloud.slash", "Not signed in", SD.amber)
        case .off: return ("icloud.slash", "Sync is off", SD.faint)
        case .problem(let sentence): return ("exclamationmark.icloud", sentence, SD.red)
        case .working: return ("arrow.triangle.2.circlepath.icloud", "Syncing…", SD.faint)
        case .upToDate:
            guard let last = cloud.lastSynced else { return ("checkmark.icloud", "Up to date", SD.faint) }
            return ("checkmark.icloud", "Synced " + last.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)),
                    SD.faint)
        }
    }

    private static var initials: String {
        let words = TerminalSession.deviceName.split(separator: " ").prefix(2)
        return words.compactMap(\.first).map { String($0).uppercased() }.joined()
    }

}
