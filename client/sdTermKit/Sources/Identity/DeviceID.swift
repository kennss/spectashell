//
//  @file        DeviceID.swift
//  @description This device's own id (TerminalSession.deviceID), kept in the Keychain beside its keys, so it lives as long
//               as they do: an app installed again keeps both, where it kept its keys and made a new id.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-27
//  @lastUpdated 2026-11-27
//
//  Why: the id lived in the app's defaults until 2026-11-27. An app deleted and installed again loses its defaults but
//  keeps its Keychain items, so it came back with the same keys under a new id, and the host book had one device as two
//  records: Kennt's iPad Pro (M5) was approved under its old id and waiting under its new one, and Who May Log In… listed
//  it both offered and not (Docs/design/06-SYNC.md §1).
//
//  Storage: a generic-password item of the identity's service (`KeychainIdentityStore.service`, or the demo's), account
//  `device-id`, holding the id as UTF-8; AfterFirstUnlockThisDeviceOnly and never synchronized, as the keys are — two
//  devices must never share an id. The data protection keychain on iOS, the login keychain on the Mac, as the keys'.
//
//  `resolve` is the choice, apart from the Keychain so it can be tested: the Keychain's id; else the defaults' one, which
//  a device updated from a build before has and its shells and records carry; else a new one. A Keychain that cannot be
//  read (before the device's first unlock) is not written: the defaults' id is used for this run, or a new one there.
//

import Foundation
import Security

public enum DeviceID {
    public static let account = "device-id"

    /// The id to use, from what the Keychain holds (`kept`, nil for nothing; `readable` false when it could not be
    /// read) and what the defaults hold, and whether it goes into the Keychain and into the defaults.
    public static func resolve(kept: String?, readable: Bool, defaults: String?,
                               make: () -> String) -> (id: String, keep: Bool, setDefaults: Bool) {
        if let kept, !kept.isEmpty { return (kept, false, kept != defaults) }
        let id = defaults.flatMap { $0.isEmpty ? nil : $0 } ?? make()
        return (id, readable, id != defaults)
    }

    /// This device's id, from the Keychain under `service`, else `defaults`' key `defaultsKey`, else made now; kept
    /// in both.
    public static func load(service: String, defaults: UserDefaults, defaultsKey: String) -> String {
        let read = Self.read(service: service)
        let choice = resolve(kept: read.id, readable: read.readable, defaults: defaults.string(forKey: defaultsKey),
                             make: { UUID().uuidString })
        if choice.keep { write(choice.id, service: service) }
        // The defaults keep it too, for a build before this one run on the same device.
        if choice.setDefaults { defaults.set(choice.id, forKey: defaultsKey) }
        return choice.id
    }

    private static func query(service: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        #if os(iOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    private static func read(service: String) -> (id: String?, readable: Bool) {
        var query = query(service: service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        switch SecItemCopyMatching(query as CFDictionary, &result) {
        case errSecSuccess:
            return ((result as? Data).flatMap { String(data: $0, encoding: .utf8) }, true)
        case errSecItemNotFound:
            return (nil, true)
        default:
            return (nil, false)
        }
    }

    private static func write(_ id: String, service: String) {
        var item = query(service: service)
        item[kSecValueData as String] = Data(id.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        item[kSecAttrLabel as String] = "sdTerm device id"
        _ = SecItemAdd(item as CFDictionary, nil)
    }
}
