//
//  @file        DeviceOwner.swift
//  @description Asking the device's owner before this device's key signs for a connection (Docs/design/01-DESIGN.md
//               §4.3): Face ID, Touch ID or Optic ID, else the device's password, through LocalAuthentication.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-22
//  @lastUpdated 2026-11-27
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
//  A host the agent is forwarded to asking for the device key's signature (askAlone, 02-CONNECTIONS.md §2) gets a check
//  of its own: never shared with a login's, or a login's with it. Shared, a request the host timed with the user's own
//  login would be signed on the user's answer to "connect to nas", never shown (a review of 2026-10-29). It waits for
//  the check on screen to end, and a login asked meanwhile waits for it, since LocalAuthentication shows one at a time.
//
//  The owner is not asked while the app is in the background, where iOS shows no check: LocalAuthentication refuses
//  (LAError.notInteractive, "Caller is not running foreground") after about five seconds, with nothing on screen. An
//  iPhone locked with a keeper's pane open was woken by a network change and connected again by itself, and each attempt
//  failed so (2026-11-27). Such an attempt throws NotInFront — at once in the background, or when LocalAuthentication
//  refuses so — which SDCore takes as a reason to wait for the app to come forward (Docs/design/02-CONNECTIONS.md §4).
//
//  The context it returns is handed to the key (KeychainIdentityStore.loadOrCreate), which signs with it without asking
//  again. A device without a passcode cannot ask: then nothing is asked and the key does not ask either
//  (KeychainIdentityStore.ownerCanBeAsked).
//

import Foundation
import Identity
import LocalAuthentication
import OSLog
#if os(iOS)
import UIKit
#endif

enum DeviceOwner {
    /// The owner turned the check down (Cancel, or the app was left).
    struct Declined: Error, CustomStringConvertible {
        var description: String {
            let name = DeviceOwner.checkName
            return "Not connected: \(name == DeviceOwner.password ? "the password check" : name) was cancelled."
        }
    }

    /// The owner could not be asked: the app is not in front, and iOS shows Face ID and the device's password only over an
    /// app in front.
    struct NotInFront: Error, CustomStringConvertible {
        var description: String { "Not connected: \(AppName.shown) was not in front to ask for \(DeviceOwner.checkName)." }
    }

    /// The check on screen, which the signatures asked for meanwhile share.
    @MainActor private static let check = SharedCheck<Approval>()

    /// A check's answer. The context is made, evaluated and handed to the key on the main actor only; the box carries it
    /// through the Task the waiting callers share, which needs a Sendable result.
    private struct Approval: @unchecked Sendable {
        let context: LAContext?
    }

    /// Asks the owner, saying the app wants to `reason` ("connect to nas"), or takes the answer of the check on screen.
    /// nil: the device cannot ask (no passcode). Throws Declined when the owner cancels, NotInFront when the app is not in
    /// front to ask, or LocalAuthentication's error when the check fails.
    @MainActor
    static func ask(reason: String) async throws -> LAContext? {
        try await check.run { Approval(context: try await evaluate(reason: reason)) }.context
    }

    /// Asks the owner on a check of its own, after the one on screen, saying the app wants to `reason` ("let gpu-box
    /// log in as kennt on another host with this device's key"): no other caller shares it, and it shares none.
    @MainActor
    static func askAlone(reason: String) async throws -> LAContext? {
        try await check.run(alone: true) { Approval(context: try await evaluate(reason: reason)) }.context
    }

    @MainActor
    private static func evaluate(reason: String) async throws -> LAContext? {
        // The key's rule, so the two never disagree: a key made not to ask is signed with unasked (the iOS Simulator).
        guard KeychainIdentityStore.ownerCanBeAsked else { return nil }
        #if os(iOS)
        // Only the background is refused here: an app merely inactive (a Face ID sheet just dismissed, Control Centre
        // pulled down) is asked, and LocalAuthentication shows the check once it is active.
        guard UIApplication.shared.applicationState != .background else { throw NotInFront() }
        #endif
        let context = LAContext()
        do {
            try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch let error as LAError where [.userCancel, .appCancel, .systemCancel].contains(error.code) {
            throw Declined()
        } catch let error as LAError where error.code == .notInteractive {
            // Asked as the app left the front, or before it was back.
            throw NotInFront()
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
/// caller after it ended starts it again. A caller `alone` shares no one's: it waits for the work running to end and
/// starts its own, which no caller shares either; one at a time runs.
@MainActor
final class SharedCheck<Value: Sendable> {
    private static var log: Logger { Logger(subsystem: Bundle.main.bundleIdentifier ?? "sdTerm", category: "owner") }
    /// The work running, and whether callers may share it. Cleared by the work itself as it ends, before any caller
    /// waiting on it resumes, so a caller waiting for it never finds it again.
    private var running: (id: UUID, task: Task<Value, any Error>, shared: Bool)?
    /// How many callers took a running check's result rather than starting one, and how many waited for one to end to
    /// start their own (what the tests wait on).
    private(set) var joined = 0
    private(set) var waited = 0

    func run(alone: Bool = false, _ work: @escaping @MainActor () async throws -> Value) async throws -> Value {
        while let current = running {
            if !alone && current.shared {
                joined += 1
                Self.log.notice("a check on screen is shared")
                return try await current.task.value
            }
            waited += 1
            _ = try? await current.task.value
        }
        let id = UUID()
        let task = Task { @MainActor in
            defer { if running?.id == id { running = nil } }
            return try await work()
        }
        running = (id, task, !alone)
        return try await task.value
    }
}
