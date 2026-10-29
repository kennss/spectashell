//
//  @file        SharedCheckTests.swift
//  @description One owner check for the signatures asked at once (DeviceOwner.swift's SharedCheck): callers while it
//               runs share its result, or its error, and a caller after it ended starts it again; a check asked alone (a
//               forwarded agent's request) shares no one's and no one shares it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//

import Foundation
import Testing
import SDCoreBridge
@testable import sdTerm

@MainActor
struct SharedCheckTests {
    struct Declined: Error {}

    @Test func callersWhileItRunsShareOneCheck() async throws {
        let check = SharedCheck<Int>()
        var runs = 0
        var release: CheckedContinuation<Void, Never>?
        let work: @MainActor () async throws -> Int = {
            runs += 1
            await withCheckedContinuation { release = $0 }
            return runs
        }
        async let first = check.run(work)
        async let second = check.run(work)
        // Both callers are on the one check before it ends.
        while release == nil || check.joined < 1 { await Task.yield() }
        release?.resume()
        let (a, b) = try await (first, second)
        #expect(a == 1 && b == 1 && runs == 1)
        // After it ended, the next caller checks again.
        release = nil
        async let third = check.run(work)
        while release == nil { await Task.yield() }
        release?.resume()
        #expect(try await third == 2 && runs == 2)
    }

    @Test func aCheckTurnedDownTurnsDownEveryCallerWaiting() async {
        let check = SharedCheck<Int>()
        var release: CheckedContinuation<Void, Never>?
        let work: @MainActor () async throws -> Int = {
            await withCheckedContinuation { release = $0 }
            throw Declined()
        }
        async let first = Result { try await check.run(work) }
        async let second = Result { try await check.run(work) }
        while release == nil || check.joined < 1 { await Task.yield() }
        release?.resume()
        let results = await [first, second]
        #expect(results.allSatisfy { if case .failure(let e) = $0 { e is Declined } else { false } })
    }

    /// A forwarded agent's request is checked on its own: after the login's check on screen, not on its answer; and a
    /// login asked while it is on screen waits and is checked again, not signed on the request's answer.
    @Test func aCheckAloneSharesNoOnesAndNoOneSharesIt() async throws {
        let check = SharedCheck<Int>()
        var runs = 0
        var releases: [CheckedContinuation<Void, Never>] = []
        let work: @MainActor () async throws -> Int = {
            runs += 1
            await withCheckedContinuation { releases.append($0) }
            return runs
        }
        async let login = check.run(work)
        while releases.count < 1 { await Task.yield() }
        async let forwarded = check.run(alone: true, work)
        while check.waited < 1 { await Task.yield() }
        #expect(runs == 1, "the request waits for the login's check")
        releases[0].resume()
        #expect(try await login == 1)
        while releases.count < 2 { await Task.yield() }
        async let secondLogin = check.run(work)
        while check.waited < 2 { await Task.yield() }
        #expect(check.joined == 0 && runs == 2, "a login does not share the request's check")
        releases[1].resume()
        #expect(try await forwarded == 2)
        while releases.count < 3 { await Task.yield() }
        releases[2].resume()
        #expect(try await secondLogin == 3 && check.joined == 0)
    }
}

/// What the owner is told a forwarded agent's request is for (02-CONNECTIONS.md §2): the host that asks and its
/// purpose.
struct ForwardedSignReasonTests {
    @Test func theReasonNamesTheHostAndWhatFor() {
        var question = SCQuestion()
        question.host = "gpu-box"
        question.sign.forwarded = true
        question.sign.purpose = "log in as kennt on another host"
        #expect(TerminalSession.forwardedReason(question) == "let gpu-box log in as kennt on another host with this "
            + "device's key")
        question.sign.purpose = ""
        #expect(TerminalSession.forwardedReason(question) == "let gpu-box sign data with this device's key")
    }
}

private extension Result where Failure == any Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
