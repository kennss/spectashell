//
//  @file        PageAgents.swift
//  @description A coding agent's commands to the pages beside its shell (Docs/design/05-WINDOWS.md §3): each
//               PageCommand the core passes — from `spectashell-keeper page` or its MCP server, in a kept shell on a
//               host or on this Mac — run in the tab of that shell, on the page the user sees, and answered: open a
//               page of the shell's machine, read it as a snapshot, click, fill, type, press, wait, read its console,
//               run JavaScript, take a picture.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  A command goes to the page of the port it names among the shell's tab's pages of its host, else the page the agent
//  used last in that tab, else the page in use, else the tab's only one. A page an agent opens does not take the
//  keyboard: the user may be typing in the shell meanwhile.
//
//  The commands on the page's content are PageAgent.js's, run in a content world of its own (`agentWorld`), so the
//  page's scripts can neither see nor change them; `eval` runs in the page's own world, as the agent means it to.
//
//  What a page says of itself names its forward here (`http://127.0.0.1:<port here>`), which is no address on the
//  agent's machine: replies say the host's own (`http://localhost:<port>`) instead (`onHost`).
//
//  A host whose agents the user kept off this device's pages (ConnectModel.agentsUsePages) is answered so. The page's
//  bar names the agent while it uses the page, and for `quietAfter` after, with Stop: a page the user stopped agents on
//  (WebPage.agentsStopped) refuses their commands until the user lets them back. A page an agent used asks before it
//  saves a download (WebPage.agentUsed).
//
//  Agents use the pages of their host's ports only, and only while a page is at its port (2026-10-27, the pane a
//  browser): a page of the web is not among a tab's pages here, and a port page gone to another site — a login, a
//  link — refuses their commands until it is back. The web at large says what it likes to an agent that reads it, a
//  far wider door for instructions not the user's than a server of the user's own (05-WINDOWS.md §3).
//

import Foundation
import SDCoreBridge
import SwiftUI
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A command not done, said for the agent to read.
struct PageCommandError: Error {
    let message: String
    init(_ message: String) { self.message = message }
}

@MainActor
final class PageAgents {
    /// The world PageAgent.js runs in.
    static let agentWorld = WKContentWorld.world(name: "sdterm-agent")
    /// How long the page's bar names an agent after its last command.
    static let quietAfter: Duration = .seconds(10)
    /// The commands PageAgent.js runs.
    static let scriptCommands: Set<String> = ["snapshot", "click", "dblclick", "hover", "focus", "fill", "type", "press",
                                               "select", "check", "uncheck", "scroll", "wait", "get", "rect"]

    private let connect: ConnectModel
    /// The window and tab holding a terminal, by its id.
    var place: (UInt64) -> (WindowModel, WindowTab)? = { _ in nil }
    /// The page an agent used last in each tab, by tab.
    private var lastUsed: [UUID: UInt64] = [:]
    /// Each page's naming of its agent, cleared `quietAfter` after its last command.
    private var quieting: [UInt64: Task<Void, Never>] = [:]

    init(session: TerminalSession, connect: ConnectModel) {
        self.connect = connect
        session.onPageCommand = { [weak self, weak session] command in
            guard let self else { return }
            Task { @MainActor in
                let reply = await self.answer(command)
                session?.replyToPage(reply)
            }
        }
    }

    /// The reply to `command`.
    func answer(_ command: SCPageCommand) async -> SCPageReply {
        var reply = SCPageReply.with { $0.id = command.id }
        do {
            let done = try await run(command)
            reply.text = done.text
            if let image = done.image { reply.image = image }
            if let page = done.page {
                reply.page = SCPageState.with {
                    $0.port = UInt32(page.port)
                    $0.path = page.path
                    $0.title = page.webView.title ?? page.title
                    $0.host = page.hostName
                }
            }
        } catch let error as PageCommandError {
            reply.error = error.message
        } catch {
            reply.error = Self.message(of: error)
        }
        return reply
    }

    /// What a command did: its text, a picture, and the page it went to.
    struct Done {
        var text: String
        var image: Data?
        var page: WebPage?
    }

    private func run(_ command: SCPageCommand) async throws -> Done {
        guard let (window, tab) = place(command.terminalID), let handle = tab.handles[command.terminalID] else {
            throw PageCommandError("SpectaShell has this shell open no more.")
        }
        if let destination = handle.destination, !connect.agentsUsePages(destination) {
            throw PageCommandError("Agents on \(handle.hostLabel) may not use pages on \(DeviceFiles.name): its user "
                                   + "turned that off in SpectaShell (the host's menu, Let Agents Use Pages).")
        }
        let args = (try? JSONSerialization.jsonObject(with: Data(command.args.utf8))) as? [String: Any] ?? [:]
        let hostKey = handle.destination.map(ConnectModel.key) ?? ""
        let agent = Self.agentName(of: handle)
        switch command.command {
        case "pages":
            return Done(text: list(pages(in: tab, hostKey: hostKey), in: tab))
        case "open":
            let page = try await open(args, beside: handle, window: window, tab: tab, hostKey: hostKey)
            try using(page, by: agent, in: tab)
            return Done(text: "Opened \(page.address) beside the shell" + titled(page), page: page)
        default:
            break
        }
        let page = try self.page(port: Int(command.port), in: tab, hostKey: hostKey)
        try using(page, by: agent, in: tab)
        switch command.command {
        case "goto":
            try await goto(args["url"] as? String ?? "", on: page)
            return Done(text: "Went to \(page.address)" + titled(page), page: page)
        case "back", "forward":
            let back = command.command == "back"
            guard back ? page.canGoBack : page.canGoForward else {
                throw PageCommandError("The page has nothing to go \(command.command) to.")
            }
            if back { page.goBack() } else { page.goForward() }
            await settle(page)
            return Done(text: "Went \(command.command) to \(page.address)" + titled(page), page: page)
        case "reload":
            page.reload()
            await settle(page)
            return Done(text: "Reloaded \(page.address)" + titled(page), page: page)
        case "close":
            let address = page.address
            window.close(.page(page.id))
            return Done(text: "Closed \(address).")
        case "eval":
            let value = try await evaluate(args["script"] as? String ?? "", in: page)
            return Done(text: onHost(value, of: page), page: page)
        case "screenshot":
            return try await screenshot(page, args)
        case "console":
            let text = Self.consoleText(page.console)
            if args["clear"] as? Bool == true { page.clearConsole() }
            return Done(text: text, page: page)
        case "wait" where args["url"] != nil && args["text"] == nil && args["selector"] == nil:
            try await waitForAddress(args, on: page)
            return Done(text: "The address is \(page.address)", page: page)
        case "get" where args["what"] as? String == "url":
            return Done(text: "http://localhost:\(page.port)\(page.path)", page: page)
        case let name where Self.scriptCommands.contains(name):
            let result = try await runScript(name, args, on: page)
            if !["snapshot", "wait", "get", "rect"].contains(name) { await settle(page) }
            var text = onHost(result["text"] as? String ?? "", of: page)
            if name == "snapshot" {
                text = "Page \(page.address)" + titled(page) + "\n" + text
            }
            return Done(text: text, page: page)
        default:
            throw PageCommandError("\"\(command.command)\" is not a page command.")
        }
    }

    // MARK: Which page

    /// The tab's pages of the shell's host, in the order they opened.
    private func pages(in tab: WindowTab, hostKey: String) -> [WebPage] {
        tab.tab.pages.values.filter { !$0.isWeb && ($0.destination.map(ConnectModel.key) ?? "") == hostKey }
            .sorted { $0.id < $1.id }
    }

    /// The page a command goes to (see the header).
    private func page(port: Int, in tab: WindowTab, hostKey: String) throws -> WebPage {
        let all = pages(in: tab, hostKey: hostKey)
        if port > 0 {
            guard let page = all.first(where: { $0.port == port }) else {
                throw PageCommandError("No page of port \(port) is open beside this shell: open it with "
                                       + "open http://localhost:\(port)/.")
            }
            return page
        }
        if let id = lastUsed[tab.id], let page = all.first(where: { $0.id == id }) { return page }
        if case .page(let id) = tab.tab.focus, let page = all.first(where: { $0.id == id }) { return page }
        if all.count == 1 { return all[0] }
        if all.isEmpty {
            throw PageCommandError("No page is open beside this shell: open one with open http://localhost:PORT/.")
        }
        throw PageCommandError("\(all.count) pages are open beside this shell, of ports "
                               + all.map { String($0.port) }.joined(separator: ", ") + ": name one by its port.")
    }

    private func list(_ pages: [WebPage], in tab: WindowTab) -> String {
        guard !pages.isEmpty else {
            return "No page is open beside this shell. Open one: open http://localhost:PORT/"
        }
        let used = lastUsed[tab.id]
        return pages.map { page in
            "- http://localhost:\(page.port)\(page.path)" + titled(page) + (page.id == used ? " (last used)" : "")
        }.joined(separator: "\n")
    }

    /// The page names `agent` in its bar, until `quietAfter` after this; refused when the user stopped agents on it.
    private func using(_ page: WebPage, by agent: String, in tab: WindowTab) throws {
        guard !page.agentsStopped else {
            throw PageCommandError("The user stopped agents on \(page.address) in SpectaShell (its bar's Stop). Ask them "
                                   + "to let agents back, there, before using it again.")
        }
        guard page.isOnItsPort else {
            throw PageCommandError("The page of port \(page.port) is at another site now (\(page.address)): agents use "
                                   + "the pages of their host's ports only. Ask the user to go back to "
                                   + "http://localhost:\(page.port)/ there.")
        }
        lastUsed[tab.id] = page.id
        page.agentUsed = true
        page.agent = agent
        quieting[page.id]?.cancel()
        quieting[page.id] = Task { @MainActor [weak page] in
            try? await Task.sleep(for: Self.quietAfter)
            guard !Task.isCancelled else { return }
            page?.agent = ""
        }
    }

    /// The agent in front of `handle`'s shell, as its user knows it.
    static func agentName(of handle: TerminalHandle) -> String {
        let program = handle.info.program.lowercased()
        if program.contains("claude") { return "Claude Code" }
        if program.contains("codex") { return "Codex" }
        if program.contains("gemini") { return "Gemini CLI" }
        if program.contains("opencode") { return "opencode" }
        return "An agent"
    }

    // MARK: Going places

    private func open(_ args: [String: Any], beside handle: TerminalHandle, window: WindowModel, tab: WindowTab,
                      hostKey: String) async throws -> WebPage {
        guard let address = args["url"] as? String, let url = URL(string: address), let local = LocalPage(url) else {
            throw PageCommandError("Only a page of the shell's own machine opens beside it: "
                                   + "http://localhost:PORT/path.")
        }
        let page = window.openPage(port: local.port, path: local.path, beside: handle, in: tab, focus: false)
        try await loaded(page)
        return page
    }

    private func goto(_ address: String, on page: WebPage) async throws {
        if address.hasPrefix("/") {
            page.go(to: address)
        } else if let url = URL(string: address), let local = LocalPage(url) {
            guard local.port == page.port else {
                throw PageCommandError("That is port \(local.port), and this page is of port \(page.port): open it "
                                       + "with open.")
            }
            page.go(to: local.path)
        } else {
            throw PageCommandError("goto takes a path (/settings) or an address of the page's port "
                                   + "(http://localhost:\(page.port)/settings).")
        }
        try await loaded(page)
    }

    /// Waits until `page` has loaded, or says why it did not.
    private func loaded(_ page: WebPage, within limit: Duration = .seconds(20)) async throws {
        let deadline = ContinuousClock.now.advanced(by: limit)
        // The forward comes first (localPort), then the load; a problem ends the wait. The web view's own isLoading, not
        // the page's, which follows it a moment later: a load just asked for is under way at once.
        while page.localPort == nil || page.webView.url == nil || page.webView.isLoading {
            if !page.problem.isEmpty { throw PageCommandError("\(page.address) did not load: \(page.problem)") }
            if ContinuousClock.now >= deadline {
                throw PageCommandError("\(page.address) is still loading after \(limit.components.seconds) seconds.")
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        if !page.problem.isEmpty { throw PageCommandError("\(page.address) did not load: \(page.problem)") }
    }

    /// After an action: a navigation it started is waited for.
    private func settle(_ page: WebPage) async {
        try? await Task.sleep(for: .milliseconds(60))
        if page.webView.isLoading { try? await loaded(page, within: .seconds(10)) }
    }

    private func waitForAddress(_ args: [String: Any], on page: WebPage) async throws {
        let part = args["url"] as? String ?? ""
        let gone = args["gone"] as? Bool == true
        let millis = min((args["timeoutMs"] as? NSNumber)?.intValue ?? 5000, 30000)
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(millis))
        while ("http://localhost:\(page.port)\(page.path)".contains(part)) == gone {
            if ContinuousClock.now >= deadline {
                throw PageCommandError("Waited \(millis / 1000) s: the address is \(page.address).")
            }
            try await Task.sleep(for: .milliseconds(100))
        }
        await settle(page)
    }

    // MARK: Running scripts

    /// Runs PageAgent.js's `command` on the page. The page has the script from its start (WebPage puts it in the agent's
    /// world), so a call sends the command alone; a document that has not run it yet — still loading — gets it whole.
    /// A command that navigated the page (a link clicked) may lose its reply with the document it ran in: then the
    /// navigation is the reply.
    private func runScript(_ command: String, _ args: [String: Any], on page: WebPage) async throws -> [String: Any] {
        let arguments: [String: Any] = ["command": command, "args": args]
        let before = page.webView.url
        do {
            let quick = "const agent = globalThis.__sdtermAgent;\n"
                + "return agent ? { done: await agent.run(command, args) } : { done: null };"
            let answer = try await page.webView.callAsyncJavaScript(quick, arguments: arguments, in: nil,
                                                                    contentWorld: Self.agentWorld) as? [String: Any]
            if let done = answer?["done"] as? [String: Any] { return done }
            let whole = "if (!globalThis.__sdtermAgent) {\n\(PageScripts.agent)\n}\n"
                + "return await globalThis.__sdtermAgent.run(command, args);"
            let result = try await page.webView.callAsyncJavaScript(whole, arguments: arguments, in: nil,
                                                                    contentWorld: Self.agentWorld)
            return result as? [String: Any] ?? [:]
        } catch where page.webView.isLoading || page.webView.url != before {
            await settle(page)
            return ["text": "The page navigated, to \(page.address): take a snapshot of it."]
        }
    }

    /// Runs `script` in the page's own world and returns its value as JSON: an expression's, else that of statements
    /// ending in return.
    private func evaluate(_ script: String, in page: WebPage) async throws -> String {
        guard !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw PageCommandError("eval needs JavaScript to run.")
        }
        let serialise = """
            if (__value === undefined) return "undefined";
            try { const s = JSON.stringify(__value, null, 1); return s === undefined ? String(__value) : s; }
            catch (e) { return String(__value); }
            """
        let expression = "const __value = await (async () => { return (\n\(script)\n); })();\n" + serialise
        let statements = "const __value = await (async () => {\n\(script)\n})();\n" + serialise
        do {
            return try await page.webView.callAsyncJavaScript(expression, contentWorld: .page) as? String ?? ""
        } catch where Self.message(of: error).contains("SyntaxError") {
            return try await page.webView.callAsyncJavaScript(statements, contentWorld: .page) as? String ?? ""
        }
    }

    private func screenshot(_ page: WebPage, _ args: [String: Any]) async throws -> Done {
        let configuration = WKSnapshotConfiguration()
        var size = page.webView.bounds.size
        var what = page.address
        if args["target"] != nil {
            let result = try await runScript("rect", args, on: page)
            guard let rect = result["rect"] as? [String: Any], let x = rect["x"] as? NSNumber,
                  let y = rect["y"] as? NSNumber, let width = rect["width"] as? NSNumber,
                  let height = rect["height"] as? NSNumber else {
                throw PageCommandError("The element's place on the page could not be read.")
            }
            let box = CGRect(x: x.doubleValue, y: y.doubleValue, width: width.doubleValue, height: height.doubleValue)
                .intersection(CGRect(origin: .zero, size: size))
            guard !box.isEmpty else { throw PageCommandError("The element is outside the page's view.") }
            configuration.rect = box
            size = box.size
            what = (result["name"] as? String).map { "\($0) on \(page.address)" } ?? what
        }
        guard size.width >= 1, size.height >= 1 else {
            throw PageCommandError("The page is not on screen now, so it has no picture.")
        }
        // At one pixel a point: enough for an agent to see, a quarter of a Retina picture's size.
        configuration.snapshotWidth = NSNumber(value: Double(size.width))
        configuration.afterScreenUpdates = true
        let image = try await page.webView.takeSnapshot(configuration: configuration)
        guard let png = Self.png(image) else { throw PageCommandError("The picture could not be made.") }
        return Done(text: "\(onHost(what, of: page)), \(Int(size.width))×\(Int(size.height))", image: png, page: page)
    }

    #if os(macOS)
    private static func png(_ image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }
    #else
    private static func png(_ image: UIImage) -> Data? { image.pngData() }
    #endif

    // MARK: Words

    /// " — \"Title\"", or nothing for a page with none: the web view's title, which the page's follows a moment later.
    private func titled(_ page: WebPage) -> String {
        let title = page.webView.title ?? page.title
        return title.isEmpty ? "" : " — \"\(title)\""
    }

    /// `text` with the page's address here put as its host's.
    private func onHost(_ text: String, of page: WebPage) -> String {
        guard page.destination != nil, let local = page.localPort, local != page.port else { return text }
        return text.replacingOccurrences(of: "http://127.0.0.1:\(local)", with: "http://localhost:\(page.port)")
            .replacingOccurrences(of: "127.0.0.1:\(local)", with: "localhost:\(page.port)")
    }

    /// The console as an agent reads it: one line each, oldest first.
    static func consoleText(_ lines: [PageConsoleLine]) -> String {
        guard !lines.isEmpty else { return "The page has logged nothing." }
        let time = Date.FormatStyle(date: .omitted, time: .standard).locale(Locale(identifier: "en_GB"))
        return lines.map { line in
            let level = line.level.padding(toLength: 9, withPad: " ", startingAt: 0)
            let source = line.source.isEmpty ? "" : "  (\(line.source))"
            return "\(line.time.formatted(time)) \(level) \(line.text)\(source)"
        }.joined(separator: "\n")
    }

    /// What a script's error says: PageAgent.js's message, without WebKit's wrapping.
    static func message(of error: any Error) -> String {
        let error = error as NSError
        if let message = error.userInfo["WKJavaScriptExceptionMessage"] as? String {
            return message.hasPrefix("Error: ") ? String(message.dropFirst("Error: ".count)) : message
        }
        return error.localizedDescription
    }
}
