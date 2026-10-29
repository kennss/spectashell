//
//  @file        HangulKeys.swift
//  @description A command typed with the Korean input on (Docs/design/04-APP.md §1): the keys that made it, read back
//               as the Latin letters they carry on a Korean keyboard (two-set, 두벌식), so "ㅣㄴ" is "ls" — what a pane
//               offers to run when the shell did not find the command.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  A syllable is taken apart into its jamo (Unicode's arithmetic: 19 initials × 21 vowels × 28 finals from U+AC00),
//  and each jamo into the keys that type it: a compound vowel or final into its two (ㅘ is h k, ㄳ is r t). The
//  shifted jamo (ㅃ ㅉ ㄸ ㄲ ㅆ ㅒ ㅖ) are capitals. Anything else stays as typed, so "ㅣㄴ -ㅁㅣ" is "ls -al". A capital
//  typed with Shift on a key with no shifted jamo cannot be told from the lower case: it comes back lower.
//

import Foundation

enum HangulKeys {
    /// The keys of each compatibility jamo (U+3131…U+3163), two-set.
    private static let keys: [Character: String] = [
        "ㄱ": "r", "ㄲ": "R", "ㄳ": "rt", "ㄴ": "s", "ㄵ": "sw", "ㄶ": "sg", "ㄷ": "e", "ㄸ": "E", "ㄹ": "f", "ㄺ": "fr",
        "ㄻ": "fa", "ㄼ": "fq", "ㄽ": "ft", "ㄾ": "fx", "ㄿ": "fv", "ㅀ": "fg", "ㅁ": "a", "ㅂ": "q", "ㅃ": "Q", "ㅄ": "qt",
        "ㅅ": "t", "ㅆ": "T", "ㅇ": "d", "ㅈ": "w", "ㅉ": "W", "ㅊ": "c", "ㅋ": "z", "ㅌ": "x", "ㅍ": "v", "ㅎ": "g",
        "ㅏ": "k", "ㅐ": "o", "ㅑ": "i", "ㅒ": "O", "ㅓ": "j", "ㅔ": "p", "ㅕ": "u", "ㅖ": "P", "ㅗ": "h", "ㅘ": "hk",
        "ㅙ": "ho", "ㅚ": "hl", "ㅛ": "y", "ㅜ": "n", "ㅝ": "nj", "ㅞ": "np", "ㅟ": "nl", "ㅠ": "b", "ㅡ": "m", "ㅢ": "ml",
        "ㅣ": "l",
    ]
    /// A syllable's initials, vowels and finals (the first final: none), as compatibility jamo.
    private static let initials = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    private static let vowels = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
    private static let finals: [Character?] = [nil] + Array("ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ").map { $0 }

    /// `text` as the Latin keys that typed it, when it holds Korean; nil when it holds none.
    static func latin(_ text: String) -> String? {
        var out = ""
        var korean = false
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (0xAC00...0xD7A3).contains(value) {
                korean = true
                let index = Int(value - 0xAC00)
                for jamo in [initials[index / 588], vowels[index % 588 / 28]] + [finals[index % 28]].compactMap({ $0 }) {
                    out += keys[jamo] ?? String(jamo)
                }
            } else if let keys = keys[Character(scalar)] {
                korean = true
                out += keys
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
        return korean ? out : nil
    }

    /// What to offer after `command` ended with `exitCode`: the command as its keys, when the shell did not find it
    /// (127) and it was typed with the Korean input on — its first word Korean, the Latin one a command's name.
    static func suggestion(for command: String, exitCode: Int32) -> String? {
        guard exitCode == 127 else { return nil }
        let trimmed = command.trimmingCharacters(in: .whitespaces)
        guard let first = trimmed.split(separator: " ").first, latin(String(first)) != nil,
              let meant = latin(trimmed), let name = meant.split(separator: " ").first,
              name.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0)) }) else { return nil }
        return meant
    }
}
