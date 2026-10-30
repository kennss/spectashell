//
//  @file        PaneMenu.swift
//  @description The ⋯ menu of the pane in use, the Mac's, the iPad's and the iPhone's (Docs/design/05-WINDOWS.md §1;
//               ROUND3.md §1.4): Rename Desk…, Send File to Host… (and on the iPad and iPhone Send Photo to Host…),
//               Open Folder in SFTP, Find…, Zoom Pane (Show All Panes while one is), Equalize Splits, Swap with
//               Previous and Next Pane, Move to New Desk, a serial console's Release Port, Reopen Port and Send Break,
//               Close Tab (the tab in use, its pane with its last; 2026-10-29), and End Shell for a shell another
//               device started (2026-10-30).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  Taken out of the iPad's WindowView on 2026-10-25, when the Mac's strip took the menu too (Kennt: the iPad had it and
//  the Mac did not). The splits left it then for buttons of their own in the strip, beside it (WindowTabStrip), as
//  cmux shows them; the iPhone's layout splits nothing. What differs between the platforms — how a file or a photo is
//  picked, how Find reaches the terminal — comes in as closures.
//

import SwiftUI

struct PaneMenu: View {
    let model: WindowModel
    let rename: (WindowTab) -> Void
    /// Picks files and sends them to the host of the pane in use (HostFiles.upload).
    let sendFile: () -> Void
    /// Picks photos to send; nil: none (the Mac, where a photo is dragged from Photos).
    var sendPhoto: (() -> Void)?
    /// Opens the find bar of the pane in use.
    let find: () -> Void

    var body: some View {
        if let tab = model.currentTab {
            Button("Rename Desk…", systemImage: "pencil") { rename(tab) }
            Button("Send File to Host…", systemImage: "doc", action: sendFile).disabled(!model.canSend)
            if let sendPhoto {
                Button("Send Photo to Host…", systemImage: "photo", action: sendPhoto).disabled(!model.canSend)
            }
            Divider()
            Button("Open Folder in SFTP", systemImage: "arrow.up.arrow.down") {
                if let handle = model.focused { model.openFolder(of: handle) }
            }
            .disabled(model.focused?.destination == nil)
            Button("Find…", systemImage: "magnifyingglass", action: find)
            Button(model.isZoomed ? "Show All Panes" : "Zoom Pane",
                   systemImage: model.isZoomed ? "arrow.down.right.and.arrow.up.left"
                       : "arrow.up.left.and.arrow.down.right") { model.toggleZoom() }
                .disabled(!model.canZoom)
            Button("Equalize Splits", systemImage: "square.split.2x2") { model.equalizeSplits() }
                .disabled(!model.canEqualize)
            // The pane in use and its neighbour change places, each with its tabs: left and right in a desk split side
            // by side (Kennt, 2026-10-30), as a pane dragged whole by its grip onto another's middle does.
            if model.canSwapPaneInUse(-1) || model.canSwapPaneInUse(1) {
                Button("Swap with Previous Pane", systemImage: "arrow.left.arrow.right") { model.swapPaneInUse(-1) }
                    .disabled(!model.canSwapPaneInUse(-1))
                Button("Swap with Next Pane", systemImage: "arrow.right.arrow.left") { model.swapPaneInUse(1) }
                    .disabled(!model.canSwapPaneInUse(1))
            }
            if let tab = model.currentTab, tab.tab.panes.count > 1 {
                Button("Move to New Desk", systemImage: "rectangle") { model.moveToNewDesk(tab.tab.focus, of: tab) }
            }
            // A serial console's own (02-CONNECTIONS.md §6): its keeper's bridge reads them from what the app types.
            if let console = model.serialConsoleInUse {
                Divider()
                Button("Release Port", systemImage: "eject") { model.session.control(console, .release) }
                Button("Reopen Port", systemImage: "cable.connector") { model.session.control(console, .reopen) }
                Button("Send Break", systemImage: "bolt") { model.session.control(console, .break) }
            }
            Divider()
            Button("Close Tab", systemImage: "xmark", role: .destructive) { model.closePaneInUse() }
            if model.shellToEndInUse != nil {
                Button("End Shell", systemImage: "stop.circle", role: .destructive) { model.endShellInUse() }
            }
        }
    }
}
