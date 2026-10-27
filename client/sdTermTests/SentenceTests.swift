//
//  @file        SentenceTests.swift
//  @description A reason written as a sentence (Sentence.swift): a plain first word capitalised, a name, address,
//               path or label left as it was given, and one full stop at the end.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-10-27
//

import Testing
@testable import sdTerm

struct SentenceTests {
    @Test func aPlainFirstWordIsCapitalised() {
        #expect(Sentence.of("dial tcp 192.168.1.120:22: connect: no route to host")
            == "Dial tcp 192.168.1.120:22: connect: no route to host.")
        #expect(Sentence.of("permission denied.") == "Permission denied.")
    }

    /// The Mac's pane said "Kennt@192.168.1.120: dial tcp …" for the hop "kennt@192.168.1.120" (2026-10-27).
    @Test func aNameAnAddressAPathOrALabelKeepsItsCase() {
        #expect(Sentence.of("kennt@192.168.1.120: dial tcp 192.168.1.120:22: connect: no route to host")
            == "kennt@192.168.1.120: dial tcp 192.168.1.120:22: connect: no route to host.")
        #expect(Sentence.of("nas: connection refused") == "nas: connection refused.")
        #expect(Sentence.of("/home/kennt/notes: permission denied") == "/home/kennt/notes: permission denied.")
        #expect(Sentence.of("gpu-box.local is not reachable") == "gpu-box.local is not reachable.")
        #expect(Sentence.of("Already a sentence.") == "Already a sentence.")
    }

    @Test func nothingIsNoSentence() {
        #expect(Sentence.of("").isEmpty)
        #expect(Sentence.of("  \n").isEmpty)
    }
}
