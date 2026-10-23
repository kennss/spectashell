//
//  @file        TerminalSession.swift
//  @description The app's terminals and the core under them: starts SDCore, opens and closes terminals on it, feeds
//               each terminal's frames to its model and acknowledges them, and keeps what the core says about each one
//               (title, folder, how it ended) where its window can show it (Docs/DESIGN.md §3, §4.2).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Threading: SDCore calls back on its own threads, in order; every message is handed to the main queue with
//  DispatchQueue.main.async, which keeps that order (a Task would not), and handled there. Frames are acknowledged once
//  applied, which paces the next ones (engine/termhost/pacer.go).
//
//  A terminal is named by an id this session chooses, never reused while the app runs. Local terminals are opened
//  persistent: their programs outlive the app in their keepers, and stop() leaves them there (DESIGN.md §5.1).
//

import Foundation
import Observation
import os
import SDCoreBridge
import TerminalKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One terminal the app opened: its model, and what the core said about it.
@MainActor @Observable
final class TerminalHandle: Identifiable {
    enum State: Equatable {
        /// Asked for; no frame yet.
        case opening
        case running
        /// The program ended; the screen stays.
        case exited(code: Int32, signal: String)
        /// The link to the program ended without its end: another device took its keeper over, or the keeper went away.
        case lost(takenOver: Bool, reason: String)
        /// The program could not be started.
        case failed(String)
    }

    let id: UInt64
    @ObservationIgnored let model: TerminalModel
    /// The keeper holding the program (Opened), to attach to it again.
    var keeperID = ""
    var title = ""
    var directory = ""
    var state = State.opening
    /// Whether the pane wants the user (Attention.swift).
    var attention = PaneAttention()
    /// What runs in the shell, as its keeper last read it.
    var info = TKTerminalInfo()

    /// The status line (sdterm's): the program in front, its folder (home as ~), its branch.
    var summary: String {
        var parts: [String] = []
        if !info.program.isEmpty { parts.append(info.program) }
        let directory = info.directory.isEmpty ? self.directory : info.directory
        if !directory.isEmpty { parts.append(Self.tilde(directory)) }
        if !info.branch.isEmpty { parts.append(info.branch) }
        return parts.joined(separator: " · ")
    }

    /// The home folder written as ~.
    static func tilde(_ path: String) -> String {
        let home = NSHomeDirectory()
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    init(id: UInt64) {
        self.id = id
        self.model = TerminalModel(id: TerminalID(id))
    }

    /// The line under an ended terminal saying why it ended, or nil while it runs (sdterm.md §1).
    var endLine: String? {
        switch state {
        case .opening, .running:
            return nil
        case .exited(let code, let signal):
            return signal.isEmpty ? "Process exited with code \(code)" : "Process ended by \(signal)"
        case .lost(let takenOver, let reason):
            return takenOver ? "Another device took this shell over. It still runs there."
                : "The connection to this shell's keeper ended" + (reason.isEmpty ? "." : ": \(reason)")
        case .failed(let reason):
            return "Could not start the shell: \(reason)"
        }
    }
}

/// The app's terminals and SDCore.
@MainActor
final class TerminalSession {
    private static let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "sdTerm", category: "session")

    private(set) var terminals: [UInt64: TerminalHandle] = [:]
    private var core: Core!
    private var nextID: UInt64 = 1
    /// Text to type at a terminal's first prompt, and when it is typed anyway (typeAtFirstPrompt).
    private var typeAhead: [UInt64: String] = [:]
    /// How long a shell is given to report its first prompt before the text is typed anyway: a shell without shell
    /// integration never reports one (sdterm.md §2.3).
    private let typeAheadWait: TimeInterval = 3

    /// Called once the core is ready, with this Mac's keepers waiting to be attached again, and why local shells
    /// cannot run (empty when they can).
    var onReady: ((_ kept: [TKKeptTerminal], _ localUnavailable: String) -> Void)?
    /// Whether new local shells start with shell integration (the setting).
    var shellIntegration = true
    /// Where programs' notifications, bells, status and finished commands go.
    var attention: Attention?
    /// Called when a terminal's program exited normally (status 0): its window closes (sdterm.md §1).
    var onFinished: ((TerminalHandle) -> Void)?

    init() {
        core = Core { [weak self] message in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(message) }
            }
        }
    }

    /// Starts the core.
    func start() {
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        let support = AppFolders.support
        core.start(SCStart.with {
            $0.appName = "sdTerm"
            $0.appVersion = version
            $0.keeperPath = AppFolders.keeper?.path ?? ""
            $0.keepersFolder = "sdTerm"
            $0.keepersOverride = "SDTERM_RUNTIME_DIR"
            $0.integrationDir = support.appendingPathComponent("shell-integration").path
            $0.preferredLanguages = Locale.preferredLanguages
            $0.build = "\(version)+\(build)"
            $0.crashFile = support.appendingPathComponent("core-crash.log").path
        })
    }

    /// Lets go of every terminal; their programs stay in their keepers.
    func stop() {
        core.stop()
    }

    /// Opens a terminal on this Mac: a new login shell in `directory` (nil: home), or the keeper `adopt` names.
    func openLocal(adopt: String? = nil, directory: String? = nil) -> TerminalHandle {
        let integration = shellIntegration
        let handle = TerminalHandle(id: nextID)
        nextID += 1
        terminals[handle.id] = handle
        core.send(SCAppToCore.with {
            $0.openLocal = TKTerminalOpen.with { open in
                open.terminalID = handle.id
                if let adopt {
                    open.adopt = adopt
                    handle.keeperID = adopt
                } else {
                    open.persist = true
                    open.shellIntegration = integration
                    if let directory { open.workingDirectory = directory }
                }
            }
        })
        return handle
    }

    /// Attaches again to the keeper of a terminal whose link was lost, as a new terminal.
    func reattach(_ handle: TerminalHandle) -> TerminalHandle? {
        guard !handle.keeperID.isEmpty else { return nil }
        forget(handle)
        return openLocal(adopt: handle.keeperID)
    }

    /// Types `text` into the terminal at its shell's first prompt, without running it — when shell integration reports
    /// the folder (OSC 7, which it does at each prompt), else after typeAheadWait. Typed as the shell starts, it would
    /// come before the prompt and appear twice (SiliconDesk's bug of 2026-10-23, sdterm.md §2.3).
    func typeAtFirstPrompt(_ handle: TerminalHandle, _ text: String) {
        guard !text.isEmpty else { return }
        typeAhead[handle.id] = text
        DispatchQueue.main.asyncAfter(deadline: .now() + typeAheadWait) { [weak self] in
            MainActor.assumeIsolated { self?.flushTypeAhead(handle.id) }
        }
    }

    private func flushTypeAhead(_ id: UInt64) {
        guard let text = typeAhead.removeValue(forKey: id) else { return }
        core.send(SCAppToCore.with {
            $0.write = TKTerminalWrite.with { write in
                write.terminalID = id
                write.data = Data(text.utf8)
                write.paste = true
            }
        })
    }

    func send(_ input: TKTerminalInput) {
        core.send(SCAppToCore.with { $0.input = input })
    }

    func resize(_ resize: TKTerminalResize) {
        core.send(SCAppToCore.with { $0.resize = resize })
    }

    /// Hangs a terminal up: its program ends with its keeper.
    func close(_ handle: TerminalHandle) {
        guard terminals[handle.id] != nil else { return }
        core.send(SCAppToCore.with { $0.close = TKTerminalClose.with { $0.terminalID = handle.id } })
    }

    /// The colours the views draw with, for the programs' colour queries.
    func setColors(_ colors: TKTerminalColors) {
        core.send(SCAppToCore.with { $0.colors = colors })
    }

    private func forget(_ handle: TerminalHandle) {
        terminals[handle.id] = nil
        handle.model.markClosed()
    }

    private func handle(_ message: SCCoreToApp) {
        switch message.kind {
        case .ready(let ready):
            if !ready.previousCrash.isEmpty {
                Self.log.fault("SDCore crashed in the previous run:\n\(ready.previousCrash, privacy: .public)")
            }
            onReady?(ready.kept, ready.localUnavailable)
        case .opened(let opened):
            terminals[opened.terminalID]?.keeperID = opened.keeperID
        case .frame(let frame):
            guard let handle = terminals[frame.terminalID] else { return }
            do {
                try handle.model.apply(frame)
                if handle.state == .opening { handle.state = .running }
                core.send(SCAppToCore.with {
                    $0.ack = TKTerminalAck.with { $0.terminalID = frame.terminalID; $0.seq = frame.seq }
                })
            } catch {
                Self.log.error("terminal \(frame.terminalID): \(String(describing: error), privacy: .public)")
                core.send(SCAppToCore.with { $0.startOver = SCStartOver.with { $0.terminalID = frame.terminalID } })
            }
        case .event(let event):
            guard let handle = terminals[event.terminalID] else { return }
            apply(event, to: handle)
        case .closed(let closed):
            if let handle = terminals[closed.terminalID] { forget(handle) }
        case .lost(let lost):
            terminals[lost.terminalID]?.state = .lost(takenOver: lost.takenOver, reason: lost.reason)
        case .clipboard(let clipboard):
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(clipboard.text, forType: .string)
            #else
            UIPasteboard.general.string = clipboard.text
            #endif
        case .log(let log):
            switch log.level {
            case .fault: Self.log.fault("\(log.message, privacy: .public)")
            case .error: Self.log.error("\(log.message, privacy: .public)")
            case .debug: Self.log.debug("\(log.message, privacy: .public)")
            default: Self.log.info("\(log.message, privacy: .public)")
            }
        case nil:
            break
        }
    }

    private func apply(_ event: TKTerminalEvent, to handle: TerminalHandle) {
        switch event.kind {
        case .title(let title):
            handle.title = title
        case .workingDirectory(let directory):
            handle.directory = directory
            flushTypeAhead(handle.id) // the shell's prompt is up
        case .exited(let exited):
            handle.state = .exited(code: exited.exitCode, signal: exited.signal)
            if exited.exitCode == 0 && exited.signal.isEmpty {
                onFinished?(handle)
            }
        case .openFailed(let reason):
            handle.state = .failed(reason)
        case .notification(let note):
            attention?.notification(note, in: handle)
        case .bell:
            attention?.bell(in: handle)
        case .status(let status):
            attention?.status(status, in: handle)
        case .commandFinished(let command):
            attention?.commandFinished(command, in: handle)
        case .info(let info):
            handle.info = info
        case .triggered, nil:
            break
        }
    }
}

/// Where the app keeps its files, and the keeper it carries.
enum AppFolders {
    /// ~/Library/Application Support/sdTerm, created when missing.
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("sdTerm", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// The keeper for local shells (Contents/Helpers/sdterm-keeper), on the Mac.
    static var keeper: URL? {
        #if os(macOS)
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/sdterm-keeper")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
        #else
        return nil
        #endif
    }
}
