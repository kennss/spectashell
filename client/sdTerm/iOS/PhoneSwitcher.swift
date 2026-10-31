//
//  @file        PhoneSwitcher.swift
//  @description The iPhone's tab switcher (design ROUND3.md §11.1): the window's tabs in a two-column grid under
//               "5 Tabs" and Done — a tab whose shell runs here as a 170 pt picture of its screen, one that does not as
//               a 96 pt card saying where it is and what it is — each with its host's tile, title and dot; a tab swiped
//               away closes, and a tab held offers Close Tab, Close Other Tabs and Close Ended Tabs, as the iPad's
//               strip does; New Tab at the foot.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-31
//
//  The picture is the screen's last lines as text (RunningShells.lastLines), as a Running card shows them: drawing the
//  terminal itself small would cost a renderer per tab for a glance. A tab that waits for the user is ringed in amber.
//  The card says what the pane's state line would ("Another device took this shell over"), with its host and folder.
//
//  Closing a tab hangs up its shells, as Close Tab does; their keepers keep them (WindowModel.closeTab). The menu is
//  there because a swipe is not found by looking (Kennt on the iPhone, 2026-10-26: one would hold a tab and expect a
//  menu); it is how tabs left by shells that ended go, all at once.
//
//  A tab held and dragged onto another goes before it (PaneDrag.swift, 05-WINDOWS.md §1): the iPhone moves desks only,
//  as it shows one pane at a time.
//

import SwiftUI
import TerminalKit

struct PhoneSwitcher: View {
    @Bindable var model: WindowModel
    /// New Tab: on the host of the pane in use, else Hosts (WindowView).
    let newTab: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(model.tabs.count == 1 ? "1 Desk" : "\(model.tabs.count) Desks")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Button("Done") { model.showsSwitcher = false }
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityIdentifier("switcher.done")
            }
            .padding(.horizontal, 18)
            .frame(height: 48)
            ScrollView {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)],
                          spacing: 14) {
                    ForEach(Array(model.tabs.enumerated()), id: \.element.id) { index, tab in
                        SwitcherCell(model: model, tab: tab, inFront: index == model.selected) {
                            model.selectTab(index)
                            model.showsSwitcher = false
                        } close: {
                            if let index = model.tabs.firstIndex(where: { $0 === tab }) { model.closeTab(at: index) }
                        }
                        .contextMenu { TabCloseMenu(model: model, tab: tab) }
                        // Dragged onto another tab, it goes before it (05-WINDOWS.md §1, 2026-10-30).
                        .paneDrag { PaneDragItem(window: model.id, desk: tab.id, kind: .desk) }
                        .deskDrop(model: model, desk: tab)
                        // One element per tab, a button, as VoiceOver and the tests find it.
                        .accessibilityElement(children: .combine)
                        .accessibilityAddTraits(.isButton)
                        .accessibilityIdentifier("switcher.tab.\(index)")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
            }
            HStack {
                Text("Hold a desk, or swipe it away, to close it").font(.system(size: 12.5)).foregroundStyle(SD.faint)
                Spacer()
                Button(action: newTab) { Label("New Desk", systemImage: "plus") }
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityIdentifier("switcher.new")
            }
            .padding(.horizontal, 18)
            .frame(height: 52)
            .background(SD.chrome.ignoresSafeArea(edges: .bottom))
            .overlay(alignment: .top) { Rectangle().fill(SD.sep).frame(height: 1) }
        }
        .background(SD.bg.ignoresSafeArea())
    }
}

/// One tab of the switcher: its picture or card, then its tile, title and dot; tapped, it comes to the front; swiped
/// sideways far enough, it closes.
private struct SwitcherCell: View {
    @Bindable var model: WindowModel
    let tab: WindowTab
    /// The tab in front when the switcher opened: ringed in tint.
    let inFront: Bool
    let open: () -> Void
    let close: () -> Void
    @State private var offset: CGFloat = 0

    /// How far a tab is swiped before it closes, in points.
    private static let closeDistance: CGFloat = 90

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let handle = tab.focused, PaneState.of(handle, hostName: model.hostName(of: handle)) == nil {
                picture(handle)
            } else {
                card
            }
            HStack(spacing: 6) {
                HostTile(look: model.tile(of: tab), size: 16, radius: 4)
                Text(model.title(of: tab)).font(.system(size: 13, weight: .medium)).lineLimit(1)
                Spacer(minLength: 0)
                TabMarkView(marks: model.marks(of: tab))
            }
        }
        .contentShape(Rectangle())
        .offset(x: offset)
        .opacity(1 - min(abs(offset) / (Self.closeDistance * 2), 0.6))
        .onTapGesture(perform: open)
        .gesture(DragGesture(minimumDistance: 16).onChanged { drag in
            // Only a sideways drag moves the tab; a vertical one scrolls the grid.
            if abs(drag.translation.width) > abs(drag.translation.height) { offset = drag.translation.width }
        }.onEnded { drag in
            if abs(drag.translation.width) >= Self.closeDistance {
                withAnimation(.snappy(duration: 0.2)) { offset = drag.translation.width < 0 ? -400 : 400 }
                close()
            } else {
                withAnimation(.snappy(duration: 0.2)) { offset = 0 }
            }
        })
    }

    /// The screen's last lines in the terminal's colours; amber ring while it waits, tint for the tab in front.
    private func picture(_ handle: TerminalHandle) -> some View {
        let waiting = model.isWaiting(tab)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(RunningShells.lastLines(handle.model, count: 14).enumerated()), id: \.offset) { _, line in
                Text(verbatim: line.isEmpty ? " " : line).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .font(.system(size: 8, design: .monospaced))
        .foregroundStyle(SD.termFg)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 170)
        .background(SD.termBg)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(waiting ? SD.amber : inFront ? SD.tint : SD.cardBd, lineWidth: waiting || inFront ? 2 : 1))
    }

    /// Where the tab's shell is and what it is, when it does not run here (ROUND3.md §11.1).
    private var card: some View {
        let handle = tab.focused
        let host = handle.map { model.hostName(of: $0) } ?? ""
        let state = handle.flatMap { PaneState.of($0, hostName: host) }
        let folder = handle.map { $0.directory.isEmpty ? "" : $0.tilde($0.directory) } ?? ""
        return VStack(alignment: .leading, spacing: 4) {
            Text(state?.title ?? "No shell").font(.system(size: 12.5, weight: .semibold)).lineLimit(2)
            Text(verbatim: [host, folder].filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.system(size: 11, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .frame(height: 96)
        .sdCard(radius: 12)
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(inFront ? SD.tint : .clear, lineWidth: 2))
    }
}
