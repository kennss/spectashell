//
//  @file        HostSourcesTests.swift
//  @description Hosts from elsewhere (DESIGN.md §6.8), in the app: a host of an ssh config file copied resolved, once,
//               and then shown once on the Mac; a cloud added only when its credentials list it, then listed again
//               without a word to iCloud when nothing changed; a device without the credentials says so; removing the
//               cloud takes its hosts, group and credentials; and the Keychain keeping credentials, synced or not, for
//               the app (the test host has the app's signature, which the data-protection keychain needs).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//

import Cloud
import Foundation
import Hosts
import SDCoreBridge
import Testing
@testable import sdTerm

/// Credentials kept in memory.
private final class MemoryStore: CloudCredentialStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [UUID: (CloudCredentials, Bool)] = [:]

    func credentials(for inventory: UUID) throws -> CloudCredentials? { lock.withLock { items[inventory]?.0 } }
    func isSynced(_ inventory: UUID) throws -> Bool? { lock.withLock { items[inventory]?.1 } }
    func save(_ credentials: CloudCredentials, for inventory: UUID, synced: Bool) throws {
        lock.withLock { items[inventory] = (credentials, synced) }
    }
    func remove(for inventory: UUID) throws { lock.withLock { items[inventory] = nil } }
    var count: Int { lock.withLock { items.count } }
}

/// DigitalOcean answering with `droplets` for the token "good", and 401 for any other.
private final class FakeDigitalOcean: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var droplets: [(Int, String, String)]

    init(_ droplets: [(Int, String, String)]) {
        self.droplets = droplets
    }

    func set(_ droplets: [(Int, String, String)]) { lock.withLock { self.droplets = droplets } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let list = lock.withLock { droplets }
        let good = request.value(forHTTPHeaderField: "Authorization") == "Bearer good"
        let body = good ? """
            {"droplets": [\(list.map { """
                {"id": \($0.0), "name": "\($0.1)", "image": {"distribution": "Ubuntu"},
                 "networks": {"v4": [{"ip_address": "\($0.2)", "type": "public"}]}}
                """ }.joined(separator: ","))], "links": {}}
            """ : #"{"id": "Unauthorized", "message": "Unable to authenticate you"}"#
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: good ? 200 : 401, httpVersion: nil,
                                                 headerFields: nil)!)
    }
}

@MainActor
struct HostSourcesTests {
    private func model(_ transport: any HTTPTransport = FakeDigitalOcean([]),
                       store: MemoryStore = MemoryStore()) -> ConnectModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        return ConnectModel(store: HostBookStore(url: url), cloudStore: store, transport: transport)
    }

    @Test func aConfigHostIsCopiedResolvedOnceAndShownOnce() {
        let connect = model()
        let gpu = SCConfigHost.with {
            $0.alias = "gpu"
            $0.hostName = "192.168.1.120"
            $0.user = "kennt"
            $0.port = "2222"
            $0.proxyJump = "bastion"
        }
        let nas = SCConfigHost.with { $0.alias = "nas"; $0.proxyJump = "none" }
        connect.configHosts = [gpu, nas]
        let host = ConnectModel.importable(gpu)
        #expect(host.label == "gpu" && host.address == "192.168.1.120" && host.user == "kennt" && host.port == 2222)
        #expect(host.jump == "bastion")
        #expect(ConnectModel.importable(nas).address == "nas" && ConnectModel.importable(nas).jump == "",
                "no HostName: the alias; ProxyJump none: directly")
        var changes = 0
        connect.onChange = { changes += 1 }
        connect.importHosts([host], into: nil)
        connect.importHosts([ConnectModel.importable(gpu)], into: nil)
        #expect(connect.book.hosts.count == 1 && changes == 1, "a host already in the book is left")
        #expect(connect.configHostsApart.map(\.alias) == ["nas"], "the copied one is shown once, as the book's")
        // Port 22 written out is the same host as no port.
        var plain = ConnectModel.importable(nas)
        plain.port = 22
        connect.importHosts([ConnectModel.importable(nas)], into: nil)
        #expect(connect.bookHost(like: plain) != nil)
    }

    @Test func aCloudIsKeptOnlyWhenItsCredentialsList() async throws {
        let transport = FakeDigitalOcean([(556355773, "calidalab", "203.0.113.10")])
        let store = MemoryStore()
        let connect = model(transport, store: store)
        await #expect(throws: CloudError.self) {
            try await connect.clouds.add(provider: .digitalOcean, name: "DigitalOcean", user: "", privateAddresses: false,
                                         regions: [], credentials: .token("bad"), synced: true)
        }
        #expect(connect.book.clouds.isEmpty && connect.book.groups.isEmpty && store.count == 0,
                "credentials that cannot list are never kept")

        let cloud = try await connect.clouds.add(provider: .digitalOcean, name: "DigitalOcean", user: "",
                                                 privateAddresses: false, regions: [], credentials: .token("good"),
                                                 synced: true)
        #expect(connect.book.group(cloud.groupID)?.name == "DigitalOcean")
        let host = try #require(connect.book.hosts.first)
        #expect(host.title == "calidalab" && host.address == "203.0.113.10" && host.user == "root" && host.os == "ubuntu")
        #expect(try store.isSynced(cloud.id) == true)

        // Listed again: nothing new, nothing for iCloud.
        var changes = 0
        connect.onChange = { changes += 1 }
        await connect.clouds.list(cloud.id)
        #expect(changes == 0 && connect.clouds.status[cloud.id]?.listed != nil)
        // A new droplet, and the old one gone.
        transport.set([(7, "db", "10.0.0.7")])
        var removed: [UUID] = []
        connect.onHostsRemoved = { removed += $0 }
        await connect.clouds.list(cloud.id)
        #expect(connect.book.hosts.map(\.title) == ["db"] && removed == [host.id] && changes == 1)
        // Listed again only once five minutes have passed since it was tried.
        #expect(connect.clouds.listStale().isEmpty)

        // Removed: hosts, group and credentials.
        connect.clouds.remove(cloud.id)
        #expect(connect.book.clouds.isEmpty && connect.book.hosts.isEmpty && connect.book.groups.isEmpty)
        #expect(store.count == 0)
    }

    @Test func aDeviceWithoutTheCredentialsSaysSo() async {
        let connect = model()
        let group = HostGroup(name: "AWS")
        let cloud = CloudInventory(provider: .aws, name: "AWS", groupID: group.id)
        connect.save(cloud, group: group)
        #expect(!connect.clouds.hasCredentials(cloud.id))
        await connect.clouds.list(cloud.id)
        #expect(connect.clouds.status[cloud.id]?.error?.contains("not on this device") == true)
    }

    @Test func theKeychainKeepsCredentialsSyncedOrNot() throws {
        let keychain = CloudKeychain()
        let id = UUID()
        defer { try? keychain.remove(for: id) }
        #expect(try keychain.credentials(for: id) == nil)
        try keychain.save(.accessKey(id: "AKIDEXAMPLE", secret: "s3cret"), for: id, synced: false)
        #expect(try keychain.credentials(for: id) == .accessKey(id: "AKIDEXAMPLE", secret: "s3cret"))
        #expect(try keychain.isSynced(id) == false)
        try keychain.save(.token("dop_v1_test"), for: id, synced: true)
        #expect(try keychain.credentials(for: id) == .token("dop_v1_test"), "one item per inventory, replaced")
        #expect(try keychain.isSynced(id) == true)
        try keychain.remove(for: id)
        #expect(try keychain.credentials(for: id) == nil)
    }
}
