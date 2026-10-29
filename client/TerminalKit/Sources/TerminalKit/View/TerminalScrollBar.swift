//
//  @file        TerminalScrollBar.swift
//  @description A terminal's scroll bar, drawn as the platform's overlay scroller: a rounded knob whose length is the
//               share of the lines held that the view shows, over the terminal's right edge while it scrolls, or on a
//               track at its right. A press in the track pages towards the pointer and repeats while held; the knob
//               drags.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-20
//  @lastUpdated 2026-10-30
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalScrollBar.swift on 2026-10-23.
//  Changed: drawn as the platform's overlay scroller (Docs/design/01-DESIGN.md §6: the look is the platform's), not as
//  dtterm's bevelled bar with arrows at both ends (SiliconDesk's Docs/SDTERM-2.md §5.2), so it has no line arrows; its
//  state, geometry and behaviours are kept. The knob is the terminal's text colour, so it reads on every colour scheme
//  whatever the system's appearance.
//
//  The view core reports where it is scrolled (TerminalScrollState): only the bar observes it, so output that moves the
//  live screen redraws the bar and nothing else of the pane. The model holds the whole history (SiliconDesk's
//  PROTOCOL.md §7.3), so the knob is exact once it has it all; older history still arriving after an attach shrinks it.
//
//  While a full-screen program is on the alternate screen there is no history: the program scrolls itself (Claude
//  Code's full-screen mode, less, vim) with the wheel. A bar shown while scrolling takes no room and does not show
//  there; one shown always keeps its place — the terminal's width must not change as a program enters the alternate
//  screen — empty and disabled, as iTerm2's and Terminal's legacy scrollers are.
//
//  By default the bar shows over the terminal's right edge only while the view scrolls or is scrolled back, as the
//  platforms' own scroll bars do, so it takes none of the terminal's width (TerminalScrollBarSlot; Kennt, 2026-10-20:
//  the iPad's way, on the Mac too). On an iPad or iPhone it is wider, to touch.
//
//  Repeating: a press in the track pages once, then after 0.35 s every 0.05 s until the knob is under the pointer (as
//  SiliconDesk's bar did, after Motif's).
//

import SwiftUI

/// Where a terminal's view is scrolled, for its scroll bar (the view core writes it, TerminalViewCore.publishScroll).
@MainActor @Observable
final class TerminalScrollState {
    /// The line (history then screen) at the view's top, and the top of the live screen: the view is at the bottom
    /// when they are equal.
    var top = 0
    var liveTop = 0
    /// Rows the view shows.
    var rows = 1
    /// A full-screen program is on the alternate screen: nothing to scroll.
    var alternate = false
    /// When the user last scrolled the view, for a bar shown only while scrolling.
    var movedAt = Date.distantPast
    /// Scrolls by lines (positive: towards older lines), or to put a line at the top.
    @ObservationIgnored var scrollBy: (Int) -> Void = { _ in }
    @ObservationIgnored var scrollTo: (Int) -> Void = { _ in }

    var scrolledBack: Bool { top < liveTop }
    /// The view has history to scroll: the slider shows.
    var canScroll: Bool { !alternate && liveTop > 0 }
}

/// Where the slider is in a trough of `length` points: its length is the shown share, its start the scrolled share.
struct TerminalScrollGeometry {
    let top: Int
    let liveTop: Int
    let rows: Int
    let length: CGFloat
    var minimumSlider: CGFloat = 14

    var sliderLength: CGFloat {
        let total = liveTop + rows
        guard liveTop > 0, total > 0 else { return length }
        return min(length, max(minimumSlider, length * CGFloat(rows) / CGFloat(total)))
    }

    var sliderStart: CGFloat {
        guard liveTop > 0 else { return 0 }
        return (length - sliderLength) * CGFloat(min(max(top, 0), liveTop)) / CGFloat(liveTop)
    }

    /// The top line for a slider starting at `start`.
    func top(forSliderStart start: CGFloat) -> Int {
        let room = length - sliderLength
        guard liveTop > 0, room > 0 else { return liveTop }
        return Int((min(max(start, 0), room) / room * CGFloat(liveTop)).rounded())
    }
}

/// The bar itself: a knob in the terminal's text colour (`ink`), on a track in its background when the bar stands beside
/// the terminal (`track`), over the text with none while it only shows when scrolling.
struct TerminalScrollBar: View {
    let state: TerminalScrollState
    let width: CGFloat
    let ink: Color
    let track: Color?
    /// What is held down: the track side that repeats, or the knob being dragged.
    @State private var press = TerminalScrollPress()
    @State private var hovering = false

    /// The knob's inset from the bar's ends, points.
    static let inset: CGFloat = 3

    /// The knob's width: thin at rest, wider under the pointer or held, as the platforms' overlay scrollers grow.
    private var knobWidth: CGFloat {
        #if os(macOS)
        hovering || press.part != nil ? 11 : 7
        #else
        hovering || press.part != nil ? 10 : 6
        #endif
    }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let knob = slider(height: height)
            ZStack(alignment: .topLeading) {
                if let track {
                    Rectangle().fill(track)
                    // The hairline the platforms' legacy scrollers have between the content and the track.
                    Rectangle().fill(ink.opacity(0.12)).frame(width: 1)
                }
                if state.canScroll {
                    Capsule()
                        .fill(ink.opacity(press.part == .slider ? 0.6 : (hovering ? 0.5 : 0.4)))
                        .frame(width: knobWidth, height: knob.sliderLength)
                        .offset(x: (width - knobWidth) / 2, y: Self.inset + knob.sliderStart)
                }
            }
            .frame(width: width, height: height, alignment: .topLeading)
            .contentShape(Rectangle())
            .animation(.easeOut(duration: 0.12), value: knobWidth)
            .onHover { hovering = $0 }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .local)
                .onChanged { drag in pressed(at: drag.startLocation, now: drag.location, height: height) }
                .onEnded { _ in press.end() })
        }
        .frame(width: width)
        .accessibilityElement()
        .accessibilityLabel("Scroll bar")
        .accessibilityValue(state.canScroll ? "\(Int(100 * Double(state.top) / Double(max(1, state.liveTop)))) %" : "")
        .accessibilityAdjustableAction { direction in
            state.scrollBy(direction == .increment ? -(state.rows - 1) : state.rows - 1)
        }
    }

    private func slider(height: CGFloat) -> TerminalScrollGeometry {
        TerminalScrollGeometry(top: state.top, liveTop: state.liveTop, rows: state.rows,
                               length: max(0, height - 2 * Self.inset))
    }

    /// A press at `start`, the pointer now at `now`: picks what it holds the first time, then follows the pointer.
    private func pressed(at start: CGPoint, now: CGPoint, height: CGFloat) {
        guard state.canScroll else { return }
        let geometry = slider(height: height)
        if press.part == nil {
            let along = start.y - Self.inset
            if along >= geometry.sliderStart, along <= geometry.sliderStart + geometry.sliderLength {
                press.part = .slider
                press.grab = along - geometry.sliderStart
            } else {
                let up = along < geometry.sliderStart
                press.begin(up ? .pageUp : .pageDown) { [state, press] in
                    // A page at a time towards the pointer, until the knob is under it.
                    let now = slider(height: height)
                    let pointer = press.pointer - Self.inset
                    if up ? pointer >= now.sliderStart : pointer <= now.sliderStart + now.sliderLength {
                        return
                    }
                    state.scrollBy(up ? state.rows - 1 : -(state.rows - 1))
                }
            }
        }
        press.pointer = now.y
        if press.part == .slider {
            state.scrollTo(geometry.top(forSliderStart: now.y - Self.inset - press.grab))
        }
    }
}

/// What a press on the bar holds, and the timer that repeats it: once, then after 0.35 s every 0.05 s.
@MainActor @Observable
final class TerminalScrollPress {
    enum Part { case pageUp, pageDown, slider }

    /// Observed: a held knob is drawn darker and wider.
    var part: Part?
    /// Where in the knob it was grabbed, points from its start.
    @ObservationIgnored var grab: CGFloat = 0
    /// The pointer, points from the bar's top.
    @ObservationIgnored var pointer: CGFloat = 0
    @ObservationIgnored private var timer: Timer?

    func begin(_ part: Part, step: @escaping @MainActor () -> Void) {
        self.part = part
        step()
        timer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.part == part else { return }
                self.timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { _ in
                    MainActor.assumeIsolated { step() }
                }
            }
        }
    }

    func end() {
        part = nil
        timer?.invalidate()
        timer = nil
    }
}

/// The bar beside a terminal as the setting has it: always at its right (taking its width), only over its right edge
/// while it scrolls or is scrolled back, or none. `ink` and `background` are the terminal's text and background colours.
struct TerminalScrollBarSlot: View {
    let state: TerminalScrollState
    let setting: TerminalScrollBarSetting
    let ink: Color
    let background: Color
    /// The bar shows for a moment after the user scrolls (`whileScrolling`).
    @State private var recentlyMoved = false

    /// The Mac's legacy scroller width; wide enough for a finger on an iPad or iPhone.
    static var width: CGFloat {
        #if os(macOS)
        15
        #else
        22
        #endif
    }

    var body: some View {
        switch setting {
        case .shown:
            TerminalScrollBar(state: state, width: Self.width, ink: ink, track: background)
        case .whileScrolling:
            ZStack(alignment: .trailing) {
                if state.canScroll && (state.scrolledBack || recentlyMoved) {
                    TerminalScrollBar(state: state, width: Self.width, ink: ink, track: nil)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: state.scrolledBack || recentlyMoved)
            .task(id: state.movedAt) {
                guard state.movedAt != .distantPast else { return }
                recentlyMoved = true
                try? await Task.sleep(for: .seconds(1.5))
                if !Task.isCancelled { recentlyMoved = false }
            }
        case .off:
            EmptyView()
        }
    }
}
