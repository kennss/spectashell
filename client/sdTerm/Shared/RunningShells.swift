//
//  @file        RunningShells.swift
//  @description The Hosts view's Running section (design round 3 §1.2, 04-APP.md §1): every shell kept in a keeper —
//               open in a pane here, with its last lines; or kept on a host with no pane here, by what runs in it —
//               with where it is, how long it has run, and its state.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-12-13
//
//  The last lines of a shell open here are its pane's (TerminalModel's screen); of a shell elsewhere, its keeper's,
//  which draws its output and writes them into its description (KEEPER.md §4, 2026-10-25) — none from an earlier
//  keeper, whose card stays short. A shell elsewhere is listed from its host (`spectashell-keeper list`, quietly: showing the
//  section must never start a login), on the hosts whose shells the user keeps, while anything that shows them or
//  their count is on screen (the Hosts view, the sidebar's Running row) and every `refreshEvery`; a host that cannot
//  be reached without the user is left out until a pane connects to it. Listing only while the Hosts view showed made
//  the sidebar's count depend on the screen: 1 beside a terminal, 3 on Hosts (2026-10-23).
//
//  On the Mac its own kept shells are listed too, from the keepers' folder (ListKept.here: no login, nothing to
//  ask), under "this Mac": a shell kept here and not open in a pane — another device's, through a host of the book
//  that is this Mac — was listed nowhere (2026-10-24). That host's listing finds the same keepers, so this Mac's come
//  first in the dedupe below, with its boot in the form its keeper program gives (BootID.swift).
//
//  One host may be kept under two names — the book's "GPU Box" at kennt@100.64.0.20 and ~/.ssh/config's "gpu" — each
//  listed on its own; a shell is the same shell whichever name found it, so a keeper is shown once, by its id and its
//  host's boot, under the book's name first (the Mac listed 13 shells for 7, each twice, 2026-10-24).
//
//  One machine saved twice — the GPU box by its LAN address and by its Tailscale one, both in a team's group — lists
//  each of its shells under both. A shell is shown under, named after and opened through the host it was opened from
//  (its keeper's origin, TerminalOpen.origin) when that host's listing has it; through another of the machine's hosts
//  when only that one reached it, still named after the host it was opened from. Before, each device named it after
//  whichever of its listings came first by address, and a teammate's iPad that did not reach the Tailscale address named
//  the Mac's "GPU Box TEST team" shell "GPU Box LAN" (2026-10-27).
//
//  Waiting (amber) is a pane's here (Attention.swift: a notification not seen, or its program blocked and not looked
//  at); a shell elsewhere waits while its program says it is blocked, as its keeper reads it (KEEPER.md §4, `status`,
//  2026-10-29). Until then a shell elsewhere was never amber: a Claude Code waiting in a pane of the iPad was green in
//  the Mac's Running, and so was its machine's line, which therefore never opened by itself (a review of 2026-10-29).
//  Whether the user looked at it is the pane's device's to know, so a shell elsewhere stays amber until it is answered.
//  Waiting comes before held by another device: what the program asks matters more than who holds it.
//
//  A shell that needs the user is red (a review of 2026-10-27): a pane here whose link to its keeper ended for good —
//  not taken over by another device — which waits for Reconnect, and which Running left out until then, so a shell in
//  trouble vanished; and a kept shell whose program a signal of a crash ended (`crashSignals`). An exit code says
//  nothing: bash exits with its last command's status, and the GPU box's ended keepers held 0 and 130 from ordinary
//  closes (2026-10-27). SIGHUP and SIGTERM are how a shell is closed; SIGKILL counts, since a keeper that kills its
//  program on Stop ends with it and is listed no more — a kept shell killed is the system's doing, the OOM killer's.
//  A pane reconnecting by itself is neither running nor in trouble: every pane passes through it as a Mac wakes.
//
//  A desk of several shells another device holds is read from their keepers (`desks`, Docs/design/05-WINDOWS.md §1) and
//  shown as a card above its machine's shells, which opens it whole; its shells have no cards of their own
//  (`outsideDesks`; Kennt, 2026-10-30). So is a desk of several shells of this device's windows (`desksHere`), which
//  its card's tap brings to the front.
//

import Foundation
import Hosts
import Layout
import Observation
import SDCoreBridge
import TerminalKit

/// One running shell, as the Running section shows it.
struct RunningShell: Identifiable {
    enum State: Equatable {
        case waiting
        /// Running, for so long (nil when not known).
        case running(since: Date?)
        /// Held by another device, named.
        case heldElsewhere(String)
        case atPrompt(since: Date?)
        case ended(code: Int32, signal: String)
        /// Open here, its link to its keeper lost and being made again by itself.
        case reconnecting
        /// Open here, reconnecting for over a minute (TerminalHandle.stillTrying): its host cannot be reached.
        case stillTrying
        /// Open here, its link to its keeper ended for good, why: its pane offers Reconnect.
        case lost(String)
    }

    /// The signals a program crashes or is killed by, not those a shell is closed with.
    static let crashSignals: Set<String> = ["SIGSEGV", "SIGBUS", "SIGILL", "SIGFPE", "SIGABRT", "SIGSYS", "SIGTRAP",
                                            "SIGKILL"]

    /// Whether it needs the user: its link ended for good, or a crash ended its program.
    var isTrouble: Bool {
        switch state {
        case .lost, .stillTrying: true
        case .ended(_, let signal): Self.crashSignals.contains(signal)
        default: false
        }
    }

    /// Whether its card offers Reconnect: a pane here whose link is lost, or whose host has not come back.
    var canBeReconnected: Bool {
        switch state {
        case .lost, .stillTrying: isOpenHere
        default: false
        }
    }

    let id: String
    /// What runs in it ("claude", "btop").
    let name: String
    /// Where: the host's name ("gpu-box", "this Mac") and the folder, its home written as ~.
    let host: String
    let folder: String
    let state: State
    /// Its screen's last lines: a pane's here, its keeper's description's elsewhere; empty when not known.
    let preview: [String]
    /// The pane holding it here, or the host and keeper to open it from.
    let handle: TerminalHandle?
    let destination: SCDestination?
    let kept: TKKeptTerminal?
    let hostBoot: String
    /// The host's tile.
    let look: TileLook
    /// Its program draws its whole screen (the alternate screen: Claude Code, an editor, top), so its last lines are a
    /// piece of that interface; the card shows the title it set instead (a review of 2026-10-25: Claude Code's card
    /// showed the borders of its input box).
    var fullScreen = false
    var screenTitle = ""

    /// Opened from its card to watch, without taking it from whoever holds it (Watch, 07-TEAMS.md §1).
    var joins = false
    /// The pane here another device took it over from, which says so (TerminalHandle.State.lost, taken over): its card
    /// takes it back, or watches it, in that pane, rather than in a new tab beside it (Kennt, 2026-10-30: the Mac's own
    /// desk, taken over by the iPad, read "Open as on MacBook Pro" on the Mac and opened a second desk).
    var takenFrom: TerminalHandle?
    /// The saved host it is named after, by its id: the one it was opened from, else the one its address is; empty when
    /// it is none of the book's (this Mac, an alias of ~/.ssh/config, an address typed).
    var hostID = ""

    /// Its number among shells that would read alike — on one host, running the same in the same folder — from the
    /// second on; 0 when none is alike (`numbered`).
    var number = 0
    /// Its host's name as its card says it: with its number when another reads alike ("this Mac · 2").
    var hostTitle: String { number > 1 ? "\(host) · \(number)" : host }

    var isOpenHere: Bool { handle != nil }
    /// Whether a pane here holds it, or held it until another device took it over (`takenFrom`).
    var isInPaneHere: Bool { handle != nil || takenFrom != nil }
    /// Whether it is known to run: not ended, and not waiting for its link.
    var isRunning: Bool {
        switch state {
        case .ended, .reconnecting, .stillTrying, .lost: false
        default: true
        }
    }
    /// Whether it can be watched from here: kept elsewhere and still running.
    var canBeWatched: Bool {
        if case .ended = state { return false }
        return !isOpenHere && kept != nil
    }

    /// The shell to open to watch it.
    func toWatch() -> RunningShell {
        var shell = self
        shell.joins = true
        return shell
    }
    /// Whether its screen's last lines are known: a pane's here, a keeper's elsewhere (a keeper from before
    /// 2026-10-25 says none).
    var showsScreen: Bool { isOpenHere || !preview.isEmpty }
}

@MainActor @Observable
final class RunningShells {
    /// The desks of several shells of this device's windows, as they lay them out (DeskSharing.arrangements; the app
    /// sets it): Running shows their shells in one card each, as it does another device's desk (Kennt, 2026-10-30: a
    /// desk opened here, taken apart and merged again showed its shells as three cards).
    @ObservationIgnored var desksHere: () -> [SharedArrangement] = { [] }

    /// Shells kept on hosts, by the host as the app connects to it ([user@]host[:port]), and this Mac's under
    /// `thisMac` with no destination, as last listed.
    private var listed: [String: (kept: [TKKeptTerminal], boot: String, home: String, destination: SCDestination?)] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var timer: Timer?
    /// Each listing as it comes, with the saved host it is of (nil: none of the book's), for Attention to see which
    /// waits have passed.
    @ObservationIgnored var onListed: ((_ kept: [TKKeptTerminal], _ hostRef: String?) -> Void)?
    /// The saved host this Mac is, for its own listing (PushModel.thisMacHost).
    @ObservationIgnored var thisMacHost: () -> SavedHost? = { nil }
    /// How many views on screen show the shells or their count.
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private let session: TerminalSession
    @ObservationIgnored private let connect: ConnectModel
    /// Which machine lines of Running the user opened or closed (RunningGroupChoices), this device's.
    let groupChoices = RunningGroupChoices()

    static let refreshEvery: TimeInterval = 30
    /// This Mac's key among the listings: no host's key is empty.
    nonisolated static let thisMac = ""
    nonisolated private static let shells: Set<String> = ["bash", "zsh", "fish", "sh", "dash", "ksh", "tcsh", "-bash", "-zsh"]

    /// What a card names a shell by: the program in front, else the title it set; a console (02-CONNECTIONS.md §6) by
    /// its title — its program is the keeper program itself, spectashell-keeper, and its title the port or the server
    /// ("cu.usbserial-110", "switch"), which the console sets as it starts.
    nonisolated static func shown(program: String, title: String) -> String {
        program.isEmpty || (program == "spectashell-keeper" && !title.isEmpty) ? title : program
    }

    /// Whether `program` is a shell (at its prompt), not something running in it.
    nonisolated static func isShell(_ program: String) -> Bool { shells.contains(program) }

    init(session: TerminalSession, connect: ConnectModel) {
        self.session = session
        self.connect = connect
    }

    /// A view showing the shells or their count appeared: list now, and every `refreshEvery` until every such view is
    /// `hidden` again.
    func shown() {
        viewers += 1
        refresh()
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.refreshEvery, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    /// A view that called `shown` went away.
    func hidden() {
        viewers = max(0, viewers - 1)
        guard viewers == 0 else { return }
        timer?.invalidate()
        timer = nil
    }

    /// Lists, quietly, every host whose shells the user keeps; a host no longer kept is forgotten.
    func refresh() {
        let kept = connect.book.keepShells.filter(\.value.keep)
        for key in listed.keys where key != Self.thisMac && kept[key] == nil { listed[key] = nil }
        #if os(macOS)
        if !asking.contains(Self.thisMac) {
            asking.insert(Self.thisMac)
            session.listKeptHere { [weak self] answer in
                guard let self else { return }
                asking.remove(Self.thisMac)
                if answer.error.isEmpty {
                    received(answer.kept, boot: answer.hostBoot, home: answer.hostHome, destination: nil, key: Self.thisMac)
                } else {
                    listed[Self.thisMac] = nil
                }
            }
        }
        #endif
        for (key, _) in kept {
            guard !asking.contains(key), var destination = ConnectModel.destination(key) else { continue }
            if let host = connect.savedHost(destination) { destination = connect.destination(host) }
            destination.keeper = true
            asking.insert(key)
            session.listKept(destination, quiet: true) { [weak self] answer in
                guard let self else { return }
                asking.remove(key)
                if answer.error.isEmpty {
                    received(answer.kept, boot: answer.hostBoot, home: answer.hostHome, destination: destination, key: key)
                }
            }
        }
    }

    /// A host's listing as it came (this Mac's under `thisMac`, with no destination): shown until the next, and passed
    /// on to `onListed` with the saved host it is of. The website's picture of the Hosts page gives its demo shells
    /// here too (ScreenSnapshots.websiteHostsAndTeam).
    func received(_ kept: [TKKeptTerminal], boot: String, home: String, destination: SCDestination?, key: String) {
        listed[key] = (kept, boot, home, destination)
        let hostRef = destination.map { connect.savedHost($0)?.id.uuidString } ?? thisMacHost()?.id.uuidString
        onListed?(kept, hostRef)
    }

    /// What the sidebar's Running dot says (Kennt, 2026-10-27): no shell runs (grey), some do (green), one waits for
    /// the user (amber, as a tab's mark and the bell say it), or one needs the user — its connection lost, or a crash
    /// (red, a review that day). Which device holds a shell is the cards' to say: a shell held elsewhere is how the app
    /// is used, not something to look at, and most run held by no one.
    enum Mark: Equatable {
        case none, running, waiting, trouble

        /// How much it asks of the user: trouble most.
        var urgency: Int {
            switch self {
            case .none: 0
            case .running: 1
            case .waiting: 2
            case .trouble: 3
            }
        }
    }

    var mark: Mark { Self.mark(of: shells) }

    /// The mark of `shells`: trouble before waiting before running.
    nonisolated static func mark(of shells: [RunningShell]) -> Mark {
        if shells.contains(where: \.isTrouble) { return .trouble }
        if shells.contains(where: { $0.state == .waiting }) { return .waiting }
        return shells.contains(where: \.isRunning) ? .running : .none
    }

    /// `shells` by the machine each runs on (Kennt, 2026-10-29: one line per server, opened to its shells): the book's
    /// host it is named after, else its place's name ("this Mac", an alias); those needing the user first — trouble,
    /// then waiting — then in the order their first shell is listed.
    nonisolated static func groups(_ shells: [RunningShell]) -> [RunningGroup] {
        var order: [String] = []
        var byKey: [String: [RunningShell]] = [:]
        for shell in shells {
            let key = shell.hostID.isEmpty ? "place:" + shell.host : "host:" + shell.hostID
            if byKey[key] == nil { order.append(key) }
            byKey[key, default: []].append(shell)
        }
        let groups = order.map { key in
            let members = byKey[key] ?? []
            return RunningGroup(id: key, host: members[0].host, look: members[0].look, shells: members)
        }
        return groups.enumerated().sorted { a, b in
            let (ra, rb) = (a.element.mark.urgency, b.element.mark.urgency)
            return ra != rb ? ra > rb : a.offset < b.offset
        }.map(\.element)
    }

    /// The desks of several shells Running shows (05-WINDOWS.md §1): this device's own of `here` (desksHere), of their
    /// shells in its panes — open, or taken over from them — first; then another device's, as their keepers keep them,
    /// of `shells` that can be opened here — kept elsewhere, in no pane here, not ended. Each of two shells or more.
    nonisolated static func desks(_ shells: [RunningShell], here: [SharedArrangement] = []) -> [ArrangedDesk] {
        let openHere = Set(shells.filter(\.isInPaneHere).map(\.id).filter { !$0.isEmpty })
        let own = here.compactMap { desk -> ArrangedDesk? in
            let members = desk.keepers.filter(openHere.contains)
            return members.count > 1 ? ArrangedDesk(arrangement: desk, members: members) : nil
        }
        let openable = shells.compactMap { shell -> (keeper: String, arrangement: String)? in
            guard let kept = shell.kept, !shell.isInPaneHere else { return nil }
            if case .ended = shell.state { return nil }
            return (shell.id, kept.arrangement)
        }
        return own + SharedDesks.desks(openable)
    }

    /// Running's desks now: this device's windows' and other devices'.
    var desks: [ArrangedDesk] { Self.desks(shells, here: desksHere()) }

    /// `shells` but those of `desks`, which their desks' cards show (RunningDeskCard).
    nonisolated static func outsideDesks(_ shells: [RunningShell], _ desks: [ArrangedDesk]) -> [RunningShell] {
        let inDesks = Set(desks.flatMap(\.members))
        return shells.filter { !inDesks.contains($0.id) }
    }

    /// The desks of `desks` Running shows under `group`'s line: those whose first shell is the group's.
    nonisolated static func desks(_ desks: [ArrangedDesk], of group: RunningGroup) -> [ArrangedDesk] {
        let ids = Set(group.shells.map(\.id))
        return desks.filter { $0.members.first.map(ids.contains) ?? false }
    }

    /// The shells by keeper id, the first listed of any alike (a desk names its shells so).
    var byKeeper: [String: RunningShell] {
        Dictionary(shells.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
    }

    /// How many of `shells` wait for the user while the dot is red, which hides them: shown beside the count in amber,
    /// so a shell waiting is not lost behind one in trouble (a review of 2026-10-27). 0 when the dot shows them itself.
    nonisolated static func waitingBehind(_ shells: [RunningShell]) -> Int {
        mark(of: shells) == .trouble ? shells.filter { $0.state == .waiting }.count : 0
    }

    /// The Running row's words for `shells`, for its tooltip and VoiceOver: "1 waiting for you, 2 running".
    nonisolated static func summary(of shells: [RunningShell]) -> String {
        let lost = shells.filter { if case .lost = $0.state { true } else { false } }.count
        let unreached = shells.filter { $0.state == .stillTrying }.count
        let crashed = shells.filter { $0.isTrouble }.count - lost - unreached
        let waiting = shells.filter { $0.state == .waiting }.count
        let running = shells.filter { $0.isRunning && $0.state != .waiting }.count
        // The ones that need the user first.
        let parts = [(lost, lost == 1 ? "connection lost" : "connections lost"), (unreached, "host not reached"),
                     (crashed, "crashed or killed"),
                     (waiting, "waiting for you"), (running, "running")]
            .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }
        return parts.isEmpty ? "No shell running" : parts.joined(separator: ", ")
    }

    /// The shells a host's card continues: those of the host — saved as `hostID`, at `destination` — that have not
    /// ended, open here first.
    func continuable(on destination: SCDestination, hostID: String = "") -> [RunningShell] {
        Self.continuable(shells, on: destination, hostID: hostID)
    }

    /// The shells a host's card counts, ended ones too.
    func shells(on destination: SCDestination, hostID: String = "") -> [RunningShell] {
        shells.filter { Self.isOn($0, destination, hostID: hostID) }
    }

    /// The shells of `shells` of the host saved as `hostID` at `destination` that have not ended.
    nonisolated static func continuable(_ shells: [RunningShell], on destination: SCDestination,
                                        hostID: String = "") -> [RunningShell] {
        shells.filter { shell in
            if case .ended = shell.state { return false }
            return isOn(shell, destination, hostID: hostID)
        }
    }

    /// Whether `shell` is the host's saved as `hostID` at `destination`: named after it, whichever address found it; or,
    /// named after no saved host, kept at that address.
    nonisolated static func isOn(_ shell: RunningShell, _ destination: SCDestination, hostID: String) -> Bool {
        if !shell.hostID.isEmpty { return shell.hostID == hostID }
        return shell.destination.map(ConnectModel.key) == ConnectModel.key(destination)
    }

    /// Why the last removal failed, for the view to say; nil when it did not.
    var removeFailure: String?

    /// The shells of `shells` Remove takes away: ended, kept elsewhere only for their end to be seen.
    nonisolated static func removable(_ shells: [RunningShell]) -> [RunningShell] {
        shells.filter(\.canBeRemoved)
    }

    /// Removes every ended shell at once (Remove Ended): ended shells pile up — a keeper whose program ended waits a
    /// day before it goes by itself (KEEPER.md) — and taking them one by one is a chore (a review of 2026-10-27).
    func removeEnded() {
        for shell in Self.removable(shells) { remove(shell) }
    }

    /// Removes an ended shell elsewhere: its keeper ends, and the shell leaves every device's Running.
    func remove(_ shell: RunningShell) {
        guard case .ended = shell.state, let kept = shell.kept else { return }
        var destination = shell.destination
        destination?.keeper = true
        session.removeKept(destination, keeperID: kept.keeperID) { [weak self] error in
            guard let self else { return }
            if error.isEmpty {
                for (key, entry) in listed {
                    listed[key] = (entry.kept.filter { $0.keeperID != kept.keeperID }, entry.boot, entry.home, entry.destination)
                }
            } else {
                removeFailure = error
            }
            refresh()
        }
    }

    /// The shells, open here first (waiting ones first among them), then the rest, oldest first.
    var shells: [RunningShell] {
        var out: [RunningShell] = []
        var here: Set<String> = []
        var taken: [String: TerminalHandle] = [:]
        for handle in session.terminals.values {
            if Self.wasTakenOver(handle) { taken[handle.keeperID] = handle }
            guard let state = Self.state(of: handle, started: startedOf(handle)) else { continue }
            here.insert(handle.keeperID)
            out.append(openHere(handle, state))
        }
        let now = Date.now
        let listings = listed.map { key, entry in
            let host = entry.destination.flatMap { connect.savedHost($0) }
            return Listing(key: key, here: entry.destination == nil, saved: host != nil, hostID: host?.id.uuidString ?? "",
                           boot: entry.boot, kept: entry.kept)
        }
        for (key, kept) in Self.distinct(listings, here: here) {
            guard let entry = listed[key] else { continue }
            var shell = elsewhere(kept, destination: entry.destination, boot: entry.boot, home: entry.home, now: now)
            shell.takenFrom = taken[kept.keeperID]
            out.append(shell)
        }
        return Self.numbered(out.sorted { a, b in
            if a.isOpenHere != b.isOpenHere { return a.isOpenHere }
            if (a.state == .waiting) != (b.state == .waiting) { return a.state == .waiting }
            return a.id < b.id
        })
    }

    /// `shells`, those that would read alike — one host, the same program, the same folder — numbered from the second
    /// on, by their ids, so a number stays with its shell: two cards both read "this Mac ~" (a review of 2026-10-27).
    nonisolated static func numbered(_ shells: [RunningShell]) -> [RunningShell] {
        var out = shells
        let alike = Dictionary(grouping: out.indices) { [out] index in
            "\(out[index].host)\n\(out[index].program ?? "")\n\(out[index].folder)"
        }
        for (_, same) in alike where same.count > 1 {
            for (order, index) in same.sorted(by: { out[$0].id < out[$1].id }).enumerated() {
                out[index].number = order + 1
            }
        }
        return out
    }

    /// A host's listing, or this Mac's (`here`): its key, whether it is a host of the book and which (its id), its boot,
    /// and its shells.
    struct Listing {
        let key: String
        var here = false
        let saved: Bool
        var hostID = ""
        let boot: String
        let kept: [TKKeptTerminal]
    }

    /// The shells of `listings` not open `here`, each once: a keeper, by its id and its host's boot, under the listing
    /// that has it first — this Mac's, then the host it was opened from (its origin), then the book's hosts, then by
    /// key — in the order the listings give them.
    nonisolated static func distinct(_ listings: [Listing], here: Set<String>) -> [(key: String, kept: TKKeptTerminal)] {
        let ordered = listings.sorted { a, b in
            if a.here != b.here { return a.here }
            return a.saved != b.saved ? a.saved : a.key < b.key
        }
        /// The listing a keeper is shown under: the first of `ordered` that has it, unless one later is the host it was
        /// opened from and the first is not this Mac's.
        var chosen: [String: Int] = [:]
        for (index, listing) in ordered.enumerated() {
            for kept in listing.kept where !here.contains(kept.keeperID) {
                let id = kept.keeperID + "@" + listing.boot
                guard let first = chosen[id] else {
                    chosen[id] = index
                    continue
                }
                let current = ordered[first]
                if !current.here && !kept.origin.isEmpty && current.hostID != kept.origin && listing.hostID == kept.origin {
                    chosen[id] = index
                }
            }
        }
        var seen: Set<String> = []
        var out: [(String, TKKeptTerminal)] = []
        for listing in ordered {
            for kept in listing.kept where !here.contains(kept.keeperID) {
                let id = kept.keeperID + "@" + listing.boot
                guard seen.insert(id).inserted, let index = chosen[id] else { continue }
                let owner = ordered[index]
                out.append((owner.key, owner.kept.first { $0.keeperID == kept.keeperID } ?? kept))
            }
        }
        return out
    }

    /// The state Running shows a pane's shell in; nil for one it leaves out: not kept, its keeper ended, ended here,
    /// or taken over by another device (which lists it as its own). A link lost for good stays, in red, until Reconnect:
    /// it was left out, and a shell in trouble vanished (a review of 2026-10-27). `started`: when its keeper says it
    /// started.
    static func state(of handle: TerminalHandle, started: Date?) -> RunningShell.State? {
        guard !handle.keeperID.isEmpty, handle.gone == nil else { return nil }
        let program = Self.shown(program: handle.info.program, title: handle.title)
        switch handle.state {
        case .lost(takenOver: false, let reason): return .lost(reason)
        case .reconnecting: return handle.stillTrying ? .stillTrying : .reconnecting
        case .running, .opening:
            return handle.attention.waiting ? .waiting
                : shells.contains(program) ? .atPrompt(since: started) : .running(since: started)
        default: return nil
        }
    }

    /// Whether `handle`'s pane lost its shell to another device, which took it over: Running lists the shell as its
    /// host does, with this pane to take it back in (RunningShell.takenFrom).
    static func wasTakenOver(_ handle: TerminalHandle) -> Bool {
        guard !handle.keeperID.isEmpty, handle.gone == nil, case .lost(takenOver: true, _) = handle.state else {
            return false
        }
        return true
    }

    /// The state Running shows a shell kept elsewhere in, as its host listed it: ended; waiting while its program says
    /// it is blocked; held by another device; at its prompt; or running, since it started.
    static func state(of kept: TKKeptTerminal) -> RunningShell.State {
        let started = kept.started > 0 ? Date(timeIntervalSince1970: TimeInterval(kept.started)) : nil
        if kept.exited { return .ended(code: kept.exitCode, signal: kept.exitSignal) }
        if kept.status == "blocked" { return .waiting }
        if kept.attached && !kept.heldBy.isEmpty && !TerminalSession.holdsHere(kept) {
            return .heldElsewhere(TerminalSession.holder(of: kept))
        }
        return shells.contains(shown(program: kept.program, title: kept.title)) ? .atPrompt(since: started)
            : .running(since: started)
    }

    private func openHere(_ handle: TerminalHandle, _ state: RunningShell.State) -> RunningShell {
        let program = Self.shown(program: handle.info.program, title: handle.title)
        let (name, look) = place(handle.destination, seen: handle.seen, origin: handle.origin)
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        return RunningShell(id: handle.keeperID, name: program.isEmpty ? "shell" : program, host: name,
                            folder: handle.tilde(folder), state: state, preview: Self.lastLines(handle.model),
                            handle: handle, destination: handle.destination, kept: nil, hostBoot: handle.hostBoot,
                            look: look, fullScreen: handle.model.alternateScreen, screenTitle: handle.title,
                            hostID: hostID(handle.destination, origin: handle.origin))
    }

    private func elsewhere(_ kept: TKKeptTerminal, destination: SCDestination?, boot: String, home: String,
                           now: Date) -> RunningShell {
        let program = Self.shown(program: kept.program, title: kept.title)
        let state = Self.state(of: kept)
        let (name, look) = place(destination, origin: kept.origin)
        return RunningShell(id: kept.keeperID, name: program.isEmpty ? "shell" : program, host: name,
                            folder: TerminalHandle.tilde(kept.workingDirectory, home: home), state: state, preview: kept.preview, handle: nil,
                            destination: destination, kept: kept, hostBoot: boot, look: look, fullScreen: kept.fullScreen,
                            screenTitle: kept.screenTitle, hostID: hostID(destination, origin: kept.origin))
    }

    /// The id of the saved host a shell on `destination` opened from `origin` is named after; empty: none.
    private func hostID(_ destination: SCDestination?, origin: String) -> String {
        connect.savedHost(destination, origin: origin)?.id.uuidString ?? ""
    }

    /// The host's name and tile: the name of the saved host it was opened from, else of the one its address is, else
    /// the name or address it was reached by (an alias of ~/.ssh/config, an IP address; not user@), with the kind it was
    /// seen to be; this Mac for a local shell.
    private func place(_ destination: SCDestination?, seen: SeenSystem? = nil, origin: String = "") -> (String, TileLook) {
        let look = connect.look(of: destination, seen: seen, origin: origin)
        if let host = connect.savedHost(destination, origin: origin) { return (host.title, look) }
        guard let destination else { return ("this Mac", look) }
        return (destination.host, look)
    }

    /// When a pane's shell started, from its host's listing.
    private func startedOf(_ handle: TerminalHandle) -> Date? {
        for entry in listed.values {
            if let kept = entry.kept.first(where: { $0.keeperID == handle.keeperID }), kept.started > 0 {
                return Date(timeIntervalSince1970: TimeInterval(kept.started))
            }
        }
        return nil
    }

    /// The last non-blank lines of a terminal's screen, at most four.
    static func lastLines(_ model: TerminalModel, count: Int = 4) -> [String] {
        let lines = model.screen.map { $0.runs.map(\.text).joined() }
        var out: [String] = []
        for line in lines.reversed() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty && out.isEmpty { continue }
            out.insert(line.replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression), at: 0)
            if out.count == count { break }
        }
        return out
    }
}

/// The shells of one machine, as Running lists them under one line (RunningShells.groups).
struct RunningGroup: Identifiable, Equatable {
    /// "host:<saved host id>", or "place:<name>" for one the book has no host for (this Mac, an alias).
    let id: String
    let host: String
    let look: TileLook
    let shells: [RunningShell]

    static func == (a: RunningGroup, b: RunningGroup) -> Bool { a.id == b.id && a.shells.map(\.id) == b.shells.map(\.id) }

    var mark: RunningShells.Mark { RunningShells.mark(of: shells) }

    /// Its line's words: "5 shells · 1 waiting · 1 connection lost".
    var summary: String {
        let count = shells.count == 1 ? "1 shell" : "\(shells.count) shells"
        let waiting = shells.filter { $0.state == .waiting }.count
        let trouble = shells.filter(\.isTrouble).count
        return ([count] + (waiting > 0 ? ["\(waiting) waiting"] : []) + (trouble > 0 ? ["\(trouble) need you"] : []))
            .joined(separator: " · ")
    }

    /// Open by itself: when one of its shells waits for the user or needs them.
    var opensByItself: Bool { mark.urgency >= RunningShells.Mark.waiting.urgency }
}

/// Which of Running's machine lines the user opened or closed, kept on this device (UserDefaults): a choice holds until
/// the line asks more of the user than when it was made — closed with a shell running, it opens when one waits.
@MainActor @Observable
final class RunningGroupChoices {
    private struct Choice: Codable {
        let open: Bool
        /// The line's urgency when chosen (Mark.urgency).
        let urgency: Int
    }

    private var choices: [String: Choice]
    @ObservationIgnored private let defaults: UserDefaults
    private static let key = "runningGroupChoices"

    init(defaults: UserDefaults = AppDefaults.store) {
        self.defaults = defaults
        choices = (defaults.data(forKey: Self.key)).flatMap { try? JSONDecoder().decode([String: Choice].self, from: $0) }
            ?? [:]
    }

    /// Whether `group`'s shells show: the user's choice, unless it asks more now; else open when it needs the user.
    func isOpen(_ group: RunningGroup) -> Bool {
        if let choice = choices[group.id], group.mark.urgency <= choice.urgency { return choice.open }
        return group.opensByItself
    }

    func toggle(_ group: RunningGroup) {
        choices[group.id] = Choice(open: !isOpen(group), urgency: group.mark.urgency)
        if let data = try? JSONEncoder().encode(choices) { defaults.set(data, forKey: Self.key) }
    }
}
