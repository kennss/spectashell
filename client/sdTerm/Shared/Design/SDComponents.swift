//
//  @file        SDComponents.swift
//  @description The small pieces sdTerm's screens are built from (design handoff, README.md and ROUND3.md): host and
//               group tiles, status dots, section headings, cards, buttons and the search field.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Sizes are the design's points. A host tile is a rounded square with the kind's letter in bold monospace on the
//  host's colour, and a keeper badge (a tint dot ringed in the card's colour) when the host keeps shells running; a
//  group tile draws a 2×2 grid of squares in the group's hue.
//

import SwiftUI
import Hosts

/// A host's tile: its kind's letter on its colour.
struct HostTile: View {
    let letter: String
    let colour: TileColour
    var size: CGFloat = 36
    var radius: CGFloat = 10
    /// Shows the keeper badge.
    var keeps = false

    var body: some View {
        let tile = SD.tile(colour)
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(tile.bg)
            .frame(width: size, height: size)
            .overlay {
                Text(letter)
                    .font(.system(size: size * 0.42, weight: .bold, design: .monospaced))
                    .foregroundStyle(tile.fg)
            }
            .overlay(alignment: .bottomTrailing) {
                if keeps {
                    Circle()
                        .fill(SD.tint)
                        .frame(width: 11, height: 11)
                        .overlay(Circle().stroke(SD.card, lineWidth: 2.5))
                        .offset(x: 3, y: 3)
                }
            }
    }
}

extension HostTile {
    init(host: SavedHost, size: CGFloat = 36, radius: CGFloat = 10, keeps: Bool = false) {
        self.init(letter: host.shownKind.letter(for: host.title), colour: host.shownColour, size: size, radius: radius,
                  keeps: keeps)
    }
}

/// A group's tile: four squares in its hue.
struct GroupTile: View {
    let colour: TileColour
    var size: CGFloat = 32

    var body: some View {
        let tile = SD.tile(colour)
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
