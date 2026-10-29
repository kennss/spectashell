//
//  @file        CloudInventories.swift
//  @description The clouds whose machines are hosts (Docs/design/06-SYNC.md §2): adding one — its credentials checked
//               by listing with them before anything is kept —, changing and removing one, and listing each again when
//               the Hosts page shows and its last listing here is five minutes old, or when the user asks.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  The inventories and their machines are the host book's (ConnectModel), synced through CloudKit; the credentials are
//  the Keychain's (CloudKeychain), synced through iCloud Keychain when the user leaves that on, and never leave Swift. A
//  device without them shows the machines another device listed and says it cannot list them itself.
//
//  How a listing went is this device's own (`status`): when it last listed, whether it is listing, and what failed.
//

import Cloud
import Foundation
import Hosts
import Observation

@MainActor @Observable
final class CloudInventories {
    /// How an inventory's listing goes on this device.
    struct Status: Equatable {
        var listing = false
        /// When it was last listed, and last tried (listed or not).
        var listed: Date?
        var tried: Date?
        var error: String?
    }

    /// A listing tried longer ago than this is made again when the Hosts page shows.
    static let staleAfter: TimeInterval = 5 * 60

    private(set) var status: [UUID: Status] = [:]
    @ObservationIgnored private unowned let connect: ConnectModel
    @ObservationIgnored let store: any CloudCredentialStore
    @ObservationIgnored private let transport: any HTTPTransport

    init(connect: ConnectModel, store: any CloudCredentialStore, transport: any HTTPTransport) {
        self.connect = connect
        self.store = store
        self.transport = transport
    }

    /// Whether this device has the inventory's credentials.
    func hasCredentials(_ id: UUID) -> Bool {
        ((try? store.credentials(for: id)) ?? nil) != nil
    }

    /// Whether the inventory's credentials sync to the user's other devices; nil when this device has none.
    func isSynced(_ id: UUID) -> Bool? {
        (try? store.isSynced(id)) ?? nil
    }

    /// Adds a cloud: lists it with `credentials` first, so credentials that cannot list are never kept, then keeps the
    /// inventory with a group of its name, the credentials and its machines.
    @discardableResult
    func add(provider: CloudProvider, name: String, user: String, privateAddresses: Bool, regions: [String],
             credentials: CloudCredentials, synced: Bool) async throws -> CloudInventory {
        let group = HostGroup(name: name, colour: provider.colour)
        let cloud = CloudInventory(provider: provider, name: name, groupID: group.id, user: user,
                                   privateAddresses: privateAddresses, regions: regions)
        let machines = try await CloudListing.machines(of: cloud, credentials: credentials, transport: transport)
        try store.save(credentials, for: cloud.id, synced: synced)
        connect.save(cloud, group: group)
        connect.merge(machines.map { $0.listed(in: cloud) }, into: cloud.id)
        status[cloud.id] = Status(listed: .now, tried: .now)
        return cloud
    }

    /// Keeps a changed inventory: new credentials (nil: the ones kept) are checked by listing with them; its group is
    /// named after it.
    func update(_ cloud: CloudInventory, credentials: CloudCredentials?, synced: Bool) async throws {
        guard let using = try credentials ?? store.credentials(for: cloud.id) else {
            throw CloudError.refused("this device has no credentials for \(cloud.name)")
        }
        let machines = try await CloudListing.machines(of: cloud, credentials: using, transport: transport)
        let wasSynced = try store.isSynced(cloud.id)
        if credentials != nil || wasSynced != synced {
            try store.save(using, for: cloud.id, synced: synced)
        }
        var group = connect.book.group(cloud.groupID)
        if group?.name != cloud.name { group?.name = cloud.name } else { group = nil }
        connect.save(cloud, group: group)
        connect.merge(machines.map { $0.listed(in: cloud) }, into: cloud.id)
        status[cloud.id] = Status(listed: .now, tried: .now)
    }

    /// Removes a cloud with its hosts, its group and its credentials (on every device, where they synced).
    func remove(_ id: UUID) {
        connect.removeCloud(id)
        forget(id)
    }

    /// Lets go of an inventory's credentials and status here (it was removed, here or on another device).
    func forget(_ id: UUID) {
        do {
            try store.remove(for: id)
        } catch {
            NSLog("sdTerm: a cloud's credentials could not be removed: %@", String(describing: error))
        }
        status[id] = nil
    }

    /// Lists an inventory again, now (Refresh), unless it is being listed.
    func list(_ id: UUID) async {
        guard connect.book.cloud(id) != nil, status[id]?.listing != true else { return }
        var now = status[id] ?? Status()
        now.tried = .now
        let credentials: CloudCredentials?
        do {
            credentials = try store.credentials(for: id)
        } catch {
            now.error = "Its credentials could not be read: \(error)"
            status[id] = now
            return
        }
        guard let credentials else {
            now.error = "Its credentials are not on this device: iCloud Keychain may be off, or still bringing them."
            status[id] = now
            return
        }
        now.listing = true
        status[id] = now
        defer { status[id]?.listing = false }
        do {
            guard let cloud = connect.book.cloud(id) else { return }
            let machines = try await CloudListing.machines(of: cloud, credentials: credentials, transport: transport)
            // The inventory as it is now: the user may have changed it while it was listed.
            guard let current = connect.book.cloud(id) else { return }
            connect.merge(machines.map { $0.listed(in: current) }, into: id)
            status[id]?.listed = .now
            status[id]?.error = nil
        } catch {
            status[id]?.error = String(describing: error)
        }
    }

    /// Lists every inventory last tried here longer ago than `staleAfter` (the Hosts page showed): a failure is tried
    /// again then, not at every showing. Returns the inventories it started listing.
    @discardableResult
    func listStale() -> [UUID] {
        var started: [UUID] = []
        for cloud in connect.book.clouds {
            let last = status[cloud.id]
            guard last?.listing != true, hasCredentials(cloud.id) else { continue }
            if let tried = last?.tried, Date.now.timeIntervalSince(tried) < Self.staleAfter { continue }
            started.append(cloud.id)
            Task { await list(cloud.id) }
        }
        return started
    }
}
