//
//  @file        TerminalPrompts.swift
//  @description What a terminal view does with shell integration's marks (SiliconDesk's Docs/SDTERM-2.md §4.1 and
//               PROTOCOL.md §7.7): moves between the prompts it holds (Shift-Command-Up and Down, as in iTerm2),
//               selects and copies a command's output (Select Output is Shift-Command-A, as in iTerm2), and draws each
//               finished command's mark in the left margin — grey when it succeeded, red when it failed — with its exit
//               status and how long it ran under the pointer.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-19
//  @lastUpdated 2026-11-22
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/DeskRender/Terminal/TerminalPrompts.swift on 2026-10-23.
//
//  Moving between prompts puts the prompt at the top of the view and remembers it (`jumpedPrompt`, an absolute line),
//  so the next move goes on from there and the output actions act on that command; scrolling or typing forgets it.
//  Without one, Previous Prompt goes to the prompt before the current one (the live view's last), and from a view
//  scrolled by hand, to the prompt above its top. Next Prompt past the last one returns to the live screen.
//
//  The output actions act on the command at the pointer (the context menu), else the one moved to, else the last that
//  ran (TerminalModel.lastCommandWithOutput). A command with no output has nothing to select.
//
//  The margin is the view's inset (6 points): the mark is a short bar on the prompt's line; the prompt moved to is
//  drawn in the selection colour.
//

import CoreGraphics
import Foundation

extension TerminalViewCore {
    // MARK: Moving between prompts

    /// Moves to the prompt before (`older`) or after the one in view; false when there is none to go to.
    @discardableResult
    func jumpToPrompt(older: Bool) -> Bool {
        // A full-screen program's screen has no prompts, and the view does not scroll there.
        guard let model, !model.alternateScreen else { return false }
        let prompts = model.promptLines
        guard let last = prompts.last else { return false }
        let reference: Int
        if let jumped = jumpedPrompt {
            reference = jumped - model.historyBase
        } else if scrollOffset == 0 {
            reference = older ? last : model.lineCount
        } else {
            reference = topLine
        }
        let target = older ? prompts.last(where: { $0 < reference }) : prompts.first(where: { $0 > reference })
        guard let target else {
            if !older { scrollToBottom() }
            return false
        }
        let liveTop = model.history.count + max(0, model.rows - grid.rows)
        scrollOffset = max(0, min(liveTop - target, model.history.count))
        scrollFraction = 0
        jumpedPrompt = model.historyBase + target
        invalidate(nil)
        return true
    }

    // MARK: A command's output

    /// The command the output actions act on (see the file notes); nil when it has no output.
    func outputCommand(at point: CGPoint? = nil) -> TerminalCommand? {
        guard let model else { return nil }
        let command: TerminalCommand?
        if let point {
            command = model.command(atLine: position(at: point).line - model.historyBase)
        } else if let jumped = jumpedPrompt {
            command = model.command(atLine: jumped - model.historyBase)
        } else {
            command = model.lastCommandWithOutput
        }
        guard let command, model.outputText(of: command) != nil else { return nil }
        return command
    }

    /// Selects a command's output and scrolls its start into view; false when there is none.
    @discardableResult
    func selectOutput(at point: CGPoint? = nil) -> Bool {
        guard let model, !model.alternateScreen, let command = outputCommand(at: point),
              let start = command.outputStart,
              var end = command.outputEnd else { return false }
        // Up to the end of the last line of output, not the line break after it.
        if end.column == 0, end.line > start.line {
            end = TerminalPosition(line: end.line - 1, column: model.columns)
        }
        let base = model.historyBase
        selection = TerminalSelection(anchor: .init(line: base + start.line, column: start.column),
                                      head: .init(line: base + end.line, column: end.column))
        let rows = grid.rows
        if start.line < topLine || start.line >= topLine + rows {
            let liveTop = model.history.count + max(0, model.rows - rows)
            scrollOffset = max(0, min(liveTop - start.line, model.history.count))
            scrollFraction = 0
        }
        invalidate(nil)
        return true
    }

    /// The text of a command's output, for copying; nil when there is none.
    func outputText(at point: CGPoint? = nil) -> String? {
        guard let model, let command = outputCommand(at: point) else { return nil }
        return model.outputText(of: command)
    }

    // MARK: The margin

    /// A failed command's mark, the same in every theme.
    private static let failedColor = CGColor(srgbRed: 0.86, green: 0.2, blue: 0.18, alpha: 1)

    /// Draws the mark of the command whose prompt is on line `index`, at `y`.
    func drawPromptMark(line index: Int, y: CGFloat, in ctx: CGContext) {
        guard let model, let command = model.command(atLine: index), command.prompt == index else { return }
        let color: CGColor
        if jumpedPrompt == model.historyBase + index {
            color = theme.colors.selection ?? theme.colors.foreground
        } else if let end = command.end {
            let ink = theme.colors.foreground
            color = (end.exitCode ?? 0) == 0 ? (ink.copy(alpha: 0.3) ?? ink) : Self.failedColor
        } else {
            return
        }
        let height = renderer.cellHeight
        let rect = CGRect(x: 1.5, y: y + 2, width: 3, height: max(4, height - 4))
        ctx.setFillColor(color)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 1.5, cornerHeight: 1.5, transform: nil))
        ctx.fillPath()
    }

    /// What the margin says under the pointer: the command at that prompt, its exit status and how long it ran.
    func promptMarkHelp(at point: CGPoint) -> String? {
        guard let model, point.x < inset else { return nil }
        let index = position(at: point).line - model.historyBase
        guard let command = model.command(atLine: index), command.prompt == index, let end = command.end else {
            return nil
        }
        var parts: [String] = []
        if let code = end.exitCode { parts.append(code == 0 ? "Succeeded" : "Failed with exit status \(code)") }
        if let duration = end.duration { parts.append("ran \(Self.spoken(duration))") }
        let detail = parts.joined(separator: ", ")
        return command.command.isEmpty ? detail : command.command + (detail.isEmpty ? "" : "\n" + detail)
    }

    /// A duration as people say it: "25 s", "4 min 5 s", "2 h 13 min" (as sdterm's notices say it).
    static func spoken(_ duration: TimeInterval) -> String {
        let s = Int(duration.rounded())
        switch s {
        case ..<60:
            return "\(s) s"
        case ..<3600:
            return s % 60 == 0 ? "\(s / 60) min" : "\(s / 60) min \(s % 60) s"
        default:
            let m = (s + 30) / 60
            return m % 60 == 0 ? "\(m / 60) h" : "\(m / 60) h \(m % 60) min"
        }
    }
}
