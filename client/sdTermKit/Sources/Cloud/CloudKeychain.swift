//
//  @file        CloudKeychain.swift
//  @description A cloud inventory's credentials in the Keychain (Docs/design/06-SYNC.md §2): one generic-password item
//               per inventory, synced to the user's other devices by iCloud Keychain when the user leaves that on.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  Kept in the data-protection keychain on the Mac as on the iPad (kSecUseDataProtectionKeychain): only it syncs
//  through iCloud Keychain, and the Mac app's provisioning profile gives it the application identifier it needs
//  (8677QL77VJ.ai.calidalab.sdterm, the iPad's too, so both reach the same items). The device key stays in the login
//  keychain (DeviceIdentity.swift), unsynced.
//
//  Key declared values:
//    service   ai.calidalab.sdterm.cloud; the account is the inventory's id.
//    The item's data is CloudCredentials as JSON. Readable after the first unlock, so a listing can run while the
//    screen is locked; a synced item cannot be ThisDeviceOnly, an unsynced one is.
//    Every read and delete asks for synced and unsynced items alike (kSecAttrSynchronizableAny): an item's being
//    synced is part of what finds it otherwise.
//

import Foundation
import Security

/// Where an inventory's credentials are kept.
public protocol CloudCredentialStore: Sendable {
    func credentials(for inventory: UUID) throws -> CloudCredentials?
    /// Whether the inventory's credentials are synced to the user's other devices; nil when there are none.
    func isSynced(_ inventory: UUID) throws -> Bool?
    func save(_ credentials: CloudCredentials, for inventory: UUID, synced: Bool) throws
    func remove(for inventory: UUID) throws
}

public struct CloudKeychain: CloudCredentialStore {
    public static let service = "ai.calidalab.sdterm.cloud"

    public init() {}

    public func credentials(for inventory: UUID) throws -> CloudCredentials? {
        guard let item = try read(inventory), let data = item[kSecValueData as String] as? Data else { return nil }
        return try JSONDecoder().decode(CloudCredentials.self, from: data)
    }

    public func isSynced(_ inventory: UUID) throws -> Bool? {
        guard let item = try read(inventory) else { return nil }
        return (item[kSecAttrSynchronizable as String] as? Bool) ?? false
    }

    public func save(_ credentials: CloudCredentials, for inventory: UUID, synced: Bool) throws {
        try remove(for: inventory)
        var item = query(inventory)
        item[kSecAttrSynchronizable as String] = synced
        item[kSecAttrAccessible as String] = synced ? kSecAttrAccessibleAfterFirstUnlock
            : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrLabel as String] = "SpectaShell cloud credentials"
        item[kSecValueData as String] = try JSONEncoder().encode(credentials)
        let status = SecItemAdd(item as CFDictionary, nil)
        guard status == errSecSuccess else { throw CloudKeychainError(status: status) }
    }

    public func remove(for inventory: UUID) throws {
        var query = query(inventory)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw CloudKeychainError(status: status) }
    }

    private func read(_ inventory: UUID) throws -> [String: Any]? {
        var query = query(inventory)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        query[kSecReturnData as String] = true
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? [String: Any]
        case errSecItemNotFound: return nil
        default: throw CloudKeychainError(status: status)
        }
    }

    private func query(_ inventory: UUID) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: Self.service,
            kSecAttrAccount as String: inventory.uuidString,
            kSecUseDataProtectionKeychain as String: true,
        ]
    }
}

public struct CloudKeychainError: Error, CustomStringConvertible {
    public let status: OSStatus
    public var description: String {
        let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
        return "Keychain error \(status): \(message)"
    }
}
