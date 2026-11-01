//
//  @file        SecretFieldTests.swift
//  @description A connection's secret fields take the system's AutoFill (Dialogs.question, SDDialog's Field.Content):
//               a password or a passphrase is a password field, a host's question for a one-time code a code field,
//               a question the host echoes plain text — so the user's own password manager can fill them while
//               SpectaShell stores nothing (Kennt, 2026-11-01).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-01
//  @lastUpdated 2026-11-01
//

import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct SecretFieldTests {
    private func field(_ kind: SCSecretQuestion.Kind, prompt: String = "", echo: Bool = false) throws
        -> DialogContent.Field {
        let q = SCQuestion.with {
            $0.id = 1
            $0.host = "sam@studio"
            $0.secret = SCSecretQuestion.with {
                $0.kind = kind
                $0.prompt = prompt
                $0.echo = echo
            }
        }
        let content = try #require(Dialogs.question(q, tile: .kind(.linux, .hue(242)), answer: { _, _ in }))
        return try #require(content.field)
    }

    @Test func aPasswordIsFilledAsAPassword() throws {
        #expect(try field(.password).filledAs == .password)
    }

    @Test func aKeysPassphraseIsFilledAsAPassword() throws {
        #expect(try field(.passphrase, prompt: "/Users/Shared/sam/.ssh/id_ed25519").filledAs == .password)
    }

    @Test func aHostsQuestionForACodeIsFilledAsACode() throws {
        for prompt in ["Verification code: ", "OTP:", "Token code:", "Enter your one-time passcode:"] {
            #expect(try field(.prompt, prompt: prompt).filledAs == .oneTimeCode, "\(prompt)")
        }
    }

    @Test func aHostsOtherSecretQuestionIsFilledAsAPassword() throws {
        #expect(try field(.prompt, prompt: "Password: ").filledAs == .password)
    }

    @Test func aQuestionTheHostEchoesIsPlainText() throws {
        #expect(try field(.prompt, prompt: "Username: ", echo: true).filledAs == .text)
    }

    @Test func aNameIsNeverFilled() {
        #expect(DialogContent.Field(label: "Name", secure: false).filledAs == .text)
    }
}
