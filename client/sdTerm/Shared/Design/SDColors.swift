//
//  @file        SDColors.swift
//  @description sdTerm's colours (Docs/design_handoff_sdterm_app, README.md "Design tokens" and ROUND3.md "New tokens"):
//               each token's dark and light value, switched with the appearance, and the host and group tiles' colours
//               from a hue.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-01
//
//  Tokens live here in Swift rather than in an asset catalog (04-APP.md §1): one reviewed file, and the design's oklch
//  values converted by the formula (`SDRGB.oklch`, OKLab to Display P3) rather than rounded to hex by hand. They are
//  Display P3 colours, as a browser on these devices' P3 screens draws them: the tint and the red lie outside sRGB,
//  and clipping them to it shifts their hue (the light tint lost all its red, #008554 for the design's #14805c). A token is a
//  pair of values; `Color` and the platform colours made from it follow the view's appearance by themselves.
//
//  Two signal colours only (round 2): `alive` is a shell alive in a keeper (and a thing done well: a ✓, a forward
//  running, a host key trusted), `amber` one waiting for the user. `tint` is the accent — buttons, links, what is
//  chosen — and is the icon's amber (Kennt, 2026-11-01: one amber for the icon, the app and the site, the wait
//  included); until then it was the green `alive` is now, one colour for both.
//

import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import Hosts

/// A colour with alpha, each 0…1: sRGB, or Display P3 for one converted from oklch.
struct SDRGB: Sendable {
    var r, g, b, a: Double
    var p3 = false

    init(_ hex: UInt32, alpha: Double = 1) {
        r = Double((hex >> 16) & 0xff) / 255
        g = Double((hex >> 8) & 0xff) / 255
        b = Double(hex & 0xff) / 255
        a = alpha
    }

    init(r: Double, g: Double, b: Double, a: Double = 1, p3: Bool = false) {
        (self.r, self.g, self.b, self.a, self.p3) = (r, g, b, a, p3)
    }

    /// CSS's oklch(L C h / alpha), converted to Display P3 (Björn Ottosson's OKLab to linear sRGB, then to linear P3),
    /// clamped to P3's gamut.
    static func oklch(_ l: Double, _ c: Double, _ h: Double, alpha: Double = 1) -> SDRGB {
        let rad = h * .pi / 180
        let a = c * cos(rad), b = c * sin(rad)
        let l_ = l + 0.3963377774 * a + 0.2158037573 * b
        let m_ = l - 0.1055613458 * a - 0.0638541728 * b
        let s_ = l - 0.0894841775 * a - 1.2914855480 * b
        let (lc, mc, sc) = (l_ * l_ * l_, m_ * m_ * m_, s_ * s_ * s_)
        let lr = 4.0767416621 * lc - 3.3077115913 * mc + 0.2309699292 * sc
        let lg = -1.2684380046 * lc + 2.6097574011 * mc - 0.3413193965 * sc
        let lb = -0.0041960863 * lc - 0.7034186147 * mc + 1.7076147010 * sc
        // Linear sRGB to linear Display P3 (both D65).
        let pr = 0.8224621 * lr + 0.1775380 * lg
        let pg = 0.0331941 * lr + 0.9668058 * lg
        let pb = 0.0170827 * lr + 0.0723974 * lg + 0.9105199 * lb
        func gamma(_ x: Double) -> Double {
            let v = x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055
            return min(1, max(0, v))
        }
        return SDRGB(r: gamma(pr), g: gamma(pg), b: gamma(pb), a: alpha, p3: true)
    }

    func alpha(_ a: Double) -> SDRGB { SDRGB(r: r, g: g, b: b, a: a, p3: p3) }

    #if os(macOS)
    var platform: NSColor {
        p3 ? NSColor(displayP3Red: r, green: g, blue: b, alpha: a) : NSColor(srgbRed: r, green: g, blue: b, alpha: a)
    }
    #else
    var platform: UIColor {
        p3 ? UIColor(displayP3Red: r, green: g, blue: b, alpha: a) : UIColor(red: r, green: g, blue: b, alpha: a)
    }
    #endif
}

/// A token: its dark and light values.
struct SDToken: Sendable {
    let dark: SDRGB
    let light: SDRGB

    #if os(macOS)
    /// The platform colour, resolved for the appearance it is drawn in.
    var platform: NSColor {
        let dark = dark.platform, light = light.platform
        return NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        }
    }
    var color: Color { Color(nsColor: platform) }
    #else
    var platform: UIColor {
        let dark = dark.platform, light = light.platform
        return UIColor { $0.userInterfaceStyle == .dark ? dark : light }
    }
    var color: Color { Color(uiColor: platform) }
    #endif
}

/// The design's tokens, as SwiftUI colours.
enum SD {
    private static func t(_ dark: UInt32, _ light: UInt32) -> Color { SDToken(dark: SDRGB(dark), light: SDRGB(light)).color }
    private static func t(_ dark: SDRGB, _ light: SDRGB) -> Color { SDToken(dark: dark, light: light).color }

    /// The icon's amber (client/Icon: #FFB84D to #F08A1C): lighter on dark, deeper on light for 4.5:1 text.
    static let tintDark = SDRGB.oklch(0.80, 0.15, 65), tintLight = SDRGB.oklch(0.56, 0.16, 50)
    static let aliveDark = SDRGB.oklch(0.78, 0.14, 160), aliveLight = SDRGB.oklch(0.54, 0.13, 160)
    static let amberDark = SDRGB.oklch(0.82, 0.14, 75), amberLight = SDRGB.oklch(0.60, 0.15, 62)
    static let redDark = SDRGB.oklch(0.72, 0.15, 25), redLight = SDRGB.oklch(0.55, 0.19, 25)

    static let bg = t(0x121316, 0xf5f5f7)
    static let win = t(0x16171a, 0xffffff)
    static let side = t(0x1b1d21, 0xf0f0f2)
    static let sel = t(0x2b2e34, 0xdedee3)
    static let card = t(0x1d1f23, 0xffffff)
    static let cardBd = t(0x2a2d32, 0xe3e3e8)
    static let hover = t(SDRGB(0xffffff, alpha: 0.06), SDRGB(0x000000, alpha: 0.045))
    static let text = t(0xecedf0, 0x1d1d1f)
    static let sub = t(0x9aa0aa, 0x6e6e73)
    static let faint = t(0x6e737c, 0x8e8e93)
    static let sep = t(0x25282d, 0xe5e5ea)
    static let chrome = t(0x1a1c1f, 0xfbfbfc)
    static let field = t(0x24272c, 0xececf0)
    static let termBg = t(0x141518, 0xfdfdfc)
    static let termFg = t(0xd9dbe0, 0x26272b)
    static let termDim = t(0x7d828c, 0x8a8d93)
    static let status = t(0x101114, 0xf4f4f6)
    static let tint = t(tintDark, tintLight)
    static let onTint = t(0x1a1410, 0xffffff)
    static let tintSoft = t(tintDark.alpha(0.14), tintLight.alpha(0.11))
    static let alive = t(aliveDark, aliveLight)
    static let aliveSoft = t(aliveDark.alpha(0.14), aliveLight.alpha(0.11))
    static let amber = t(amberDark, amberLight)
    static let amberBd = t(amberDark.alpha(0.5), SDRGB.oklch(0.66, 0.15, 65, alpha: 0.55))
    static let amberSoft = t(amberDark.alpha(0.08), SDRGB.oklch(0.75, 0.14, 75, alpha: 0.1))
    static let red = t(redDark, redLight)
    static let redSoft = t(redDark.alpha(0.12), redLight.alpha(0.08))
    static let redBd = t(redDark.alpha(0.45), redLight.alpha(0.35))
    static let menu = t(SDRGB(0x2e3036, alpha: 0.98), SDRGB(0xfcfcfd, alpha: 0.98))
    static let krBg = t(0x1f2023, 0xe7e8ec)
    static let krKey = t(0x34363b, 0xffffff)
    /// The 1-point shadow under a key of the key row (README's keyShadow: 0 1px 0, black at 50% / 30%).
    static let keyShadow = t(SDRGB(0x000000).alpha(0.5), SDRGB(0x000000).alpha(0.3))
    static let folder = t(SDRGB.oklch(0.62, 0.11, 245), SDRGB.oklch(0.70, 0.13, 245))
    static let fileBg = t(0x2c2e33, 0xeeeef1)
    static let chip = t(0x24272c, 0xececf0)
    // Sheets (ROUND3.md, "Sheet surfaces").
    static let sheetCard = t(0x25272b, 0xffffff)
    static let sheetBg = t(0x1a1b1e, 0xf2f2f6)
    static let sheetField = t(0x2e3035, 0xf0f0f3)
    static let segTrack = t(0x2e3035, 0xe4e4e8)
    static let segOn = t(0x5d6066, 0xffffff)
    static let navBar = t(0x202226, 0xf8f8fa)

    /// A tile's background and letter colours: from a hue by round 2's formula, or the Mac's grays.
    static func tile(_ colour: TileColour) -> (bg: Color, fg: Color) {
        switch colour {
        case .gray:
            (t(0x2c2e33, 0xe8e8ec), t(0xc7c7cc, 0x48484d))
        case .hue(let h):
            (t(SDRGB.oklch(0.32, 0.06, Double(h)), SDRGB.oklch(0.93, 0.045, Double(h))),
             t(SDRGB.oklch(0.84, 0.11, Double(h)), SDRGB.oklch(0.45, 0.12, Double(h))))
        }
    }

    /// A colour swatch in the editors: oklch(0.7 0.13 h), or the Mac's gray.
    static func swatch(_ colour: TileColour) -> Color {
        switch colour {
        case .gray: t(0x8e8e93, 0x8e8e93)
        case .hue(let h): t(SDRGB.oklch(0.7, 0.13, Double(h)), SDRGB.oklch(0.7, 0.13, Double(h)))
        }
    }
}

#if os(iOS)
import TerminalKit

extension SD {
    /// The key row in sdTerm's colours (design README §4): 50 pt on the iPad with 36 pt keys of radius 8, 46 pt on the
    /// iPhone with 34 pt keys of radius 7; `krBg` under `krKey` keys with their shadow, ⌨ and { } in tint, a latched
    /// ctrl in tint with `onTint` text, a `sep` line along the top.
    static func keyRowStyle(phone: Bool) -> TerminalKeyRowStyle {
        TerminalKeyRowStyle(background: krBg, key: krKey, text: text, accent: tint, onAccent: onTint, separator: sep,
                            keyShadow: keyShadow, rowHeight: phone ? 46 : 50, keyHeight: phone ? 34 : 36,
                            keyRadius: phone ? 7 : 8, fontSize: phone ? 13 : 13.5)
    }
}
#endif
