//
//  @file        DeviceIdentityTests.swift
//  @description The device key's public half as OpenSSH writes it (DeviceIdentity.swift): ssh-keygen reads the line and
//               gives the same fingerprint, for a P-256 key and an Ed25519 key; and a signature is raw, 64 bytes, and
//               verifies over the data as SSH's algorithm for the key verifies it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Keys here live in memory only: nothing touches the Keychain. The ssh-keygen check runs on the Mac.
//

import CryptoKit
import Foundation
import Testing
@testable import Identity

struct DeviceIdentityTests {
    #if os(macOS)
    /// ssh-keygen's fingerprint of an authorized_keys line.
    private func keygenFingerprint(_ line: String) throws -> String {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("key-\(UUID().uuidString).pub")
        defer { try? FileManager.default.removeItem(at: file) }
        try (line + "\n").write(to: file, atomically: true, encoding: .utf8)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ssh-keygen")
        process.arguments = ["-l", "-E", "sha256", "-f", file.path]
        let out = Pipe()
        process.standardOutput = out
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return text.split(separator: " ").dropFirst().first.map(String.init) ?? text
    }

    @Test func sshKeygenReadsTheLines() throws {
        for identity in [DeviceIdentity.ephemeralP256(comment: "sdTerm on test"), .ephemeralEd25519(comment: "x")] {
            #expect(try keygenFingerprint(identity.authorizedKeysLine) == identity.fingerprint)
            #expect(identity.authorizedKeysLine.hasPrefix(identity.algorithm + " "))
        }
    }
    #endif

    @Test func signaturesAreRawAndVerify() throws {
        let data = Data("session id and request".utf8)
        let p256 = DeviceIdentity.ephemeralP256()
        let raw = try p256.sign(data)
        #expect(raw.count == 64)
        guard case .p256(let key) = p256.key else { Issue.record("not a P-256 key"); return }
        #expect(key.publicKey.isValidSignature(try P256.Signing.ECDSASignature(rawRepresentation: raw), for: data))

        let ed = DeviceIdentity.ephemeralEd25519()
        let sig = try ed.sign(data)
        #expect(sig.count == 64)
        guard case .ed25519(let edKey) = ed.key else { Issue.record("not an Ed25519 key"); return }
        #expect(edKey.publicKey.isValidSignature(sig, for: data))
    }
}
