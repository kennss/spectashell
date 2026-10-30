//
//  @file        PushRecords.swift
//  @description What the host book keeps of notifications from hosts (Docs/design/08-PUSH.md §3.2, §3.3): the user's
//               rules, one set for every host and device, and a record for each host key a device wrote a file with —
//               for which receiving device, on which host — so the receiving device can give the key to the relay,
//               and every device knows which hosts already say what they should.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  Both sync (SyncedItem's `.pushRules` and `.pushHostKey`). A host key record is written by the device that wrote the
//  host's file, never changed — a file written again with a new key is a new record, and the old one is removed — so
//  two devices' writes cannot undo each other. The rules are one record; of two devices' changes the later wins.
//
//  PushHostKey.digest is a SHA-256 of what the file says (Push's PushHostFiles.digest): a device reaching the host finds
//  the file current when the record's digest is the one it would write, and writes nothing.
//

import Foundation

/// When notifications go, for every host and device (Settings ▸ Notifications, 08-PUSH.md §3.3). Attention follows the
/// same rules for what it posts while the user is at a device (04-APP.md §5).
public struct PushRules: Codable, Hashable, Sendable {
    /// Needs You: a program waiting for a permission, an answer or a sign-in.
    public var needsYou: Bool
    /// Finished: a program's run ended.
    public var finished: Bool
    /// From Programs: a program's own notification.
    public var fromPrograms: Bool
    /// A Command Ends: when it ran at least this long (seconds); 0 is never.
    public var commandSeconds: Int
    /// While I'm Using SpectaShell: true holds what comes while a device looks until none does; false notifies anyway.
    public var holdWhileLooking: Bool
    /// The Mac Is Away: after this many minutes without input, beside locked or asleep; 0 is only locked or asleep.
    public var macAwayMinutes: Int
    public var modified: Date

    public init(needsYou: Bool = true, finished: Bool = true, fromPrograms: Bool = true, commandSeconds: Int = 60,
                holdWhileLooking: Bool = true, macAwayMinutes: Int = 15, modified: Date = .distantPast) {
        self.needsYou = needsYou
        self.finished = finished
        self.fromPrograms = fromPrograms
        self.commandSeconds = commandSeconds
        self.holdWhileLooking = holdWhileLooking
        self.macAwayMinutes = macAwayMinutes
        self.modified = modified
    }

    /// The rules before the user changed any.
    public static let standard = PushRules()

    /// The choices of A Command Ends (seconds; 0 is never) and of The Mac Is Away (minutes; 0 is locked or asleep).
    public static let commandChoices = [10, 20, 60, 300, 0]
    public static let macAwayChoices = [0, 5, 15, 30]

    /// Whether two sets say the same, whenever they were changed.
    public func sameRules(as other: PushRules) -> Bool {
        var a = self, b = other
        a.modified = .distantPast
        b.modified = .distantPast
        return a == b
    }
}

/// A host key a device wrote a host's file with, for a receiving device (08-PUSH.md §3.2).
public struct PushHostKey: Codable, Hashable, Sendable, Identifiable {
    /// The key's id (`PushWire.keyID`, 32 hex digits) and its public half (Ed25519, raw, base64).
    public let keyID: String
    public let signPublic: String
    /// The receiving device's id, and the saved host's.
    public let deviceID: String
    public let hostRef: String
    /// What the file says, as PushHostFiles.digest makes it.
    public let digest: String
    /// The device that wrote it, and when.
    public let writerID: String
    public let written: Date

    public var id: String { keyID }

    public init(keyID: String, signPublic: String, deviceID: String, hostRef: String, digest: String, writerID: String,
                written: Date = .now) {
        self.keyID = keyID
        self.signPublic = signPublic
        self.deviceID = deviceID
        self.hostRef = hostRef
        self.digest = digest
        self.writerID = writerID
        self.written = written
    }
}

extension HostBook {
    /// The rules, the standard ones until the user changed any.
    public var rules: PushRules { pushRules ?? .standard }

    /// The rules as changed here, now; whether they changed.
    @discardableResult
    public mutating func setRules(_ rules: PushRules, at date: Date = .now) -> Bool {
        guard !self.rules.sameRules(as: rules) else { return false }
        var rules = rules
        rules.modified = date
        pushRules = rules
        return true
    }

    /// The rules as another device changed them: the later wins.
    public mutating func receive(_ rules: PushRules) {
        if let kept = pushRules, kept.modified > rules.modified { return }
        pushRules = rules
    }

    public mutating func removeRules() {
        pushRules = nil
    }

    /// The host keys written on `hostRef`'s host.
    public func pushHostKeys(on hostRef: String) -> [PushHostKey] {
        pushHostKeys.filter { $0.hostRef == hostRef }
    }

    /// The host keys written for `deviceID`.
    public func pushHostKeys(for deviceID: String) -> [PushHostKey] {
        pushHostKeys.filter { $0.deviceID == deviceID }
    }

    /// A host key written, here or on another device.
    public mutating func receive(_ key: PushHostKey) {
        pushHostKeys.removeAll { $0.keyID == key.keyID }
        pushHostKeys.append(key)
        pushHostKeys.sort { ($0.hostRef, $0.deviceID, $0.keyID) < ($1.hostRef, $1.deviceID, $1.keyID) }
    }

    public mutating func removePushHostKey(_ keyID: String) {
        pushHostKeys.removeAll { $0.keyID == keyID }
    }
}
