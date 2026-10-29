//
//  @file        FrameCostTests.swift
//  @description What a frame costs the app (Docs/design/01-DESIGN.md §3.1, M0): the worst frame short of history — 200
//               × 60 cells, every row changed, a new colour every 8 characters, as engine/termhost/frame_bench_test.go
//               builds it — decoded from its bytes and applied to a TerminalModel, as the app does for every frame.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  It prints the average and fails only far above it (50 ms), so it guards against a cost gone wrong by orders of
//  magnitude, never against a slow machine.
//

import Foundation
import SwiftProtobuf
import Testing
@testable import TerminalKit

@MainActor
struct FrameCostTests {
    /// The frame the Go benchmark measures, built here directly.
    private func worstFrame(seq: UInt64) -> TKTerminalFrame {
        let columns = 200, rows = 60
        var styles: [TKTerminalStyle] = []
        var styleIndex: [UInt32: UInt32] = [:]
        let frameRows: [TKTerminalRow] = (0..<rows).map { y in
            let runs: [TKTerminalRun] = stride(from: 0, to: columns, by: 8).map { x in
                let colour = UInt32(16 + (x + y) % 216)
                let index: UInt32
                if let known = styleIndex[colour] {
                    index = known
                } else {
                    styles.append(TKTerminalStyle.with { $0.foreground = TKTerminalColor.with { $0.index = colour } })
                    index = UInt32(styles.count)
                    styleIndex[colour] = index
                }
                let word = "w\(y).\(x)".padding(toLength: 8, withPad: " ", startingAt: 0)
                return TKTerminalRun.with { $0.style = index; $0.text = word }
            }
            return TKTerminalRow.with { row in
                row.index = UInt32(y)
                row.line = TKTerminalLine.with { $0.runs = runs }
            }
        }
        return TKTerminalFrame.with {
            $0.terminalID = 1
            $0.seq = seq
            $0.startOver = true
            $0.columns = UInt32(columns)
            $0.rows = UInt32(rows)
            $0.changedRows = frameRows
            $0.styles = styles
            $0.historyLimit = 10_000
        }
    }

    @Test func aFullScreenFrameDecodesAndAppliesQuickly() throws {
        let count = 200
        let frames = try (1...count).map { try worstFrame(seq: UInt64($0)).serializedData() }
        let model = TerminalModel(id: TerminalID(1))
        let clock = ContinuousClock()
        let elapsed = try clock.measure {
            for bytes in frames {
                try model.apply(try TKTerminalFrame(serializedBytes: bytes))
            }
        }
        let perFrame = elapsed / count
        print("frame cost: \(frames[0].count) bytes, \(perFrame) to decode and apply")
        #expect(perFrame < .milliseconds(50))
        #expect(model.columns == 200 && model.rows == 60)
    }
}
