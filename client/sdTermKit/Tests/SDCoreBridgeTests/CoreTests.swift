//
//  @file        CoreTests.swift
//  @description SDCore through its Swift handle (Core.swift), end to end on the Mac: Start answers Ready, a local
//               shell in a real keeper opens, what is typed comes back in its frames, and Close ends it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-29
//
//  Needs the keeper program: SDTERM_TEST_KEEPER names it (engine/scripts/build-keeper.sh builds one); without it the test
//  is skipped. Keepers go to an Application Support folder of each test's own (Start.keepers_folder); when the test
//  ends, passed or failed, every keeper still there is closed and the folder removed (withTestKeepers).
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

/// Waits up to ten seconds for ok to hold, on the main actor.
@MainActor
private func eventuallyOnMain(_ what: String, _ ok: () -> Bool) async throws {
    let deadline = Date().addingTimeInterval(10)
    while !ok() {
        if Date() > deadline { Issue.record("timed out waiting for \(what)"); throw CancellationError() }
        try await Task.sleep(for: .milliseconds(20))
    }
}

/// Applies frames to a real TerminalModel on the main actor, as the app does, acknowledging each.
@MainActor
private final class ModelInbox {
    let model: TerminalModel
    var core: Core?
    var ready: SCReady?
    var errors: [String] = []

    init(id: UInt64) { model = TerminalModel(id: TerminalID(id)) }

    func receive(_ message: SCCoreToApp) {
        switch message.kind {
        case .ready(let ready): self.ready = ready
        case .frame(let frame) where frame.terminalID == model.id.rawValue:
            do {
                try model.apply(frame)
                core?.send(SCAppToCore.with {
                    $0.ack = TKTerminalAck.with { $0.terminalID = frame.terminalID; $0.seq = frame.seq }
                })
            } catch {
                errors.append(String(describing: error))
            }
        default: break
        }
    }

    var text: String { model.screen.map { $0.runs.map(\.text).joined() }.joined(separator: "\n") }
}

/// Runs body with a keepers' folder of its own in Application Support and the Start that names it, then closes every
/// keeper still in the folder and removes it, whether body threw or not. A keeper outlives its core by design: one left
/// behind runs on with its folder gone, reachable by no one, for a day after its program ended.
private func withTestKeepers(
    isolation: isolated (any Actor)? = #isolation, _ body: (SCStart, URL) async throws -> Void
) async throws {
    let folder = "sdTerm-test-\(UUID().uuidString.prefix(8))"
    let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(folder)
    let settings = SCStart.with {
        $0.appName = "sdTerm"
        $0.keeperPath = ProcessInfo.processInfo.environment["SDTERM_TEST_KEEPER"]!
        $0.keepersFolder = folder
        $0.preferredLanguages = ["en-US"]
    }
    var failure: (any Error)?
    do { try await body(settings, support.appendingPathComponent("keepers")) } catch { failure = error }
    do { try await closeKeepers(settings) } catch { failure = failure ?? error }
    try? FileManager.default.removeItem(at: support)
    if let failure { throw failure }
}

/// Closes every keeper Start's folder holds, as the app closes a terminal: a core of its own adopts each and hangs it up.
private func closeKeepers(_ settings: SCStart) async throws {
    let inbox = Inbox()
    let core = Core { inbox.receive($0) }
    inbox.core = core
    defer { core.stop() }
    core.start(settings)
    try await eventually("Ready") { inbox.first { if case .ready? = $0.kind { true } else { false } } != nil }
    guard case .ready(let ready)? = inbox.first(where: { if case .ready? = $0.kind { true } else { false } })?.kind
    else { return }
    for (index, kept) in ready.kept.enumerated() {
        let id = UInt64(1000 + index)
        core.send(SCAppToCore.with {
            $0.openLocal = TKTerminalOpen.with { $0.terminalID = id; $0.adopt = kept.keeperID }
        })
        core.send(SCAppToCore.with { $0.close = TKTerminalClose.with { $0.terminalID = id } })
        try await eventually("keeper \(kept.keeperID) closed") {
            inbox.first { if case .closed(let c)? = $0.kind { c.terminalID == id } else { false } } != nil
        }
    }
}

@Suite(.serialized) struct CoreTests {
    /// A program that printed once and waits shows it again after the core stops and a new one attaches, drawn by a
    /// real TerminalModel as the app draws it.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SDTERM_TEST_KEEPER"] != nil))
    @MainActor
    func aQuietProgramComesBackOnTheModel() async throws {
        // Keepers in an Application Support folder of the test's own: SDCore's Go runtime took its environment when it
        // loaded, so a variable set now would not reach it.
        try await withTestKeepers { settings, keepers in
            var keeper = ""
            for round in 1...3 {
                let inbox = ModelInbox(id: UInt64(round))
                let core = Core { message in DispatchQueue.main.async { MainActor.assumeIsolated { inbox.receive(message) } } }
                inbox.core = core
                core.start(settings)
                try await eventuallyOnMain("Ready") { inbox.ready != nil }
                core.send(SCAppToCore.with {
                    $0.openLocal = TKTerminalOpen.with { open in
                        open.terminalID = UInt64(round)
                        if round == 1 {
                            open.argv = ["/bin/sh", "-c", "echo serving-once; sleep 60"]
                            open.persist = true
                            open.columns = 69
                            open.rows = 31
                        } else {
                            open.adopt = keeper
                        }
                    }
                })
                core.send(SCAppToCore.with {
                    $0.resize = TKTerminalResize.with { $0.terminalID = UInt64(round); $0.columns = 70; $0.rows = 33 }
                })
                try await eventuallyOnMain("round \(round): the line on the model") { inbox.text.contains("serving-once") }
                #expect(inbox.errors.isEmpty)
                if round == 1 {
                    let names = try FileManager.default.contentsOfDirectory(atPath: keepers.path)
                    keeper = names.first { $0.hasSuffix(".json") }?.replacingOccurrences(of: ".json", with: "") ?? ""
                    #expect(!keeper.isEmpty)
                }
                core.stop()
            }
        }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["SDTERM_TEST_KEEPER"] != nil))
    func aLocalShellOpensEchoesAndCloses() async throws {
        try await withTestKeepers { settings, _ in
            let inbox = Inbox()
            let core = Core { inbox.receive($0) }
            inbox.core = core
            defer { core.stop() }
            core.start(settings)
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
}
#endif
