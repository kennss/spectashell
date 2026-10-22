//
//  @file        CoreTests.swift
//  @description SDCore through its Swift handle (Core.swift), end to end on the Mac: Start answers Ready, a local
//               shell in a real keeper opens, what is typed comes back in its frames, and Close ends it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Needs the keeper program: SDTERM_TEST_KEEPER names it (scripts/build-keeper.sh builds one); without it the test
//  is skipped. Keepers go to a private folder of the test's own (Start.keepers_override).
//

#if os(macOS)
import Foundation
import SDCoreBridge
import Testing
import TerminalKit

/// Collects what SDCore sends, and acknowledges every frame as the app does.
private final class Inbox: @unchecked Sendable {
    private let lock = NSLock()
    private var messages: [SCCoreToApp] = []
    private var rows: [UInt64: [UInt32: String]] = [:]
    var core: Core?

    func receive(_ message: SCCoreToApp) {
        lock.lock()
        messages.append(message)
        var ack: TKTerminalAck?
        if case .frame(let frame)? = message.kind {
            if frame.startOver || rows[frame.terminalID] == nil { rows[frame.terminalID] = [:] }
            for row in frame.changedRows {
                rows[frame.terminalID]?[row.index] = row.line.runs.map(\.text).joined()
            }
            ack = TKTerminalAck.with { $0.terminalID = frame.terminalID; $0.seq = frame.seq }
        }
        lock.unlock()
        if let ack { core?.send(SCAppToCore.with { $0.ack = ack }) }
    }

    func first(where match: (SCCoreToApp) -> Bool) -> SCCoreToApp? {
        lock.lock()
        defer { lock.unlock() }
        return messages.first(where: match)
    }

    func screen(_ id: UInt64) -> String {
        lock.lock()
        defer { lock.unlock() }
        return (0..<40).map { rows[id]?[UInt32($0)] ?? "" }.joined(separator: "\n")
    }
}

/// Waits up to ten seconds for ok to hold.
private func eventually(_ what: String, _ ok: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(10)
    while !ok() {
        if Date() > deadline { Issue.record("timed out waiting for \(what)"); throw CancellationError() }
        try await Task.sleep(for: .milliseconds(20))
    }
}

@Suite(.serialized) struct CoreTests {
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SDTERM_TEST_KEEPER"] != nil))
    func aLocalShellOpensEchoesAndCloses() async throws {
        let keepers = URL(fileURLWithPath: "/tmp").appendingPathComponent("sdc-\(UUID().uuidString.prefix(8))")
        defer { try? FileManager.default.removeItem(at: keepers) }
        setenv("SDTERM_TEST_KEEPERS", keepers.path, 1)

        let inbox = Inbox()
        let core = Core { inbox.receive($0) }
        inbox.core = core
        defer { core.stop() }
        core.start(SCStart.with {
            $0.appName = "sdTerm"
            $0.keeperPath = ProcessInfo.processInfo.environment["SDTERM_TEST_KEEPER"]!
            $0.keepersFolder = "sdTerm-test"
            $0.keepersOverride = "SDTERM_TEST_KEEPERS"
            $0.preferredLanguages = ["en-US"]
        })
        try await eventually("Ready") { inbox.first { if case .ready? = $0.kind { true } else { false } } != nil }

        core.send(SCAppToCore.with {
            $0.openLocal = TKTerminalOpen.with { $0.terminalID = 3; $0.argv = ["/bin/sh"]; $0.columns = 60; $0.rows = 20 }
        })
        core.send(SCAppToCore.with {
            $0.input = TKTerminalInput.with { $0.terminalID = 3; $0.text = "echo from-swift-$((6*7))\n" }
        })
        try await eventually("the echo on the screen") { inbox.screen(3).contains("from-swift-42") }

        core.send(SCAppToCore.with { $0.close = TKTerminalClose.with { $0.terminalID = 3 } })
        try await eventually("Closed") {
            inbox.first { if case .closed(let c)? = $0.kind { c.terminalID == 3 } else { false } } != nil
        }
    }
}
#endif
