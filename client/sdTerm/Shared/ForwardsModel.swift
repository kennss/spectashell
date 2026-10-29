//
//  @file        ForwardsModel.swift
//  @description Port Forwarding in the app (Docs/design/02-CONNECTIONS.md §5, design ROUND3.md §5): the ports of hosts
//               open on this device now — each with its host and port there, the port here, what listens there, how
//               long it has run and what went wrong — started from the Info panel, the status line, a saved forward, or
//               the host's first connection; stopped; and, on the iPad and iPhone, closed while the app is away and
//               opened again when it comes back.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The work is the core's (forwards.go): it listens on 127.0.0.1 here and carries each connection over the host's
//  SSH connection. A forward is one per host and remote port: asking again for one that runs gives the one there.
//  The saved forwards are the host book's (synced with their hosts); one that starts with the connection is opened
//  when a terminal on its host opens (`hostOpened`).
//
//  A page beside a shell (Docs/design/05-WINDOWS.md §2) holds the forward of its port (`hold`): it takes the one
//  running, or starts one, which then stops when the last page holding it lets go (`release`); a forward started
//  otherwise runs on.
//
//  iOS suspends an app away from the screen, and its listening sockets with it (ROUND3.md §5's banner): the forwards
//  are stopped when the app goes to the background (`suspend`) and started again, at the ports they had, when it
//  comes back (`resume`).
//

import Foundation
import Hosts
import Observation
import SDCoreBridge

/// A forward running, starting or failed here.
struct RunningForward: Identifiable {
    enum State: Equatable { case starting, running, failed }

    let id: UInt64
    let destination: SCDestination
    /// The host as the user names it ("gpu-box").
    let host: String
    let remotePort: Int
    /// What listens there ("python3"; a saved forward's label); empty: not known.
    let process: String
    /// The port asked for here (0: the remote number or the next free one), and the one opened.
    let wanted: Int
    var localPort: Int
    var state: State
    var error: String
    var started: Date
    /// The saved forward it is, when it is one.
    let savedID: UUID?
    /// The pages holding it (WebPage ids), and whether a page started it, so it stops when the last of them closes.
    var pages: Set<UInt64> = []
    var startedForPages = false

    /// The remote port was in use here, so another was opened.
    var movedHere: Bool { state == .running && wanted == 0 && localPort != remotePort }
}

@MainActor @Observable
final class ForwardsModel {
    private(set) var forwards: [RunningForward] = [] {
        didSet { onChange?() }
    }
    /// Told at every change of the forwards, as it happens: the pages holding them follow (WebPages).
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let session: TerminalSession
    @ObservationIgnored private let connect: ConnectModel
    @ObservationIgnored private var nextID: UInt64 = 1
    /// The forwards stopped while the app was away, to start again (iOS).
    @ObservationIgnored private var suspended: [RunningForward] = []

    init(session: TerminalSession, connect: ConnectModel) {
        self.session = session
        self.connect = connect
        session.onForward = { [weak self] message in self?.update(message) }
    }

    /// The forwards running now.
    var runningCount: Int { forwards.filter { $0.state == .running }.count }

    /// Opens `remotePort` of `destination`'s host here (`localPort` 0: the same number, or the next free one); the one
    /// running already when there is one. `process` names what listens there.
    @discardableResult
    func start(_ destination: SCDestination, remotePort: Int, localPort: Int = 0, process: String = "",
               saved: UUID? = nil) -> RunningForward {
        let key = ConnectModel.key(destination)
        if let running = forwards.first(where: { ConnectModel.key($0.destination) == key && $0.remotePort == remotePort
                                                    && $0.state != .failed }) {
            return running
        }
        // A failed one gives its place, and its pages, to the new one.
        let pages = forwards.filter { ConnectModel.key($0.destination) == key && $0.remotePort == remotePort }
            .reduce(into: Set<UInt64>()) { $0.formUnion($1.pages) }
        forwards.removeAll { ConnectModel.key($0.destination) == key && $0.remotePort == remotePort }
        var forward = RunningForward(id: nextID, destination: destination, host: name(of: destination),
                                     remotePort: remotePort, process: process, wanted: localPort, localPort: 0,
                                     state: .starting, error: "", started: .now, savedID: saved)
        forward.pages = pages
        nextID += 1
        forwards.append(forward)
        session.startForward(forward.id, to: destination, remotePort: remotePort, localPort: localPort)
        return forward
    }

    /// Starts a saved forward.
    func start(_ saved: SavedForward) {
        guard let host = connect.book[saved.hostID] else { return }
        var destination = connect.destination(host)
        destination.keeper = false
        start(destination, remotePort: saved.remotePort, localPort: saved.localPort, process: saved.label, saved: saved.id)
    }

    func stop(_ id: UInt64) {
        guard let index = forwards.firstIndex(where: { $0.id == id }) else { return }
        if forwards[index].state == .failed {
            forwards.remove(at: index)
        } else {
            session.stopForward(id)
        }
    }

    /// Page `page` holds the forward of `remotePort` on `destination`'s host: the one running, else a new one, which
    /// stops when its last page lets go.
    func hold(_ destination: SCDestination, remotePort: Int, for page: UInt64) {
        let key = ConnectModel.key(destination)
        let wasRunning = forwards.contains { ConnectModel.key($0.destination) == key && $0.remotePort == remotePort
                                                && $0.state != .failed }
        let forward = start(destination, remotePort: remotePort)
        guard let index = forwards.firstIndex(where: { $0.id == forward.id }) else { return }
        if !wasRunning { forwards[index].startedForPages = true }
        forwards[index].pages.insert(page)
    }

    /// Page `page` lets its forward go: one a page started stops with the last page holding it.
    func release(_ page: UInt64) {
        for index in forwards.indices.reversed() where forwards[index].pages.contains(page) {
            forwards[index].pages.remove(page)
            if forwards[index].pages.isEmpty && forwards[index].startedForPages { stop(forwards[index].id) }
        }
    }

    /// The forward page `page` holds.
    func forward(heldBy page: UInt64) -> RunningForward? {
        forwards.first { $0.pages.contains(page) }
    }

    /// Whether a saved forward is running now.
    func running(_ saved: SavedForward) -> RunningForward? {
        forwards.first { $0.savedID == saved.id && $0.state != .failed }
    }

    /// A terminal on `destination`'s host opened: its saved forwards that start with the connection are opened.
    func hostOpened(_ destination: SCDestination) {
        guard let host = connect.savedHost(destination) else { return }
        for saved in connect.book.forwards(of: host.id) where saved.startsWithConnection && running(saved) == nil {
            start(saved)
        }
    }

    /// The app goes away (iOS): every forward stops, to start again in `resume`, with the pages holding it.
    func suspend() {
        suspended = forwards.filter { $0.state != .failed }
        for forward in suspended { session.stopForward(forward.id) }
    }

    /// The app is back: what `suspend` stopped starts again, at the port it had here.
    func resume() {
        let again = suspended
        suspended = []
        for forward in again {
            let new = start(forward.destination, remotePort: forward.remotePort,
                            localPort: forward.localPort == 0 ? forward.wanted : forward.localPort,
                            process: forward.process, saved: forward.savedID)
            guard let index = forwards.firstIndex(where: { $0.id == new.id }) else { continue }
            forwards[index].pages.formUnion(forward.pages)
            forwards[index].startedForPages = forwards[index].startedForPages || forward.startedForPages
        }
    }

    private func update(_ message: SCForward) {
        guard let index = forwards.firstIndex(where: { $0.id == message.forwardID }) else { return }
        switch message.state {
        case .starting:
            forwards[index].state = .starting
        case .running:
            if forwards[index].state != .running { forwards[index].started = .now }
            forwards[index].state = .running
            forwards[index].localPort = Int(message.localPort)
            forwards[index].error = message.error
        case .failed:
            forwards[index].state = .failed
            forwards[index].error = message.error
        case .stopped:
            forwards.remove(at: index)
        default:
            break
        }
    }

    private func name(of destination: SCDestination) -> String {
        connect.savedHost(destination)?.title ?? ConnectModel.key(destination)
    }
}
