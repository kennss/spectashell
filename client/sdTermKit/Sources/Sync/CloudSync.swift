//
//  @file        CloudSync.swift
//  @description Syncs what the app holds (SyncSource: hosts, choices, trusted host keys…) with the user's other devices
//               through CloudKit's private database, and the groups shared with a team through the zone of each team —
//               in its owner's private database, in the shared database of the people it is shared with — on one
//               CKSyncEngine per database (Docs/design/06-SYNC.md §1, 07-TEAMS.md §1): sends what differs from each
//               zone's ledger, takes what others sent, settles what the server answers, and reads every zone at launch
//               to catch up on what the engines would not fetch. And sharing a team's zone: making its share, accepting
//               one, leaving one, and ending one.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-12-13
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
//      iPad sent never fetched on four launches. So at launch, at Sync Now, when the app comes forward after
//      `catchUpInterval`, and after a share is accepted, every zone is read whole and weighed against its ledger
//      (`catchUp`) — a few dozen small records each.
//    - A push can come minutes late: the Mac heard of a teammate's change to a team's host 4 min 12 s after it was
//      made — APNs held CloudKit's low-priority push for the Mac (apsd: the push's server time 11:23:17, received
//      11:27:29), while the iPad had it at once (2026-10-27). So what is about to be acted on is read whole from iCloud
//      first (`read`): a team's members' keys when its owner opens Who May Log In…, a team's page when it is opened.
//    - Not being signed in to iCloud is the account's state, shown as such, not an error.
//
//  Files (Docs/design/09-LOOKS.md §6, 2026-10-31): an imported font's file goes as its record's asset, which the source
//  hands over when the record is sent (`SyncSource.file`) and is handed when a fetched record brings one
//  (`SyncSource.received(file:)`) — CloudKit's copy is temporary. The read of the whole zone asks for every field but
//  the file (SyncedItem.readKeys), so it never downloads every font again; a device whose font file is missing fetches
//  it by its record (`fetchFile`).
//
//  Teams (07-TEAMS.md §1). A zone is synced when the source names it (`syncedZones`) or its database holds it: the
//  user's own, the teams this user owns (private database) and the teams shared with them (shared database). Each zone
//  has its ledger, in a file of its own; the user's own keeps its file (sync.plist), with the private engine's state,
//  and the shared engine's state has a file of its own. A team's zone that is gone from its database — its owner ended
//  it, or this user left or was removed — is told to the source (`zoneGone`), which lets go of the team's group and
//  hosts; a zone is only taken for gone once its ledger knew records in it, so a team just shared, whose zone is not
//  saved yet, is not. Who a team's zone is shared with is read from its share (`shareChanged`); its owner, whom the
//  share leaves unnamed to its members, from the share's metadata (`askOwner`), as the invitation named them. A team's
//  zone is ended only when the app asks (`endTeam`), never because the source stopped naming it: a source that lost
//  track of a team must not delete it for everyone.
//
//  A change a viewer is not allowed to make (CKError.permissionFailure) is put back as the server has it (`revert`):
//  sent again, it would fail for ever.
//
//  `CKContainer(identifier:)` raises when the container is not in the app's entitlements, so the app starts this only
//  in a build signed with it.
//
//  Key declared values:
//    sendDelay        quiet after the last change before sending (1 s): a host edited field by field goes as one.
//    catchUpInterval  how long after the last read of every zone coming forward reads them again (5 min).
//    batchRecords     records in one request (CloudKit takes 400).
//

import CloudKit
import CryptoKit
import Foundation
import Hosts
import os

/// What syncs, as the app holds it.
@MainActor
public protocol SyncSource: AnyObject {
    /// The zones this device holds items in: the user's own, and the teams' (07-TEAMS.md §1).
    var syncedZones: [SyncZone] { get }
    /// Everything this device holds in `zone` that syncs, now.
    func syncedItems(in zone: SyncZone) -> [SyncedItem]
    /// Changes made elsewhere in `zone`: items added or changed, and items removed.
    func receive(changed: [SyncedItem], removed: [SyncedItem], in zone: SyncZone)
    /// A team's zone is gone: its owner ended it, or this user left it or was removed from it.
    func zoneGone(_ zone: SyncZone)
    /// Who a team's zone is shared with, and what this user may do in it.
    func shareChanged(_ share: TeamShare, in zone: SyncZone)
    /// Every zone of both databases was read whole in this run (`catchUp`), or there is nothing to read — no iCloud
    /// account: every team this user is in is known to the source from now on.
    func everythingRead()
    /// The file to send in `item`'s record (an imported font's, 09-LOOKS.md §6); nil: none.
    func file(for item: SyncedItem) -> URL?
    /// A file came with the record named `name` in `zone`: CloudKit's copy is temporary, so the source copies it now.
    func received(file: URL, for name: String, in zone: SyncZone)
}

public extension SyncSource {
    func file(for item: SyncedItem) -> URL? { nil }
    func received(file: URL, for name: String, in zone: SyncZone) {}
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

    /// A database, and its engine.
    enum Scope: CaseIterable, Sendable {
        case `private`, shared

        init(_ zone: SyncZone) { self = zone.isShared ? .shared : .private }
    }

    public private(set) var phase: Phase = .off
    /// The last exchange with iCloud that had no failure in it.
    public private(set) var lastSynced: Date?

    static let sendDelay: Duration = .seconds(1)
    static let catchUpInterval: TimeInterval = 5 * 60
    static let batchRecords = 300
    /// The prefix of a team's ledger's file.
    nonisolated static let zoneFilePrefix = "sync-zone-"

    public let containerID: String
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let personalStore: SyncLedgerStore
    /// Each zone's ledger, and where it is kept.
    @ObservationIgnored private var ledgers: [SyncZone: SyncLedger] = [:]
    @ObservationIgnored private var stores: [SyncZone: SyncLedgerStore] = [:]
    /// The shared engine's state, in a file of its own (the private engine's is in the user's own ledger).
    @ObservationIgnored private let sharedStateURL: URL
    @ObservationIgnored private weak var source: SyncSource?
    @ObservationIgnored private var container: CKContainer?
    @ObservationIgnored private var engines: [Scope: CKSyncEngine] = [:]
    @ObservationIgnored private var delegates: [Scope: Delegate] = [:]
    /// The zones this run asked its database to save (the user's own and the teams' it owns).
    @ObservationIgnored private var zonesSaved: Set<SyncZone> = []
    /// Items in the batch under way, by record, until the server answers.
    @ObservationIgnored private var inFlight: [CKRecord.ID: SyncedItem] = [:]
    /// The wait before the next send — cancelled by every change; never a send itself.
    @ObservationIgnored private var sendTask: Task<Void, Never>?
    @ObservationIgnored private var sending = false
    @ObservationIgnored private var sendAgain = false
    @ObservationIgnored private var catchingUp = false
    /// The zones being read whole on their own (`read`), so one asked for twice is read once.
    @ObservationIgnored private var reading: Set<SyncZone> = []
    @ObservationIgnored private var lastCatchUp: Date?
    /// Something failed in the exchange under way: "last synced" stays where it was.
    @ObservationIgnored private var exchangeFailed = false
    /// The owners of the teams this user is in, as their shares' metadata names them (`askOwner`), by zone; the teams'
    /// shares last told to the source, to tell them again once their owner is named; and the zones being asked.
    @ObservationIgnored private var owners: [SyncZone: (name: String, contact: String)] = [:]
    @ObservationIgnored private var sharesTold: [SyncZone: TeamShare] = [:]
    @ObservationIgnored private var askingOwner: Set<SyncZone> = []

    private static let log = Logger(subsystem: "ai.calidalab.sdterm", category: "sync")

    /// - Parameters:
    ///   - ledgerURL: the user's own zone's ledger; the teams' ledgers and the shared engine's state are kept beside it.
    public init(containerID: String, ledgerURL: URL) {
        self.containerID = containerID
        folder = ledgerURL.deletingLastPathComponent()
        personalStore = SyncLedgerStore(url: ledgerURL)
        sharedStateURL = folder.appendingPathComponent("sync-shared.plist")
        ledgers[.personal] = personalStore.load()
        stores[.personal] = personalStore
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for url in files where url.lastPathComponent.hasPrefix(Self.zoneFilePrefix) {
            let store = SyncLedgerStore(url: url)
            let ledger = store.load()
            guard let zone = ledger.zone, zone.teamGroup != nil else { continue }
            ledgers[zone] = ledger
            stores[zone] = store
        }
    }

    /// The zones this device keeps a ledger of: the teams' among them are those it synced.
    var knownZones: Set<SyncZone> { Set(ledgers.keys) }

    // MARK: - Running

    /// Starts syncing `source`. Safe to call more than once.
    public func start(_ source: SyncSource) {
        self.source = source
        guard engines.isEmpty else { return }
        phase = .working
        detached { await $0.connect() }
    }

    /// Stops syncing; what was synced stays on the device, and the ledgers remember it for the next start.
    public func stop() {
        sendTask?.cancel()
        sendTask = nil
        sending = false
        sendAgain = false
        engines = [:]
        delegates = [:]
        container = nil
        inFlight = [:]
        zonesSaved = []
        phase = .off
    }

    private func connect() async {
        let container = CKContainer(identifier: containerID)
        self.container = container
        do {
            if try await container.accountStatus() != .available {
                phase = .noAccount
                source?.everythingRead()
            }
        } catch {
            Self.log.error("account status: \(Self.describe(error), privacy: .public)")
        }
        for scope in Scope.allCases {
            let delegate = Delegate(owner: self, scope: scope)
            delegates[scope] = delegate
            var state: CKSyncEngine.State.Serialization?
            if let data = engineState(scope) {
                state = try? PropertyListDecoder().decode(CKSyncEngine.State.Serialization.self, from: data)
            }
            let database = scope == .private ? container.privateCloudDatabase : container.sharedCloudDatabase
            var configuration = CKSyncEngine.Configuration(database: database, stateSerialization: state,
                                                           delegate: delegate)
            configuration.automaticallySync = true
            engines[scope] = CKSyncEngine(configuration)
        }
        saveZone(.personal)
        await catchUp()
        await send()
    }

    /// Something this device holds changed: it is sent once changes stop for `sendDelay`.
    public func localChanged() {
        guard !engines.isEmpty else { return }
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

    /// The app came forward: ask iCloud, and read every zone if that was not done for a while.
    public func cameForward() {
        guard !engines.isEmpty else { return }
        detached { sync in
            if Date.now.timeIntervalSince(sync.lastCatchUp ?? .distantPast) > Self.catchUpInterval {
                await sync.catchUp()
            } else {
                await sync.fetch()
            }
        }
    }

    /// Sync Now: read every zone, then send.
    public func syncNow() {
        guard !engines.isEmpty else { return }
        detached { sync in
            await sync.catchUp()
            await sync.send()
        }
    }

    /// Reads `zone` whole now, as iCloud has it, when it is synced: for what is about to be acted on, which a late push
    /// would leave behind (see the header). Nothing while every zone is being read anyway.
    public func read(_ zone: SyncZone) {
        guard let container, !engines.isEmpty else { return }
        detached { sync in
            guard !sync.catchingUp, sync.reading.insert(zone).inserted else { return }
            defer { sync.reading.remove(zone) }
            let database = Scope(zone) == .private ? container.privateCloudDatabase : container.sharedCloudDatabase
            _ = await sync.catchUp(zone, in: database)
        }
    }

    /// A remote notification arrived: true when it is CloudKit saying a database of this container moved, which is
    /// then fetched.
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
        for (scope, engine) in engines {
            do {
                try await engine.fetchChanges()
            } catch {
                failed("fetch (\(scope))", error)
            }
        }
    }

    private func send() async {
        guard !engines.isEmpty, let source else { return }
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
        for zone in source.syncedZones where zone.isSynced {
            guard let engine = engines[Scope(zone)] else { continue }
            if !zone.isShared { saveZone(zone) }
            let (saves, deletes) = ledger(zone).outgoing(source.syncedItems(in: zone))
            let pending = Set(engine.state.pendingRecordZoneChanges.map(Self.key))
            var changes: [CKSyncEngine.PendingRecordZoneChange] = []
            for name in saves {
                let id = CKRecord.ID(recordName: name, zoneID: zone.zoneID)
                if !pending.contains(Self.key(.saveRecord(id))) { changes.append(.saveRecord(id)) }
            }
            for name in deletes {
                let id = CKRecord.ID(recordName: name, zoneID: zone.zoneID)
                if !pending.contains(Self.key(.deleteRecord(id))) { changes.append(.deleteRecord(id)) }
            }
            if !changes.isEmpty { engine.state.add(pendingRecordZoneChanges: changes) }
        }
        var idle = true
        for (scope, engine) in engines {
            guard !engine.state.pendingRecordZoneChanges.isEmpty || !engine.state.pendingDatabaseChanges.isEmpty
            else { continue }
            idle = false
            do {
                try await engine.sendChanges()
            } catch {
                if (error as? CKError)?.code == .partialFailure && !Self.isSignedOut(error) {
                    exchangeFailed = true   // each record's failure was settled on its own
                } else {
                    failed("send (\(scope))", error)
                }
            }
        }
        if idle && phase == .working { phase = .upToDate }
    }

    /// Asks the private database to make `zone` once this run, before its records are sent; saving a zone that is
    /// there already changes nothing.
    private func saveZone(_ zone: SyncZone) {
        guard !zone.isShared, let engine = engines[.private], zonesSaved.insert(zone).inserted else { return }
        engine.state.add(pendingDatabaseChanges: [.saveZone(CKRecordZone(zoneID: zone.zoneID))])
    }

    // MARK: - Ledgers

    /// `zone`'s ledger, a new one when this device kept none.
    private func ledger(_ zone: SyncZone) -> SyncLedger {
        if let ledger = ledgers[zone] { return ledger }
        let ledger = SyncLedger(zone: zone)
        ledgers[zone] = ledger
        stores[zone] = SyncLedgerStore(url: Self.ledgerURL(of: zone, in: folder))
        return ledger
    }

    /// Changes `zone`'s ledger.
    private func update(_ zone: SyncZone, _ change: (inout SyncLedger) -> Void) {
        var ledger = ledger(zone)
        change(&ledger)
        ledgers[zone] = ledger
    }

    /// Where a team's ledger is kept: a file named by a digest of its zone, which names it inside (SyncLedger.zone).
    nonisolated static func ledgerURL(of zone: SyncZone, in folder: URL) -> URL {
        let digest = SHA256.hash(data: Data((zone.owner + "/" + zone.name).utf8))
            .prefix(12).map { String(format: "%02x", $0) }.joined()
        return folder.appendingPathComponent(zoneFilePrefix + digest + ".plist")
    }

    /// Forgets a team's zone: its ledger and its file, and what was waiting to be sent to it.
    private func forget(_ zone: SyncZone) {
        owners[zone] = nil
        sharesTold[zone] = nil
        guard zone != .personal else { return }
        ledgers[zone] = nil
        if let store = stores.removeValue(forKey: zone) { try? FileManager.default.removeItem(at: store.url) }
        zonesSaved.remove(zone)
        if let engine = engines[Scope(zone)] {
            let waiting = engine.state.pendingRecordZoneChanges.filter { Self.zone(of: $0) == zone }
            if !waiting.isEmpty { engine.state.remove(pendingRecordZoneChanges: waiting) }
        }
    }

    /// A team's zone is gone from its database: forgotten, and the source told.
    private func gone(_ zone: SyncZone) {
        guard zone != .personal, ledgers[zone] != nil else { return }
        Self.log.notice("the team's zone \(zone.description, privacy: .public) is gone")
        forget(zone)
        source?.zoneGone(zone)
    }

    private func engineState(_ scope: Scope) -> Data? {
        switch scope {
        case .private: ledgers[.personal]?.engineState
        case .shared: try? Data(contentsOf: sharedStateURL)
        }
    }

    // MARK: - Catching up

    /// Reads every zone whole and takes what the ledgers missed (header).
    private func catchUp() async {
        guard let container, source != nil, !catchingUp else { return }
        catchingUp = true
        defer { catchingUp = false }
        var finished = true
        for scope in Scope.allCases {
            let database = scope == .private ? container.privateCloudDatabase : container.sharedCloudDatabase
            let zones: [SyncZone]
            do {
                zones = try await database.allRecordZones().map { SyncZone($0.zoneID) }.filter(\.isSynced)
            } catch {
                failed("listing the zones (\(scope))", error)
                finished = false
                continue
            }
            if scope == .private && !zones.contains(.personal) && !(ledgers[.personal]?.entries.isEmpty ?? true) {
                // iCloud has nothing (its copy was deleted): this device's items all go.
                Self.log.notice("the zone is gone; sending everything again")
                update(.personal) { $0.startOver() }
                persist(.personal)
            }
            // A team's zone this device synced and its database no longer holds is gone.
            for zone in ledgers.keys where zone != .personal && Scope(zone) == scope && !zones.contains(zone)
                && !(ledgers[zone]?.entries.isEmpty ?? true) {
                gone(zone)
            }
            for zone in zones {
                if !(await catchUp(zone, in: database)) { finished = false }
            }
        }
        if finished {
            lastCatchUp = .now
            source?.everythingRead()
        }
    }

    /// Reads one zone whole; false when the read failed.
    private func catchUp(_ zone: SyncZone, in database: CKDatabase) async -> Bool {
        guard let source else { return false }
        let before = ledger(zone).changeTags
        var records: [CKRecord] = []
        var token: CKServerChangeToken?
        do {
            while true {
                // Every field but a font's file: a read of the whole zone never downloads every font (09-LOOKS.md §6).
                let changes = try await database.recordZoneChanges(inZoneWith: zone.zoneID, since: token,
                                                                   desiredKeys: SyncedItem.readKeys)
                for (_, result) in changes.modificationResultsByID {
                    if case .success(let modification) = result { records.append(modification.record) }
                }
                token = changes.changeToken
                if !changes.moreComing { break }
            }
        } catch let error as CKError where error.code == .zoneNotFound || error.code == .userDeletedZone {
            if zone == .personal {
                update(.personal) { $0.startOver() }
                persist(.personal)
            } else {
                gone(zone)
            }
            return true
        } catch {
            failed("catch up \(zone.description)", error)
            return false
        }
        let shares = records.compactMap { $0 as? CKShare }
        records.removeAll { $0 is CKShare }
        if zone != .personal {
            if let share = shares.first {
                told(share, in: zone)
            } else if let share = try? await database.record(for: Self.shareID(zone)) as? CKShare {
                told(share, in: zone)
            }
        }
        let current = Dictionary(source.syncedItems(in: zone).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var ledger = ledger(zone)
        let (incoming, deletions) = ledger.catchUp(records, before: before, current: { current[$0] })
        ledgers[zone] = ledger
        apply(incoming, deletions, in: zone)
        if !incoming.isEmpty || !deletions.isEmpty {
            Self.log.notice("caught up \(zone.description, privacy: .public): \(incoming.count) changed, \(deletions.count) deleted")
        }
        return true
    }

    /// The file of the record named `name` in `zone` (an imported font this device has not got), fetched alone; nil
    /// when it has none or the fetch failed. The record's other fields came with the rest (09-LOOKS.md §6).
    public func fetchFile(_ name: String, in zone: SyncZone = .personal) async -> Data? {
        guard let container else { return nil }
        let database = zone.isShared ? container.sharedCloudDatabase : container.privateCloudDatabase
        let id = CKRecord.ID(recordName: name, zoneID: zone.zoneID)
        do {
            let found = try await database.records(for: [id], desiredKeys: [SyncedItem.fileKey])
            guard let record = try found[id]?.get(), let url = (record[SyncedItem.fileKey] as? CKAsset)?.fileURL else {
                return nil
            }
            return try Data(contentsOf: url)
        } catch {
            failed("fetching the file of \(name)", error)
            return nil
        }
    }

    // MARK: - Teams

    /// Tells the source a team's share, and logs who is in it by role and state — never their names or addresses.
    private func told(_ share: CKShare, in zone: SyncZone) {
        let people = share.participants.map { participant in
            let role = participant.role == .owner ? "owner" : participant.permission == .readWrite ? "editor" : "viewer"
            let state = switch participant.acceptanceStatus {
            case .accepted: "accepted"
            case .pending: "pending"
            case .removed: "removed"
            default: "unknown"
            }
            let named = participant.userIdentity.nameComponents == nil ? "unnamed" : "named"
            let found = participant.userIdentity.lookupInfo == nil ? "no contact" : "contact"
            return "\(role) \(state) \(named) \(found)\(participant == share.currentUserParticipant ? " (this user)" : "")"
        }
        let open = share.publicPermission == .none ? "invited only" : "anyone with the link"
        Self.log.notice("the share of \(zone.description, privacy: .public), \(open, privacy: .public): \(people.joined(separator: "; "), privacy: .public)")
        var team = TeamShare(share)
        sharesTold[zone] = team
        if zone.isShared {
            if let owner = owners[zone] {
                team = team.namingOwner(owner.name, contact: owner.contact)
            } else if let url = share.url, team.people.contains(where: { $0.role == .owner && $0.name.isEmpty }) {
                askOwner(url, of: zone)
            }
        }
        source?.shareChanged(team, in: zone)
    }

    /// Asks iCloud who owns a team this user is in, by its share's metadata: the share itself leaves its owner unnamed
    /// to its members (an empty name, no contact — a member's iPad, 2026-10-27), and the metadata names them as the
    /// invitation did. Once per team in a run; the source is told the share again with the owner named.
    private func askOwner(_ url: URL, of zone: SyncZone) {
        guard let container, !askingOwner.contains(zone) else { return }
        askingOwner.insert(zone)
        detached { sync in
            defer { sync.askingOwner.remove(zone) }
            do {
                let metadata = try await container.shareMetadata(for: url)
                sync.ownerKnown(metadata.ownerIdentity, of: zone)
            } catch {
                let why = Self.describe(error)
                Self.log.error("the owner of \(zone.description, privacy: .public): \(why, privacy: .public)")
            }
        }
    }

    /// The owner of a team this user is in, as iCloud names them: kept for the run, and the source told the share
    /// again with them named.
    private func ownerKnown(_ identity: CKUserIdentity, of zone: SyncZone) {
        let name = identity.nameComponents
            .map { PersonNameComponentsFormatter.localizedString(from: $0, style: .default) }
        let lookup = identity.lookupInfo
        let owner = (name: name ?? "", contact: lookup?.emailAddress ?? lookup?.phoneNumber ?? "")
        guard !owner.name.isEmpty || !owner.contact.isEmpty else { return }
        owners[zone] = owner
        if let team = sharesTold[zone] {
            source?.shareChanged(team.namingOwner(owner.name, contact: owner.contact), in: zone)
        }
    }

    /// The id of a team's zone's share (a zone-wide share has this name).
    nonisolated static func shareID(_ zone: SyncZone) -> CKRecord.ID {
        CKRecord.ID(recordName: CKRecordNameZoneWideShare, zoneID: zone.zoneID)
    }

    /// The container, for the system's sharing views (CKShareTransferRepresentation); nil until started.
    public var cloudContainer: CKContainer? { container }

    /// The share of a team's zone this user owns, made when there is none yet — titled `title`, for the people invited
    /// only (07-TEAMS.md §1) — its zone saved first.
    public func share(_ zone: SyncZone, title: String) async throws -> CKShare {
        guard let container, !zone.isShared, zone.teamGroup != nil else { throw CKError(.badContainer) }
        let database = container.privateCloudDatabase
        _ = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: zone.zoneID)], deleting: [])
        zonesSaved.insert(zone)
        if let existing = try? await database.record(for: Self.shareID(zone)) as? CKShare { return existing }
        let share = CKShare(recordZoneID: zone.zoneID)
        share[CKShare.SystemFieldKey.title] = title
        share.publicPermission = .none
        let (saved, _) = try await database.modifyRecords(saving: [share], deleting: [])
        guard case .success(let record) = saved[share.recordID], let made = record as? CKShare else {
            throw CKError(.internalError)
        }
        localChanged()   // the team's items, now that their zone is there
        return made
    }

    /// The share of a team's zone this user owns, as iCloud has it now; nil when it has none (or cannot be read).
    public func existingShare(_ zone: SyncZone) async -> CKShare? {
        guard let container, !zone.isShared else { return nil }
        return try? await container.privateCloudDatabase.record(for: Self.shareID(zone)) as? CKShare
    }

    /// Takes an invitation the user accepted: the team's zone comes into the shared database, and is read at once —
    /// or with the first read, when the invitation opened the app before syncing started.
    public func accept(_ metadata: CKShare.Metadata) async throws {
        _ = try await (container ?? CKContainer(identifier: containerID)).accept(metadata)
        // The invitation names its owner, which the share does not to its members (`askOwner`).
        ownerKnown(metadata.ownerIdentity, of: SyncZone(metadata.share.recordID.zoneID))
        await catchUp()
    }

    /// Leaves a team another user shares: its share is deleted from this user's shared database, which takes the zone
    /// away; the source is told it is gone.
    public func leave(_ zone: SyncZone) async throws {
        guard let container, zone.isShared else { throw CKError(.badContainer) }
        do {
            _ = try await container.sharedCloudDatabase.deleteRecord(withID: Self.shareID(zone))
        } catch let error as CKError where error.code == .unknownItem || error.code == .zoneNotFound {
            // Gone already.
        }
        if ledgers[zone] != nil { gone(zone) } else { source?.zoneGone(zone) }
    }

    /// Ends a team this user owns: its zone is deleted, its share and records with it, for everyone. The app has moved
    /// its group and hosts back to the user's own zone first, so nothing of them is lost here.
    public func endTeam(_ zone: SyncZone) {
        guard !zone.isShared, zone.teamGroup != nil, let engine = engines[.private] else { return }
        forget(zone)
        engine.state.add(pendingDatabaseChanges: [.deleteZone(zone.zoneID)])
        localChanged()
    }

    // MARK: - The engines' questions

    fileprivate func nextBatch(_ context: CKSyncEngine.SendChangesContext,
                               engine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
        guard let source else { return nil }
        var current: [SyncZone: [String: SyncedItem]] = [:]
        func item(_ id: CKRecord.ID) -> SyncedItem? {
            let zone = SyncZone(id.zoneID)
            if current[zone] == nil {
                current[zone] = Dictionary(source.syncedItems(in: zone).map { ($0.name, $0) },
                                           uniquingKeysWith: { a, _ in a })
            }
            return current[zone]?[id.recordName]
        }
        var batch: [CKSyncEngine.PendingRecordZoneChange] = []
        var records: [CKRecord.ID: CKRecord] = [:]
        for change in engine.state.pendingRecordZoneChanges where context.options.scope.contains(change) {
            if batch.count >= Self.batchRecords { break }
            switch change {
            case .saveRecord(let id):
                // Built now, from what the device holds; nothing to send when it is gone or iCloud has it already.
                let zone = SyncZone(id.zoneID)
                let ledger = ledger(zone)
                guard let item = item(id), ledger.entries[id.recordName]?.item != item else {
                    engine.state.remove(pendingRecordZoneChanges: [change])
                    continue
                }
                inFlight[id] = item
                let record = item.record(on: ledger.base(id.recordName), in: zone)
                if let file = source.file(for: item) { record[SyncedItem.fileKey] = CKAsset(fileURL: file) }
                records[id] = record
                batch.append(change)
            case .deleteRecord(let id):
                // Added back since: it is saved instead.
                guard item(id) == nil else {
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

    fileprivate func handle(_ event: CKSyncEngine.Event, engine: CKSyncEngine, scope: Scope) {
        switch event {
        case .stateUpdate(let update):
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let state = try? encoder.encode(update.stateSerialization)
            switch scope {
            case .private:
                self.update(.personal) { $0.engineState = state }
                persist(.personal)
            case .shared:
                if let state {
                    try? state.write(to: sharedStateURL, options: .atomic)
                    try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: sharedStateURL.path)
                }
            }

        case .accountChange(let change):
            guard scope == .private else { break }   // told once, by each engine: handled once
            switch change.changeType {
            case .signIn, .switchAccounts:
                Self.log.notice("iCloud account signed in or switched")
                phase = .working
                startOver()
            case .signOut:
                Self.log.notice("signed out of iCloud")
                phase = .noAccount
                startOver()
                source?.everythingRead()
            @unknown default:
                break
            }

        case .fetchedDatabaseChanges(let changes):
            for deletion in changes.deletions {
                let zone = SyncZone(deletion.zoneID)
                if zone == .personal {
                    // iCloud's copy was deleted (Settings › iCloud): this device still has everything, and sends it.
                    Self.log.notice("the zone was deleted; sending everything again")
                    startOver(personalOnly: true)
                } else if zone.isSynced {
                    gone(zone)
                }
            }

        case .fetchedRecordZoneChanges(let changes):
            guard let source else { return }
            var byZone: [SyncZone: (records: [CKRecord], deleted: [String])] = [:]
            for modification in changes.modifications {
                let record = modification.record
                let zone = SyncZone(record.recordID.zoneID)
                guard zone.isSynced else { continue }
                if let share = record as? CKShare {
                    if zone != .personal { told(share, in: zone) }
                    continue
                }
                byZone[zone, default: ([], [])].records.append(record)
                if let file = (record[SyncedItem.fileKey] as? CKAsset)?.fileURL {
                    source.received(file: file, for: record.recordID.recordName, in: zone)
                }
            }
            for deletion in changes.deletions where deletion.recordType != "cloudkit.share" {
                let zone = SyncZone(deletion.recordID.zoneID)
                guard zone.isSynced else { continue }
                byZone[zone, default: ([], [])].deleted.append(deletion.recordID.recordName)
            }
            for (zone, change) in byZone {
                let current = Dictionary(source.syncedItems(in: zone).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
                var ledger = ledger(zone)
                let incoming = change.records.map { ledger.receive($0, current: current[$0.recordID.recordName]) }
                let deletions = change.deleted.map { ledger.receiveDeletion($0, current: current[$0]) }
                ledgers[zone] = ledger
                apply(incoming, deletions, in: zone)
            }

        case .sentRecordZoneChanges(let sent):
            settle(sent, engine: engine)

        case .sentDatabaseChanges(let sent):
            for failure in sent.failedZoneSaves { failed("making the zone", failure.error) }
            for (id, error) in sent.failedZoneDeletes where error.code != .zoneNotFound {
                failed("deleting the zone \(id.zoneName)", error)
            }

        case .didFetchRecordZoneChanges(let finished):
            if let error = finished.error {
                let zone = SyncZone(finished.zoneID)
                if let ck = error as? CKError, ck.code == .zoneNotFound || ck.code == .userDeletedZone, zone != .personal {
                    gone(zone)
                } else {
                    failed("fetching \(zone.description)", error)
                }
            }

        case .willFetchChanges, .willSendChanges:
            exchangeFailed = false
            if phase != .noAccount { phase = .working }

        case .didFetchChanges, .didSendChanges:
            if !exchangeFailed && phase != .noAccount {
                lastSynced = .now
                let waiting = engines.values.contains { !$0.state.pendingRecordZoneChanges.isEmpty }
                phase = waiting ? .working : .upToDate
            }

        default:
            break
        }
    }

    /// Hands what was done elsewhere in `zone` to the source, and sends again what this device keeps.
    private func apply(_ incoming: [SyncLedger.Incoming], _ deletions: [SyncLedger.Deletion], in zone: SyncZone) {
        var changed: [SyncedItem] = []
        var removed: [SyncedItem] = []
        var resend = false
        for result in incoming {
            switch result {
            case .take(let item): changed.append(item)
            case .merge(let item):
                changed.append(item)
                resend = true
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
        persist(zone)
        if !changed.isEmpty || !removed.isEmpty {
            Self.log.notice("received \(changed.count) change(s), \(removed.count) removal(s) in \(zone.description, privacy: .public)")
            source?.receive(changed: changed, removed: removed, in: zone)
        }
        if resend { localChanged() }
    }

    /// What the server did with a batch.
    private func settle(_ sent: CKSyncEngine.Event.SentRecordZoneChanges, engine: CKSyncEngine) {
        var touched: Set<SyncZone> = []
        defer { for zone in touched where ledgers[zone] != nil { persist(zone) } }
        for record in sent.savedRecords {
            let id = record.recordID
            if let item = inFlight.removeValue(forKey: id) ?? SyncedItem(record) {
                update(SyncZone(id.zoneID)) { $0.saved(record, item: item) }
                touched.insert(SyncZone(id.zoneID))
            }
        }
        for id in sent.deletedRecordIDs {
            update(SyncZone(id.zoneID)) { $0.deleted(id.recordName) }
            touched.insert(SyncZone(id.zoneID))
        }
        var refused: [SyncZone: [String]] = [:]
        for (id, error) in sent.failedRecordDeletes {
            switch error.code {
            case .unknownItem:
                update(SyncZone(id.zoneID)) { $0.deleted(id.recordName) }
                touched.insert(SyncZone(id.zoneID))
            case .permissionFailure where ledger(SyncZone(id.zoneID)).retired.contains(id.recordName):
                update(SyncZone(id.zoneID)) { $0.leave(id.recordName) }
                touched.insert(SyncZone(id.zoneID))
            case .permissionFailure: refused[SyncZone(id.zoneID), default: []].append(id.recordName)
            case .zoneNotFound, .userDeletedZone: if SyncZone(id.zoneID).isShared { gone(SyncZone(id.zoneID)) }
            default: failed("deleting \(id.recordName)", error)
            }
        }
        var incoming: [SyncZone: [SyncLedger.Incoming]] = [:]
        var again: [CKRecord.ID] = []
        var zonesMissing: Set<SyncZone> = []
        for failure in sent.failedRecordSaves {
            let id = failure.record.recordID
            let zone = SyncZone(id.zoneID)
            inFlight[id] = nil
            switch failure.error.code {
            case .serverRecordChanged:
                // Another device saved it since: the later change wins, here or there (SyncLedger).
                if let server = failure.error.serverRecord {
                    let current = source?.syncedItems(in: zone).first { $0.name == id.recordName }
                    var result = SyncLedger.Incoming.nothing
                    update(zone) { result = $0.receive(server, current: current) }
                    if result == .keepLocal { again.append(id) } else { incoming[zone, default: []].append(result) }
                }
            case .unknownItem:
                update(zone) { $0.forgetServerCopy(id.recordName) }
                touched.insert(zone)
                again.append(id)
            case .permissionFailure:
                refused[zone, default: []].append(id.recordName)
            case .zoneNotFound, .userDeletedZone:
                if zone.isShared {
                    gone(zone)
                } else {
                    zonesMissing.insert(zone)
                    exchangeFailed = true
                }
            default:
                // CKSyncEngine retries what is transient by itself; what is left is tried at the next start.
                failed("saving \(id.recordName)", failure.error)
            }
        }
        for zone in zonesMissing {
            zonesSaved.remove(zone)
            saveZone(zone)
            again.append(contentsOf: sent.failedRecordSaves.map(\.record.recordID)
                .filter { SyncZone($0.zoneID) == zone && !again.contains($0) })
        }
        if !again.isEmpty { engine.state.add(pendingRecordZoneChanges: again.map { .saveRecord($0) }) }
        for (zone, results) in incoming { apply(results, [], in: zone) }
        for (zone, names) in refused { revert(names, in: zone) }
    }

    /// Puts back changes the server refused (a viewer's) as the server has them: a changed or deleted item comes back
    /// as it was, a new one goes.
    private func revert(_ names: [String], in zone: SyncZone) {
        guard let source else { return }
        Self.log.notice("\(names.count) change(s) in \(zone.description, privacy: .public) not allowed; put back")
        let ledger = ledger(zone)
        let current = Dictionary(source.syncedItems(in: zone).map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var changed: [SyncedItem] = []
        var removed: [SyncedItem] = []
        for name in names {
            if let synced = ledger.entries[name]?.item {
                changed.append(synced)
            } else if let made = current[name] {
                removed.append(made)
            }
        }
        if !changed.isEmpty || !removed.isEmpty { source.receive(changed: changed, removed: removed, in: zone) }
    }

    /// The account changed, or iCloud's copy of the user's own zone is gone: everything is sent again. Teams' zones
    /// belong to an account: on a change of account they are let go of, and come back with the account that has them.
    private func startOver(personalOnly: Bool = false) {
        update(.personal) { $0.startOver() }
        inFlight = [:]
        zonesSaved = []
        persist(.personal)
        if !personalOnly {
            for zone in ledgers.keys where zone != .personal { gone(zone) }
        }
        saveZone(.personal)
        localChanged()
    }

    private func persist(_ zone: SyncZone) {
        guard let ledger = ledgers[zone], let store = stores[zone] else { return }
        do {
            try store.save(ledger)
        } catch {
            Self.log.error("the sync ledger of \(zone.description, privacy: .public) could not be saved: \(String(describing: error), privacy: .public)")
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

    /// A pending change as "s" (save) or "d" (delete), its zone and its name.
    private static func key(_ change: CKSyncEngine.PendingRecordZoneChange) -> String {
        switch change {
        case .saveRecord(let id): "s" + SyncZone(id.zoneID).description + "/" + id.recordName
        case .deleteRecord(let id): "d" + SyncZone(id.zoneID).description + "/" + id.recordName
        @unknown default: ""
        }
    }

    /// The zone a pending change is in.
    private static func zone(of change: CKSyncEngine.PendingRecordZoneChange) -> SyncZone? {
        switch change {
        case .saveRecord(let id), .deleteRecord(let id): SyncZone(id.zoneID)
        @unknown default: nil
        }
    }

    // MARK: - Delegate

    /// CKSyncEngine calls from its own queues; every call hops to the main actor, where the ledgers live.
    private final class Delegate: NSObject, CKSyncEngineDelegate, @unchecked Sendable {
        private weak var owner: CloudSync?
        private let scope: Scope

        init(owner: CloudSync, scope: Scope) {
            self.owner = owner
            self.scope = scope
        }

        func handleEvent(_ event: CKSyncEngine.Event, syncEngine: CKSyncEngine) async {
            await owner?.handle(event, engine: syncEngine, scope: scope)
        }

        func nextRecordZoneChangeBatch(_ context: CKSyncEngine.SendChangesContext,
                                       syncEngine: CKSyncEngine) async -> CKSyncEngine.RecordZoneChangeBatch? {
            await owner?.nextBatch(context, engine: syncEngine)
        }
    }
}
