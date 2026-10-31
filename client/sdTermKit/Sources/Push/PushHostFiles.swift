//
//  @file        PushHostFiles.swift
//  @description A host's files for the user's receiving devices (Docs/design/08-PUSH.md §3.2): which to write — one per
//               receiving device, unless the host key record for it already says the file is what it should be — and
//               which to remove, a device's that no longer receives; and writing and removing one with the keeper
//               program's push command on the host.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-31
//
//  Any device of the user's that reaches a host does this, for every receiving device, itself or not: the receiving
//  device's seal key is public, in its record in the host book. What it learns — the host's key for that device — goes
//  into the book as a host key record, and the receiving device gives the key to the relay (PushDevice.follow).
//
//  A receiver with no record on the host has its file written with a new key (`new_key`): a first file has none to
//  keep, and a record goes only when its key is dead at the relay (PushDevice.onDeadKeys) — a file kept with that key
//  would be refused forever. A file whose settings changed keeps its key, so the relay is asked nothing.
//
//  The digest is a SHA-256 of what a file says — the relay, the seal key, the host, the owners sorted and the events
//  as sorted JSON — kept in the record, so a device finds a file current without asking the host.
//
//  A command is run by the app (`PushDevice.Run`), so this file knows nothing of SSH or the core; writing and removing
//  run on the main actor, as the app's runner does.
//

import CryptoKit
import Foundation

public enum PushHostFiles {
    /// A device that receives: its id and its seal key's public half (base64), as its record publishes them.
    public struct Receiver: Equatable, Hashable, Sendable {
        public var deviceID: String
        public var sealKey: String

        public init(deviceID: String, sealKey: String) {
            self.deviceID = deviceID
            self.sealKey = sealKey
        }

        /// Its file's name on hosts.
        public var tag: String { PushWire.deviceTag(clientID: deviceID) }
    }

    /// A file the book records on the host: for which device, with which key, saying what.
    public struct Recorded: Equatable, Sendable {
        public var deviceID: String
        public var keyID: String
        public var digest: String

        public init(deviceID: String, keyID: String, digest: String) {
            self.deviceID = deviceID
            self.keyID = keyID
            self.digest = digest
        }
    }

    /// A file written: the host's key for the device, and what the file says.
    public struct Written: Equatable, Sendable {
        public var deviceID: String
        public var keyID: String
        public var signPublic: Data
        public var digest: String
    }

    /// What to do on a host.
    public struct Plan: Equatable, Sendable {
        /// The receiving devices whose file is to be written.
        public var write: [Receiver] = []
        /// The devices whose file is to be removed: they no longer receive.
        public var remove: [String] = []
        /// The records no longer true once the plan is done: a device's older keys, a removed file's.
        public var drop: [String] = []
        /// The receiving devices, of `write`, whose file is written with a new key: none is recorded here (header).
        public var newKey: Set<String> = []

        public var isEmpty: Bool { write.isEmpty && remove.isEmpty && drop.isEmpty }
    }

    /// What is to be done on a host whose book records `recorded`, for `receivers`, each file to say what `digests`
    /// says by device. A file of a device that is neither a receiver nor recorded here is not this device's to know of
    /// (a teammate's on a shared login) and is left alone.
    public static func plan(recorded: [Recorded], receivers: [Receiver], digests: [String: String]) -> Plan {
        var plan = Plan()
        let wanted = Set(receivers.map(\.deviceID))
        for receiver in receivers {
            let mine = recorded.filter { $0.deviceID == receiver.deviceID }
            if let current = mine.first(where: { $0.digest == digests[receiver.deviceID] }) {
                // Current: any other key recorded for it is an older one.
                plan.drop += mine.filter { $0.keyID != current.keyID }.map(\.keyID)
            } else {
                plan.write.append(receiver)
                plan.drop += mine.map(\.keyID)
                if mine.isEmpty { plan.newKey.insert(receiver.deviceID) }
            }
        }
        for gone in Set(recorded.map(\.deviceID)).subtracting(wanted).sorted() {
            plan.remove.append(gone)
            plan.drop += recorded.filter { $0.deviceID == gone }.map(\.keyID)
        }
        return plan
    }

    /// The events as a file writes them: sorted JSON.
    static func eventsJSON(_ events: PushEvents) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(events)
    }

    /// What a file for `receiver` on `hostRef` says, as a digest.
    public static func digest(relay: URL, receiver: Receiver, hostRef: String, owners: [String],
                              events: PushEvents) -> String {
        let eventsText = (try? eventsJSON(events)).map { String(decoding: $0, as: UTF8.self) } ?? ""
        let text = [relay.absoluteString, receiver.sealKey, hostRef, owners.sorted().joined(separator: ","), eventsText]
            .joined(separator: "\n")
        return SHA256.hash(data: Data(text.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The add command's answer (engine/host/push AddResult).
    private struct Added: Decodable {
        var keyID: String
        var `public`: String

        enum CodingKeys: String, CodingKey {
            case keyID = "key_id", `public`
        }
    }

    public enum Failure: Error, Equatable {
        /// The host's keeper program answered something that could not be read.
        case badAnswer
    }

    /// Writes `receiver`'s file on the host `run` reaches: the host makes its signing key — a new one when `newKey` —
    /// or keeps the one the file has, and answers its public half.
    @MainActor
    public static func write(hostRef: String, relay: URL, receiver: Receiver, owners: [String], events: PushEvents,
                             newKey: Bool = false, run: PushDevice.Run) async throws -> Written {
        let eventsObject = try JSONSerialization.jsonObject(with: eventsJSON(events))
        var request: [String: Any] = [
            "device_tag": receiver.tag, "relay": relay.absoluteString, "seal_key": receiver.sealKey,
            "host_ref": hostRef, "owners": owners.sorted(), "events": eventsObject,
        ]
        if newKey { request["new_key"] = true }
        let input = try JSONSerialization.data(withJSONObject: request, options: [.sortedKeys])
        let output = try await run("add", [], input)
        guard let added = try? JSONDecoder().decode(Added.self, from: output),
              let signPublic = Data(base64Encoded: added.public), PushWire.keyID(signPublic) == added.keyID else {
            throw Failure.badAnswer
        }
        return Written(deviceID: receiver.deviceID, keyID: added.keyID, signPublic: signPublic,
                       digest: digest(relay: relay, receiver: receiver, hostRef: hostRef, owners: owners, events: events))
    }

    /// Removes device `deviceID`'s file from the host `run` reaches.
    @MainActor
    public static func remove(deviceID: String, run: PushDevice.Run) async throws {
        _ = try await run("remove", [PushWire.deviceTag(clientID: deviceID)], Data())
    }
}
