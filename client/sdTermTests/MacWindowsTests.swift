//
//  @file        MacWindowsTests.swift
//  @description A Mac window closed is let go: its controller and its NSWindow are freed, so a closed window does not
//               stay in the app's window list or hold what it showed. In October 2026 a closed window was still in the
//               windows list off screen. And the test host keeps no file of the user's: the windows it opens saved the
//               user's layout as an empty one until 2026-10-27. In full screen nothing covers the window's strip.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-11-13
//
//  The window is the app's own (the test host's AppDelegate.windows), opened on Hosts, so no shell is started. Without
//  MacWindowController.letGoOfContent both stayed: the window's views hold the controller, which holds them.
//

import AppKit
import Testing
@testable import sdTerm

@MainActor
@Suite(.serialized)
struct MacWindowsTests {
    @Test func aClosedWindowIsLetGo() throws {
        let windows = try #require((NSApp.delegate as? AppDelegate)?.windows)
        weak var controller: MacWindowController?
        weak var window: NSWindow?
        var opened = false
        autoreleasepool {
            let before = Set(NSApp.windows.map(ObjectIdentifier.init))
            windows.show(.hosts, besides: nil)
            let made = NSApp.windows.first { !before.contains(ObjectIdentifier($0)) && $0.windowController is MacWindowController }
            opened = made != nil
            window = made
            controller = made?.windowController as? MacWindowController
            made?.performClose(nil)
        }
        try #require(opened, "a window opened on Hosts")
        // AppKit lets a closed window go once the run loop has gone round; the deadline only bounds a failure.
        let deadline = Date().addingTimeInterval(5)
        while window != nil || controller != nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        #expect(window == nil, "the closed window was freed")
        #expect(controller == nil, "its controller was freed")
    }

    /// In full screen the strip's row is the window's: AppKit's window of the title bar hides with the menu bar, and
    /// comes down as high as a plain title bar. Shown, it lay over the strip and the panes' tops and took their clicks
    /// (2026-11-13). Out of full screen, the strip's row is the title bar's again.
    @Test func inFullScreenNothingCoversTheStrip() async throws {
        let windows = try #require((NSApp.delegate as? AppDelegate)?.windows)
        let before = Set(NSApp.windows.map(ObjectIdentifier.init))
        windows.show(.hosts, besides: nil)
        let window = try #require(NSApp.windows.first {
            !before.contains(ObjectIdentifier($0)) && $0.windowController is MacWindowController
        })
        defer { window.performClose(nil) }
        let entered = NotificationCenter.default.notifications(named: NSWindow.didEnterFullScreenNotification,
                                                               object: window)
        window.toggleFullScreen(nil)
        for await _ in entered { break }
        let row = NSPoint(x: window.frame.midX, y: window.frame.maxY - TabStripMetrics.mac.height / 2)
        let atRow = NSWindow.windowNumber(at: row, belowWindowWithWindowNumber: 0)
        let over = NSApp.windows.first { $0.windowNumber == atRow }.map { "\(type(of: $0))" } ?? "another app's"
        #expect(atRow == window.windowNumber, "the strip's row is \(over) window, not the window's")
        // The title bar that slides down with the menu bar is a plain one, without the empty toolbar that makes the
        // windowed row 52 points high: with it, it came down 66 points tall (2026-11-13).
        let plain = NSWindow.frameRect(forContentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                                       styleMask: [.titled]).height - 100
        let titlebar = try #require(window.standardWindowButton(.closeButton)?.window)
        #expect(titlebar !== window, "in full screen the title bar is in a window of its own")
        #expect(titlebar.frame.height == plain, "the full-screen title bar is \(titlebar.frame.height) points high")
        let exited = NotificationCenter.default.notifications(named: NSWindow.didExitFullScreenNotification,
                                                              object: window)
        window.toggleFullScreen(nil)
        for await _ in exited { break }
        // Out of full screen, the toolbar is back and the traffic lights are in the middle of the strip's row again.
        let close = try #require(window.standardWindowButton(.closeButton))
        let frame = try #require(window.contentView?.superview)
        #expect(frame.bounds.height - close.convert(close.bounds, to: nil).midY == TabStripMetrics.mac.height / 2)
    }

    /// The test host's files are its run's, not the user's: a window a test opened and closed saved the user's layout
    /// (Application Support/sdTerm/layout.json) as one with no window, and the next launch lost every tab on a host.
    @Test func theTestHostKeepsNoFileOfTheUsers() {
        let users = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("sdTerm", isDirectory: true).standardizedFileURL.path
        #expect(AppFolders.isTestHost)
        #expect(!AppFolders.support.standardizedFileURL.path.hasPrefix(users),
                "the test host writes in \(AppFolders.support.path)")
    }
}
