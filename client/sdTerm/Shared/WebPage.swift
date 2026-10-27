//
//  @file        WebPage.swift
//  @description A page beside a shell (Docs/DESIGN.md §6.1.1): a port of a host, or of this device, shown in a pane of
//               the shell's tab — the web view, where it is on its host, what keeps it from showing — and the app's
//               pages (`WebPages`), which hold their forwards and keep each host's website data apart.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-27
//
//  A page of a host is loaded at the forward of its port here (`127.0.0.1:<local>`), which `WebPages` holds for it
//  (ForwardsModel.hold) and follows: when the forward runs, the page loads; when its port here changes (the iPad
//  started it again after the app came back), the page loads again at the path it showed. A page of this device loads
//  at `localhost:<port>`, as printed: a server on the Mac may listen on ::1 only.
//
//  The page stays on its host: a link in it to another address opens in the system's browser, and a window it opens
//  (`target="_blank"`) opens in the same view. Alerts, confirmations and prompts are the platform's; on the Mac a file
//  to upload is picked in an open panel (iOS's web view shows its own picker); downloads go where a file dropped on a
//  pane goes (DeviceFiles.downloads).
//
//  `LocalPage` tells a link to a machine's own loopback (`http://localhost:8188/lab`) from the web's.
//
//  What the page logs is kept (`console`, the last `PageConsoleLine.kept`), from PageConsole.js put in the page at its
//  start and posting to the `sdtermConsole` handler, for an agent to read (DESIGN.md §6.1.2, PageAgents.swift); `agent`
//  names the agent using the page now, said in its bar. The handler holds the page weakly: the web view's configuration
//  holds the handler for as long as the view lives.
//
//  A page an agent has used (`agentUsed`, for as long as it is open) asks before it saves a download (`askToSave`): the
//  agent reads what the page says, and a page can tell it to fetch a file (DESIGN.md §6.1.2). Asking only while the
//  agent is named in the bar would not do — a command can set a download off later. The user stops agents on the page
//  from its bar (`agentsStopped`): their commands to it are refused until the user lets them back.
//

import CryptoKit
import Foundation
import Layout
import Observation
import SDCoreBridge
import WebKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// An http address on a machine's own loopback: its port and the path, query and fragment after it.
struct LocalPage: Equatable {
    let port: Int
    let path: String

    /// The loopback names a program prints for itself.
    static let hosts: Set<String> = ["localhost", "127.0.0.1", "0.0.0.0", "::1", "[::1]"]

    /// nil for any address but an http one on loopback.
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "http", let host = url.host(percentEncoded: false)?.lowercased(),
              Self.hosts.contains(host) else { return nil }
        port = url.port ?? 80
        path = Self.path(of: url)
    }

    /// The path, query and fragment of `url`, "/" for none.
    static func path(of url: URL) -> String {
        var path = url.path(percentEncoded: true)
        if path.isEmpty { path = "/" }
        if let query = url.query(percentEncoded: true) { path += "?" + query }
        if let fragment = url.fragment(percentEncoded: true) { path += "#" + fragment }
        return path
    }
}

/// One page beside a shell.
@MainActor @Observable
final class WebPage: NSObject {
    let id: UInt64
    /// Names the pane in the saved layout (SavedPage.id).
    let savedID: String
    /// The host whose port it shows (without a keeper); nil: this device's own.
    let destination: SCDestination?
    /// The host as the user names it ("GPU Box"), or this device ("This Mac").
    let hostName: String
    /// The port there.
    let port: Int
    /// The path, query and fragment shown, as on the host.
    private(set) var path: String
    private(set) var title = ""
    private(set) var isLoading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    /// The port here: the forward's, or `port` itself for this device; nil until the forward runs.
    private(set) var localPort: Int?
    /// What keeps the page from showing (the forward failed or stopped, the page did not load); empty: nothing.
    var problem = ""
    /// The last download, said in the bar ("Saved report.csv to Downloads").
    private(set) var downloaded = ""
    /// What the page logged and threw, oldest first, the last `PageConsoleLine.kept`.
    private(set) var console: [PageConsoleLine] = []
    /// The agent using the page now ("Claude Code"), said in its bar; empty: none.
    var agent = ""
    /// An agent used the page since it opened: what it downloads is asked about before it is saved.
    var agentUsed = false
    /// The user stopped agents on the page, from its bar: their commands to it are refused until they are let back.
    var agentsStopped = false
    /// Asks whether to save the download named so, on a page an agent used; true: save. Nil asks the user over the page
    /// (PageDialog); tests answer for them.
    @ObservationIgnored var askToSave: ((String) async -> Bool)?

    @ObservationIgnored let webView: PageWebView
    /// The page took the keyboard (a click or tap in it).
    @ObservationIgnored var tookFocus: () -> Void = {}
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// Each download in progress and where it goes.
    @ObservationIgnored private var downloads: [ObjectIdentifier: URL] = [:]

    init(id: UInt64, savedID: String, destination: SCDestination?, hostName: String, port: Int, path: String,
         store: WKWebsiteDataStore) {
        self.id = id
        self.savedID = savedID
        self.destination = destination
        self.hostName = hostName
        self.port = port
        self.path = path.isEmpty ? "/" : path
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let logs = ConsoleHandler()
        configuration.userContentController.addUserScript(WKUserScript(source: PageScripts.console,
                                                                       injectionTime: .atDocumentStart,
                                                                       forMainFrameOnly: false))
        configuration.userContentController.add(logs, name: ConsoleHandler.name)
        // An agent's commands, in a world of their own, ready before the first command (PageAgents.runScript).
        configuration.userContentController.addUserScript(WKUserScript(source: PageScripts.agent,
                                                                       injectionTime: .atDocumentEnd,
                                                                       forMainFrameOnly: true,
                                                                       in: PageAgents.agentWorld))
        #if os(iOS)
        configuration.allowsInlineMediaPlayback = true
        #endif
        webView = PageWebView(frame: .zero, configuration: configuration)
        super.init()
        logs.page = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        // A page of the user's own server is theirs to inspect (Safari's Web Inspector).
        webView.isInspectable = true
        webView.tookFocus = { [weak self] in self?.tookFocus() }
        observe()
    }

    /// The loopback name the page is loaded at here.
    var here: String { destination == nil ? "localhost" : "127.0.0.1" }

    /// "GPU Box :8188 /lab".
    var address: String { "\(hostName) :\(port) \(path)" }

    /// The page as the layout saves it.
    var saved: SavedPage {
        SavedPage(id: savedID, host: destination.map(SavedDestination.init), port: port, path: path)
    }

    /// The page at its path here, once its port here is known.
    var urlHere: URL? {
        guard let localPort else { return nil }
        return URL(string: "http://\(here):\(localPort)\(path)")
    }

    /// The port here is known (the forward runs): the page loads there, again when the port changed.
    func arrived(at localPort: Int) {
        let moved = self.localPort != localPort
        self.localPort = localPort
        if moved || webView.url == nil {
            problem = ""
            loadHere()
        }
    }

    /// The forward the page needs failed or stopped.
    func lost(_ why: String) {
        problem = why
    }

    /// Loads the page at its path here again (Try Again).
    func loadHere() {
        guard let url = urlHere else { return }
        problem = ""
        webView.load(URLRequest(url: url))
    }

    /// Opens `path` of the same port: a link the shell printed again.
    func go(to path: String) {
        self.path = path.isEmpty ? "/" : path
        loadHere()
    }

    func reload() {
        if webView.url == nil { loadHere() } else { webView.reload() }
    }

    func stopLoading() { webView.stopLoading() }
    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    /// A line the page logged.
    func logged(_ line: PageConsoleLine) {
        console.append(line)
        if console.count > PageConsoleLine.kept { console.removeFirst(console.count - PageConsoleLine.kept) }
    }

    func clearConsole() { console.removeAll() }

    /// Whether `url` is this page's port here: what stays in the pane.
    func isHere(_ url: URL) -> Bool {
        guard let host = url.host(percentEncoded: false)?.lowercased(), LocalPage.hosts.contains(host) else { return false }
        return url.port == localPort
    }

    // MARK: Following the web view

    private func observe() {
        observations = [
            webView.observe(\.title) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.title = view.title ?? "" }
            },
            webView.observe(\.isLoading) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.isLoading = view.isLoading }
            },
            webView.observe(\.canGoBack) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoBack = view.canGoBack }
            },
            webView.observe(\.canGoForward) { [weak self] view, _ in
                MainActor.assumeIsolated { self?.canGoForward = view.canGoForward }
            },
            webView.observe(\.url) { [weak self] view, _ in
                MainActor.assumeIsolated {
                    guard let self, let url = view.url, self.isHere(url) else { return }
                    self.path = LocalPage.path(of: url)
                }
            },
        ]
    }

    /// Opens an address of the web at large in the system's browser.
    static func openOutside(_ url: URL) {
        #if os(macOS)
        NSWorkspace.shared.open(url)
        #else
        UIApplication.shared.open(url)
        #endif
    }

    // MARK: Downloads

    /// Where a download named `name` goes: this device's Downloads, under a name not taken there ("report 2.csv").
    static func destination(for name: String, in folder: URL = DeviceFiles.downloads) -> URL {
        let safe = (name as NSString).lastPathComponent.isEmpty ? "Download" : (name as NSString).lastPathComponent
        let base = (safe as NSString).deletingPathExtension, ext = (safe as NSString).pathExtension
        var url = folder.appendingPathComponent(safe)
        var number = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            number += 1
        }
        return url
    }
}

// MARK: - Navigation

extension WebPage: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async
        -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload { return .download }
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else { return .allow }
        // A link to another address leaves for the system's browser; the page stays on its host.
        if navigationAction.navigationType == .linkActivated, navigationAction.targetFrame?.isMainFrame != false,
           !isHere(url) {
            Self.openOutside(url)
            return .cancel
        }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async
        -> WKNavigationResponsePolicy {
        if !navigationResponse.canShowMIMEType { return .download }
        if let response = navigationResponse.response as? HTTPURLResponse,
           let disposition = response.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        return .allow
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        problem = ""
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: any Error) {
        failed(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: any Error) {
        failed(error)
    }

    /// A load that failed says why, unless it was cancelled or turned into a download.
    private func failed(_ error: any Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        // WebKitErrorFrameLoadInterruptedByPolicyChange: the response became a download.
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        problem = error.localizedDescription
    }
}

// MARK: - Windows, dialogs, uploads

extension WebPage: WKUIDelegate {
    /// A window the page opens: in this view when it is the page's own port, else in the system's browser.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            if isHere(url) { webView.load(navigationAction.request) } else { Self.openOutside(url) }
        }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async {
        _ = await PageDialog.ask(message, on: webView, buttons: ["OK"])
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await PageDialog.ask(message, on: webView, buttons: ["OK", "Cancel"]) == 0
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
                 initiatedByFrame frame: WKFrameInfo) async -> String? {
        await PageDialog.text(prompt, defaultText: defaultText ?? "", on: webView)
    }

    #if os(macOS)
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        guard let window = webView.window else { return panel.runModal() == .OK ? panel.urls : nil }
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }
    #endif
}

// MARK: - Downloads

extension WebPage: WKDownloadDelegate {
    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping @MainActor @Sendable (URL?) -> Void) {
        guard agentUsed else {
            completionHandler(destination(of: download, named: suggestedFilename))
            return
        }
        Task { @MainActor in
            let save = if let askToSave { await askToSave(suggestedFilename) } else { await askUserToSave(suggestedFilename) }
            guard save else {
                downloaded = "\(suggestedFilename) was not saved"
                completionHandler(nil)
                return
            }
            completionHandler(destination(of: download, named: suggestedFilename))
        }
    }

    /// Where `download` is saved, kept for its end, said in the bar.
    private func destination(of download: WKDownload, named name: String) -> URL {
        let url = Self.destination(for: name)
        downloads[ObjectIdentifier(download)] = url
        downloaded = "Downloading \(url.lastPathComponent)…"
        return url
    }

    /// Asks the user, over the page, whether to save a download of a page an agent used.
    private func askUserToSave(_ name: String) async -> Bool {
        let message = "Save “\(name)” to \(DeviceFiles.name)? An agent has used this page, so what it downloads is "
            + "asked about first: the page, not you, may have asked for it."
        return await PageDialog.ask(message, on: webView, buttons: ["Save", "Don't Save"]) == 0
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        downloaded = "Saved \(url.lastPathComponent) to Downloads"
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        // One not saved because the user said so was said so already.
        guard let url = downloads.removeValue(forKey: ObjectIdentifier(download)) else { return }
        downloaded = "\(url.lastPathComponent) was not saved: \(error.localizedDescription)"
    }
}

/// A line a page logged, or an error it threw (PageConsole.js).
struct PageConsoleLine: Equatable {
    /// How many a page keeps.
    static let kept = 500

    /// log, info, warn, error, debug, or exception.
    let level: String
    let text: String
    /// Where it came from ("app.js:12:4"); empty: not said.
    let source: String
    let time: Date
}

/// Takes the lines PageConsole.js posts, for the page it was made for.
private final class ConsoleHandler: NSObject, WKScriptMessageHandler {
    static let name = "sdtermConsole"
    weak var page: WebPage?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        let millis = (body["time"] as? NSNumber)?.doubleValue
        let line = PageConsoleLine(level: body["level"] as? String ?? "log", text: body["text"] as? String ?? "",
                                   source: body["source"] as? String ?? "",
                                   time: millis.map { Date(timeIntervalSince1970: $0 / 1000) } ?? Date())
        MainActor.assumeIsolated { page?.logged(line) }
    }
}

/// The scripts the app puts in pages, from its bundle (DESIGN.md §6.1.2).
enum PageScripts {
    /// PageConsole.js: keeps what the page logs, in the page's own world.
    static let console = load("PageConsole")
    /// PageAgent.js: an agent's commands, in a world of its own.
    static let agent = load("PageAgent")

    private static func load(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "js"),
              let text = try? String(contentsOf: url, encoding: .utf8) else {
            assertionFailure("\(name).js is not in the app's bundle")
            return ""
        }
        return text
    }
}

/// The web view of a page: it says when it takes the keyboard, so its pane becomes the one in use.
final class PageWebView: WKWebView {
    var tookFocus: () -> Void = {}

    #if os(macOS)
    override func becomeFirstResponder() -> Bool {
        let took = super.becomeFirstResponder()
        if took { tookFocus() }
        return took
    }
    #else
    override init(frame: CGRect, configuration: WKWebViewConfiguration) {
        super.init(frame: frame, configuration: configuration)
        // The web view's content, not the view, takes the keyboard on iOS: a tap anywhere in it says so.
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        addGestureRecognizer(tap)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    @objc private func tapped() { tookFocus() }
    #endif
}

#if os(iOS)
extension PageWebView: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}
#endif

/// A page's alerts, confirmations and prompts, asked as the platform asks them.
@MainActor
enum PageDialog {
    /// Shows `message` with `buttons`; the index of the one chosen.
    static func ask(_ message: String, on view: WKWebView, buttons: [String]) async -> Int {
        #if os(macOS)
        let alert = NSAlert()
        alert.messageText = message
        for title in buttons { alert.addButton(withTitle: title) }
        let response = if let window = view.window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        return response.rawValue - NSApplication.ModalResponse.alertFirstButtonReturn.rawValue
        #else
        return await withCheckedContinuation { done in
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            for (index, title) in buttons.enumerated() {
                alert.addAction(UIAlertAction(title: title, style: index == 1 ? .cancel : .default) { _ in
                    done.resume(returning: index)
                })
            }
            guard let presenter = presenter(of: view) else {
                done.resume(returning: buttons.count - 1)
                return
            }
            presenter.present(alert, animated: true)
        }
        #endif
    }

    /// Asks for a line of text; nil when cancelled.
    static func text(_ prompt: String, defaultText: String, on view: WKWebView) async -> String? {
        #if os(macOS)
        let alert = NSAlert()
        alert.messageText = prompt
        let field = NSTextField(string: defaultText)
        field.frame = NSRect(x: 0, y: 0, width: 260, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        let response = if let window = view.window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        return response == .alertFirstButtonReturn ? field.stringValue : nil
        #else
        return await withCheckedContinuation { done in
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: "OK", style: .default) { [weak alert] _ in
                done.resume(returning: alert?.textFields?.first?.text ?? "")
            })
            alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in done.resume(returning: nil) })
            guard let presenter = presenter(of: view) else {
                done.resume(returning: nil)
                return
            }
            presenter.present(alert, animated: true)
        }
        #endif
    }

    #if os(iOS)
    /// The controller in front of the view's window, to present over.
    private static func presenter(of view: UIView) -> UIViewController? {
        var top = view.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }
    #endif
}

/// The app's pages beside shells: each holds the forward of its host's port and loads when it runs, and each host's
/// pages keep their website data apart.
@MainActor
final class WebPages {
    private let forwards: ForwardsModel
    private let connect: ConnectModel
    private var pages: [UInt64: WebPage] = [:]
    private var nextID: UInt64 = 1
    /// The website data of the pages of a host by its name (`storeName`): the app's are kept on disk, a test's not.
    private let store: (String) -> WKWebsiteDataStore

    init(forwards: ForwardsModel, connect: ConnectModel,
         store: @escaping (String) -> WKWebsiteDataStore = { WKWebsiteDataStore(forIdentifier: WebPages.storeID($0)) }) {
        self.forwards = forwards
        self.connect = connect
        self.store = store
        forwards.onChange = { [weak self] in self?.follow() }
    }

    /// A page of `port` on `destination`'s host (nil: this device) at `path`, its forward held.
    func open(on destination: SCDestination?, port: Int, path: String, savedID: String = UUID().uuidString) -> WebPage {
        var plain = destination
        plain?.keeper = false
        let name = plain.map { connect.savedHost($0)?.title ?? ConnectModel.key($0) } ?? DeviceFiles.name
        let page = WebPage(id: nextID, savedID: savedID, destination: plain, hostName: name, port: port, path: path,
                           store: store(storeName(plain)))
        nextID += 1
        if let plain {
            forwards.hold(plain, remotePort: port, for: page.id)
            update(page)
        } else {
            page.arrived(at: port)
        }
        pages[page.id] = page
        return page
    }

    /// A saved page, opened again.
    func restore(_ saved: SavedPage) -> WebPage {
        open(on: saved.host.map(SCDestination.init), port: saved.port, path: saved.path, savedID: saved.id)
    }

    /// The page's pane closed: its forward is let go.
    func close(_ page: WebPage) {
        guard pages.removeValue(forKey: page.id) != nil else { return }
        page.webView.stopLoading()
        if page.destination != nil { forwards.release(page.id) }
    }

    /// Try Again: the forward held again (a failed or stopped one starts anew), and the page loaded.
    func retry(_ page: WebPage) {
        if let destination = page.destination {
            forwards.hold(destination, remotePort: page.port, for: page.id)
            update(page)
        }
        page.loadHere()
    }

    /// Keeps every page at its forward: loaded when it runs, told when it failed or stopped.
    private func follow() {
        for page in pages.values { update(page) }
    }

    private func update(_ page: WebPage) {
        guard page.destination != nil else { return }
        guard let forward = forwards.forward(heldBy: page.id) else {
            page.lost("The forward of port \(page.port) stopped.")
            return
        }
        switch forward.state {
        case .running: page.arrived(at: forward.localPort)
        case .failed: page.lost(forward.error.isEmpty ? "Port \(page.port) could not be opened here." : forward.error)
        case .starting: page.problem = ""
        }
    }

    /// The name of a host's pages' website data (DESIGN.md §6.1.1): every forwarded page is 127.0.0.1 here, so one
    /// store would give one host's login to another's page at the same port. A saved host's is named after it, else
    /// after the address connected to; this device's pages have their own.
    private func storeName(_ destination: SCDestination?) -> String {
        destination.map { connect.savedHost($0)?.id.uuidString ?? ConnectModel.key($0) } ?? "this-device"
    }

    /// A UUID that stays the same for `name` (a name-based UUID, version 5 in form, from SHA-256).
    static func storeID(_ name: String) -> UUID {
        var bytes = Array(SHA256.hash(data: Data(("sdterm.pages." + name).utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}
