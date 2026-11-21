//
//  @file        TerminalFlingTests.swift
//  @description The glide after a touch scroll lets go (TerminalFling.swift): a slow let-go does not glide; a glide
//               keeps its direction, slows each step and ends; the distance it travels is the same at 60 and 120
//               frames a second and is the release speed's decay integral, as a UIScrollView's.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-21
//  @lastUpdated 2026-11-21
//

import CoreGraphics
import Foundation
import Testing
@testable import TerminalKit

/// The whole glide stepped at `fps`: its total distance and its number of steps.
private func glide(from velocity: CGFloat, fps: Double) -> (distance: CGFloat, steps: Int) {
    guard var fling = TerminalFling(velocity: velocity) else { return (0, 0) }
    var distance: CGFloat = 0
    var steps = 0
    while let d = fling.step(1 / fps) {
        distance += d
        steps += 1
    }
    return (distance, steps)
}

@Test func aSlowLetGoDoesNotGlide() {
    #expect(TerminalFling(velocity: 0) == nil)
    #expect(TerminalFling(velocity: TerminalFling.startSpeed - 1) == nil)
    #expect(TerminalFling(velocity: -(TerminalFling.startSpeed - 1)) == nil)
    #expect(TerminalFling(velocity: TerminalFling.startSpeed) != nil)
}

@Test func aGlideKeepsItsDirectionSlowsAndEnds() {
    for start: CGFloat in [2000, -2000] {
        var fling = TerminalFling(velocity: start)!
        var speed = abs(start)
        var steps = 0
        while let d = fling.step(1.0 / 60) {
            #expect(d.sign == start.sign && d != 0)
            #expect(abs(fling.velocity) < speed)
            speed = abs(fling.velocity)
            steps += 1
        }
        // From 2000 to 20 points a second at 0.998 a millisecond: about 2.3 seconds.
        #expect(steps > 100 && steps < 180)
        #expect(fling.step(1.0 / 60) == nil)
    }
}

@Test func theDistanceIsTheDecayIntegralAtAnyFrameRate() {
    let start: CGFloat = 3000
    // Until the speed falls to stopSpeed: (start − stopSpeed) / (1000 × −ln rate).
    let expected = (start - TerminalFling.stopSpeed) / CGFloat(1000 * -log(TerminalFling.rate))
    let at60 = glide(from: start, fps: 60)
    let at120 = glide(from: start, fps: 120)
    // Within the last step's travel (the glide ends on the first step below stopSpeed).
    #expect(abs(at60.distance - expected) < 1)
    #expect(abs(at120.distance - expected) < 1)
    #expect(at120.steps > at60.steps)
    // About half a second's worth of the release speed, as a scroll view's.
    #expect(at60.distance > 1400 && at60.distance < 1550)
}
