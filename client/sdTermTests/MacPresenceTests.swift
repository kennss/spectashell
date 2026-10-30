//
//  @file        MacPresenceTests.swift
//  @description The rules of MacPresence.swift (Docs/design/08-PUSH.md §4.2): the Mac is away at once when the screen
//               locks, the screen saver starts or it sleeps, and after as long without input as the user's rule says
//               (15 minutes by default; never, with When Locked or Asleep); it is back on input
//               after the last sure sign began — the password that unlocks it — once every sign has ended, and not
//               when a sign ends by itself.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  The input clock and the notification centres are the test's: `idle` is the time since the last input, `now` the
//  test's clock, and the timer's look is called directly.
//

import AppKit
import Foundation
import Testing
@testable import sdTerm

@MainActor
struct MacPresenceTests {
    private final class Told { var said: [Bool] = [] }

    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_000_000)
        /// When the last input came.
        var input = Date(timeIntervalSince1970: 1_000_000)
        var idle: TimeInterval { now.timeIntervalSince(input) }
    }

    private func setUp(idleLimit: TimeInterval? = MacPresence.defaultIdleLimit)
        -> (MacPresence, Told, Clock, NotificationCenter, NotificationCenter) {
        let told = Told()
        let clock = Clock()
        let distributed = NotificationCenter()
        let workspace = NotificationCenter()
        let presence = MacPresence(idle: { clock.idle }, idleLimit: { idleLimit }, distributed: distributed,
                                   workspace: workspace, now: { clock.now }) { told.said.append($0) }
        presence.start()
        return (presence, told, clock, distributed, workspace)
    }

    private func post(_ center: NotificationCenter, _ name: String) {
        center.post(name: Notification.Name(name), object: nil)
    }

    @Test func fifteenMinutesWithoutInputIsAwayAndInputIsBack() {
        let (presence, told, clock, _, _) = setUp()
        defer { presence.stop() }
        #expect(told.said == [true])
        // Watching an agent's output without touching anything for minutes is common: still here.
        clock.now += 14 * 60
        presence.look()
        #expect(told.said == [true])
        clock.now += 60
        presence.look()
        #expect(told.said == [true, false])
        clock.now += 5
        clock.input = clock.now
        presence.look()
        #expect(told.said == [true, false, true])
    }

    @Test func aScreenSaverIsAwayAtOnceAndItsEndAloneIsNotBack() {
        let (presence, told, clock, distributed, workspace) = setUp()
        defer { presence.stop() }
        post(distributed, "com.apple.screensaver.didstart")
        #expect(told.said == [true, false])
        // The display sleeps too: still once away.
        post(workspace, NSWorkspace.screensDidSleepNotification.rawValue)
        #expect(told.said == [true, false])
        // The display wakes and the screen saver stops by themselves; no input came after them.
        clock.now += 60
        post(workspace, NSWorkspace.screensDidWakeNotification.rawValue)
        post(distributed, "com.apple.screensaver.didstop")
        clock.now += 10
        presence.look()
        #expect(told.said == [true, false])
        clock.input = clock.now
        presence.look()
        #expect(told.said == [true, false, true])
    }

    @Test func unlockingIsBackAndInputWhileLockedIsNotBeforeIt() {
        let (presence, told, clock, distributed, _) = setUp()
        defer { presence.stop() }
        post(distributed, "com.apple.screenIsLocked")
        #expect(told.said == [true, false])
        // The password typed: input while the screen is locked, which is not back yet.
        clock.now += 30
        clock.input = clock.now
        presence.look()
        #expect(told.said == [true, false])
        post(distributed, "com.apple.screenIsUnlocked")
        clock.now += 1
        presence.look()
        #expect(told.said == [true, false, true])
    }

    @Test func whenLockedOrAsleepNoWaitWithoutInputIsAway() {
        let (presence, told, clock, distributed, _) = setUp(idleLimit: nil)
        defer { presence.stop() }
        clock.now += 3 * 3600
        presence.look()
        #expect(told.said == [true] && presence.isHere)
        post(distributed, "com.apple.screenIsLocked")
        #expect(told.said == [true, false] && !presence.isHere)
    }
}
