//
//  @file        PushKeychain.swift
//  @description The keys of push on the device (Docs/design/08-PUSH.md §3, §6): its management key, kept on this
//               device alone; its withdrawal key, synced through iCloud Keychain so another of the user's devices can
//               withdraw a lost one's registration; its seal key, the X25519 key every host seals this device's
//               notifications to; the hosts it receives from, by the key each signs with; and the time of the last
//               notification shown per keeper. The seal key, the hosts and the times are in an access group the
//               Notification Service Extension shares, readable after the first unlock, as the extension runs while
//               the device is locked.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  PushSecrets is what the app and the extension ask; PushKeychain is it on the Keychain, given the access groups (the
//  app's own, where its management key goes, and the shared one); tests give one in memory.
//
//  Withdrawal keys are kept by device: "withdrawal:<client id>", each the device's id at the relay and its private key,
//  so Remove from Every Host… on another device finds the lost one's (06-SYNC.md §1). A synced item cannot be "this
//  device only"; it is readable after the first unlock.
//
//  One seal key per device, not per host (08-PUSH.md §3.1): any device of the user's writes a host's file for every
//  receiving device, with the public half the device publishes in the host book.
//

import CryptoKit
import Foundation
import Security

/// What a host notifies of (08-PUSH.md §3.3): the user's rules as a host's file writes them.
public struct PushEvents: Codable, Equatable, Sendable {
    public var blocked: Bool
    public var done: Bool
    public var notify: Bool
    /// A command's end, when it ran at least this long (seconds); 0 is never.
    public var commandSeconds: Int
    /// What comes while one of the user's devices looks: held until none does, or sent anyway.
    public var holdWhileLooking: Bool

    enum CodingKeys: String, CodingKey {
        case blocked, done, notify
        case commandSeconds = "command_seconds"
        case whenLooking = "when_looking"
    }

    public init(blocked: Bool = true, done: Bool = true, notify: Bool = true, commandSeconds: Int,
                holdWhileLooking: Bool = true) {
        self.blocked = blocked
        self.done = done
        self.notify = notify
        self.commandSeconds = commandSeconds
        self.holdWhileLooking = holdWhileLooking
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        blocked = try c.decode(Bool.self, forKey: .blocked)
        done = try c.decode(Bool.self, forKey: .done)
        notify = try c.decode(Bool.self, forKey: .notify)
        commandSeconds = try c.decode(Int.self, forKey: .commandSeconds)
        holdWhileLooking = try c.decodeIfPresent(String.self, forKey: .whenLooking) != "send"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(blocked, forKey: .blocked)
        try c.encode(done, forKey: .done)
        try c.encode(notify, forKey: .notify)
        try c.encode(commandSeconds, forKey: .commandSeconds)
        try c.encode(holdWhileLooking ? "hold" : "send", forKey: .whenLooking)
    }
}

/// A host this device receives from, by the key it signs with: which host it is, as this device names it — the
/// notification shows that, never the host's word — and whether the relay was given its key.
public struct PushHost: Codable, Equatable, Sendable {
    /// The saved host's id (the same on every device) and its name here.
    public var hostRef: String
    public var title: String
    /// The host's signing key's public half (Ed25519, raw), given to the relay — again, should it have lost it.
    public var signPublic: Data
    /// Whether this device's registration has it.
    public var given: Bool

    public init(hostRef: String, title: String, signPublic: Data, given: Bool = false) {
        self.hostRef = hostRef
        self.title = title
        self.signPublic = signPublic
        self.given = given
    }
}

/// A device's withdrawal key and its id at the relay.
public struct PushWithdrawal: Codable, Equatable, Sendable {
    public var deviceID: String
    public var key: Data

    public init(deviceID: String, key: Data) {
        self.deviceID = deviceID
        self.key = key
    }
}

/// What push keeps secret on the device.
public protocol PushSecrets: Sendable {
    func managementKey() throws -> Curve25519.Signing.PrivateKey
    func withdrawalKey() throws -> Curve25519.Signing.PrivateKey
    func setWithdrawal(_ w: PushWithdrawal, clientID: String) throws
    func withdrawal(clientID: String) throws -> PushWithdrawal?
    func removeWithdrawal(clientID: String) throws
    /// The device's seal key, made the first time it is asked for; and its removal.
    func sealKey() throws -> Curve25519.KeyAgreement.PrivateKey
    func existingSealKey() throws -> Curve25519.KeyAgreement.PrivateKey?
    func removeSealKey() throws
    func host(keyID: String) throws -> PushHost?
    func setHost(_ host: PushHost, keyID: String) throws
    func removeHost(keyID: String) throws
    func hosts() throws -> [String: PushHost]
    func lastShown(keeper: String) -> Int64?
    func setLastShown(_ at: Int64, keeper: String)
}

public enum PushKeychainError: Error, Equatable {
    case status(OSStatus)
}

/// The secrets on the Keychain.
public struct PushKeychain: PushSecrets {
    /// The app's own access group (its management key) and the one it shares with its extension (hosts' seal keys,
    /// the last shown); nil names the default, for a process without groups.
    public let ownGroup: String?
    public let sharedGroup: String?
    private static let service = "ai.calidalab.sdterm.push"

    public init(ownGroup: String?, sharedGroup: String?) {
        self.ownGroup = ownGroup
        self.sharedGroup = sharedGroup
    }

    public func managementKey() throws -> Curve25519.Signing.PrivateKey {
        if let raw = try read("management", group: ownGroup, synced: false) {
            return try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
        }
        let key = Curve25519.Signing.PrivateKey()
        try write(key.rawRepresentation, "management", group: ownGroup, synced: false)
        return key
    }

    public func withdrawalKey() throws -> Curve25519.Signing.PrivateKey {
        if let raw = try read("withdrawal-key", group: ownGroup, synced: false) {
            return try Curve25519.Signing.PrivateKey(rawRepresentation: raw)
        }
        let key = Curve25519.Signing.PrivateKey()
        try write(key.rawRepresentation, "withdrawal-key", group: ownGroup, synced: false)
        return key
    }

    public func setWithdrawal(_ w: PushWithdrawal, clientID: String) throws {
        try write(JSONEncoder().encode(w), "withdrawal:" + clientID, group: nil, synced: true)
    }

    public func withdrawal(clientID: String) throws -> PushWithdrawal? {
        guard let data = try read("withdrawal:" + clientID, group: nil, synced: true) else { return nil }
        return try JSONDecoder().decode(PushWithdrawal.self, from: data)
    }

    public func removeWithdrawal(clientID: String) throws {
        try delete("withdrawal:" + clientID, group: nil, synced: true)
    }

    public func sealKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        if let key = try existingSealKey() { return key }
        let key = Curve25519.KeyAgreement.PrivateKey()
        try write(key.rawRepresentation, "seal", group: sharedGroup, synced: false)
        return key
    }

    public func existingSealKey() throws -> Curve25519.KeyAgreement.PrivateKey? {
        guard let raw = try read("seal", group: sharedGroup, synced: false) else { return nil }
        return try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: raw)
    }

    public func removeSealKey() throws {
        try delete("seal", group: sharedGroup, synced: false)
    }

    public func host(keyID: String) throws -> PushHost? {
        guard let data = try read("host:" + keyID, group: sharedGroup, synced: false) else { return nil }
        return try JSONDecoder().decode(PushHost.self, from: data)
    }

    public func setHost(_ host: PushHost, keyID: String) throws {
        try write(JSONEncoder().encode(host), "host:" + keyID, group: sharedGroup, synced: false)
    }

    public func removeHost(keyID: String) throws {
        try delete("host:" + keyID, group: sharedGroup, synced: false)
    }

    public func hosts() throws -> [String: PushHost] {
        var query = base(nil, group: sharedGroup, synced: false)
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [:] }
        guard status == errSecSuccess, let items = result as? [[String: Any]] else {
            throw PushKeychainError.status(status)
        }
        var out: [String: PushHost] = [:]
        for item in items {
            guard let account = item[kSecAttrAccount as String] as? String, account.hasPrefix("host:"),
                  let data = item[kSecValueData as String] as? Data,
                  let host = try? JSONDecoder().decode(PushHost.self, from: data) else { continue }
            out[String(account.dropFirst(5))] = host
        }
        return out
    }

    public func lastShown(keeper: String) -> Int64? {
        guard let data = try? read("last-shown", group: sharedGroup, synced: false),
              let map = try? JSONDecoder().decode([String: Int64].self, from: data) else { return nil }
        return map[keeper]
    }

    public func setLastShown(_ at: Int64, keeper: String) {
        var map: [String: Int64] = [:]
        if let data = try? read("last-shown", group: sharedGroup, synced: false) {
            map = (try? JSONDecoder().decode([String: Int64].self, from: data)) ?? [:]
        }
        map[keeper] = at
        // A day is longer than any notification is kept (an hour, 08-PUSH.md §5.2): older entries go.
        map = map.filter { $0.value > at - 86_400 }
        if let data = try? JSONEncoder().encode(map) {
            try? write(data, "last-shown", group: sharedGroup, synced: false)
        }
    }

    // MARK: The Keychain

    private func base(_ account: String?, group: String?, synced: Bool) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: synced ? kCFBooleanTrue! : kCFBooleanFalse!,
        ]
        if let account { query[kSecAttrAccount as String] = account }
        if let group { query[kSecAttrAccessGroup as String] = group }
        return query
    }

    private func read(_ account: String, group: String?, synced: Bool) throws -> Data? {
        var query = base(account, group: group, synced: synced)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw PushKeychainError.status(status) }
        return result as? Data
    }

    private func write(_ data: Data, _ account: String, group: String?, synced: Bool) throws {
        let query = base(account, group: group, synced: synced)
        let update: [String: Any] = [kSecValueData as String: data]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            item[kSecValueData as String] = data
            // Synced items cannot be this device's only; the extension reads the others while the phone is locked.
            item[kSecAttrAccessible as String] = synced ? kSecAttrAccessibleAfterFirstUnlock
                : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw PushKeychainError.status(status) }
    }

    private func delete(_ account: String, group: String?, synced: Bool) throws {
        let status = SecItemDelete(base(account, group: group, synced: synced) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw PushKeychainError.status(status) }
    }
}

/// The secrets in memory, for tests and previews.
public final class PushMemorySecrets: PushSecrets, @unchecked Sendable {
    private let lock = NSLock()
    private var management = Curve25519.Signing.PrivateKey()
    private var withdrawalPrivate = Curve25519.Signing.PrivateKey()
    private var withdrawals: [String: PushWithdrawal] = [:]
    private var seal: Curve25519.KeyAgreement.PrivateKey?
    private var known: [String: PushHost] = [:]
    private var shown: [String: Int64] = [:]

    public init() {}

    private func locked<T>(_ f: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try f()
    }

    public func managementKey() throws -> Curve25519.Signing.PrivateKey { locked { management } }
    public func withdrawalKey() throws -> Curve25519.Signing.PrivateKey { locked { withdrawalPrivate } }
    public func setWithdrawal(_ w: PushWithdrawal, clientID: String) throws { locked { withdrawals[clientID] = w } }
    public func withdrawal(clientID: String) throws -> PushWithdrawal? { locked { withdrawals[clientID] } }
    public func removeWithdrawal(clientID: String) throws { _ = locked { withdrawals.removeValue(forKey: clientID) } }
    public func sealKey() throws -> Curve25519.KeyAgreement.PrivateKey {
        locked {
            if let seal { return seal }
            let key = Curve25519.KeyAgreement.PrivateKey()
            seal = key
            return key
        }
    }
    public func existingSealKey() throws -> Curve25519.KeyAgreement.PrivateKey? { locked { seal } }
    public func removeSealKey() throws { locked { seal = nil } }
    public func host(keyID: String) throws -> PushHost? { locked { known[keyID] } }
    public func setHost(_ host: PushHost, keyID: String) throws { locked { known[keyID] = host } }
    public func removeHost(keyID: String) throws { _ = locked { known.removeValue(forKey: keyID) } }
    public func hosts() throws -> [String: PushHost] { locked { known } }
    public func lastShown(keeper: String) -> Int64? { locked { shown[keeper] } }
    public func setLastShown(_ at: Int64, keeper: String) { locked { shown[keeper] = at } }
}
