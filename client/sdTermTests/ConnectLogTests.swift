//
//  @file        ConnectLogTests.swift
//  @description A pane's connection log (TerminalHandle.noteProgress, ConnectLog.swift, Docs/design/02-CONNECTIONS.md
//               §2): lines kept by attempt, each attempt dated from its first line, the stage following the lines that
//               name one, and the oldest attempts let go past `ConnectLine.kept` lines, never the one in progress; and
//               the log as text, for Copy.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//

import Foundation
import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct ConnectLogTests {
    private func line(_ text: String, _ stage: SCConnectProgress.Stage = .unspecified, ms: UInt32 = 0,
                      first: Bool = false) -> SCConnectProgress {
        SCConnectProgress.with { $0.terminalID = 1; $0.stage = stage; $0.line = text; $0.elapsedMs = ms; $0.first = first }
    }

    @Test func linesAreKeptByAttemptAndTheStageFollowsThem() {
        let handle = TerminalHandle(id: 1, destination: SCDestination.with { $0.host = "box" })
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        handle.noteProgress(line("Connecting to box", .reaching, first: true), at: start)
        handle.noteProgress(line("Reached box:22 in 12 ms", .reaching, ms: 12), at: start.addingTimeInterval(0.012))
        handle.noteProgress(line("box presented its key", .hostKey, ms: 20), at: start.addingTimeInterval(0.02))
        // A line that names no stage stays in the one it is in.
        handle.noteProgress(line("Could not connect: refused", ms: 25), at: start.addingTimeInterval(0.025))
        #expect(handle.connectStage == .hostKey)
        #expect(handle.connectLog.map(\.stage) == [.reaching, .reaching, .hostKey, .hostKey])

        // Connecting again is a second attempt, dated from its own first line, which came 500 ms into it.
        let again = start.addingTimeInterval(60)
        handle.noteProgress(line("Using the connection another pane opened", .login, ms: 500, first: true), at: again)
        #expect(handle.connectLog.map(\.attempt) == [1, 1, 1, 1, 2])
        #expect(handle.connectLog.first?.began == start)
        #expect(handle.connectLog.last?.began == again.addingTimeInterval(-0.5))
        #expect(handle.connectStage == .login)
        #expect(Set(handle.connectLog.map(\.id)).count == handle.connectLog.count)
    }

    @Test func theOldestAttemptsGoNeverTheOneInProgress() {
        let handle = TerminalHandle(id: 1, destination: SCDestination.with { $0.host = "box" })
        for attempt in 0..<3 {
            for n in 0..<(ConnectLine.kept / 2) {
                handle.noteProgress(line("attempt \(attempt) line \(n)", .reaching, first: n == 0))
            }
        }
        #expect(Set(handle.connectLog.map(\.attempt)) == [2, 3])
        // One attempt longer than the whole log keeps all its lines.
        let long = TerminalHandle(id: 2, destination: SCDestination.with { $0.host = "box" })
        for n in 0..<(ConnectLine.kept + 10) {
            long.noteProgress(line("line \(n)", .reaching, first: n == 0))
        }
        #expect(long.connectLog.count == ConnectLine.kept + 10)
    }

    @Test func theLogAsTextHasEachAttemptUnderItsTime() {
        let handle = TerminalHandle(id: 1, destination: SCDestination.with { $0.host = "box" })
        handle.noteProgress(line("Connecting to box", .reaching, first: true))
        handle.noteProgress(line("Could not connect: refused", ms: 7))
        handle.noteProgress(line("Connecting to box", .reaching, first: true))
        let text = ConnectLogView.text(of: handle.connectLog).split(separator: "\n", omittingEmptySubsequences: false)
        #expect(text.count == 6)
        #expect(text[0].hasPrefix("Connecting at ") && text[1] == "+0 ms  Connecting to box")
        #expect(text[2] == "+7 ms  Could not connect: refused" && text[3].isEmpty && text[4].hasPrefix("Connecting at "))
    }
}
