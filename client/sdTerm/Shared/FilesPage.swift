//
//  @file        FilesPage.swift
//  @description The SFTP page of a window (Docs/design/03-FILES.md §2.1): one pane, or two side by side, each a place —
//               a host or this device — so items dragged from one to the other are copied there, after Termius's SFTP
//               page.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  Each pane is a FilesModel of its own (FilesView), with its own search field; the window's sidebar shows the places of
//  the pane in focus, which a pane takes when the user taps its bar, opens a folder in it or selects in it. The
//  second pane opens empty, as Termius's "Select Host" does, with this device first. The panes are the window's while
//  it is open; what a file manager shows is not saved.
//
//  The iPhone keeps one pane: its screen holds one list.
//

import SDCoreBridge
import SwiftUI

/// A window's file manager: its panes, whether two are shown, and which is in focus.
@MainActor @Observable
final class FilesPanes {
    let left: FilesModel
    let right: FilesModel
    var split = false {
        didSet { if !split { focusedRight = false } }
    }
    var focusedRight = false

    init(session: TerminalSession) {
        left = FilesModel(session: session)
        right = FilesModel(session: session)
    }

    /// The pane the sidebar and what opens a folder act on.
    var focused: FilesModel { split && focusedRight ? right : left }
}

/// The page: one pane, or two.
struct FilesPage: View {
    let panes: FilesPanes
    let connect: ConnectModel
    /// The window's search, the first pane's; the second has its own.
    @Binding var search: String
    /// Whether two panes can be shown (not on the iPhone).
    var canSplit = true
    @State private var otherSearch = ""

    var body: some View {
        @Bindable var panes = panes
        if panes.split {
            HStack(spacing: 0) {
                pane(panes.left, right: false)
                Rectangle().fill(SD.sep).frame(width: 1)
                pane(panes.right, right: true)
            }
        } else {
            FilesView(model: panes.left, connect: connect, search: $search,
                      split: canSplit ? $panes.split : nil)
        }
    }

    private func pane(_ model: FilesModel, right: Bool) -> some View {
        @Bindable var panes = panes
        let focused = panes.focusedRight == right
        return FilesView(model: model, connect: connect, search: right ? $otherSearch : $search,
                         other: right ? panes.left : panes.right, split: $panes.split)
            .overlay(alignment: .top) {
                Rectangle().fill(focused ? SD.tint : .clear).frame(height: 2).allowsHitTesting(false)
            }
            .simultaneousGesture(TapGesture().onEnded { focus(right) })
            .onChange(of: model.path) { focus(right) }
            .onChange(of: model.selection) { if !model.selection.isEmpty { focus(right) } }
            // A container of its own: an identifier on a view that is not an element is given to each element in it,
            // over their own ("files.split" was read as "files.pane.left", 2026-10-25).
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(right ? "files.pane.right" : "files.pane.left")
    }

    private func focus(_ right: Bool) {
        if panes.focusedRight != right { panes.focusedRight = right }
    }
}
