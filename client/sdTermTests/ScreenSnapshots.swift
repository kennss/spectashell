//
//  @file        ScreenSnapshots.swift
//  @description Pictures of sdTerm's screens drawn with sample data, in dark and light, for checking them against the
//               design handoff (Docs/design_handoff_sdterm_app) without running the app on the user's own shells.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-12-13
//
//  Runs only when SDTERM_SNAPSHOT_DIR names a folder; each screen is drawn in an off-screen window, as AppKit draws it,
//  and written there as a PNG. The app is these tests' host, which opens nothing of the user's (AppDelegate.isTestHost).
//

import AppKit
import CryptoKit
import Foundation
import Hosts
@testable import Identity
import SDCoreBridge
import Snippets
import Sync
import Triggers
import TerminalKit
import SwiftUI
import Testing
@testable import sdTerm

@MainActor
struct ScreenSnapshots {
    nonisolated static let folder = ProcessInfo.processInfo.environment["SDTERM_SNAPSHOT_DIR"]

    /// Draws `view` at `size` in `appearance` and writes it as `name`.png.
    private func snapshot(_ name: String, size: NSSize, dark: Bool, @ViewBuilder _ view: () -> some View) throws {
        guard let folder = Self.folder else { return }
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless],
                              backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view())
        host.frame = NSRect(origin: .zero, size: size)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        host.layoutSubtreeIfNeeded()
        guard let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name)-\(dark ? "dark" : "light").png"))
    }

    /// A shell kept on a host with no pane here, running for `hours`.
    /// The looks a view reads from its environment (HostsView, PagePane, … since 09-LOOKS.md, 2026-10-31), kept apart
    /// from the user's: a suite and a folder of their own. Without them the drawing stops.
    private static func looks() -> TerminalSettingsStore {
        let id = UUID().uuidString
        return TerminalSettingsStore(defaults: UserDefaults(suiteName: "snapshot-\(id)")!,
                                     folder: FileManager.default.temporaryDirectory.appendingPathComponent("snapshot-\(id)"))
    }

    private static func elsewhere(_ name: String, host: String, folder: String, hours: Double) -> RunningShell {
        RunningShell(id: name + folder, name: name, host: host, folder: folder,
                     state: .atPrompt(since: Date.now.addingTimeInterval(-hours * 3600)), preview: [], handle: nil,
                     destination: nil, kept: nil, hostBoot: "", look: .kind(.macOS, .gray))
    }

    /// The design's sample snippets (ROUND3.md §3.1), the first two for gpu-box only.
    private static func sampleSnippets(_ connect: ConnectModel) -> SnippetsModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snippets-\(UUID().uuidString).json")
        let model = SnippetsModel(store: SnippetBookStore(url: url))
        let gpu = connect.book.hosts[0].id
        model.save(Snippet(name: "Watch GPU memory", text: "watch -n1 nvidia-smi \\\n  --query-gpu=name,memory.used \\\n  --format=csv",
                           hosts: [.saved(gpu)], group: "GPU"))
        model.save(Snippet(name: "Stop ComfyUI, free VRAM", text: "pkill -f \"main.py --listen\"", hosts: [.saved(gpu)],
                           group: "GPU"))
        model.save(Snippet(name: "Undo last commit", text: "git reset --soft HEAD~1", pressReturn: false, group: "Git"))
        model.save(Snippet(name: "Clean Docker", text: "docker system prune -f", group: "Docker"))
        model.save(Snippet(name: "", text: "tail -f /var/log/syslog"))
        return model
    }

    @Test(.enabled(if: folder != nil)) func snippetsAndPanel() throws {
        for dark in [true, false] {
            let connect = PreviewHosts.model()
            let snippets = Self.sampleSnippets(connect)
            try snapshot("snippets", size: NSSize(width: 1000, height: 640), dark: dark) {
                SnippetsView(snippets: snippets, connect: connect, syncing: true, search: .constant(""))
            }
            let empty = SnippetsModel(store: SnippetBookStore(url: FileManager.default.temporaryDirectory
                .appendingPathComponent("snippets-\(UUID().uuidString).json")))
            try snapshot("snippets-empty", size: NSSize(width: 800, height: 500), dark: dark) {
                SnippetsView(snippets: empty, connect: connect, syncing: true, search: .constant(""))
            }
            try snapshot("snippet-editor", size: NSSize(width: 560, height: 700), dark: dark) {
                SnippetEditorSheet(snippets: snippets, connect: connect, snippet: snippets.book.snippets[0], isNew: false,
                                   done: {})
            }
            let session = TerminalSession()
            let handle = TerminalHandle(id: 7, destination: connect.destination(connect.book.hosts[0]))
            handle.keeperID = "abc"
            handle.hostHome = "/home/stan"
            handle.state = .running
            handle.info = TKTerminalInfo.with {
                $0.program = "python main.py --listen"
                $0.directory = "/home/stan/comfy-pipeline"
                $0.branch = "main"
                $0.resume = "claude --resume 1b2c"
                $0.ports = [TKTerminalPort.with { $0.port = 8188; $0.process = "python3" },
                            TKTerminalPort.with { $0.port = 6006; $0.process = "tensorboard"; $0.everywhere = true }]
            }
            let history = CommandHistory(url: FileManager.default.temporaryDirectory
                .appendingPathComponent("history-\(UUID().uuidString).json"))
            for (command, code, ms) in [("git pull", 0, 1400), ("pytest tests/", 3, 3200), ("ls -la", 0, 40)] {
                history.add(TKTerminalCommandFinished.with { $0.command = command; $0.exitCode = Int32(code)
                    $0.durationMs = UInt64(ms) }, in: handle, host: "gpu-box", hostID: nil)
            }
            for segment in SidePanelSegment.allCases {
                try snapshot("panel-\(segment.rawValue)", size: NSSize(width: 310, height: 520), dark: dark) {
                    TerminalSidePanel(handle: handle, session: session, snippets: snippets, connect: connect,
                                      history: history, segment: .constant(segment))
                }
            }
        }
    }

    @Test(.enabled(if: folder != nil)) func keysAndKnownHosts() throws {
        for dark in [true, false] {
            let connect = PreviewHosts.model()
            let session = TerminalSession()
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keys-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let records = KeyRecords(url: folder.appendingPathComponent("key-records.json"))
            let old = Curve25519.Signing.PrivateKey()
            var oldBlob = Data()
            for field in [Data("ssh-ed25519".utf8), old.publicKey.rawRepresentation] {
                oldBlob.append(contentsOf: withUnsafeBytes(of: UInt32(field.count).bigEndian, Array.init))
                oldBlob.append(field)
            }
            let identity = DeviceIdentity(kind: .ed25519, key: .ed25519(Curve25519.Signing.PrivateKey()),
                                          comment: "sdTerm on Kennt's iPad", retired: [oldBlob.base64EncodedString()],
                                          made: Date(timeIntervalSince1970: 1_792_700_000),
                                          replaced: [oldBlob.base64EncodedString(): Date(timeIntervalSince1970: 1_791_000_000)])
            let gpu = connect.book.hosts[0]
            records.installed(oldBlob.base64EncodedString(), retired: [], on: "stan@gpu-box", hostID: gpu.id)
            records.installed(oldBlob.base64EncodedString(), retired: [], on: "stan@nas", hostID: nil)
            records.installed(identity.keyBlob, retired: identity.retired, on: "stan@gpu-box", hostID: gpu.id)
            try snapshot("keys", size: NSSize(width: 860, height: 640), dark: dark) {
                KeysView(identity: identity, session: session, records: records, connect: connect)
            }
            connect.trustedKeys = [TrustedKey(host: "gpu-box", key: "ssh-ed25519 " + oldBlob.base64EncodedString()),
                                   TrustedKey(host: "[nas]:2222", key: "ssh-ed25519 " + oldBlob.base64EncodedString())]
            records.refusedKey(SCHostKeyChanged.with {
                $0.host = "[nas]:2222"
                $0.algorithm = "ssh-ed25519"
                $0.fingerprint = "SHA256:presented"
                $0.trustedFingerprint = "SHA256:trusted"
            }, destination: "stan@nas:2222")
            try snapshot("known-hosts", size: NSSize(width: 900, height: 520), dark: dark) {
                KnownHostsView(session: session, connect: connect, sync: nil, records: records, search: .constant(""))
            }
        }
    }

    @Test(.enabled(if: folder != nil)) func settingsAndHistory() throws {
        for dark in [true, false] {
            let session = TerminalSession()
            let temp = FileManager.default.temporaryDirectory.appendingPathComponent("settings-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
            let triggers = TriggersModel(store: TriggerBookStore(url: temp.appendingPathComponent("triggers.json")),
                                         session: session)
            let store = TerminalSettingsStore(defaults: UserDefaults(suiteName: "snapshots-\(UUID().uuidString)")!)
            for pane in [SettingsPane.text, .colours, .shell, .triggers, .agents, .about] {
                try snapshot("settings-\(pane.rawValue)", size: NSSize(width: 700, height: 640), dark: dark) {
                    SettingsView(store: store, sync: nil, triggers: triggers, panes: [pane])
                }
            }
            // The themes to choose from (Docs/design/09-LOOKS.md §4.5).
            try snapshot("settings-themes", size: NSSize(width: 460, height: 720), dark: dark) {
                NavigationStack { ThemeList(store: store, side: .theme) {} }
            }
            let history = CommandHistory(url: temp.appendingPathComponent("history.json"))
            let handle = TerminalHandle(id: 3)
            handle.keeperID = "k1"
            handle.directory = NSHomeDirectory() + "/comfy-pipeline"
            for (command, code, ms) in [("git pull --rebase", 0, 1400), ("python train.py --epochs 3", 1, 3_725_000),
                                        ("pytest tests/", 3, 3200), ("ls -la", 0, 40)] {
                history.add(TKTerminalCommandFinished.with { $0.command = command; $0.exitCode = Int32(code)
                    $0.durationMs = UInt64(ms) }, in: handle, host: "gpu-box", hostID: nil)
            }
            try snapshot("history", size: NSSize(width: 960, height: 560), dark: dark) {
                let book = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
                HistoryView(history: history, connect: ConnectModel(store: HostBookStore(url: book)), search: .constant(""),
                            paneInUse: { nil }) { _, _ in }
            }
        }
    }

    /// A page's bar while an agent uses it (PagePane, 05-WINDOWS.md §3).
    @Test(.enabled(if: folder != nil)) func pageBar() throws {
        for dark in [true, false] {
            let session = TerminalSession()
            let book = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
            let connect = ConnectModel(store: HostBookStore(url: book))
            let pages = WebPages(forwards: ForwardsModel(session: session, connect: connect), connect: connect) { _ in
                .nonPersistent()
            }
            let page = pages.open(on: SCDestination.with { $0.host = "gpu-box" }, port: 5173, path: "/todos")
            page.agent = "Claude Code"
            try snapshot("page-agent", size: NSSize(width: 760, height: 120), dark: dark) {
                PagePane(page: page, retry: {}, openInBrowser: { _ in }, close: {})
                    .environment(Self.looks())
            }
        }
    }

    /// A shell on a host connecting (ConnectingView), at its login, and its log of two attempts (ConnectLogView).
    @Test(.enabled(if: folder != nil)) func connecting() throws {
        let destination = SCDestination.with { $0.host = "100.64.0.20"; $0.user = "kennt"; $0.keeper = true }
        let handle = TerminalHandle(id: 9, destination: destination)
        let lines: [(SCConnectProgress.Stage, String, UInt32, Bool)] = [
            (.reaching, "Connecting to kennt@100.64.0.20 (100.64.0.20:22)", 0, true),
            (.reaching, "Reached 100.64.0.20:22 in 1503 ms", 1503, false),
            (.unspecified, "Could not connect: kennt@100.64.0.20: i/o timeout", 15004, false),
            (.reaching, "Connecting to kennt@100.64.0.20 (100.64.0.20:22)", 0, true),
            (.reaching, "Reached 100.64.0.20:22 in 12 ms", 12, false),
            (.hostKey, "kennt@100.64.0.20 presented its key ED25519 SHA256:V4AnGhTJ0gejxBvsToa9r7rmYwl/QWnnrBumZ56vnOc", 30, false),
            (.hostKey, "It is the key trusted for 100.64.0.20", 31, false),
            (.login, "Logging in to kennt@100.64.0.20 as kennt, offering 2 of the agent's keys, this device's key", 33, false),
        ]
        for (stage, line, ms, first) in lines {
            handle.noteProgress(SCConnectProgress.with {
                $0.terminalID = 9; $0.stage = stage; $0.line = line; $0.elapsedMs = ms; $0.first = first
            })
        }
        for dark in [true, false] {
            try snapshot("connecting", size: NSSize(width: 900, height: 420), dark: dark) {
                ConnectingView(handle: handle, hostName: "GPU Box", look: .kind(.linux, .hue(25)), delay: .zero) {}
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SD.termBg)
            }
            try snapshot("connect-log", size: NSSize(width: 680, height: 460), dark: dark) {
                ConnectLogView(handle: handle, hostName: "GPU Box") {}
            }
        }
    }

    /// The bell's notices (NoticesList): a program waiting, a trigger, a failed command, a connection ended, one read.
    @Test(.enabled(if: folder != nil)) func notices() throws {
        let attention = Attention(asSystemDelegate: false)
        let now = Date()
        let list = attention.notices
        list.add(.finished, title: "python train.py --epochs 3", body: "Finished — 1 h 2 min", place: "GPU Box",
                 terminal: 4, keeper: "", at: now.addingTimeInterval(-3600))
        list.markRead(terminal: 4)
        list.add(.connection, title: "The connection to CalidaLab ended", body: "The network went away.",
                 place: "CalidaLab", terminal: 3, keeper: "", at: now.addingTimeInterval(-900))
        list.add(.failed, title: "pytest tests/", body: "Failed — exit 1 — 3 s", place: "This Mac", terminal: 2,
                 keeper: "", at: now.addingTimeInterval(-300))
        list.add(.trigger, title: "Error", body: "Traceback (most recent call last):", place: "GPU Box", terminal: 5,
                 keeper: "", at: now.addingTimeInterval(-120))
        list.add(.waiting, title: "Claude Code", body: "Needs your permission", place: "GPU Box", terminal: 1,
                 keeper: "", at: now.addingTimeInterval(-20))
        for dark in [true, false] {
            try snapshot("notices", size: NSSize(width: 360, height: 470), dark: dark) {
                NoticesList(attention: attention) {}
            }
            try snapshot("notices-empty", size: NSSize(width: 360, height: 220), dark: dark) {
                NoticesList(attention: Attention(asSystemDelegate: false)) {}
            }
        }
    }

    /// Host cards: shells kept, not kept (the user said so), and not asked yet.
    @Test(.enabled(if: folder != nil)) func hostCards() throws {
        for dark in [true, false] {
            try snapshot("host-cards", size: NSSize(width: 380, height: 230), dark: dark) {
                VStack(spacing: 10) {
                    HostCard(tile: HostTile(look: .kind(.linux, .hue(25)), keeps: true), title: "GPU Box",
                             subtitle: "kennt · 100.64.0.20", kept: 2, connect: {}) { EmptyView() }
                    HostCard(tile: HostTile(look: .kind(.macOS, .gray)), title: "MacbookPro", subtitle: "100.64.0.30",
                             notKept: true, connect: {}) { EmptyView() }
                    HostCard(tile: HostTile(look: .kind(.nas, .hue(250))), title: "Synology",
                             subtitle: "kennt · 100.64.0.40", connect: {}) { EmptyView() }
                }
                .padding(10)
                .background(SD.bg)
            }
        }
    }

    /// The website's SSH Client still (Docs/design_handoff_website, 21:8): the Hosts page with two groups, Work shared
    /// with two people, beside the sheet that shares it. Sample data only, on the documentation address ranges.
    @Test(.enabled(if: folder != nil)) func websiteHostsAndTeam() throws {
        for dark in [true, false] {
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("site-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let model = ConnectModel(store: HostBookStore(url: folder.appendingPathComponent("hosts.json")))
            let lab = HostGroup(name: "Home lab", colour: .hue(160))
            let work = HostGroup(name: "Work", colour: .hue(250), jump: "bastion")
            model.save(lab)
            model.save(work)
            for host in [
                SavedHost(label: "gpu-box", address: "192.0.2.14", user: "demo", system: "Linux", platform: "gpu",
                          os: "ubuntu", groupID: lab.id),
                SavedHost(label: "nas", address: "nas.local", user: "demo", system: "Linux", platform: "nas",
                          os: "synology", groupID: lab.id),
                SavedHost(label: "studio", address: "studio.local", user: "demo", system: "Darwin", os: "macos",
                          groupID: lab.id),
                SavedHost(label: "api-01", address: "198.51.100.21", user: "deploy", system: "Linux", platform: "cloud",
                          os: "ubuntu", groupID: work.id),
                SavedHost(label: "web-01", address: "198.51.100.22", user: "deploy", system: "Linux", platform: "cloud",
                          os: "debian", groupID: work.id),
                SavedHost(label: "db-replica", address: "198.51.100.30", user: "postgres", kind: .database, os: "rocky",
                          groupID: work.id),
            ] { model.save(host) }
            model.setKeepsShells(true, model.destination(model.book.hosts[0]))
            model.teamShared(work.id, owner: "", share: TeamShare(role: .owner, people: [
                .init(name: "Sam Rivera", role: .owner, accepted: true),
                .init(name: "Mina Park", role: .editor, accepted: true),
                .init(name: "Leo Ito", role: .viewer, accepted: true),
            ]))
            let session = TerminalSession()
            let running = RunningShells(session: session, connect: model)
            // gpu-box's shells as its keeper would list them: an agent waiting, a training run, another agent at work.
            var gpu = model.destination(model.book.hosts[0])
            gpu.keeper = true
            let started = Int64(Date.now.timeIntervalSince1970)
            running.received([
                TKKeptTerminal.with {
                    $0.keeperID = "site-claude"; $0.program = "claude"; $0.title = "Claude Code"
                    $0.workingDirectory = "/home/demo/aurora"; $0.started = started - 2_460; $0.status = "blocked"
                    $0.statusKind = "permission"
                    $0.preview = ["Create file units.js", "Do you want to create units.js?", "› 1. Yes", "  2. No"]
                },
                TKKeptTerminal.with {
                    $0.keeperID = "site-train"; $0.program = "python3"; $0.title = "train.py"
                    $0.workingDirectory = "/home/demo/vit-train"; $0.started = started - 15_800
                    $0.preview = ["step  18400  loss 0.3121  lr 3.0e-4  427 img/s",
                                  "step  18450  loss 0.3094  lr 3.0e-4  431 img/s",
                                  "step  18500  loss 0.3117  lr 3.0e-4  419 img/s",
                                  "step  18550  loss 0.3086  lr 3.0e-4  433 img/s"]
                },
                TKKeptTerminal.with {
                    $0.keeperID = "site-codex"; $0.program = "codex"; $0.title = "Codex"
                    $0.workingDirectory = "/home/demo/ledger-api"; $0.started = started - 640; $0.status = "working"
                    $0.preview = ["• Running tests in tests/ledger.test.ts", "  ✓ posts a balanced entry",
                                  "  ✓ rejects an unbalanced entry", "  … 14 more"]
                },
            ], boot: "site-boot", home: "/home/demo", destination: gpu, key: ConnectModel.key(gpu))
            let snippets = SnippetsModel(store: SnippetBookStore(url: folder.appendingPathComponent("snippets.json")))
            let triggers = TriggersModel(store: TriggerBookStore(url: folder.appendingPathComponent("triggers.json")),
                                         session: session)
            let sync = AppSync(connect: model, snippets: snippets, triggers: triggers, session: session, folder: folder,
                               allowed: false)
            try snapshot("site-ssh", size: NSSize(width: 1680, height: 640), dark: dark) {
                HStack(spacing: 0) {
                    HostsView(model: model, running: running, session: session,
                              actions: HostsActions(connect: { _ in }, openRunning: { _ in }, reconnect: { _ in }),
                              search: .constant(""))
                        .frame(width: 1060)
                        .environment(Self.looks())
                    TeamShareSheet(group: work, team: model.book.teams[work.id], sync: sync, done: {})
                        .frame(width: 560, height: 560)
                        .background(SD.win)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 8)
                        .frame(width: 620, height: 640)
                        .background(SD.bg)
                }
            }
        }
    }

    @Test(.enabled(if: folder != nil)) func hosts() throws {
        for dark in [true, false] {
            let model = PreviewHosts.model()
            let session = TerminalSession()
            let running = RunningShells(session: session, connect: model)
            try snapshot("hosts", size: NSSize(width: 1060, height: 720), dark: dark) {
                HostsView(model: model, running: running, session: session,
                          actions: HostsActions(connect: { _ in }, openRunning: { _ in }, reconnect: { _ in }), search: .constant(""))
                    .environment(Self.looks())
            }
            try snapshot("sidebar", size: NSSize(width: 220, height: 500), dark: dark) {
                AppSidebar(hostCount: 6, running: running, snippetCount: 5, knownHostCount: 9, forwardCount: 2,
                           selection: .hosts, sync: nil, open: { _ in },
                           openSettings: {})
                    .background(SD.side)
            }
            // Short Running cards at the iPad's three-column width (321 pt), where "MacBook pro" and "3 h 53 m" were cut
            // short beside empty space (2026-10-23).
            try snapshot("running-cards", size: NSSize(width: 321, height: 180), dark: dark) {
                VStack(spacing: 10) {
                    RunningCard(shell: Self.elsewhere("zsh", host: "MacBook pro", folder: "~", hours: 7.15), height: 52) {}
                    RunningCard(shell: Self.elsewhere("claude", host: "MacBook pro", folder: "~/Desktop/Developments",
                                                      hours: 3.9), height: 52) {}
                }
                .padding(10)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .background(SD.bg)
            }
            try snapshot("host-editor", size: NSSize(width: 560, height: 760), dark: dark) {
                HostEditorSheet(model: model, host: model.book.hosts[0], isNew: false, done: {})
            }
            try snapshot("host-panel-new", size: NSSize(width: 380, height: 1000), dark: dark) {
                HostEditorPanel(model: model, host: SavedHost(), isNew: true, connect: { _, _ in }, done: {})
            }
            try snapshot("host-panel-edit", size: NSSize(width: 380, height: 1000), dark: dark) {
                HostEditorPanel(model: model, host: model.book.hosts[0], isNew: false, connect: { _, _ in }, done: {})
            }
            try snapshot("dialog-keep", size: NSSize(width: 470, height: 400), dark: dark) {
                SDDialog(content: Dialogs.keepShells(host: "gpu-box", account: "stan@100.88.12.4", tile: .kind(.linux, .hue(160)),
                                                     answer: { _ in }), dismiss: {})
            }
            try snapshot("dialog-password", size: NSSize(width: 470, height: 260), dark: dark) {
                let q = SCQuestion.with {
                    $0.id = 1
                    $0.host = "stan@db-replica"
                    $0.secret = SCSecretQuestion.with { $0.kind = .password }
                }
                SDDialog(content: Dialogs.question(q, tile: .kind(.database, .hue(250)), answer: { _, _ in })!, dismiss: {})
            }
        }
    }
}
