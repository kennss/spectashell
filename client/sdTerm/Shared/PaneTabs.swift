//
//  @file        PaneTabs.swift
//  @description A pane's own tabs (Docs/DESIGN.md §6.1, Kennt 2026-10-29, as cmux has them): a pane may hold several
//               shells and pages, one shown; while it holds more than one, a thin bar above it names each — what runs
//               in a shell, a page's title — with the mark of one that waits for the user, and switches, closes,
//               renames and adds them.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-29
//  @lastUpdated 2026-10-29
//
//  A pane of one tab draws no bar, so nothing changes for whoever never adds one. The tab that waits is marked here, and
//  its desk's tab and Running's dot are marked as they always were: the tab's handle is the desk's, shown or not.
//
//  Rename Tab… asks in an alert of the bar's own; an empty name gives the tab back its automatic one
//  (WindowModel.tabTitle). New Tab (+) opens a shell beside the one in use, on its host.
//

import SwiftUI

/// A pane of a desk with its tabs' bar above it, when it holds more than one.
struct PaneStack<Content: View>: View {
    let model: WindowModel
    let tab: WindowTab
    /// The tab the pane shows.
    let shown: PaneID
    @ViewBuilder let content: () -> Content

    var body: some View {
        let tabs = tab.tab.tabs(of: shown)
        VStack(spacing: 0) {
            if tabs.count > 1 { PaneTabBar(model: model, tab: tab, tabs: tabs, shown: shown) }
            content()
        }
    }
}

/// The bar of a pane's tabs.
struct PaneTabBar: View {
    let model: WindowModel
    let tab: WindowTab
    let tabs: [PaneID]
    let shown: PaneID
    @State private var renaming: PaneID?
    @State private var newName = ""

    #if os(macOS)
    private let height: CGFloat = 28
    #else
    private let height: CGFloat = 34
    #endif

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(tabs, id: \.self) { pane in item(pane) }
                }
                .padding(.horizontal, 4)
            }
            Button { model.newTabInPane() } label: {
                Image(systemName: "plus").font(.system(size: 11, weight: .semibold)).foregroundStyle(SD.sub)
                    .frame(width: 26, height: height - 6).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("New Tab")
            .accessibilityLabel("New Tab")
        }
        .frame(height: height)
        .background(SD.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
        .alert("Rename Tab", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $newName)
            Button("Rename") { if let renaming { model.renameTab(renaming, in: tab, to: newName) } }
            Button("Clear Name") { if let renaming { model.renameTab(renaming, in: tab, to: "") } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("An empty name names it after what it shows.")
        }
    }

    private func item(_ pane: PaneID) -> some View {
        let selected = pane == shown
        let waiting = pane.terminal.flatMap { tab.handles[$0] }?.attention.waiting == true
        let title = model.tabTitle(pane, in: tab)
        return HStack(spacing: 6) {
            Image(systemName: pane.page != nil ? "globe" : "terminal")
                .font(.system(size: 10.5)).foregroundStyle(selected ? SD.tint : SD.faint)
            Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? SD.text : SD.sub).lineLimit(1)
            if waiting { StatusDot(colour: SD.amber, size: 6) }
            if selected {
                Button { model.close(pane) } label: {
                    Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(SD.sub)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Tab")
            }
        }
        .padding(.horizontal, 9)
        .frame(height: height - 6)
        .frame(maxWidth: 200)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(selected ? SD.sel : .clear))
        .contentShape(Rectangle())
        .onTapGesture { model.showTab(pane, in: tab) }
        .contextMenu {
            Button("Rename Tab…", systemImage: "pencil") {
                newName = tab.tab.tabNames[pane] ?? ""
                renaming = pane
            }
            Button("Close Tab", systemImage: "xmark", role: .destructive) { model.close(pane) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.showTab(pane, in: tab) }
        .accessibilityLabel(waiting ? "\(title), waiting" : title)
        .accessibilityIdentifier("paneTab.\(title)")
    }
}
