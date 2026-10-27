//
//  @file        Sentence.swift
//  @description A reason the core or a host gave, written as a sentence for the screen: its first word capitalised
//               when it is a plain word, and a full stop at its end. Every pane line, notice, file manager report and
//               forward's error says its reason this way.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-27
//
//  Was four copies (PaneLines, Attention, FilesModel, PortForwardingView), each capitalising the first letter whatever
//  it began: a connection's error starts with its hop, "kennt@192.168.1.120: dial tcp …", and the Mac's pane said
//  "Kennt@192.168.1.120" (2026-10-27). A name, an address, a path or a label ("nas:", "ssh:") keeps its case; only a
//  first word of lower-case letters alone ("dial", "permission") is capitalised.
//

import Foundation

enum Sentence {
    /// `text` as a sentence: its first word capitalised when it is a plain word, ended with a full stop; "" for none.
    static func of(_ text: String) -> String {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }
        let first = text.prefix { !$0.isWhitespace }
        let plain = first.allSatisfy { $0.isASCII && $0.isLowercase && $0.isLetter }
        let out = plain ? first.prefix(1).uppercased() + text.dropFirst() : text
        return out.hasSuffix(".") ? out : out + "."
    }
}
