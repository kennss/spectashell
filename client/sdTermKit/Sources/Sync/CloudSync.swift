//
//  @file        CloudSync.swift
//  @description Syncs what the app holds (SyncSource: hosts, choices, trusted host keys) with the user's other devices
//               through CloudKit's private database, on CKSyncEngine (Docs/DESIGN.md §6.7): sends what differs from the
//               ledger, takes what other devices sent, settles what the server answers, and reads the whole zone at
//               launch to catch up on what the engine would not fetch.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Lessons from SpectaBooks and SpectaKool (their ReadingSyncEngine and SchoolSync, 2026-09 and 2026-10), kept here:
//    - Every fetch and send runs in a detached task. A `Task { }` started while a delegate event is handled is, to
//      CloudKit, still inside it, and its `sendChanges()` traps: "BUG IN CLIENT OF CLOUDKIT: Cannot await a call into
//      CKSyncEngine from within a delegate callback".
//    - A send under way is never cancelled (its CloudKit operation would be, CKError 20); a change meanwhile asks for
//      another send when it ends.
//    - A record is built on the server's system fields (the ledger keeps them), or every save after the first fails as
//      "already exists"; a record the server lost though its tag was kept is sent again as new.
//    - A change with nothing left to send is taken off the engine's list, or it is asked for in every batch forever.
//    - Another device's change arrives as a silent push, which the app registers for itself (`receivedPush`); pushes
//      are best effort.
//    - `fetchChanges()` does nothing unless a push told the engine its database moved (SpectaKool, 2026-10-08: "no zone
//      IDs needing to be fetched, not fetching changes", also when asked for the zone): a Mac that was closed while the
//      iPad sent never fetched on four launches. So at launch, at Sync Now, and when the app comes forward after
//      `catchUpInterval`, the whole zone is read and weighed against the ledger (`catchUp`) — a few dozen small records.
//    - Not being signed in to iCloud is the account's state, shown as such, not an error.
//
//  `CKContainer(identifier:)` raises when the container is not in the app's entitlements, so the app starts this only
//  in a build signed with it.
//
//  Key declared values:
//    sendDelay        quiet after the last change before sending (1 s): a host edited field by field goes as one.
//    catchUpInterval  how long after the last read of the whole zone coming forward reads it again (5 min).
//    batchRecords     records in one request (CloudKit takes 400).
//

import CloudKit
import Foundation
import os

/// What syncs, as the app holds it.
@MainActor
public protocol SyncSource: AnyObject {
    /// Everything this device holds that syncs, now.
    var syncedItems: [SyncedItem] { get }
    /// Another device's changes: items added or changed there, and items removed there.
    func receive(changed: [SyncedItem], removed: [SyncedItem])
}

@MainActor @Observable
public final class CloudSync {
    public enum Phase: Equatable, Sendable {
        /// Not started: switched off, or a build without iCloud.
        case off
        /// No iCloud account on this device, or it is restricted.
        case noAccount
        case working
        case upToDate
        /// Something failed; the sentence says what, for Settings.
        case problem(String)
    }

    public private(set) var phase: Phase = .off
    /// The last exchange with iCloud that had no failure in it.
    public private(set) var lastSynced: Date?

    static let sendDelay: Duration = .seconds(1)
    static let catchUpInterval: TimeInterval = 5 * 60
    static let batchRecords = 300

    public let containerID: String
    @ObservationIgnored private let store: SyncLedgerStore
    @ObservationIgnored private var ledger: SyncLedger
    @ObservationIgnored private weak var source: SyncSource?
    @ObservationIgnored private var container: CKContainer?
    @ObservationIgnored private var engine: CKSyncEngine?
    @ObservationIgnored private var delegate: Delegate?
    /// Items in the batch under way, by record name, until the server answers.
    @ObservationIgnored private var inFlight: [String: SyncedItem] = [:]
    /// The wait before the next send — cancelled by every change; never a send itself.
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var sendAgain = false
    @ObservationIgnored private var catchingUp = false
    @ObservationIgnored private var lastCatchUp: Date?
    /// Something failed in the exchange under way: "last synced" stays where it was.
    @ObservationIgnored private var exchangeFailed = false

    private static let log = Logger(subsystem: "ai.calidalab.sdterm", category: "sync")

    public init(containerID: String, ledgerURL: URL) {
        self.containerID = containerID
        store = SyncLedgerStore(url: ledgerURL)
        ledger = store.load()
    }

    // MARK: - Running

    /// Starts syncing `source`. Safe to call more than once.
    public func start(_ source: SyncSource) {
        self.source = source
        guard engine == nil else { return }
        phase = .working
        detached { await $0.connect() }
    }

    /// Stops syncing; what was synced stays on the device, and the ledger remembers it for the next start.
    public func stop() {
        sendTask?.cancel()
        sendTask = nil
        sending = false
        sendAgain = false
        engine = nil
        delegate = nil
        container = nil
        inFlight = [:]
        phase = .off
    }

    private func connect() async {
        let container = CKContainer(identifier: containerID)
        self.container = container
        do {
            if try await container.accountStatus() != .available { phase = .noAccount }
        } catch {
            Self.log.error("account status: \(Self.describe(error), privacy: .public)")
        }
        let delegate = Delegate(owner: self)
        self.delegate = delegate
        var state: CKSyncEngine.State.Serialization?
        if let data = ledger.engineState {
            state = try? PropertyListDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
        }
        var configuration = CKSyncEngine.Configuration(database: container.privateCloudDatabase,
                                                       stateSerialization: state, delegate: delegate)
        configuration.automaticallySync = true
        let engine = CKSyncEngine(configuration)
        self.engine = engine
        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncedItem.zoneID))])
        await catchUp()
        await send()
    }

    /// Something this device holds changed: it is sent once changes stop for `sendDelay`.
    public func localChanged() {
        guard engine != nil else { return }
        if sending {
            sendAgain = true
            return
        }
        sendTask?.cancel()
        sendTask = detached { sync in
            try? await Task.sleep(for: Self.sendDelay)
            guard !Task.isCancelled else { return }
            await sync.send()
        }
    }

    /// The app came forward: ask iCloud, and read the whole zone if that was not done for a while.
    public func cameForward() {
        guard engine != nil else { return }
        detached { sync in
            if Date.now.timeIntervalSince(sync.lastCatchUp ?? .distantPast) > Self.catchUpInterval {
                await sync.catchUp()
            } else {
                await sync.fetch()
            }
        }
    }

    /// Sync Now: read the whole zone, then send.
    public func syncNow() {
        guard engine != nil else { return }
        detached { sync in
            await sync.catchUp()
            await sync.send()
        }
    }

    /// A remote notification arrived: true when it is CloudKit saying this container's database moved, which is then
    /// fetched.
    @discardableResult
    public func receivedPush(_ userInfo: [AnyHashable: Any]) -> Bool {
        guard CKNotification(fromRemoteNotificationDictionary: userInfo)?.containerIdentifier == containerID else {
            return false
        }
        detached { await $0.fetch() }
        return true
    }

    /// Runs work that fetches or sends in a task of its own — never one inherited from a delegate callback (header).
    @discardableResult
    private func detached(_ work: @escaping @Sendable @MainActor (CloudSync) async -> Void) -> Task<Void, Never> {
        Task.detached { [weak self] in
            guard let self else { return }
            await work(self)
        }
    }

    private func fetch() async {
        guard let engine else { return }
        do {
            try await engine.fetchChanges()
        } catch {
            failed("fetch", error)
        }
    }

    private func send() async {
        guard let engine, let source else { return }
        if sending {
            sendAgain = true
            return
        }
        sending = true
        defer {
            sending = false
            if sendAgain {
                sendAgain = false
                localChanged()
            }
        }
        let (saves, deletes) = ledger.outgoing(source.syncedItems)
        let pending = Set(engine.state.pendingRecordZoneChanges.map(Self.key))
        var changes: [CKSyncEngine.PendingRecordZoneChange] = []
        for name in saves where !pending.contains("s" + name) { changes.append(.saveRecord(Self.recordID(name))) }
        for name in deletes where !pending.contains("d" + name) { changes.append(.deleteRecord(Self.recordID(name))) }
        if !changes.isEmpty { engine.state.add(pendingRecordZoneChanges: changes) }
        guard !engine.state.pendingRecordZoneChanges.isEmpty || !engine.state.pendingDatabaseChanges.isEmpty else {
            if phase == .working { phase = .upToDate }
            return
        }
        do {
            try await engine.sendChanges()
        } catch {
            if (error as? CKError)?.code == .partialFailure && !Self.isSignedOut(error) {
                exchangeFailed = true   // each record's failure was settled on its own
            } else {
                failed("send", error)
            }
        }
    }

    /// Reads the whole zone and takes what the ledger missed (header).
    private func catchUp() async {
        guard let container, let source, !catchingUp else { return }
        catchingUp = true
        defer { catchingUp = false }
        let before = ledger.changeTags
        var records: [CKRecord] = []
        var token: CKServerChangeToken?
        do {
            while true {
                let changes = try await container.privateCloudDatabase.recordZoneChanges(
                    inZoneWith: SyncedItem.zoneID, since: token)
                for (_, result) in changes.modificationResultsByID {
                    if case .success(let modification) = result { records.append(modification.record) }
                }
                token = changes.changeToken
                if !changes.moreComing { break }
            }
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            // iCloud has nothing (a first launch, or its copy was deleted): this device's items all go.
            if !ledger.entries.isEmpty {
                Self.log.notice("the zone is gone; sending everything again")
                ledger.startOver()
                persist()
            }
            lastCatchUp = .now
            return
        } catch {
            failed("catch up", error)
            return
        }
        lastCatchUp = .now
        let current = Dictionary(source.syncedItems.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        let (incoming, deletions) = ledger.catchUp(records, before: before, current: { current[$0] })
        apply(incoming, deletions)
        if !incoming.isEmpty || !deletions.isEmpty {
            Self.log.notice("caught up: \(incoming.count) changed, \(deletions.count) deleted")
        }
    }

    // MARK: - The engine's questions

    fileprivate func nextBatch(_ context: CKSyncEngine.SendChangesContext,
                               engine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard let source else { return nil }
        let current = Dictionary(source.syncedItems.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var batch: [CKSyncEngine.PendingRecordZoneChange] = []
        var records: [CKRecord.ID: CKRecord] = [:]
        for change in engine.state.pendingRecordZoneChanges where context.options.scope.contains(change) {
            if batch.count >= Self.batchRecords { break }
            switch change {
            case .saveRecord(let id):
                // Built now, from what the device holds; nothing to send when it is gone or iCloud has it already.
                guard let item = current[id.recordName], ledger.entries[id.recordName]?.item != item else {
                    engine.state.remove(pendingRecordZoneChanges: [change])
                    continue
                }
                inFlight[id.recordName] = item
                records[id] = item.record(on: ledger.base(id.recordName))
                batch.append(change)
            case .deleteRecord(let id):
                // Added back since: it is saved instead.
                guard current[id.recordName] == nil else {
                    engine.state.remove(pendingRecordZoneChanges: [change])
                    continue
                }
                batch.append(change)
            @unknown default:
                continue
            }
        }
        guard !batch.isEmpty else { return nil }
        let provided = records
        return await CKSyncEngine.RecordZoneChangeBatch(pendingChanges: batch) { provided[$0] }
    }

    fileprivate func handle(_ event: CKSyncEngine.Event, engine: CKSyncEngine) {
        switch event {
        case .stateUpdate(let update):
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            ledger.engineState = try? encoder.encode(update.stateSerialization)
            persist()

        case .accountChange(let change):
            switch change.changeType {
            case .signIn, .switchAccounts:
                Self.log.notice("iCloud account signed in or switched")
                phase = .working
                startOver(engine)
            case .signOut:
                Self.log.notice("signed out of iCloud")
                phase = .noAccount
                startOver(engine)
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions where deletion.zoneID == SyncedItem.zoneID {
                // iCloud's copy was deleted (Settings › iCloud): this device still has everything, and sends it.
                Self.log.notice("the zone was deleted; sending everything again")
                startOver(engine)
            }

        case .fetchedRecordZoneChanges(let changes):
            guard let source else { return }
            let current = Dictionary(source.syncedItems.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
            let incoming = changes.modifications.map { ledger.receive($0.record, current: current[$0.record.recordID.recordName]) }
            let deletions = changes.deletions.map {
                ledger.receiveDeletion($0.recordID.recordName, current: current[$0.recordID.recordName])
            }
            apply(incoming, deletions)

        case .sentRecordZoneChanges(let sent):
            settle(sent, engine: engine)

        case .sentDatabaseChanges(let sent):
            for failure in sent.failedZoneSaves { failed("making the zone", failure.error) }

        case .didFetchRecordZoneChanges(let finished):
            if let error = finished.error { failed("fetching the zone", error) }

        case .willFetchChanges, .willSendChanges:
            exchangeFailed = false
            if phase != .noAccount { phase = .working }

        case .didFetchChanges, .didSendChanges:
            if !exchangeFailed && phase != .noAccount {
                lastSynced = .now
                phase = engine.state.pendingRecordZoneChanges.isEmpty ? .upToDate : .working
            }

        default:
            break
        }
    }

    /// Hands what other devices did to the source, and sends again what this device keeps.
    private func apply(_ incoming: [SyncLedger.Incoming], _ deletions: [SyncLedger.Deletion]) {
        var changed: [SyncedItem] = []
        var removed: [SyncedItem] = []
        var resend = false
        for result in incoming {
            switch result {
            case .take(let item): changed.append(item)
            case .keepLocal: resend = true
            case .nothing: break
            }
        }
        for result in deletions {
            switch result {
            case .remove(let item): removed.append(item)
            case .keepLocal: resend = true
            case .nothing: break
            }
        }
        persist()
        if !changed.isEmpty || !removed.isEmpty {
            Self.log.notice("received \(changed.count) change(s), \(removed.count) removal(s)")
            source?.receive(changed: changed, removed: removed)
        }
        if resend { localChanged() }
    }

    /// What the server did with a batch.
    private func settle(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) {
        for record in sent.savedRecords {
            let name = record.recordID.recordName
            if let item = inFlight.removeValue(forKey: name) ?? SyncedItem(record) { ledger.saved(record, item: item) }
        }
        for id in sent.deletedRecordIDs { ledger.deleted(id.recordName) }
        for (id, error) in sent.failedRecordDeletes {
            if error.code == .unknownItem {
                ledger.deleted(id.recordName)
            } else {
                failed("deleting \(id.recordName)", error)
            }
        }
        var incoming: [SyncLedger.Incoming] = []
        var again: [CKRecord.ID] = []
        var zoneMissing = false
        let current = source.map { Dictionary($0.syncedItems.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a }) } ?? [:]
        for failure in sent.failedRecordSaves {
            let id = failure.record.recordID
            inFlight[id.recordName] = nil
            switch failure.error.code {
            case .serverRecordChanged:
                // Another device saved it since: the later change wins, here or there (SyncLedger).
                if let server = failure.error.serverRecord {
                    let result = ledger.receive(server, current: current[id.recordName])
                    if result == .keepLocal { again.append(id) } else { incoming.append(result) }
                }
            case .unknownItem:
                ledger.forgetServerCopy(id.recordName)
                again.append(id)
            case .zoneNotFound, .userDeletedZone:
                zoneMissing = true
                exchangeFailed = true
            default:
                // CKSyncEngine retries what is transient by itself; what is left is tried at the next start.
                failed("saving \(id.recordName)", failure.error)
            }
        }
        if zoneMissing {
            engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncedItem.zoneID))])
            again.append(contentsOf: sent.failedRecordSaves.map(\.record.recordID).filter { !again.contains($0) })
        }
        if !again.isEmpty { engine.state.add(pendingRecordZoneChanges: again.map { .saveRecord($0) }) }
        apply(incoming, [])
    }

    /// The account changed, or iCloud's copy is gone: everything is sent again.
    private func startOver(_ engine: CKSyncEngine) {
        ledger.startOver()
        inFlight = [:]
        persist()
        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: SyncedItem.zoneID))])
        localChanged()
    }

    private func persist() {
        do {
            try store.save(ledger)
        } catch {
            Self.log.error("the sync ledger could not be saved: \(String(describing: error), privacy: .public)")
        }
    }

    /// A CloudKit call that failed. Not being signed in to iCloud is shown as that.
    private func failed(_ what: String, _ error: Error) {
        exchangeFailed = true
        if Self.isSignedOut(error) {
            phase = .noAccount
            return
        }
        Self.log.error("\(what, privacy: .public) failed: \(Self.describe(error), privacy: .public)")
        if phase != .off && phase != .noAccount { phase = .problem("Sync did not finish: \(error.localizedDescription)") }
    }

    static func isSignedOut(_ error: Error) -> Bool {
        guard let ck = error as? CKError else { return false }
        if ck.code == .notAuthenticated { return true }
        guard ck.code == .partialFailure, let parts = ck.partialErrorsByItemID?.values, !parts.isEmpty else { return false }
        return parts.allSatisfy { ($0 as? CKError)?.code == .notAuthenticated }
    }

    static func describe(_ error: Error) -> String {
        guard let ck = error as? CKError else { return String(describing: error) }
        var parts = ["CKError.\(ck.code) (\(ck.errorCode))"]
        if let partials = ck.partialErrorsByItemID {
            for (item, inner) in partials.prefix(5) {
                parts.append("[\(item)] \((inner as? CKError).map { "CKError.\($0.code)" } ?? "\(inner)")")
            }
        }
        if let retry = ck.retryAfterSeconds { parts.append("retryAfter=\(retry)s") }
        return parts.joined(separator: " | ")
    }

    private static func recordID(_ name: String) -> CKRecord.ID {
        CKRecord.ID(recordName: name, zoneID: SyncedItem.zoneID)
    }

    /// A pending change as "s<name>" (save) or "d<name>" (delete).
    private static func key(_ change: CKSyncEngine.PendingRecordZoneChange) -> String {
        switch change {
        case .saveRecord(let id): "s" + id.recordName
        case .deleteRecord(let id): "d" + id.recordName
        @unknown default: ""
        }
    }

    // MARK: - Delegate

    /// CKSyncEngine calls from its own queues; every call hops to the main actor, where the ledger lives.
    private final class Delegate: NSObject, CKSyncEngineDelegate, @unchecked Sendable {
        private weak var owner: CloudSync?

        init(owner: CloudSync) { self.owner = owner }

        func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
            await owner?.handle(event, engine: syncEngine)
        }

        func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                       syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
            await owner?.nextBatch(context, engine: syncEngine)
        }
    }
}
