//
//  @file        TerminalFling.swift
//  @description The glide after a touch scroll lets go, as a UIScrollView's: the terminal keeps scrolling at the
//               speed the finger left it and slows down the same way, so a quick flick goes far and a slow drag stops
//               where it was let go. The iPad and iPhone view (TerminalUIView) steps it each frame and scrolls by what
//               it gives; the Mac needs none, as its trackpad sends the glide as scroll events of its own.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-21
//  @lastUpdated 2026-11-21
//
//  Kennt, 2026-11-21, on the iPhone: a fast flick scrolled only as far as the finger moved, at an even pace — the drag
//  had no glide after it, which every iOS list has.
//
//  The speed decays by `rate` each millisecond, UIScrollView.DecelerationRate.normal's 0.998, so it reads as the rest
//  of the system. A step gives the exact distance travelled over its time (the integral of the decaying speed), not
//  speed × time, so the distance is the same at 60 and 120 frames a second; the whole glide is
//  speed / (1000 × −ln rate), about half a second's worth of the release speed.
//

import CoreGraphics
import Foundation

struct TerminalFling {
    /// The speed's share kept each millisecond (UIScrollView.DecelerationRate.normal).
    static let rate = 0.998
    /// Let go slower than this (points per second), a drag stops where it is: a deliberate drag ends nearly still,
    /// and a glide of a few points would only nudge the lines.
    static let startSpeed: CGFloat = 100
    /// Below this speed (points per second) the glide is over.
    static let stopSpeed: CGFloat = 20

    /// Points per second; positive moves the content down (towards older lines), as TerminalViewCore.wheel's points.
    private(set) var velocity: CGFloat

    /// A glide from the speed a drag was let go at, or nil when it was let go too slowly to glide.
    init?(velocity: CGFloat) {
        guard abs(velocity) >= Self.startSpeed else { return nil }
        self.velocity = velocity
    }

    /// The distance in points to scroll for `seconds` more of the glide, and the speed slowed by them; nil once the
    /// glide is over.
    mutating func step(_ seconds: TimeInterval) -> CGFloat? {
        guard abs(velocity) >= Self.stopSpeed else { return nil }
        let decay = pow(Self.rate, seconds * 1000)
        let distance = velocity * CGFloat((decay - 1) / (1000 * log(Self.rate)))
        velocity *= CGFloat(decay)
        return distance
    }
}
