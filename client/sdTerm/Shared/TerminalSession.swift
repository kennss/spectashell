//
//  @file        TerminalSession.swift
//  @description The app's terminals and the core under them: starts SDCore, opens and closes terminals on it — local
//               shells and shells on hosts — feeds each terminal's frames to its model and acknowledges them, keeps
//               what the core says about each one (title, folder, how it ended) where its window can show it, and
//               passes on what a connection asks of the user (Docs/design/01-DESIGN.md §3, §4.2, 02-CONNECTIONS.md §2).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-27
//
//  Threading: SDCore calls back on its own threads, in order; every message is handed to the main queue with
//  DispatchQueue.main.async, which keeps that order (a Task would not), and handled there. Frames are acknowledged once
//  applied, which paces the next ones (engine/termhost/pacer.go).
//
//  A terminal is named by an id this session chooses, never reused while the app runs. Local terminals are opened
//  persistent: their programs outlive the app in their keepers, and stop() leaves them there (02-CONNECTIONS.md §1). A
//  shell on a host is in a keeper there when the user keeps that host's shells running (Destination.keeper,
//  02-CONNECTIONS.md §3): its pane then comes back by itself after a lost connection (Lost.reconnecting, then Opened
//  again), and with the next launch; without a keeper it ends with its connection, and its pane offers Reconnect.
//
//  How each connecting goes — its stage and a line for its log — is kept on the terminal's handle (connectStage,
//  connectLog), for the pane to show while it connects and the log after (ConnectLog.swift).
//
//  A kept shell can be joined to watch (`join`, Docs/design/07-TEAMS.md §1): its pane shows what another client does in
//  it, at that client's size, until the user takes the keyboard (`take`); who holds it and who watches come as the
//  terminal's Present (TerminalHandle.present). A pane that held its shell watches once another takes it.
//
//  checkConnections() is called when the app comes to the front, the Mac wakes or the network changes, so a dead
//  connection is found in seconds rather than minutes (02-CONNECTIONS.md §4).
//
//  Questions: a connection's questions go to `onQuestion` for the window to show, except the device key's signature,
//  which is answered here — the owner is asked (Face ID, DeviceOwner) and the key signs (01-DESIGN.md §4.3). The device
//  key's public half goes to the core at start; loading it asks nothing. A host the agent is forwarded to asking for
//  the key's signature is asked about on a check of its own, which names the host and what the signature is for
//  (SignQuestion.forwarded, 02-CONNECTIONS.md §2).
//

import Foundation
import Hosts
import Identity
import Observation
import os
import SDCoreBridge
import Snippets
import Triggers
import TerminalKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A telnet server the app connects to itself (02-CONNECTIONS.md §6).
struct TelnetTarget: Hashable {
    let host: String
    let port: Int
}

/// What a serial console's buttons ask of it (02-CONNECTIONS.md §6), the words its bridge reads.
enum ConsoleControl: String {
    /// Release Port: the port closed, so another program can open it; the session and its output stay.
    case release
    /// Reopen Port: taken back.
    case reopen
    /// Send Break: a break on the line (a router's ROM monitor, a password recovery).
    case `break`
}

/// A console a pane runs (02-CONNECTIONS.md §6): a serial port or a telnet session, as its saved host describes it.
struct Console: Equatable {
    /// .serial or .telnet.
    let kind: HostConnection
    /// The program its keeper runs: spectashell-keeper serial … or telnet …; empty for telnet the app connects itself.
    let argv: [String]
}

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
        /// The link to a keeper on a host was lost, and the core is connecting again by itself.
        case reconnecting
        /// The program could not be started.
        case failed(String)
    }

    let id: UInt64
    @ObservationIgnored let model: TerminalModel
    /// The screen's size, as its last frame said (the model's, which is not observed): the status line shows it.
    private(set) var size = TerminalSize(columns: 0, rows: 0)
    /// The keeper holding the program (Opened), to attach to it again.
    var keeperID = ""
    /// The device that started the keeper, by its id (Opened.keeper_started_by_id); empty until the keeper is reached,
    /// and for a keeper started before keepers kept it (2026-10-30).
    var keeperStartedByID = ""
    /// Its keeper tells this device, once away, what the program needs (Opened.keeper_pushes): then the keeper is the
    /// one sender of its notifications (08-PUSH.md §4.3). False until the keeper is reached.
    var keeperPushes = false
    var title = ""
    var directory = ""
    var state = State.opening
    /// Reconnecting for longer than a wake or a change of network takes (TerminalSession.stillTryingAfter): the host
    /// cannot be reached, and the core still tries. Red in Running, as a link lost for good is (a review of 2026-10-27).
    var stillTrying = false
    /// When the link was lost and reconnecting began; nil when not reconnecting.
    var reconnectingSince: Date?
    /// Whether the pane wants the user (Attention.swift).
    var attention = PaneAttention()
    /// What runs in the shell, as its keeper last read it.
    var info = TKTerminalInfo()
    /// Where a shell on a host connects; nil for a local shell.
    let destination: SCDestination?
    /// The saved host the shell was opened from, by its id (TerminalOpen.origin), as its keeper keeps it whatever
    /// address this device reaches it by: what the pane is named after (WindowModel.hostName). Empty when not known — a
    /// local shell, one on a host not in the book, or a keeper started before 2026-10-27.
    var origin = ""
    /// The host presented a key other than the one trusted for it (the connection was refused).
    var hostKeyChanged: SCHostKeyChanged?
    /// The host that refused this device's key, with no other way in left (DeviceKeyRefused): the pane says how the key
    /// gets there (06-SYNC.md §1). Nil when none did.
    var deviceKeyRefused: String?
    /// The host's boot when its keeper was last reached (Opened.host_boot), saved with the layout.
    var hostBoot = ""
    /// The host's system as it names it ("Linux", "Darwin"; Opened.host_system), for its kind.
    var hostSystem = ""
    /// What the host is beyond its system ("nas", "gpu"…; Opened.host_platform), for its kind.
    var hostPlatform = ""
    /// The host's operating system ("ubuntu", "synology"…; Opened.host_os), for its logo; empty: not read.
    var hostOS = ""
    /// What the host was seen to be, for its kind and logo.
    var seen: SeenSystem { SeenSystem(system: hostSystem, platform: hostPlatform, os: hostOS, machine: hostMachine) }

    /// The pane needs the user to act (red, as Running's trouble, 04-APP.md §5): it could not connect, its link ended
    /// for good — not taken over by another device — its host has not been reached for over a minute, or a crash ended
    /// its program (RunningShell.crashSignals). Until 2026-10-29 a tab said such a pane only through the unread notice of
    /// its end, in amber, the mark of a program waiting: a desk was amber while Running, which lists no failed pane,
    /// was green (a review of 2026-10-29).
    var needsUser: Bool {
        switch state {
        case .failed: true
        case .lost(let takenOver, _): !takenOver
        case .reconnecting: stillTrying
        case .exited(_, let signal): RunningShell.crashSignals.contains(signal)
        default: false
        }
    }

    /// The link has been reconnecting since `reconnectingSince` for as long as a host may take to come back: it is
    /// marked still trying; a link that came back, or was lost again since, is left alone. `now` for the tests.
    func noteStillTrying(now: Date = .now) {
        guard state == .reconnecting, let since = reconnectingSince,
              now.timeIntervalSince(since) >= TerminalSession.stillTryingAfter - 1 else { return }
        stillTrying = true
    }
    /// The machine the host is, the same by any address (Opened.host_machine); empty: not read.
    var hostMachine = ""
    /// The user the shell's connection logged in as (Opened.login_user); empty: not told.
    var loginUser = ""
    /// The login's home folder on the host (Opened.host_home), for writing its folders from ~; empty until known.
    var hostHome = ""
    /// Why the keeper this pane was to attach to is gone: its host restarted, or it ended — as its keeper left word of
    /// how (closed, and by which device; its program's exit), nil when it left none (KeeperGone.end).
    enum Gone { case hostRestarted, ended(SCKeeperEnd?) }
    var gone: Gone?
    /// The pane was opened to watch its shell, joined from its keeper (07-TEAMS.md §1).
    var joined = false
    /// Who holds the shell's keyboard and who watches it, as its keeper last said; nil until a keeper that shares its
    /// program says.
    var present: TKTerminalPresent?
    /// Another client holds the keyboard: the pane watches, at that client's size, and what is typed goes nowhere.
    var watching: Bool { present.map { !$0.holding } ?? joined }
    /// The one holding the keyboard while the pane watches, by name ("Kennt's MacBook Pro"); nil when none does.
    var holderName: String? {
        guard let present, present.hasHolder else { return nil }
        let holder = present.holder
        if holder.clientID == TerminalSession.deviceID { return TerminalSession.deviceName }
        if holder.client.isEmpty { return "another device" }
        return holder.client == TerminalSession.deviceName ? "another \(holder.client)" : holder.client
    }
    /// The shell has ended: found gone (closed, expired, its host restarted) or its program exited. Nothing runs in the
    /// pane any more; at most it opens a new shell (Reopen, Reconnect).
    var hasEnded: Bool {
        if gone != nil { return true }
        if case .exited = state { return true }
        return false
    }
    /// The folder and resume command saved for the pane, for opening it again on its host after a restart there.
    var savedDirectory = ""
    var savedResume = ""
    /// Files going to or coming from the pane's host now, and those that failed until the user dismisses them
    /// (HostFiles.swift).
    var transfers: [FileTransfer] = []
    /// A command the shell did not find, typed with the Korean input on, and the keys it was meant as ("ㅣㄴ", "ls"),
    /// which the pane offers to run (HangulKeys); nil after the next command or once answered.
    var typedInKorean: (typed: String, meant: String)?
    /// How far connecting to the host has come (ConnectProgress, 02-CONNECTIONS.md §2): the stage of the attempt now or
    /// last made, which the pane shows while it connects, and the log of the attempts, oldest first (ConnectLog.swift).
    private(set) var connectStage = SCConnectProgress.Stage.reaching
    private(set) var connectLog: [ConnectLine] = []

    /// Takes a line of the connection's progress: a new attempt's first line starts its part of the log.
    func noteProgress(_ progress: SCConnectProgress, at time: Date = Date()) {
        let attempt = (connectLog.last?.attempt ?? 0) + (progress.first || connectLog.isEmpty ? 1 : 0)
        if progress.stage != .unspecified { connectStage = progress.stage }
        connectLog.append(ConnectLine(id: (connectLog.last?.id ?? 0) + 1, attempt: attempt,
                                      began: progress.first || connectLog.isEmpty
                                          ? time.addingTimeInterval(-Double(progress.elapsedMs) / 1000)
                                          : connectLog.last?.began ?? time,
                                      elapsedMS: progress.elapsedMs, stage: connectStage, text: progress.line))
        // A pane reconnecting for days keeps its last attempts, not every line since it opened.
        if connectLog.count > ConnectLine.kept, let oldest = connectLog.first?.attempt {
            connectLog.removeAll { $0.attempt == oldest && $0.attempt != attempt }
        }
    }

    /// Whether the shell is on a host.
    /// A telnet session the app connects itself (02-CONNECTIONS.md §6): its server; nil for any other terminal.
    var telnet: TelnetTarget?
    /// The console it runs, a serial port or a telnet session (02-CONNECTIONS.md §6), as its saved host (`origin`)
    /// says; nil for a shell.
    var console: Console?

    var isRemote: Bool { destination != nil || telnet != nil }

    /// Whether this device started the shell: one with no keeper, or a keeper not yet reached that this device is
    /// starting, or one whose keeper says so. A shell another device started — or whose keeper does not say, as one
    /// started before 2026-10-30 — is left to its keeper by Close, and ended only by End Shell (05-WINDOWS.md §1).
    var startedHere: Bool { keeperID.isEmpty || keeperStartedByID == TerminalSession.deviceID }

    /// The host as the user names it ("nas", "me@10.0.0.2:2222"; a telnet server "switch" or "10.0.0.5:2003").
    var hostLabel: String {
        if let telnet { return telnet.port == 23 ? telnet.host : "\(telnet.host):\(telnet.port)" }
        guard let destination else { return "" }
        var s = destination.user.isEmpty ? destination.host : "\(destination.user)@\(destination.host)"
        if destination.port != 0 && destination.port != 22 { s += ":\(destination.port)" }
        return s
    }

    /// The status line (sdterm's): the program in front, its folder (home as ~), its branch.
    var summary: String {
        var parts: [String] = []
        if !info.program.isEmpty { parts.append(info.program) }
        let directory = info.directory.isEmpty ? self.directory : info.directory
        if !directory.isEmpty { parts.append(tilde(directory)) }
        if !info.branch.isEmpty { parts.append(info.branch) }
        return parts.joined(separator: " · ")
    }

    /// A folder of this pane's shell with its home written as ~: the host's home for a shell on a host (shown whole
    /// until the host says it), this Mac's for a local shell. The app's own home is not a host's: an iPad's is its app
    /// container, so a host's folders were never shortened there (2026-10-23).
    func tilde(_ path: String) -> String {
        Self.tilde(path, home: isRemote ? hostHome : NSHomeDirectory())
    }

    /// `path` with `home` written as ~; whole when `home` is empty.
    static func tilde(_ path: String, home: String) -> String {
        guard !home.isEmpty, home != "/" else { return path }
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    init(id: UInt64, destination: SCDestination? = nil) {
        self.id = id
        self.destination = destination
        self.model = TerminalModel(id: TerminalID(id))
        size = TerminalSize(columns: model.columns, rows: model.rows)
    }

    /// Takes the model's size after a frame, when it changed.
    func noteSize() {
        let now = TerminalSize(columns: model.columns, rows: model.rows)
        if now != size { size = now }
    }
}

/// A screen's size in cells.
struct TerminalSize: Equatable {
    var columns: Int
    var rows: Int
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
    /// A terminal opened (again, after a reconnect too); on a host, with its system when it was read
    /// (TerminalHandle.hostSystem).
    var onOpened: ((TerminalHandle) -> Void)?
    /// The console the saved host `origin` names is (02-CONNECTIONS.md §6) — what it is and the program it runs, for
    /// its pane's controls and for opening it again; nil for a host that is no console. The app sets it from its book.
    var consoleOf: ((String) -> Console?)?

    func console(_ origin: String) -> Console? { origin.isEmpty ? nil : consoleOf?(origin) }
    /// This Mac as hosts are named (Ready.machine): a serial port made on it names it so (02-CONNECTIONS.md §6); empty
    /// on the iPad and iPhone.
    private(set) var thisMachine = ""

    /// Whether new shells start with shell integration (the setting; follow(shellIntegrationOf:) keeps it the user's).
    var shellIntegration = true

    /// Keeps `shellIntegration` the user's setting, now and as it changes. The Mac and the iPad and iPhone call it at
    /// launch; until 2026-10-27 only the Mac did, so the setting changed nothing on the iPad and iPhone.
    func follow(shellIntegrationOf settings: TerminalSettingsStore) {
        withObservationTracking {
            shellIntegration = settings.shellIntegration
        } onChange: { [weak self] in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.follow(shellIntegrationOf: settings) } }
        }
    }
    /// Where programs' notifications, bells, status and finished commands go.
    var attention: Attention?
    /// This device's key as loaded when the core started; nil when it could not be.
    private(set) var identity: DeviceIdentity?
    /// This device's listing key, as loaded at start; nil when it could not be.
    private(set) var listingIdentity: DeviceIdentity?
    /// A host presented a key other than the one trusted, and the connection was refused (KeyRecords); the pane
    /// connecting, when one was.
    var onHostKeyChanged: ((SCHostKeyChanged, TerminalHandle?) -> Void)?
    /// A host's trusted key is being forgotten, here or for another device (KeyRecords).
    var onHostKeyForgotten: ((String) -> Void)?
    /// A forward's state (ForwardsModel).
    var onForward: ((SCForward) -> Void)?
    /// An agent's command to a page beside its shell (05-WINDOWS.md §3), answered with `replyToPage`; none set: every
    /// command is answered as not taken, so no agent waits.
    var onPageCommand: ((SCPageCommand) -> Void)?
    /// The device key was put on a host (KeyRecords); the pane whose connection asked, when one did.
    var onDeviceKeyInstalled: ((SCDeviceKeyInstalled, TerminalHandle?) -> Void)?
    /// A command shell integration reported ended, in a pane: for the History (CommandHistory).
    var onCommandFinished: ((TKTerminalCommandFinished, TerminalHandle) -> Void)?
    /// Called when a terminal's program exited normally (status 0): its window closes (sdterm.md §1).
    var onFinished: ((TerminalHandle) -> Void)?
    /// A connection asks the user something (a host key, a password, a code, putting the device key on a host); the
    /// handle is the terminal connecting. Answered with answer(_:_:).
    var onQuestion: ((SCQuestion, TerminalHandle?) -> Void)?
    /// A question is no longer asked: its connection stopped.
    var onQuestionWithdrawn: ((UInt64) -> Void)?
    /// The host book of ~/.ssh/config, after listHosts().
    var onHosts: ((SCHosts) -> Void)?
    /// Every key in sdTerm's known_hosts (06-SYNC.md §1): after the core is ready, after the user trusted a key, and
    /// as the answer to the request numbered `request` (trustHostKeys, forgetHostKey; 0: none).
    var onTrustedHostKeys: ((_ keys: [SCTrustedHostKey], _ request: UInt64) -> Void)?
    /// Answers awaited for lists of a host's kept shells, by request.
    private var keptRequests: [UInt64: (SCKeptOnHost) -> Void] = [:]
    /// Answers awaited for removals of ended shells, by request.
    private var removeRequests: [UInt64: (String) -> Void] = [:]
    private var pathRequests: [UInt64: ([String]) -> Void] = [:]
    private var folderRequests: [UInt64: (SCSSHFolder) -> Void] = [:]
    private var serialPortRequests: [UInt64: (SCSerialPorts) -> Void] = [:]
    private var pushRequests: [UInt64: (SCPushCommandDone) -> Void] = [:]
    private var patternRequests: [UInt64: (String) -> Void] = [:]
    /// The triggers as every TerminalOpen carries them, and their names by id for their notifications.
    private var triggerMessages: [TKTerminalTrigger] = []
    private var triggerNames: [String: String] = [:]
    private var nextRequest: UInt64 = 1
    /// Transfers running, by id, with the pane each is for and what is done when it ends.
    /// Transfers running: a pane's (shown under it) or the file manager's (handle nil: it shows its own).
    private var transfers: [UInt64: (transfer: FileTransfer, handle: TerminalHandle?, ended: (FileTransfer) -> Void)] = [:]
    /// The file manager's folders asked for, its changes running with what each asks when a name is taken, its counts
    /// and searches (each told until it says done), places and thumbnails (03-FILES.md §2).
    private var listings: [UInt64: (SCFolder) -> Void] = [:]
    /// Config files read to import hosts from (readConfig), by request.
    private var configReads: [UInt64: (SCHosts) -> Void] = [:]
    private var fileOps: [UInt64: (done: (SCFileOpDone) -> Void, nameTaken: (SCNameTaken) -> Void,
                                   progress: (SCFileOpProgress) -> Void)] = [:]
    private var infoRequests: [UInt64: (SCInfo) -> Void] = [:]
    private var searches: [UInt64: (SCFound) -> Void] = [:]
    private var placeRequests: [UInt64: (SCPlaces) -> Void] = [:]
    private var hostKeyRequests: [UInt64: (SCHostKeysDone) -> Void] = [:]
    /// RemoveKeys asked of the core and not answered yet, by request id.
    @ObservationIgnored private var removeKeyRequests: [UInt64: (SCKeysRemoved) -> Void] = [:]
    /// OwnDevicesOnHost asked of the core and not answered yet, by request id.
    @ObservationIgnored private var ownDevicesRequests: [UInt64: (SCOwnDevicesOnHostDone) -> Void] = [:]
    private var thumbnailRequests: [UInt64: (SCThumbnail) -> Void] = [:]
    private var fileTexts: [UInt64: (SCFileText) -> Void] = [:]
    private var fileWrites: [UInt64: (SCFileWritten) -> Void] = [:]
    private var nextTransfer: UInt64 = 1
    /// This device's key, from the Keychain; signing with it asks the owner.
    private let identityStore = DemoMode.isOn
        ? KeychainIdentityStore(comment: TerminalSession.deviceKeyComment, service: DemoMode.keychainService)
        : KeychainIdentityStore(comment: TerminalSession.deviceKeyComment)
    /// The listing key's: hosts take it only to list their keepers, and it signs with no one asked (02-CONNECTIONS.md
    /// §3).
    private let listingStore = KeychainIdentityStore.listing(comment: TerminalSession.listingKeyComment,
                                                             service: DemoMode.isOn ? DemoMode.keychainService : nil)

    init() {
        core = Core { [weak self] message in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(message) }
            }
        }
    }

    /// How long a link may take to come back before its host counts as not reached (TerminalHandle.stillTrying): a
    /// Mac waking or a network changing brings it back within seconds, so red does not light at every wake.
    static let stillTryingAfter: TimeInterval = 60

    /// Starts the core.
    func start() {
        DeviceName.shared.observe { [weak self] name in
            self?.core.send(SCAppToCore.with { $0.setDeviceName = SCSetDeviceName.with { $0.name = name } })
        }
        let info = Bundle.main.infoDictionary ?? [:]
        let version = info["CFBundleShortVersionString"] as? String ?? ""
        let build = info["CFBundleVersion"] as? String ?? ""
        let support = AppFolders.support
        core.start(SCStart.with {
            $0.appName = "sdTerm"
            $0.appVersion = version
            $0.deviceName = Self.deviceName
            $0.deviceID = Self.deviceID
            $0.keeperPath = AppFolders.keeper?.path ?? ""
            $0.keepersFolder = "SpectaShell"
            $0.keepersOverride = "SPECTASHELL_RUNTIME_DIR"
            $0.integrationDir = support.appendingPathComponent("shell-integration").path
            $0.preferredLanguages = Locale.preferredLanguages
            // The environment as it is now, with what DemoMode.prepare changed: the core's own copy is the one Go took
            // when the app was loaded, before any of the app's code ran (core.proto, Start.environment).
            $0.environment = ProcessInfo.processInfo.environment.map { "\($0.key)=\($0.value)" }
            $0.build = Self.keeperBuild ?? "\(version)+\(build)"
            $0.crashFile = support.appendingPathComponent("core-crash.log").path
            #if os(macOS)
            $0.sshDir = DemoMode.subfolder("ssh")?.path ?? (NSHomeDirectory() as NSString).appendingPathComponent(".ssh")
            // Local shells' keepers run a copy of the app's keeper program kept here, never the app's own: an update
            // deletes the old app, and a keeper whose program is gone loses its shells' protected folders
            // (02-CONNECTIONS.md §1).
            $0.keeperPrograms = support.appendingPathComponent("keeper-programs").path
            #endif
            $0.knownHosts = support.appendingPathComponent("known_hosts").path
            $0.deviceHome = DeviceFiles.home.path(percentEncoded: false)
            $0.deviceDownloads = DeviceFiles.downloads.path(percentEncoded: false)
            $0.deviceTrash = DeviceFiles.trash?.path(percentEncoded: false) ?? ""
            if let keepers = Bundle.main.resourceURL?.appendingPathComponent("keepers"),
               FileManager.default.fileExists(atPath: keepers.path) {
                $0.hostKeepers = keepers.path
            }
            do {
                let identity = try identityStore.loadOrCreate()
                self.identity = identity
                $0.deviceKey = identity.authorizedKeysLine
                $0.retiredDeviceKeys = identity.retired
            } catch {
                Self.log.error("the device key could not be loaded: \(String(describing: error), privacy: .public)")
            }
            do {
                let listing = try listingStore.loadOrCreate()
                listingIdentity = listing
                $0.listingKey = listing.authorizedKeysLine
            } catch {
                Self.log.error("the listing key could not be loaded: \(String(describing: error), privacy: .public)")
            }
        })
    }

    /// The keepers' build id (engine/scripts/build-keeper.sh writes it beside the keepers for hosts): the app's version and a
    /// hash of the keeper's sources, so a host is given a changed keeper even when the version is the same.
    static var keeperBuild: String? {
        guard let url = Bundle.main.resourceURL?.appendingPathComponent("keepers/build"),
              let id = try? String(contentsOf: url, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              !id.isEmpty else { return nil }
        return id
    }

    /// This device's name ("Kennt's MacBook Pro"; on the iPad and iPhone the model's, which is all iOS gives an app),
    /// told to keepers so another device can say who holds a shell (KEEPER.md §3).
    /// This device's own id, made once and kept on it: two devices may share a name — iPadOS tells an app only "iPad" —
    /// and a device must tell the shells it holds from those another of its name holds (2026-10-25: each of two iPads
    /// took the other's shells for its own). Kept in the Keychain beside its keys, so an app installed again is the same
    /// device (DeviceID, 2026-11-27); the defaults' key holds it too, as it did alone before.
    static let deviceID: String = DeviceID.load(service: DemoMode.isOn ? DemoMode.keychainService
                                                    : KeychainIdentityStore.service,
                                                defaults: AppDefaults.store, defaultsKey: "app.deviceID")

    /// Whether this device holds `kept`: by its id, or by its name for a keeper told none (before 2026-10-25).
    static func holdsHere(_ kept: TKKeptTerminal) -> Bool {
        kept.attached && (kept.heldByID.isEmpty ? kept.heldBy == deviceName : kept.heldByID == deviceID)
    }

    /// The device holding `kept`, as the user reads it: its name, or "another iPad" when it shares this device's.
    static func holder(of kept: TKKeptTerminal) -> String {
        kept.heldBy == deviceName ? "another \(deviceName)" : kept.heldBy
    }

    /// This device's name (DeviceName.swift): the user's, else its model's, else the system's.
    static var deviceName: String { DeviceName.shared.current }

    /// The comment on this device's key in a host's authorized_keys: "SpectaShell on <this device's name>", the app's
    /// shown name (Kennt, 2026-10-24: the Add Key question showed it, and "sdTerm" is not a name the user knows), the
    /// name's spaces as dashes, as one field. Keys put on hosts before keep their comment; adding one again finds it by
    /// the key, not the line (sshc/installkey.go).
    static var deviceKeyComment: String {
        AppName.shown + " on " + deviceName.replacingOccurrences(of: " ", with: "-")
    }

    /// The comment on the listing key's line in a host's authorized_keys: "SpectaShell listing on <this device's name>",
    /// so the user reading the file knows the restricted line beside the device key's.
    static var listingKeyComment: String {
        AppName.shown + " listing on " + deviceName.replacingOccurrences(of: " ", with: "-")
    }

    /// The listing keys of all the user's devices (authorized_keys lines, this one's among them, ConnectModel's from
    /// iCloud): the core puts them on a host whenever a key logs in there, so a shell started on one device is listed
    /// on the others (02-CONNECTIONS.md §3).
    func setListingKeys(_ keys: [String]) {
        core.send(SCAppToCore.with { $0.setListingKeys = SCSetListingKeys.with { $0.keys = keys } })
    }

    /// The keys taken off the user's hosts (06-SYNC.md §1), as blobs: every login takes them off the host it logs in
    /// to, and while this device's own are among them the core puts no key anywhere.
    func setRevokedKeys(_ blobs: [String]) {
        core.send(SCAppToCore.with { $0.setRevokedKeys = SCSetRevokedKeys.with { $0.blobs = blobs } })
    }

    /// Makes this device new keys, its device key and its listing key, after its old ones were revoked (06-SYNC.md
    /// §1): the old ones are written over in the Keychain — a Secure Enclave key is gone with its record — and the
    /// core logs in with the new ones from now on. A host learns the new device key at its next password login.
    func makeNewKeys() throws {
        let identity = try identityStore.replace()
        let listing = try listingStore.replace()
        self.identity = identity
        listingIdentity = listing
        Self.log.notice("new keys made: \(identity.fingerprint, privacy: .public), listing \(listing.fingerprint, privacy: .public)")
        core.send(SCAppToCore.with {
            $0.setDeviceKeys = SCSetDeviceKeys.with {
                $0.deviceKey = identity.authorizedKeysLine
                $0.retiredDeviceKeys = identity.retired
                $0.listingKey = listing.authorizedKeysLine
            }
        })
    }

    /// Lets go of every terminal; their programs stay in their keepers.
    func stop() {
        core.stop()
    }

    /// Opens a terminal on this Mac: a new login shell in `directory` (nil: home), or the program `argv` — a console,
    /// `spectashell-keeper serial …` (02-CONNECTIONS.md §6) — or the keeper `adopt` names — joined to watch, with
    /// `join` (07-TEAMS.md §1). `origin` is the saved host it is opened for (a console's), kept with its keeper.
    func openLocal(adopt: String? = nil, directory: String? = nil, join: Bool = false, argv: [String] = [],
                   origin: String = "") -> TerminalHandle {
        let integration = shellIntegration
        let handle = TerminalHandle(id: nextID)
        nextID += 1
        terminals[handle.id] = handle
        handle.origin = origin
        handle.console = console(origin)
        core.send(SCAppToCore.with {
            $0.openLocal = TKTerminalOpen.with { open in
                open.terminalID = handle.id
                open.triggers = triggerMessages
                if let adopt {
                    open.adopt = adopt
                    open.join = join
                    handle.keeperID = adopt
                    handle.joined = join
                } else {
                    open.persist = true
                    open.argv = argv
                    open.origin = origin
                    open.shellIntegration = integration
                    if let directory { open.workingDirectory = directory }
                    // Its folder from the start — the one given, else the home folder it starts in — which names its tab
                    // until the shell says more: a split beside a shell in sdTerm's folder was "SpectaShell" for a
                    // second or two (2026-10-27).
                    handle.directory = directory ?? NSHomeDirectory()
                }
            }
        })
        return handle
    }

    /// Opens a terminal on a host: its shell over SSH (02-CONNECTIONS.md §2) — with `destination.keeper`, in a keeper
    /// there, a new one in `directory` or the one `adopt` names, last seen in the host's boot `hostBoot`
    /// (02-CONNECTIONS.md §3) — joined to watch, with `join` (07-TEAMS.md §1). `origin` is the saved host it is opened
    /// from: a new keeper keeps it, and an adopted one's own replaces it once attached (Opened.keeper_origin).
    func openHost(_ destination: SCDestination, adopt: String = "", hostBoot: String = "",
                  directory: String? = nil, join: Bool = false, origin: String = "", argv: [String] = []) -> TerminalHandle {
        let handle = TerminalHandle(id: nextID, destination: destination)
        nextID += 1
        terminals[handle.id] = handle
        handle.keeperID = adopt
        handle.hostBoot = hostBoot
        handle.origin = origin
        handle.console = console(origin)
        handle.joined = join && !adopt.isEmpty
        let integration = shellIntegration
        core.send(SCAppToCore.with {
            $0.openHost = SCOpenHost.with { open in
                open.terminal = TKTerminalOpen.with {
                    $0.terminalID = handle.id
                    $0.triggers = triggerMessages
                    $0.adopt = adopt
                    $0.join = join && !adopt.isEmpty
                    $0.shellIntegration = integration
                    $0.origin = origin
                    $0.argv = argv
                    if let directory { $0.workingDirectory = directory }
                }
                open.destination = destination
                open.hostBoot = hostBoot
            }
        })
        return handle
    }

    /// Opens a telnet session the app connects itself (02-CONNECTIONS.md §6), on an iPad or iPhone with no host to go
    /// through: nothing keeps it, so it ends with its connection. `origin` is its saved host.
    func openTelnet(_ target: TelnetTarget, origin: String) -> TerminalHandle {
        let handle = TerminalHandle(id: nextID)
        nextID += 1
        terminals[handle.id] = handle
        handle.telnet = target
        handle.origin = origin
        handle.console = console(origin)
        core.send(SCAppToCore.with {
            $0.openTelnet = SCOpenTelnet.with { open in
                open.terminal = TKTerminalOpen.with {
                    $0.terminalID = handle.id
                    $0.triggers = triggerMessages
                    $0.origin = origin
                }
                open.host = target.host
                open.port = UInt32(target.port)
            }
        })
        return handle
    }

    // MARK: Triggers (04-APP.md §3)

    /// The triggers every terminal gets, the user's that do something (TriggersModel): in each TerminalOpen, so output
    /// replayed when a shell is adopted is highlighted too, and again in every open terminal when they change.
    func setTriggers(_ triggers: [Trigger]) {
        triggerMessages = triggers.map { trigger in
            TKTerminalTrigger.with {
                $0.id = trigger.id
                $0.pattern = trigger.pattern
                $0.highlight = trigger.highlight
                $0.notify = trigger.notify
            }
        }
        triggerNames = Dictionary(triggers.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        for id in terminals.keys {
            core.send(SCAppToCore.with {
                $0.triggers = TKTerminalTriggers.with { message in
                    message.terminalID = id
                    message.triggers = triggerMessages
                }
            })
        }
    }

    // MARK: Port forwarding (02-CONNECTIONS.md §5)

    /// Opens `remotePort` of `destination`'s host here, at `localPort` (0: the same number, or the next free one); its
    /// states come to onForward under `id`.
    func startForward(_ id: UInt64, to destination: SCDestination, remotePort: Int, localPort: Int) {
        core.send(SCAppToCore.with {
            $0.startForward = SCStartForward.with {
                $0.forwardID = id
                $0.destination = destination
                $0.remotePort = UInt32(remotePort)
                $0.localPort = UInt32(localPort)
            }
        })
    }

    func stopForward(_ id: UInt64) {
        core.send(SCAppToCore.with { $0.stopForward = SCStopForward.with { $0.forwardID = id } })
    }

    /// Whether RE2 reads `pattern` (the core's own regexp, which the terminals match with): `answer` gets why not, or
    /// "" when it does.
    func checkPattern(_ pattern: String, _ answer: @escaping (String) -> Void) {
        let id = nextRequest
        nextRequest += 1
        patternRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.checkPattern = SCCheckPattern.with {
                $0.requestID = id
                $0.pattern = pattern
            }
        })
    }

    /// Lists the shells kept on the host `destination` goes to, without taking any over; `quiet`: asking the user
    /// nothing, so a host that needs a login answers with an error (the Hosts view's Running section).
    func listKept(_ destination: SCDestination, quiet: Bool = false, _ answer: @escaping (SCKeptOnHost) -> Void) {
        let id = nextRequest
        nextRequest += 1
        keptRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.listKept = SCListKept.with {
                $0.requestID = id
                $0.destination = destination
                $0.quiet = quiet
            }
        })
    }

    /// Ends the keeper of a shell that ended — on the host `destination` goes to, logging in as opening a shell there
    /// does, or on this Mac (nil) — so it leaves Running; `done` gets why it was not, empty when it was.
    func removeKept(_ destination: SCDestination?, keeperID: String, done: @escaping (String) -> Void) {
        let id = nextRequest
        nextRequest += 1
        removeRequests[id] = done
        core.send(SCAppToCore.with {
            $0.removeKept = SCRemoveKept.with {
                $0.requestID = id
                $0.keeperID = keeperID
                if let destination { $0.destination = destination } else { $0.here = true }
            }
        })
    }

    /// Lists this Mac's own kept shells, its local ones, as `listKept` lists a host's; an error where there are none.
    func listKeptHere(_ answer: @escaping (SCKeptOnHost) -> Void) {
        let id = nextRequest
        nextRequest += 1
        keptRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.listKept = SCListKept.with {
                $0.requestID = id
                $0.here = true
            }
        })
    }

    // MARK: Files on hosts (03-FILES.md §1)

    /// Uploads `local` into the user's Downloads on `handle`'s host as `name`; `ended` is called once it ends, its
    /// remote path set when it is done.
    @discardableResult
    func upload(_ local: URL, name: String, to handle: TerminalHandle,
                ended: @escaping (FileTransfer) -> Void) -> FileTransfer {
        let transfer = FileTransfer(id: nextTransfer, name: name, isUpload: true)
        nextTransfer += 1
        begin(transfer, for: handle, ended: ended)
        core.send(SCAppToCore.with {
            $0.upload = SCUpload.with {
                $0.transferID = transfer.id
                $0.terminalID = handle.id
                $0.localPath = local.path
                $0.name = name
            }
        })
        return transfer
    }

    /// Downloads `remotePath` from `handle`'s host to `local`; `ended` is called once it ends.
    @discardableResult
    func download(_ remotePath: String, of handle: TerminalHandle, to local: URL,
                  ended: @escaping (FileTransfer) -> Void) -> FileTransfer {
        let transfer = FileTransfer(id: nextTransfer, name: (remotePath as NSString).lastPathComponent, isUpload: false)
        nextTransfer += 1
        begin(transfer, for: handle, ended: ended)
        core.send(SCAppToCore.with {
            $0.download = SCDownload.with {
                $0.transferID = transfer.id
                $0.terminalID = handle.id
                $0.remotePath = remotePath
                $0.localPath = local.path
            }
        })
        return transfer
    }

    private func begin(_ transfer: FileTransfer, for handle: TerminalHandle?, ended: @escaping (FileTransfer) -> Void) {
        transfers[transfer.id] = (transfer, handle, ended)
        handle?.transfers.append(transfer)
    }

    // MARK: The file manager (03-FILES.md §2)

    /// Uploads `local` into `folder` on `destination` as `name`, connecting when no connection is there.
    @discardableResult
    func upload(_ local: URL, name: String, to destination: SCDestination, folder: String,
                ended: @escaping (FileTransfer) -> Void) -> FileTransfer {
        let transfer = FileTransfer(id: nextTransfer, name: name, isUpload: true)
        nextTransfer += 1
        begin(transfer, for: nil, ended: ended)
        core.send(SCAppToCore.with {
            $0.upload = SCUpload.with {
                $0.transferID = transfer.id
                $0.destination = destination
                $0.directory = folder
                $0.localPath = local.path
                $0.name = name
            }
        })
        return transfer
    }

    /// Downloads `remotePath` of `destination` to `local`.
    @discardableResult
    func download(_ remotePath: String, from destination: SCDestination, to local: URL,
                  ended: @escaping (FileTransfer) -> Void) -> FileTransfer {
        let transfer = FileTransfer(id: nextTransfer, name: (remotePath as NSString).lastPathComponent, isUpload: false)
        nextTransfer += 1
        begin(transfer, for: nil, ended: ended)
        core.send(SCAppToCore.with {
            $0.download = SCDownload.with {
                $0.transferID = transfer.id
                $0.destination = destination
                $0.remotePath = remotePath
                $0.localPath = local.path
            }
        })
        return transfer
    }

    /// Lists folder `path` of `destination` ("~" its home); unchanged when it last changed at `unlessModified`.
    func listFolder(_ path: String, on destination: SCDestination, unlessModified: Int64 = 0,
                    answer: @escaping (SCFolder) -> Void) {
        let id = nextRequest
        nextRequest += 1
        listings[id] = answer
        core.send(SCAppToCore.with {
            $0.listFolder = SCListFolder.with {
                $0.requestID = id
                $0.destination = destination
                $0.path = path
                $0.unlessModified = unlessModified
            }
        })
    }

    /// Changes files of `destination` (FileOp): `exact`, each item's own new path (an undo); `conflict`, what a name
    /// taken does — asked through `nameTaken` and answered with answerNameTaken; `mode`, SET_MODE's bits; `to`, another
    /// place the folder `target` is in, the items copied there, `progress` told how far (03-FILES.md §2.1). `done` is
    /// told what each item became, or what failed. Returns its id, to stop it with cancelFileOp.
    @discardableResult
    func fileOp(_ kind: SCFileOp.Kind, paths: [String], target: String = "", exact: [String] = [],
                conflict: SCFileOp.Conflict = .keepBoth, mode: UInt32 = 0, on destination: SCDestination,
                to other: SCDestination? = nil,
                nameTaken: @escaping (SCNameTaken) -> Void = { _ in },
                progress: @escaping (SCFileOpProgress) -> Void = { _ in },
                done: @escaping (SCFileOpDone) -> Void) -> UInt64 {
        let id = nextRequest
        nextRequest += 1
        fileOps[id] = (done, nameTaken, progress)
        core.send(SCAppToCore.with {
            $0.fileOp = SCFileOp.with {
                $0.requestID = id
                $0.destination = destination
                $0.kind = kind
                $0.paths = paths
                $0.target = target
                $0.exact = exact
                $0.conflict = conflict
                $0.mode = mode
                if let other { $0.to = other }
            }
        })
        return id
    }

    /// Stops a change (FileOpDone follows), a count or a search, by its id.
    func cancelFileOp(_ id: UInt64) {
        core.send(SCAppToCore.with { $0.cancelFileOp = SCCancelFileOp.with { $0.requestID = id } })
    }

    /// Answers change `id`'s question about a name taken.
    func answerNameTaken(_ id: UInt64, _ choice: SCAnswerNameTaken.Choice, forAll: Bool) {
        core.send(SCAppToCore.with {
            $0.answerNameTaken = SCAnswerNameTaken.with {
                $0.requestID = id
                $0.choice = choice
                $0.forAll = forAll
            }
        })
    }

    /// Get Info of `path`: `answer` is told the item, then again as a folder's count grows, the last saying done.
    /// Returns its id, to stop the count with cancelFileOp.
    @discardableResult
    func getInfo(_ path: String, on destination: SCDestination, answer: @escaping (SCInfo) -> Void) -> UInt64 {
        let id = nextRequest
        nextRequest += 1
        infoRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.getInfo = SCGetInfo.with {
                $0.requestID = id
                $0.destination = destination
                $0.path = path
            }
        })
        return id
    }

    /// Searches `path` and the folders below it for names holding `query`; `found` is told what is found as it is, the
    /// last saying done. Returns its id, to stop it with cancelFileOp.
    @discardableResult
    func searchFiles(_ query: String, in path: String, hidden: Bool, on destination: SCDestination,
                     found: @escaping (SCFound) -> Void) -> UInt64 {
        let id = nextRequest
        nextRequest += 1
        searches[id] = found
        core.send(SCAppToCore.with {
            $0.searchFiles = SCSearchFiles.with {
                $0.requestID = id
                $0.destination = destination
                $0.path = path
                $0.query = query
                $0.hidden = hidden
            }
        })
        return id
    }

    /// The places, disks and Trash of `destination`, for the file manager's sidebar. Puts a team's members' keys on a
    /// host (`add`, tagged authorized_keys lines; `addListing`, their listing keys, which the host restricts to
    /// listing), takes the team's tagged lines off (every one of `removeMembers`, and those holding `removeTagged`,
    /// blobs), and says which of `check` are there after and which of the team's lines (07-TEAMS.md §1); connects when
    /// no connection is there. Nothing untagged, and never this device's own key, is taken off.
    func hostKeys(on destination: SCDestination, team: UUID, add: [String] = [], addListing: [String] = [],
                  removeMembers: [String] = [], removeTagged: [String] = [], check: [String],
                  answer: @escaping (SCHostKeysDone) -> Void) {
        let id = nextRequest
        nextRequest += 1
        hostKeyRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.hostKeys = SCHostKeys.with {
                $0.requestID = id
                $0.destination = destination
                $0.team = team.uuidString
                $0.add = add
                $0.addListing = addListing
                $0.removeMembers = removeMembers
                $0.removeTagged = removeTagged
                $0.check = check
            }
        })
    }

    /// Takes a lost device's keys (base64 blobs) off the host `destination` goes to, connecting as a terminal does and
    /// asking what that asks (06-SYNC.md §1); this device's own keys never come off.
    func removeKeys(_ blobs: [String], on destination: SCDestination, answer: @escaping (SCKeysRemoved) -> Void) {
        let id = nextRequest
        nextRequest += 1
        removeKeyRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.removeKeys = SCRemoveKeys.with {
                $0.requestID = id
                $0.destination = destination
                $0.blobs = blobs
            }
        })
    }

    /// Puts the user's other devices' login keys on the host `destination` goes to (`add`, their authorized_keys lines) and
    /// takes them off (`remove`, blobs), as the user lets each in there, and says which of `check` are there after
    /// (06-SYNC.md §1); connects as a terminal does, asking what that asks. This device's own keys never come off.
    func ownDevicesOnHost(_ destination: SCDestination, add: [String] = [], remove: [String] = [], check: [String],
                          answer: @escaping (SCOwnDevicesOnHostDone) -> Void) {
        let id = nextRequest
        nextRequest += 1
        ownDevicesRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.ownDevicesOnHost = SCOwnDevicesOnHost.with {
                $0.requestID = id
                $0.destination = destination
                $0.add = add
                $0.remove = remove
                $0.check = check
            }
        })
    }

    /// The hosts of teams someone else shares, whose keys the core changes nothing of by itself (07-TEAMS.md §1);
    /// `complete`: the list is whole, else the core leaves every host's keys alone.
    func setTeamHosts(_ hosts: [SCDestination], complete: Bool) {
        core.send(SCAppToCore.with {
            $0.setTeamHosts = SCSetTeamHosts.with {
                $0.hosts = hosts
                $0.complete = complete
            }
        })
    }

    func listPlaces(on destination: SCDestination, answer: @escaping (SCPlaces) -> Void) {
        let id = nextRequest
        nextRequest += 1
        placeRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.listPlaces = SCListPlaces.with {
                $0.requestID = id
                $0.destination = destination
            }
        })
    }

    /// Part of file `path` of `destination` for the text viewer: at most `limit` bytes (0: the core's cap, 8 MiB) from
    /// `offset`, which counts back from the end when negative.
    func readFile(_ path: String, offset: Int64, limit: Int64 = 0, on destination: SCDestination,
                  answer: @escaping (SCFileText) -> Void) {
        let id = nextRequest
        nextRequest += 1
        fileTexts[id] = answer
        core.send(SCAppToCore.with {
            $0.readFile = SCReadFile.with {
                $0.requestID = id
                $0.destination = destination
                $0.path = path
                $0.offset = offset
                $0.limit = limit
            }
        })
    }

    /// Saves `data` as `path`'s contents, unless the file changed since it was read (its size, time and SHA-256 those
    /// given) or `force`.
    func writeFile(_ path: String, data: Data, size: Int64, modified: Int64, digest: Data, force: Bool,
                   on destination: SCDestination, answer: @escaping (SCFileWritten) -> Void) {
        let id = nextRequest
        nextRequest += 1
        fileWrites[id] = answer
        core.send(SCAppToCore.with {
            $0.writeFile = SCWriteFile.with {
                $0.requestID = id
                $0.destination = destination
                $0.path = path
                $0.data = data
                $0.expectedSize = size
                $0.expectedModified = modified
                $0.expectedDigest = digest
                $0.force = force
            }
        })
    }

    /// A small picture of `path`, at most `pixels` on its longer side, or the file itself to scale here.
    func makeThumbnail(_ path: String, pixels: Int, on destination: SCDestination,
                       answer: @escaping (SCThumbnail) -> Void) {
        let id = nextRequest
        nextRequest += 1
        thumbnailRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.makeThumbnail = SCMakeThumbnail.with {
                $0.requestID = id
                $0.destination = destination
                $0.path = path
                $0.pixels = UInt32(pixels)
            }
        })
    }

    /// Stops a transfer; it ends as cancelled.
    func cancel(_ transfer: FileTransfer) {
        core.send(SCAppToCore.with { $0.cancelTransfer = SCCancelTransfer.with { $0.transferID = transfer.id } })
    }

    /// Takes an ended transfer off its pane (one that failed stays until the user dismisses it).
    func dismiss(_ transfer: FileTransfer, from handle: TerminalHandle?) {
        handle?.transfers.removeAll { $0 === transfer }
    }

    /// Which of `paths`, printed in `handle` in `directory`, name files on its host: each one's absolute path, or "".
    /// Asked over the terminal's connection only; without it, nothing is found.
    func findRemotePaths(_ handle: TerminalHandle, directory: String, paths: [String],
                         answer: @escaping ([String]) -> Void) {
        let id = nextRequest
        nextRequest += 1
        pathRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.findRemotePaths = SCFindRemotePaths.with {
                $0.requestID = id
                $0.terminalID = handle.id
                $0.directory = directory
                $0.paths = paths
            }
        })
    }

    private func update(_ message: SCTransfer) {
        guard let entry = transfers[message.transferID] else { return }
        let transfer = entry.transfer
        transfer.done = message.doneBytes
        transfer.total = message.totalBytes
        switch message.state {
        case .running, .unspecified, .UNRECOGNIZED:
            return
        case .done:
            transfer.state = .done(remotePath: message.remotePath)
        case .failed:
            transfer.state = .failed(message.error)
        case .cancelled:
            transfer.state = .cancelled
        }
        transfers[message.transferID] = nil
        if case .failed = transfer.state {} else { dismiss(transfer, from: entry.handle) }
        entry.ended(transfer)
    }

    /// Takes the keyboard of a pane that watches (07-TEAMS.md §1): its shell gets this pane's typing and size from now
    /// on, and the one that held it watches. The terminal's Present follows.
    func take(_ handle: TerminalHandle) {
        guard handle.watching else { return }
        core.send(SCAppToCore.with { $0.take = TKTerminalTake.with { $0.terminalID = handle.id } })
    }

    /// Tells the keeper of `handle`'s shell the desk it is in (05-WINDOWS.md §1, DeskSharing): now, and at each attach
    /// of the terminal after, the keeper writing it only when it differs from what it keeps.
    /// Whether this device is in front, looking at its shells (Docs/design/08-PUSH.md §4.2): the core tells every
    /// keeper attached a lease while it is, and that it went away when it goes, so a keeper pushes only to a device that
    /// is away.
    func setFront(_ front: Bool) {
        core.send(SCAppToCore.with { $0.setFront = SCSetFront.with { $0.front = front } })
    }

    /// Runs the keeper program's push command (`add`, `remove`, `list`) on a host — or with nil, this Mac — with
    /// `input` on its standard input (08-PUSH.md §3.2); its login asks what it needs, as a pane's does.
    func pushCommand(on destination: SCDestination?, _ command: String, args: [String] = [],
                     input: Data = Data()) async -> SCPushCommandDone {
        await withCheckedContinuation { continuation in
            let id = nextRequest
            nextRequest += 1
            pushRequests[id] = { continuation.resume(returning: $0) }
            core.send(SCAppToCore.with {
                $0.pushCommand = SCPushCommand.with {
                    $0.requestID = id
                    if let destination { $0.destination = destination } else { $0.here = true }
                    $0.command = command
                    $0.args = args
                    $0.input = input
                }
            })
        }
    }

    func setArrangement(_ handle: TerminalHandle, _ arrangement: String) {
        core.send(SCAppToCore.with {
            $0.setArrangement = SCSetArrangement.with {
                $0.terminalID = handle.id
                $0.arrangement = arrangement
            }
        })
    }

    /// Asks the core to check every connection now (02-CONNECTIONS.md §4).
    func checkConnections() {
        core.send(SCAppToCore.with { $0.checkConnections = SCCheckConnections() })
    }

    /// Attaches again to the keeper of a terminal whose link was lost — or, for a shell on a host, connects again —
    /// as a new terminal: joined to watch with `join`, else as the pane was (watching or holding).
    func reattach(_ handle: TerminalHandle, join: Bool? = nil) -> TerminalHandle? {
        let join = join ?? handle.watching
        if let telnet = handle.telnet {
            close(handle)
            forget(handle)
            return openTelnet(telnet, origin: handle.origin)
        }
        if let destination = handle.destination {
            // A console that ended is run again below, not its ended keeper attached.
            let endedConsole = handle.console != nil && handle.hasEnded
            if destination.keeper && !handle.keeperID.isEmpty && handle.gone == nil && !endedConsole {
                // Detached, not closed: the keeper keeps the shell for the new terminal.
                core.send(SCAppToCore.with { $0.detach = SCDetach.with { $0.terminalID = handle.id } })
                forget(handle)
                return openHost(destination, adopt: handle.keeperID, hostBoot: handle.hostBoot, join: join,
                                origin: handle.origin)
            }
            close(handle)
            forget(handle)
            // A console whose keeper ended (an adapter unplugged) runs again, not a shell in its place.
            return openHost(destination, origin: handle.origin, argv: console(handle.origin)?.argv ?? [])
        }
        // A console on this Mac that ended runs again; one still kept is attached again below.
        if let console = console(handle.origin), handle.hasEnded || handle.keeperID.isEmpty {
            close(handle)
            forget(handle)
            return openLocal(argv: console.argv, origin: handle.origin)
        }
        guard !handle.keeperID.isEmpty else { return nil }
        forget(handle)
        return openLocal(adopt: handle.keeperID, join: join)
    }

    /// Answers a connection's question.
    func answer(_ id: UInt64, _ fill: (inout SCAnswer) -> Void) {
        var answer = SCAnswer.with { $0.id = id }
        fill(&answer)
        core.send(SCAppToCore.with { $0.answer = answer })
    }

    /// Reads the user's SSH folder and agent (the Mac's; empty elsewhere), for the Keys and Known Hosts screens.
    func readSSHFolder(_ answer: @escaping (SCSSHFolder) -> Void) {
        let id = nextRequest
        nextRequest += 1
        folderRequests[id] = answer
        core.send(SCAppToCore.with { $0.readSshFolder = SCReadSSHFolder.with { $0.requestID = id } })
    }

    /// Lists a host's serial ports (02-CONNECTIONS.md §6), for the host editor: by its keeper program, over a
    /// connection that may ask what a login needs.
    func listSerialPorts(on destination: SCDestination, _ answer: @escaping (SCSerialPorts) -> Void) {
        let id = nextRequest
        nextRequest += 1
        serialPortRequests[id] = answer
        core.send(SCAppToCore.with {
            $0.listSerialPorts = SCListSerialPorts.with {
                $0.requestID = id
                $0.destination = destination
            }
        })
    }

    /// Reads the host book of ~/.ssh/config again; it comes to onHosts.
    func listHosts() {
        core.send(SCAppToCore.with { $0.listHosts = SCListHosts() })
    }

    /// Reads the hosts of the ssh config file at `path`, to import them (06-SYNC.md §2); a file the user picked, read
    /// while the app holds access to it.
    func readConfig(_ path: String, answer: @escaping (SCHosts) -> Void) {
        let id = nextRequest
        nextRequest += 1
        configReads[id] = answer
        core.send(SCAppToCore.with {
            $0.listHosts = SCListHosts.with {
                $0.path = path
                $0.requestID = id
            }
        })
    }

    /// Forgets the keys trusted for a host (as known_hosts names it), or only `key` ("ssh-ed25519 AAAA…"); the keys
    /// left come to onTrustedHostKeys, answering `request`.
    func forgetHostKey(_ host: String, key: String = "", request: UInt64 = 0) {
        onHostKeyForgotten?(host)
        core.send(SCAppToCore.with {
            $0.forgetHostKey = SCForgetHostKey.with {
                $0.host = host
                $0.key = key
                $0.requestID = request
            }
        })
    }

    /// Trusts host keys another device trusted, without asking (06-SYNC.md §1); the keys then come to
    /// onTrustedHostKeys, answering `request`.
    func trustHostKeys(_ keys: [SCTrustedHostKey], request: UInt64) {
        core.send(SCAppToCore.with {
            $0.trustHostKeys = SCTrustHostKeys.with {
                $0.keys = keys
                $0.requestID = request
            }
        })
    }

    /// Signs with the device key for a connection: the owner is asked, then the key signs with that answer.
    private func sign(_ question: SCQuestion) {
        if question.sign.listing {
            // The listing key asks no one: a host takes it only to list its keepers.
            do {
                let signature = try listingStore.loadOrCreate().sign(question.sign.data)
                answer(question.id) { $0.signature = signature }
            } catch {
                Self.log.error("the listing key did not sign for \(question.host, privacy: .public): \(String(describing: error), privacy: .public)")
                answer(question.id) { $0.cancel = true }
            }
            return
        }
        let store = identityStore
        let forwarded = question.sign.forwarded
        Self.log.notice("the device key is asked to sign \(forwarded ? "by" : "for", privacy: .public) \(question.host, privacy: .public)")
        Task { @MainActor in
            do {
                // A host the agent is forwarded to asks on a check of its own, saying what for (02-CONNECTIONS.md §2).
                let context = forwarded
                    ? try await DeviceOwner.askAlone(reason: Self.forwardedReason(question))
                    : try await DeviceOwner.ask(reason: "connect to \(question.host)")
                let signature = try store.loadOrCreate(authenticationContext: context).sign(question.sign.data)
                answer(question.id) { $0.signature = signature }
            } catch is DeviceOwner.NotInFront {
                // Not a refusal: SDCore connects again once the app is in front (02-CONNECTIONS.md §4).
                Self.log.notice("not signed for \(question.host, privacy: .public): the app is not in front")
                answer(question.id) { $0.notInFront = true }
            } catch {
                Self.log.error("not signed for \(question.host, privacy: .public): \(String(describing: error), privacy: .public)")
                answer(question.id) { $0.cancel = true }
            }
        }
    }

    /// What the owner is told a forwarded agent's request is for: "let gpu-box log in as kennt on another host with this
    /// device's key". The system puts it after "SpectaShell is trying to" (Touch ID, a Mac's password) or under the app's
    /// name (Face ID's password).
    nonisolated static func forwardedReason(_ question: SCQuestion) -> String {
        let purpose = question.sign.purpose.isEmpty ? "sign data" : question.sign.purpose
        return "let \(question.host) \(purpose) with this device's key"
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
        write(text, paste: true, to: id)
    }

    /// Sends a snippet to `handle`'s program as one paste (bracketed when the program asked), then Return when `run`
    /// and the snippet says so (sdterm.md §2.12).
    func send(_ snippet: Snippet, to handle: TerminalHandle, run: Bool) {
        write(snippet.text, paste: true, to: handle.id)
        if run && snippet.pressReturn { write("\r", paste: false, to: handle.id) }
    }

    /// Tells a serial console what its buttons ask (02-CONNECTIONS.md §6): sent in band, as spectashell-keeper's bridge
    /// reads it — ESC ] 7503 ; word BEL, whole in one write (engine/host/console/bridge.go).
    func control(_ handle: TerminalHandle, _ word: ConsoleControl) {
        write("\u{1b}]7503;\(word.rawValue)\u{07}", paste: false, to: handle.id)
    }

    private func write(_ text: String, paste: Bool, to id: UInt64) {
        core.send(SCAppToCore.with {
            $0.write = TKTerminalWrite.with { write in
                write.terminalID = id
                write.data = Data(text.utf8)
                write.paste = paste
            }
        })
    }

    /// The answer to a page command (onPageCommand).
    func replyToPage(_ reply: SCPageReply) {
        core.send(SCAppToCore.with { $0.pageReply = reply })
    }

    func send(_ input: TKTerminalInput) {
        core.send(SCAppToCore.with { $0.input = input })
    }

    func resize(_ resize: TKTerminalResize) {
        core.send(SCAppToCore.with { $0.resize = resize })
    }

    /// Closes a terminal as Close does (05-WINDOWS.md §1): a shell this device started hangs up; one another device
    /// started is left to its keeper, for that device to take back — Kennt, 2026-10-30: closing on the iPad the desk of
    /// the Mac's shells it had opened ended the Mac's shells.
    func dismiss(_ handle: TerminalHandle) {
        if handle.startedHere {
            close(handle)
        } else {
            leave(handle)
        }
    }

    /// Hangs a terminal up: its program ends with its keeper (End Shell, or Close of a shell started here).
    func close(_ handle: TerminalHandle) {
        guard terminals[handle.id] != nil else { return }
        core.send(SCAppToCore.with { $0.close = TKTerminalClose.with { $0.terminalID = handle.id } })
    }

    /// Lets a terminal go without ending its shell, as quitting the app does: a keeper's shell is detached and kept for
    /// a later launch or another device; one with no keeper ends, as nothing can keep it.
    func leave(_ handle: TerminalHandle) {
        guard terminals[handle.id] != nil else { return }
        if handle.keeperID.isEmpty {
            close(handle)
        } else {
            core.send(SCAppToCore.with { $0.detach = SCDetach.with { $0.terminalID = handle.id } })
        }
        forget(handle)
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
            thisMachine = ready.machine
            onReady?(ready.kept, ready.localUnavailable)
        case .opened(let opened):
            guard let handle = terminals[opened.terminalID] else { return }
            handle.keeperID = opened.keeperID
            handle.keeperStartedByID = opened.keeperStartedByID
            handle.keeperPushes = opened.keeperPushes
            // The keeper's own origin names the pane, as on every device; one started before keeps the pane's.
            if !opened.keeperOrigin.isEmpty { handle.origin = opened.keeperOrigin }
            handle.console = console(handle.origin)
            if !opened.hostBoot.isEmpty { handle.hostBoot = opened.hostBoot }
            if !opened.hostHome.isEmpty { handle.hostHome = opened.hostHome }
            if !opened.loginUser.isEmpty { handle.loginUser = opened.loginUser }
            if !opened.hostSystem.isEmpty {
                handle.hostSystem = opened.hostSystem
                if !opened.hostMachine.isEmpty { handle.hostMachine = opened.hostMachine }
                if !opened.hostOs.isEmpty {
                    handle.hostPlatform = opened.hostPlatform
                    handle.hostOS = opened.hostOs
                }
            }
            onOpened?(handle)
            switch handle.state {
            case .reconnecting, .lost:
                handle.state = .running // back on a new link
                handle.reconnectingSince = nil
                handle.stillTrying = false
            default: break
            }
        case .frame(let frame):
            guard let handle = terminals[frame.terminalID] else { return }
            do {
                try handle.model.apply(frame)
                handle.noteSize()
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
            guard let handle = terminals[lost.terminalID] else { return }
            handle.state = lost.reconnecting ? .reconnecting : .lost(takenOver: lost.takenOver, reason: lost.reason)
            handle.stillTrying = false
            handle.reconnectingSince = lost.reconnecting ? .now : nil
            if lost.reconnecting {
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.stillTryingAfter) { [weak handle] in
                    MainActor.assumeIsolated { handle?.noteStillTrying() }
                }
            }
            // One that comes back by itself, or that another device took, needs no one; one that ended for good does.
            if handle.isRemote && !lost.reconnecting && !lost.takenOver {
                attention?.connectionEnded(handle, reason: lost.reason.isEmpty ? "the host closed it" : lost.reason,
                                           opening: false)
            }
        case .keptOnHost(let kept):
            keptRequests.removeValue(forKey: kept.requestID)?(kept)
        case .keptRemoved(let removed):
            removeRequests.removeValue(forKey: removed.requestID)?(removed.error)
        case .keeperGone(let gone):
            terminals[gone.terminalID]?.gone = gone.hostRestarted ? .hostRestarted : .ended(gone.hasEnd ? gone.end : nil)
        case .connectProgress(let progress):
            terminals[progress.terminalID]?.noteProgress(progress)
        case .clipboard(let clipboard):
            #if os(macOS)
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(clipboard.text, forType: .string)
            #else
            UIPasteboard.general.string = clipboard.text
            #endif
        case .question(let question):
            if case .sign = question.kind {
                sign(question)
            } else {
                onQuestion?(question, terminals[question.terminalID])
            }
        case .questionWithdrawn(let withdrawn):
            onQuestionWithdrawn?(withdrawn.id)
        case .hosts(let hosts):
            if hosts.requestID == 0 {
                onHosts?(hosts)
            } else {
                configReads.removeValue(forKey: hosts.requestID)?(hosts)
            }
        case .hostKeyChanged(let changed):
            terminals[changed.terminalID]?.hostKeyChanged = changed
            onHostKeyChanged?(changed, terminals[changed.terminalID])
        case .deviceKeyInstalled(let installed):
            onDeviceKeyInstalled?(installed, terminals[installed.terminalID])
        case .sshFolder(let folder):
            folderRequests.removeValue(forKey: folder.requestID)?(folder)
        case .serialPorts(let ports):
            serialPortRequests.removeValue(forKey: ports.requestID)?(ports)
        case .pushCommandDone(let done):
            pushRequests.removeValue(forKey: done.requestID)?(done)
        case .forward(let forward):
            onForward?(forward)
        case .pageCommand(let command):
            if let onPageCommand {
                onPageCommand(command)
            } else {
                replyToPage(SCPageReply.with {
                    $0.id = command.id
                    $0.error = "SpectaShell does not take page commands now."
                })
            }
        case .patternChecked(let checked):
            patternRequests.removeValue(forKey: checked.requestID)?(checked.error)
        case .trustedHostKeys(let trusted):
            onTrustedHostKeys?(trusted.keys, trusted.requestID)
        case .transfer(let transfer):
            update(transfer)
        case .folder(let folder):
            listings.removeValue(forKey: folder.requestID)?(folder)
        case .fileOpDone(let done):
            fileOps.removeValue(forKey: done.requestID)?.done(done)
        case .nameTaken(let taken):
            fileOps[taken.requestID]?.nameTaken(taken)
        case .fileOpProgress(let progress):
            fileOps[progress.requestID]?.progress(progress)
        case .info(let info):
            let answer = info.done ? infoRequests.removeValue(forKey: info.requestID) : infoRequests[info.requestID]
            answer?(info)
        case .found(let found):
            let answer = found.done ? searches.removeValue(forKey: found.requestID) : searches[found.requestID]
            answer?(found)
        case .places(let places):
            placeRequests.removeValue(forKey: places.requestID)?(places)
        case .hostKeysDone(let done):
            hostKeyRequests.removeValue(forKey: done.requestID)?(done)
        case .keysRemoved(let done):
            removeKeyRequests.removeValue(forKey: done.requestID)?(done)
        case .ownDevicesOnHostDone(let done):
            ownDevicesRequests.removeValue(forKey: done.requestID)?(done)
        case .deviceKeyRefused(let refused):
            terminals[refused.terminalID]?.deviceKeyRefused = refused.host
        case .revokedTakenOff(let off):
            Self.log.notice("\(off.removed) line(s) of revoked keys taken off \(off.host, privacy: .public)")
        case .thumbnail(let thumbnail):
            thumbnailRequests.removeValue(forKey: thumbnail.requestID)?(thumbnail)
        case .fileWritten(let written):
            fileWrites.removeValue(forKey: written.requestID)?(written)
        case .fileText(let text):
            fileTexts.removeValue(forKey: text.requestID)?(text)
        case .remotePaths(let found):
            pathRequests.removeValue(forKey: found.requestID)?(found.paths)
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
            if handle.isRemote { attention?.connectionEnded(handle, reason: reason, opening: true) }
        case .notification(let note):
            attention?.notification(note, in: handle)
        case .bell:
            attention?.bell(in: handle)
        case .status(let status):
            attention?.status(status, in: handle)
        case .commandFinished(let command):
            attention?.commandFinished(command, in: handle)
            onCommandFinished?(command, handle)
            handle.typedInKorean = HangulKeys.suggestion(for: command.command, exitCode: command.exitCode)
                .map { (command.command, $0) }
        case .info(let info):
            handle.info = info
        case .present(let present):
            handle.present = present
        case .triggered(let triggered):
            // Only a trigger that notifies is heard of; it is told as a program's notification is (sdterm.md §2.14).
            attention?.triggered(triggerNames[triggered.id] ?? "A trigger", line: triggered.line, in: handle)
        case nil:
            break
        }
    }
}

/// Where the app keeps its files, and the keeper it carries.
enum AppFolders {
    /// The app is the host of its unit tests: Xcode's test runner loaded them into it.
    static let isTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    /// ~/Library/Application Support/sdTerm, created when missing. The test host keeps its files in a folder of its run
    /// instead, never the user's: a test that opened and closed a window saved the user's layout as one with no window,
    /// and the next launch lost every tab on a host (2026-10-27).
    static var support: URL {
        let base = isTestHost
            ? FileManager.default.temporaryDirectory.appendingPathComponent(
                "test-host-\(ProcessInfo.processInfo.processIdentifier)", isDirectory: true)
            : DemoMode.subfolder("support") ?? FileManager.default.urls(for: .applicationSupportDirectory,
                                                                         in: .userDomainMask)[0]
        let folder = base.appendingPathComponent("sdTerm", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return folder
    }

    /// The keeper for local shells (Contents/Helpers/spectashell-keeper), on the Mac.
    static var keeper: URL? {
        #if os(macOS)
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/spectashell-keeper")
        return FileManager.default.isExecutableFile(atPath: url.path) ? url : nil
        #else
        return nil
        #endif
    }
}
