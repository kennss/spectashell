//
//  @file        AppMark.swift
//  @description SpectaShell's mark inside the app: the icon's eyes, W2 — the cursor's eye looking in, at the prompt —
//               drawn from the designer's picture (Docs/icons/SpectaShell-W2-ios.svg) rather than an image, so it is
//               sharp at any size. The app icon itself is W1, looking ahead (client/Icon; Kennt, 2026-11-01).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-01
//  @lastUpdated 2026-11-01
//
//  The picture's coordinates are a 100-unit square: the rounded square, radius 22.5; two eyes 36 × 60 with a stroke of
//  5.5; a chevron in the left eye and the cursor, 10 × 18, in the right, moved in towards the chevron. The motif is
//  xeyes, the X Window System's pair of eyes that follow the pointer.
//

import SwiftUI

struct AppMark: View {
    /// The side of the square, in points.
    var size: CGFloat = 64

    private static let ink = Color(red: 0x1A / 255, green: 0x14 / 255, blue: 0x10 / 255)
    private static let paper = Color(red: 0xFF / 255, green: 0xFA / 255, blue: 0xF0 / 255)
    static let amberTop = Color(red: 0xFF / 255, green: 0xB8 / 255, blue: 0x4D / 255)
    static let amberBottom = Color(red: 0xF0 / 255, green: 0x8A / 255, blue: 0x1C / 255)

    var body: some View {
        Canvas { context, canvas in
            let u = canvas.width / 100
            func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
                CGRect(x: x * u, y: y * u, width: w * u, height: h * u)
            }
            let square = Path(roundedRect: rect(0, 0, 100, 100), cornerRadius: 22.5 * u, style: .continuous)
            context.fill(square, with: .linearGradient(Gradient(colors: [Self.amberTop, Self.amberBottom]),
                                                       startPoint: .zero, endPoint: CGPoint(x: 0, y: canvas.height)))
            for cx: CGFloat in [29.5, 70.5] {
                let eye = Path(ellipseIn: rect(cx - 18, 20, 36, 60))
                context.fill(eye, with: .color(Self.paper))
                context.stroke(eye, with: .color(Self.ink), lineWidth: 5.5 * u)
            }
            var chevron = Path()
            chevron.move(to: CGPoint(x: 22 * u, y: 38 * u))
            chevron.addLine(to: CGPoint(x: 36 * u, y: 50 * u))
            chevron.addLine(to: CGPoint(x: 22 * u, y: 62 * u))
            context.stroke(chevron, with: .color(Self.ink),
                           style: StrokeStyle(lineWidth: 6 * u, lineCap: .round, lineJoin: .round))
            context.fill(Path(roundedRect: rect(62, 38, 10, 18), cornerRadius: 1.4 * u), with: .color(Self.ink))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
