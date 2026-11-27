//
//  @file        PaneLines.swift
//  @description The lines under a terminal pane (design README §3, ROUND3.md §1.4, §8): the status line (state, where
//               it runs, branch, ports, size), a transfer line per file on its way to or from the host, and the state
//               line that replaces the status line while the pane is not simply running — connecting, reconnecting,
//               taken by another device, lost, refused, ended — with its actions, the terminal dimmed behind it.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-27
//
//  The states and their actions are the design's (02-CONNECTIONS.md §2, §3); their words follow round 3 §8 where the
//  app knows what they say. The transfer line is hidden while a state line shows.
//
//  A pane that watches a shell another client holds (07-TEAMS.md §1) says who holds it, with Take Keyboard, and does
//  not dim: the screen is what it is there for. A pane whose shell another device took over offers Watch beside Take
//  Back, to follow it there without taking it.
//
//  A shell found gone says how it ended, as its keeper left word (KeeperEnd, engine/Docs/KEEPER.md §7): closed, by which
//  device and when; its program's exit; or its keeper stopped without a word. Before 2026-10-26 every one said its
//  program had ended, and the iPads' tabs said so of the two shells the Mac had closed.
//

import SwiftUI
import SDCoreBridge
import TerminalKit

/// What a pane's state line says (round 3 §8).
struct PaneState {
    enum Tone { case neutral, warning, error }
    enum Action { case takeBack, watch, takeKeyboard, reconnect, reopen, forgetKey, copyKey, showLog }

    let tone: Tone
    let icon: String
    let title: String
    let detail: String
    /// The first is the primary.
    let actions: [Action]
    /// How strongly the terminal's last screen dims behind it, 0…1 (round 3 §8's "Screen" column: 1 hides it).
    let dim: Double

    /// The state of `handle`, nil while it simply runs.
    @MainActor
    static func of(_ handle: TerminalHandle, hostName: String) -> PaneState? {
        guard let state = stateOf(handle, hostName: hostName) else { return nil }
        // Where connecting went wrong, or is going on again, its log says how (ConnectLog.swift).
        guard !handle.connectLog.isEmpty, handle.state != .opening, !state.actions.contains(.showLog) else { return state }
        return PaneState(tone: state.tone, icon: state.icon, title: state.title, detail: state.detail,
                         actions: state.actions + [.showLog], dim: state.dim)
    }

    @MainActor
    private static func stateOf(_ handle: TerminalHandle, hostName: String) -> PaneState? {
        let host = hostName
        if let gone = handle.gone {
            switch gone {
            case .hostRestarted:
                let folder = handle.savedDirectory.isEmpty ? "its folder" : handle.tilde(handle.savedDirectory)
                let resume = handle.savedResume.isEmpty ? "" : " and resumes what ran there where it was"
                return PaneState(tone: .warning, icon: "↺", title: "\(host) restarted, and this shell ended with it",
                                 detail: "Reopen starts a shell in \(folder)\(resume).", actions: [.reopen], dim: 0.6)
            case .ended(let end):
                let ended = Self.ended(end, host: host, remote: handle.isRemote)
                return PaneState(tone: .neutral, icon: "■", title: ended.title, detail: ended.detail, actions: [],
                                 dim: 0.45)
            }
        }
        switch handle.state {
        case .running:
            guard handle.watching else { return nil }
            // Short enough for an iPhone's width; who holds the keyboard is the detail (Kennt, 2026-10-31: "Watching ·
            // MacBook Pro h…" was cut off).
            let holder = handle.holderName.map { "\($0) has the keyboard" } ?? "No one has the keyboard"
            return PaneState(tone: .neutral, icon: "◉", title: "Watching",
                             detail: "\(holder). What you type here goes nowhere until you take it.",
                             actions: [.takeKeyboard], dim: 0)
        case .opening:
            guard let destination = handle.destination else { return nil }
            let via = destination.jump.isEmpty ? "" : " · via \(destination.jump)"
            return PaneState(tone: .neutral, icon: "◌", title: "Connecting to \(host)…",
                             detail: ConnectModel.key(destination) + via, actions: [], dim: 1)
        case .reconnecting where handle.stillTrying:
            return PaneState(tone: .warning, icon: "↻", title: "\(host) cannot be reached. Still trying…",
                             detail: "The connection dropped over a minute ago. The shell keeps running there and comes "
                                + "back with its screen once the host can be reached.",
                             actions: [.reconnect], dim: 0.6)
        case .reconnecting:
            return PaneState(tone: .neutral, icon: "↻", title: "Reconnecting to \(host)…",
                             detail: "The connection dropped. The shell keeps running there and comes back with its screen.",
                             actions: [], dim: 0.6)
        case .lost(let takenOver, let reason):
            if takenOver || (handle.isRemote && !handle.keeperID.isEmpty && reason.isEmpty) {
                // Taken over, it says so on a host too: until 2026-10-29 a host's shell taken by another device read
                // "The connection to … ended", as a dropped network does. A keeper's link on a host that ended with no
                // word is the takeover the keeper could not tell, and keeps the connection's words.
                let title = takenOver || !handle.isRemote ? "Another device took this shell over"
                    : "The connection to \(host) ended"
                let place = handle.isRemote ? "on \(host)" : "here"
                return PaneState(tone: .neutral, icon: "⇆", title: title,
                                 detail: "Another device opened this shell. It still runs \(place).",
                                 actions: [.takeBack, .watch], dim: 0.6)
            }
            let nothing = handle.keeperID.isEmpty && handle.isRemote ? " Nothing on \(host) kept this shell." : ""
            return PaneState(tone: .warning, icon: "!", title: handle.isRemote ? "The connection to \(host) ended"
                             : "The connection to this shell's keeper ended",
                             detail: (reason.isEmpty ? "" : Sentence.of(reason)) + nothing,
                             actions: handle.isRemote || !handle.keeperID.isEmpty ? [.reconnect] : [], dim: 0.6)
        case .exited(let code, let signal):
            return PaneState(tone: .neutral, icon: "■",
                             title: signal.isEmpty ? "Process exited with code \(code)" : "Process ended by \(signal)",
                             // A console runs again (an adapter plugged back in, a session logged into anew).
                             detail: "", actions: handle.isRemote || handle.console != nil ? [.reconnect] : [], dim: 0.45)
        case .failed(let reason):
            if handle.hostKeyChanged != nil {
                return PaneState(tone: .error, icon: "✕", title: "Could not connect to \(host)",
                                 detail: "Its host key changed, so \(AppName.shown) refused the connection.",
                                 actions: [.forgetKey, .reconnect], dim: 0.75)
            }
            if let refused = handle.deviceKeyRefused {
                // A host whose password login is off cannot learn this device's key from it: another of the user's
                // devices that logs in there puts it on (06-SYNC.md §1; CalidaLab's droplet from an iPhone, 2026-11-27).
                return PaneState(tone: .error, icon: "!", title: "Could not connect to \(host)",
                                 detail: "\(refused) does not hold this device's key. Let this device in from one that "
                                    + "logs in there: the host's Who May Log In….",
                                 actions: [.copyKey, .reconnect], dim: 1)
            }
            return PaneState(tone: .error, icon: "!",
                             title: handle.isRemote ? "Could not connect to \(host)" : "Could not start the shell",
                             detail: Sentence.of(reason), actions: handle.isRemote ? [.reconnect] : [], dim: 1)
        }
    }

    /// What a pane says of its shell found gone, from how its keeper ended (nil: it left no word).
    @MainActor
    static func ended(_ end: SCKeeperEnd?, host: String, remote: Bool) -> (title: String, detail: String) {
        let place = remote ? "on \(host)" : "here"
        guard let end else {
            return ("This shell \(place) has ended", "Its keeper is gone and left no word of how.")
        }
        let when = Self.when(end.ended)
        let device: String
        if !end.byID.isEmpty ? end.byID == TerminalSession.deviceID : (!end.by.isEmpty && end.by == TerminalSession.deviceName) {
            device = "this device"
        } else {
            // Two devices may share a name (every iPad is "iPad"): the other is "another iPad".
            device = end.by == TerminalSession.deviceName ? "another \(end.by)" : end.by
        }
        let closed = device.isEmpty ? "Closed by another device\(when)." : "Closed on \(device)\(when)."
        if end.exited {
            let exit = end.signal.isEmpty ? "Its program exited with code \(end.exitCode)."
                : "Its program was ended by \(end.signal)."
            switch end.how {
            case .closed: return ("This shell \(place) has ended", "\(exit) \(closed)")
            case .expired: return ("This shell \(place) has ended", "\(exit) No device opened it within a day.")
            default: return ("This shell \(place) has ended", exit)
            }
        }
        switch end.how {
        case .closed:
            return ("This shell \(place) was closed", closed)
        case .stopped:
            return ("This shell \(place) was stopped", "Stopped\(when).")
        case .lost:
            let down = remote ? "\(host) shut down" : "this Mac shut down"
            return ("This shell \(place) has ended", "Its keeper stopped without a word: it was killed, or \(down).")
        case .signalled:
            let signal = end.keeperSignal.isEmpty ? "a signal" : end.keeperSignal
            return ("This shell \(place) has ended", "Its keeper was ended by \(signal)\(when).")
        default:
            return ("This shell \(place) has ended", when.isEmpty ? "" : "It ended\(when).")
        }
    }

    /// " at 00:22", " yesterday at 00:22" or " on Oct 24 at 00:22"; "" for no time.
    private static func when(_ seconds: Int64) -> String {
        guard seconds > 0 else { return "" }
        let date = Date(timeIntervalSince1970: TimeInterval(seconds))
        let time = date.formatted(date: .omitted, time: .shortened)
        if Calendar.current.isDateInToday(date) { return " at \(time)" }
        if Calendar.current.isDateInYesterday(date) { return " yesterday at \(time)" }
        return " on \(date.formatted(.dateTime.month(.abbreviated).day())) at \(time)"
    }
}

/// The state line (round 3 §8): icon, title over detail, then the actions.
struct StateLine: View {
    let state: PaneState
    let run: (PaneState.Action) -> Void
    /// Copy Public Key was used: it says Copied.
    @State private var copied = false

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Circle().fill(iconFill).frame(width: 26, height: 26)
                .overlay(Text(state.icon).font(.system(size: 12, weight: .bold)).foregroundStyle(iconColour))
            VStack(alignment: .leading, spacing: 2) {
                Text(state.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(2)
                if !state.detail.isEmpty {
                    Text(state.detail).font(.system(size: 12)).foregroundStyle(SD.sub).lineLimit(3)
                }
            }
            Spacer(minLength: 8)
            ForEach(Array(state.actions.enumerated()), id: \.offset) { index, action in
                // A button keeps its width and the title and detail wrap instead: on the iPhone's width the buttons
                // were squeezed, and Reconnect broke into "Reconnec / t" (the simulator, 2026-11-02).
                Button(title(action)) {
                    if action == .copyKey { copied = true }
                    run(action)
                }
                    .buttonStyle(SDButtonStyle(kind: action == .forgetKey ? .destructive : (index == 0 && action != .forgetKey
                        ? .primary : .secondary), height: 30))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(background)
        .overlay(alignment: .top) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    private func title(_ action: PaneState.Action) -> String {
        switch action {
        case .takeBack: "Take Back"
        case .watch: "Watch"
        case .takeKeyboard: "Take Keyboard"
        case .reconnect: "Reconnect"
        case .reopen: "Reopen"
        case .forgetKey: "Forget Old Key…"
        case .copyKey: copied ? "Copied" : "Copy Public Key"
        case .showLog: "Show Logs"
        }
    }

    private var background: Color {
        switch state.tone {
        case .neutral: SD.status
        case .warning: SD.amberSoft
        case .error: SD.redSoft
        }
    }

    private var iconFill: Color {
        switch state.tone {
        case .neutral: SD.field
        case .warning: SD.amberSoft
        case .error: SD.redSoft
        }
    }

    private var iconColour: Color {
        switch state.tone {
        case .neutral: SD.sub
        case .warning: SD.amber
        case .error: SD.red
        }
    }
}

/// The status line (README §3): the state, then where it runs, the branch and the ports, separated by │, and the
/// terminal's size at the right. A port on this Mac opens in the browser; one on a host is forwarded here
/// (ROUND3.md §5). In a narrow pane the state, the ports and the size keep their width and what runs where gives way,
/// cut in its middle: given no width of their own they had wrapped, "waitin" over "g" (2026-11-20).
struct StatusLine: View {
    let handle: TerminalHandle
    let place: String
    let open: (URL) -> Void
    /// Opens a port of the pane's host here (Port Forwarding).
    var forward: (TKTerminalPort) -> Void = { _ in }
    /// Opens a port's page in a pane beside (05-WINDOWS.md §2), from the port's menu; nil: not offered.
    var openPage: ((TKTerminalPort) -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            StatusDot(colour: handle.needsUser ? SD.red : handle.attention.waiting ? SD.amber
                      : (handle.keeperID.isEmpty ? SD.faint : SD.alive), size: 6)
            if handle.attention.waiting { Text("waiting").foregroundStyle(SD.amber).fixedSize() }
            ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                if index > 0 || handle.attention.waiting { Text("│").foregroundStyle(SD.faint) }
                Text(part).lineLimit(1).truncationMode(.middle)
            }
            if !handle.info.ports.isEmpty {
                Text("│").foregroundStyle(SD.faint)
                ForEach(handle.info.ports, id: \.port) { port in
                    Group {
                        if handle.isRemote {
                            Button(":" + String(port.port)) { forward(port) }
                                .help((port.process.isEmpty ? "" : "\(port.process) — ") + "open this port here")
                        } else {
                            Button(":" + String(port.port)) {
                                if let url = URL(string: "http://localhost:\(port.port)") { open(url) }
                            }
                            .help(port.process.isEmpty ? "Open in the browser" : "\(port.process) — open in the browser")
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(SD.tint)
                    .fixedSize()
                    .contextMenu {
                        if let openPage {
                            Button("Open Page Beside", systemImage: "rectangle.split.2x1") { openPage(port) }
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            Text("\(handle.size.columns) × \(handle.size.rows)").foregroundStyle(SD.faint).fixedSize()
        }
        .font(.system(size: Self.textSize, design: .monospaced))
        .foregroundStyle(SD.sub)
        .padding(.horizontal, 12)
        .frame(height: Self.height)
        .background(SD.status)
        .overlay(alignment: .top) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    /// What runs, where, its folder and branch.
    private var parts: [String] {
        var out: [String] = []
        if !handle.info.program.isEmpty { out.append(handle.info.program) }
        out.append(place)
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        if !folder.isEmpty { out.append(handle.tilde(folder)) }
        if !handle.info.branch.isEmpty { out.append(handle.info.branch) }
        return out
    }

    #if os(iOS)
    private static var height: CGFloat { UIDevice.current.userInterfaceIdiom == .phone ? 24 : 28 }
    private static var textSize: CGFloat { UIDevice.current.userInterfaceIdiom == .phone ? 10.5 : 11 }
    #else
    private static let height: CGFloat = 28
    private static let textSize: CGFloat = 11
    #endif
}

/// A pane's files on their way to or from its host (round 3 §1.4): one line each — direction, name, progress, size,
/// Cancel; one that failed says why, with Dismiss.
struct TransfersLine: View {
    let handle: TerminalHandle
    let session: TerminalSession

    var body: some View {
        VStack(spacing: 0) {
            ForEach(handle.transfers) { transfer in
                HStack(spacing: 10) {
                    Text(transfer.isUpload ? "↑" : "↓").font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(failed(transfer) ? SD.red : SD.tint)
                    Text(transfer.name).font(.system(size: 12, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    progress(transfer)
                    switch transfer.state {
                    case .failed(let reason):
                        Text("Failed: " + reason).font(.system(size: 11.5)).foregroundStyle(SD.red).lineLimit(1)
                        Button("Dismiss") { session.dismiss(transfer, from: handle) }.buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(SD.sub)
                    default:
                        Text(sizeText(transfer)).font(.system(size: 11.5)).foregroundStyle(SD.sub).lineLimit(1)
                        Button("Cancel") { session.cancel(transfer) }.buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium)).foregroundStyle(SD.sub)
                    }
                }
                .padding(.horizontal, 12)
                .frame(height: 28)
            }
        }
        .background(SD.status)
        .overlay(alignment: .top) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    private func failed(_ transfer: FileTransfer) -> Bool {
        if case .failed = transfer.state { return true }
        return false
    }

    private func progress(_ transfer: FileTransfer) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(SD.sep)
                Capsule().fill(failed(transfer) ? SD.red : SD.tint)
                    .frame(width: geometry.size.width * (transfer.fraction ?? 0))
            }
        }
        .frame(minWidth: 36, maxWidth: .infinity)
        .frame(height: 4)
    }

    private func sizeText(_ transfer: FileTransfer) -> String {
        let format = ByteCountFormatter()
        format.countStyle = .file
        guard transfer.total > 0 else { return format.string(fromByteCount: transfer.done) }
        return "\(format.string(fromByteCount: transfer.done)) of \(format.string(fromByteCount: transfer.total))"
    }
}
