//
//  @file        Attention.swift
//  @description Which panes want the user (Docs/design/04-APP.md §5): a program's notifications, bells and status —
//               Claude Code asking for permission, a run that finished — and long commands' ends become marks on the
//               pane and its tab, and notifications in the system's notification centre, which open the pane; Go to
//               Next Waiting does the same from the menu.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-02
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
//  - A command that ended (shell integration) is a notification when it ran at least the rules' time, or for a time
//    not known (it began before an attach, so it ran long): "python train.py" / "Finished — 2 h 13 min".
//  - The user's rules (Settings ▸ Notifications, 08-PUSH.md §3.3) say which are posted to the system — Needs You,
//    Finished, From Programs, A Command Ends — the same rules keepers push by; what is not posted is still a mark and a
//    notice under the bell.
//  A notification is posted to the system only when its pane is not in view; the system shows it as a banner even
//  while sdTerm is in front, when the pane is in another window or tab.
//  - The app's badge is the count of panes waiting (SiliconDesk's SetBadge, cmux's unread count): the Dock's on the
//    Mac, the icon's on the iPad and iPhone (`followBadge`).
//  - What is announced is also kept as a notice under the bell in every window's tab strip (Notices.swift), with a
//    trigger's match and a connection ended for good or not made; looking at a pane reads its notices.
//  One sender (Docs/design/08-PUSH.md §4.3): once the device told its keepers it is away, a pane whose keeper pushes,
//  on a host with files for the user's receiving devices (`leftToKeeper`), keeps its marks and notices but posts
//  nothing — the push will. A
//  notification of a pane in view, pushed or posted, is not shown; looking at a pane removes its delivered ones; posted
//  ones carry an identifier per keeper, so a later one replaces the earlier. A tapped push whose shell is not open here
//  opens it from its host (`openKept`).
//

import Foundation
import Hosts
import Observation
import OSLog
import Push
#if os(macOS)
import AppKit
#endif
import TerminalKit
import UserNotifications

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
    /// Why a pane is in view or not, each condition of `isInView`, for the log (`marked`, `seen`); empty where the
    /// platform does not tell.
    var whyInView: (TerminalHandle) -> String = { _ in "" }
    /// Brings the pane to the front and gives it the keyboard.
    var show: (TerminalHandle) -> Void = { _ in }
    /// Every pane there is.
    var handles: () -> [TerminalHandle] = { [] }
    /// The name of a pane, for a notification whose program gave no title.
    var nameOf: (TerminalHandle) -> String = { $0.title }
    /// The user's rules of what is announced (Settings ▸ Notifications, 08-PUSH.md §3.3): the same for what this device
    /// posts and what keepers push.
    var rules: () -> PushRules = { .standard }
    /// Shows a notification for a pane: the system's notification centre (tests watch it instead).
    var deliver: @MainActor (_ title: String, _ body: String, _ handle: TerminalHandle) -> Void = Attention.postToCentre
    /// Where a pane runs, as its notice names it: its host as the user names it.
    var placeOf: (TerminalHandle) -> String = { $0.isRemote ? $0.hostLabel : "This device" }
    /// The notices under the strip's bell (Notices.swift).
    let notices = Notices()
    /// Whether a pane's notifications are its keeper's to push now: the device is away, the keeper pushes, and its
    /// host has files for the user's receiving devices (08-PUSH.md §4.3).
    var leftToKeeper: (TerminalHandle) -> Bool = { _ in false }
    /// Lists the kept shells again, so the bell's waits are settled by their status now (the bell opened).
    var refreshShells: () -> Void = {}
    /// Opens a keeper's shell from the saved host a tapped push names, when no pane here holds it (08-PUSH.md §6).
    var openKept: (_ hostRef: String, _ keeper: String) -> Void = { _, _ in }

    private var heldTimer: DispatchWorkItem?
    /// Each pane marked unread and each one seen, with why it was or was not in view: kept by the system's log, so a
    /// mark left on a pane in front can be traced afterwards (2026-11-02: SS stayed amber while Kennt typed in it).
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "sdTerm", category: "attention")

    /// Records that `handle` was marked unread by `event`.
    private func marked(_ handle: TerminalHandle, by event: String) {
        Self.log.notice("unread \(handle.id, privacy: .public) keeper \(handle.keeperID, privacy: .public) by \(event, privacy: .public): \(self.whyInView(handle), privacy: .public)")
    }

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
            marked(handle, by: "notification")
        }
        notify(handle, title: note.title, body: note.body, urgent: false, kind: .message, posted: rules().fromPrograms)
    }

    /// A trigger that notifies matched `line` (sdterm.md §2.14): told as a program's notification is, as its own kind.
    func triggered(_ name: String, line: String, in handle: TerminalHandle) {
        if !isInView(handle) {
            handle.attention.unread = true
            handle.attention.waitingSince = Date()
            marked(handle, by: "trigger")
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
            marked(handle, by: "connection")
        }
        let title = opening ? "Could not connect to \(placeOf(handle))" : "The connection to \(placeOf(handle)) ended"
        notify(handle, title: title, body: Sentence.of(reason), urgent: false, kind: .connection)
    }

    func bell(in handle: TerminalHandle) {
        guard !handle.attention.unread, !isInView(handle) else { return }
        handle.attention.unread = true
        handle.attention.waitingSince = Date()
        marked(handle, by: "bell")
    }

    func status(_ status: TKTerminalStatus, in handle: TerminalHandle) {
        let before = handle.attention.status.state
        handle.attention.status = status
        guard status.state != before else { return }
        Self.log.notice("status \(handle.id, privacy: .public) keeper \(handle.keeperID, privacy: .public) \(before, privacy: .public) -> \(status.state, privacy: .public) kind=\(status.kind, privacy: .public) restored=\(status.restored, privacy: .public) inView=\(self.isInView(handle), privacy: .public) unread=\(handle.attention.unread, privacy: .public): \(self.whyInView(handle), privacy: .public)")
        // No longer waiting: what said it was, here or pushed, has passed.
        if before == "blocked" { waitPassed(keeper: handle.keeperID) }
        handle.attention.acked = false
        if status.state == "blocked" || status.state == "done" {
            handle.attention.waitingSince = Date()
            if status.state == "done" && !isInView(handle) && !status.restored {
                handle.attention.unread = true
                marked(handle, by: "done")
            }
            if !status.restored {
                let (title, body) = Self.statusNote(status)
                let rules = rules()
                notify(handle, title: title, body: body, urgent: status.state == "blocked",
                       kind: status.state == "blocked" ? .waiting : .finished,
                       posted: status.state == "blocked" ? rules.needsYou : rules.finished)
            }
        }
        if isInView(handle) && status.state == "blocked" {
            handle.attention.acked = true // the user is looking at it: a mark would only repeat what they see
        }
    }

    func commandFinished(_ command: TKTerminalCommandFinished, in handle: TerminalHandle) {
        let threshold = rules().commandSeconds
        guard threshold > 0 else { return }
        if command.hasDurationMs && Double(command.durationMs) / 1000 < Double(threshold) { return }
        if !isInView(handle) {
            handle.attention.unread = true
            handle.attention.waitingSince = Date()
            marked(handle, by: "command")
        }
        let (title, body) = Self.commandNote(command)
        notify(handle, title: title, body: body, urgent: false,
               kind: command.hasExitCode && command.exitCode != 0 ? .failed : .finished)
    }

    /// The pane came into view: what it held is seen.
    func seen(_ handle: TerminalHandle) {
        if handle.attention.waiting {
            Self.log.notice("seen \(handle.id, privacy: .public) keeper \(handle.keeperID, privacy: .public): \(self.whyInView(handle), privacy: .public)")
        }
        notices.markRead(terminal: handle.id, keeper: handle.keeperID)
        removeDelivered(keeper: handle.keeperID)
        guard handle.attention.unread || (handle.attention.status.state == "blocked" && !handle.attention.acked) else {
            return
        }
        handle.attention.unread = false
        if handle.attention.status.state == "blocked" { handle.attention.acked = true }
    }

    /// What Running listed on a host (`hostRef`, the saved host's id; nil when it is none of the book's): a wait whose
    /// keeper is no longer blocked, has ended, or — for one pushed from that host — is gone has passed. The same rule
    /// as the keeper's, which does not send a wait late once it passed (08-PUSH.md §4.4).
    func listed(_ kept: [TKKeptTerminal], hostRef: String?) {
        let waiting = notices.waitingKeepers
        guard !waiting.isEmpty else { return }
        let byID = Dictionary(kept.map { ($0.keeperID, $0) }, uniquingKeysWith: { first, _ in first })
        for keeper in waiting {
            if let shell = byID[keeper] {
                if shell.exited || shell.status != "blocked" { waitPassed(keeper: keeper) }
            } else if let hostRef, notices.items.contains(where: { $0.keeper == keeper && $0.hostRef == hostRef }) {
                waitPassed(keeper: keeper)
            }
        }
    }

    /// Keeper `keeper`'s program no longer waits for the user: its notices say so, and the system's notifications
    /// that said it waited go from the Notification Center and the lock screen, where they would still say "Needs
    /// your permission" (Kennt, 2026-10-31). One delivered before the app came forward is set right only then; a
    /// notification replacing it while the app is away is a later step (08-PUSH.md §4.4).
    private func waitPassed(keeper: String) {
        notices.passed(keeper: keeper)
        removeDelivered(keeper: keeper, waitsOnly: true)
    }

    /// Opens a notice's pane: the pane by its terminal, or, reopened since, by its keeper.
    func open(_ notice: Notice) {
        let all = handles()
        guard let handle = all.first(where: { notice.terminal != 0 && $0.id == notice.terminal })
            ?? all.first(where: { !notice.keeper.isEmpty && $0.keeperID == notice.keeper }) else {
            notices.markRead(terminal: notice.terminal, keeper: notice.keeper)
            // A pushed one whose shell no pane here holds: opened from its host, as a tapped notification is.
            if !notice.hostRef.isEmpty && !notice.keeper.isEmpty { openKept(notice.hostRef, notice.keeper) }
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
        let title = status.title.isEmpty ? PushContent.programName(status.app) : status.title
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

    /// Keeps a notice for the bell, and posts it to the system unless the rules say not (`posted`).
    private func notify(_ handle: TerminalHandle, title: String, body: String, urgent: Bool, kind: Notice.Kind,
                        posted: Bool = true) {
        let title = title.isEmpty ? nameOf(handle) : title
        let now = Date()
        // Every one is kept for the bell, bursts and all (Notices merges them); the system's are paced below.
        if !isInView(handle) {
            notices.add(kind, title: title, body: body, place: placeOf(handle), terminal: handle.id,
                        keeper: handle.keeperID, at: now)
        }
        guard posted else { return }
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

    /// Shows the notification, unless the user is looking at the pane, or its keeper will push it.
    private func post(title: String, body: String, for handle: TerminalHandle) {
        guard !isInView(handle), !leftToKeeper(handle) else { return }
        deliver(title, body, handle)
    }

    /// Removes keeper `keeper`'s notifications from the system's Notification Center — all of them, the user looking
    /// at its shell, or with `waitsOnly` those that said it waited, the wait having passed — a pushed one taken in as
    /// a read notice first, so what it said stays under the bell.
    private func removeDelivered(keeper: String, waitsOnly: Bool = false) {
        guard !keeper.isEmpty else { return }
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            let delivered = await center.deliveredNotifications().filter {
                let info = $0.request.content.userInfo
                return info["keeper"] as? String == keeper && (!waitsOnly || info["state"] as? String == "blocked")
            }
            for notification in delivered { Self.pushed(notification.request, at: notification.date).map(takeIn) }
            notices.markRead(terminal: 0, keeper: keeper)
            let ids = delivered.map(\.request.identifier)
            if !ids.isEmpty { center.removeDeliveredNotifications(withIdentifiers: ids) }
        }
    }

    /// The pushed notifications still in the system's Notification Center, taken in as notices: called when the app
    /// comes forward, as the app heard nothing while it was away (08-PUSH.md §6).
    func takeInDelivered() {
        Task { @MainActor in
            for notification in await UNUserNotificationCenter.current().deliveredNotifications() {
                Self.pushed(notification.request, at: notification.date).map(takeIn)
            }
        }
    }

    /// A notification a host pushed, as the extension worded it.
    struct Pushed: Sendable {
        var identifier, title, body, hostRef, keeper, state: String
        var at: Date
    }

    /// `request` as a pushed notification; nil for the app's own, which are notices already.
    nonisolated static func pushed(_ request: UNNotificationRequest, at time: Date) -> Pushed? {
        let info = request.content.userInfo
        guard let hostRef = info["hostRef"] as? String, !hostRef.isEmpty else { return nil }
        return Pushed(identifier: request.identifier, title: request.content.title, body: request.content.body,
                      hostRef: hostRef, keeper: info["keeper"] as? String ?? "", state: info["state"] as? String ?? "",
                      at: time)
    }

    /// A pushed notification taken in as a notice, once.
    func takeIn(_ pushed: Pushed) {
        let kind: Notice.Kind = switch pushed.state {
        case "blocked": .waiting
        case "done", "command": .finished
        default: .message
        }
        // The extension's title is "<host> · <shell>": the host is where it ran.
        let place = pushed.title.components(separatedBy: " · ").first ?? pushed.title
        notices.addPushed(kind, title: pushed.title, body: pushed.body, place: place, keeper: pushed.keeper,
                          hostRef: pushed.hostRef, identifier: pushed.identifier, at: pushed.at)
    }

    /// Whether the user let sdTerm notify: asked once, at the first notification there is to show.
    private static var authorized: Bool?

    /// Posts to the system's notification centre.
    static func postToCentre(title: String, body: String, handle: TerminalHandle) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        // The pane's status as it was posted, so a notification that said it waited goes once the wait passed.
        content.userInfo = ["keeper": handle.keeperID, "terminal": handle.id, "state": handle.attention.status.state]
        // One per keeper, as pushes have a collapse id: a later one replaces the earlier rather than sitting beside it.
        let identifier = handle.keeperID.isEmpty ? UUID().uuidString : "keeper-" + handle.keeperID
        if !handle.keeperID.isEmpty { content.targetContentIdentifier = handle.keeperID }
        let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        Task { @MainActor in
            let center = UNUserNotificationCenter.current()
            if authorized == nil {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
            }
            if authorized == true { try? await center.add(request) }
        }
    }

    // MARK: UNUserNotificationCenterDelegate

    // The completion handlers, not the async forms: the system calls an async delegate method's completion on the
    // thread the task ends on, and UIKit asserts that it is the main thread — a tapped notification killed the app as
    // it opened (SIGABRT in -[UIApplication _performBlockAfterCATransactionCommitSynchronizes:], the iPhone,
    // 2026-10-30). Each handler is called on the main actor.

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler:
                                                @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        // Posted only while its pane is out of view, so it is shown even with sdTerm in front; a push for a pane in view
        // is not (08-PUSH.md §4.3).
        let keeper = notification.request.content.userInfo["keeper"] as? String ?? ""
        let pushed = Self.pushed(notification.request, at: notification.date)
        Task { @MainActor in
            let inView = !keeper.isEmpty && handles().contains { $0.keeperID == keeper && isInView($0) }
            // A push that came with the app in front is under the bell too, read when its pane is in view.
            pushed.map(takeIn)
            if inView { notices.markRead(terminal: 0, keeper: keeper) }
            completionHandler(inView ? [] : [.banner, .list])
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        let info = response.notification.request.content.userInfo
        let terminal = info["terminal"] as? UInt64
        let keeper = info["keeper"] as? String
        // A push's: the saved host it came from, as this device recorded it (08-PUSH.md §6).
        let hostRef = info["hostRef"] as? String
        let pushed = Self.pushed(response.notification.request, at: response.notification.date)
        Task { @MainActor in
            // Tapped, it leaves the Notification Center: what it said stays under the bell.
            pushed.map(takeIn)
            let all = handles()
            if let handle = all.first(where: { $0.id == terminal })
                ?? all.first(where: { keeper != nil && !keeper!.isEmpty && $0.keeperID == keeper }) {
                show(handle)
            } else if let hostRef, let keeper {
                openKept(hostRef, keeper)
            }
            completionHandler()
        }
    }
}
