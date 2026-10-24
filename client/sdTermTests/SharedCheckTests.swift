//
//  @file        SharedCheckTests.swift
//  @description One owner check for the signatures asked at once (DeviceOwner.swift's SharedCheck): callers while it
//               runs share its result, or its error, and a caller after it ended starts it again.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-24
//

import Foundation
import Testing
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
}

private extension Result where Failure == any Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}
