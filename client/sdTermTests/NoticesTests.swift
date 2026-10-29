//
//  @file        NoticesTests.swift
//  @description The notices under the strip's bell (Notices.swift, Attention.swift, Docs/design/04-APP.md §5): kept for
//               a pane out of view only, of the kind of what happened — waiting, finished, failed, a trigger's match, a
//               connection ended — a burst of one pane and kind one notice, unread until the pane is looked at, and
//               opening one shows its pane, found by its keeper when its terminal was reopened.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  Nothing is posted to the real notification centre: `deliver` is the test's.
//

import Foundation
import SDCoreBridge
import Testing
import TerminalKit
@testable import sdTerm

@MainActor
struct NoticesTests {
    private func setUp(inView: Set<UInt64> = []) -> (Attention, [TerminalHandle]) {
        let attention = Attention(asSystemDelegate: false)
        let handles = [TerminalHandle(id: 1, destination: SCDestination.with { $0.host = "gpu" }), TerminalHandle(id: 2)]
        attention.handles = { handles }
        attention.isInView = { inView.contains($0.id) }
        attention.deliver = { _, _, _ in }
        attention.placeOf = { $0.isRemote ? "GPU Box" : "This Mac" }
        return (attention, handles)
    }

    @Test func aNoticeIsKeptOfWhatHappenedOutOfView() {
        let (attention, handles) = setUp(inView: [2])
        let gpu = handles[0]
        attention.status(TKTerminalStatus.with { $0.state = "blocked"; $0.kind = "permission"; $0.app = "Claude Code" },
                         in: gpu)
        attention.commandFinished(TKTerminalCommandFinished.with {
            $0.command = "make"; $0.exitCode = 2; $0.durationMs = 90_000
        }, in: gpu)
        attention.triggered("Error", line: "Traceback (most recent call last):", in: gpu)
        attention.connectionEnded(gpu, reason: "the network went away", opening: false)
        // The pane in view gets none.
        attention.triggered("Error", line: "Traceback", in: handles[1])
        let notices = attention.notices.items
        #expect(notices.map(\.kind) == [.connection, .trigger, .failed, .waiting])
        #expect(notices.allSatisfy { $0.terminal == 1 && $0.place == "GPU Box" && !$0.read })
        #expect(notices[0].title == "The connection to GPU Box ended" && notices[0].body == "The network went away.")
        #expect(attention.notices.unread == 4 && attention.notices.urgent)
    }

    @Test func aBurstOfOnePaneAndKindIsOneNotice() {
        let (attention, handles) = setUp()
        for line in ["error 1", "error 2", "error 3"] {
            attention.triggered("Error", line: line, in: handles[0])
        }
        attention.triggered("Error", line: "error elsewhere", in: handles[1])
        let notices = attention.notices.items
        #expect(notices.count == 2)
        #expect(notices.first { $0.terminal == 1 }?.body == "error 3")
    }

    @Test func lookingAtAPaneReadsItsNoticesAndOpeningOneShowsIt() throws {
        let (attention, handles) = setUp()
        var shown: [UInt64] = []
        attention.show = { shown.append($0.id) }
        attention.connectionEnded(handles[0], reason: "refused", opening: true)
        attention.triggered("Done", line: "ok", in: handles[1])
        attention.seen(handles[1])
        #expect(attention.notices.unread == 1)
        #expect(attention.notices.items.first { $0.terminal == 1 }?.title == "Could not connect to GPU Box")

        let notice = try #require(attention.notices.items.first { $0.terminal == 1 })
        attention.open(notice)
        #expect(shown == [1] && attention.notices.unread == 0)
    }

    @Test func aNoticeOfAPaneReopenedSinceFindsItByItsKeeper() {
        let (attention, handles) = setUp()
        handles[0].keeperID = "k-45dd"
        attention.triggered("Done", line: "ok", in: handles[0])
        let notice = attention.notices.items[0]
        let reopened = TerminalHandle(id: 9, destination: SCDestination.with { $0.host = "gpu" })
        reopened.keeperID = "k-45dd"
        var shown: [UInt64] = []
        attention.handles = { [reopened] }
        attention.show = { shown.append($0.id) }
        attention.open(notice)
        #expect(shown == [9])
    }

    @Test func theOldestGoPastTheKeptCount() {
        let notices = Notices()
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        for n in 0..<(Notices.kept + 5) {
            notices.add(.trigger, title: "t", body: "\(n)", place: "p", terminal: UInt64(n), keeper: "",
                        at: start.addingTimeInterval(Double(n)))
        }
        #expect(notices.items.count == Notices.kept)
        #expect(notices.items.first?.body == "\(Notices.kept + 4)" && notices.items.last?.body == "5")
    }
}
