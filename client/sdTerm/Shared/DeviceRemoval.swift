//
//  @file        DeviceRemoval.swift
//  @description A lost device taken off the user's hosts from another (Docs/design/06-SYNC.md §1): its login key and
//               listing key, which it published in iCloud as every device does (UserDevice), taken out of each host's
//               authorized_keys, one host after another, each host's outcome kept — taken off, not there, or why not —
//               and the hosts it could not be done on tried again when the user asks.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-30
//
//  Hosts go one at a time: each may ask for Face ID or a password, and a dozen questions at once would be answered
//  without being read. Every host of the book is tried, a team's too — the lines there are the user's own devices', in
//  an account the user logs in to — since no device knows where another's key went: KeyRecords are each device's own.
//  A host the user cannot log in to from here, or one cancelled, is left failed, to try again.
//
//  The device's keys are revoked before the first host is tried (ConnectModel.revoke), so no device puts its listing key
//  on a host meanwhile, and every login of any device takes them off the host it logs in to — those that fail here are
//  done there at the next. Taking them off the hosts is what protects: whoever holds the device may hold its iCloud
//  account too.
//
//  `remove` is the session's RemoveKeys, as an await; tests give their own.
//

import Foundation
import Hosts
import Observation
import SDCoreBridge

@MainActor @Observable
final class DeviceRemoval: Identifiable {
    enum Outcome: Equatable {
        case waiting, working
        /// Lines taken out, how many.
        case removed(Int)
        /// None of its keys was there.
        case notThere
        /// Why not: the host could not be reached or logged in to, or a line could not be taken out.
        case failed(String)

        var isDone: Bool {
            switch self {
            case .removed, .notThere: true
            default: false
            }
        }
    }

    struct Host: Identifiable {
        let id: UUID
        let name: String
        let destination: SCDestination
        var outcome: Outcome = .waiting
    }

    let device: UserDevice
    private(set) var hosts: [Host]
    private(set) var running = false
    nonisolated var id: String { device.deviceID }

    @ObservationIgnored private let remove: ([String], SCDestination) async -> SCKeysRemoved

    init(device: UserDevice, hosts: [Host], remove: @escaping ([String], SCDestination) async -> SCKeysRemoved) {
        self.device = device
        self.hosts = hosts
        self.remove = remove
    }

    var failed: Int { hosts.filter { if case .failed = $0.outcome { true } else { false } }.count }
    /// Every host was tried: none waits or is being done.
    var finished: Bool { !running && hosts.allSatisfy { $0.outcome != .waiting && $0.outcome != .working } }

    /// Takes the keys off every host not done yet: those waiting, then those that failed.
    func run() async {
        guard !running else { return }
        running = true
        defer { running = false }
        let blobs = device.blobs
        for index in hosts.indices where !hosts[index].outcome.isDone {
            guard !blobs.isEmpty else {
                hosts[index].outcome = .failed("No key of this device is known.")
                continue
            }
            hosts[index].outcome = .working
            let answer = await remove(blobs, hosts[index].destination)
            hosts[index].outcome = if !answer.error.isEmpty {
                .failed(Sentence.of(answer.error))
            } else if answer.removed > 0 {
                .removed(Int(answer.removed))
            } else {
                .notThere
            }
        }
    }
}
