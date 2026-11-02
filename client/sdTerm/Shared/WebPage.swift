//
//  @file        WebPage.swift
//  @description A page beside a shell (Docs/design/05-WINDOWS.md §2): a port of a host, or of this device, or the web
//               at large, shown in a pane of the shell's tab — the web view, where it is, what keeps it from showing —
//               and the app's pages (`WebPages`), which hold their forwards and keep each host's website data apart.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-11-02
//
//  A page of a host is loaded at the forward of its port here (`127.0.0.1:<local>`), which `WebPages` holds for it
//  (ForwardsModel.hold) and follows: when the forward runs, the page loads; when its port here changes (the iPad
//  started it again after the app came back), the page loads again at the path it showed. A page of this device loads
//  at `localhost:<port>`, as printed: a server on the Mac may listen on ::1 only.
//
//  The page is always at that one name (`here`). An address of its own port under another loopback name is loaded again
//  at `here`, never left as it is: a browser keeps cookies by name, and `localhost` and `127.0.0.1` are two sites to it.
//  A login sent back to `http://localhost:3000/callback` on an iPad whose forward of 3000 happened to get 3000 here
//  stayed at `localhost` and arrived without the cookie the dev server set at `127.0.0.1`, so the login failed (Kennt,
//  2026-11-02; the simulator, whose forward got another port, rerouted it and passed).
//
//  The pane is a browser (Kennt, 2026-10-27): a page goes wherever its links, redirects and the address typed take it —
//  a login at another site that comes back to the dev server, the server deployed, its documents — and a window it
//  opens (`target="_blank"`) opens in the same view (`route`). A loopback address means the host of the shell the page
//  is beside, as a link printed by that shell does: its own port goes to its path over its forward, another port opens
//  that host's port in the pane's place (`onLocal`). Until then a link to another address left for the system's
//  browser, and on the iPad the shell and the page could not be used together. An address of another scheme
//  (`mailto:`) goes to the system. Alerts, confirmations and prompts are the platform's; on the Mac a file to upload is
//  picked in an open panel (iOS's web view shows its own picker); downloads go where a file dropped on a pane goes
//  (DeviceFiles.downloads).
//
//  A page is of a port (`port`, its shell's host's or this device's) or of the web (`isWeb`, from an address typed or a
//  link of the web): a web page keeps its website data in a store of the web's own, apart from every host's, and holds
//  no forward. Its `destination` is the host of the shell it opened beside, which its loopback addresses mean.
//
//  `LocalPage` tells a link to a machine's own loopback (`http://localhost:8188/lab`) from the web's.
//
//  What the page logs is kept (`console`, the last `PageConsoleLine.kept`), from PageConsole.js put in the page at its
//  start and posting to the `sdtermConsole` handler, for an agent to read (05-WINDOWS.md §3, PageAgents.swift); `agent`
//  names the agent using the page now, said in its bar. The handler holds the page weakly: the web view's configuration
//  holds the handler for as long as the view lives.
//
//  A page an agent has used (`agentUsed`, for as long as it is open) asks before it saves a download (`askToSave`): the
//  agent reads what the page says, and a page can tell it to fetch a file (05-WINDOWS.md §3). Asking only while the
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

    /// nil for any address but an http one on loopback, and for port 0, which is none: a page of port 0 was opened
    /// beside a shell from a load of 127.0.0.1:0 (ForwardsModel's header, 2026-11-02).
    init?(_ url: URL) {
        guard url.scheme?.lowercased() == "http", let host = url.host(percentEncoded: false)?.lowercased(),
              Self.hosts.contains(host) else { return nil }
        let port = url.port ?? 80
        guard (1...65535).contains(port) else { return nil }
        self.port = port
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
    /// A page of the web at large, not of a port: no forward, the web's own website data.
    let isWeb: Bool
    /// The host whose port it shows (without a keeper) — for a web page, the host of the shell it opened beside, which
    /// its loopback addresses mean; nil: this device's own.
    let destination: SCDestination?
    /// The host as the user names it ("GPU Box"), or this device ("This Mac").
    let hostName: String
    /// The port there; 0 for a web page.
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
    /// The last download, said in the bar ("Saved report.csv to Downloads"; DeviceFiles.downloadsName).
    private(set) var downloaded = ""
    /// What the page logged and threw, oldest first, the last `PageConsoleLine.kept`.
    private(set) var console: [PageConsoleLine] = []
    /// The agent using the page now ("Claude Code"), said in its bar; empty: none.
    var agent = ""
    /// An agent used the page since it opened: what it downloads is asked about before it is saved.
    var agentUsed = false
    /// The user stopped agents on the page, from its bar: their commands to it are refused until they are let back.
    var agentsStopped = false
    /// The address the page is at now; nil before it loaded anything.
    private(set) var url: URL?
    /// The address field wants the keyboard (a new web page, Command-L), until the bar takes it.
    var wantsAddress = false
    /// A loopback address of another port the page went to: the window opens that port of the page's host in the
    /// pane's place.
    @ObservationIgnored var onLocal: (LocalPage) -> Void = { _ in }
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
         isWeb: Bool = false, store: WKWebsiteDataStore) {
        self.id = id
        self.savedID = savedID
        self.isWeb = isWeb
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

    /// Whether the page is at its own port here, where a port page started: agents use it only there.
    var isOnItsPort: Bool { !isWeb && (url.map(isHere) ?? true) }

    /// "GPU Box :8188 /lab" on its port; else the address it is at ("https://accounts.google.com/…"), "" before any.
    var address: String {
        isOnItsPort ? "\(hostName) :\(port) \(path)" : url?.absoluteString ?? ""
    }

    /// The address as its field shows it: a port's as its host's shell prints it ("http://localhost:8188/lab").
    var addressText: String {
        isOnItsPort ? "http://localhost:\(port)\(path)" : url?.absoluteString ?? ""
    }

    /// The address to open in the system's browser: the port's here, else where the page is.
    var urlOutside: URL? { isOnItsPort ? urlHere : url }

    /// The page as the layout saves it.
    var saved: SavedPage {
        SavedPage(id: savedID, host: destination.map(SavedDestination.init), port: port, path: path,
                  web: isWeb ? url?.absoluteString ?? "" : nil)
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

    /// Loads the page at its path here again (Try Again); a web page, the address it was at.
    func loadHere() {
        guard let url = isWeb ? url : urlHere else { return }
        problem = ""
        webView.load(URLRequest(url: url))
    }

    /// Loads `url` of the web in the page.
    func load(_ url: URL) {
        problem = ""
        self.url = url
        webView.load(URLRequest(url: url))
    }

    /// The address typed in the field: a loopback one goes to the page's host (`route`), any other loads here.
    func submit(_ text: String, search: SearchEngine) {
        guard let typed = Self.typedURL(text, search: search) else { return }
        switch route(typed) {
        case .stay: load(typed)
        case .ownPort(let path): go(to: path)
        case .otherPort(let local): onLocal(local)
        case .outside: Self.openOutside(typed)
        }
    }

    /// What the address field's `text` asks for: an address as typed when it has a scheme; a loopback one, or one that
    /// looks like a name ("calidalab.ai", "nas.local:5000"), with http or https put before it; else a search with
    /// `search`, the engine the user chose (Settings ▸ Shell).
    static func typedURL(_ text: String, search: SearchEngine) -> URL? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.contains("://"), let url = URL(string: text), url.scheme != nil { return url }
        let host = text.split(separator: "/").first.map(String.init) ?? text
        let name = host.split(separator: ":").first.map(String.init)?.lowercased() ?? host
        if !text.contains(" ") {
            if LocalPage.hosts.contains(name) || name.hasPrefix("[") { return URL(string: "http://" + text) }
            if name.contains("."), let url = URL(string: "https://" + text) { return url }
        }
        return search.url(for: text)
    }

    /// Where a navigation of the page to `url` goes.
    enum Route: Equatable {
        /// It loads in the page.
        case stay
        /// The page's own port, at this path: over its forward.
        case ownPort(String)
        /// Another port of the page's host: opened in the pane's place.
        case otherPort(LocalPage)
        /// An address of another scheme, for the system.
        case outside
    }

    /// Where `url` goes from this page (see the header): its own port here stays; a loopback address is the page's
    /// host's; another address of the web stays in the pane.
    func route(_ url: URL) -> Route {
        guard let scheme = url.scheme?.lowercased() else { return .stay }
        guard scheme == "http" || scheme == "https" else {
            return ["about", "data", "blob", "javascript"].contains(scheme) ? .stay : .outside
        }
        if isHere(url) { return .stay }
        guard let local = LocalPage(url) else { return .stay }
        // Its own port here under another loopback name: loaded again at `here` (see the header).
        if !isWeb, let localPort, url.port == localPort { return .ownPort(local.path) }
        return !isWeb && local.port == port ? .ownPort(local.path) : .otherPort(local)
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

    /// Whether `url` is this page's port here, where its forward is, under the name the page is loaded at (`here`).
    func isHere(_ url: URL) -> Bool {
        guard !isWeb, url.host(percentEncoded: false)?.lowercased() == here else { return false }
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
                    guard let self, let url = view.url else { return }
                    self.url = url
                    if self.isHere(url) { self.path = LocalPage.path(of: url) }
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
        // A frame inside the page loads what it loads; the page's own address is routed (see the header).
        guard let url = navigationAction.request.url, navigationAction.targetFrame?.isMainFrame != false else {
            return .allow
        }
        switch route(url) {
        case .stay:
            return .allow
        case .ownPort(let path):
            go(to: path)
            return .cancel
        case .otherPort(let local):
            onLocal(local)
            return .cancel
        case .outside:
            Self.openOutside(url)
            return .cancel
        }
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
    /// A window the page opens: in this view, routed as a link is.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = navigationAction.request.url {
            switch route(url) {
            case .stay: webView.load(navigationAction.request)
            case .ownPort(let path): go(to: path)
            case .otherPort(let local): onLocal(local)
            case .outside: Self.openOutside(url)
            }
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
        downloaded = "Saved \(url.lastPathComponent) to \(DeviceFiles.downloadsName)"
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

/// The scripts the app puts in pages, from its bundle (05-WINDOWS.md §3).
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

/// The app's pages beside shells: each of a port holds the forward of its host's port and loads when it runs; each
/// host's pages keep their website data apart, and the web's pages theirs.
@MainActor
final class WebPages {
    private let forwards: ForwardsModel
    private let connect: ConnectModel
    private var pages: [UInt64: WebPage] = [:]
    private var nextID: UInt64 = 1
    /// The website data of the pages of a host by its name (`storeName`): the app's are kept on disk, a test's not.
    private let store: (String) -> WKWebsiteDataStore
    /// A page went to a loopback address of another port (WebPage.onLocal): the app has the window holding it open
    /// that port in its place.
    var onLocal: (WebPage, LocalPage) -> Void = { _, _ in }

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
        page.onLocal = { [weak self, weak page] local in
            if let self, let page { self.onLocal(page, local) }
        }
        if let plain {
            forwards.hold(plain, remotePort: port, for: page.id)
            update(page)
        } else {
            page.arrived(at: port)
        }
        pages[page.id] = page
        return page
    }

    /// A page of the web beside a shell of `destination`'s host (nil: this device), at `url`, or blank for an address
    /// to be typed: no forward, the web's own website data.
    func openWeb(_ url: URL?, near destination: SCDestination?, savedID: String = UUID().uuidString) -> WebPage {
        var plain = destination
        plain?.keeper = false
        let name = plain.map { connect.savedHost($0)?.title ?? ConnectModel.key($0) } ?? DeviceFiles.name
        let page = WebPage(id: nextID, savedID: savedID, destination: plain, hostName: name, port: 0, path: "",
                           isWeb: true, store: store(Self.webStore))
        nextID += 1
        page.onLocal = { [weak self, weak page] local in
            if let self, let page { self.onLocal(page, local) }
        }
        if let url { page.load(url) } else { page.wantsAddress = true }
        pages[page.id] = page
        return page
    }

    /// A saved page, opened again.
    func restore(_ saved: SavedPage) -> WebPage {
        if let web = saved.web {
            return openWeb(URL(string: web), near: saved.host.map(SCDestination.init), savedID: saved.id)
        }
        return open(on: saved.host.map(SCDestination.init), port: saved.port, path: saved.path, savedID: saved.id)
    }

    /// The page's pane closed: its forward is let go.
    func close(_ page: WebPage) {
        guard pages.removeValue(forKey: page.id) != nil else { return }
        page.webView.stopLoading()
        if !page.isWeb && page.destination != nil { forwards.release(page.id) }
    }

    /// Try Again: the forward held again (a failed or stopped one starts anew), and the page loaded.
    func retry(_ page: WebPage) {
        if !page.isWeb, let destination = page.destination {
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
        guard !page.isWeb, page.destination != nil else { return }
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

    /// The name of the web pages' website data: the web's own, apart from every host's.
    static let webStore = "web"

    /// The name of a host's pages' website data (05-WINDOWS.md §2): every forwarded page is 127.0.0.1 here, so one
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

/// The engine a page's address field searches with when what is typed is not an address (Settings ▸ Shell): Google by
/// default, as the system's browsers have it, and the others Safari offers but Yahoo (Kennt, 2026-10-29; the security
/// page names it among the places SpectaShell reaches, so it is the user's to choose).
enum SearchEngine: String, CaseIterable, Identifiable {
    case google, duckDuckGo, bing, ecosia

    static let key = "web.searchEngine"
    static let `default` = SearchEngine.google

    var id: String { rawValue }

    var name: String {
        switch self {
        case .google: "Google"
        case .duckDuckGo: "DuckDuckGo"
        case .bing: "Bing"
        case .ecosia: "Ecosia"
        }
    }

    /// The engine's results for `query`.
    func url(for query: String) -> URL? {
        var search = switch self {
        case .google: URLComponents(string: "https://www.google.com/search")!
        case .duckDuckGo: URLComponents(string: "https://duckduckgo.com/")!
        case .bing: URLComponents(string: "https://www.bing.com/search")!
        case .ecosia: URLComponents(string: "https://www.ecosia.org/search")!
        }
        search.queryItems = [URLQueryItem(name: "q", value: query)]
        return search.url
    }
}
