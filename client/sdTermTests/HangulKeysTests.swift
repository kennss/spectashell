//
//  @file        HangulKeysTests.swift
//  @description A command typed with the Korean input on (HangulKeys.swift): read back as its two-set keys — jamo,
//               syllables with compound vowels and finals, shifted jamo as capitals, what is not Korean kept — and
//               offered only when the shell did not find it (127) and its first word was Korean.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//

import Testing
@testable import sdTerm

struct HangulKeysTests {
    @Test func koreanIsReadBackAsItsKeys() {
        #expect(HangulKeys.latin("ㅣㄴ") == "ls", "History held this one (2026-10-25)")
        #expect(HangulKeys.latin("ㅣㄴ -ㅁㅣ") == "ls -al")
        #expect(HangulKeys.latin("ㅊㅇ") == "cd")
        #expect(HangulKeys.latin("햣") == "git", "a syllable taken apart")
        #expect(HangulKeys.latin("ㅔㅈㅇ") == "pwd")
        #expect(HangulKeys.latin("둣ㅁ") == "enta" && HangulKeys.latin("뫄") == "ahk", "a compound vowel is its two keys")
        #expect(HangulKeys.latin("ㅃ") == "Q", "a shifted jamo is a capital")
        #expect(HangulKeys.latin("ls -la") == nil, "nothing Korean: nothing to offer")
    }

    @Test func onlyACommandNotFoundAndTypedInKoreanIsOffered() {
        #expect(HangulKeys.suggestion(for: "ㅣㄴ", exitCode: 127) == "ls")
        #expect(HangulKeys.suggestion(for: "ㅣㄴ -ㅁㅣ", exitCode: 127) == "ls -al")
        #expect(HangulKeys.suggestion(for: "ㅣㄴ", exitCode: 1) == nil, "found, and failed for its own reason")
        #expect(HangulKeys.suggestion(for: "cd 문서", exitCode: 127) == nil, "a Korean argument is meant")
        #expect(HangulKeys.suggestion(for: "echo 안녕", exitCode: 0) == nil)
    }
}
