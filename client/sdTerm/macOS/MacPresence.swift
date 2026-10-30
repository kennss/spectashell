//
//  @file        MacPresence.swift
//  @description Whether the user is at the Mac, told to the keepers attached (Docs/design/08-PUSH.md §4.2): away when
//               the screen locks, the screen saver starts, the display or the Mac sleeps, or no input came for as long
//               as the user's rules say (The Mac Is Away, 15 minutes by default); at the Mac again on the first input. Keepers push to the user's phone only while no device
//               they serve is in front, so a Mac — never suspended — that never said it was away would hold every
//               push back for good.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-30
//
//  Whether the app itself is in front does not matter: at the Mac, Attention tells the user.
//
//  Input is read as the time since the last event of the login session (CGEventSource), which needs no permission —
//  watching keys globally would need Accessibility. It is asked every `presentEvery` while the user is here (minutes
//  need no finer step) and every `awayEvery` while away, so the first input after an idle wait counts within
//  seconds. Locking, the screen saver and sleep are sure signs and say away at once; their ends do not by themselves
//  say present — the input that follows does.
//
//  away: the reasons in force (a set: the screen saver may start, then the screen lock, then the display sleep, and the
//  user is back only once input comes after all of them).
//

import AppKit
import CoreGraphics

@MainActor
final class MacPresence {
    /// No input for this long is away (seconds), by default: long, as watching an agent's output without touching
    /// anything for minutes is common.
    static let defaultIdleLimit: TimeInterval = 15 * 60
    private static let presentEvery: TimeInterval = 30
    private static let awayEvery: TimeInterval = 2

    private enum Reason: Hashable { case locked, screenSaver, displaySleep, sleep, idle }

    private let tell: (Bool) -> Void
    /// Seconds since the last input of the login session; the system's, or a test's.
    private let idle: () -> TimeInterval
    /// How long without input is away, as the rules say now; nil: never by itself, only locked or asleep.
    private let idleLimit: () -> TimeInterval?
    /// Whether the user is at the Mac, as last told.
    private(set) var isHere = true
    private let distributed: NotificationCenter
    private let workspace: NotificationCenter
    private let now: () -> Date
    private var away: Set<Reason> = []
    private var timer: Timer?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    /// When the last sure sign of being away came (an event after it is input, one before it is not).
    private var awaySince: Date?

    /// `tell` is called with true when the user is at the Mac, false when away — at start, and on each change. Tests
    /// give their own input clock and notification centres.
    init(idle: @escaping () -> TimeInterval = MacPresence.systemIdle,
         idleLimit: @escaping () -> TimeInterval? = { MacPresence.defaultIdleLimit },
         distributed: NotificationCenter = DistributedNotificationCenter.default(),
         workspace: NotificationCenter = NSWorkspace.shared.notificationCenter,
         now: @escaping () -> Date = Date.init, tell: @escaping (Bool) -> Void) {
        self.tell = tell
        self.idle = idle
        self.idleLimit = idleLimit
        self.distributed = distributed
        self.workspace = workspace
        self.now = now
    }

    /// The time since the last event of the login session, of any kind.
    nonisolated static func systemIdle() -> TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    func start() {
        watch(distributed, "com.apple.screenIsLocked") { $0.went(.locked) }
        watch(distributed, "com.apple.screensaver.didstart") { $0.went(.screenSaver) }
        watch(workspace, NSWorkspace.screensDidSleepNotification.rawValue) { $0.went(.displaySleep) }
        watch(workspace, NSWorkspace.willSleepNotification.rawValue) { $0.went(.sleep) }
        // Their ends: the sign no longer holds, and the next input says the user is back.
        watch(distributed, "com.apple.screenIsUnlocked") { $0.ended(.locked) }
        watch(distributed, "com.apple.screensaver.didstop") { $0.ended(.screenSaver) }
        watch(workspace, NSWorkspace.screensDidWakeNotification.rawValue) { $0.ended(.displaySleep) }
        watch(workspace, NSWorkspace.didWakeNotification.rawValue) { $0.ended(.sleep) }
        say(true)
        schedule(Self.presentEvery)
    }

    /// Tells whether the user is here, and keeps it.
    private func say(_ here: Bool) {
        isHere = here
        tell(here)
    }

    func stop() {
        for (center, observer) in observers { center.removeObserver(observer) }
        observers = []
        timer?.invalidate()
        timer = nil
    }

    private func watch(_ center: NotificationCenter, _ name: String, _ act: @escaping @MainActor @Sendable (MacPresence) -> Void) {
        let observer = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                act(self)
            }
        }
        observers.append((center, observer))
    }

    private func went(_ reason: Reason) {
        let wasAway = !away.isEmpty
        away.insert(reason)
        awaySince = now()
        if !wasAway {
            say(false)
            schedule(Self.awayEvery)
        }
    }

    private func ended(_ reason: Reason) {
        away.remove(reason)
        // A sure sign that ended still leaves the user away until input comes: idle stands in for it.
        if away.isEmpty { away.insert(.idle) }
    }

    private func schedule(_ every: TimeInterval) {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.look() }
        }
    }

    /// Looks at the time since the last input (the timer's; tests call it).
    func look() {
        let idle = idle()
        if away.isEmpty {
            if let limit = idleLimit(), idle >= limit {
                away.insert(.idle)
                awaySince = now().addingTimeInterval(-idle)
                say(false)
                schedule(Self.awayEvery)
            }
            return
        }
        // Back: only idle holds (the sure signs have ended) and an input came after the last of them.
        guard away == [.idle], let awaySince, now().addingTimeInterval(-idle) > awaySince else { return }
        away = []
        self.awaySince = nil
        say(true)
        schedule(Self.presentEvery)
    }
}
