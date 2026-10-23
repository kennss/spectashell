//
//  @file        TabMarks.swift
//  @description A tab's marks, as cmux and SiliconDesk's sdterm show them (Docs/DESIGN.md §6.5): an amber dot while a
//               pane of it waits for the user, else its progress ("40%"), and a spinner while a program in it works —
//               Claude Code thinking, a run reporting OSC 9;4 — drawn on the iPad's and iPhone's tabs, the Mac's tab
//               accessory, the iPhone's pane chips and switcher; and the count of waiting panes the app's badge shows.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-24
//
//  The rules are SiliconDesk's (host/internal/apps/terminal/attention.go, tabMarks and refreshMarks): the dot when any
//  pane waits, else the highest progress of its panes; busy when one is working or busy with no measure; the dot and
//  the spinner can show together. With none of them, the tab keeps round 3's dot: tint while a shell runs in a keeper,
//  faint otherwise (ROUND3.md §1.1).
//

import SwiftUI

/// What a tab (or one pane) shows of the programs in it.
struct TabMarks: Equatable {
    /// A pane waits for the user: an unread notification, or a program blocked (Attention.swift).
    var waiting = false
    /// The highest progress its panes report, 0-100.
    var progress: Int?
    /// A program in it is working (OSC 7501 working, OSC 9;4 with no measure).
    var busy = false
    /// A shell in it runs in a keeper.
    var kept = false

    @MainActor
    static func of(_ panes: [TerminalHandle]) -> TabMarks {
        var marks = TabMarks()
        for pane in panes {
            let status = pane.attention.status
            if pane.attention.waiting { marks.waiting = true }
            if status.state == "working" || status.indeterminate { marks.busy = true }
            if status.hasProgress { marks.progress = max(marks.progress ?? 0, Int(status.progress)) }
            if !pane.keeperID.isEmpty && pane.state == .running { marks.kept = true }
        }
        return marks
    }

    /// The percentage shown when no pane waits.
    var progressText: String? {
        guard !waiting, let progress else { return nil }
        return "\(progress)%"
    }
}

/// The marks drawn: the spinner while busy, then the amber dot, the progress, or the plain dot.
struct TabMarkView: View {
    let marks: TabMarks
    var dotSize: CGFloat = 7

    var body: some View {
        HStack(spacing: 4) {
            if marks.busy {
                ProgressView().controlSize(.mini).tint(SD.sub)
                    .frame(width: dotSize * 2, height: dotSize * 2)
                    .accessibilityLabel("Working")
            }
            if marks.waiting {
                StatusDot(colour: SD.amber, size: dotSize).accessibilityLabel("Waiting")
            } else if let text = marks.progressText {
                Text(verbatim: text).font(.system(size: dotSize + 4, weight: .semibold, design: .monospaced))
                    .foregroundStyle(SD.tint).monospacedDigit()
            } else if !marks.busy {
                StatusDot(colour: marks.kept ? SD.tint : SD.faint, size: dotSize)
            }
        }
        .fixedSize()
    }
}
