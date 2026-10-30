//
//  @file        WindowTabStrip.swift
//  @description A window's strip of desks, the iPad's and the Mac's (Docs/design/05-WINDOWS.md §1; design README §1):
//               the sidebar's toggle while the sidebar is closed, the sidebar's page first (Hosts, Snippets, …), always
//               there, then a pill per desk — its host's tile, its name, its zoom, its marks — then "+" (New Desk),
//               and at the right, while a desk is in front, the ⋯ menu of the pane in use (PaneMenu), then the bell of
//               the app's notices (Notices.swift) and the right-hand panel's toggle. Each pane's splits and page globe
//               are in its own bar of tabs (PaneTabs.swift).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  Taken out of the iPad's WindowView on 2026-10-25, when the Mac's tabs became the iPad's (Kennt: the system's window
//  tabs, a title row over a row of full-width tabs, were cluttered beside Termius's one row). `TabStripMetrics` sizes it: the
//  iPad's 52-point strip of 36-point pills; the Mac's, in the window's title bar, 52 points too — a unified toolbar's
//  row, the traffic lights in its middle (Kennt, 2026-10-25: at 32 points the tabs sat too close to the top) — with
//  32-point pills, the one in front with its close button and the others with theirs while the pointer is over
//  them, its empty space dragging the window, and its first click in a window not in front acting.
//
//  A pill's menu (right-click, or held on the iPad) closes it, the others, or the tabs whose shells have all ended
//  (TabCloseMenu, the iPhone switcher's cells' menu too).
//
//  A desk is dragged by its pill (PaneDrag.swift, 05-WINDOWS.md §1, 2026-10-30): dropped on another pill it goes before
//  it, on the strip's empty end last, a window's strip on the Mac or an iPad's another's included. A pane's tab dropped
//  on a pill becomes a tab of that desk's pane in use; on the empty end, a desk of its own.
//

import SwiftUI

/// A tab strip's sizes: the iPad's, or the Mac's title bar.
struct TabStripMetrics {
    var height: CGFloat
    var pillHeight: CGFloat
    var text: CGFloat
    var tile: CGFloat
    var button: CGFloat
    var closeButtons: Bool

    static let pad = TabStripMetrics(height: 52, pillHeight: 36, text: 14, tile: 18, button: 34, closeButtons: false)
    static let mac = TabStripMetrics(height: 52, pillHeight: 32, text: 13, tile: 16, button: 28, closeButtons: true)
}

struct WindowTabStrip<Menu: View>: View {
    @Bindable var model: WindowModel
    var metrics: TabStripMetrics
    /// The sidebar is closed: its toggle comes first in the strip.
    let sidebarHidden: Bool
    let toggleSidebar: () -> Void
    /// Room at the leading edge for what the window draws there (the Mac's traffic lights, with the sidebar closed).
    var leadingInset: CGFloat = 0
    /// The right-hand panel's toggle is shown (a terminal tab in front, where the panel fits), and whether it is open.
    let showsPanelToggle: Bool
    let panelOpen: Bool
    let togglePanel: () -> Void
    let rename: (WindowTab) -> Void
    let newTab: () -> Void
    /// The app's notices, under the bell at the strip's right end; nil: none (the tests' windows).
    var attention: Attention?
    /// The ⋯ menu of the pane in use (PaneMenu).
    let menu: () -> Menu
    @State private var hovered: UUID?

    var body: some View {
        HStack(spacing: 6) {
            if sidebarHidden {
                button("sidebar.left", "Show Sidebar", tint: true, action: toggleSidebar)
                    .accessibilityIdentifier("tab.sidebar")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    // A page's name is short and fixed ("Port Forwarding"): it takes its own width, on one line.
                    pill(selected: model.hostsInFront, maxWidth: nil) {
                        Image(systemName: model.page.symbol).font(.system(size: metrics.text - 2)).foregroundStyle(SD.sub)
                        Text(model.page.title).lineLimit(1)
                    }
                    .onTapGesture { model.showsHosts = true }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { model.showsHosts = true }
                    .accessibilityIdentifier("tab.page")
                    ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                        tabPill(tab, index: index)
                    }
                    button("plus", "New Desk", tint: false, action: newTab)
                        .accessibilityIdentifier("tab.new")
                }
            }
            // The strip's empty end: a pane dropped there is a desk of its own, a desk goes last.
            .deskDrop(model: model, desk: nil)
            if !model.hostsInFront {
                // The splits and the page globe are each pane's own, in its bar (PaneTabs.swift, 2026-10-29), as cmux
                // has them; the desk keeps its ⋯ menu.
                SwiftUI.Menu { menu() } label: {
                    Image(systemName: "ellipsis").font(.system(size: metrics.text + 2, weight: .semibold))
                        .foregroundStyle(SD.sub)
                        .frame(width: metrics.button + 4, height: metrics.button)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More")
                .accessibilityIdentifier("tab.menu")
            }
            // The notices, at the top right where they are seen (Kennt, 2026-10-25), on every page and tab.
            if let attention {
                NoticesButton(attention: attention, size: metrics.button, textSize: metrics.text)
            }
            if !model.hostsInFront && showsPanelToggle {
                button("sidebar.right", panelOpen ? "Hide Side Panel" : "Show Side Panel", tint: panelOpen,
                       action: togglePanel)
                    .accessibilityIdentifier("tab.panel")
            }
        }
        .padding(.leading, 10 + (sidebarHidden ? leadingInset : 0))
        .padding(.trailing, 10)
        .frame(height: metrics.height)
        .background(dragArea)
        .modifier(FirstClickActs())
        .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    /// The strip's empty space: on the Mac, where the title bar was, it moves the window.
    @ViewBuilder private var dragArea: some View {
        #if os(macOS)
        SD.win.gesture(WindowDragGesture())
        #else
        SD.win
        #endif
    }

    private func tabPill(_ tab: WindowTab, index: Int) -> some View {
        let selected = !model.hostsInFront && index == model.selected
        return pill(selected: selected, maxWidth: 210) {
            HostTile(look: model.tile(of: tab), size: metrics.tile, radius: metrics.tile * 0.28)
            Text(model.title(of: tab)).lineLimit(1)
            // Telnet is cleartext, and said so wherever it shows (02-CONNECTIONS.md §6).
            if tab.handles.values.contains(where: { $0.console?.kind == .telnet }) {
                Image(systemName: "lock.open").font(.system(size: 10, weight: .semibold)).foregroundStyle(SD.amber)
                    .help("Telnet: not encrypted")
                    .accessibilityLabel("Not encrypted")
            }
            // A pane zoomed: the desk's other panes are hidden, not gone (Zoom Pane, 05-WINDOWS.md §1).
            if tab.tab.isZoomed {
                Image(systemName: "arrow.up.left.and.arrow.down.right").font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(SD.tint)
                    .help("A pane is zoomed; its desk's others are hidden")
                    .accessibilityLabel("Pane zoomed")
            }
            TabMarkView(marks: model.marks(of: tab))
            if metrics.closeButtons && (selected || hovered == tab.id) {
                Button { model.closeTab(at: index) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(SD.sub)
                        .frame(width: 16, height: 16)
                        .background(Circle().fill(SD.field))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close Desk")
                .accessibilityIdentifier("tab.\(index).close")
            }
        }
        .onTapGesture { model.selectTab(index) }
        .paneDrag { PaneDragItem(window: model.id, desk: tab.id, kind: .desk) }
        .deskDrop(model: model, desk: tab)
        .onHover { inside in
            if inside { hovered = tab.id } else if hovered == tab.id { hovered = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isButton)
        // A tap gesture is no action to VoiceOver or a UI test: the pill says what pressing it does.
        .accessibilityAction { model.selectTab(index) }
        .accessibilityLabel(model.title(of: tab))
        .accessibilityIdentifier("tab.\(index)")
        .contextMenu {
            Button("Rename Desk…", systemImage: "pencil") { rename(tab) }
            TabCloseMenu(model: model, tab: tab)
        }
    }

    private func pill(selected: Bool, maxWidth: CGFloat?, @ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 7) { content() }
            .font(.system(size: metrics.text))
            .foregroundStyle(selected ? SD.text : SD.sub)
            .padding(.horizontal, metrics.pillHeight * 0.33)
            .frame(maxWidth: maxWidth, minHeight: metrics.pillHeight)
            .fixedSize(horizontal: true, vertical: false)
            .background(RoundedRectangle(cornerRadius: metrics.pillHeight * 0.28, style: .continuous)
                .fill(selected ? SD.sel : .clear))
            .contentShape(Rectangle())
    }

    /// The globe's menu: the ports the shell in use listens on, each its page beside it; then a page of the web.
    private func button(_ symbol: String, _ label: String, tint: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: metrics.text + 2))
                .foregroundStyle(tint ? SD.tint : SD.sub)
                .frame(width: metrics.button + 4, height: metrics.button)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .help(label)
    }
}

/// What a tab's menu offers for merging and closing — the strip's pills', the iPhone switcher's cells': merging it into
/// another desk (Merge Into), the tab, the others, and the tabs whose shells have all ended (WindowModel.endedTabs: left
/// by shells closed elsewhere or a host that restarted), when there are others than this one.
struct TabCloseMenu: View {
    let model: WindowModel
    let tab: WindowTab

    var body: some View {
        // Its panes beside another desk's (Kennt, 2026-10-30), those of the same host listed first.
        let targets = model.mergeTargets(for: tab)
        if !targets.isEmpty {
            SwiftUI.Menu("Merge Into", systemImage: "rectangle.split.3x1") {
                ForEach(targets, id: \.id) { target in
                    Button(model.title(of: target)) { model.merge(tab, into: target) }
                }
            }
        }
        Button("Close Desk", systemImage: "xmark", role: .destructive) { close { $0 === tab } }
        if model.offersEnd(tab) {
            Button("End Shells", systemImage: "stop.circle", role: .destructive) { model.endShells(of: tab) }
        }
        if model.tabs.count > 1 {
            Button("Close Other Desks", role: .destructive) { close { $0 !== tab } }
        }
        if model.endedTabs.contains(where: { $0 !== tab }) {
            Button("Close Ended Desks", systemImage: "xmark.square", role: .destructive) { model.closeEndedTabs() }
        }
    }

    private func close(where chosen: (WindowTab) -> Bool) {
        for index in model.tabs.indices.reversed() where chosen(model.tabs[index]) { model.closeTab(at: index) }
    }
}

/// On the Mac, a click in a window not in front acts as well as bringing it forward, as a title bar's tabs do.
private struct FirstClickActs: ViewModifier {
    func body(content: Content) -> some View {
        #if os(macOS)
        content.allowsWindowActivationEvents(true)
        #else
        content
        #endif
    }
}
