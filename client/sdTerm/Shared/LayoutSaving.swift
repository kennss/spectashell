//
//  @file        LayoutSaving.swift
//  @description A pane as the layout saves it, and back (Docs/DESIGN.md §6.1, §6.6): a shell on this Mac by its keeper,
//               one on a host by its host, keeper and the host's boot, each with its folder and the command that
//               resumes what ran in it; and a saved pane's host as SDCore's Destination, in a keeper there.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Shared by the Mac's windows (TerminalWindows) and the iPad's (WindowModel). Layout knows nothing of SDCore's
//  messages (sdTermKit's targets stay apart); the app joins the two here.
//

import Layout
import SDCoreBridge

extension SavedDestination {
    init(_ destination: SCDestination) {
        self.init(host: destination.host, user: destination.user, port: Int(destination.port), jump: destination.jump,
                  forwardAgent: destination.forwardAgent)
    }
}

extension SCDestination {
    /// Where a saved pane's shell on a host connects: in its keeper there.
    init(_ saved: SavedDestination) {
        self = SCDestination.with {
            $0.host = saved.host
            $0.user = saved.user
            $0.port = UInt32(max(saved.port, 0))
            $0.jump = saved.jump
            $0.forwardAgent = saved.forwardAgent
            $0.keeper = true
        }
    }
}

extension SavedPane {
    /// The pane of `handle` as saved; nil when it cannot come back — its keeper is not known yet, or it has none (a
    /// shell on a host without a keeper).
    @MainActor
    init?(_ handle: TerminalHandle) {
        guard !handle.keeperID.isEmpty else { return nil }
        var directory = handle.directory.isEmpty ? handle.info.directory : handle.directory
        var resume = handle.info.resume
        if directory.isEmpty { directory = handle.savedDirectory }
        if resume.isEmpty { resume = handle.savedResume }
        guard let destination = handle.destination else {
            self.init(keeper: handle.keeperID, directory: directory, resume: resume)
            return
        }
        guard destination.keeper else { return nil }
        self.init(keeper: handle.keeperID, host: SavedDestination(destination), hostBoot: handle.hostBoot,
                  hostHome: handle.hostHome, directory: directory, resume: resume)
    }
}

extension TerminalSession {
    /// Opens a saved pane's shell on a host again: attaches to its keeper there, keeping what it needs to be opened
    /// anew if the host restarted.
    func reopen(_ pane: SavedPane) -> TerminalHandle? {
        guard let host = pane.host else { return nil }
        let handle = openHost(SCDestination(host), adopt: pane.keeper, hostBoot: pane.hostBoot)
        handle.hostHome = pane.hostHome
        handle.savedDirectory = pane.directory
        handle.savedResume = pane.resume
        return handle
    }
}
