//
//  @file        HostKeyQuestionTests.swift
//  @description Trust's question for a host key never seen (Dialogs.question): a key trusted already for another name
//               says so — most likely the machine by another address — and a key no one has seen keeps the first
//               connection's warning, so it keeps its weight (a review of 2026-10-27).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-27
//

import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct HostKeyQuestionTests {
    private func question(knownAs: [String]) -> DialogContent? {
        let q = SCQuestion.with {
            $0.id = 1
            $0.host = "root@100.64.0.10"
            $0.hostKey = SCHostKeyQuestion.with {
                $0.algorithm = "ssh-ed25519"
                $0.fingerprint = "SHA256:abc"
                $0.knownAs = knownAs
            }
        }
        return Dialogs.question(q, tile: .kind(.linux, .hue(242)), answer: { _, _ in })
    }

    @Test func aKeyTrustedForAnotherAddressIsSaidToBeKnown() throws {
        let content = try #require(question(knownAs: ["203.0.113.10"]))
        #expect(content.kicker == "Already known key")
        #expect(content.paragraphs.joined().contains("already trusted for 203.0.113.10"))
    }

    @Test func aKeyNoOneHasSeenKeepsTheFirstConnectionsWarning() throws {
        let content = try #require(question(knownAs: []))
        #expect(content.kicker == "First connection")
        #expect(content.paragraphs.joined().contains("has not connected to root@100.64.0.10 before"))
    }
}
