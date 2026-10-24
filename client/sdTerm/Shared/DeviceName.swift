//
//  @file        DeviceName.swift
//  @description This device's name in SpectaShell (Settings › This Device): the one keepers are told hold their shells
//               ("on iPad Pro 11-inch (M5)"), the one in the device key's line on hosts, and the one at the sidebar's
//               foot. The user's own, else the device's model (DeviceModels.swift) on the iPad and iPhone, else the
//               Mac's name.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//
//  iPadOS and iOS tell an app only "iPad" or "iPhone" for the device's name (the user's own needs an entitlement Apple
//  grants on request): two iPads were both "iPad" in every list of who holds a shell and in hosts' authorized_keys
//  (2026-10-25). The model tells them apart until the user names them (Kennt chose a name of their own, 2026-10-25).
//  Kept on this device only: each device names itself.
//

import Foundation
import Observation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

@MainActor @Observable
final class DeviceName {
    static let shared = DeviceName()
    static let key = "app.deviceName"

    /// The name the user gave, empty when none: the default stands.
    var custom: String {
        didSet {
            let name = custom.trimmingCharacters(in: .whitespacesAndNewlines)
            if name.isEmpty { UserDefaults.standard.removeObject(forKey: Self.key) } else {
                UserDefaults.standard.set(name, forKey: Self.key)
            }
            for listener in listeners { listener(current) }
        }
    }

    /// Told each new name: TerminalSession, so keepers attached from then on hear it; ConnectModel, for this device's
    /// listing key as the other devices read it.
    @ObservationIgnored private var listeners: [(String) -> Void] = []

    /// Tells `listener` each new name from now on.
    func observe(_ listener: @escaping (String) -> Void) {
        listeners.append(listener)
    }

    private init() {
        custom = UserDefaults.standard.string(forKey: Self.key) ?? ""
    }

    /// The name in use: the user's, else the default.
    var current: String {
        let name = custom.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? Self.defaultName : name
    }

    /// The device's own name: the Mac's as the user named it; the iPad's or iPhone's model ("iPad Pro 11-inch (M5)"),
    /// else what the system says ("iPad").
    static var defaultName: String {
        #if os(macOS)
        Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        #else
        DeviceModels.names[modelIdentifier] ?? UIDevice.current.name
        #endif
    }

    /// The hardware's model identifier ("iPad17,1").
    static var modelIdentifier: String {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { bytes in
            String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
        }
    }
}
