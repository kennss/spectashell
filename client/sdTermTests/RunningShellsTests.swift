//
//  @file        RunningShellsTests.swift
//  @description The Running section's shells (RunningShells.swift): a host kept under two names — the book's and
//               ~/.ssh/config's — lists each of its shells once, under the book's name; a shell open here is left to its
//               pane; two machines' keepers stay apart; this Mac's own shells, which a host of the book that is this
//               Mac lists too, are this Mac's; a device of this one's name, another by its id, holds its shells.
//               Remove is offered for an ended shell only; a host's card continues its shells that run.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-25
//

import Foundation
import Testing
import SDCoreBridge
import TerminalKit
@testable import sdTerm

struct RunningShellsTests {
    private func kept(_ id: String) -> TKKeptTerminal { TKKeptTerminal.with { $0.keeperID = id } }

    @Test func aHostKeptUnderTwoNamesListsEachShellOnce() {
        let shells = [kept("a1"), kept("b2"), kept("c3")]
        let listings = [
            RunningShells.Listing(key: "gpu", saved: false, boot: "boot-gpu", kept: shells),
            RunningShells.Listing(key: "kennt@100.64.0.9", saved: true, boot: "boot-gpu", kept: shells),
            RunningShells.Listing(key: "nas", saved: false, boot: "boot-nas", kept: [kept("a1")]),
        ]
        let out = RunningShells.distinct(listings, here: ["c3"])
        #expect(out.map(\.kept.keeperID) == ["a1", "b2", "a1"])
        #expect(out.map(\.key) == ["kennt@100.64.0.9", "kennt@100.64.0.9", "nas"],
                "the book's name first; another machine's keeper of the same id is its own")
    }

    @Test func thisMacsShellsAreThisMacsThoughAHostOfTheBookListsThem() {
        let listings = [
            RunningShells.Listing(key: "kennt@100.64.0.5", saved: true, boot: "1792252571.069066",
                                  kept: [kept("m1"), kept("m2")]),
            RunningShells.Listing(key: RunningShells.thisMac, here: true, saved: false, boot: "1792252571.069066",
                                  kept: [kept("m1"), kept("m2")]),
        ]
        let out = RunningShells.distinct(listings, here: [])
        #expect(out.map(\.kept.keeperID) == ["m1", "m2"])
        #expect(out.allSatisfy { $0.key == RunningShells.thisMac })
    }

    @Test func thisMacsBootReadsAsItsKeeperProgramWritesIt() {
        // "<seconds>.<microseconds>", the microseconds in six digits (core/internal/hostboot).
        let boot = BootID.current
        let parts = boot.split(separator: ".")
        #expect(parts.count == 2 && parts[1].count == 6 && Int(parts[0]) != nil && Int(parts[1]) != nil, "\(boot)")
    }
}

/// Who holds a kept shell, by the device's id: two iPads both named "iPad" (2026-10-25).
@MainActor
struct HolderTests {
    private func kept(name: String, id: String) -> TKKeptTerminal {
        TKKeptTerminal.with {
            $0.attached = true
            $0.heldBy = name
            $0.heldByID = id
        }
    }

    @Test func aDeviceOfTheSameNameIsAnother() {
        let me = TerminalSession.deviceName
        #expect(TerminalSession.holdsHere(kept(name: me, id: TerminalSession.deviceID)))
        let other = kept(name: me, id: "another-device")
        #expect(!TerminalSession.holdsHere(other))
        #expect(TerminalSession.holder(of: other) == "another \(me)")
        #expect(TerminalSession.holder(of: kept(name: "Kennt's iPhone", id: "x")) == "Kennt's iPhone")
        // A keeper told no id, from before: by the name, as then.
        #expect(TerminalSession.holdsHere(kept(name: me, id: "")))
    }
}

/// Which shells Remove is offered for: one that ended, kept elsewhere only for its end to be seen.
struct RemoveTests {
    private func shell(_ state: RunningShell.State) -> RunningShell {
        RunningShell(id: "k1", name: "bash", host: "GPU Box", folder: "~", state: state, preview: [], handle: nil,
                     destination: nil, kept: TKKeptTerminal.with { $0.keeperID = "k1" }, hostBoot: "",
                     look: .kind(.linux, .hue(242)))
    }

    @Test func anEndedShellCanBeRemovedARunningOneCannot() {
        #expect(shell(.ended(code: 0, signal: "")).canBeRemoved)
        #expect(!shell(.atPrompt(since: nil)).canBeRemoved)
        #expect(!shell(.running(since: nil)).canBeRemoved)
        #expect(!shell(.heldElsewhere("iPad")).canBeRemoved)
    }
}

/// Which shells a host's card continues: its host's, not ended — so a device takes the shell another left rather than
/// starting a second one (Kennt, 2026-10-25: the Mac's lid closed, the work goes on on the iPad).
struct ContinueTests {
    private func shell(_ id: String, on host: String, _ state: RunningShell.State) -> RunningShell {
        RunningShell(id: id, name: "bash", host: host, folder: "~", state: state, preview: [], handle: nil,
                     destination: SCDestination.with { $0.host = host; $0.user = "kennt" },
                     kept: TKKeptTerminal.with { $0.keeperID = id }, hostBoot: "", look: .kind(.linux, .hue(242)))
    }

    @Test func aHostsCardContinuesItsOwnShellsThatRun() {
        let shells = [shell("a", on: "nas", .heldElsewhere("MacBook Pro")), shell("b", on: "nas", .ended(code: 0, signal: "")),
                      shell("c", on: "gpu", .atPrompt(since: nil))]
        let nas = SCDestination.with { $0.host = "nas"; $0.user = "kennt" }
        #expect(RunningShells.continuable(shells, on: nas).map(\.id) == ["a"])
        #expect(RunningShells.continuable(shells, on: SCDestination.with { $0.host = "box" }).isEmpty)
    }
}
