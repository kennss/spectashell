//
//  @file        WindowTabsTests.swift
//  @description A window's tabs, the Mac's and the iPad's (WindowModel, WindowTabStrip, Docs/design/05-WINDOWS.md §1):
//               a tab opened comes to the front, the next and previous tab go round the strip with the page first,
//               closing tabs keeps one in front until the page is left, Close Ended Tabs closes those whose shells
//               ended, another page starts with an empty search, Equalize Splits evens the tab in front, a shell behind
//               the page is not in view, a shell is named after the host it was opened from, a new shell in a folder is
//               named by it before it says anything; and on the Mac, a window opens with its sidebar open, its content
//               starts at its top, under the transparent title bar, where the strip is (MacChrome.split's
//               `underTitlebar`), and the strip's row is the title bar's, its clicks the strip's.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-12-13
//
//  Replaces HostsSidebarTests, whose first test is here; its Hosts tab among the system's window tabs is gone (Kennt,
//  2026-10-25: the Mac's tabs became the iPad's strip, in the title bar's row). The shells here are never opened:
//  closing their tabs asks the session to hang up terminals it does not hold, which it ignores. A window holds its app
//  unowned, as the app outlives its windows: each test keeps its `Services`.
//

import AppKit
import Hosts
import Layout
import SDCoreBridge
import SwiftUI
import TerminalKit
import Testing
@testable import sdTerm

@MainActor
@Suite(.serialized)
struct WindowTabsTests {
    /// What a window needs of the app, with nothing started; it counts what the window tells it.
    private final class Services: WindowServices {
        let session = TerminalSession()
        let connect: ConnectModel
        let pages: WebPages
        private let store: URL
        var changes = 0
        var seen: [UInt64] = []

        init() {
            store = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
            connect = ConnectModel(store: HostBookStore(url: store))
            pages = WebPages(forwards: ForwardsModel(session: session, connect: connect), connect: connect) { _ in
                .nonPersistent()
            }
        }

        deinit { try? FileManager.default.removeItem(at: store) }

        func paneSeen(_ handle: TerminalHandle) { seen.append(handle.id) }
        func changed() { changes += 1 }
    }

    private static let box = SCDestination.with { $0.host = "100.88.12.4"; $0.user = "stan" }

    /// A window holding `count` tabs of one shell each, the shells numbered from 1, the last in front.
    private func window(tabs count: Int, services: Services) -> WindowModel {
        let model = WindowModel(id: "test", services: services)
        for id in 1...UInt64(count) {
            model.add(WindowTab(shell: TerminalHandle(id: id, destination: Self.box)))
        }
        return model
    }

    /// Where the window stands: "page", or the tab in front's shell.
    private func front(_ model: WindowModel) -> String {
        model.hostsInFront ? "page" : "\(model.focused?.id ?? 0)"
    }

    /// Find is the window's: All Tabs searches every tab's shells, in the strip's order, and a match in another tab
    /// shows that tab. Until 2026-10-29 each tab kept its own, which saw its own panes only.
    @Test func findSearchesEveryTabAndShowsTheOneAMatchIsIn() {
        let services = Services()
        let model = window(tabs: 3, services: services)
        model.selectTab(0)
        #expect(model.find.terminals().map(\.id.rawValue) == [1, 2, 3])
        model.find.showTerminal(TerminalID(3))
        #expect(model.selected == 2 && front(model) == "3")
        model.showsHosts = true
        model.find.showTerminal(TerminalID(1))
        #expect(front(model) == "1")
    }

    @Test func aTabOpenedComesToTheFront() {
        let services = Services()
        let model = window(tabs: 2, services: services)
        model.showsHosts = true
        model.add(WindowTab(shell: TerminalHandle(id: 3, destination: Self.box)))
        #expect(front(model) == "3")
        model.add(WindowTab(shell: TerminalHandle(id: 4, destination: Self.box)), inFront: false)
        #expect(front(model) == "3", "a tab rebuilt behind the one in front")
        #expect(services.changes == 4)
    }

    @Test func theNextAndPreviousTabGoRoundTheStripWithThePageFirst() {
        let services = Services()
        let model = window(tabs: 3, services: services)
        var visited: [String] = []
        for _ in 0..<4 {
            model.selectNextTab(1)
            visited.append(front(model))
        }
        #expect(visited == ["page", "1", "2", "3"])
        var back: [String] = []
        for _ in 0..<4 {
            model.selectNextTab(-1)
            back.append(front(model))
        }
        #expect(back == ["2", "1", "page", "3"])
        // The tab come to by the keyboard is looked at.
        #expect(services.seen.suffix(3) == [2, 1, 3])
    }

    /// Equalize Splits gives every split of the tab in front equal shares, level by level, and the layout is saved
    /// (the window tells the app it changed); with the page in front, or one pane, there is nothing to do.
    @Test func equalizeSplitsEvensTheTabInFront() {
        let services = Services()
        let model = window(tabs: 1, services: services)
        let tab = model.tabs[0]
        tab.handles[2] = TerminalHandle(id: 2, destination: Self.box)
        #expect(!model.canEqualize, "one pane")
        tab.tab.tree = .split(axis: .horizontal, children: [.leaf(.terminal(1)), .leaf(.terminal(2))], fractions: [0.8, 0.2])
        #expect(model.canEqualize)
        let before = services.changes
        model.equalizeSplits()
        #expect(tab.tab.tree == .split(axis: .horizontal, children: [.leaf(.terminal(1)), .leaf(.terminal(2))],
                                       fractions: [0.5, 0.5]))
        #expect(services.changes == before + 1)
        model.equalizeSplits()
        #expect(services.changes == before + 1, "already even: nothing to save")
        model.showsHosts = true
        #expect(!model.canEqualize)
    }

    /// Another page starts with an empty search: the address typed in Hosts filtered SFTP's folder to nothing on the
    /// Mac (2026-10-27). The same page keeps what was typed.
    @Test func anotherPageStartsWithAnEmptySearch() {
        let model = WindowModel(id: "test", services: Services())
        model.search = "kennt@192.168.1.120"
        model.page = .hosts
        #expect(model.search == "kennt@192.168.1.120")
        model.page = .files
        #expect(model.search.isEmpty)
        model.search = "notes"
        model.page = .history
        #expect(model.search.isEmpty)
    }

    /// A shell is in view only while its tab is in front with no page over it: on the iPad a program's notice for a
    /// shell left behind Hosts was never kept under the bell, as the shell counted as seen (2026-10-27, the M5 iPad).
    @Test func aShellBehindThePageIsNotInView() throws {
        let services = Services()
        let model = window(tabs: 2, services: services)
        let shell = try #require(model.focused)
        #expect(model.shows(shell))
        #expect(model.focusedInView === shell)
        model.showsHosts = true
        #expect(!model.shows(shell), "Hosts is in front of it")
        #expect(model.focusedInView == nil)
        model.selectTab(1)
        #expect(model.shows(shell), "its tab chosen again")
        model.selectTab(0)
        #expect(!model.shows(shell), "another tab is in front")
    }

    /// A shell is named after the saved host it was opened from, whichever address reaches it: one machine saved twice,
    /// by its LAN address and its Tailscale one, named the Mac's "GPU Box TEST team" shell "GPU Box LAN" on a teammate's
    /// iPad, which watched it by its LAN address (2026-10-27).
    @Test func aShellIsNamedAfterTheHostItWasOpenedFrom() {
        let services = Services()
        let lan = SavedHost(label: "GPU Box LAN", address: "192.168.1.120", user: "kennt")
        let tailnet = SavedHost(label: "GPU Box TEST team", address: "100.64.0.20", user: "kennt")
        services.connect.save(lan)
        services.connect.save(tailnet)
        let model = WindowModel(id: "test", services: services)
        let watched = TerminalHandle(id: 1, destination: SCDestination.with {
            $0.host = "192.168.1.120"; $0.user = "kennt"; $0.keeper = true
        })
        #expect(model.hostName(of: watched) == "GPU Box LAN", "opened from no host it knows: its address's")
        watched.origin = tailnet.id.uuidString
        #expect(model.hostName(of: watched) == "GPU Box TEST team")
        watched.origin = UUID().uuidString
        #expect(model.hostName(of: watched) == "GPU Box LAN", "a host of another user's own book")
    }

    /// A new local shell in a folder — a split beside a shell — is named by that folder from the start; it was the app's
    /// name until its shell first said where it was (2026-10-27). The session is not started: nothing is opened.
    @Test func aNewShellInAFolderIsNamedByItFromTheStart() {
        let services = Services()
        let shell = services.session.openLocal(directory: "/Users/kennt/Desktop/Developments/sdTerm")
        #expect(TabModel.automaticTitle(shell, hostName: "") == "sdTerm")
        #expect(TabModel.automaticTitle(services.session.openLocal(), hostName: "")
                == (NSHomeDirectory() as NSString).lastPathComponent, "no folder given: the home it starts in")
    }

    @Test func aWindowWithNoTabStaysOnThePage() {
        let services = Services()
        let model = WindowModel(id: "test", services: services)
        model.selectNextTab(1)
        #expect(front(model) == "page")
        model.selectNextTab(-1)
        #expect(front(model) == "page")
    }

    @Test func closingTabsKeepsOneInFrontUntilThePageIsLeft() {
        let services = Services()
        let model = window(tabs: 3, services: services)
        model.selectTab(1)
        model.closeTab(at: 1)
        #expect(model.tabs.count == 2 && front(model) == "3", "the tab after it takes its place")
        model.closeTab(at: 1)
        #expect(front(model) == "1", "the last closed: the one before it")
        model.closeTab(at: 0)
        #expect(model.tabs.isEmpty && front(model) == "page")
    }

    @Test func closingTheWindowClosesEveryTab() {
        let services = Services()
        let model = window(tabs: 3, services: services)
        model.closeAll()
        #expect(model.tabs.isEmpty && front(model) == "page")
    }

    /// Close Ended Tabs closes the tabs whose shells ended — closed elsewhere, gone with a host's restart, or exited — and
    /// keeps those that run, or may come back (Kennt on the iPhone, 2026-10-26: five tabs of shells closed elsewhere,
    /// and no way to clear them but one swipe at a time).
    @Test func closeEndedTabsLeavesTheShellsThatRunOrMayComeBack() {
        let services = Services()
        let model = window(tabs: 5, services: services)
        let shells = model.tabs.map { $0.handles.values.first! }
        shells[0].gone = .ended(nil)
        shells[1].gone = .hostRestarted
        shells[2].state = .exited(code: 0, signal: "")
        shells[3].state = .running
        shells[4].state = .lost(takenOver: true, reason: "")
        #expect(model.endedTabs.count == 3)
        model.closeEndedTabs()
        #expect(model.tabs.map { $0.handles.values.first!.id } == [4, 5])
        #expect(model.endedTabs.isEmpty)
    }

    // MARK: The Mac's title bar

    /// Where the content's top lies in its window, as SwiftUI lays it out.
    private final class Top {
        var y: CGFloat?
    }

    private struct TopProbe: View {
        let top: Top
        var body: some View {
            GeometryReader { proxy in
                let _ = (top.y = proxy.frame(in: .global).minY)
                Color.clear
            }
        }
    }

    /// A window made as a Mac window is (MacChrome.tabbedWindow), its sidebar open beside `content`.
    private func macWindow(content: some View, underTitlebar: Bool = true) -> (NSWindow, NSSplitViewController) {
        let window = MacChrome.tabbedWindow()
        let split = MacChrome.split(sidebar: Text("sidebar"), content: NSHostingController(rootView: content),
                                    collapsed: false, underTitlebar: underTitlebar)
        MacChrome.install(split, in: window, size: NSSize(width: 1100, height: 720))
        window.contentView?.layoutSubtreeIfNeeded()
        return (window, split)
    }

    /// The content's top in a Mac window.
    private func contentTop(underTitlebar: Bool) -> CGFloat? {
        let top = Top()
        let (window, _) = macWindow(content: TopProbe(top: top), underTitlebar: underTitlebar)
        window.close()
        return top.y
    }

    /// A window takes its size, not its content's: a page whose ideal width is small pulled its window down to the
    /// split's minimum, and its sidebar opened closed (2026-10-24, MacChrome.install and sizedByTheWindow).
    @Test func theSidebarIsOpenWhenTheWindowIsMade() {
        let (window, split) = macWindow(content: Text("page"))
        #expect(window.frame.width >= 1100, "the window is \(window.frame.width) wide")
        #expect(split.splitViewItems[0].isCollapsed == false)
        window.close()
    }

    /// The strip's row is the title bar's, as high as the strip, the traffic lights in its middle; and a click in it,
    /// under the empty toolbar that makes it so high, reaches the strip — where the traffic lights are not.
    @Test func theStripsRowIsTheTitleBarsAndItsClicksReachTheStrip() throws {
        let (window, split) = macWindow(content: Color.red)
        window.orderFront(nil)
        window.contentView?.superview?.layoutSubtreeIfNeeded()
        defer { window.close() }
        let close = try #require(window.standardWindowButton(.closeButton))
        let frame = try #require(window.contentView?.superview)
        let lights = close.convert(close.bounds, to: nil)
        #expect(frame.bounds.height - lights.midY == TabStripMetrics.mac.height / 2)
        let row = frame.bounds.height - TabStripMetrics.mac.height / 2
        let content = split.splitViewItems[1].viewController.view
        let hit = try #require(frame.hitTest(NSPoint(x: 600, y: row)))
        #expect(hit.isDescendant(of: content), "the strip, not the title bar, takes a click in its row (\(hit))")
        let onLights = try #require(frame.hitTest(NSPoint(x: lights.midX, y: lights.midY)))
        #expect(onLights.isDescendant(of: close.superview!), "the traffic lights keep their own clicks")
    }

    /// The strip is the content's top: in the title bar's row, beside the traffic lights. Laid out below the title bar
    /// instead, a page's scroll view reached up under it, and its scroll edge covered the strip (2026-10-25).
    @Test func theContentStartsAtTheWindowsTopUnderItsTitleBar() throws {
        let below = try #require(contentTop(underTitlebar: false))
        #expect(below > 0, "a window's content keeps clear of its title bar by default")
        let top = try #require(contentTop(underTitlebar: true))
        #expect(top == 0)
    }
}
