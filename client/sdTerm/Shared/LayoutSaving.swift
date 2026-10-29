//
//  @file        LayoutSaving.swift
//  @description A pane as the layout saves it, and back (Docs/design/05-WINDOWS.md §1, 04-APP.md §6): a shell on this
//               Mac by its keeper, one on a host by its host, keeper and the host's boot, each with its folder and the
//               command that resumes what ran in it; and a saved pane's host as SDCore's Destination, in a keeper
//               there.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  Shared by the Mac's windows (MacWindows) and the iPad's (WindowModel). Layout knows nothing of SDCore's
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
            self.init(keeper: handle.keeperID, directory: directory, resume: resume, watching: handle.watching)
            return
        }
        guard destination.keeper else { return nil }
        self.init(keeper: handle.keeperID, host: SavedDestination(destination), hostBoot: handle.hostBoot,
                  hostHome: handle.hostHome, origin: handle.origin, directory: directory, resume: resume,
                  watching: handle.watching)
    }
}

extension SavedTab {
    /// `tab` as saved, its terminals' handles from `handle`: each shell that can come back, and each page
    /// (05-WINDOWS.md §2); nil when no shell can, as a page alone keeps no tab.
    @MainActor
    init?(_ tab: TabModel, handle: (UInt64) -> TerminalHandle?) {
        func save(_ pane: PaneID) -> SavedPane? {
            var saved: SavedPane? = switch pane {
            case .terminal(let id): handle(id).flatMap(SavedPane.init)
            case .page(let id): tab.pages[id].map { SavedPane(page: $0.saved) }
            }
            saved?.tabName = tab.tabNames[pane] ?? ""
            return saved
        }
        // A pane of several tabs is saved with those of its tabs that can come back, and the one it shows (2026-10-29).
        let tree = tab.tree.compactMap { shown -> SavedPane? in
            let members = tab.tabs(of: shown).compactMap { pane in save(pane).map { (pane, $0) } }
            guard members.count > 1 else { return members.first?.1 }
            return SavedPane(tabs: members.map(\.1), selected: members.firstIndex { $0.0 == shown } ?? 0)
        }
        guard let tree, tree.leaves.flatMap(\.members).contains(where: { $0.page == nil }) else { return nil }
        let focus: String = switch tab.focus {
        case .terminal(let id): handle(id)?.keeperID ?? ""
        case .page(let id): tab.pages[id]?.savedID ?? ""
        }
        self.init(root: SavedPane(tree), focus: focus, name: tab.name)
    }
}

extension TerminalSession {
    /// Opens a saved pane's shell on a host again: attaches to its keeper there — joined to watch, when it watched —
    /// keeping what it needs to be opened anew if the host restarted.
    func reopen(_ pane: SavedPane) -> TerminalHandle? {
        guard let host = pane.host else { return nil }
        let handle = openHost(SCDestination(host), adopt: pane.keeper, hostBoot: pane.hostBoot, join: pane.watching,
                              origin: pane.origin)
        handle.hostHome = pane.hostHome
        handle.savedDirectory = pane.directory
        handle.savedResume = pane.resume
        return handle
    }
}
