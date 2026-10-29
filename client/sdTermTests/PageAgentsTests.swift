//
//  @file        PageAgentsTests.swift
//  @description An agent's commands to the page beside its shell (PageAgents.swift, PageAgent.js, PageConsole.js; Docs/
//               05-WINDOWS.md §3), run as the core passes them, on a real web view of a page this test serves: the
//               page opened beside the shell without taking the keyboard, read as a snapshot, a todo filled in and
//               added by a click and by Enter, JavaScript run, the console read, a picture taken, gone to another path
//               and back; and what is refused — an element not there, an address not the machine's, a shell not here,
//               a host whose agents were kept off, a page the user stopped agents on; and a download on a page an
//               agent used, asked about before it is saved.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  The core is not started: the commands go to PageAgents.answer as the core would send them. The page is served on
//  this Mac's loopback only (FixtureServer), so it is a page of this device, as a dev server in a local shell is.
//

import Foundation
import Hosts
import Network
import SDCoreBridge
import Testing
import WebKit
@testable import sdTerm

/// Serves `pages` by path on this Mac's loopback, at a port of the system's choosing, and `attachments` as files to
/// download (Content-Disposition: attachment).
private final class FixtureServer: @unchecked Sendable {
    private let listener: NWListener
    private let pages: [String: String]
    private let attachments: [String: String]
    private let queue = DispatchQueue(label: "fixture-server")

    init(pages: [String: String], attachments: [String: String] = [:]) throws {
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        listener = try NWListener(using: parameters, on: .any)
        self.pages = pages
        self.attachments = attachments
    }

    /// Whether start has returned: its state handler runs on `queue` only.
    private var started = false

    /// Starts serving and returns the port.
    func start() async throws -> Int {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Int, any Error>) in
            listener.stateUpdateHandler = { [self] state in
                guard !started else { return }
                switch state {
                case .ready:
                    started = true
                    done.resume(returning: Int(listener.port?.rawValue ?? 0))
                case .failed(let error):
                    started = true
                    done.resume(throwing: error)
                default: break
                }
            }
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            listener.start(queue: queue)
        }
    }

    func stop() { listener.cancel() }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [pages, attachments] data, _, _, _ in
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let path = request.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let file = attachments[path]
            let body = file ?? pages[path] ?? "<title>Missing</title><p>Nothing at \(path)</p>"
            let status = pages[path] == nil && file == nil ? "404 Not Found" : "200 OK"
            let bytes = Data(body.utf8)
            let type = file == nil ? "text/html; charset=utf-8"
                : "text/csv\r\nContent-Disposition: attachment; filename=\"\((path as NSString).lastPathComponent)\""
            let head = "HTTP/1.1 \(status)\r\nContent-Type: \(type)\r\nContent-Length: \(bytes.count)\r\n"
                + "Connection: close\r\n\r\n"
            connection.send(content: Data(head.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}

@MainActor
@Suite(.serialized)
struct PageAgentsTests {
    private static let todo = """
        <!doctype html><html><head><title>Todo</title></head><body>
        <h1>Todos</h1>
        <form id="f"><label for="new">New todo</label><input id="new" name="new"><button type="submit">Add</button></form>
        <ul id="list"><li>Walk</li></ul>
        <a href="/next">Next page</a>
        <script>
        document.getElementById('f').addEventListener('submit', e => {
          e.preventDefault();
          const field = document.getElementById('new');
          if (!field.value) return;
          const li = document.createElement('li');
          li.textContent = field.value;
          document.getElementById('list').append(li);
          field.value = '';
        });
        console.log('ready', 42);
        setTimeout(() => { throw new Error('late boom'); }, 0);
        </script></body></html>
        """
    private static let next = "<!doctype html><title>Next</title><p>Second page</p>"
    private static let box = SCDestination.with { $0.host = "100.88.12.4"; $0.user = "stan" }

    /// A window with a tab of one local shell (id 1) and one on a host (id 2), and its agents.
    private final class Setup: WindowServices {
        let session = TerminalSession()
        let connect: ConnectModel
        let pages: WebPages
        /// Made once the rest is, as it holds this as its services.
        private(set) var model: WindowModel!
        let agents: PageAgents
        let local = TerminalHandle(id: 1)
        let remote = TerminalHandle(id: 2, destination: PageAgentsTests.box)
        private let store: URL
        private let suite: String
        private var nextID: UInt64 = 1

        init() {
            store = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
            suite = "page-agents-\(UUID().uuidString)"
            connect = ConnectModel(store: HostBookStore(url: store), defaults: UserDefaults(suiteName: suite)!)
            pages = WebPages(forwards: ForwardsModel(session: session, connect: connect), connect: connect) { _ in
                .nonPersistent()
            }
            agents = PageAgents(session: session, connect: connect)
            model = WindowModel(id: "test", services: self)
            model.add(WindowTab(shell: local))
            model.add(WindowTab(shell: remote))
            agents.place = { [unowned self] id in model.tab(holding: id).map { (model, $0) } }
        }

        deinit {
            try? FileManager.default.removeItem(at: store)
            UserDefaults().removePersistentDomain(forName: suite)
        }

        func paneSeen(_ handle: TerminalHandle) {}
        func changed() {}

        /// The reply to `command` from terminal `terminal`, with `args` as JSON.
        func ask(_ command: String, _ args: [String: Any] = [:], terminal: UInt64 = 1, port: Int = 0) async
            -> SCPageReply {
            let json = args.isEmpty ? "" : String(data: try! JSONSerialization.data(withJSONObject: args), encoding: .utf8)!
            nextID += 1
            return await agents.answer(SCPageCommand.with {
                $0.id = nextID
                $0.terminalID = terminal
                $0.command = command
                $0.port = UInt32(port)
                $0.args = json
            })
        }
    }

    @Test func anAgentUsesThePageBesideItsShell() async throws {
        let server = try FixtureServer(pages: ["/": Self.todo, "/next": Self.next])
        let port = try await server.start()
        defer { server.stop() }
        let setup = Setup()
        let tab = try #require(setup.model.tab(holding: 1))

        // Opened beside the shell, which keeps the keyboard.
        let opened = await setup.ask("open", ["url": "http://localhost:\(port)/"])
        #expect(opened.error.isEmpty, "\(opened.error)")
        #expect(opened.text.contains(":\(port) /") && opened.text.contains("\"Todo\""))
        let page = try #require(tab.tab.page(port: port, hostKey: ""))
        #expect(tab.tab.focus == .terminal(1) && opened.page.port == UInt32(port))
        #expect(page.agent == "An agent")
        page.webView.frame = CGRect(x: 0, y: 0, width: 800, height: 600)

        // Read: the field and the button have refs.
        let snapshot = await setup.ask("snapshot", ["interactive": true])
        #expect(snapshot.error.isEmpty, "\(snapshot.error)")
        let field = try #require(Self.ref(of: "textbox \"New todo\"", in: snapshot.text))
        let add = try #require(Self.ref(of: "button \"Add\"", in: snapshot.text))

        // A todo filled in and added by a click; another by Enter.
        #expect(await setup.ask("fill", ["target": ["ref": field], "text": "Buy milk"]).error.isEmpty)
        #expect(await setup.ask("click", ["target": ["ref": add]]).error.isEmpty)
        #expect(await setup.ask("fill", ["target": ["text": "New todo"], "text": "Call Mum"]).error.isEmpty)
        let pressed = await setup.ask("press", ["key": "Enter"])
        #expect(pressed.error.isEmpty, "\(pressed.error)")
        let items = await setup.ask("eval", ["script": "[...document.querySelectorAll('li')].map(li => li.textContent)"])
        #expect(items.error.isEmpty && items.text.replacingOccurrences(of: "\n", with: "")
            .replacingOccurrences(of: " ", with: "") == "[\"Walk\",\"Buymilk\",\"CallMum\"]", "\(items.text)")
        // Statements ending in return, too.
        #expect(await setup.ask("eval", ["script": "const n = 3;\nreturn n * 2;"]).text == "6")

        // What the page logged, and what it threw.
        let console = await setup.ask("console")
        #expect(console.text.contains("ready 42") && console.text.contains("late boom"), "\(console.text)")

        // A picture of it.
        let picture = await setup.ask("screenshot")
        #expect(picture.error.isEmpty, "\(picture.error)")
        #expect(picture.image.starts(with: [0x89, 0x50, 0x4E, 0x47]) && picture.text.hasSuffix("800×600"))

        // Another path of the port, and back.
        let went = await setup.ask("goto", ["url": "/next"])
        #expect(went.error.isEmpty && went.text.contains("\"Next\"") && page.path == "/next", "\(went.error)")
        let back = await setup.ask("back")
        #expect(back.error.isEmpty && page.path == "/", "\(back.error)")
        // A picture of one element, named.
        let button = await setup.ask("screenshot", ["target": ["text": "Add"]])
        #expect(button.error.isEmpty && button.text.hasPrefix("button \"Add\" on ") && !button.image.isEmpty,
                "\(button.error)")
        // A link clicked: its navigation is waited for.
        let followed = await setup.ask("click", ["target": ["text": "Next page"]])
        #expect(followed.error.isEmpty && page.path == "/next", "\(followed.error) \(followed.text)")
        _ = await setup.ask("back")
        #expect(await setup.ask("get", ["what": "url"]).text == "http://localhost:\(port)/")
        #expect(await setup.ask("pages").text.contains("http://localhost:\(port)/ — \"Todo\" (last used)"))

        // What is refused, and why.
        #expect(await setup.ask("click", ["target": ["ref": "e999"]]).error.contains("e999"))
        #expect(await setup.ask("open", ["url": "https://example.com/"]).error.hasPrefix("Only a page of the shell's own"))
        #expect(await setup.ask("goto", ["url": "http://localhost:1/"]).error.contains("open it with open"))
        #expect(await setup.ask("snapshot", port: 1).error.contains("No page of port 1"))
        #expect(await setup.ask("snapshot", terminal: 9).error == "SpectaShell has this shell open no more.")
        #expect(await setup.ask("teleport").error.contains("not a page command"))

        // Closed by the agent: the tab is its shell's again.
        #expect(await setup.ask("close").error.isEmpty)
        #expect(tab.tab.pages.isEmpty)
        #expect(await setup.ask("snapshot").error.hasPrefix("No page is open beside this shell"))
    }

    @Test func aHostsAgentsKeptOffThePagesAreToldSo() async {
        let setup = Setup()
        setup.connect.setAgentsUsePages(false, Self.box)
        #expect(!setup.connect.agentsUsePages(Self.box))
        let reply = await setup.ask("pages", terminal: 2)
        #expect(reply.error.contains("may not use pages") && reply.error.contains("Let Agents Use Pages"))
        setup.connect.setAgentsUsePages(true, Self.box)
        #expect(await setup.ask("pages", terminal: 2).text.hasPrefix("No page is open beside this shell"))
    }

    /// A page the user stopped agents on, from its bar, refuses their commands until the user lets them back.
    @Test func aPageTheUserStoppedAgentsOnRefusesThem() async throws {
        let server = try FixtureServer(pages: ["/": Self.next])
        let port = try await server.start()
        defer { server.stop() }
        let setup = Setup()
        #expect(await setup.ask("open", ["url": "http://localhost:\(port)/"]).error.isEmpty)
        let page = try #require(setup.model.tabs.first?.tab.pages.values.first)
        #expect(page.agentUsed && !page.agent.isEmpty)
        page.agentsStopped = true
        let refused = await setup.ask("snapshot")
        #expect(refused.error.contains("stopped agents") && refused.text.isEmpty)
        page.agentsStopped = false
        #expect(await setup.ask("snapshot").error.isEmpty)
    }

    /// A page of the web beside the shell is not the agent's (05-WINDOWS.md §3): agents use the pages of their host's
    /// ports only — the web at large says what it likes to an agent that reads it.
    @Test func aPageOfTheWebIsNotAnAgents() async throws {
        let setup = Setup()
        let tab = try #require(setup.model.tab(holding: 1))
        let web = setup.model.openWeb(URL(string: "https://example.invalid/")!, beside: setup.local, in: tab)
        #expect(tab.tab.pages[web.id] != nil)
        let listed = await setup.ask("pages")
        #expect(listed.text.contains("No page is open beside this shell"), "\(listed.text)")
        let refused = await setup.ask("snapshot")
        #expect(refused.error.contains("No page is open beside this shell"), "\(refused.error)")
    }

    /// A download on a page an agent used is asked about before it is saved; one the user declines is not saved. A page
    /// can tell the agent reading it to fetch a file (05-WINDOWS.md §3).
    @Test(.timeLimit(.minutes(1)))
    func aDownloadOnAPageAnAgentUsedIsAskedAbout() async throws {
        let server = try FixtureServer(pages: ["/": Self.next], attachments: ["/agent-report.csv": "a,b\n1,2\n"])
        let port = try await server.start()
        defer { server.stop() }
        let setup = Setup()
        #expect(await setup.ask("open", ["url": "http://localhost:\(port)/"]).error.isEmpty)
        let page = try #require(setup.model.tabs.first?.tab.pages.values.first)
        let asked: String = await withCheckedContinuation { done in
            page.askToSave = { name in
                done.resume(returning: name)
                return false
            }
            Task { _ = await setup.ask("goto", ["url": "http://localhost:\(port)/agent-report.csv"]) }
        }
        #expect(asked == "agent-report.csv")
        // Declined: nothing written where downloads go, and the bar says so.
        while page.downloaded.isEmpty { await Task.yield() }
        #expect(page.downloaded == "agent-report.csv was not saved")
        #expect(!FileManager.default.fileExists(atPath: DeviceFiles.downloads.appendingPathComponent("agent-report.csv").path))
    }

    @Test func anAgentIsNamedByTheProgramInFront() {
        let handle = TerminalHandle(id: 3)
        handle.info.program = "node /usr/lib/node_modules/@anthropic-ai/claude-code/cli.js"
        #expect(PageAgents.agentName(of: handle) == "Claude Code")
        handle.info.program = "codex --full-auto"
        #expect(PageAgents.agentName(of: handle) == "Codex")
        handle.info.program = "python3 bot.py"
        #expect(PageAgents.agentName(of: handle) == "An agent")
    }

    @Test func theConsoleReadsAsLines() {
        let time = Date(timeIntervalSince1970: 1_800_000_000)
        let text = PageAgents.consoleText([
            PageConsoleLine(level: "log", text: "ready 42", source: "", time: time),
            PageConsoleLine(level: "exception", text: "Error: late boom", source: "app.js:12:4", time: time),
        ])
        let lines = text.split(separator: "\n")
        #expect(lines.count == 2 && lines[0].hasSuffix("log       ready 42"))
        #expect(lines[1].hasSuffix("exception Error: late boom  (app.js:12:4)"))
        #expect(PageAgents.consoleText([]) == "The page has logged nothing.")
    }

    /// The ref on the line of `role "name"` in a snapshot.
    private static func ref(of element: String, in snapshot: String) -> String? {
        guard let line = snapshot.split(separator: "\n").first(where: { $0.contains(element) }),
              let range = line.range(of: #"\[ref=(e\d+)\]"#, options: .regularExpression) else { return nil }
        return String(line[range].dropFirst(5).dropLast())
    }
}
