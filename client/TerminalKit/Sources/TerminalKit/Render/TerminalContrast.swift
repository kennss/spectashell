//
//  @file        TerminalContrast.swift
//  @description Minimum Contrast (Docs/design/09-LOOKS.md §5): text whose colour is closer to its background than the
//               minimum is drawn lighter or darker until it reaches it, its hue kept — as iTerm2's Minimum Contrast and
//               Ghostty's `minimum-contrast` do. WCAG's contrast ratio of relative luminances, 1:1 to 21:1.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-31
//  @lastUpdated 2026-10-31
//
//  The colour moves towards white on a dark background and towards black on a light one: blended with it, by the least
//  amount that reaches the minimum (found by bisection), so the hue stays. When that direction cannot reach it (a mid
//  grey background), the other is tried, and the farther of the two is taken.
//
//  What it applies to is the renderer's to decide (§5): text and the drawn lines, never block elements, Legacy Computing
//  or the filled Powerline separators (TerminalDrawnCharacters.takesContrast), never backgrounds or the cursor's block.
//  A theme's own colours are never rewritten, so what programs are told stays the theme's.
//
//  Notes:
//  - `minimum` 1 is off. The cache is per renderer, by the pair of colours, so a frame computes each pair once.
//

import CoreGraphics

enum TerminalContrast {
    /// Minimum Contrast's default (Kennt, 2026-10-31): no text invisible, a theme's dimmed comment still dimmed.
    static let defaultMinimum = 1.5

    /// WCAG relative luminance of an sRGB 0xRRGGBB.
    static func luminance(_ rgb: UInt32) -> Double {
        luminance(Double(rgb >> 16 & 0xFF) / 255, Double(rgb >> 8 & 0xFF) / 255, Double(rgb & 0xFF) / 255)
    }

    static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double {
        func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b)
    }

    /// WCAG's contrast ratio of two luminances, 1 to 21.
    static func ratio(_ a: Double, _ b: Double) -> Double {
        (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    static func ratio(_ a: UInt32, _ b: UInt32) -> Double { ratio(luminance(a), luminance(b)) }

    /// `foreground` moved away from `background` until their ratio is `minimum`, its hue kept; itself when it already is.
    static func adjusted(_ foreground: UInt32, against background: UInt32, minimum: Double) -> UInt32 {
        let fg = channels(foreground)
        let bgLuminance = luminance(background)
        guard minimum > 1, ratio(luminance(fg.0, fg.1, fg.2), bgLuminance) < minimum else { return foreground }
        let towardsWhite = bgLuminance < 0.5
        let first = moved(fg, towards: towardsWhite ? 1 : 0, bg: bgLuminance, minimum: minimum)
        if first.reached { return pack(first.colour) }
        let second = moved(fg, towards: towardsWhite ? 0 : 1, bg: bgLuminance, minimum: minimum)
        if second.reached { return pack(second.colour) }
        return pack(first.ratio >= second.ratio ? first.colour : second.colour)
    }

    private typealias RGB = (Double, Double, Double)

    /// The least blend of `fg` with white (1) or black (0) that reaches `minimum`, or the whole way when none does.
    private static func moved(_ fg: RGB, towards target: Double, bg: Double, minimum: Double)
        -> (colour: RGB, reached: Bool, ratio: Double) {
        func blend(_ t: Double) -> RGB {
            (fg.0 + (target - fg.0) * t, fg.1 + (target - fg.1) * t, fg.2 + (target - fg.2) * t)
        }
        func ratioAt(_ t: Double) -> Double { let c = blend(t); return ratio(luminance(c.0, c.1, c.2), bg) }
        let full = ratioAt(1)
        guard full >= minimum else { return (blend(1), false, full) }
        var low = 0.0, high = 1.0
        for _ in 0..<16 {
            let mid = (low + high) / 2
            if ratioAt(mid) >= minimum { high = mid } else { low = mid }
        }
        // Rounded to whole 8-bit channels the colour can fall just short: step on until it does not.
        func rounded(_ t: Double) -> RGB {
            let c = pack(blend(t))
            return (Double(c >> 16 & 0xFF) / 255, Double(c >> 8 & 0xFF) / 255, Double(c & 0xFF) / 255)
        }
        func ratioOf(_ c: RGB) -> Double { ratio(luminance(c.0, c.1, c.2), bg) }
        var colour = rounded(high)
        while ratioOf(colour) < minimum && high < 1 {
            high = min(1, high + 1.0 / 255)
            colour = rounded(high)
        }
        return (colour, true, ratioOf(colour))
    }

    private static func channels(_ v: UInt32) -> RGB {
        (Double(v >> 16 & 0xFF) / 255, Double(v >> 8 & 0xFF) / 255, Double(v & 0xFF) / 255)
    }

    private static func pack(_ c: RGB) -> UInt32 {
        func byte(_ x: Double) -> UInt32 { UInt32((min(max(x, 0), 1) * 255).rounded()) }
        return byte(c.0) << 16 | byte(c.1) << 8 | byte(c.2)
    }

    /// An opaque sRGB CGColor as 0xRRGGBB (a colour from a theme or a program is always sRGB).
    static func rgb(_ color: CGColor) -> UInt32 {
        let c = color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?
            .components ?? color.components ?? [0, 0, 0]
        func byte(_ x: CGFloat) -> UInt32 { UInt32((min(max(x, 0), 1) * 255).rounded()) }
        return c.count >= 3 ? byte(c[0]) << 16 | byte(c[1]) << 8 | byte(c[2]) : byte(c[0]) * 0x010101
    }
}

/// The colours Minimum Contrast gave, by pair, for one renderer (the renderer is the main actor's).
final class TerminalContrastCache {
    private var adjusted: [UInt64: CGColor] = [:]
    private var minimum: Double = 0

    /// `foreground` adjusted against `background` for `minimum`, its alpha kept.
    func color(_ foreground: CGColor, against background: CGColor, minimum: Double) -> CGColor {
        guard minimum > 1 else { return foreground }
        if minimum != self.minimum {
            adjusted.removeAll()
            self.minimum = minimum
        }
        let fg = TerminalContrast.rgb(foreground), bg = TerminalContrast.rgb(background)
        let key = UInt64(fg) << 32 | UInt64(bg)
        if let found = adjusted[key] { return found.copy(alpha: foreground.alpha) ?? found }
        if adjusted.count > 4096 { adjusted.removeAll() }
        let colour = TerminalTheme.rgb(TerminalContrast.adjusted(fg, against: bg, minimum: minimum))
        adjusted[key] = colour
        return colour.copy(alpha: foreground.alpha) ?? colour
    }
}
