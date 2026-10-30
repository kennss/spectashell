//
//  @file        AttentionTests.swift
//  @description The rules of Attention.swift (Docs/design/04-APP.md §5): a bell marks a pane out of view and nothing in
//               view; a notification marks it; blocked waits until looked at and is announced at once, done is
//               announced and marks only out of view, a restored status is never announced; a burst is one notification
//               per interval; a long command's end is announced, a short one's not; the notes read as sdterm's; Go to
//               Next Waiting picks the pane that waited last; a connection that failed is announced, a shell found gone
//               is not; a pane left to its keeper's push is marked but not posted. Also how printed paths are found
//               (PrintedPaths.swift).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-31
//
//  The note texts and burst rules follow SiliconDesk's host/internal/apps/terminal/attention_test.go. Nothing is posted
//  to the real notification centre: every pane is out of view only where a test says so, and posting is observed
//  through the pane's lastNote and held note.
//

import Foundation
import Hosts
import Testing
import TerminalKit
@testable import sdTerm

@MainActor
struct AttentionTests {
    /// The notifications shown, as (title, body, pane).
    private final class Shown { var notes: [(String, String, UInt64)] = [] }

    private func setUp(inView: Set<UInt64> = []) -> (Attention, [TerminalHandle], Shown) {
        let attention = Attention(asSystemDelegate: false)
        let handles = [TerminalHandle(id: 1), TerminalHandle(id: 2)]
        let shown = Shown()
        attention.handles = { handles }
        attention.isInView = { inView.contains($0.id) }
        attention.deliver = { title, body, handle in shown.notes.append((title, body, handle.id)) }
        return (attention, handles, shown)
    }

    private func status(_ state: String, kind: String = "", restored: Bool = false) -> TKTerminalStatus {
        TKTerminalStatus.with { $0.state = state; $0.kind = kind; $0.app = "claude-code"; $0.restored = restored }
    }

    @Test func aBellMarksAPaneOutOfViewOnly() {
        let (attention, handles, shown) = setUp(inView: [1])
        attention.bell(in: handles[0])
        attention.bell(in: handles[1])
        #expect(!handles[0].attention.waiting)
        #expect(handles[1].attention.waiting)
        #expect(shown.notes.isEmpty) // a bell posts nothing
    }

    @Test func blockedWaitsUntilLookedAtAndIsNeverHeld() {
        let (attention, handles, shown) = setUp()
        let pane = handles[0]
        attention.status(status("done"), in: pane)
        #expect(pane.attention.unread)
        // Right after "Finished", a permission request is not held back.
        attention.status(status("blocked", kind: "permission"), in: pane)
        #expect(pane.attention.held == nil)
        #expect(shown.notes.map(\.1) == ["Finished", "Needs your permission"])
        #expect(pane.attention.waiting)
        attention.seen(pane)
        #expect(!pane.attention.waiting)
        #expect(pane.attention.acked)
    }

    @Test func aPaneLeftToItsKeeperIsMarkedButNotPosted() {
        // Away, with a keeper that pushes: the push is the one sender (Docs/design/08-PUSH.md §4.3).
        let (attention, handles, shown) = setUp()
        attention.leftToKeeper = { $0.id == 1 }
        attention.status(status("blocked", kind: "permission"), in: handles[0])
        attention.status(status("blocked", kind: "permission"), in: handles[1])
        #expect(shown.notes.map(\.2) == [2])
        #expect(handles[0].attention.waiting)
        #expect(attention.notices.items.contains { $0.terminal == 1 })
    }

    @Test func aRestoredStatusIsShownButNotAnnounced() {
        let (attention, handles, shown) = setUp()
        attention.status(status("done", restored: true), in: handles[0])
        #expect(!handles[0].attention.unread)
        #expect(shown.notes.isEmpty)
    }

    @Test func aBurstIsOneNotificationPerInterval() {
        let (attention, handles, shown) = setUp()
        let pane = handles[0]
        attention.notification(TKTerminalNotification.with { $0.title = "a"; $0.body = "first" }, in: pane)
        attention.notification(TKTerminalNotification.with { $0.title = "a"; $0.body = "second" }, in: pane)
        attention.notification(TKTerminalNotification.with { $0.title = "a"; $0.body = "third" }, in: pane)
        #expect(shown.notes.map(\.1) == ["first"])
        #expect(pane.attention.held?.body == "third")
        // A pane in view is marked as nothing and shown nothing.
        let (inView, panes, none) = setUp(inView: [1])
        inView.notification(TKTerminalNotification.with { $0.body = "seen" }, in: panes[0])
        #expect(none.notes.isEmpty && !panes[0].attention.unread)
    }

    @Test func aLongCommandsEndIsAnnouncedAShortOnesNot() {
        let (attention, handles, shown) = setUp()
        attention.rules = { PushRules(commandSeconds: 20) }
        attention.commandFinished(TKTerminalCommandFinished.with { $0.command = "ls"; $0.durationMs = 300 },
                                  in: handles[0])
        #expect(!handles[0].attention.unread)
        attention.commandFinished(TKTerminalCommandFinished.with {
            $0.command = "python train.py"; $0.exitCode = 0; $0.durationMs = 2 * 3_600_000 + 13 * 60_000
        }, in: handles[1])
        #expect(handles[1].attention.unread)
        #expect(shown.notes.map(\.1) == ["Finished — 2 h 13 min"])
        // Its time not known: it began before an attach, so it ran long.
        attention.rules = { PushRules(commandSeconds: 0) }
        let unknown = TerminalHandle(id: 3)
        attention.commandFinished(TKTerminalCommandFinished.with { $0.command = "make" }, in: unknown)
        #expect(!unknown.attention.unread)
    }

    @Test func whatTheRulesTurnOffIsMarkedButNotPosted() {
        let (attention, handles, shown) = setUp()
        attention.rules = { PushRules(needsYou: false, finished: true, fromPrograms: false) }
        attention.status(TKTerminalStatus.with { $0.state = "blocked"; $0.kind = "permission" }, in: handles[0])
        attention.notification(TKTerminalNotification.with { $0.title = "Build"; $0.body = "done" }, in: handles[1])
        #expect(shown.notes.isEmpty)
        #expect(handles[0].attention.waiting && handles[1].attention.unread)
        #expect(attention.notices.items.count == 2, "still under the bell")
        attention.status(TKTerminalStatus.with { $0.state = "done" }, in: handles[1])
        #expect(shown.notes.count == 1)
    }

    @Test func aPushedNotificationIsANoticeOnceAndOpensItsShellFromItsHost() {
        let (attention, handles, _) = setUp()
        var opened: [(String, String)] = []
        attention.openKept = { opened.append(($0, $1)) }
        let pushed = Attention.Pushed(identifier: "r1", title: "GPU Box · aurora",
                                      body: "Claude Code: Needs your permission\n“Run make?”", hostRef: "host-1",
                                      keeper: "k9", state: "blocked", at: Date())
        attention.takeIn(pushed)
        // Read again from the Notification Center when the app comes forward: still one.
        attention.takeIn(pushed)
        let notice = try! #require(attention.notices.items.first)
        #expect(attention.notices.items.count == 1 && notice.kind == .waiting && !notice.read)
        #expect(notice.place == "GPU Box" && notice.body.contains("Run make?"))
        // No pane here holds its keeper: it opens from its host.
        attention.open(notice)
        #expect(opened.count == 1 && opened[0] == ("host-1", "k9"))
        #expect(attention.notices.items[0].read)
        // A pane of that keeper, looked at, reads it too.
        attention.takeIn(Attention.Pushed(identifier: "r2", title: "GPU Box · aurora", body: "Finished", hostRef: "host-1",
                                          keeper: "k9", state: "done", at: Date()))
        handles[0].keeperID = "k9"
        attention.seen(handles[0])
        #expect(attention.notices.unread == 0)
    }

    @Test func aWaitThatPassedIsShownSo() {
        let (attention, handles, _) = setUp()
        let push = { (id: String, keeper: String) in
            Attention.Pushed(identifier: id, title: "GPU Box · aurora", body: "Claude Code: Needs your permission",
                             hostRef: "host-1", keeper: keeper, state: "blocked", at: Date())
        }
        attention.takeIn(push("r1", "k1"))
        attention.takeIn(push("r2", "k2"))
        attention.takeIn(push("r3", "k3"))
        // Running lists the host: k1 answered, k2 still waiting, k3 gone.
        attention.listed([TKKeptTerminal.with { $0.keeperID = "k1"; $0.status = "working" },
                          TKKeptTerminal.with { $0.keeperID = "k2"; $0.status = "blocked" }], hostRef: "host-1")
        let passed = { (keeper: String) in attention.notices.items.first { $0.keeper == keeper }!.passed }
        #expect(passed("k1") && !passed("k2") && passed("k3"))
        #expect(attention.notices.urgent, "k2 still waits")
        // Its pane here leaves blocked: passed too.
        handles[0].keeperID = "k2"
        attention.status(TKTerminalStatus.with { $0.state = "blocked"; $0.kind = "permission" }, in: handles[0])
        attention.status(TKTerminalStatus.with { $0.state = "working" }, in: handles[0])
        #expect(passed("k2"))
    }

    @Test func aShellFoundGoneIsNotAFailedConnection() {
        let (attention, handles, shown) = setUp()
        attention.connectionEnded(handles[0], reason: "box did not let this device log in", opening: true)
        #expect(shown.notes.count == 1)
        handles[1].gone = .ended(nil)
        attention.connectionEnded(handles[1], reason: "this shell is no longer on the host", opening: true)
        #expect(shown.notes.count == 1)
        #expect(!handles[1].attention.unread)
    }

    @Test func notesReadAsSdterms() {
        let finished = Attention.commandNote(TKTerminalCommandFinished.with {
            $0.command = "python train.py"; $0.exitCode = 0; $0.durationMs = 2 * 3_600_000 + 13 * 60_000
        })
        #expect(finished == ("python train.py", "Finished — 2 h 13 min"))
        let failed = Attention.commandNote(TKTerminalCommandFinished.with {
            $0.command = "make"; $0.exitCode = 1; $0.durationMs = 25_000
        })
        #expect(failed == ("make", "Failed — exit 1 — 25 s"))
        #expect(Attention.spoken(90) == "1 min 30 s")
        #expect(Attention.spoken(3_600) == "1 h")
        let blocked = Attention.statusNote(status("blocked", kind: "question"))
        #expect(blocked == ("Claude Code", "Has a question for you"), "named as people name it")
    }

    @Test func goToNextWaitingPicksTheLatest() {
        let (attention, handles, _) = setUp()
        var shown: UInt64?
        attention.show = { shown = $0.id }
        attention.bell(in: handles[1])
        attention.bell(in: handles[0])
        handles[1].attention.waitingSince = Date().addingTimeInterval(10)
        attention.goToNextWaiting()
        #expect(shown == 2)
    }
}

struct PrintedPathsTests {
    @Test func pathsAreFoundFromTheirFolder() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paths-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("src"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        FileManager.default.createFile(atPath: folder.appendingPathComponent("src/main.go").path, contents: Data())
        let base = folder.path
        let found = PrintedPaths.resolve(["src/main.go", "b/src/main.go", "missing.txt", "/", "~"], in: base,
                                         fallback: "")
        let main = (folder.appendingPathComponent("src/main.go").path as NSString).standardizingPath
        #expect(found == [main, main, "", "/", NSHomeDirectory()])
        // Without a folder, a relative path names nothing.
        #expect(PrintedPaths.resolve(["src/main.go"], in: "", fallback: "") == [""])
    }
}
