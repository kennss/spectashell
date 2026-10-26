//
//  @file        Attention.swift
//  @description Which panes want the user (Docs/DESIGN.md §6.5): a program's notifications, bells and status — Claude
//               Code asking for permission, a run that finished — and long commands' ends become marks on the pane and
//               its tab, and notifications in the system's notification centre, which open the pane; Go to Next Waiting
//               does the same from the menu.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-26
//
//  Written after SiliconDesk's host/internal/apps/terminal/attention.go, whose rules it keeps:
//  - A bell is only a mark: the pane is unread while the user is not looking at it; nothing is posted (the pane already
//    sounds or flashes it, and a shell rings it often). A bell in the pane the user is at marks nothing.
//  - A pane is waiting while it holds an unread notification, or while its program is blocked (waiting for permission
//    or an answer) and the user has not looked at it since. Looking is the pane being in view: it holds the keyboard
//    in the key window of the active app.
//  - A status change to blocked or done is a notification (blocked: "Needs your permission", "Has a question for
//    you", "Needs you to sign in"; done: "Finished"), unless it was restored after an attach — then it is shown, never
//    announced. working is only a mark (a busy tab).
//  - Bursts: at most one notification per pane every `noteInterval`; later ones replace the text of the one held,
//    which goes when the interval ends — except a blocked status, never held (a permission request right after
//    "Finished" must not wait).
//  - Text from a program is shown as the program wrote it: any output can send one, so nothing in it is a trusted label.
//  - A command that ended (shell integration) is a notification when it ran at least the setting's time, or for a time
//    not known (it began before an attach, so it ran long): "python train.py" / "Finished — 2 h 13 min".
//  A notification is posted to the system only when its pane is not in view; the system shows it as a banner even
//  while sdTerm is in front, when the pane is in another window or tab.
//  - The app's badge is the count of panes waiting (SiliconDesk's SetBadge, cmux's unread count): the Dock's on the
//    Mac, the icon's on the iPad and iPhone (`followBadge`).
//  - What is announced is also kept as a notice under the bell in every window's tab strip (Notices.swift), with a
//    trigger's match and a connection ended for good or not made; looking at a pane reads its notices.
//

import Foundation
import Observation
#if os(macOS)
import AppKit
#endif
import TerminalKit
import UserNotifications

/// How long a command must run before its end is a notification (sdterm's Notify When a Command Ends).
enum CommandNotice: String, CaseIterable, Identifiable {
    case after10s, after20s, after1min, after5min, never

    var id: String { rawValue }
    static let key = "terminal.noticeAfter"
    static let `default` = CommandNotice.after20s

    var name: String {
        switch self {
        case .after10s: "After 10 Seconds"
        case .after20s: "After 20 Seconds"
        case .after1min: "After 1 Minute"
        case .after5min: "After 5 Minutes"
        case .never: "Never"
        }
    }

    /// The least running time that is announced; nil: none is.
    var threshold: TimeInterval? {
        switch self {
        case .after10s: 10
        case .after20s: 20
        case .after1min: 60
        case .after5min: 300
        case .never: nil
        }
    }
}

/// One pane's attention state, kept on its handle.
struct PaneAttention: Equatable {
    var unread = false
    /// The user looked at the pane while its program was blocked.
    var acked = false
    var status = TKTerminalStatus()
    var waitingSince = Date.distantPast
    var lastNote = Date.distantPast
    var held: (title: String, body: String, due: Date)?

    var waiting: Bool { unread || (status.state == "blocked" && !acked) }
    var busy: Bool { status.state == "working" }

    static func == (a: PaneAttention, b: PaneAttention) -> Bool {
        a.unread == b.unread && a.acked == b.acked && a.status == b.status && a.waitingSince == b.waitingSince
            && a.lastNote == b.lastNote && a.held?.title == b.held?.title && a.held?.body == b.held?.body
            && a.held?.due == b.held?.due
    }
}

@MainActor
final class Attention: NSObject, UNUserNotificationCenterDelegate {
    /// The shortest time between two notifications of one pane.
    static let noteInterval: TimeInterval = 10

    /// Whether the pane holds the keyboard in the key window of the active app.
    var isInView: (TerminalHandle) -> Bool = { _ in false }
    /// Brings the pane to the front and gives it the keyboard.
    var show: (TerminalHandle) -> Void = { _ in }
    /// Every pane there is.
    var handles: () -> [TerminalHandle] = { [] }
    /// The name of a pane, for a notification whose program gave no title.
    var nameOf: (TerminalHandle) -> String = { $0.title }
    /// How long a command must run before its end is announced.
    var commandNotice: () -> CommandNotice = { .default }
    /// Shows a notification for a pane: the system's notification centre (tests watch it instead).
    var deliver: @MainActor (_ title: String, _ body: String, _ handle: TerminalHandle) -> Void = Attention.postToCentre
    /// Where a pane runs, as its notice names it: its host as the user names it.
    var placeOf: (TerminalHandle) -> String = { $0.isRemote ? $0.hostLabel : "This device" }
    /// The notices under the strip's bell (Notices.swift).
    let notices = Notices()

    private var heldTimer: DispatchWorkItem?

    /// With `asSystemDelegate`, notifications that are clicked come back here (the app's one Attention).
    init(asSystemDelegate: Bool = true) {
        super.init()
        if asSystemDelegate { UNUserNotificationCenter.current().delegate = self }
    }

    // MARK: Events

    func notification(_ note: TKTerminalNotification, in handle: TerminalHandle) {
        if !isInView(handle) {
            handle.attention.unread = true
            handle.attention.waitingSince = Date()
        }
        notify(handle, title: note.title, body: note.body, urgent: false, kind: .message)
    }

    /// A trigger that notifies matched `line` (sdterm.md §2.14): told as a program's notification is, as its own kind.
    func triggered(_ name: String, line: String, in handle: TerminalHandle) {
        if !isInView(handle) {
            handle.attention.unread = true
            handle.attention.waitingSince = Date()
        }
        notify(handle, title: name, body: line, urgent: false, kind: .trigger)
    }

    /// The pane's connection to its host ended for good — not one that comes back by itself — or could not be made
    /// (`opening`): the pane wants the user, to reconnect.
    func connectionEnded(_ handle: TerminalHandle, reason: String, opening: Bool) {
        // A shell found gone did not fail to connect: its pane says how it ended (closed on another device, its
        // program's exit). Told as a failure, a tab of a closed shell said "Could not connect" at every launch
        // (the M5 iPad's CalidaLab tab, 2026-10-25).
        if handle.gone != nil { return }
        if !isInView(handle) {
            handle.attention.unread = true
            handle.attention.waitingSince = Date()
        }
        let title = opening ? "Could not connect to \(placeOf(handle))" : "The connection to \(placeOf(handle)) ended"
        notify(handle, title: title, body: Self.sentence(reason), urgent: false, kind: .connection)
    }

    func bell(in handle: TerminalHandle) {
        guard !handle.attention.unread, !isInView(handle) else { return }
        handle.attention.unread = true
        handle.attention.waitingSince = Date()
    }

    func status(_ status: TKTerminalStatus, in handle: TerminalHandle) {
        let before = handle.attention.status.state
        handle.attention.status = status
        guard status.state != before else { return }
        handle.attention.acked = false
        if status.state == "blocked" || status.state == "done" {
            handle.attention.waitingSince = Date()
            if status.state == "done" && !isInView(handle) && !status.restored {
                handle.attention.unread = true
            }
            if !status.restored {
                let (title, body) = Self.statusNote(status)
                notify(handle, title: title, body: body, urgent: status.state == "blocked",
                       kind: status.state == "blocked" ? .waiting : .finished)
            }
        }
        if isInView(handle) && status.state == "blocked" {
            handle.attention.acked = true // the user is looking at it: a mark would only repeat what they see
        }
    }

    func commandFinished(_ command: TKTerminalCommandFinished, in handle: TerminalHandle) {
        guard let threshold = commandNotice().threshold else { return }
        if command.hasDurationMs && Double(command.durationMs) / 1000 < threshold { return }
        if !isInView(handle) {
            handle.attention.unread = true
            handle.attention.waitingSince = Date()
        }
        let (title, body) = Self.commandNote(command)
        notify(handle, title: title, body: body, urgent: false,
               kind: command.hasExitCode && command.exitCode != 0 ? .failed : .finished)
    }

    /// The pane came into view: what it held is seen.
    func seen(_ handle: TerminalHandle) {
        notices.markRead(terminal: handle.id)
        guard handle.attention.unread || (handle.attention.status.state == "blocked" && !handle.attention.acked) else {
            return
        }
        handle.attention.unread = false
        if handle.attention.status.state == "blocked" { handle.attention.acked = true }
    }

    /// Opens a notice's pane: the pane by its terminal, or, reopened since, by its keeper.
    func open(_ notice: Notice) {
        let all = handles()
        guard let handle = all.first(where: { $0.id == notice.terminal })
            ?? all.first(where: { !notice.keeper.isEmpty && $0.keeperID == notice.keeper }) else {
            notices.markRead(terminal: notice.terminal)
            return
        }
        show(handle)
        seen(handle)
    }

    /// Go to Next Waiting: the pane that started waiting last.
    func goToNextWaiting() {
        let waiting = handles().filter { $0.attention.waiting }
        if let best = waiting.max(by: { $0.attention.waitingSince < $1.attention.waitingSince }) {
            show(best)
        }
    }

    var anyWaiting: Bool { handles().contains { $0.attention.waiting } }

    // MARK: Badge

    /// Which `followBadge` chain is current: a refresh starts a new one, and the old one stops at its next change.
    private var badgeChain = 0
    private var badgeShown = -1

    /// Keeps the app's badge the count of panes waiting, as their attention changes. Call `refreshBadge` when panes
    /// come or go where that is not observed (the Mac's windows).
    func followBadge() {
        badgeChain += 1
        follow(chain: badgeChain)
    }

    func refreshBadge() { followBadge() }

    private func follow(chain: Int) {
        guard chain == badgeChain else { return }
        withObservationTracking {
            let count = handles().filter { $0.attention.waiting }.count
            if count != badgeShown {
                badgeShown = count
                Self.setBadge(count)
            }
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.follow(chain: chain) } }
        }
    }

    private static func setBadge(_ count: Int) {
        #if os(macOS)
        NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
        #else
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
        #endif
    }

    // MARK: Notes

    static func statusNote(_ status: TKTerminalStatus) -> (String, String) {
        let title = status.title.isEmpty ? status.app : status.title
        if !status.message.isEmpty { return (title, status.message) }
        let body = switch (status.state, status.kind) {
        case ("done", _): "Finished"
        case (_, "permission"): "Needs your permission"
        case (_, "question"): "Has a question for you"
        case (_, "auth"): "Needs you to sign in"
        default: "Is waiting for you"
        }
        return (title, body)
    }

    /// "python train.py" / "Finished — 2 h 13 min", "Failed — exit 1 — 25 s".
    static func commandNote(_ command: TKTerminalCommandFinished) -> (String, String) {
        var title = command.command
        if title.count > 80 { title = String(title.prefix(79)) + "…" }
        var parts = ["Ended"]
        if command.hasExitCode {
            parts = command.exitCode == 0 ? ["Finished"] : ["Failed", "exit \(command.exitCode)"]
        }
        if command.hasDurationMs { parts.append(spoken(TimeInterval(command.durationMs) / 1000)) }
        return (title, parts.joined(separator: " — "))
    }

    /// A reason as a sentence: capitalised, with a full stop.
    static func sentence(_ text: String) -> String {
        guard let first = text.first else { return "" }
        var s = first.uppercased() + text.dropFirst()
        if !s.hasSuffix(".") { s += "." }
        return s
    }

    static func spoken(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        switch s {
        case ..<60:
            return "\(s) s"
        case ..<3600:
            return s % 60 == 0 ? "\(s / 60) min" : "\(s / 60) min \(s % 60) s"
        default:
            let m = (s + 30) / 60
            return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
        }
    }

    private func notify(_ handle: TerminalHandle, title: String, body: String, urgent: Bool, kind: Notice.Kind) {
        let title = title.isEmpty ? nameOf(handle) : title
        let now = Date()
        // Every one is kept for the bell, bursts and all (Notices merges them); the system's are paced below.
        if !isInView(handle) {
            notices.add(kind, title: title, body: body, place: placeOf(handle), terminal: handle.id,
                        keeper: handle.keeperID, at: now)
        }
        if !urgent && now.timeIntervalSince(handle.attention.lastNote) < Self.noteInterval {
            handle.attention.held = (title, body, handle.attention.lastNote.addingTimeInterval(Self.noteInterval))
            armHeldTimer()
            return
        }
        handle.attention.held = nil
        handle.attention.lastNote = now
        post(title: title, body: body, for: handle)
    }

    private func armHeldTimer() {
        heldTimer?.cancel()
        guard let next = handles().compactMap({ $0.attention.held?.due }).min() else { return }
        let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { self?.flushHeld() } }
        heldTimer = work
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, next.timeIntervalSinceNow), execute: work)
    }

    private func flushHeld() {
        let now = Date()
        for handle in handles() {
            if let held = handle.attention.held, held.due <= now {
                // Its notice was kept when it came; only the system's notification was held.
                handle.attention.held = nil
                handle.attention.lastNote = now
                post(title: held.title, body: held.body, for: handle)
            }
        }
        armHeldTimer()
    }

    /// Shows the notification, unless the user is looking at the pane.
    private func post(title: String, body: String, for handle: TerminalHandle) {
        guard !isInView(handle) else { return }
        deliver(title, body, handle)
    }

    /// Whether the user let sdTerm notify: asked once, at the first notification there is to show.
    private static var authorized: Bool?

    /// Posts to the system's notification centre.
    static func postToCentre(title: String, body: String, handle: TerminalHandle) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["keeper": handle.keeperID, "terminal": handle.id]
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            if authorized == nil {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            }
            if authorized == true { try? await center.add(request) }
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions {
        // Posted only while its pane is out of view, so it is shown even with sdTerm in front.
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        let terminal = response.notification.request.content.userInfo["terminal"] as? UInt64
        let keeper = response.notification.request.content.userInfo["keeper"] as? String
        await MainActor.run {
            let all = handles()
            if let handle = all.first(where: { $0.id == terminal }) ?? all.first(where: { $0.keeperID == keeper }) {
                show(handle)
            }
        }
    }
}
