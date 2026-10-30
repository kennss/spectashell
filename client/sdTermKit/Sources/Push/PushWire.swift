//
//  @file        PushWire.swift
//  @description What a device and SpectaShell's push relay say to each other, and how a host's notification is
//               opened on the device (Docs/design/08-PUSH.md §4.5, §5.1, §6): the bytes every request is signed
//               over, a key's id, the notification sealed on the host with HPKE to the key this device made for that
//               host, and whether one opened is fresh enough to show. The host's side is the engine's
//               host/pushwire (Go); the two must agree byte for byte, which PushWireTests checks against vectors
//               made by it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  Signed: the domain, method, path, time and nonce, each followed by NUL, then the raw body. Sealed: HPKE base mode,
//  DHKEM(X25519, HKDF-SHA256), HKDF-SHA256, ChaCha20-Poly1305 (CryptoKit's Curve25519_SHA256_ChachaPoly), info the
//  domain, NUL, the host's key id; the 32-byte encapsulated key, then the ciphertext; the plaintext JSON padded with
//  spaces to 512 bytes.
//
//  This module links CryptoKit and Foundation alone: the Notification Service Extension uses it, with about 24 MB and
//  30 seconds, and never the core.
//

import CryptoKit
import Foundation

public enum PushWire {
    public static let domain = "SpectaShell push v1"
    public static let timeHeader = "X-Push-Time"
    public static let nonceHeader = "X-Push-Nonce"
    public static let signatureHeader = "X-Push-Signature"
    public static let keyHeader = "X-Push-Key"
    public static let serverTimeHeader = "X-Push-Server-Time"
    public static let encapsulatedKeySize = 32

    /// What a request is signed over.
    public static func signingBytes(method: String, path: String, time: String, nonce: String, body: Data) -> Data {
        var out = Data()
        for part in [domain, method, path, time, nonce] {
            out.append(Data(part.utf8))
            out.append(0)
        }
        out.append(body)
        return out
    }

    /// A public key's id: the hex of the first 16 bytes of its SHA-256.
    public static func keyID(_ publicKey: Data) -> String {
        SHA256.hash(data: publicKey).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// A device's tag on its hosts — the name of its registration's file there (08-PUSH.md §3.2): the hex of the first
    /// 16 bytes of the SHA-256 of its client id, so the file's name is safe whatever the id is.
    public static func deviceTag(clientID: String) -> String {
        SHA256.hash(data: Data(clientID.utf8)).prefix(16).map { String(format: "%02x", $0) }.joined()
    }

    /// The HPKE info a host's notifications are sealed with: bound to its key id.
    static func info(keyID: String) -> Data {
        var info = Data(domain.utf8)
        info.append(0)
        info.append(Data(keyID.utf8))
        return info
    }

    public enum OpenError: Error, Equatable {
        case tooShort, notJSON
    }

    /// Opens what a host sealed with this device's key for it, as the extension does.
    public static func open(_ sealed: Data, privateKey: Curve25519.KeyAgreement.PrivateKey,
                            keyID: String) throws -> PushNotification {
        guard sealed.count > encapsulatedKeySize else { throw OpenError.tooShort }
        var recipient = try HPKE.Recipient(privateKey: privateKey, ciphersuite: .Curve25519_SHA256_ChachaPoly,
                                           info: info(keyID: keyID),
                                           encapsulatedKey: sealed.prefix(encapsulatedKeySize))
        let plain = try recipient.open(sealed.dropFirst(encapsulatedKeySize))
        // The padding is spaces after the JSON, which a decoder takes as whitespace.
        guard let note = try? JSONDecoder().decode(PushNotification.self, from: plain) else {
            throw OpenError.notJSON
        }
        return note
    }
}

/// A notification as a host sealed it (host/pushwire's Notification).
public struct PushNotification: Codable, Equatable, Sendable {
    public var v: Int
    public var hostRef: String
    public var keeper: String
    public var shell: String?
    public var program: String?
    /// blocked, done, notify, command.
    public var state: String
    /// With blocked: permission, question, auth.
    public var kind: String?
    /// A program's own words, cleaned on the host; shown as the program's, never as the title.
    public var text: String?
    /// Unix seconds, by the relay's clock.
    public var at: Int64

    enum CodingKeys: String, CodingKey {
        case v, keeper, shell, program, state, kind, text, at
        case hostRef = "host_ref"
    }

    public init(v: Int = 1, hostRef: String, keeper: String, shell: String? = nil, program: String? = nil,
                state: String, kind: String? = nil, text: String? = nil, at: Int64) {
        self.v = v
        self.hostRef = hostRef
        self.keeper = keeper
        self.shell = shell
        self.program = program
        self.state = state
        self.kind = kind
        self.text = text
        self.at = at
    }

    /// Whether it may be shown at `now` (Unix seconds), the last of its keeper shown being `lastShown` (08-PUSH.md
    /// §4.4, §6): no older than an hour — a relay replaying an old one — no more than 5 minutes ahead — a relay that
    /// had a host date one ahead to send at will — and not older than the last shown (one of the same second may
    /// follow: a permission request right after "Finished").
    public func isFresh(now: Int64, lastShown: Int64?) -> Bool {
        guard at >= now - 3600, at <= now + 300 else { return false }
        if let lastShown, at < lastShown { return false }
        return true
    }
}
