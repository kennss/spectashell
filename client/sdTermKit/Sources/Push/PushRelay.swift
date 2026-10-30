//
//  @file        PushRelay.swift
//  @description A device's requests to SpectaShell's push relay (Docs/design/08-PUSH.md §3.1, §5.1): register its APNs
//               token and prove it with the challenge the relay sends by a silent push, refresh it, ask its state,
//               add and remove its hosts' keys, withdraw — each signed with the device's management key, or for
//               withdrawing with its withdrawal key too, over the method, path, time, nonce and raw body.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  The time sent is the relay's: every answer says it (X-Push-Server-Time), and a request refused for its time is sent
//  once more with the difference corrected — a device's clock is rarely off, but a request outside the relay's window
//  would otherwise fail every time.
//
//  Answers: the relay's JSON errors carry a stable `code`; 404 `unknown_device` means the registration is gone (the
//  store lost, or withdrawn elsewhere): the device registers again (PushError.unknownDevice).
//

import CryptoKit
import Foundation

public enum PushError: Error, Equatable {
    /// The relay does not know this device: register again.
    case unknownDevice
    /// APNs refused the token at registration (its reason: usually the wrong environment).
    case tokenRefused(String)
    /// The relay refused the request: its status and code.
    case refused(Int, String)
    /// The relay's answer could not be read.
    case badAnswer
}

/// The device's registration, as the relay knows it.
public struct PushDeviceStatus: Codable, Equatable, Sendable {
    public var active: Bool
    public var broken: Bool
    public var keys: [String]
}

/// A client of one relay.
public actor PushRelay {
    public let base: URL
    private let session: URLSession
    private var offset: Int64 = 0 // the relay's clock minus ours, seconds
    private let userAgent: String

    public init(base: URL, session: URLSession = .shared, userAgent: String = "SpectaShell") {
        self.base = base
        self.session = session
        self.userAgent = userAgent
    }

    /// Registers `token`; APNs then brings the challenge by a silent push, which `activate` returns. The answer is
    /// the device's id at the relay.
    public func register(token: String, environment: String, management: Curve25519.Signing.PrivateKey,
                         withdrawal: Curve25519.Signing.PublicKey) async throws -> String {
        let body = try JSONSerialization.data(withJSONObject: [
            "token": token, "environment": environment,
            "management": management.publicKey.rawRepresentation.base64EncodedString(),
            "withdrawal": withdrawal.rawRepresentation.base64EncodedString(),
        ], options: [.sortedKeys])
        let (status, data) = try await send("POST", "/v1/devices", body: body, key: management)
        guard status == 201 else { throw Self.error(status, data) }
        guard let id = (try? JSONSerialization.jsonObject(with: data) as? [String: String])?["device_id"] else {
            throw PushError.badAnswer
        }
        return id
    }

    /// Returns the challenge the silent push brought: the registration is then active.
    public func activate(deviceID: String, challenge: String, management: Curve25519.Signing.PrivateKey) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["challenge": challenge])
        let (status, data) = try await send("POST", "/v1/devices/\(deviceID)/activate", body: body, key: management)
        guard status == 204 else { throw Self.error(status, data) }
    }

    /// Refreshes the token and the time last seen; a new token is proven again by a new challenge (`challenged`).
    public func refresh(deviceID: String, token: String, environment: String,
                        management: Curve25519.Signing.PrivateKey) async throws -> (active: Bool, challenged: Bool) {
        let body = try JSONSerialization.data(withJSONObject: ["token": token, "environment": environment],
                                              options: [.sortedKeys])
        let (status, data) = try await send("PUT", "/v1/devices/\(deviceID)", body: body, key: management)
        guard status == 200 else { throw Self.error(status, data) }
        let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Bool]
        return (answer?["active"] ?? false, answer?["challenged"] ?? false)
    }

    public func status(deviceID: String, management: Curve25519.Signing.PrivateKey) async throws -> PushDeviceStatus {
        let (status, data) = try await send("GET", "/v1/devices/\(deviceID)", body: Data(), key: management)
        guard status == 200 else { throw Self.error(status, data) }
        guard let answer = try? JSONDecoder().decode(PushDeviceStatus.self, from: data) else { throw PushError.badAnswer }
        return answer
    }

    /// Adds a host's public key (its id is a hash of it: adding it again changes nothing).
    public func addKey(deviceID: String, publicKey: Data, management: Curve25519.Signing.PrivateKey) async throws {
        let keyID = PushWire.keyID(publicKey)
        let body = try JSONSerialization.data(withJSONObject: ["public": publicKey.base64EncodedString()])
        let (status, data) = try await send("PUT", "/v1/devices/\(deviceID)/keys/\(keyID)", body: body, key: management)
        guard status == 204 else { throw Self.error(status, data) }
    }

    /// Removes a host's key: its next push is answered 410 and the host deletes its file. A key the relay no longer
    /// knows is removed already.
    public func removeKey(deviceID: String, keyID: String, management: Curve25519.Signing.PrivateKey) async throws {
        let (status, data) = try await send("DELETE", "/v1/devices/\(deviceID)/keys/\(keyID)", body: Data(),
                                            key: management)
        guard status == 204 || status == 404 else { throw Self.error(status, data) }
    }

    /// Withdraws the registration with every host's key — with the management key, or another device's withdrawal key
    /// for a lost one. A registration the relay no longer knows is withdrawn already.
    public func withdraw(deviceID: String, key: Curve25519.Signing.PrivateKey) async throws {
        let (status, data) = try await send("DELETE", "/v1/devices/\(deviceID)", body: Data(), key: key)
        guard status == 204 || status == 404 else { throw Self.error(status, data) }
    }

    // MARK: Sending

    private func send(_ method: String, _ path: String, body: Data,
                      key: Curve25519.Signing.PrivateKey) async throws -> (Int, Data) {
        var (status, data) = try await sendOnce(method, path, body: body, key: key)
        if status == 401, Self.code(data) == "bad_time" {
            // The answer corrected the clock; once more.
            (status, data) = try await sendOnce(method, path, body: body, key: key)
        }
        return (status, data)
    }

    private func sendOnce(_ method: String, _ path: String, body: Data,
                          key: Curve25519.Signing.PrivateKey) async throws -> (Int, Data) {
        let time = String(Int64(Date().timeIntervalSince1970) + offset)
        let nonce = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
        let signature = try key.signature(for: PushWire.signingBytes(method: method, path: path, time: time,
                                                                     nonce: nonce, body: body))
        var request = URLRequest(url: base.appending(path: path))
        request.httpMethod = method
        request.httpBody = body.isEmpty ? nil : body
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(time, forHTTPHeaderField: PushWire.timeHeader)
        request.setValue(nonce, forHTTPHeaderField: PushWire.nonceHeader)
        request.setValue(signature.base64EncodedString(), forHTTPHeaderField: PushWire.signatureHeader)
        request.timeoutInterval = 15
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw PushError.badAnswer }
        if let said = http.value(forHTTPHeaderField: PushWire.serverTimeHeader), let t = Int64(said) {
            offset = t - Int64(Date().timeIntervalSince1970)
        }
        return (http.statusCode, data)
    }

    private static func code(_ data: Data) -> String {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["code"] as? String ?? ""
    }

    private static func error(_ status: Int, _ data: Data) -> PushError {
        let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let code = answer?["code"] as? String ?? ""
        switch (status, code) {
        case (404, "unknown_device"): return .unknownDevice
        case (422, "token_refused"): return .tokenRefused(answer?["message"] as? String ?? "")
        default: return .refused(status, code)
        }
    }
}
