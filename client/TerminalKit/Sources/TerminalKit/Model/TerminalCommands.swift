//
//  @file        TerminalCommands.swift
//  @description The commands of a terminal as shell integration marked them (SiliconDesk's PROTOCOL.md §7.7 and
//               Docs/SDTERM-2.md §4): each one's prompt, where its output starts and ends, and how it ended — read from
//               the marks on the lines the model holds, for jumping between prompts, selecting and copying a command's
//               output, and the marks in the margin.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-19
//  @lastUpdated 2026-10-23
//
//  Taken from SiliconDesk's client/SiliconDeskKit/Sources/SiliconDeskClient/TerminalCommands.swift on 2026-10-23.
//
//  Positions are line indices (history then screen, TerminalModel.line) and columns.
//
//  One line may hold several marks, in the order the shell printed them: a command with no output starts and ends on
//  the line of the next prompt (C, D, A), and a command that ran ends where the next prompt begins (D, A). So a line's
//  output mark belongs to the command already open when there is one waiting for its output, and else to the prompt on
//  that same line; its end belongs to whatever command has output and no end yet.
//
//  A command's output ends at its end mark's column; a command whose end was never seen (a prompt came first, or it is
//  still running) ends at the next prompt or at the end of the lines held. Prompts with no command after them (the
//  current one, a cancelled line) are commands with no output.
//
//  The list is worked out on demand and kept until the next frame.
//

import Foundation

/// A place in a terminal's lines.
public struct TerminalPosition: Comparable, Hashable, Sendable {
    public var line: Int
    public var column: Int

    public init(line: Int, column: Int) {
        self.line = line
        self.column = column
    }

    public static func < (a: TerminalPosition, b: TerminalPosition) -> Bool { (a.line, a.column) < (b.line, b.column) }
}

/// A command shell integration marked.
public struct TerminalCommand: Equatable, Sendable {
    /// The line of its prompt; nil when the prompt is not among the lines held.
    public var prompt: Int?
    /// Where its output starts; nil when it never ran (the current prompt, a cancelled line).
    public var outputStart: TerminalPosition?
    /// Where its output ends, exclusive (see the file notes).
    public var outputEnd: TerminalPosition?
    /// Its command line.
    public var command = ""
    /// How it ended; nil while it runs, or when its end was not seen.
    public var end: TerminalCommandEnd?

    public init(prompt: Int? = nil) {
        self.prompt = prompt
    }

    /// Its first line: the prompt's, else the output's.
    public var firstLine: Int { prompt ?? outputStart?.line ?? 0 }
}

extension TerminalModel {
    /// Every command among the lines held, oldest first.
    public func commands() -> [TerminalCommand] {
        if let cached = commandsCache { return cached }
        var out: [TerminalCommand] = []
        var current: TerminalCommand?
        func close(at line: Int) {
            guard var c = current else { return }
            if c.outputStart != nil, c.outputEnd == nil { c.outputEnd = TerminalPosition(line: line, column: 0) }
            out.append(c)
            current = nil
        }
        func ended(_ end: TerminalCommandEnd, at line: Int) {
            guard var c = current, c.outputStart != nil, c.end == nil else { return }
            c.end = end
            c.outputEnd = TerminalPosition(line: line, column: end.column)
            out.append(c)
            current = nil
        }
        for index in 0..<lineCount {
            guard let mark = markOfLine(index) else { continue }
            var outputTaken = false
            if mark.output, var c = current, c.outputStart == nil {
                c.outputStart = TerminalPosition(line: index, column: mark.outputColumn)
                c.command = mark.command
                current = c
                outputTaken = true
            }
            if let end = mark.end { ended(end, at: index) }
            if mark.prompt {
                close(at: index)
                current = TerminalCommand(prompt: index)
            }
            if mark.output, !outputTaken {
                var c = current ?? TerminalCommand()
                if c.outputStart == nil {
                    c.outputStart = TerminalPosition(line: index, column: mark.outputColumn)
                    c.command = mark.command
                }
                current = c
                if let end = mark.end { ended(end, at: index) }
            }
        }
        close(at: lineCount)
        commandsCache = out
        return out
    }

    /// The command whose lines hold `line` (from its prompt to the next command's), if any.
    public func command(atLine line: Int) -> TerminalCommand? {
        let all = commands()
        var low = 0, high = all.count
        while low < high {
            let mid = (low + high) / 2
            if all[mid].firstLine <= line { low = mid + 1 } else { high = mid }
        }
        return low > 0 ? all[low - 1] : nil
    }

    /// The most recent command that ran (finished or running).
    public var lastCommandWithOutput: TerminalCommand? {
        commands().last { $0.outputStart != nil }
    }

    /// The lines of the prompts held, oldest first.
    public var promptLines: [Int] {
        commands().compactMap(\.prompt)
    }

    /// The text of a command's output, without the line break that ends it; nil when it has none.
    public func outputText(of command: TerminalCommand) -> String? {
        guard let start = command.outputStart, let end = command.outputEnd, start < end else { return nil }
        var text = self.text(from: (start.line, start.column), to: (end.line, end.column))
        while text.hasSuffix("\n") { text.removeLast() }
        return text.isEmpty ? nil : text
    }
}
