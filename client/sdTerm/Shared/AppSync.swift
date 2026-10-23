//
//  @file        AppSync.swift
//  @description What the app syncs through iCloud and how (Docs/DESIGN.md §6.7): the host book (ConnectModel) and the
//               core's trusted host keys, handed to Sync's CloudSync as its source; another device's changes put back
//               into them; the switch in Settings; and whether this build may reach iCloud at all.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The trusted host keys are the core's (its known_hosts file); the app holds the list the core last sent. A key from
//  another device is sent to the core and counted as trusted at once, until the core's answer to that request
//  (TrustedHostKeys.request_id) shows the file with it — a list the core sent meanwhile, read before the request, would
//  otherwise look like the key forgotten here, and its record would be deleted on every device. Forgetting is the same.
//  Nothing syncs before the core's first list: an empty list would read as every key forgotten.
//
//  Reaching iCloud needs the container in the app's signature: `CKContainer(identifier:)` raises otherwise, and a build
//  can lack it unnoticed (2026-10-23: XcodeGen had emptied the entitlements files, and both apps were signed with the
//  wildcard profile and no iCloud). So `isEntitled` reads the signature: on the Mac the running app's entitlements; on the iPad and iPhone, which
//  have no public way to read them, the profile in the app (embedded.mobileprovision) — a build from the App Store or
//  TestFlight has none, and is always signed with the container.
//
//  Key declared values:
//    containerID   iCloud.ai.calidalab.sdterm, as in both entitlements files.
//    enabledKey    the Settings switch (on unless turned off).
//

import Foundation
import Hosts
import Observation
import SDCoreBridge
import Sync
#if os(macOS)
import Security
#endif

@MainActor @Observable
final class AppSync: SyncSource {
    static let containerID = "iCloud.ai.calidalab.sdterm"
    private static let enabledKey = "sync.enabled"

    /// The engine; nil in a build not signed with iCloud.
    let cloud: CloudSync?
    @ObservationIgnored private let connect: ConnectModel
    @ObservationIgnored private let session: TerminalSession
    /// The core's known_hosts as it last sent it; nil until it first did.
    @ObservationIgnored private var coreKeys: [TrustedKey]?
    /// Keys sent to the core to trust or forget, by request, until its answer shows them.
    @ObservationIgnored private var requests: [UInt64: (trust: [TrustedKey], forget: [TrustedKey])] = [:]
    @ObservationIgnored private var nextRequest: UInt64 = 1

    init(connect: ConnectModel, session: TerminalSession, folder: URL, allowed: Bool = true) {
        self.connect = connect
        self.session = session
        UserDefaults.standard.register(defaults: [Self.enabledKey: true])
        cloud = allowed && Self.isEntitled
            ? CloudSync(containerID: Self.containerID, ledgerURL: folder.appendingPathComponent("sync.plist")) : nil
        connect.onChange = { [weak self] in self?.cloud?.localChanged() }
        session.onTrustedHostKeys = { [weak self] keys, request in self?.coreSent(keys, answering: request) }
    }

    /// The Settings switch.
    var isEnabled: Bool {
        get {
            access(keyPath: \.isEnabled)
            return UserDefaults.standard.bool(forKey: Self.enabledKey)
        }
        set {
            withMutation(keyPath: \.isEnabled) { UserDefaults.standard.set(newValue, forKey: Self.enabledKey) }
            if newValue { startIfReady() } else { cloud?.stop() }
        }
    }

    /// The app came forward (pushes are best effort).
    func cameForward() {
        cloud?.cameForward()
    }

    /// A remote notification: CloudKit's are fetched.
    func receivedPush(_ userInfo: [AnyHashable: Any]) {
        cloud?.receivedPush(userInfo)
    }

    private func startIfReady() {
        guard let cloud, isEnabled, coreKeys != nil else { return }
        cloud.start(self)
    }

    // MARK: The core's keys

    private func coreSent(_ keys: [SCTrustedHostKey], answering request: UInt64) {
        let first = coreKeys == nil
        coreKeys = keys.map { TrustedKey(host: $0.host, key: $0.key) }
        // The core answers in order: an answer covers every request before it.
        if request != 0 { requests = requests.filter { $0.key > request } }
        if first { startIfReady() } else { cloud?.localChanged() }
    }

    /// The keys this device trusts: the core's, with what was asked of it and not yet answered.
    private var trustedKeys: [TrustedKey] {
        var keys = coreKeys ?? []
        for id in requests.keys.sorted() {
            guard let request = requests[id] else { continue }
            keys.removeAll { request.forget.contains($0) }
            keys += request.trust.filter { !keys.contains($0) }
        }
        return keys
    }

    // MARK: SyncSource

    var syncedItems: [SyncedItem] {
        connect.book.hosts.map { .host($0) }
            + connect.book.keepShells.map { .keepShells(host: $0.key, choice: $0.value) }
            + trustedKeys.map { .hostKey($0) }
    }

    func receive(changed: [SyncedItem], removed: [SyncedItem]) {
        var hosts: [SavedHost] = []
        var removedHosts: [UUID] = []
        var choices: [String: KeepChoice?] = [:]
        var trust: [TrustedKey] = []
        var forget: [TrustedKey] = []
        for item in changed {
            switch item {
            case .host(let host): hosts.append(host)
            case .keepShells(let host, let choice): choices[host] = choice
            case .hostKey(let key): trust.append(key)
            }
        }
        for item in removed {
            switch item {
            case .host(let host): removedHosts.append(host.id)
            case .keepShells(let host, _): choices[host] = .some(nil)
            case .hostKey(let key): forget.append(key)
            }
        }
        if !hosts.isEmpty || !removedHosts.isEmpty || !choices.isEmpty {
            connect.receive(hosts: hosts, removing: removedHosts, choices: choices)
        }
        if !trust.isEmpty {
            let id = takeRequest(trust: trust, forget: [])
            session.trustHostKeys(trust.map { key in SCTrustedHostKey.with { $0.host = key.host; $0.key = key.key } },
                                  request: id)
        }
        for key in forget {
            session.forgetHostKey(key.host, key: key.key, request: takeRequest(trust: [], forget: [key]))
        }
    }

    private func takeRequest(trust: [TrustedKey], forget: [TrustedKey]) -> UInt64 {
        let id = nextRequest
        nextRequest += 1
        requests[id] = (trust, forget)
        return id
    }

    // MARK: Entitlement

    /// Whether this build is signed with the iCloud container (see the header).
    static let isEntitled: Bool = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(kCFAllocatorDefault),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString,
                                                         nil)
        else { return false }
        return (value as? [String])?.contains(containerID) ?? false
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else {
            return true   // the App Store's or TestFlight's signature, which always has it
        }
        return profileContainers(url).contains(containerID)
        #endif
    }()

    /// The iCloud containers a provisioning profile grants: its property list sits as text inside the signed file.
    static func profileContainers(_ url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound],
                                                                      format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] ?? []
    }
}
