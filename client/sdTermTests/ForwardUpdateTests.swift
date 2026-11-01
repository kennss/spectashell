//
//  @file        ForwardUpdateTests.swift
//  @description What the core tells of a forward reaches the pages whole (ForwardsModel.update): a running forward is
//               never seen without its port; and port 0 is no page of a host (LocalPage).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-02
//  @lastUpdated 2026-11-02
//
//  The forward's state and port were set one after the other, and the pages, told of each change as it happens, saw
//  "running at port 0" between them: a page loaded 127.0.0.1:0, and that load opened a page of port 0 beside the shell
//  (an agent's `page open`, 2026-11-02). The core is not started: its messages are given to the model as it would.
//

import Foundation
import Hosts
import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct ForwardUpdateTests {
    private static let box = SCDestination.with { $0.host = "box.example.com"; $0.user = "sam" }

    @Test func aRunningForwardIsNeverSeenWithoutItsPort() throws {
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: store) }
        let session = TerminalSession()
        let forwards = ForwardsModel(session: session, connect: ConnectModel(store: HostBookStore(url: store)))
        forwards.hold(Self.box, remotePort: 8188, for: 1)
        let forward = try #require(forwards.forward(heldBy: 1))

        var seen: [(RunningForward.State, Int)] = []
        forwards.onChange = {
            if let now = forwards.forward(heldBy: 1) { seen.append((now.state, now.localPort)) }
        }
        session.onForward?(SCForward.with {
            $0.forwardID = forward.id
            $0.state = .running
            $0.localPort = 8188
        })

        #expect(!seen.isEmpty)
        #expect(!seen.contains { $0.0 == .running && $0.1 == 0 }, "seen: \(seen)")
        #expect(forwards.forward(heldBy: 1)?.localPort == 8188)
    }

    @Test func portZeroIsNoPageOfAHost() {
        #expect(LocalPage(URL(string: "http://127.0.0.1:0/")!) == nil)
        #expect(LocalPage(URL(string: "http://localhost:0/lab")!) == nil)
        #expect(LocalPage(URL(string: "http://localhost:8188/lab")!)?.port == 8188)
        #expect(LocalPage(URL(string: "http://localhost/")!)?.port == 80)
    }
}
