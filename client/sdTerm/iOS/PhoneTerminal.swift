//
//  @file        PhoneTerminal.swift
//  @description The iPhone's terminal (Docs/design/05-WINDOWS.md §1, 04-APP.md §4; design README §4, ROUND3.md §1.4,
//               §3.3, §11.2): one pane at a time under a 48 pt header — back to the tabs, the tab's title over its host
//               and folder, the ⋯ menu and the tab count that opens the switcher — with a strip of chips for a tab of
//               several panes, a sideways swipe to move between them, and the key row's { } opening the snippets sheet.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  A tab split on the iPad keeps its panes here (05-WINDOWS.md §1): the pane in use is shown, the others wait in the
//  strip, and choosing one makes it the pane in use, so the iPad finds the same one in use. The panes are the iPad's
//  (PaneContent, from WindowView), so their state lines, transfers and status line are the same.
//
//  A page beside a shell (05-WINDOWS.md §2) is a pane like a terminal: a chip of its own ("2  :8188"), shown when it is
//  the pane in use. The swipe stays the terminal's, as a page scrolls sideways itself.
//
//  The swipe is the terminal's sideways drag, told apart from its own vertical scrolling by direction: at least
//  `swipeDistance` across and twice as far across as down.
//
//  Under the switcher, the pane in use is covered (PaneContent.covered, PagePane.covered): it puts its keyboard away,
//  and a terminal takes it back when the switcher closes on it.
//

import Snippets
import SwiftUI
import TerminalKit

struct PhoneTerminal<Menu: View>: View {
    @Environment(AppModel.self) private var app
    @Bindable var model: WindowModel
    let tab: WindowTab
    let actions: PhoneWindowActions
    @ViewBuilder var menu: () -> Menu
    /// The pane whose snippets the sheet shows (the key row's { }).
    @State private var snippetsFor: SnippetSheetItem?

    /// How far a sideways swipe goes before it moves to the next pane, in points.
    static var swipeDistance: CGFloat { 70 }

    var body: some View {
        let panes = tab.tab.panes
        VStack(spacing: 0) {
            header
            if panes.count > 1 { paneStrip(panes) }
            if let id = tab.tab.focus.page, let page = tab.tab.pages[id] {
                pagePane(page)
                    .id(tab.tab.focus)
            } else if let handle = tab.focused {
                pane(handle)
                    .id(handle.id)
                    .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { drag in
                        swiped(drag.translation, panes: panes)
                    })
            } else {
                SD.termBg
            }
        }
        // Under the keyboard too: the key row is translucent, and the tabs drawn under the terminal showed through it.
        .background(SD.termBg.ignoresSafeArea())
        .sheet(item: $snippetsFor) { item in
            PhoneSnippetsSheet(handle: item.handle, session: app.session, snippets: app.snippets, connect: app.connect)
        }
    }

    private func pane(_ handle: TerminalHandle) -> PaneContent {
        var pane = actions.pane(handle, tab)
        pane.openSnippets = { snippetsFor = SnippetSheetItem(handle: handle) }
        // Under the switcher, the pane's keyboard goes down: left up, it covered the switcher's lower half and New Tab
        // (Kennt on the iPhone, 2026-10-26).
        pane.covered = model.showsSwitcher
        return pane
    }

    private func pagePane(_ page: WebPage) -> PagePane {
        var pane = actions.page(page, tab)
        pane.covered = model.showsSwitcher
        return pane
    }

    // MARK: Header

    /// README §4's iPhone header: "‹ Hosts", the title over "gpu-box · ~/app", then the bell, ⋯ and the tab count.
    private var header: some View {
        HStack(spacing: 8) {
            Button { model.showsHosts = true } label: {
                HStack(spacing: 3) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                    Text(model.phoneTab.title).font(.system(size: 16))
                }
                .foregroundStyle(SD.tint)
                .frame(minWidth: 70, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("terminal.back")
            Spacer(minLength: 0)
            VStack(spacing: 1) {
                Text(model.title(of: tab)).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                Text(verbatim: subtitle).font(.system(size: 11, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(1)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
            // The notices (Notices.swift), as on Hosts: what a program said, pushed while away too.
            NoticesButton(attention: app.attention, size: 30, textSize: 15)
            SwiftUI.Menu { menu() } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .semibold)).foregroundStyle(SD.text)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(SD.field))
                    .frame(width: 40, height: 44)
            }
            .accessibilityLabel("More")
            .accessibilityIdentifier("terminal.more")
            Button { model.showsSwitcher = true } label: { tabCount }
                .buttonStyle(.plain)
                .accessibilityLabel("\(model.tabs.count) Desks")
                .accessibilityIdentifier("terminal.tabs")
        }
        .padding(.horizontal, 10)
        .frame(height: 48)
        .background(SD.chrome.ignoresSafeArea(edges: .top))
        .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    /// Beside the title, which names the host: what the program calls itself and the folder (TabModel.detail).
    private var subtitle: String {
        guard let handle = tab.focused else { return "" }
        let folder = handle.info.directory.isEmpty ? handle.directory : handle.info.directory
        return tab.tab.detail(focused: handle, hostName: model.hostName(of: handle),
                              folder: folder.isEmpty ? "" : handle.tilde(folder))
    }

    /// The tab count: 28 pt with a 1.6 pt border, and an amber dot while any tab waits (README §4).
    private var tabCount: some View {
        Text(verbatim: String(model.tabs.count))
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .foregroundStyle(SD.text)
            .frame(width: 28, height: 28)
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(SD.text, lineWidth: 1.6))
            .overlay(alignment: .topTrailing) {
                if model.tabs.contains(where: model.isWaiting) {
                    Circle().fill(SD.amber).frame(width: 9, height: 9).offset(x: 3, y: -3)
                }
            }
            .frame(width: 40, height: 44)
            .contentShape(Rectangle())
    }

    // MARK: Panes

    /// ROUND3.md §11.2: a chip per pane — its number, what runs in it, its dot — the one in use selected.
    private func paneStrip(_ panes: [PaneID]) -> some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(panes.enumerated()), id: \.element) { index, pane in
                        switch pane {
                        case .terminal(let id):
                            if let handle = tab.handles[id] { chip(index + 1, handle) }
                        case .page(let id):
                            if let page = tab.tab.pages[id] { chip(index + 1, page) }
                        }
                    }
                }
            }
            Text("swipe to move").font(.system(size: 11)).foregroundStyle(SD.faint).fixedSize()
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(SD.chrome)
        .overlay(alignment: .bottom) { Rectangle().fill(SD.sep).frame(height: 1) }
    }

    private func chip(_ number: Int, _ handle: TerminalHandle) -> some View {
        let program = handle.info.program.isEmpty ? handle.title : handle.info.program
        return chip(number, .terminal(handle.id), program.isEmpty ? "shell" : program) {
            TabMarkView(marks: TabMarks.of([handle]), dotSize: 6)
        }
    }

    /// A page's chip: its port there ("2  :8188"), or the site of a page of the web.
    private func chip(_ number: Int, _ page: WebPage) -> some View {
        chip(number, .page(page.id), page.isWeb ? page.url?.host() ?? "web" : ":\(page.port)") {
            Image(systemName: "globe").font(.system(size: 10))
        }
    }

    private func chip<Mark: View>(_ number: Int, _ pane: PaneID, _ title: String,
                                  @ViewBuilder mark: () -> Mark) -> some View {
        let inUse = tab.tab.focus == pane
        return Button { use(pane) } label: {
            HStack(spacing: 6) {
                Text(verbatim: "\(number)  \(title)")
                    .font(.system(size: 12, design: .monospaced)).lineLimit(1)
                mark()
            }
            .foregroundStyle(inUse ? SD.text : SD.sub)
            .padding(.horizontal, 11)
            .frame(height: 28)
            .background(Capsule().fill(inUse ? SD.sel : SD.field))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("pane.\(number)")
    }

    /// A sideways swipe moves to the pane after (leftwards) or before (rightwards) the one in use.
    private func swiped(_ translation: CGSize, panes: [PaneID]) {
        guard panes.count > 1, abs(translation.width) >= Self.swipeDistance,
              abs(translation.width) >= 2 * abs(translation.height),
              let index = panes.firstIndex(of: tab.tab.focus) else { return }
        let next = index + (translation.width < 0 ? 1 : -1)
        guard panes.indices.contains(next) else { return }
        use(panes[next])
    }

    private func use(_ pane: PaneID) {
        tab.tab.requestFocus(pane)
        model.paneTookKeyboard(pane, in: tab)
    }
}

private struct SnippetSheetItem: Identifiable {
    let handle: TerminalHandle
    var id: UInt64 { handle.id }
}
