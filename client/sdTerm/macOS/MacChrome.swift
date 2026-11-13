//
//  @file        MacChrome.swift
//  @description What every Mac window has around its content (design README §1, §3, ROUND3.md §1.1): the sidebar, in
//               the system's split view; the terminal's right-hand panel as the split view's inspector; and what the
//               sidebar and the pages ask of the app (MacContext).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-13
//
//  A window holds its tabs, in a strip of the app's own in its title bar's row (`tabbedWindow`, MacWindowController,
//  05-WINDOWS.md §1; until 2026-10-25 they were the system's window tabs, each a window with its own sidebar and
//  toolbar). The sidebar is
//  the design's `side` colour, as on the iPad (AppSidebar), not the system's sidebar material the README asked for,
//  which took the desktop picture's colour (Kennt, 2026-10-25: the Mac's and the iPad's colours differed). The
//  right-hand panel is the system's inspector (NSSplitViewItem's inspector), 310 pt wide.
//

import AppKit
import Hosts
import Layout
import SDCoreBridge
import Snippets
import SwiftUI
import TerminalKit

/// What the Mac windows' sidebar and Hosts view ask of the app.
@MainActor
final class MacContext {
    let connect: ConnectModel
    let running: RunningShells
    let session: TerminalSession
    let sync: AppSync?
    let settings: TerminalSettingsStore
    let snippets: SnippetsModel
    let history: CommandHistory
    let records: KeyRecords
    let forwards: ForwardsModel
    /// The pages beside shells (05-WINDOWS.md §2).
    let pages: WebPages
    /// Agents' commands to those pages (05-WINDOWS.md §3).
    let pageAgents: PageAgents
    /// Notifications from hosts: on the Mac, only a lost device's withdrawn (Docs/design/08-PUSH.md §8).
    var push: PushModel?
    /// Connects to a host in a new tab beside `window` (asking about keeping shells the first time).
    var connectTo: (SCDestination, NSWindow?) -> Void = { _, _ in }
    /// Shows a running shell: its pane here, or takes it from its host into a new tab beside `window`.
    var openRunning: (RunningShell, NSWindow?) -> Void = { _, _ in }
    /// Opens a console (02-CONNECTIONS.md §6) in a new tab beside `window`.
    var openConsole: (SavedHost, NSWindow?) -> Void = { _, _ in }
    /// Connects a running shell open here whose link is lost again, in its pane.
    var reconnectRunning: (RunningShell) -> Void = { _ in }
    /// Opens another device's desk of several shells whole beside `window`, fitted to the room given (05-WINDOWS.md §1).
    var openDesk: (ArrangedDesk, DeskRoom?, NSWindow?) -> Void = { _, _, _ in }
    /// Shows a sidebar page (Hosts, Running, Snippets) in the Hosts tab beside `window`.
    var show: (SidebarDestination, NSWindow?) -> Void = { _, _ in }
    var openSettings: () -> Void = {}
    /// The pane in use of the terminal tab last in front, and showing a pane (History's Run Again).
    var paneInUse: () -> TerminalHandle? = { nil }
    var showPane: (TerminalHandle) -> Void = { _ in }

    init(connect: ConnectModel, running: RunningShells, session: TerminalSession, sync: AppSync?,
         settings: TerminalSettingsStore, snippets: SnippetsModel, history: CommandHistory, records: KeyRecords,
         forwards: ForwardsModel) {
        self.connect = connect
        self.running = running
        self.session = session
        self.sync = sync
        self.settings = settings
        self.snippets = snippets
        self.history = history
        self.records = records
        self.forwards = forwards
        pages = WebPages(forwards: forwards, connect: connect)
        pageAgents = PageAgents(session: session, connect: connect)
    }

    /// A port a pane's program listens on: on a host, opened here and the Port Forwarding page shown beside `window`;
    /// on this Mac, opened in the browser.
    func forwardPort(_ port: TKTerminalPort, of handle: TerminalHandle, window: NSWindow?) {
        guard let destination = handle.destination else {
            if let url = URL(string: "http://localhost:\(port.port)") { NSWorkspace.shared.open(url) }
            return
        }
        var plain = destination
        plain.keeper = false
        forwards.start(plain, remotePort: Int(port.port), process: port.process)
        show(.forwarding, window)
    }
}

@MainActor
enum MacChrome {
    /// Makes `split` the window's content at `size`. Taking a content view controller resizes a window to the
    /// controller's view, far narrower than its minimum, and a sidebar laid out that narrow collapses and stays so: the
    /// Hosts tab, which lacked this, opened with its sidebar closed (2026-10-24; WindowTabsTests).
    static func install(_ split: NSSplitViewController, in window: NSWindow, size: NSSize) {
        window.contentViewController = split
        window.setContentSize(size)
    }

    /// A window holding its tabs in a strip of the app's own, in its title bar's row (MacWindowController): no title drawn,
    /// a transparent title bar its content runs under, and an empty unified toolbar, which makes that row 52 points
    /// high with the traffic lights in its middle and, with nothing in it, lets the clicks there reach the strip
    /// (measured on macOS 27, WindowTabsTests; moving the lights by hand was undone by AppKit at every resize).
    static func tabbedWindow() -> NSWindow {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.tabbingMode = .disallowed
        window.minSize = NSSize(width: 560, height: 360)
        window.isReleasedWhenClosed = false
        window.toolbar = NSToolbar(identifier: "sdTerm.window")
        window.toolbarStyle = .unified
        return window
    }

    /// The width a window's traffic lights take from its leading edge: past the zoom button, with a gap. None in full
    /// screen, where they are not in the window but in the title bar that slides down with the menu bar.
    static func trafficLightsWidth(of window: NSWindow) -> CGFloat? {
        if window.styleMask.contains(.fullScreen) { return 0 }
        guard let zoom = window.standardWindowButton(.zoomButton) else { return nil }
        return zoom.convert(zoom.bounds, to: nil).maxX + 12
    }

    /// A tabbed window's full screen hides its toolbar with the menu bar. In full screen AppKit moves the title bar and
    /// its toolbar into a window of their own (NSToolbarFullScreenWindow), 66 points high, over the content's top; shown
    /// all the time, it covered the strip and the top of the panes and took their clicks (2026-11-13). Hidden, it
    /// slides down with the menu bar when the pointer reaches the screen's top, as Safari's does.
    static func fullScreenOptions(_ proposed: NSApplication.PresentationOptions) -> NSApplication.PresentationOptions {
        proposed.union([.fullScreen, .autoHideMenuBar, .autoHideToolbar])
    }

    /// A SwiftUI view in a window's split: it takes the size the window gives it. By default a hosting controller makes
    /// its content's ideal size the window's (`sizingOptions`), and the Hosts tab's page, its ideal width small, pulled
    /// its window down to the split's minimum, 480 points, which collapsed the sidebar (WindowTabsTests).
    private static func sizedByTheWindow(_ controller: NSViewController) {
        (controller as? SizedByTheWindow)?.takeTheWindowsSize()
    }

    /// The window's content beside its sidebar, collapsed at first when asked, and the inspector when one is given
    /// (collapsed at first unless `inspectorOpen`).
    /// `underTitlebar`: the sidebar and the content are laid out from the window's top, through the transparent title
    /// bar, with no safe area there (their own strip and header fill it, MacWindowController).
    static func split(sidebar: some View, content: NSViewController, collapsed: Bool, inspector: NSViewController? = nil,
                      inspectorOpen: Bool = false, underTitlebar: Bool = false) -> NSSplitViewController {
        let split = NSSplitViewController()
        let sideHost = NSHostingController(rootView: sidebar.tint(SD.tint))
        sizedByTheWindow(sideHost)
        sizedByTheWindow(content)
        if underTitlebar {
            sideHost.safeAreaRegions = []
            (content as? SizedByTheWindow)?.takeNoTitlebarSafeArea()
        }
        if let inspector { sizedByTheWindow(inspector) }
        let side = NSSplitViewItem(sidebarWithViewController: sideHost)
        // The handoff's width (README "Sidebar": 220 pt on the Mac): at 200 a scroller's room wrapped "Port Forwarding"
        // and cut the sync line ("Synced 58 sec. a…", 2026-10-25).
        side.minimumThickness = 220
        side.maximumThickness = 280
        side.preferredThicknessFraction = 0.17
        side.canCollapse = true
        side.isCollapsed = collapsed
        split.addSplitViewItem(side)
        let main = NSSplitViewItem(viewController: content)
        main.minimumThickness = 280
        split.addSplitViewItem(main)
        if let inspector {
            let item = NSSplitViewItem(inspectorWithViewController: inspector)
            item.minimumThickness = TerminalSidePanel.width
            item.maximumThickness = TerminalSidePanel.width
            item.canCollapse = true
            item.isCollapsed = !inspectorOpen
            split.addSplitViewItem(item)
        }
        split.splitView.autosaveName = nil
        return split
    }
}

/// A hosting controller whose SwiftUI content takes its window's size rather than setting it.
@MainActor
protocol SizedByTheWindow: AnyObject {
    func takeTheWindowsSize()
    /// Lays the content out from the window's top: no safe area from a transparent title bar.
    func takeNoTitlebarSafeArea()
}

extension NSHostingController: SizedByTheWindow {
    func takeTheWindowsSize() { sizingOptions = [] }
    func takeNoTitlebarSafeArea() { safeAreaRegions = [] }
}
