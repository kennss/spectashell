//
//  @file        DeskSharing.swift
//  @description Tells each desk of several shells to its shells' keepers, with the layout's every save, so another
//               device can open the desk whole from Running (Docs/design/05-WINDOWS.md §1, "A desk of several shells
//               is told to their keepers"); and opens such a desk here, fitted to the window.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-30
//  @lastUpdated 2026-10-31
//
//  Shared by the Mac's windows (MacWindows) and the iPad's and iPhone's (AppModel). Every save tells every shell of
//  every desk of two shells or more its desk, the same JSON while the desk does not change (ArrangementClock); the
//  keeper writes it only when it differs from what it keeps, so a save with nothing new writes nothing. A shell watched
//  tells nothing, nor does a desk of one shell (SharedArrangement).
//
//  Only the device that started a shell tells it its desk (TerminalHandle.startedHere; Kennt, 2026-10-30): another
//  device that opens it, splits it apart or merges it into a desk of its own leaves the starter's desk as it was, so
//  Running always offers the desk as it was laid out where the shells began. Before, the iPad wrote its own desks of
//  the Mac's shells over the Mac's, and a card read "2 shells · Open as on iPad" for three shells split on the Mac. A
//  shell whose keeper does not say who started it (before 2026-10-30) is told by no one.
//
//  A desk's id is its tab's (WindowTab.id), new at each launch: the desk's shells are all told the new one at the first
//  save, so the old id is carried by none.
//
//  Opening a desk (`WindowModel.openDesk`): its shells kept elsewhere are taken over, as their cards' taps do, into one
//  new desk built as the layout restores one (SavedTab.restore); shells open here already stay where they are, and
//  ended ones are left out. Fitted to the room the window has (`DeskRoom`, Hosts' own size, which the desk takes) at 40
//  columns by 12 rows a pane in the user's font, the panes that leave become tabs of their neighbours, the desk staying
//  one (Kennt, 2026-10-30: at 60 columns the Mac's three panes came to the iPad as three desks); with no room given —
//  the iPhone's layout, which shows a desk's panes one at a time (PhoneTerminal) — it opens whole.
//

import CoreGraphics
import Foundation
import Layout
import TerminalKit

@MainActor
final class DeskSharing {
    private var clock = ArrangementClock()
    private unowned let session: TerminalSession

    init(session: TerminalSession) {
        self.session = session
    }

    /// The desks of several shells of `windows`, as their keepers would be told them (untimed): this device's own,
    /// which Running shows as it shows another device's (RunningShells.desksHere).
    static func arrangements(_ windows: [WindowModel]) -> [SharedArrangement] {
        windows.flatMap { window in
            window.tabs.compactMap { tab in
                SavedTab(tab.tab, handle: { tab.handles[$0] }).flatMap {
                    SharedArrangement(id: tab.id.uuidString, device: TerminalSession.deviceName, tab: $0)
                }
            }
        }
    }

    /// Tells the shells of `windows`' desks of several shells their desk.
    func share(_ windows: [WindowModel]) {
        let now = Date.now.timeIntervalSince1970 * 1000
        var ids: Set<String> = []
        for window in windows {
            for tab in window.tabs {
                guard let saved = SavedTab(tab.tab, handle: { tab.handles[$0] }),
                      let desk = SharedArrangement(id: tab.id.uuidString, device: TerminalSession.deviceName, tab: saved)
                else { continue }
                ids.insert(desk.id)
                let text = clock.stamp(desk, now: now).encoded
                let keepers = Set(desk.keepers)
                // Only the device that started a shell tells its desk (see the file notes).
                for handle in tab.handles.values
                where handle.startedHere && !handle.watching && keepers.contains(handle.keeperID) {
                    session.setArrangement(handle, text)
                }
            }
        }
        clock.keep(only: ids)
    }
}

/// The room a desk opened here has: the window's area for its panes, and the least a pane needs, points.
struct DeskRoom {
    var width: Double
    var height: Double
    var minimum: (width: Double, height: Double)

    /// The least a pane needs to be of use, in columns and rows: a coding agent's screen, a log's lines. 60 columns
    /// left the iPad's 131 room for two of the Mac's three panes (Kennt, 2026-10-30).
    static let columns = 40
    static let rows = 12

    /// The room of an area `size` points large, for a pane of `columns` × `rows` set in `typeface` at `fontSize` points
    /// on a screen of `scale`.
    init(size: CGSize, fontSize: Double, typeface: TerminalTypeface, scale: CGFloat) {
        let least = TerminalGrid.size(columns: Self.columns, rows: Self.rows, fontSize: fontSize, typeface: typeface,
                                      scale: scale)
        width = size.width
        height = size.height
        minimum = (least.width, least.height)
    }
}

extension WindowModel {
    /// Opens `desk` here as a new desk in front, its shells taken from `shells` (Running's, by keeper id) — see the file
    /// notes; nothing when none of its shells can be. `room` nil: whole, unfitted (RestoredTab.fitted).
    func openDesk(_ desk: ArrangedDesk, shells: [String: RunningShell], room: DeskRoom?) {
        var back: [String: PaneID] = [:]
        var handles: [UInt64: TerminalHandle] = [:]
        for keeper in desk.members {
            guard let shell = shells[keeper], shell.handle == nil, let kept = shell.kept else { continue }
            if case .ended = shell.state { continue }
            let handle: TerminalHandle
            if var destination = shell.destination {
                destination.keeper = true
                handle = adopted(destination, kept, hostBoot: shell.hostBoot)
            } else {
                handle = adoptedLocal(kept)
            }
            back[keeper] = .terminal(handle.id)
            handles[handle.id] = handle
        }
        guard let restored = desk.arrangement.tab.restore(back) else { return }
        let names = Dictionary(desk.arrangement.tab.root.tree?.leaves.flatMap(\.members)
            .compactMap { pane in back[pane.keeper].map { ($0, pane.tabName) } }
            .filter { !$0.1.isEmpty } ?? [], uniquingKeysWith: { first, _ in first })
        let planned = restored.fitted(in: room.map { ($0.width, $0.height, $0.minimum) })
        let tab = WindowTab(tree: planned.tree, focus: planned.focus, handles: handles, stacks: planned.stacks)
        tab.tab.name = planned.name
        for (pane, name) in names { tab.tab.tabNames[pane] = name }
        add(tab)
    }
}
