//
//  @file        Notices.swift
//  @description The app's notices, under the bell at the right of every window's tab strip (Docs/design/04-APP.md §5):
//               what Attention would announce — a program waiting for the user, a run or a long command finished or
//               failed, a trigger's match, a connection that ended or could not be made — kept newest first, unread
//               until its pane is looked at; the bell counts them, and a notice opens its pane.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-11-01
//
//  Kennt, 2026-10-25: the waiting marks were small, on tabs and in the Dock; notices belong at the top right, where they
//  are seen. A notice is kept only for a pane out of view, as the system's notification is posted only then: what the
//  user is looking at needs no notice. Notices of one pane and kind that come within `Attention.noteInterval` of the one
//  before, still unread, update it rather than pile up (a trigger matching every line of a log). A connection that drops
//  and comes back by itself (a keeper on a host, after the Mac slept) is no notice; one that ended for good, or could
//  not be made, is. `Notices.kept` are kept.
//
//  A notification a host pushed (08-PUSH.md §6) is a notice too, as the device showed it: the app hears nothing while it
//  is away, so the system's notification is the only record of what a program said. It is taken in when it arrives
//  with the app in front, when it is tapped, and whenever the app comes forward, from those still in the system's
//  Notification Center (Kennt, 2026-10-30: "푸시 메세지를 보고 들어가도 메세지 본문을 읽을 곳이 없어").
//
//  A wait that has passed — its program no longer blocked, ended, or gone from its host, as its pane or Running's
//  listing says — is kept, faded, as "No longer waiting" (`passed`; Attention.listed), so a request already answered
//  does not look as if it still waited.
//

import Observation
import SwiftUI

/// One notice.
struct Notice: Identifiable, Equatable {
    enum Kind: Equatable {
        /// A program's own notification.
        case message
        /// A program blocked on the user: a permission, a question, a sign-in.
        case waiting
        /// A run, or a long command, that finished.
        case finished
        /// A long command that failed.
        case failed
        /// A trigger matched a line.
        case trigger
        /// The connection ended, or could not be made.
        case connection
    }

    let id: Int
    let kind: Kind
    var title: String
    var body: String
    /// The pane's host as the user names it, or "this Mac".
    let place: String
    var at: Date
    /// The pane: its terminal, and its keeper to find it again if the terminal was reopened.
    let terminal: UInt64
    let keeper: String
    /// A notification a host pushed (08-PUSH.md §6): the saved host it came from, to open its shell from when no pane
    /// here holds it; empty for the app's own.
    var hostRef = ""
    var read = false
    /// A program's wait that has passed — answered, or its shell ended — as the app learned from the shell's status
    /// (its pane, or Running's listing): no longer what it says, so shown as passed (Kennt, 2026-10-31).
    var passed = false
}

/// The notices, newest first.
@MainActor @Observable
final class Notices {
    static let kept = 100

    private(set) var items: [Notice] = []
    private var nextID = 1
    /// The pushed notifications already taken in, by their request's identifier: one is read from the system again
    /// whenever the app comes forward.
    private var pushes: Set<String> = []

    var unread: Int { items.count(where: { !$0.read }) }
    /// A notice wants the user now: a program waits on them, or a connection ended.
    var urgent: Bool {
        items.contains { !$0.read && (($0.kind == .waiting && !$0.passed) || $0.kind == .connection) }
    }

    func add(_ kind: Notice.Kind, title: String, body: String, place: String, terminal: UInt64, keeper: String,
             at time: Date = Date()) {
        if let index = items.firstIndex(where: { $0.terminal == terminal && $0.kind == kind && !$0.read }),
           time.timeIntervalSince(items[index].at) < Attention.noteInterval {
            var notice = items.remove(at: index)
            notice.title = title
            notice.body = body
            notice.at = time
            items.insert(notice, at: 0)
            return
        }
        items.insert(Notice(id: nextID, kind: kind, title: title, body: body, place: place, at: time,
                            terminal: terminal, keeper: keeper), at: 0)
        nextID += 1
        if items.count > Self.kept { items.removeLast(items.count - Self.kept) }
    }

    /// A notification a host pushed, taken in once (by its request's `identifier`): unread, kept as the app's own are.
    func addPushed(_ kind: Notice.Kind, title: String, body: String, place: String, keeper: String, hostRef: String,
                   identifier: String, at time: Date) {
        guard pushes.insert(identifier).inserted else { return }
        var notice = Notice(id: nextID, kind: kind, title: title, body: body, place: place, at: time, terminal: 0,
                            keeper: keeper)
        notice.hostRef = hostRef
        let index = items.firstIndex { $0.at < time } ?? items.count
        items.insert(notice, at: index)
        nextID += 1
        if items.count > Self.kept { items.removeLast(items.count - Self.kept) }
    }

    /// Keeper `keeper`'s waits have passed: its program is no longer blocked, or ended.
    func passed(keeper: String) {
        guard !keeper.isEmpty else { return }
        for index in items.indices where items[index].keeper == keeper && items[index].kind == .waiting {
            items[index].passed = true
        }
    }

    /// The keepers whose waits are still shown as waiting.
    var waitingKeepers: Set<String> {
        Set(items.filter { $0.kind == .waiting && !$0.passed && !$0.keeper.isEmpty }.map(\.keeper))
    }

    /// The pane `terminal`, of keeper `keeper`, was looked at: its notices are read, pushed ones too.
    func markRead(terminal: UInt64, keeper: String = "") {
        for index in items.indices
        where items[index].terminal == terminal || (!keeper.isEmpty && items[index].keeper == keeper) {
            items[index].read = true
        }
    }

    func markAllRead() {
        for index in items.indices { items[index].read = true }
    }

    func clear() { items.removeAll() }
}

/// The bell at the right of a window's tab strip: the unread count on it, amber while a notice wants the user now;
/// pressed, the notices, each opening its pane.
struct NoticesButton: View {
    /// The arrow edge that opens the popover under the bell. The two systems read the edge the other way round: the
    /// Mac as the bell's edge the popover hangs from, iPadOS as the popover's edge the arrow is on — given `.bottom`,
    /// the iPad opened it above the bell, squeezed under the status bar (2026-10-25).
    #if os(macOS)
    private static let below = Edge.bottom
    #else
    private static let below = Edge.top
    #endif

    let attention: Attention
    let size: CGFloat
    let textSize: CGFloat
    @State private var open = false

    var body: some View {
        let notices = attention.notices
        Button { open.toggle() } label: {
            Image(systemName: notices.unread > 0 ? "bell.badge" : "bell")
                .font(.system(size: textSize + 2))
                .symbolRenderingMode(.palette)
                .foregroundStyle(notices.unread > 0 ? (notices.urgent ? SD.amber : SD.tint) : SD.sub, SD.sub)
                .frame(width: size + 4, height: size)
                .overlay(alignment: .topTrailing) {
                    if notices.unread > 0 {
                        Text(notices.unread > 99 ? "99+" : String(notices.unread))
                            .font(.system(size: 9.5, weight: .bold)).monospacedDigit()
                            .foregroundStyle(SD.onTint)
                            .padding(.horizontal, 4).frame(minWidth: 15, minHeight: 15)
                            .background(Capsule().fill(notices.urgent ? SD.amber : SD.tint))
                            .offset(x: 2, y: -1)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(notices.unread > 0 ? "Notifications, \(notices.unread) unread" : "Notifications")
        .accessibilityIdentifier("tab.notices")
        .help("Notifications")
        .popover(isPresented: $open, arrowEdge: Self.below) {
            NoticesList(attention: attention) { open = false }
                .presentationCompactAdaptation(.popover)
        }
    }
}

/// The notices in the bell's popover, newest first.
struct NoticesList: View {
    static let maxHeight: CGFloat = 420

    let attention: Attention
    let close: () -> Void
    /// The rows' height, measured: the scroll view takes it, up to `maxHeight`.
    @State private var rowsHeight: CGFloat = 0

    var body: some View {
        let notices = attention.notices
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Notifications").font(.system(size: 14, weight: .semibold))
                Spacer()
                Group {
                    Button("Mark All Read") { notices.markAllRead() }
                        .disabled(notices.unread == 0)
                    Button("Clear") { notices.clear() }
                        .disabled(notices.items.isEmpty)
                }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(SD.tint)
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            Rectangle().fill(SD.sep).frame(height: 1)
            if notices.items.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "bell").font(.system(size: 22)).foregroundStyle(SD.faint)
                    Text("Nothing new").font(.system(size: 13, weight: .medium))
                    Text("A shell waiting for you, a long command's end, a trigger's match or a connection that ended "
                         + "shows here when it happens out of view.")
                        .font(.system(size: 11.5)).foregroundStyle(SD.sub).multilineTextAlignment(.center)
                }
                .padding(24)
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(notices.items) { notice in
                            Button { open(notice) } label: { NoticeRow(notice: notice) }
                                .buttonStyle(.plain)
                            Rectangle().fill(SD.sep).frame(height: 1).padding(.leading, 48)
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { rowsHeight = $0 }
                }
                // As high as its rows, up to `maxHeight`: a scroll view says no height of its own, and the iPad's
                // popover, sized by what its view asks for, drew a line (2026-10-25).
                .frame(height: min(max(rowsHeight, NoticeRow.estimatedHeight), Self.maxHeight))
            }
        }
        .frame(width: 360)
        .fixedSize(horizontal: false, vertical: true)
        .background(SD.win)
        .accessibilityIdentifier("notices")
        // Opened: the shells are listed again, so a wait answered meanwhile shows as passed.
        .onAppear { attention.refreshShells() }
    }

    private func open(_ notice: Notice) {
        attention.open(notice)
        close()
    }
}

private struct NoticeRow: View {
    /// A row's height before the rows are measured, so the first frame is not empty.
    static let estimatedHeight: CGFloat = 72

    let notice: Notice

    /// The row's last line: that a wait has passed; else where it ran, unless the title says it already (a pushed
    /// one's "GPU Box · aurora").
    private var foot: String? {
        if notice.passed { return "No longer waiting" }
        if notice.place.isEmpty || notice.title.hasPrefix(notice.place) { return nil }
        return notice.place
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Circle().fill(colour.opacity(0.16)).frame(width: 26, height: 26)
                .overlay(Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(colour))
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(verbatim: notice.title).font(.system(size: 13, weight: notice.read ? .regular : .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(notice.at, format: .relative(presentation: .numeric, unitsStyle: .abbreviated))
                        .font(.system(size: 11)).foregroundStyle(SD.faint)
                        .lineLimit(1).fixedSize()
                }
                if !notice.body.isEmpty {
                    // A program's words are what the user came to read: up to four lines of them.
                    Text(verbatim: notice.body).font(.system(size: 12)).foregroundStyle(SD.sub).lineLimit(4)
                }
                if let foot { Text(verbatim: foot).font(.system(size: 11)).foregroundStyle(SD.faint).lineLimit(1) }
            }
            if !notice.read {
                Circle().fill(SD.tint).frame(width: 7, height: 7).padding(.top, 6)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        // A wait that has passed stays, faded, so what was asked can still be read.
        .opacity(notice.passed ? 0.5 : 1)
        .contentShape(Rectangle())
    }

    private var symbol: String {
        switch notice.kind {
        case .message: "text.bubble"
        case .waiting: "hand.raised"
        case .finished: "checkmark"
        case .failed: "xmark"
        case .trigger: "bolt"
        case .connection: "bolt.horizontal"
        }
    }

    private var colour: Color {
        switch notice.kind {
        case .waiting: notice.passed ? SD.sub : SD.amber
        case .failed, .connection: SD.red
        default: SD.alive
        }
    }
}
