//
//  @file        SDComponents.swift
//  @description The small pieces sdTerm's screens are built from (design handoff, README.md and ROUND3.md): host and
//               group tiles, status dots, section headings, cards, buttons and the search field.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-01
//
//  Sizes are the design's points. A host tile is a rounded square with the kind's icon (HostIcons.xcassets, drawn by
//  scripts/make-host-icons.py) on the host's colour — the kind's letter it had said nothing anyone could read (Kennt,
//  2026-10-25) — or a glyph of the app's own, and a keeper badge (a tint dot ringed in the card's colour) when the
//  host keeps shells running, and at its top right the logo of the host's operating system (OSLogo; Simple Icons', on
//  the brand's colour) when it is known; a group tile draws a 2×2 grid of squares in the group's hue.
//

import SwiftUI
import Hosts
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// What a tile shows: a host's kind, or a glyph of the app's own (the empty book's "$_", a gone shell's "■").
enum TileFace: Hashable {
    case kind(HostKind)
    case glyph(String)
}

/// A host's tile as it is drawn: its face on its colour, and the logo of its operating system as a badge when known.
struct TileLook: Hashable {
    var face: TileFace
    var colour: TileColour
    /// The host's operating system as SDCore's probe names it ("ubuntu", "synology", "macos"…); nil: not known.
    var os: String?
    /// The user chose the kind (the host editor's Kind): its icon is the tile, the logo a badge.
    var chosen = false

    static func kind(_ kind: HostKind, _ colour: TileColour) -> TileLook { TileLook(face: .kind(kind), colour: colour) }
    static func glyph(_ glyph: String, _ colour: TileColour) -> TileLook { TileLook(face: .glyph(glyph), colour: colour) }
    /// The system whose logo is the whole tile, as Termius shows a host (Kennt, 2026-10-25): any host whose system has
    /// a logo, unless the user chose its kind, whose icon then stays with the logo as a badge; nil for a glyph.
    var logo: String? {
        guard case .kind = face, !chosen, let os, OSLogo.exists(os) else { return nil }
        return os
    }

    /// A saved host's.
    static func of(_ host: SavedHost) -> TileLook {
        TileLook(face: .kind(host.shownKind), colour: host.shownColour, os: TileLook.os(host.os, system: host.system),
                 chosen: host.kind != nil)
    }

    /// A host's system for its logo: the probe's, else a Mac's, which `uname -s` names alone (a host seen before the
    /// probe, 2026-10-25); nil when neither says.
    static func os(_ os: String, system: String) -> String? {
        if !os.isEmpty { return os }
        return system == "Darwin" ? "macos" : nil
    }
}

/// A host's tile: its kind on its colour.
struct HostTile: View {
    let look: TileLook
    var size: CGFloat = 36
    var radius: CGFloat = 10
    /// Shows the keeper badge.
    var keeps = false

    var body: some View {
        let tile = SD.tile(look.colour)
        let logo = look.logo
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(logo.map { Color("os.\($0).fill") } ?? tile.bg)
            .frame(width: size, height: size)
            .overlay {
                if let logo {
                    // The system's logo is the tile, on its brand's colour, as Termius shows it (Kennt, 2026-10-25).
                    Image("os.\(logo)")
                        .resizable()
                        .renderingMode(.template)
                        .interpolation(.high)
                        .frame(width: size * 0.58, height: size * 0.58)
                        .foregroundStyle(Color("os.\(logo).mark"))
                } else {
                    face(tile.fg)
                }
            }
            .overlay(alignment: .topTrailing) {
                // A kind of its own (a GPU server, a NAS…) keeps its icon and wears the system's logo, where there is
                // room for it (not on a tab's tile).
                if logo == nil, size >= 22, let os = look.os, OSLogo.exists(os) {
                    OSLogo(os: os, size: size * 0.5)
                        .offset(x: size * 0.14, y: -size * 0.14)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if keeps {
                    // The keeper badge (the handoff's README): green as a running shell's dot on a Running card, in
                    // the same place, so it says in words which it is — a review of 2026-10-27 read it as "the host
                    // can be reached".
                    Circle()
                        .fill(SD.alive)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().stroke(SD.card, lineWidth: 2.5))
                        .offset(x: 3, y: 3)
                        .help(Self.keepsHelp)
                        .accessibilityLabel(Self.keepsHelp)
                }
            }
    }

    /// What the keeper badge means.
    static let keepsHelp = "Keeps shells: they go on running on this host when you leave"

    @ViewBuilder private func face(_ fg: Color) -> some View {
        switch look.face {
        case .kind(let kind):
            let side = size * HostKind.iconShare(tile: size)
            Image(kind.iconName)
                .resizable()
                .renderingMode(.template)
                .interpolation(.high)
                .frame(width: side, height: side)
                .foregroundStyle(fg)
                .accessibilityLabel(kind.name)
        case .glyph(let glyph):
            Text(glyph)
                .font(.system(size: size * 0.42, weight: .bold, design: .monospaced))
                .foregroundStyle(fg)
        }
    }
}

extension HostTile {
    init(host: SavedHost, size: CGFloat = 36, radius: CGFloat = 10, keeps: Bool = false) {
        self.init(look: .of(host), size: size, radius: radius, keeps: keeps)
    }

    init(glyph: String, colour: TileColour, size: CGFloat = 36, radius: CGFloat = 10) {
        self.init(look: .glyph(glyph, colour), size: size, radius: radius)
    }
}

/// An operating system's logo as a host tile's badge (HostIcons.xcassets, `os.<name>`): a circle of the brand's colour,
/// ringed in the card's, with the logo in white or black, whichever reads on it.
struct OSLogo: View {
    let os: String
    let size: CGFloat

    var body: some View {
        Circle()
            .fill(Color("os.\(os).fill"))
            .overlay {
                Image("os.\(os)")
                    .resizable()
                    .renderingMode(.template)
                    .interpolation(.high)
                    .frame(width: size * 0.58, height: size * 0.58)
                    .foregroundStyle(Color("os.\(os).mark"))
            }
            .overlay(Circle().stroke(SD.card, lineWidth: 2))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }

    /// Whether `os` has a logo; one the probe names but sdTerm has none for shows no badge.
    static func exists(_ os: String) -> Bool {
        #if os(macOS)
        NSImage(named: "os.\(os)") != nil
        #else
        UIImage(named: "os.\(os)") != nil
        #endif
    }
}

extension HostKind {
    /// The kind's icon in HostIcons.xcassets.
    var iconName: String { "kind." + rawValue }

    /// How much of a tile its icon takes: more on a small tile (a tab's, the iPhone switcher's), whose icon's inner
    /// lines would otherwise run together.
    static func iconShare(tile size: CGFloat) -> CGFloat { size <= 18 ? 0.62 : 0.55 }
}

/// A group's tile: four squares in its hue.
struct GroupTile: View {
    let colour: TileColour
    var size: CGFloat = 32
    /// The cloud whose machines the group holds (06-SYNC.md §2): its logo on its brand's colour is the tile.
    var provider: CloudProvider?

    var body: some View {
        let tile = SD.tile(colour)
        if let provider {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(Color("provider.\(provider.rawValue).fill"))
                .frame(width: size, height: size)
                .overlay {
                    Image("provider.\(provider.rawValue)")
                        .resizable()
                        .renderingMode(.template)
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: size * 0.6, height: size * 0.6)
                        .foregroundStyle(Color("provider.\(provider.rawValue).mark"))
                }
                .accessibilityLabel(provider.name)
        } else {
            squares(tile)
        }
    }

    private func squares(_ tile: (bg: Color, fg: Color)) -> some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(tile.bg)
            .frame(width: size, height: size)
            .overlay {
                let square = size * 0.2
                Grid(horizontalSpacing: size * 0.09, verticalSpacing: size * 0.09) {
                    GridRow {
                        RoundedRectangle(cornerRadius: 2).fill(tile.fg).frame(width: square, height: square)
                        RoundedRectangle(cornerRadius: 2).fill(tile.fg.opacity(0.55)).frame(width: square, height: square)
                    }
                    GridRow {
                        RoundedRectangle(cornerRadius: 2).fill(tile.fg.opacity(0.55)).frame(width: square, height: square)
                        RoundedRectangle(cornerRadius: 2).fill(tile.fg).frame(width: square, height: square)
                    }
                }
            }
    }
}

/// A status dot: amber waiting, tint alive in a keeper, faint idle.
struct StatusDot: View {
    let colour: Color
    var size: CGFloat = 8

    var body: some View {
        Circle().fill(colour).frame(width: size, height: size)
    }
}

/// A library page's title and what it holds, as its body's first line. The Mac shows only what it holds: the strip's
/// page tab and the sidebar name the page already (a review of 2026-10-25: "Keys" three times, when the window's title
/// was the third). Until the Mac's tabs became the strip (2026-10-25) its window's subtitle said what the page holds, and
/// the page drew nothing; its window draws no title now.
struct PageHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        #if os(iOS)
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 22, weight: .bold))
            Text(subtitle).font(.system(size: 12.5)).foregroundStyle(SD.sub)
        }
        #else
        Text(subtitle).font(.system(size: 12.5)).foregroundStyle(SD.sub)
        #endif
    }
}

/// A section's heading: 12 pt semibold, letter-spaced, with a note after it and an action at the right.
struct SectionHeading<Trailing: View>: View {
    let title: String
    var note: String = ""
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 12, weight: .semibold))
                .tracking(0.5)
                .foregroundStyle(SD.sub)
            if !note.isEmpty {
                Text(note).font(.system(size: 12)).foregroundStyle(SD.faint).lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing()
        }
    }
}

extension SectionHeading where Trailing == EmptyView {
    init(title: String, note: String = "") {
        self.init(title: title, note: note) { EmptyView() }
    }
}

/// A card's surface: `card` with a `cardBd` border, or amber while it waits for the user.
struct SDCard: ViewModifier {
    var radius: CGFloat = 12
    var waiting = false
    var highlighted = false
    var dashed = false

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background(shape.fill(dashed ? Color.clear : (waiting ? SD.amberSoft : (highlighted ? SD.tintSoft : SD.card))))
            .overlay(
                shape.strokeBorder(waiting ? SD.amberBd : (highlighted ? SD.tint : SD.cardBd),
                                   style: StrokeStyle(lineWidth: 1, dash: dashed ? [4, 3] : []))
            )
            .contentShape(shape)
    }
}

extension View {
    func sdCard(radius: CGFloat = 12, waiting: Bool = false, highlighted: Bool = false, dashed: Bool = false) -> some View {
        modifier(SDCard(radius: radius, waiting: waiting, highlighted: highlighted, dashed: dashed))
    }
}

/// sdTerm's buttons: primary (tint), secondary (field), destructive text.
struct SDButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary, destructive }
    var kind = Kind.primary
    var height: CGFloat = 32
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13.5, weight: kind == .primary ? .semibold : .medium))
            .padding(.horizontal, 14)
            .frame(minHeight: height)
            .foregroundStyle(foreground)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(background))
            .opacity(configuration.isPressed ? 0.8 : 1)
    }

    private var foreground: Color {
        guard enabled else { return SD.faint }
        switch kind {
        case .primary: return SD.onTint
        case .secondary: return SD.text
        case .destructive: return SD.red
        }
    }

    private var background: Color {
        guard enabled else { return SD.field }
        return kind == .primary ? SD.tint : SD.field
    }
}

extension ButtonStyle where Self == SDButtonStyle {
    static var sdPrimary: SDButtonStyle { SDButtonStyle(kind: .primary) }
    static var sdSecondary: SDButtonStyle { SDButtonStyle(kind: .secondary) }
    static var sdDestructive: SDButtonStyle { SDButtonStyle(kind: .destructive) }
}

/// The search field of round 2: a magnifier and a prompt in a `field` capsule.
struct SDSearchField: View {
    let prompt: String
    @Binding var text: String
    var height: CGFloat = 32

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(SD.faint)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .autocorrectionDisabled()
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(SD.faint)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: height)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(SD.field))
    }
}

/// How long something has run, as the cards say it: "6 h 12 m", "3 d", "45 m", "12 s".
func durationText(since date: Date, now: Date = .now) -> String {
    let seconds = max(0, Int(now.timeIntervalSince(date)))
    switch seconds {
    case ..<60: return "\(seconds) s"
    case ..<3600: return "\(seconds / 60) m"
    case ..<86_400: return "\(seconds / 3600) h \(seconds % 3600 / 60) m"
    default: return "\(seconds / 86_400) d"
    }
}
