//
//  @file        BrowserPageTests.swift
//  @description The page pane as a browser (Docs/design/05-WINDOWS.md §2, Kennt 2026-10-27): what the address field
//               makes of what is typed, and the engine it searches with (Google until another is chosen), where a
//               page's navigations go — the web stays in the pane, a loopback address is the page's host's, its own
//               port over its forward (a login coming back to the dev server) — a page of the web opened beside the
//               pane in use and saved and restored as one, Open Location, and another port of the host opened in the
//               page's place; and its own port under another loopback name loaded again at the name it is at, so a
//               login comes back with its cookies (2026-11-02).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-11-02
//
//  The core is not started: a forward's state is given to ForwardsModel as the core would say it.
//

import Foundation
import Hosts
import Layout
import SDCoreBridge
import Testing
import WebKit
@testable import sdTerm

@MainActor
struct BrowserPageTests {
    private static let box = SCDestination.with { $0.host = "100.88.12.4"; $0.user = "stan" }

    /// What a window needs of the app, with nothing started.
    private final class Services: WindowServices {
        let session = TerminalSession()
        let connect: ConnectModel
        let pages: WebPages
        let forwards: ForwardsModel
        private let store: URL

        init() {
            store = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
            connect = ConnectModel(store: HostBookStore(url: store))
            forwards = ForwardsModel(session: session, connect: connect)
            pages = WebPages(forwards: forwards, connect: connect) { _ in .nonPersistent() }
        }

        deinit { try? FileManager.default.removeItem(at: store) }

        func paneSeen(_ handle: TerminalHandle) {}
        func changed() {}

        /// The forward held for `page` runs at `port` here.
        func forwardRuns(for page: sdTerm.WebPage, at port: Int) throws {
            let forward = try #require(forwards.forward(heldBy: page.id))
            session.onForward?(SCForward.with {
                $0.forwardID = forward.id
                $0.state = .running
                $0.localPort = UInt32(port)
            })
        }
    }

    @Test func theAddressFieldTakesAnAddressOrWordsToSearchFor() {
        #expect(WebPage.typedURL("https://github.com/kennss", search: .google)?.absoluteString == "https://github.com/kennss")
        #expect(WebPage.typedURL("  calidalab.ai/specta ", search: .google)?.absoluteString == "https://calidalab.ai/specta")
        #expect(WebPage.typedURL("nas.local:5000", search: .google)?.absoluteString == "https://nas.local:5000")
        #expect(WebPage.typedURL("localhost:3000/login", search: .google)?.absoluteString == "http://localhost:3000/login")
        #expect(WebPage.typedURL("127.0.0.1:8188", search: .google)?.absoluteString == "http://127.0.0.1:8188")
        let search = WebPage.typedURL("swiftui focus state", search: .google)
        #expect(search?.host() == "www.google.com" && search?.query()?.contains("swiftui") == true)
        #expect(WebPage.typedURL("   ", search: .google) == nil)
    }

    /// Words go to the engine chosen in Settings ▸ Shell, each at its own results page; an address goes where it says
    /// whatever the engine.
    @Test func wordsAreSearchedWithTheEngineChosen() {
        for (engine, host) in [(SearchEngine.google, "www.google.com"), (.duckDuckGo, "duckduckgo.com"),
                               (.bing, "www.bing.com"), (.ecosia, "www.ecosia.org")] {
            let url = WebPage.typedURL("swiftui focus state", search: engine)
            #expect(url?.host() == host, "\(engine)")
            #expect(URLComponents(url: url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "q" })?.value == "swiftui focus state", "\(engine)")
            #expect(WebPage.typedURL("calidalab.ai", search: engine)?.absoluteString == "https://calidalab.ai")
        }
    }

    /// Google until another is chosen, and the choice is kept on the device.
    @MainActor @Test func googleIsTheEngineUntilAnotherIsChosen() throws {
        let suite = "BrowserPageTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TerminalSettingsStore(defaults: defaults)
        #expect(store.searchEngine == .google)
        store.searchEngine = .duckDuckGo
        #expect(TerminalSettingsStore(defaults: defaults).searchEngine == .duckDuckGo)
    }

    /// A page of a port stays in the pane wherever it goes — a login at another site included — and a loopback address
    /// is its host's: its own port, as the login sends it back (`http://localhost:3000/callback`), loads over its
    /// forward; another port opens in its place. Before 2026-10-27 every other address left for the system's browser.
    @Test func aPortPagesNavigationsStayAndItsLoopbackIsItsHosts() throws {
        let services = Services()
        let page = services.pages.open(on: Self.box, port: 3000, path: "/")
        try services.forwardRuns(for: page, at: 3001)
        #expect(page.route(URL(string: "http://127.0.0.1:3001/app")!) == .stay)
        #expect(page.route(URL(string: "https://accounts.google.com/o/oauth2/auth?client=x")!) == .stay)
        #expect(page.route(URL(string: "http://localhost:3000/callback?code=1")!) == .ownPort("/callback?code=1"))
        #expect(page.route(URL(string: "http://localhost:9000/")!) == .otherPort(LocalPage(URL(string: "http://localhost:9000/")!)!))
        #expect(page.route(URL(string: "mailto:kennt@example.com")!) == .outside)
        #expect(page.route(URL(string: "about:blank")!) == .stay)
        #expect(page.isOnItsPort && page.addressText == "http://localhost:3000/")
    }

    /// The page's own port under another loopback name is loaded again at the name the page is at: cookies are kept by
    /// name, and `localhost` and `127.0.0.1` are two sites. On the iPad (Kennt, 2026-11-02) the forward of 3000 got 3000
    /// here, so the login sent back to `http://localhost:3000/callback` counted as the page itself, stayed at
    /// `localhost`, and reached the dev server without the cookie it had set at `127.0.0.1`.
    @Test func itsOwnPortUnderAnotherNameIsLoadedAtItsName() throws {
        let services = Services()
        let page = services.pages.open(on: Self.box, port: 3000, path: "/")
        try services.forwardRuns(for: page, at: 3000)
        #expect(page.route(URL(string: "http://127.0.0.1:3000/app")!) == .stay)
        #expect(page.route(URL(string: "http://localhost:3000/callback?code=1")!) == .ownPort("/callback?code=1"))
        #expect(page.urlHere?.host() == "127.0.0.1")

        // Its forward at another port: that port under `localhost` is still the page itself.
        let other = services.pages.open(on: Self.box, port: 8188, path: "/")
        try services.forwardRuns(for: other, at: 52001)
        #expect(other.route(URL(string: "http://127.0.0.1:52001/lab")!) == .stay)
        #expect(other.route(URL(string: "http://localhost:52001/lab")!) == .ownPort("/lab"))
    }

    /// A page of the web holds no forward, keeps the web's website data, and its loopback addresses are the host of the
    /// shell it opened beside; it is saved as the address it was at, and comes back as one.
    @Test func aPageOfTheWebIsNoPortsAndComesBackAsItWas() throws {
        let services = Services()
        let page = services.pages.openWeb(URL(string: "https://example.invalid/docs")!, near: Self.box)
        #expect(page.isWeb && !page.isOnItsPort && services.forwards.forwards.isEmpty)
        #expect(page.addressText == "https://example.invalid/docs")
        #expect(page.route(URL(string: "https://example.invalid/more")!) == .stay)
        #expect(page.route(URL(string: "http://localhost:3000/")!) == .otherPort(LocalPage(URL(string: "http://localhost:3000/")!)!))
        let saved = page.saved
        #expect(saved.web == "https://example.invalid/docs" && saved.host?.host == Self.box.host)

        let back = services.pages.restore(try JSONDecoder().decode(SavedPage.self, from: JSONEncoder().encode(saved)))
        #expect(back.isWeb && back.url?.absoluteString == "https://example.invalid/docs" && back.destination?.host == Self.box.host)
        // A layout saved before pages of the web reads as a page of a port.
        let old = try JSONDecoder().decode(SavedPage.self, from: Data(#"{"id":"p","port":8188,"path":"/lab"}"#.utf8))
        #expect(old.web == nil && !services.pages.restore(old).isWeb)
    }

    /// The globe's Web Page, and Open Location with a shell in use, open a blank page of the web beside the pane in
    /// use, its address field ready; Open Location on a page takes its address field.
    @Test func aPageOfTheWebOpensBesideThePaneInUse() throws {
        let services = Services()
        let model = WindowModel(id: "test", services: services)
        model.add(WindowTab(shell: TerminalHandle(id: 1, destination: Self.box)))
        let tab = try #require(model.currentTab)
        let page = try #require(model.openWeb())
        #expect(tab.tab.tree.leaves == [.terminal(1), .page(page.id)] && tab.tab.focus == .page(page.id))
        #expect(page.isWeb && page.wantsAddress && page.destination?.host == Self.box.host)
        page.wantsAddress = false
        model.openLocation()
        #expect(page.wantsAddress && tab.tab.pages.count == 1)
        model.showsHosts = true
        #expect(!model.canOpenWeb && model.openWeb() == nil)
    }

    /// A loopback address of another port, typed or followed in a page, opens that port of the page's host in the
    /// page's place, the page let go.
    @Test func anotherPortOpensInThePagesPlace() throws {
        let services = Services()
        let model = WindowModel(id: "test", services: services)
        model.add(WindowTab(shell: TerminalHandle(id: 1, destination: Self.box)))
        let tab = try #require(model.currentTab)
        let web = try #require(model.openWeb())
        model.openPort(LocalPage(URL(string: "http://localhost:8188/lab")!)!, inPlaceOf: web)
        let port = try #require(tab.tab.page(port: 8188, hostKey: ConnectModel.key(Self.box)))
        #expect(tab.tab.tree.leaves == [.terminal(1), .page(port.id)] && tab.tab.pages[web.id] == nil)
        #expect(!port.isWeb && port.path == "/lab" && tab.tab.focus == .page(port.id))
        #expect(services.forwards.forward(heldBy: port.id) != nil)
    }
}
