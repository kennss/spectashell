//
//  @file        KeyTextTests.swift
//  @description How keys are written on the screens (KeyText in HostEditorSheet.swift): a key's type as people name it —
//               an ECDSA key by its curve, "ECDSA P-256", which as "ECDSA NISTP256" wrapped in Known Hosts' type column
//               on the iPad (2026-10-23) — from a key line or the type alone; a key line rebuilt from its blob; and
//               OpenSSH's fingerprint.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//

import CryptoKit
import Foundation
import Testing
@testable import sdTerm

struct KeyTextTests {
    @Test func aKeysTypeIsNamedAsPeopleNameIt() {
        #expect(KeyText.algorithm("ssh-ed25519 AAAA") == "ED25519")
        #expect(KeyText.algorithm("ssh-rsa") == "RSA")
        #expect(KeyText.algorithm("ecdsa-sha2-nistp256 AAAA") == "ECDSA P-256")
        #expect(KeyText.algorithm("ecdsa-sha2-nistp521") == "ECDSA P-521")
        #expect(KeyText.algorithm("sk-ssh-ed25519@openssh.com") == "sk-ssh-ed25519@openssh.com")
    }

    @Test func aKeyLineComesBackFromItsBlob() {
        let key = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        var blob = Data()
        for field in [Data("ssh-ed25519".utf8), key] {
            blob.append(contentsOf: withUnsafeBytes(of: UInt32(field.count).bigEndian, Array.init))
            blob.append(field)
        }
        let base64 = blob.base64EncodedString()
        #expect(KeyText.line(blob: base64) == "ssh-ed25519 " + base64)
        #expect(KeyText.line(blob: "not base64") == "")
        #expect(KeyText.line(blob: Data([0, 0, 0, 9, 1]).base64EncodedString()) == "", "a type longer than the blob")
        let digest = Data(SHA256.hash(data: blob)).base64EncodedString().replacingOccurrences(of: "=", with: "")
        #expect(KeyText.fingerprint("ssh-ed25519 " + base64) == "SHA256:" + digest)
    }
}
