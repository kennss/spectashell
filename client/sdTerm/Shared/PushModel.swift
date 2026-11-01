//
//  @file        PushModel.swift
//  @description Notifications from hosts in the app (Docs/design/08-PUSH.md): this device's switch (Notify This
//               Device), its seal key published in its record in the host book, the APNs token and the relay's
//               challenge handed to the registration (Push's PushDevice); every host the device reaches given a file for
//               each of the user's receiving devices, recorded in the book (PushHostFiles); the host keys recorded for
//               this device followed — given to the relay, named for the extension; the user's rules; a lost device's
//               registration withdrawn from another.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-11-01
//
//  A messenger's model (§2, Kennt 2026-10-30): every host with a keeper sends — the Mac's own shells among them — to
//  every device of the user's that receives — the Mac among them — by one set of rules. Nothing is turned on host by
//  host: whichever device reaches a host writes what every receiving device needs there.
//
//  Which hosts: the user's own — a team's host (07-TEAMS.md §1), whose login may be another person's, gets no file. The
//  Mac's own machine is written for when the book holds exactly one saved host seen to be this machine with this user
//  (`thisMacHost`): the host other devices open its shells by.
//
//  A host's command (`spectashell-keeper push …`) runs over the user's own login, as the core's other commands on a
//  host do — on the Mac's own machine, the app's own program; its login may ask for Face ID or a password, as a pane's
//  does. It runs only when the book's records say a file is not what it should be (its digest), so reaching a host
//  again asks nothing of it.
//
//  The environment is APNs's for this build: a Debug build is signed for development (sandbox); every other build
//  (TestFlight, the App Store, the Mac's Developer ID) for production. An App Store build carries no profile to read it
//  from (§3.1).
//

import Foundation
import Hosts
import Observation
import Push
import SDCoreBridge
import TerminalKit
#if os(iOS)
import UIKit
#else
import AppKit
#endif
import UserNotifications

@MainActor @Observable
final class PushModel {
    /// The relay of Calida Lab's (§7).
    static let relay = URL(string: "https://push.calidalab.ai")!
    static let environment: String = {
        #if DEBUG
        "sandbox"
        #else
        "production"
        #endif
    }()

    let device: PushDevice
    /// Hosts whose files could not be written when last reached, by the saved host's id: why, for Settings.
    private(set) var failures: [String: String] = [:]
    /// Why the system does not let SpectaShell show notifications, for Settings; nil when it does.
    private(set) var notAllowed: String?

    @ObservationIgnored private let session: TerminalSession
    @ObservationIgnored private let connect: ConnectModel
    /// Hosts being written now, by the saved host's id.
    @ObservationIgnored private var working: Set<String> = []
    /// When the relay was last asked about this device: at most every `checkEvery`.
    @ObservationIgnored private var checked = Date.distantPast
    @ObservationIgnored private let checkEvery: TimeInterval = 600

    init(session: TerminalSession, connect: ConnectModel) {
        self.session = session
        self.connect = connect
        let group = Bundle.main.object(forInfoDictionaryKey: "SpectaShellPushGroup") as? String
        let secrets = PushKeychain(ownGroup: nil, sharedGroup: group)
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
        device = PushDevice(relay: PushRelay(base: Self.relay, userAgent: "SpectaShell/\(build)"), secrets: secrets,
                            clientID: TerminalSession.deviceID, environment: Self.environment)
        // A key the relay will never take again: its record goes, so the next device to reach that host writes this
        // device's file there with a new key (PushDevice's header; on the Mac's own machine, at once).
        device.onDeadKeys = { [weak self] keys in
            self?.connect.updatePushHostKeys(adding: [], dropping: keys)
        }
    }

    /// The rules, every device's (§3.3).
    var rules: PushRules { connect.book.rules }

    func setRules(_ rules: PushRules) {
        connect.setPushRules(rules)
    }

    /// A saved host's name, by its id.
    func hostTitle(_ ref: String) -> String? {
        connect.book.hosts.first { $0.id.uuidString == ref }?.title
    }

    /// Whether this device receives, and whether its registration still waits for Apple's challenge.
    var receives: Bool { device.enabled }
    var waitingForApple: Bool { device.enabled && !device.active }

    /// At launch: this device's record says whether it receives, the hosts recorded for it are followed, and the APNs
    /// token is asked for.
    func start() {
        // The demo sends and receives no notification (DemoMode).
        guard !DemoMode.isOn else { return }
        if device.enabled { Task { await askToNotify() } }
        publish()
        bookChanged()
        registerForToken()
    }

    // MARK: The device

    /// Notify This Device: on asks the user to allow notifications, makes the seal key and publishes it, and asks for
    /// the APNs token, which registers; off withdraws the registration and publishes no seal key (§8).
    func setEnabled(_ on: Bool) async {
        if on {
            await askToNotify()
            device.turnOn()
            publish()
            registerForToken()
            bookChanged()
        } else {
            do {
                try await device.turnOff()
            } catch {
                // The relay could not hear it: left on, to try again.
                return
            }
            publish()
        }
    }

    /// Asks the system to let SpectaShell show notifications; what it answers, refused or failed, is kept for Settings
    /// and the log — a device the system does not let notify registers with Apple for iCloud's pushes alone, and the
    /// relay's challenge never reaches it (the Mac, 2026-10-30).
    private func askToNotify() async {
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound, .badge])
            notAllowed = granted ? nil : Self.turnedOff
        } catch let error as UNError where error.code == .notificationsNotAllowed {
            // Turned off for the app in the system's settings (the Mac answers so, where iOS answers false).
            notAllowed = Self.turnedOff
        } catch {
            NSLog("SpectaShell: notifications not allowed: %@", String(describing: error))
            notAllowed = "The system refused SpectaShell's notifications: \(error.localizedDescription)"
        }
    }

    /// What Settings says when the user turned SpectaShell's notifications off in the system's settings.
    private static var turnedOff: String {
        #if os(macOS)
        "Notifications are off for SpectaShell. Turn them on in System Settings ▸ Notifications ▸ SpectaShell."
        #else
        "Notifications are off for SpectaShell. Turn them on in Settings ▸ Apps ▸ SpectaShell ▸ Notifications."
        #endif
    }

    /// This device's record publishes its seal key while it receives, none while it does not.
    private func publish() {
        connect.setOwnPushSealKey(device.sealPublicKey)
    }

    /// Asks for the APNs token whenever this device receives (§6) — not only when iCloud sync is on.
    func registerForToken() {
        guard device.enabled else { return }
        #if os(iOS)
        UIApplication.shared.registerForRemoteNotifications()
        #else
        NSApp.registerForRemoteNotifications()
        #endif
    }

    func tokenArrived(_ token: Data) {
        Task { await device.tokenArrived(token) }
    }

    /// A silent push: answers whether it was the relay's challenge, which is then returned.
    func pushArrived(_ userInfo: [AnyHashable: Any]) async -> Bool {
        await device.pushArrived(userInfo)
    }

    // MARK: The book

    /// The book changed, here or on another device: the hosts recorded for this device are followed — their keys
    /// given to the relay, their names kept for the extension — and, on the Mac, its own machine's files are brought
    /// up to date with the receiving devices and the rules.
    func bookChanged() {
        let book = connect.book
        let mine = book.pushHostKeys(for: TerminalSession.deviceID).compactMap { key -> PushDevice.Recorded? in
            guard let host = book.hosts.first(where: { $0.id.uuidString == key.hostRef }),
                  let signPublic = Data(base64Encoded: key.signPublic) else { return nil }
            return PushDevice.Recorded(keyID: key.keyID, signPublic: signPublic, hostRef: key.hostRef, title: host.title)
        }
        Task { await device.follow(mine) }
        #if os(macOS)
        reachedHere()
        #endif
    }

    /// Hosts left the book here: their records go with them, and the receiving devices take their keys off the relay.
    func hostsRemoved(_ ids: [UUID]) {
        let refs = Set(ids.map(\.uuidString))
        let gone = connect.book.pushHostKeys.filter { refs.contains($0.hostRef) }.map(\.keyID)
        if !gone.isEmpty { connect.updatePushHostKeys(adding: [], dropping: gone) }
    }

    // MARK: Hosts

    /// A shell of `host` opened at `destination`: its files say what they should for every receiving device (§3.2),
    /// and the relay is asked, now and then, whether it still has this device's registration and its hosts' keys
    /// (§5.1) — the connection is open, so nothing is asked of the user that the shell did not ask.
    func reached(_ host: SavedHost, at destination: SCDestination) {
        bringUpToDate(host, run: runner(destination))
        if device.enabled, Date().timeIntervalSince(checked) > checkEvery {
            checked = Date()
            Task { await device.check() }
        }
    }

    #if os(macOS)
    /// The Mac's own machine: its keepers' files, written by the app's own program, under the saved host other devices
    /// open its shells by.
    func reachedHere() {
        guard let host = thisMacHost else { return }
        bringUpToDate(host, run: runner(nil))
    }

    /// The one saved host seen to be this Mac with this Mac's user; nil when there is none, or more than one.
    var thisMacHost: SavedHost? {
        guard !connect.thisMachine.isEmpty else { return nil }
        let user = ConnectModel.loginUser("")
        let mine = connect.book.hosts.filter {
            $0.machine == connect.thisMachine && ConnectModel.loginUser($0.user) == user && connect.book.team(of: $0) == nil
        }
        return mine.count == 1 ? mine[0] : nil
    }
    #endif

    /// Writes what `host` lacks — a file for each receiving device whose record does not say it is current — removes
    /// the files of devices that no longer receive, and records what was written; a file that could not be written
    /// keeps the records it had.
    private func bringUpToDate(_ host: SavedHost, run: @escaping PushDevice.Run) {
        let book = connect.book
        let ref = host.id.uuidString
        guard book.team(of: host) == nil, !working.contains(ref) else { return }
        let receivers = book.pushReceivers.map { PushHostFiles.Receiver(deviceID: $0.deviceID, sealKey: $0.pushSealKey) }
        let recorded = book.pushHostKeys(on: ref).map {
            PushHostFiles.Recorded(deviceID: $0.deviceID, keyID: $0.keyID, digest: $0.digest)
        }
        let owners = owners, events = events
        let digests = Dictionary(uniqueKeysWithValues: receivers.map {
            ($0.deviceID, PushHostFiles.digest(relay: Self.relay, receiver: $0, hostRef: ref, owners: owners,
                                               events: events))
        })
        let plan = PushHostFiles.plan(recorded: recorded, receivers: receivers, digests: digests)
        guard !plan.isEmpty else { return }
        working.insert(ref)
        Task {
            defer { working.remove(ref) }
            var added: [PushHostKey] = []
            var failed: Set<String> = []
            var problem: String?
            for receiver in plan.write {
                do {
                    let written = try await PushHostFiles.write(hostRef: ref, relay: Self.relay, receiver: receiver,
                                                                owners: owners, events: events,
                                                                newKey: plan.newKey.contains(receiver.deviceID),
                                                                run: run)
                    added.append(PushHostKey(keyID: written.keyID, signPublic: written.signPublic.base64EncodedString(),
                                             deviceID: written.deviceID, hostRef: ref, digest: written.digest,
                                             writerID: TerminalSession.deviceID))
                } catch {
                    failed.insert(receiver.deviceID)
                    problem = PushDevice.sentence(error)
                }
            }
            for deviceID in plan.remove {
                // A host whose file could not be removed stops by the relay alone: the device withdrew (§8).
                try? await PushHostFiles.remove(deviceID: deviceID, run: run)
            }
            let dropping = recorded.filter { plan.drop.contains($0.keyID) && !failed.contains($0.deviceID) }.map(\.keyID)
            connect.updatePushHostKeys(adding: added, dropping: dropping)
            failures[ref] = problem
        }
    }

    /// Whether the keeper of `handle`'s pane sends this pane's notifications once the device is away (§4.3): it can
    /// push, and its host holds files for the user's receiving devices.
    func keeperSends(_ handle: TerminalHandle) -> Bool {
        guard handle.keeperPushes else { return false }
        let host: SavedHost?
        if let destination = handle.destination {
            host = connect.savedHost(destination, origin: handle.origin)
        } else {
            #if os(macOS)
            host = thisMacHost
            #else
            host = nil
            #endif
        }
        guard let host else { return false }
        return !connect.book.pushHostKeys(on: host.id.uuidString).isEmpty
    }

    /// The user's own devices, whose presence holds a push back and whose shells notify (§3.2): every device of the
    /// book, this one among them.
    private var owners: [String] {
        Set(connect.book.devices.map(\.deviceID) + [TerminalSession.deviceID]).sorted()
    }

    /// The rules as a host's file writes them.
    private var events: PushEvents {
        let rules = rules
        return PushEvents(blocked: rules.needsYou, done: rules.finished, notify: rules.fromPrograms,
                          commandSeconds: rules.commandSeconds, holdWhileLooking: rules.holdWhileLooking)
    }

    /// Runs a push command on `destination`'s host, or with nil on this Mac.
    private func runner(_ destination: SCDestination?) -> PushDevice.Run {
        { [session] command, args, input in
            let done = await session.pushCommand(on: destination, command, args: args, input: input)
            guard done.error.isEmpty else { throw HostCommandFailed(message: done.error) }
            return done.output
        }
    }

    struct HostCommandFailed: LocalizedError {
        let message: String
        var errorDescription: String? { Sentence.of(message) }
    }

    // MARK: A lost device

    /// Remove from Every Host…: the lost device's registration is withdrawn with the key it synced (§8). Nothing
    /// when it had none.
    func withdrawLost(_ deviceID: String) async {
        _ = try? await device.withdrawLost(clientID: deviceID)
    }

    /// Its file on a host, as its keys are taken off there, and its records there.
    func removeLost(_ deviceID: String, on destination: SCDestination) async {
        _ = try? await runner(destination)("remove", [PushWire.deviceTag(clientID: deviceID)], Data())
        let gone = connect.book.pushHostKeys(for: deviceID)
            .filter { connect.savedHost(destination)?.id.uuidString == $0.hostRef }.map(\.keyID)
        if !gone.isEmpty { connect.updatePushHostKeys(adding: [], dropping: gone) }
    }
}
