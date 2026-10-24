//
//  @file        HostsSidebarTests.swift
//  @description The Hosts tab's sidebar on the Mac (HostsWindowController, MacChrome.split): open when the window is
//               made, and when it joins a window's tabs, as the app opens on it — beside a terminal tab whose sidebar is
//               closed too, whose state AppKit gives the tabs of a group, so the app opens it after.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-24
//

import AppKit
import SwiftUI
import Testing
@testable import sdTerm

@MainActor
@Suite(.serialized)
struct HostsSidebarTests {
    /// A window built as the Hosts tab's is: its content an open sidebar beside a page.
    private func hostsLikeWindow() -> (NSWindow, NSSplitViewController) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 720),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "sdTerm.test"
        window.minSize = NSSize(width: 560, height: 360)
        let split = MacChrome.split(sidebar: Text("sidebar"), content: NSHostingController(rootView: Text("page")),
                                    collapsed: false)
        MacChrome.install(split, in: window, size: NSSize(width: 1100, height: 720))
        return (window, split)
    }

    @Test func theSidebarIsOpenWhenTheWindowIsMade() {
        let (window, split) = hostsLikeWindow()
        window.layoutIfNeeded()
        #expect(window.frame.width >= 1100, "the window is \(window.frame.width) wide")
        #expect(split.splitViewItems[0].isCollapsed == false)
        window.close()
    }

    @Test func theSidebarStaysOpenWhenTheWindowJoinsATabGroupFirst() {
        let terminal = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                                styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        terminal.isReleasedWhenClosed = false
        terminal.tabbingMode = .preferred
        terminal.tabbingIdentifier = "sdTerm.test"
        terminal.orderFront(nil)
        let (hosts, split) = hostsLikeWindow()
        terminal.addTabbedWindow(hosts, ordered: .below)
        hosts.makeKeyAndOrderFront(nil)
        hosts.layoutIfNeeded()
        #expect(terminal.tabGroup?.windows.first === hosts, "Hosts is the first tab")
        #expect(split.splitViewItems[0].isCollapsed == false)
        hosts.close()
        terminal.close()
    }

    @Test func theSidebarStaysOpenBesideATerminalTabWhoseSidebarIsClosed() {
        // As at launch: a terminal tab restored with its sidebar closed, then Hosts as the group's first tab.
        let terminal = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 600),
                                styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        terminal.isReleasedWhenClosed = false
        terminal.tabbingMode = .preferred
        terminal.tabbingIdentifier = "sdTerm.test"
        let terminalSplit = MacChrome.split(sidebar: Text("sidebar"), content: NSHostingController(rootView: Text("panes")),
                                            collapsed: true)
        MacChrome.install(terminalSplit, in: terminal, size: NSSize(width: 900, height: 600))
        terminal.makeKeyAndOrderFront(nil)
        let (hosts, split) = hostsLikeWindow()
        terminal.addTabbedWindow(hosts, ordered: .below)
        hosts.makeKeyAndOrderFront(nil)
        hosts.layoutIfNeeded()
        // The tabs share their sidebar's state: Hosts joined closed; opened then, as the app opens it, it is open.
        #expect(split.splitViewItems[0].isCollapsed == true, "AppKit gave the joining tab the group's state")
        split.splitViewItems[0].isCollapsed = false
        hosts.layoutIfNeeded()
        #expect(split.splitViewItems[0].isCollapsed == false, "the Hosts tab's sidebar")
        hosts.close()
        terminal.close()
    }
}
