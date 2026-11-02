//
//  @file        PaneTabs.swift
//  @description A pane's own tabs (Docs/design/05-WINDOWS.md §1, Kennt 2026-10-29, as cmux has them): every pane of a
//               desk has a thin bar above it naming its tabs — what runs in a shell, a page's title — with the mark of
//               one that waits for the user, which switches, closes and renames them; and at its right the pane's own
//               buttons: New Tab, a page (a port of its shell, or the web) as a tab, its two splits, Move to New Desk,
//               and Zoom Pane.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-29
//  @lastUpdated 2026-11-02
//
//  The bar is there with one tab too (Kennt, 2026-10-29: "each split gets its tabs, as in cmux"; the first build showed
//  it from two tabs on, so it was not seen). Its buttons first make their pane the one in use, then act as the menus
//  do on it; until then the splits and the globe were the desk strip's, about whichever pane was in use. The tab that
//  waits is marked here, and its desk and Running's dot are marked as they always were.
//
//  Rename Tab… asks in an alert of the bar's own; an empty name gives the tab back its automatic one
//  (WindowModel.tabTitle). New Tab (+) opens a shell beside the one in use, on its host.
//
//  A tab is dragged from the bar to another place (PaneDrag.swift, 05-WINDOWS.md §1, 2026-10-30): a tab of the bar
//  takes it before itself, the bar's empty end last, and the pane below splits on the side it is dropped near or takes
//  it as a tab in its middle. The pane itself, with all its tabs, is dragged by the grip at the bar's start or the
//  bar's empty part: beside another pane it moves there, on another's middle the two change places (Kennt,
//  2026-10-30: "sometimes I want a new pane, sometimes only to move one").
//
//  Zoom Pane (05-WINDOWS.md §1, Kennt 2026-10-30) draws the pane alone over the whole desk, and back: its button is the
//  bar's last, filled in the tint while zoomed, and a double-click (a double tap on the iPad) on the bar's empty part
//  does it too — the quicker way by hand, as a window's title bar zooms a Mac window. The double-click is on the empty
//  part alone, a filler after the tabs as wide as what is left of the bar, never around the tabs: put on the bar, every
//  tab's click waited to learn it was no double-click — the tab was shown about 360 ms after the mouse went up on the
//  Mac (Kennt, 2026-11-02: "about half a second"; the tap's event was that old when it arrived).
//

import SwiftUI

/// A pane of a desk with the bar of its tabs above it.
struct PaneStack<Content: View>: View {
    let model: WindowModel
    let tab: WindowTab
    /// The tab the pane shows.
    let shown: PaneID
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            PaneTabBar(model: model, tab: tab, tabs: tab.tab.tabs(of: shown), shown: shown)
            content().paneDrop(model: model, tab: tab, shown: shown)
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
    /// The width of the bar's tabs' part, so its empty end fills what the tabs leave.
    @State private var barWidth: CGFloat = 0

    #if os(macOS)
    private let height: CGFloat = 28
    #else
    private let height: CGFloat = 34
    #endif

    var body: some View {
        HStack(spacing: 0) {
            // The pane's grip: the pane dragged whole.
            Image(systemName: "line.3.horizontal")
                .font(.system(size: 10, weight: .semibold)).foregroundStyle(SD.faint)
                .frame(width: 18, height: height - 6).contentShape(Rectangle())
                .paneDrag { PaneDragItem(window: model.id, desk: tab.id, kind: .whole(shown)) }
                .help("Drag to Move the Pane")
                .accessibilityLabel("Move the Pane")
                .padding(.leading, 2)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(tabs, id: \.self) { pane in item(pane) }
                    // The bar's empty end, beside the tabs, not around them (see the notes): a double-click zooms.
                    Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
                        .onTapGesture(count: 2) { if zooms { zoom() } }
                }
                .padding(.horizontal, 4)
                .frame(minWidth: barWidth, alignment: .leading)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
            // A tab dropped on the bar's empty end goes last; a drag from it moves the pane.
            .paneTabDrop(model: model, tab: tab, shown: shown, before: nil)
            .contentShape(Rectangle())
            .paneDrag { PaneDragItem(window: model.id, desk: tab.id, kind: .whole(shown)) }
            paneButton("plus", "New Tab") { model.newTabInPane() }
            SwiftUI.Menu { pageMenu } label: {
                Image(systemName: "globe").font(.system(size: 12)).foregroundStyle(SD.sub)
                    .frame(width: 26, height: height - 6).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .simultaneousGesture(TapGesture().onEnded { model.usePane(shown, in: tab) })
            .help("Open a Page as a Tab")
            .accessibilityLabel("Open a Page as a Tab")
            if model.canSplit {
                paneButton("rectangle.split.2x1", "Split Left and Right") { model.split(along: .horizontal) }
                paneButton("rectangle.split.1x2", "Split Top and Bottom") { model.split(along: .vertical) }
            }
            // Out of a desk of several panes or tabs, the tab shown into a desk of its own (Kennt, 2026-10-30); a desk's
            // menu merges it back (Merge Into).
            if tab.tab.panes.count > 1 {
                paneButton("rectangle", "Move to New Desk") { model.moveToNewDesk(shown, of: tab) }
            }
            if zooms {
                let zoomed = tab.tab.isZoomed
                paneButton(zoomed ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                           zoomed ? "Show All Panes" : "Zoom Pane", tint: zoomed) { model.toggleZoom() }
            }
        }
        .padding(.trailing, 4)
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

    /// Whether the pane can be zoomed, or is: the desk has several panes, drawn side by side (not the iPhone's layout).
    private var zooms: Bool { tab.tab.canZoom && !model.showsPanesOneAtATime }

    /// Zooms this pane, or shows the desk's panes again.
    private func zoom() {
        model.usePane(shown, in: tab)
        model.toggleZoom()
    }

    /// A button of the pane's own: it makes the pane the one in use, then does `action` there; `tint` marks it on.
    private func paneButton(_ symbol: String, _ label: String, tint: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button {
            model.usePane(shown, in: tab)
            action()
        } label: {
            Image(systemName: symbol).font(.system(size: 12)).foregroundStyle(tint ? SD.tint : SD.sub)
                .frame(width: 26, height: height - 6).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
    }

    /// A page as a tab of this pane: a port its shell listens on, or the web.
    @ViewBuilder private var pageMenu: some View {
        let shell = tabs.compactMap(\.terminal).compactMap { tab.handles[$0] }.first
        if let shell, !shell.info.ports.isEmpty {
            Section("Ports of This Shell") {
                ForEach(shell.info.ports, id: \.port) { port in
                    Button(port.process.isEmpty ? ":\(port.port)" : ":\(port.port) · \(port.process)") {
                        model.usePane(shown, in: tab)
                        model.openPage(port: Int(port.port), path: "/", beside: shell, in: tab, asTab: true)
                    }
                }
            }
        }
        Button("Web Page", systemImage: "globe") {
            model.usePane(shown, in: tab)
            model.openWebTab(in: tab, pane: shown)
        }
    }

    private func item(_ pane: PaneID) -> some View {
        let selected = pane == shown
        let handle = pane.terminal.flatMap { tab.handles[$0] }
        let waiting = handle?.attention.waiting == true
        let trouble = handle?.needsUser == true
        let title = model.tabTitle(pane, in: tab)
        return HStack(spacing: 6) {
            Image(systemName: pane.page != nil ? "globe" : "terminal")
                .font(.system(size: 10.5)).foregroundStyle(selected ? SD.tint : SD.faint)
            Text(title).font(.system(size: 12, weight: selected ? .semibold : .regular))
                .foregroundStyle(selected ? SD.text : SD.sub).lineLimit(1)
            if trouble {
                TroubleMark(size: 6)
            } else if waiting {
                StatusDot(colour: SD.amber, size: 6)
            }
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
        .paneDrag { PaneDragItem(window: model.id, desk: tab.id, kind: .pane(pane)) }
        .paneTabDrop(model: model, tab: tab, shown: shown, before: pane)
        .contextMenu {
            Button("Rename Tab…", systemImage: "pencil") {
                newName = tab.tab.tabNames[pane] ?? ""
                renaming = pane
            }
            Button("Close Tab", systemImage: "xmark", role: .destructive) { model.close(pane) }
            if WindowModel.offersEnd(handle), let id = pane.terminal {
                Button("End Shell", systemImage: "stop.circle", role: .destructive) { model.endShell(id) }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.showTab(pane, in: tab) }
        .accessibilityLabel(trouble ? "\(title), needs you" : waiting ? "\(title), waiting" : title)
        .accessibilityIdentifier("paneTab.\(title)")
    }
}
