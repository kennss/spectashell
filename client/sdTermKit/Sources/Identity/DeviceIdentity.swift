//
//  @file        DeviceIdentity.swift
//  @description This device's SSH key (Docs/design/01-DESIGN.md §4.3): created once, kept in the Keychain, offered to
//               every host after the user's own keys. Prefers a Secure Enclave P-256 key, which never leaves the chip;
//               falls back to Ed25519 where there is no Secure Enclave (the Simulator, Intel Macs without a T2). SDCore
//               signs with it by asking the app (a SignQuestion), since Go cannot reach the Secure Enclave.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-14
//  @lastUpdated 2026-11-01
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/SiliconDeskSSH/DeviceIdentity.swift on 2026-10-23. Changed:
//  no swift-nio-ssh — the OpenSSH public key format (RFC 4253 §6.6, RFC 5656 §3.1) is written here, and a signature is
//  returned raw (P-256's r and s, Ed25519's 64 bytes) for SDCore to wrap; the Keychain names are sdTerm's.
//
//  Storage: one generic-password item (service `ai.calidalab.sdterm.identity`, account `device-key`) holding a small
//  JSON record. For a Secure Enclave key the data is the enclave's wrapped blob, useless on any other device; for
//  Ed25519 it is the raw private key. Both are ThisDeviceOnly and never synchronized (06-SYNC.md §1).
//
//  macOS uses the login keychain, not the data protection keychain: the latter needs an application-identifier
//  entitlement, which a Developer ID app without a provisioning profile does not have. iPadOS has only the data
//  protection keychain.
//
//  Keys are usable after the first unlock (not only while unlocked), so a Mac with a locked screen can still reconnect
//  in the background.
//
//  The device's owner is asked before the key signs (SiliconDesk, 2026-10-22): a Secure Enclave key is made with user
//  presence in its access control, so the chip itself refuses to sign until Face ID, Touch ID or the device's password
//  has been given — someone holding an unlocked device cannot connect with it. The app asks once per signature
//  (DeviceOwner), and loads the key with the context it evaluated (loadOrCreate(authenticationContext:)), so the chip
//  does not ask again. A key's access control is fixed when it is made, so a device whose key does not ask (made while
//  the device had no passcode, when presence cannot be asked) gets a new key the first time it is loaded once the owner
//  can be asked, and one that asks gets a new key that does not if the device's passcode is turned off (it could not
//  sign again). Every host then has to be told the new key once (a password login adds it); the old key's public half
//  is kept in `retired`, so adding the new key to a host also takes the old one out of its authorized_keys. An Ed25519
//  key cannot carry presence; the app asks before using it all the same.
//
//  The listing key (2026-10-25, 02-CONNECTIONS.md §3) is a second key of the device's, kept the same way under the
//  account `listing-key` (KeychainIdentityStore.listing), made without user presence: it signs with no one asked, and a
//  host takes it only to list its keepers (its authorized_keys line is restricted to that command, sshc/listing.go). It
//  is never replaced for a passcode turned on or off: it does not ask either way.
//
//  A device taken off the user's hosts from another (06-SYNC.md §1) has its keys revoked for good, and makes new ones
//  when the user says so (`replace`): the old key's record is written over, which is the end of a Secure Enclave key —
//  its wrapped blob was the only way to it — and its public half joins `retired`, as a key replaced for a passcode does.
//
//  For the Keys screen (design ROUND3.md §4.1) the record keeps when the key was made (`made`) and when each retired key
//  was replaced (`replaced`). A record from before they were kept takes its Keychain item's creation date as `made`,
//  once; when its earlier keys were replaced is not known.
//

import CryptoKit
import Foundation
import LocalAuthentication
import Security

public struct DeviceIdentity: Sendable {
    public enum Kind: String, Codable, Sendable {
        case secureEnclaveP256
        case ed25519

        public var label: String {
            switch self {
            case .secureEnclaveP256: "Secure Enclave P-256"
            case .ed25519: "Ed25519"
            }
        }
    }

    /// The private key, wherever it lives.
    enum Key: Sendable {
        case secureEnclave(SecureEnclave.P256.Signing.PrivateKey)
        /// A P-256 key in memory: tests only, standing for the Secure Enclave's.
        case p256(P256.Signing.PrivateKey)
        case ed25519(Curve25519.Signing.PrivateKey)
    }

    public let kind: Kind
    let key: Key
    /// Appended to the public key line so the user can tell this device's key apart in authorized_keys.
    public let comment: String
    /// The chip signs only once the device's owner has been asked (a Secure Enclave key with user presence).
    public let asksForOwner: Bool
    /// The public keys this device had before (base64 key blobs, as in authorized_keys): adding this key to a host
    /// takes them out of its authorized_keys.
    public let retired: [String]
    /// When this key was made; nil when not known.
    public let made: Date?
    /// When each retired key was replaced, by its blob; absent when not known.
    public let replaced: [String: Date]

    init(kind: Kind, key: Key, comment: String, asksForOwner: Bool = false, retired: [String] = [], made: Date? = nil,
         replaced: [String: Date] = [:]) {
        self.kind = kind
        self.key = key
        self.comment = comment
        self.asksForOwner = asksForOwner
        self.retired = retired
        self.made = made
        self.replaced = replaced
    }

    /// The SSH algorithm name of the key.
    public var algorithm: String {
        switch key {
        case .secureEnclave, .p256: "ecdsa-sha2-nistp256"
        case .ed25519: "ssh-ed25519"
        }
    }

    /// The public key in SSH's wire format (the blob authorized_keys holds in base64).
    public var publicKeyBlob: Data {
        var blob = Data()
        blob.appendSSHString(Data(algorithm.utf8))
        switch key {
        case .secureEnclave(let k):
            blob.appendSSHString(Data("nistp256".utf8))
            blob.appendSSHString(k.publicKey.x963Representation)
        case .p256(let k):
            blob.appendSSHString(Data("nistp256".utf8))
            blob.appendSSHString(k.publicKey.x963Representation)
        case .ed25519(let k):
            blob.appendSSHString(k.publicKey.rawRepresentation)
        }
        return blob
    }

    /// The key's base64 blob, the field authorized_keys matches on.
    public var keyBlob: String { publicKeyBlob.base64EncodedString() }

    /// The line for ~/.ssh/authorized_keys: "<algorithm> <base64 key> <comment>".
    public var authorizedKeysLine: String {
        let line = "\(algorithm) \(keyBlob)"
        return comment.isEmpty ? line : "\(line) \(comment)"
    }

    /// OpenSSH's fingerprint format: "SHA256:" + unpadded base64 of the SHA-256 of the key blob.
    public var fingerprint: String {
        "SHA256:" + Data(SHA256.hash(data: publicKeyBlob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
    }

    /// Signs `data` as SSH's algorithm for the key does (P-256 over its SHA-256), returning the raw signature: P-256's
    /// r and s, 32 bytes each, or Ed25519's 64 bytes. A Secure Enclave key that asks for its owner fails without the
    /// context it was loaded with.
    public func sign(_ data: Data) throws -> Data {
        switch key {
        case .secureEnclave(let k): try k.signature(for: data).rawRepresentation
        case .p256(let k): try k.signature(for: data).rawRepresentation
        case .ed25519(let k): try k.signature(for: data)
        }
    }

    /// A P-256 key that lives only in memory (tests).
    public static func ephemeralP256(comment: String = "") -> DeviceIdentity {
        DeviceIdentity(kind: .secureEnclaveP256, key: .p256(P256.Signing.PrivateKey()), comment: comment)
    }

    /// An Ed25519 key that lives only in memory (tests).
    public static func ephemeralEd25519(comment: String = "") -> DeviceIdentity {
        DeviceIdentity(kind: .ed25519, key: .ed25519(Curve25519.Signing.PrivateKey()), comment: comment)
    }
}

extension Data {
    /// Appends an SSH string: a 4-byte big-endian length, then the bytes.
    mutating func appendSSHString(_ bytes: Data) {
        var length = UInt32(bytes.count).bigEndian
        Swift.withUnsafeBytes(of: &length) { append(contentsOf: $0) }
        append(bytes)
    }
}

/// Loads this device's key from the Keychain, creating it on first use.
public struct KeychainIdentityStore: Sendable {
    public static let service = "ai.calidalab.sdterm.identity"
    public static let account = "device-key"
    public static let listingAccount = "listing-key"

    private struct Record: Codable {
        var kind: DeviceIdentity.Kind
        var key: Data
        var asksForOwner: Bool?
        /// The public key blobs of the keys this one replaced.
        var retired: [String]?
        /// When this key was made, and when each retired one was replaced (nil in a record from before).
        var made: Date?
        var replaced: [String: Date]?
    }

    public let comment: String
    /// The Keychain account: the device key's, or the listing key's.
    public let account: String
    /// The Keychain service: `service`, or another's, apart from it (the app's demo, which records the website's
    /// pictures with keys of its own).
    public let keychainService: String
    /// Whether the key asks for its owner where the device can ask: the device key does, the listing key never, nor a
    /// key of another service.
    private let asks: Bool

    /// The device key's store.
    public init(comment: String) {
        self.init(comment: comment, account: Self.account, service: Self.service, asks: true)
    }

    /// A device key of another service, apart from the user's, which never asks for the owner.
    public init(comment: String, service: String) {
        self.init(comment: comment, account: Self.account, service: service, asks: false)
    }

    private init(comment: String, account: String, service: String, asks: Bool) {
        self.comment = comment
        self.account = account
        keychainService = service
        self.asks = asks
    }

    /// The listing key's store: a key that signs with no one asked, which hosts take only to list their keepers; of
    /// `service` when given, else the user's.
    public static func listing(comment: String, service: String? = nil) -> KeychainIdentityStore {
        KeychainIdentityStore(comment: comment, account: listingAccount, service: service ?? Self.service, asks: false)
    }

    /// The device's key, made on first use, and made anew when the owner can now be asked and the key does not ask.
    /// `authenticationContext`: a context in which the owner was asked (LAContext.evaluatePolicy), which the key signs
    /// with; without it a key that asks would ask again at its first signature. Its public half needs none.
    public func loadOrCreate(authenticationContext: LAContext? = nil) throws -> DeviceIdentity {
        var record: Record
        if let (data, created) = try read() {
            record = try JSONDecoder().decode(Record.self, from: data)
            if asks && Self.shouldReplace(record) {
                let old = try Self.identity(record, comment: "", context: nil).keyBlob
                let replaced = (record.replaced ?? [:]).merging([old: .now]) { _, now in now }
                record = try Self.makeRecord(retired: (record.retired ?? []) + [old], asks: true)
                record.replaced = replaced
                try update(try JSONEncoder().encode(record))
            } else if record.made == nil, let created {
                record.made = created
                try update(try JSONEncoder().encode(record))
            }
        } else {
            record = try Self.makeRecord(retired: [], asks: asks)
            try write(try JSONEncoder().encode(record))
        }
        return try Self.identity(record, comment: comment, context: authenticationContext)
    }

    /// Replaces the key with a new one, for a device whose keys were revoked (06-SYNC.md §1): the old one's private
    /// half is written over, and its public half joins `retired`, so putting the new key on a host takes the old one
    /// out.
    public func replace() throws -> DeviceIdentity {
        guard let (data, _) = try read() else { return try loadOrCreate() }
        let record = try JSONDecoder().decode(Record.self, from: data)
        let old = try Self.identity(record, comment: "", context: nil).keyBlob
        var made = try Self.makeRecord(retired: (record.retired ?? []) + [old], asks: asks)
        made.replaced = (record.replaced ?? [:]).merging([old: .now]) { _, now in now }
        try update(try JSONEncoder().encode(made))
        return try Self.identity(made, comment: comment, context: nil)
    }

    /// Whether the owner can be asked on this device: it has a passcode (or a Mac its login password). Never in the iOS
    /// Simulator: it says the owner can be asked, but a Secure Enclave key made to ask fails there ("This call is not
    /// supported on iOS Simulator", LocalAuthentication -1020), and the app had no device key at all (2026-10-29).
    public static var ownerCanBeAsked: Bool {
        #if targetEnvironment(simulator)
        false
        #else
        LAContext().canEvaluatePolicy(.deviceOwnerAuthentication, error: nil)
        #endif
    }

    /// A Secure Enclave key that does not ask on a device where the owner can now be asked — or one that asks on a
    /// device where the owner no longer can (its passcode was turned off), which could never sign again.
    private static func shouldReplace(_ record: Record) -> Bool {
        record.kind == .secureEnclaveP256 && SecureEnclave.isAvailable && (record.asksForOwner == true) != ownerCanBeAsked
    }

    /// Deletes the key. The next `loadOrCreate` makes a new one, which every host has to be told about again.
    public func delete() throws {
        let status = SecItemDelete(baseQuery() as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    /// A new key: one that asks for its owner when `asks` and the device can ask.
    private static func makeRecord(retired: [String], asks wanted: Bool) throws -> Record {
        if SecureEnclave.isAvailable {
            // User presence: Face ID or Touch ID, else the device's password. It cannot be asked on a device without
            // a passcode; that device's key is made without it and replaced once a passcode is set.
            let asks = wanted && ownerCanBeAsked
            var error: Unmanaged<CFError>?
            guard let access = SecAccessControlCreateWithFlags(nil, kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
                                                               asks ? [.privateKeyUsage, .userPresence] : .privateKeyUsage,
                                                               &error) else {
                throw error!.takeRetainedValue() as any Error
            }
            let key = try SecureEnclave.P256.Signing.PrivateKey(accessControl: access)
            return Record(kind: .secureEnclaveP256, key: key.dataRepresentation, asksForOwner: asks,
                          retired: retired.isEmpty ? nil : retired, made: .now)
        }
        return Record(kind: .ed25519, key: Curve25519.Signing.PrivateKey().rawRepresentation,
                      retired: retired.isEmpty ? nil : retired, made: .now)
    }

    private static func identity(_ record: Record, comment: String, context: LAContext?) throws -> DeviceIdentity {
        let key: DeviceIdentity.Key = switch record.kind {
        case .secureEnclaveP256:
            .secureEnclave(try SecureEnclave.P256.Signing.PrivateKey(dataRepresentation: record.key,
                                                                      authenticationContext: context))
        case .ed25519:
            .ed25519(try Curve25519.Signing.PrivateKey(rawRepresentation: record.key))
        }
        return DeviceIdentity(kind: record.kind, key: key, comment: comment, asksForOwner: record.asksForOwner == true,
                              retired: record.retired ?? [], made: record.made, replaced: record.replaced ?? [:])
    }

    private func baseQuery() -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
        #if os(iOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    /// The stored record, and when its Keychain item was created.
    private func read() throws -> (Data, Date?)? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let item = result as? [String: Any], let data = item[kSecValueData as String] as? Data else { return nil }
            return (data, item[kSecAttrCreationDate as String] as? Date)
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    /// Replaces the stored record (a new key in place of the old).
    private func update(_ data: Data) throws {
        let status = SecItemUpdate(baseQuery() as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private func write(_ data: Data) throws {
        var item = baseQuery()
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrLabel as String] = account == Self.account ? "sdTerm device key" : "sdTerm listing key"
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }
}

public struct KeychainError: Error, CustomStringConvertible {
    public let status: OSStatus
    public var description: String {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "Keychain error \(status): \(message)"
    }
}
