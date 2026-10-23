//
//  @file        DeviceOwner.swift
//  @description Asking the device's owner before this device's key signs for a connection (Docs/DESIGN.md §4.3): Face
//               ID, Touch ID or Optic ID, else the device's password, through LocalAuthentication.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-22
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDesk/App/DeviceOwner.swift on 2026-10-23. Changed: the owner is asked for each
//  signature SDCore asks for — one per login with the device key — since a shell's connection is not made again
//  silently (a lost one is reconnected by the user).
//
//  The context it returns is handed to the key (KeychainIdentityStore.loadOrCreate), which signs with it without asking
//  again. A device without a passcode cannot ask: then nothing is asked and the key does not ask either
//  (KeychainIdentityStore.ownerCanBeAsked).
//

import Foundation
import LocalAuthentication

enum DeviceOwner {
    /// The owner turned the check down (Cancel, or the app was left).
    struct Declined: Error, CustomStringConvertible {
        var description: String {
            let name = DeviceOwner.checkName
            return "Not connected: \(name == DeviceOwner.password ? "the password check" : name) was cancelled."
        }
    }

    /// Asks the owner, saying the app wants to `reason` ("connect to nas"). nil: the device cannot ask (no passcode).
    /// Throws Declined when the owner cancels, or LocalAuthentication's error when the check fails.
    @MainActor
    static func ask(reason: String) async throws -> LAContext? {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return nil }
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            throw Declined()
        }
        return context
    }

    static let password = "the device's password"

    /// What the device asks with: "Face ID", "Touch ID" or "Optic ID", else "the device's password".
    static var checkName: String {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil) else {
            return password
        }
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return password
        }
    }
}
