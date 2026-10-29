//
//  @file        KeyRecords.swift
//  @description What this device records about keys, for the Keys and Known Hosts screens (Docs/design/04-APP.md §1,
//               design ROUND3.md §4): the hosts each of its device keys was put on, and where an earlier one was taken
//               out; and the host keys it refused, until they are settled.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Kept on the device only (key-records.json, mode 0600): the device key never leaves the device, and neither does
//  where it went. A host is recorded as the connection named it ("stan@gpu-box"), with the app's host when it is one,
//  so the screen shows its name.
//
//  The device key goes on a host when the user says yes after a password login (DeviceKeyInstalled); when it could not
//  go there, why is kept (`installFailure`) for the window to say — until 2026-10-29 the core only logged it, and the
//  next login asked for the password again with no word of why. The same script
//  takes this device's earlier keys out of that host's authorized_keys, so each earlier key that was on it is marked
//  removed there. "Removed from 3 of 4 hosts" counts those.
//
//  A refused host key (HostKeyChanged) stays recorded until the user forgets the old key for that host, or a later
//  connection to the same place opens — the host presented the trusted key again.
//

import Foundation
import Observation
import SDCoreBridge
import SwiftUI

/// A host a device key was put on.
struct KeyPlacement: Codable, Hashable, Sendable {
    /// As the connection named it ("stan@gpu-box:2222").
    let host: String
    /// The app's host, when it is one.
    var hostID: UUID?
    let added: Date
    /// When a later key of this device took it out there; nil while it is there.
    var removed: Date?
}

/// A host key that was refused.
struct RefusedKey: Codable, Hashable, Sendable {
    /// As known_hosts names it ("[nas]:2222").
    let host: String
    /// Where the app connected to ([user@]host[:port]), to tell when a connection there opens again.
    let destination: String
    let at: Date
    let algorithm: String
    let presented: String
    let trusted: String
}

@MainActor @Observable
final class KeyRecords {
    /// By device key (its base64 blob), the hosts it was put on.
    private(set) var placements: [String: [KeyPlacement]] = [:]
    /// Newest first.
    private(set) var refused: [RefusedKey] = []
    /// The device key the user agreed to put on a host could not go there: the host, and why. Shown over the window,
    /// and cleared when it is dismissed; not saved.
    var installFailure: (host: String, reason: String)?
    @ObservationIgnored private let url: URL

    private struct Saved: Codable {
        var placements: [String: [KeyPlacement]] = [:]
        var refused: [RefusedKey] = []
    }

    init(url: URL) {
        self.url = url
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            placements = saved.placements
            refused = saved.refused
        }
    }

    /// The device key `current` was put on `host`, and `retired` (this device's earlier keys) were taken out there.
    func installed(_ current: String, retired: [String], on host: String, hostID: UUID?) {
        let now = Date.now
        var list = placements[current] ?? []
        if let index = list.firstIndex(where: { $0.host == host }) {
            list[index].removed = nil
            list[index].hostID = hostID ?? list[index].hostID
        } else {
            list.append(KeyPlacement(host: host, hostID: hostID, added: now))
        }
        placements[current] = list
        for old in retired {
            guard var earlier = placements[old] else { continue }
            for index in earlier.indices where earlier[index].host == host && earlier[index].removed == nil {
                earlier[index].removed = now
            }
            placements[old] = earlier
        }
        save()
    }

    /// The hosts a key is on now.
    func hosts(of key: String) -> [KeyPlacement] {
        (placements[key] ?? []).filter { $0.removed == nil }
    }

    /// Of the hosts an earlier key was put on, how many it was taken out of.
    func removal(of key: String) -> (removed: Int, of: Int) {
        let list = placements[key] ?? []
        return (list.filter { $0.removed != nil }.count, list.count)
    }

    /// A host key was refused on connecting to `destination`.
    func refusedKey(_ changed: SCHostKeyChanged, destination: String) {
        refused.removeAll { $0.host == changed.host }
        refused.insert(RefusedKey(host: changed.host, destination: destination, at: .now, algorithm: changed.algorithm,
                                  presented: changed.fingerprint, trusted: changed.trustedFingerprint), at: 0)
        save()
    }

    /// The user forgot `host`'s old key: its refusal is settled.
    func forgot(_ host: String) {
        let before = refused.count
        refused.removeAll { $0.host == host }
        if refused.count != before { save() }
    }

    /// A connection to `destination` opened: the host presented the trusted key, so its refusal is settled.
    func opened(_ destination: String) {
        let before = refused.count
        refused.removeAll { $0.destination == destination }
        if refused.count != before { save() }
    }

    private func save() {
        do {
            try JSONEncoder().encode(Saved(placements: placements, refused: refused)).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            NSLog("sdTerm: the key records could not be saved: %@", String(describing: error))
        }
    }
}

/// Says, over the window, that the device key the user agreed to put on a host could not go there, and what that means
/// for the next login (KeyRecords.installFailure).
struct DeviceKeyFailureAlert: ViewModifier {
    let records: KeyRecords

    func body(content: Content) -> some View {
        content.alert("This device's key is not on \(records.installFailure?.host ?? "the host")",
                      isPresented: Binding(get: { records.installFailure != nil },
                                           set: { if !$0 { records.installFailure = nil } })) {
            Button("OK") {}
        } message: {
            Text(Sentence.of(records.installFailure?.reason ?? "") + " The next login there asks for the password again.")
        }
    }
}
