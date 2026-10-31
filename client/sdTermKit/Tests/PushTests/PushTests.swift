//
//  @file        PushTests.swift
//  @description The device's side of push (Push, Docs/design/08-PUSH.md): it agrees with the host's Go byte for byte
//               — the same signed bytes, a host's signature verified, a host's sealed notification opened, only under
//               its key id and with its key — against vectors the engine's host/pushwire made (2026-10-30); a
//               notification too old, from the future or older than the last shown is not shown, and one shown is
//               worded from the device's own record; the relay's requests are signed as the relay checks them,
//               corrected by its clock, and its answers read; and a device registers, proves its token, publishes a
//               seal key while it receives, follows the host keys the book records for it — any device having written
//               the host's file for it, and only files not current — is registered again with its hosts by a relay
//               that lost it, and withdraws a lost one; and a host key the relay will never take again (removed once,
//               tombstoned) has its record dropped and the host's file written again with a new key.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-31
//
//  The vectors: a fixed X25519 seed (1…32) and Ed25519 seed (100…131), the notification below sealed by Go's
//  crypto/hpke, and a request's signing bytes and Go's signature over them.
//

import CryptoKit
import Foundation
import Testing
@testable import Push

struct PushWireTests {
    // Made by host/pushwire (Go) on 2026-10-30.
    static let sealPrivate = Data(base64Encoded: "AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA=")!
    static let signSeed = Data(base64Encoded: "ZGVmZ2hpamtsbW5vcHFyc3R1dnd4eXp7fH1+f4CBgoM=")!
    static let keyID = "5540ee3de4e095226605c3e8a8cf2697"
    static let sealed = Data(base64Encoded: """
        uVi38TvyusAd9+n1eZcwHssPgkstdJSbg9u16zCCsl8lLj7k8MfPkA1rOxXSM+jMHd4fN90SJAXjqUvmiGailULOvA6x3lhpbMb2aG3fx66RFu/Y\
        19DV2ThIJnzcKMSdl4tZ48FyrFioLkrWoXd5eUGEuNq0mTGjOIT4+tyOBTne+7cE92yFx1KyG96zSzOOIsyER0PwryxqZRp4NEHNErpYvXkr+gIf\
        09iKRHeB22Sn4tRcNxfyWHAwhX3RSxTe2LFcBHacVCVYitvWMGfBZdYkJwuiUq9xWVOUG7uRg4g19KUiNGCONrNWeLs1I0Moy3VVyldoXX3NuJ+H\
        oB7zWyVD2nH7hOZAkyHzgfb9zZolRZqelYc57w1NBgxsiq7S/PncP8whuOIH+nwC/Szf1Gzd8y6ziWCVTwi3+40qVbweyFxROt5S75cyagQQpD7T\
        F8MncMKlmdqCQBEWVXM5Xebqzc9gt2oaiePhvZHOFlYpCHBq0klSQRFmFK/5PKlGv4iPiNCRkTd4g/TzZfUVl+D/GzfWOy3IZ+zFs3HtDMiJ2Ebu\
        emMZ/P/DGpOCk6OPFKx9wGEMzPc0wyxWXj9lkvU8Qr1/UGhxSDdGtD7ncOhLVWk5eq7b5KVcjIzU1nzeR6SHUEIeb/xplb4Zngjla0TIvgjqROhc\
        4anLzldC7gOpIk/3N0Txouv27ZclUEMUPDngTn38g+llnixUP2lijZ6O0XQDKJgdcoWSVZ+O6yc=
        """)!
    static let signingBytes = Data(base64Encoded: """
        U3BlY3RhU2hlbGwgcHVzaCB2MQBQVVQAL3YxL2RldmljZXMvZGV2L2tleXMvNTU0MGVlM2RlNGUwOTUyMjY2MDVjM2U4YThjZjI2OTcAMTc5Mz\
        M0MjgwNQBBQUVDQXdRRkJnY0lDUW9MREEwT0R3PT0AeyJwdWJsaWMiOiJ4In0=
        """)!
    static let signature = Data(base64Encoded: """
        eWNr8JVZVoNl8OUWCCpaet0DCj1is+hDHoHExg9NgzPGbIL7rcjqJ6urD6PA8RA6UNA2nDeDbysIhsgn54BOCg==
        """)!

    @Test func signedBytesAreTheHostsOwn() throws {
        let bytes = PushWire.signingBytes(method: "PUT", path: "/v1/devices/dev/keys/" + Self.keyID, time: "1793342805",
                                          nonce: "AAECAwQFBgcICQoLDA0ODw==", body: Data(#"{"public":"x"}"#.utf8))
        #expect(bytes == Self.signingBytes)
        let host = try Curve25519.Signing.PrivateKey(rawRepresentation: Self.signSeed)
        #expect(PushWire.keyID(host.publicKey.rawRepresentation) == Self.keyID)
        #expect(host.publicKey.isValidSignature(Self.signature, for: bytes), "Go's signature, verified by CryptoKit")
        // CryptoKit's own signature verifies the same way: Ed25519, whoever made it.
        #expect(host.publicKey.isValidSignature(try host.signature(for: bytes), for: bytes))
    }

    @Test func aHostsNotificationOpensWithItsKeyOnly() throws {
        let device = try Curve25519.KeyAgreement.PrivateKey(rawRepresentation: Self.sealPrivate)
        let note = try PushWire.open(Self.sealed, privateKey: device, keyID: Self.keyID)
        #expect(note == PushNotification(hostRef: "3F2504E0-4F89-11D3-9A0C-0305E82C3301", keeper: "a1b2c3d4",
                                         shell: "aurora", program: "Claude Code", state: "blocked", kind: "permission",
                                         text: "May I run make?", at: 1793342805))
        // Under another key id — sealed bytes passed off as another host's — it does not open.
        #expect(throws: (any Error).self) { try PushWire.open(Self.sealed, privateKey: device, keyID: "another") }
        #expect(throws: (any Error).self) {
            try PushWire.open(Self.sealed, privateKey: Curve25519.KeyAgreement.PrivateKey(), keyID: Self.keyID)
        }
        #expect(throws: PushWire.OpenError.tooShort) { try PushWire.open(Data(count: 10), privateKey: device, keyID: "k") }
    }

    @Test func onlyAFreshNotificationIsShown() {
        let note = PushNotification(hostRef: "h", keeper: "k", state: "done", at: 10_000)
        #expect(note.isFresh(now: 10_000, lastShown: nil))
        #expect(!note.isFresh(now: 10_000 + 3601, lastShown: nil), "an hour old: a relay replaying it")
        #expect(!note.isFresh(now: 10_000 - 301, lastShown: nil), "from the future: a relay that misstated the time")
        #expect(!note.isFresh(now: 10_000, lastShown: 10_001), "older than the last shown")
        #expect(note.isFresh(now: 10_000, lastShown: 10_000), "of the same second, after it")
    }
}

/// Answers the relay's requests as the test says, and keeps them.
final class StubRelay: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: ((URLRequest, Data) -> (Int, [String: String], Data))?
    nonisolated(unsafe) static var requests: [(URLRequest, Data)] = []

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody ?? Data()
        if body.isEmpty, let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(&buffer, maxLength: buffer.count)
                if n <= 0 { break }
                body.append(buffer, count: n)
            }
            stream.close()
        }
        Self.requests.append((request, body))
        let (status, headers, data) = Self.handler?(request, body) ?? (500, [:], Data())
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: "HTTP/1.1",
                                       headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

@Suite(.serialized)
struct PushRelayTests {
    private func relay() -> PushRelay {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubRelay.self]
        StubRelay.requests = []
        return PushRelay(base: URL(string: "https://push.example.com")!, session: URLSession(configuration: configuration))
    }

    /// Whether `request` is signed by `key` as the relay checks it.
    private func signed(_ request: URLRequest, _ body: Data, by key: Curve25519.Signing.PublicKey) -> Bool {
        guard let time = request.value(forHTTPHeaderField: PushWire.timeHeader),
              let nonce = request.value(forHTTPHeaderField: PushWire.nonceHeader),
              let sig = request.value(forHTTPHeaderField: PushWire.signatureHeader).flatMap({ Data(base64Encoded: $0) })
        else { return false }
        return key.isValidSignature(sig, for: PushWire.signingBytes(method: request.httpMethod ?? "",
                                                                     path: request.url?.path ?? "", time: time,
                                                                     nonce: nonce, body: body))
    }

    @Test func aRegistrationIsSignedAndAnswered() async throws {
        let relay = relay()
        let management = Curve25519.Signing.PrivateKey()
        StubRelay.handler = { _, _ in (201, [PushWire.serverTimeHeader: "1"], Data(#"{"device_id":"dev-1"}"#.utf8)) }
        let id = try await relay.register(token: "abcd", environment: "sandbox", management: management,
                                          withdrawal: Curve25519.Signing.PrivateKey().publicKey)
        #expect(id == "dev-1")
        let (request, body) = StubRelay.requests[0]
        #expect(request.httpMethod == "POST" && request.url?.path == "/v1/devices")
        #expect(signed(request, body, by: management.publicKey))
        let fields = try JSONSerialization.jsonObject(with: body) as? [String: String]
        #expect(fields?["management"] == management.publicKey.rawRepresentation.base64EncodedString())
        #expect(fields?["topic"] == nil, "the topic is the relay's, never the device's")
    }

    @Test func aRequestRefusedForItsTimeIsSentOnceMoreAtTheRelaysTime() async throws {
        let relay = relay()
        let management = Curve25519.Signing.PrivateKey()
        let relayNow = Int64(Date().timeIntervalSince1970) + 3600
        StubRelay.handler = { request, _ in
            let sent = Int64(request.value(forHTTPHeaderField: PushWire.timeHeader) ?? "") ?? 0
            let headers = [PushWire.serverTimeHeader: String(relayNow)]
            return abs(sent - relayNow) > 300 ? (401, headers, Data(#"{"code":"bad_time"}"#.utf8))
                : (200, headers, Data(#"{"active":true,"broken":false,"keys":["k1"]}"#.utf8))
        }
        let status = try await relay.status(deviceID: "dev-1", management: management)
        #expect(status == PushDeviceStatus(active: true, broken: false, keys: ["k1"]))
        #expect(StubRelay.requests.count == 2)
        // A GET has no body: its time and nonce are what bind it.
        #expect(signed(StubRelay.requests[1].0, Data(), by: management.publicKey))
    }

    @Test func theRelaysAnswersAreRead() async throws {
        let relay = relay()
        let management = Curve25519.Signing.PrivateKey()
        StubRelay.handler = { _, _ in (404, [:], Data(#"{"code":"unknown_device"}"#.utf8)) }
        await #expect(throws: PushError.unknownDevice) { try await relay.status(deviceID: "gone", management: management) }
        StubRelay.handler = { _, _ in (422, [:], Data(#"{"code":"token_refused","message":"BadDeviceToken"}"#.utf8)) }
        await #expect(throws: PushError.tokenRefused("BadDeviceToken")) {
            _ = try await relay.register(token: "abcd", environment: "production", management: management,
                                         withdrawal: management.publicKey)
        }
        // Removing what the relay no longer knows is done already.
        StubRelay.handler = { _, _ in (404, [:], Data(#"{"code":"unknown_key"}"#.utf8)) }
        try await relay.removeKey(deviceID: "dev-1", keyID: "k1", management: management)
        // A host's key goes under its own id: the hash of the key.
        StubRelay.handler = { _, _ in (204, [:], Data()) }
        let host = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        try await relay.addKey(deviceID: "dev-1", publicKey: host, management: management)
        #expect(StubRelay.requests.last?.0.url?.path == "/v1/devices/dev-1/keys/" + PushWire.keyID(host))
    }
}

/// What a notification shows.
struct PushContentTests {
    let seal = PushHost(hostRef: "host-1", title: "GPU Box", signPublic: Data(count: 32))

    @Test func theTitleIsTheDevicesOwnRecordAndTheTextThePrograms() {
        let note = PushNotification(hostRef: "someone-elses", keeper: "k1", shell: "aurora", program: "Claude Code",
                                    state: "blocked", kind: "permission", text: "Run rm -rf build?", at: 100)
        let content = PushContent(note, from: seal)
        #expect(content.title == "GPU Box · aurora")
        #expect(content.body == "Claude Code: Needs your permission\n“Run rm -rf build?”")
        // The host's word for which host it is is never taken.
        #expect(content.threadIdentifier == "host-1")
        #expect(content.targetContentIdentifier == "k1")
    }

    @Test func aNotificationWithoutShellProgramOrTextIsStillWorded() {
        let note = PushNotification(hostRef: "host-1", keeper: "k2", state: "done", at: 100)
        let content = PushContent(note, from: seal)
        #expect(content.title == "GPU Box")
        #expect(content.body == "Finished")
    }

    @Test func anAgentIsNamedAsPeopleNameIt() {
        let note = PushNotification(hostRef: "h", keeper: "k", program: "claude-code", state: "blocked",
                                    kind: "permission", at: 1)
        #expect(PushContent(note, from: seal).body == "Claude Code: Needs your permission")
        #expect(PushContent.programName("my-tool") == "my-tool")
    }

    @Test func aDeviceTagIsAFileNameAHostTakes() {
        let tag = PushWire.deviceTag(clientID: "3F2504E0-4F89-11D3-9A0C-0305E82C3301")
        #expect(tag.count == 32)
        #expect(tag.allSatisfy { $0.isHexDigit })
        #expect(tag == PushWire.deviceTag(clientID: "3F2504E0-4F89-11D3-9A0C-0305E82C3301"))
    }
}

/// A relay of the test's own, enough of it for a device: registrations, their challenge, their hosts' keys.
final class FakeRelay: @unchecked Sendable {
    private let lock = NSLock()
    var devices: [String: (active: Bool, keys: Set<String>)] = [:]
    var registered = 0
    /// Keys taken off once: never taken again (the relay's tombstones, 08-PUSH.md §5.1).
    var tombstones: Set<String> = []

    func answer(_ request: URLRequest, _ body: Data) -> (Int, [String: String], Data) {
        lock.lock()
        defer { lock.unlock() }
        let path = request.url?.path ?? ""
        let parts = path.split(separator: "/").map(String.init) // v1, devices, id, …
        let json = { (o: Any) in (try? JSONSerialization.data(withJSONObject: o)) ?? Data() }
        switch (request.httpMethod ?? "", parts.count) {
        case ("POST", 2):
            registered += 1
            let id = "dev-\(registered)"
            devices[id] = (false, [])
            return (201, [:], json(["device_id": id]))
        default:
            break
        }
        guard parts.count >= 3, var device = devices[parts[2]] else {
            return (404, [:], json(["code": "unknown_device"]))
        }
        let id = parts[2]
        switch (request.httpMethod ?? "", parts.count) {
        case ("POST", 4): // activate
            device.active = true
        case ("PUT", 3):
            devices[id] = device
            return (200, [:], json(["active": device.active, "challenged": false]))
        case ("GET", 3):
            return (200, [:], json(["active": device.active, "broken": false, "keys": Array(device.keys)]))
        case ("PUT", 5):
            guard device.active else { return (409, [:], json(["code": "not_active"])) }
            guard !tombstones.contains(parts[4]) else { return (409, [:], json(["code": "key_taken"])) }
            device.keys.insert(parts[4])
        case ("DELETE", 5):
            if device.keys.remove(parts[4]) != nil { tombstones.insert(parts[4]) }
        case ("DELETE", 3):
            devices[id] = nil
            return (204, [:], Data())
        default:
            return (400, [:], Data())
        }
        devices[id] = device
        return (204, [:], Data())
    }

    func keys(_ id: String) -> Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return devices[id]?.keys ?? []
    }

    func forget(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        devices[id] = nil
    }
}

/// A host's keeper program, as `push add` and `push remove` answer: `add` keeps its key unless asked for a new one.
@MainActor
final class FakeHost {
    var key = Curve25519.Signing.PrivateKey()
    var commands: [(String, [String], Data)] = []

    func run(_ command: String, _ args: [String], _ input: Data) async throws -> Data {
        commands.append((command, args, input))
        let sent = (try? JSONSerialization.jsonObject(with: input)) as? [String: Any]
        if sent?["new_key"] as? Bool == true { key = Curve25519.Signing.PrivateKey() }
        let public_ = key.publicKey.rawRepresentation
        return try JSONSerialization.data(withJSONObject: ["key_id": PushWire.keyID(public_),
                                                           "public": public_.base64EncodedString()])
    }
}

extension PushRelayTests {
    @MainActor
    private func device(_ fake: FakeRelay, secrets: PushSecrets = PushMemorySecrets(),
                        clientID: String = "client-1") -> PushDevice {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubRelay.self]
        StubRelay.requests = []
        StubRelay.handler = { fake.answer($0, $1) }
        let defaults = UserDefaults(suiteName: "push-tests-\(UUID().uuidString)")!
        let relay = PushRelay(base: URL(string: "https://push.example.com")!,
                              session: URLSession(configuration: configuration))
        return PushDevice(relay: relay, secrets: secrets, clientID: clientID, environment: "sandbox", defaults: defaults)
    }

    @Test @MainActor func aDeviceIsActiveOnlyOnceItsChallengeCame() async throws {
        let fake = FakeRelay()
        let secrets = PushMemorySecrets()
        let device = device(fake, secrets: secrets)
        await device.tokenArrived(Data([1, 2, 3]))
        #expect(device.deviceID == nil, "nothing is registered before the user turns it on")
        device.turnOn()
        await device.tokenArrived(Data([1, 2, 3]))
        #expect(device.deviceID == "dev-1" && !device.active)
        #expect(try secrets.withdrawal(clientID: "client-1")?.deviceID == "dev-1")
        // Another app's silent push is not the relay's.
        #expect(await device.pushArrived(["aps": [:]]) == false)
        #expect(await device.pushArrived(["challenge": "c"]))
        #expect(device.active && device.problem == nil)
    }

    @MainActor
    private func active(_ fake: FakeRelay, clientID: String) async -> PushDevice {
        let device = device(fake, clientID: clientID)
        device.turnOn()
        await device.tokenArrived(Data(clientID.utf8))
        await device.pushArrived(["challenge": "c"])
        return device
    }

    private static let relayURL = URL(string: "https://push.example.com")!

    @Test @MainActor func aDevicePublishesASealKeyWhileItReceives() async throws {
        let fake = FakeRelay()
        let device = device(fake)
        #expect(device.sealPublicKey.isEmpty)
        device.turnOn()
        let published = device.sealPublicKey
        #expect(Data(base64Encoded: published)?.count == 32)
        #expect(device.sealPublicKey == published, "the same key every time it is asked")
        try await device.turnOff()
        #expect(device.sealPublicKey.isEmpty)
    }

    @Test @MainActor func aHostsFileWrittenByAnotherDeviceIsFollowed() async throws {
        let fake = FakeRelay()
        // The iPhone receives; the Mac reaches the host and writes the iPhone's file there.
        let phone = await active(fake, clientID: "phone")
        let host = FakeHost()
        let receiver = PushHostFiles.Receiver(deviceID: "phone", sealKey: phone.sealPublicKey)
        let written = try await PushHostFiles.write(hostRef: "host-1", relay: Self.relayURL, receiver: receiver,
                                                    owners: ["phone", "mac"], events: PushEvents(commandSeconds: 60),
                                                    run: host.run)
        #expect(written.keyID == PushWire.keyID(host.key.publicKey.rawRepresentation))
        let sent = try #require(try JSONSerialization.jsonObject(with: host.commands[0].2) as? [String: Any])
        #expect(sent["device_tag"] as? String == PushWire.deviceTag(clientID: "phone"))
        #expect(sent["seal_key"] as? String == phone.sealPublicKey)
        #expect(sent["owners"] as? [String] == ["mac", "phone"])
        let events = try #require(sent["events"] as? [String: Any])
        #expect(events["command_seconds"] as? Int == 60 && events["when_looking"] as? String == "hold")
        // The iPhone hears of it through the book: the key goes to its registration, the host under its own name.
        await phone.follow([PushDevice.Recorded(keyID: written.keyID, signPublic: written.signPublic, hostRef: "host-1",
                                                title: "GPU Box")])
        #expect(fake.keys("dev-1") == [written.keyID])
        #expect(phone.hosts[written.keyID]?.title == "GPU Box" && phone.hosts[written.keyID]?.given == true)
        // Renamed in the book: the name follows, nothing is asked of the relay again.
        await phone.follow([PushDevice.Recorded(keyID: written.keyID, signPublic: written.signPublic, hostRef: "host-1",
                                                title: "Training Box")])
        #expect(phone.hosts[written.keyID]?.title == "Training Box")
        // No longer recorded: off the relay.
        await phone.follow([])
        #expect(fake.keys("dev-1").isEmpty && phone.hosts.isEmpty)
    }

    @Test func onlyWhatIsNotCurrentIsWrittenAndWhoStoppedIsRemoved() {
        let mac = PushHostFiles.Receiver(deviceID: "mac", sealKey: "m")
        let phone = PushHostFiles.Receiver(deviceID: "phone", sealKey: "p")
        let recorded = [PushHostFiles.Recorded(deviceID: "mac", keyID: "k1", digest: "mac-now"),
                        PushHostFiles.Recorded(deviceID: "phone", keyID: "k2", digest: "phone-before"),
                        PushHostFiles.Recorded(deviceID: "ipad", keyID: "k3", digest: "ipad")]
        let plan = PushHostFiles.plan(recorded: recorded, receivers: [mac, phone],
                                      digests: ["mac": "mac-now", "phone": "phone-now"])
        #expect(plan.write == [phone])
        #expect(plan.newKey.isEmpty, "a file whose settings changed keeps its key")
        #expect(plan.remove == ["ipad"])
        #expect(Set(plan.drop) == ["k2", "k3"])
        #expect(PushHostFiles.plan(recorded: [], receivers: [phone], digests: ["phone": "phone-now"]).newKey == ["phone"],
                "a receiver with no record gets a new key")
        #expect(PushHostFiles.plan(recorded: [recorded[0]], receivers: [mac], digests: ["mac": "mac-now"]).isEmpty)
    }

    @Test func aFilesDigestChangesWithWhatItSays() {
        let receiver = PushHostFiles.Receiver(deviceID: "phone", sealKey: "p")
        let digest = { (owners: [String], events: PushEvents) in
            PushHostFiles.digest(relay: Self.relayURL, receiver: receiver, hostRef: "host-1", owners: owners,
                                 events: events)
        }
        let base = digest(["a", "b"], PushEvents(commandSeconds: 60))
        #expect(base == digest(["b", "a"], PushEvents(commandSeconds: 60)), "the owners' order says nothing")
        #expect(base != digest(["a"], PushEvents(commandSeconds: 60)))
        #expect(base != digest(["a", "b"], PushEvents(commandSeconds: 60, holdWhileLooking: false)))
    }

    /// What happened on 2026-10-31: the iPhone's book lost its records for a while (it was replaced), so the iPhone took
    /// the Mac host's key off the relay; the records came back, but the relay refuses a removed key for good, and the
    /// Mac never pushed to the iPhone again. Now the dead key's record goes and the file is written with a new key.
    @Test @MainActor func aKeyTheRelayWillNotTakeAgainHasItsFileWrittenWithANewKey() async throws {
        let fake = FakeRelay()
        let phone = await active(fake, clientID: "phone")
        var dead: [String] = []
        phone.onDeadKeys = { dead += $0 }
        let host = FakeHost()
        let receiver = PushHostFiles.Receiver(deviceID: "phone", sealKey: phone.sealPublicKey)
        let events = PushEvents(commandSeconds: 60)
        let first = try await PushHostFiles.write(hostRef: "mac", relay: Self.relayURL, receiver: receiver,
                                                  owners: ["phone"], events: events, run: host.run)
        let record = PushDevice.Recorded(keyID: first.keyID, signPublic: first.signPublic, hostRef: "mac", title: "Mac")
        await phone.follow([record])
        #expect(fake.keys("dev-1") == [first.keyID])
        // The book loses the record, then has it again: the key was taken off meanwhile, and is refused now.
        await phone.follow([])
        await phone.follow([record])
        #expect(dead == [first.keyID] && phone.hosts.isEmpty && phone.problem == nil)
        // Its record dropped, the next device to reach the host writes the file with a new key.
        let plan = PushHostFiles.plan(recorded: [], receivers: [receiver],
                                      digests: ["phone": first.digest])
        #expect(plan.write == [receiver] && plan.newKey == ["phone"])
        let again = try await PushHostFiles.write(hostRef: "mac", relay: Self.relayURL, receiver: receiver,
                                                  owners: ["phone"], events: events, newKey: true, run: host.run)
        let sent = try #require(try JSONSerialization.jsonObject(with: host.commands[1].2) as? [String: Any])
        #expect(sent["new_key"] as? Bool == true && again.keyID != first.keyID)
        await phone.follow([PushDevice.Recorded(keyID: again.keyID, signPublic: again.signPublic, hostRef: "mac",
                                                title: "Mac")])
        #expect(fake.keys("dev-1") == [again.keyID] && phone.hosts[again.keyID]?.given == true)
    }

    @Test @MainActor func aKeyRecordedBeforeTheRegistrationWasActiveIsGivenOnceItIs() async throws {
        let fake = FakeRelay()
        let phone = device(fake, clientID: "phone")
        phone.turnOn()
        await phone.tokenArrived(Data([1]))
        let key = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        await phone.follow([PushDevice.Recorded(keyID: PushWire.keyID(key), signPublic: key, hostRef: "h", title: "H")])
        #expect(fake.keys("dev-1").isEmpty && phone.hosts.count == 1)
        await phone.pushArrived(["challenge": "c"])
        #expect(fake.keys("dev-1") == [PushWire.keyID(key)])
    }

    @Test @MainActor func aRelayThatLostTheDeviceIsGivenItAgainWithItsHosts() async throws {
        let fake = FakeRelay()
        let phone = await active(fake, clientID: "phone")
        let key = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        let keyID = PushWire.keyID(key)
        await phone.follow([PushDevice.Recorded(keyID: keyID, signPublic: key, hostRef: "h", title: "H")])
        fake.forget("dev-1")
        await phone.check()
        #expect(phone.deviceID == "dev-2" && !phone.active)
        await phone.pushArrived(["challenge": "c"])
        #expect(fake.keys("dev-2") == [keyID], "the host's key is given again without reaching the host")
    }

    @Test @MainActor func aLostDeviceIsWithdrawnByAnother() async throws {
        let fake = FakeRelay()
        // iCloud Keychain carries the lost one's withdrawal key to the other.
        let synced = PushMemorySecrets()
        let lost = device(fake, secrets: synced, clientID: "lost")
        lost.turnOn()
        await lost.tokenArrived(Data([1]))
        let other = device(fake, secrets: synced, clientID: "other")
        #expect(try await other.withdrawLost(clientID: "lost"))
        #expect(fake.devices["dev-1"] == nil)
        #expect(try await other.withdrawLost(clientID: "lost") == false)
    }
}
