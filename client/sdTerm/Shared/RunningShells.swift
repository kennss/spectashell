//
//  @file        RunningShells.swift
//  @description The Hosts view's Running section (design round 3 §1.2, DESIGN.md §6): every shell kept in a keeper —
//               open in a pane here, with its last lines; or kept on a host with no pane here, by what runs in it —
//               with where it is, how long it has run, and its state.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  A keeper holds bytes, not a screen (DESIGN.md §5.1), so the last lines come only from a pane open here
//  (TerminalModel's screen). A shell elsewhere is listed from its host (`sdterm-keeper list`, quietly: showing the
//  section must never start a login), on the hosts whose shells the user keeps, while anything that shows them or
//  their count is on screen (the Hosts view, the sidebar's Running row) and every `refreshEvery`; a host that cannot
//  be reached without the user is left out until a pane connects to it. Listing only while the Hosts view showed made
//  the sidebar's count depend on the screen: 1 beside a terminal, 3 on Hosts (2026-10-23).
//
//  Waiting (amber) is known only for a pane here (Attention.swift); a shell elsewhere is never amber.
//

import Foundation
import Hosts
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
    }

    let id: String
    /// What runs in it ("claude", "btop").
    let name: String
    /// Where: the host's name ("gpu-box", "this Mac") and the folder, its home written as ~.
    let host: String
    let folder: String
    let state: State
    /// Its last lines, for a shell open here; empty elsewhere.
    let preview: [String]
    /// The pane holding it here, or the host and keeper to open it from.
    let handle: TerminalHandle?
    let destination: SCDestination?
    let kept: TKKeptTerminal?
    let hostBoot: String
    /// The host's tile.
    let kind: HostKind
    let colour: TileColour

    var isOpenHere: Bool { handle != nil }
}

@MainActor @Observable
final class RunningShells {
    /// Shells kept on hosts, by the host as the app connects to it ([user@]host[:port]), as last listed.
    private var listed: [String: (kept: [TKKeptTerminal], boot: String, home: String, destination: SCDestination)] = [:]
    @ObservationIgnored private var asking: Set<String> = []
    @ObservationIgnored private var timer: Timer?
    /// How many views on screen show the shells or their count.
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private let session: TerminalSession
    @ObservationIgnored private let connect: ConnectModel

    static let refreshEvery: TimeInterval = 30
    private static let shells: Set<String> = ["bash", "zsh", "fish", "sh", "dash", "ksh", "tcsh", "-bash", "-zsh"]

    /// Whether `program` is a shell (at its prompt), not something running in it.
    static func isShell(_ program: String) -> Bool { shells.contains(program) }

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
        for key in listed.keys where kept[key] == nil { listed[key] = nil }
        for (key, _) in kept {
            guard !asking.contains(key), var destination = ConnectModel.destination(key) else { continue }
            if let host = connect.savedHost(destination) { destination = connect.destination(host) }
            destination.keeper = true
            asking.insert(key)
            session.listKept(destination, quiet: true) { [weak self] answer in
                guard let self else { return }
                asking.remove(key)
                if answer.error.isEmpty {
                    listed[key] = (answer.kept, answer.hostBoot, answer.hostHome, destination)
                }
            }
        }
    }

    /// The shells, open here first (waiting ones first among them), then the rest, oldest first.
    var shells: [RunningShell] {
        var out: [RunningShell] = []
        var here: Set<String> = []
        for handle in session.terminals.values where !handle.keeperID.isEmpty && handle.gone == nil {
            switch handle.state {
            case .running, .reconnecting, .opening: break
            default: continue
            }
            here.insert(handle.keeperID)
            out.append(openHere(handle))
        }
        let now = Date.now
        for (_, entry) in listed.sorted(by: { $0.key < $1.key }) {
            for kept in entry.kept where !here.contains(kept.keeperID) {
                out.append(elsewhere(kept, destination: entry.destination, boot: entry.boot, home: entry.home, now: now))
            }
        }
        return out.sorted { a, b in
            if a.isOpenHere != b.isOpenHere { return a.isOpenHere }
            if (a.state == .waiting) != (b.state == .waiting) { return a.state == .waiting }
            return a.id < b.id
        }
    }

    private func openHere(_ handle: TerminalHandle) -> RunningShell {
        let started = startedOf(handle)
        let program = handle.info.program.isEmpty ? handle.title : handle.info.program
        let state: RunningShell.State = handle.attention.waiting ? .waiting
            : Self.shells.contains(program) ? .atPrompt(since: started) : .running(since: started)
        let (name, kind, colour) = place(handle.destination)
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        return RunningShell(id: handle.keeperID, name: program.isEmpty ? "shell" : program, host: name,
                            folder: handle.tilde(folder), state: state, preview: Self.lastLines(handle.model),
                            handle: handle, destination: handle.destination, kept: nil, hostBoot: handle.hostBoot,
                            kind: kind, colour: colour)
    }

    private func elsewhere(_ kept: TKKeptTerminal, destination: SCDestination, boot: String, home: String,
                           now: Date) -> RunningShell {
        let started = kept.started > 0 ? Date(timeIntervalSince1970: TimeInterval(kept.started)) : nil
        let program = kept.program.isEmpty ? kept.title : kept.program
        let state: RunningShell.State
        if kept.exited {
            state = .ended(code: kept.exitCode, signal: kept.exitSignal)
        } else if kept.attached && !kept.heldBy.isEmpty && kept.heldBy != TerminalSession.deviceName {
            state = .heldElsewhere(kept.heldBy)
        } else if Self.shells.contains(program) {
            state = .atPrompt(since: started)
        } else {
            state = .running(since: started)
        }
        let (name, kind, colour) = place(destination)
        return RunningShell(id: kept.keeperID, name: program.isEmpty ? "shell" : program, host: name,
                            folder: TerminalHandle.tilde(kept.workingDirectory, home: home), state: state, preview: [], handle: nil,
                            destination: destination, kept: kept, hostBoot: boot, kind: kind, colour: colour)
    }

    /// The host's name and tile: a saved host's, else as the user named it; this Mac for a local shell.
    private func place(_ destination: SCDestination?) -> (String, HostKind, TileColour) {
        guard let destination else { return ("this Mac", .macOS, .gray) }
        if let host = connect.savedHost(destination) { return (host.title, host.shownKind, host.shownColour) }
        return (ConnectModel.key(destination), .other, HostKind.other.colour)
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
