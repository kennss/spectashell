//
//  @file        ShellEndTests.swift
//  @description What a pane says of its shell found gone (PaneState.ended), from how its keeper ended: closed, and on
//               which device — this one, another of the same name, or one that named none — and when; its program's
//               exit, before a device removed it or after a day with no one; its keeper stopped without a word; and
//               no word at all; a signal that ended its keeper, named. Kennt, 2026-10-26: the Mac closed two shells, and the iPads' tabs said their programs
//               had ended.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-29
//

import Foundation
import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct ShellEndTests {
    private func end(_ how: SCKeeperEnd.How, by: String = "", byID: String = "", exit: Int32? = nil,
                     signal: String = "", at date: Date = Date()) -> SCKeeperEnd {
        SCKeeperEnd.with {
            $0.how = how
            $0.by = by
            $0.byID = byID
            $0.ended = Int64(date.timeIntervalSince1970)
            if let exit {
                $0.exited = true
                $0.exitCode = exit
                $0.signal = signal
            }
        }
    }

    @Test func closedOnAnotherDeviceSaysWhichAndWhen() {
        let now = Date()
        // A name no test host has: this Mac's own may well be "MacBook Pro".
        let said = PaneState.ended(end(.closed, by: "Studio of Tests", byID: "mac-id", at: now), host: "MacbookPro",
                                   remote: true)
        #expect(said.title == "This shell on MacbookPro was closed")
        #expect(said.detail == "Closed on Studio of Tests at \(now.formatted(date: .omitted, time: .shortened)).")
    }

    @Test func closedHereOrByASameNamedDeviceOrByNoName() {
        let here = PaneState.ended(end(.closed, by: TerminalSession.deviceName, byID: TerminalSession.deviceID),
                                   host: "box", remote: true)
        #expect(here.detail.hasPrefix("Closed on this device at "))
        let twin = PaneState.ended(end(.closed, by: TerminalSession.deviceName, byID: "another-id"), host: "box",
                                   remote: true)
        #expect(twin.detail.hasPrefix("Closed on another \(TerminalSession.deviceName) at "))
        let nameless = PaneState.ended(end(.closed), host: "box", remote: true)
        #expect(nameless.detail.hasPrefix("Closed by another device at "))
    }

    @Test func aDayAgoSaysYesterday() {
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let said = PaneState.ended(end(.closed, by: "Studio of Tests", byID: "m", at: yesterday), host: "box", remote: true)
        #expect(said.detail.contains(" yesterday at "))
    }

    @Test func aProgramThatEndedByItselfSaysItsExitFirst() {
        let removed = PaneState.ended(end(.closed, by: "Tablet of Tests", byID: "i", exit: 3), host: "box", remote: true)
        #expect(removed.title == "This shell on box has ended")
        #expect(removed.detail.hasPrefix("Its program exited with code 3. Closed on Tablet of Tests at "))
        let signalled = PaneState.ended(end(.expired, exit: -1, signal: "SIGKILL"), host: "box", remote: true)
        #expect(signalled.detail == "Its program was ended by SIGKILL. No device opened it within a day.")
    }

    @Test func aKeeperGoneWithoutAWordOrWithNoWord() {
        let lost = PaneState.ended(end(.lost), host: "box", remote: true)
        #expect(lost.detail == "Its keeper stopped without a word: it was killed, or box shut down.")
        let here = PaneState.ended(end(.lost), host: "This Mac", remote: false)
        #expect(here.title == "This shell here has ended")
        #expect(here.detail == "Its keeper stopped without a word: it was killed, or this Mac shut down.")
        let none = PaneState.ended(nil, host: "box", remote: true)
        #expect(none.title == "This shell on box has ended")
        #expect(none.detail == "Its keeper is gone and left no word of how.")
    }

    /// A keeper a signal ended says which (KEEPER.md §7, 2026-10-29): before, it went without a word.
    @Test func aKeeperEndedByASignalNamesIt() {
        var signalled = end(.signalled)
        signalled.keeperSignal = "SIGTERM"
        let said = PaneState.ended(signalled, host: "This Mac", remote: false)
        #expect(said.title == "This shell here has ended")
        #expect(said.detail.hasPrefix("Its keeper was ended by SIGTERM at "))
    }
}
