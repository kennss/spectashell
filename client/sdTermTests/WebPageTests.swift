//
//  @file        WebPageTests.swift
//  @description Pages beside a shell (Docs/design/05-WINDOWS.md §2): which links open one (LocalPage), the tab's rules
//               with a page in it (TabModel: the tab stays its shells', closes with the last of them), a page holding
//               its forward and letting it go (ForwardsModel, WebPages), downloads named without taking a name, and
//               each host's website data kept apart.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  The core is not started here: what it would say of a forward is given to ForwardsModel as it would come
//  (TerminalSession.onForward), and what the app asks of it goes nowhere.
//

import Foundation
import Hosts
import Layout
import SDCoreBridge
import Testing
import WebKit
@testable import sdTerm

@MainActor
struct WebPageTests {
    private static let box = SCDestination.with { $0.host = "100.88.12.4"; $0.user = "stan" }

    @Test func aLinkToTheMachinesOwnLoopbackOpensBesideAndOthersDoNot() throws {
        let page = try #require(LocalPage(URL(string: "http://localhost:8188/lab/tree?token=ab#top")!))
        #expect(page == LocalPage(URL(string: "http://127.0.0.1:8188/lab/tree?token=ab#top")!))
        #expect(page.port == 8188 && page.path == "/lab/tree?token=ab#top")
        #expect(LocalPage(URL(string: "http://0.0.0.0:6006")!)?.path == "/")
        #expect(LocalPage(URL(string: "http://[::1]:5173/")!)?.port == 5173)
        #expect(LocalPage(URL(string: "http://LOCALHOST/")!)?.port == 80)
        // The web at large, and what the pane cannot show over a plain forward, stay the browser's.
        #expect(LocalPage(URL(string: "https://localhost:8443/")!) == nil)
        #expect(LocalPage(URL(string: "http://example.com:8188/")!) == nil)
        #expect(LocalPage(URL(string: "http://192.168.1.4:8188/")!) == nil)
    }

    @Test func theTabStaysItsShellsAndClosesWithTheLast() {
        let tree = PaneTree<PaneID>.split(axis: .horizontal, children: [.leaf(.terminal(1)), .leaf(.page(1))],
                                          fractions: [0.5, 0.5])
        let tab = TabModel(tree: tree, focus: .terminal(1))
        tab.requestFocus(.page(1))
        // The page in use leaves the tab its shell's: named after it, New Tab and splits on its host.
        #expect(tab.terminalInUse == 1 && tab.terminals == [1])
        // The page goes: the shell takes the keyboard.
        #expect(tab.without(.page(1))?.neighbour == .terminal(1))
        // The shell goes: no tab is left of its page alone.
        #expect(tab.without(.terminal(1)) == nil)

        let two = TabModel(tree: .split(axis: .horizontal, children: [.leaf(.terminal(1)), .leaf(.page(1)),
                                                                      .leaf(.terminal(2))],
                                        fractions: [0.3, 0.3, 0.4]),
                           focus: .terminal(2))
        two.requestFocus(.page(1))
        #expect(two.terminalInUse == 2)
        #expect(two.without(.terminal(1))?.tree.leaves == [.page(1), .terminal(2)])
    }

    @Test func aDownloadTakesNoNameAlreadyThere() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("downloads-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(WebPage.destination(for: "report.csv", in: folder).lastPathComponent == "report.csv")
        try Data().write(to: folder.appendingPathComponent("report.csv"))
        try Data().write(to: folder.appendingPathComponent("report 2.csv"))
        #expect(WebPage.destination(for: "report.csv", in: folder).lastPathComponent == "report 3.csv")
        // A name that tries to leave the folder keeps only its last part.
        #expect(WebPage.destination(for: "../../etc/passwd", in: folder).deletingLastPathComponent().path == folder.path)
    }

    @Test func eachHostsPagesKeepTheirOwnWebsiteData() {
        #expect(WebPages.storeID("gpu-box") == WebPages.storeID("gpu-box"))
        #expect(WebPages.storeID("gpu-box") != WebPages.storeID("nas"))
        #expect(WebPages.storeID("this-device").uuidString.dropFirst(14).first == "5")
    }

    /// A page holds the forward of its port: a forward it started stops with the last page holding it, one started
    /// otherwise runs on; the page loads at the forward's port here, again when that changed.
    @Test func aPageHoldsItsForwardAndLetsItGo() throws {
        let session = TerminalSession()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let connect = ConnectModel(store: HostBookStore(url: url))
        let forwards = ForwardsModel(session: session, connect: connect)
        let pages = WebPages(forwards: forwards, connect: connect) { _ in .nonPersistent() }
        let say = { (id: UInt64, state: SCForward.State, port: Int) in
            session.onForward?(SCForward.with { $0.forwardID = id; $0.state = state; $0.localPort = UInt32(port) })
        }

        let page = pages.open(on: Self.box, port: 8188, path: "/lab")
        let forward = try #require(forwards.forward(heldBy: page.id))
        #expect(forward.startedForPages && forward.pages == [page.id] && page.localPort == nil)
        say(forward.id, .running, 8190)
        #expect(page.localPort == 8190 && page.urlHere?.absoluteString == "http://127.0.0.1:8190/lab")
        #expect(page.problem.isEmpty)

        // A second page of the port shares it; the first closing leaves it to the second.
        let second = pages.open(on: Self.box, port: 8188, path: "/")
        #expect(forwards.forwards.count == 1 && forwards.forward(heldBy: second.id)?.id == forward.id)
        pages.close(page)
        #expect(forwards.forward(heldBy: second.id)?.pages == [second.id])

        // The app went away and came back (iOS): the forward starts again, still the page's, at another port here.
        forwards.suspend()
        say(forward.id, .stopped, 0)
        #expect(second.problem == "The forward of port 8188 stopped.")
        forwards.resume()
        let again = try #require(forwards.forward(heldBy: second.id))
        #expect(again.startedForPages && second.problem.isEmpty)
        say(again.id, .running, 8191)
        #expect(second.localPort == 8191)

        // A forward that failed, let go by its last page, is gone.
        say(again.id, .failed, 0)
        #expect(!second.problem.isEmpty)
        pages.close(second)
        #expect(forwards.forwards.isEmpty)

        // One the user started runs on when the page holding it closes.
        let own = forwards.start(Self.box, remotePort: 6006)
        say(own.id, .running, 6006)
        let board = pages.open(on: Self.box, port: 6006, path: "/")
        #expect(forwards.forward(heldBy: board.id)?.startedForPages == false)
        pages.close(board)
        #expect(forwards.forwards.map(\.id) == [own.id] && forwards.forwards[0].pages.isEmpty)
    }

    /// A page of this device needs no forward: it loads at the port as printed.
    @Test func aPageOfThisDeviceLoadsAtItsOwnPort() {
        let session = TerminalSession()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let connect = ConnectModel(store: HostBookStore(url: url))
        let forwards = ForwardsModel(session: session, connect: connect)
        let page = WebPages(forwards: forwards, connect: connect) { _ in .nonPersistent() }.open(on: nil, port: 5173, path: "/app")
        #expect(forwards.forwards.isEmpty)
        #expect(page.urlHere?.absoluteString == "http://localhost:5173/app" && page.address.hasSuffix(":5173 /app"))
        #expect(page.saved == SavedPage(id: page.savedID, host: nil, port: 5173, path: "/app"))
    }
}
