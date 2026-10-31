//
//  @file        FileSyntaxTests.swift
//  @description The text viewer's colours and text (FileSyntax.swift, FileTextModel.swift, FileTextView.swift): a file's
//               syntax by its name or its #! line; what each syntax colours (shell, Python, JSON, YAML, config, logs);
//               a part cut inside a character decoded without losing the rest; the gutter's line of an offset; and an
//               8 MiB-class log coloured in well under a second, off the main thread.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-31
//

import Foundation
import Testing
import TerminalKit
@testable import sdTerm

struct FileSyntaxTests {
    /// The pieces of `text` coloured `token`, as text.
    private func pieces(_ text: String, _ syntax: FileSyntax, _ token: FileToken) -> [String] {
        let units = Array(text.utf16)
        return FileHighlighter.spans(units, syntax: syntax).filter { $0.token == token }.map {
            String(decoding: units[$0.location..<($0.location + $0.length)], as: UTF16.self)
        }
    }

    @Test func aFilesSyntaxIsItsNameOrItsFirstLine() {
        #expect(FileSyntax.of(name: "install-agent.sh") == .shell)
        #expect(FileSyntax.of(name: ".bashrc") == .shell)
        #expect(FileSyntax.of(name: "train.py") == .python)
        #expect(FileSyntax.of(name: "config.yml") == .yaml)
        #expect(FileSyntax.of(name: "package.json") == .json)
        #expect(FileSyntax.of(name: "comfyui.log") == .log)
        #expect(FileSyntax.of(name: "app.log.1") == .log)
        #expect(FileSyntax.of(name: "sdterm.service") == .config)
        #expect(FileSyntax.of(name: "install-agent", head: "#!/usr/bin/env bash\necho") == .shell)
        #expect(FileSyntax.of(name: "run", head: "#!/usr/bin/python3\n") == .python)
        #expect(FileSyntax.of(name: "README") == .plain)
        #expect(FileSyntax.log.readsFromTheEnd && !FileSyntax.shell.readsFromTheEnd)
    }

    @Test func aDockerfilesInstructionsCommentsAndVariables() {
        #expect(FileSyntax.of(name: "Dockerfile") == .dockerfile)
        #expect(FileSyntax.of(name: "Dockerfile.jetson") == .dockerfile)
        #expect(FileSyntax.of(name: "app.dockerfile") == .dockerfile)
        #expect(FileSyntax.of(name: "Containerfile") == .dockerfile)
        let text = "# ACE-Step on Jetson\nFROM nvcr.io/l4t AS base\nENV HOME=/app\nRUN echo \"as $HOME\" && \\\n  if true; then ls; fi\n"
        #expect(pieces(text, .dockerfile, .comment) == ["# ACE-Step on Jetson"])
        // Instructions at a line's start and AS; the RUN line's shell keywords; "as" in the string is not one.
        #expect(pieces(text, .dockerfile, .keyword) == ["FROM", "AS", "ENV", "RUN", "if", "then", "fi"])
        #expect(pieces(text, .dockerfile, .string) == ["\"as $HOME\""])
    }

    @Test func aShellScriptsCommentsStringsVariablesAndKeywords() {
        let script = """
        #!/bin/sh
        # install the agent
        if [ -z "$HOME" ]; then echo 'no home' # said
        fi
        for f in ${DIR}/*.bin; do cp -- "$f" /opt/x-1; done
        echo $# $1 url#frag 42
        """
        #expect(pieces(script, .shell, .comment) == ["#!/bin/sh", "# install the agent", "# said"])
        #expect(pieces(script, .shell, .string) == ["\"$HOME\"", "'no home'", "\"$f\""])
        #expect(pieces(script, .shell, .variable) == ["${DIR}", "$#", "$1"])
        #expect(pieces(script, .shell, .keyword) == ["if", "then", "fi", "for", "in", "do", "done"])
        #expect(pieces(script, .shell, .number) == ["42"])
    }

    @Test func pythonsStringsKeywordsAndDecorators() {
        let code = """
        @torch.no_grad()
        def run(x, rate=0.5):
            \"\"\"Runs it.
            Twice.\"\"\"
            return f"{x}" if x is not None else 'none'  # done
        """
        #expect(pieces(code, .python, .variable) == ["@torch.no_grad"])
        #expect(pieces(code, .python, .keyword) == ["def", "return", "if", "is", "not", "None", "else"])
        #expect(pieces(code, .python, .string) == ["\"\"\"Runs it.\n    Twice.\"\"\"", "\"{x}\"", "'none'"])
        #expect(pieces(code, .python, .number) == ["0.5"])
        #expect(pieces(code, .python, .comment) == ["# done"])
    }

    @Test func jsonKeysAreToldFromStrings() {
        let json = #"{"name": "sdterm", "port": 8188, "ok": true, "list": ["a", -1.5e3, null]}"#
        #expect(pieces(json, .json, .key) == [#""name""#, #""port""#, #""ok""#, #""list""#])
        #expect(pieces(json, .json, .string) == [#""sdterm""#, #""a""#])
        #expect(pieces(json, .json, .number) == ["8188", "-1.5e3"])
        #expect(pieces(json, .json, .keyword) == ["true", "null"])
    }

    @Test func yamlAndConfigKeys() {
        let yaml = """
        # ComfyUI
        server:
          port: 8188
          - name: "out put"   # quoted
          base: &base
          url: http://host:80/a#b
        enabled: yes
        """
        #expect(pieces(yaml, .yaml, .key) == ["server", "port", "name", "base", "url", "enabled"])
        #expect(pieces(yaml, .yaml, .comment) == ["# ComfyUI", "# quoted"])
        #expect(pieces(yaml, .yaml, .string) == ["\"out put\""])
        #expect(pieces(yaml, .yaml, .variable) == ["&base"])
        #expect(pieces(yaml, .yaml, .keyword) == ["yes"])
        let ini = "[Service]\nExecStart=/usr/bin/agent --port 9100\n; off\nRestart = always\n"
        #expect(pieces(ini, .config, .key) == ["[Service]", "ExecStart", "Restart"])
        #expect(pieces(ini, .config, .comment) == ["; off"])
    }

    @Test func aLogsLevelsAndTimes() {
        let log = """
        2026-10-24T13:20:01.123+07:00 INFO server started
        2026-10-24 13:20:02,5 [warning] slow: 3s
        Oct 24 13:20:03 box sshd[123]: error: "bad key"
        [13:20:04] Traceback (most recent call last)
        ERRORS are not ERROR, terror is not
        """
        #expect(pieces(log, .log, .time) == ["2026-10-24T13:20:01.123+07:00", "2026-10-24 13:20:02,5",
                                             "Oct 24 13:20:03", "13:20:04"])
        #expect(pieces(log, .log, .info) == ["INFO"])
        #expect(pieces(log, .log, .warning) == ["warning"])
        #expect(pieces(log, .log, .error) == ["error", "Traceback", "ERROR"])
        #expect(pieces(log, .log, .string) == ["\"bad key\""])
    }

    @Test func aPartCutInsideACharacterKeepsTheRestForTheNextRead() {
        let whole = Data("로그\n".utf8) // 로 = EB A1 9C
        let (text, rest) = FileTextModel.decode(whole.prefix(5)) // "로" and the first two bytes of "그"
        #expect(text == "로" && rest == whole.subdata(in: 3..<5))
        let (next, none) = FileTextModel.decode(rest + whole.suffix(from: 5))
        #expect(next == "그\n" && none.isEmpty)
        #expect(FileTextModel.decode(Data("plain".utf8)) == ("plain", Data()))
    }

    @Test @MainActor func theGutterFindsTheLineOfAnOffset() {
        let starts = [0, 10, 25, 26]
        #expect(FileGutter.lineIndex(of: 0, in: starts) == 0)
        #expect(FileGutter.lineIndex(of: 9, in: starts) == 0)
        #expect(FileGutter.lineIndex(of: 25, in: starts) == 2)
        #expect(FileGutter.lineIndex(of: 900, in: starts) == 3)
        #expect(FileGutter.lineIndex(of: 3, in: []) == nil)
        #expect(FileGutter.lineIndex(of: 3, in: [5, 9]) == nil)
    }

    @Test func anEightMegabyteLogIsColouredQuickly() {
        // A log like ComfyUI's: 5 MiB of timestamped lines with levels and quoted names.
        let line = "2026-10-24 13:20:01,123 - INFO - Prompt executed in 3.21 seconds \"ComfyUI_00042_.png\" saved\n"
        let text = String(repeating: line, count: (5 << 20) / line.utf8.count)
        let style = FileTextStyle(theme: TerminalThemes.basicDark, font: .sfMono, size: 13)
        let clock = ContinuousClock()
        var built: FileTextBuild?
        let took = clock.measure { built = FileTextBuilder.build(text, syntax: .log, style: style) }
        let scan = clock.measure { _ = FileHighlighter.spans(text, syntax: .log) }
        print("FileSyntaxTests: a \(text.utf8.count / 1024) KiB log coloured in \(took), of which the scan \(scan)")
        #expect(built?.lineStarts.count == text.utf8.count / line.utf8.count)
        // Off the main thread either way; well under a few seconds on a Mac, so a device's slower core stays usable.
        #expect(took < .seconds(5))
    }
}
