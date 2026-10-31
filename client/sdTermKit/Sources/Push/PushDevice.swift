//
//  @file        PushDevice.swift
//  @description This device's notifications from hosts (Docs/design/08-PUSH.md §3, §8): its registration at the
//               relay — made with its APNs token, proven by the challenge the relay sends by a silent push, refreshed
//               at each launch, made again when the relay has lost it — its seal key, and the hosts it receives from,
//               as the host book records them (any device of the user's writes a host's file for it, PushHostFiles):
//               each host's signing key given to the relay; and turning them off, for the device, or for a lost device
//               of the user's from another.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-31
//
//  A host's command is run by the app (`PushDevice.Run`: `push add|remove|list` on that host, its input on stdin), so
//  this file and PushHostFiles know nothing of SSH or the core and are tested against a relay of their own.
//
//  What is kept where: the registration (its id at the relay, whether it is active, the token and environment it was
//  made with, when it was made) in `defaults` — none of it secret; the keys in `secrets` (PushSecrets).
//
//  The relay takes a host's key only for an active registration: keys recorded while it was not (a registration made
//  again) are given once it is (`pushArrived`, `check`). Each host remembers whether it was given (`PushHost.given`).
//
//  A key the relay refuses as removed (409 key_taken: it was taken off once, and the relay keeps its tombstone, §5.1)
//  can never be given again, and the host deletes its file at its next push (410). Such a key is told to `onDeadKeys`,
//  whose records the app drops from the book, so whichever device reaches the host next writes this device's file
//  there with a new key (PushHostFiles.plan). Until 2026-10-31 it was only a problem in Settings: a book that lost its
//  records for a while (a book replaced on the device) took the keys off, the records came back, and that host never
//  pushed to the device again (TODO-2026-10-27.md §10).
//

import CryptoKit
import Foundation
import Observation

@MainActor @Observable
public final class PushDevice {
    /// Runs the keeper program's `push <command> <args>` on a host with `input` on its standard input, answering what it
    /// printed.
    public typealias Run = (_ command: String, _ args: [String], _ input: Data) async throws -> Data

    /// Whether the user turned notifications from hosts on, on this device.
    public private(set) var enabled: Bool
    /// The registration at the relay, and whether its challenge was met.
    public private(set) var deviceID: String?
    public private(set) var active: Bool
    /// What went wrong last, in a sentence the settings show; nil when nothing did.
    public private(set) var problem: String?
    /// The hosts it receives from, by the key each signs with.
    public private(set) var hosts: [String: PushHost] = [:]
    /// Told the host keys the relay will never take again (header): their records are to go.
    @ObservationIgnored public var onDeadKeys: ([String]) -> Void = { _ in }

    public let relayURL: URL
    @ObservationIgnored private let relay: PushRelay
    @ObservationIgnored private let secrets: PushSecrets
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let clientID: String
    @ObservationIgnored private let environment: String
    @ObservationIgnored private var token: String?
    /// A registration whose challenge has not come for this long is made again: the silent push was lost.
    @ObservationIgnored private let challengeWait: TimeInterval = 60

    private enum Key {
        static let enabled = "push.enabled"
        static let deviceID = "push.deviceID"
        static let active = "push.active"
        static let token = "push.token"
        static let environment = "push.environment"
        static let registered = "push.registered"
    }

    /// `environment` is APNs's for this build: "sandbox" for one signed for development, else "production".
    public init(relay: PushRelay, secrets: PushSecrets, clientID: String, environment: String,
                defaults: UserDefaults = .standard) {
        self.relay = relay
        relayURL = relay.base
        self.secrets = secrets
        self.clientID = clientID
        self.environment = environment
        self.defaults = defaults
        enabled = defaults.bool(forKey: Key.enabled)
        deviceID = defaults.string(forKey: Key.deviceID)
        active = defaults.bool(forKey: Key.active)
        hosts = (try? secrets.hosts()) ?? [:]
    }

    /// This device's tag on its hosts.
    public var deviceTag: String { PushWire.deviceTag(clientID: clientID) }

    /// This device's seal key's public half (base64) while it receives — what its record in the host book publishes —
    /// and "" while it does not. Made here when a device that receives has none: one turned on by a build from before
    /// the seal key was the device's (2026-10-30).
    public var sealPublicKey: String {
        guard enabled, let key = try? secrets.sealKey() else { return "" }
        return key.publicKey.rawRepresentation.base64EncodedString()
    }

    // MARK: The registration

    /// Turns notifications on for this device: its seal key is made, for its record to publish; the registration
    /// follows the APNs token (`tokenArrived`).
    public func turnOn() {
        do {
            _ = try secrets.sealKey()
        } catch {
            problem = Self.sentence(error)
            return
        }
        enabled = true
        defaults.set(true, forKey: Key.enabled)
    }

    /// Turns them off: the registration is withdrawn with every host's key, whose next push the relay answers 410,
    /// and each host deletes its file then (§8); the seal key goes, so the record publishes none. A withdrawal the
    /// relay could not hear is thrown, and leaves everything as it was, to try again.
    public func turnOff() async throws {
        if let deviceID {
            try await relay.withdraw(deviceID: deviceID, key: try secrets.managementKey())
            try? secrets.removeWithdrawal(clientID: clientID)
        }
        for keyID in hosts.keys { try? secrets.removeHost(keyID: keyID) }
        try? secrets.removeSealKey()
        hosts = [:]
        enabled = false
        forget()
        defaults.set(false, forKey: Key.enabled)
    }

    /// The APNs token arrived (at every launch): a registration is made, or refreshed — a new token is proven again by
    /// a new challenge — or made again when the relay no longer knows it.
    public func tokenArrived(_ tokenData: Data) async {
        guard enabled else { return }
        let token = tokenData.map { String(format: "%02x", $0) }.joined()
        self.token = token
        await attempt {
            guard let deviceID else {
                try await register(token)
                return
            }
            if !active, let made = defaults.object(forKey: Key.registered) as? Date,
               Date().timeIntervalSince(made) > challengeWait {
                // Its challenge never came (a silent push iOS did not deliver): a registration of its own again.
                try await register(token)
                return
            }
            do {
                let answer = try await relay.refresh(deviceID: deviceID, token: token, environment: environment,
                                                     management: try secrets.managementKey())
                setActive(answer.active)
                defaults.set(token, forKey: Key.token)
                if answer.challenged { defaults.set(Date(), forKey: Key.registered) }
            } catch PushError.unknownDevice {
                try await register(token)
            }
        }
    }

    /// A silent push came; when it holds the relay's challenge, it is returned and the registration is active.
    /// Answers whether it was the relay's.
    @discardableResult
    public func pushArrived(_ userInfo: [AnyHashable: Any]) async -> Bool {
        guard let challenge = userInfo["challenge"] as? String else { return false }
        guard let deviceID else { return true }
        await attempt {
            try await relay.activate(deviceID: deviceID, challenge: challenge, management: try secrets.managementKey())
            setActive(true)
            try await giveKeys()
        }
        return true
    }

    /// Looks at the registration as the relay has it (at launch, and when a host is reached): one it marked broken (APNs
    /// refused its token) is made again; host keys it does not have are given again.
    public func check() async {
        guard enabled, let deviceID, active else { return }
        await attempt {
            do {
                let status = try await relay.status(deviceID: deviceID, management: try secrets.managementKey())
                if status.broken, let token {
                    try await register(token)
                    return
                }
                setActive(status.active)
                try await giveKeys(missingFrom: Set(status.keys))
            } catch PushError.unknownDevice {
                if let token { try await register(token) } else { forget() }
            }
        }
    }

    private func register(_ token: String) async throws {
        let management = try secrets.managementKey()
        let withdrawal = try secrets.withdrawalKey()
        let id = try await relay.register(token: token, environment: environment, management: management,
                                          withdrawal: withdrawal.publicKey)
        deviceID = id
        setActive(false)
        // A new registration has no host's key yet: each is given again once it is active.
        for (keyID, var host) in hosts where host.given {
            host.given = false
            try? secrets.setHost(host, keyID: keyID)
            hosts[keyID] = host
        }
        defaults.set(id, forKey: Key.deviceID)
        defaults.set(token, forKey: Key.token)
        defaults.set(environment, forKey: Key.environment)
        defaults.set(Date(), forKey: Key.registered)
        // For another of the user's devices to withdraw it, should this one be lost (§8).
        try secrets.setWithdrawal(PushWithdrawal(deviceID: id, key: withdrawal.rawRepresentation), clientID: clientID)
    }

    /// Gives the relay the hosts' keys it does not have: those not given yet, and, when the relay's own list is
    /// `known`, those missing from it. A key it refuses as removed is no longer a host's here, and is told to
    /// `onDeadKeys` (header).
    private func giveKeys(missingFrom known: Set<String>? = nil) async throws {
        guard let deviceID, active else { return }
        var dead: [String] = []
        for (keyID, var host) in hosts.sorted(by: { $0.key < $1.key })
        where !host.given || !(known?.contains(keyID) ?? true) {
            do {
                try await relay.addKey(deviceID: deviceID, publicKey: host.signPublic,
                                       management: try secrets.managementKey())
            } catch PushError.refused(409, "key_taken") {
                try? secrets.removeHost(keyID: keyID)
                hosts[keyID] = nil
                dead.append(keyID)
                continue
            }
            host.given = true
            try? secrets.setHost(host, keyID: keyID)
            hosts[keyID] = host
        }
        if !dead.isEmpty { onDeadKeys(dead) }
    }

    private func setActive(_ value: Bool) {
        active = value
        defaults.set(value, forKey: Key.active)
    }

    private func forget() {
        deviceID = nil
        setActive(false)
        for key in [Key.deviceID, Key.token, Key.environment, Key.registered] { defaults.removeObject(forKey: key) }
    }

    /// Runs `work`, keeping its failure as the problem shown.
    private func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
            problem = nil
        } catch {
            problem = Self.sentence(error)
        }
    }

    // MARK: Hosts

    /// A host key the host book records for this device (08-PUSH.md §3.2), with the host's name here.
    public struct Recorded: Equatable, Sendable {
        public var keyID: String
        public var signPublic: Data
        public var hostRef: String
        public var title: String

        public init(keyID: String, signPublic: Data, hostRef: String, title: String) {
            self.keyID = keyID
            self.signPublic = signPublic
            self.hostRef = hostRef
            self.title = title
        }
    }

    /// Follows the host book: the hosts recorded for this device are the ones it receives from — each kept for the
    /// extension, with its name as the book has it now, and its key given to the relay — and a host no longer recorded
    /// (its file written anew with another key, or removed) is taken off the relay.
    public func follow(_ recorded: [Recorded]) async {
        guard enabled else { return }
        let wanted = Dictionary(recorded.map { ($0.keyID, $0) }, uniquingKeysWith: { first, _ in first })
        for keyID in hosts.keys.sorted() where wanted[keyID] == nil {
            if let deviceID, active {
                try? await relay.removeKey(deviceID: deviceID, keyID: keyID, management: try secrets.managementKey())
            }
            try? secrets.removeHost(keyID: keyID)
            hosts[keyID] = nil
        }
        for record in recorded where PushWire.keyID(record.signPublic) == record.keyID {
            var host = hosts[record.keyID] ?? PushHost(hostRef: record.hostRef, title: record.title,
                                                       signPublic: record.signPublic)
            host.hostRef = record.hostRef
            host.title = record.title
            guard host != hosts[record.keyID] else { continue }
            do {
                try secrets.setHost(host, keyID: record.keyID)
            } catch {
                problem = Self.sentence(error)
                continue
            }
            hosts[record.keyID] = host
        }
        await attempt { try await giveKeys() }
    }

    /// Withdraws a lost device's registration with the withdrawal key it synced (§8, 06-SYNC.md §1). Answers whether it
    /// had one.
    @discardableResult
    public func withdrawLost(clientID lost: String) async throws -> Bool {
        guard let withdrawal = try secrets.withdrawal(clientID: lost) else { return false }
        let key = try Curve25519.Signing.PrivateKey(rawRepresentation: withdrawal.key)
        try await relay.withdraw(deviceID: withdrawal.deviceID, key: key)
        try secrets.removeWithdrawal(clientID: lost)
        return true
    }

    /// An error as the settings say it.
    public static func sentence(_ error: Error) -> String {
        switch error {
        case PushError.tokenRefused(let reason):
            "Apple refused this device's notification token (\(reason))."
        case PushError.refused(let status, let code):
            "The notification relay refused the request (\(status)\(code.isEmpty ? "" : ", \(code)"))."
        case PushError.unknownDevice:
            "The notification relay no longer knows this device."
        case PushError.badAnswer, PushHostFiles.Failure.badAnswer:
            "The answer could not be read."
        default:
            error.localizedDescription
        }
    }
}
