//
//  @file        DeviceOwner.swift
//  @description Asking the device's owner before this device's key signs for a connection (Docs/DESIGN.md §4.3): Face
//               ID, Touch ID or Optic ID, else the device's password, through LocalAuthentication.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-22
//  @lastUpdated 2026-10-24
//
//  Taken from SiliconDesk's client/SiliconDesk/App/DeviceOwner.swift on 2026-10-23. Changed: the owner is asked for each
//  signature SDCore asks for — one per login with the device key — since a shell's connection is not made again
//  silently (a lost one is reconnected by the user).
//
//  One check at a time: a signature asked for while a check is on screen waits for it and takes its answer, so one
//  Face ID covers the connections made at that moment. A second LocalAuthentication check started while one is shown
//  fails at once: at launch the restored tabs connect to two hosts together, the second host's check failed while the
//  first was still scanning, and the login went on to a password (the old iPad Pro and the M5 iPad, 2026-10-24).
//
//  The context it returns is handed to the key (KeychainIdentityStore.loadOrCreate), which signs with it without asking
//  again. A device without a passcode cannot ask: then nothing is asked and the key does not ask either
//  (KeychainIdentityStore.ownerCanBeAsked).
//

import Foundation
import LocalAuthentication
import OSLog

enum DeviceOwner {
    /// The owner turned the check down (Cancel, or the app was left).
    struct Declined: Error, CustomStringConvertible {
        var description: String {
            let name = DeviceOwner.checkName
            return "Not connected: \(name == DeviceOwner.password ? "the password check" : name) was cancelled."
        }
    }

    /// The check on screen, which the signatures asked for meanwhile share.
    @MainActor private static let check = SharedCheck<Approval>()

    /// A check's answer. The context is made, evaluated and handed to the key on the main actor only; the box carries it
    /// through the Task the waiting callers share, which needs a Sendable result.
    private struct Approval: @unchecked Sendable {
        let context: LAContext?
    }

    /// Asks the owner, saying the app wants to `reason` ("connect to nas"), or takes the answer of the check on screen.
    /// nil: the device cannot ask (no passcode). Throws Declined when the owner cancels, or LocalAuthentication's error
    /// when the check fails.
    @MainActor
    static func ask(reason: String) async throws -> LAContext? {
        try await check.run { Approval(context: try await evaluate(reason: reason)) }.context
    }

    @MainActor
    private static func evaluate(reason: String) async throws -> LAContext? {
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

/// Work that whoever asks while it runs shares: the first caller starts it, the others wait for its result, and the next
/// caller after it ended starts it again.
@MainActor
final class SharedCheck<Value: Sendable> {
    private static var log: Logger { Logger(subsystem: Bundle.main.bundleIdentifier ?? "sdTerm", category: "owner") }
    private var running: Task<Value, any Error>?
    /// How many callers took a running check's result rather than starting one (what the tests wait on).
    private(set) var joined = 0

    func run(_ work: @escaping @MainActor () async throws -> Value) async throws -> Value {
        if let running {
            joined += 1
            Self.log.notice("a check on screen is shared")
            return try await running.value
        }
        let task = Task { @MainActor in try await work() }
        running = task
        defer { if running == task { running = nil } }
        return try await task.value
    }
}
