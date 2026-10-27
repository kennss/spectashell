//
//  @file        RunningShellsTests.swift
//  @description The Running section's shells (RunningShells.swift): a host kept under two names — the book's and
//               ~/.ssh/config's — lists each of its shells once, under the book's name; a shell open here is left to its
//               pane; two machines' keepers stay apart; this Mac's own shells, which a host of the book that is this
//               Mac lists too, are this Mac's; a device of this one's name, another by its id, holds its shells.
//               Remove is offered for an ended shell only; a host's card continues its shells that run. One machine
//               saved twice shows, opens and continues a shell under the host it was opened from.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-27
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

    /// One machine saved twice — the GPU box by its Tailscale address and by its LAN one, both in a team's group — lists
    /// each shell under both: it is shown under the host it was opened from, whose listing has it; by address when it
    /// came from neither; and under the other when only that one reached it. A teammate's iPad named the Mac's "GPU Box
    /// TEST team" shell "GPU Box LAN" (2026-10-27).
    @Test func aMachineSavedTwiceShowsAShellUnderTheHostItWasOpenedFrom() {
        let tailnet = "5CF6D74D-F57A-456C-B898-5CAC083998F9", lan = "CBFC9FD7-B7E4-436E-B98D-3FE30CAAB87D"
        func shell(_ id: String, from origin: String) -> TKKeptTerminal {
            TKKeptTerminal.with { $0.keeperID = id; $0.origin = origin }
        }
        let shells = [shell("t1", from: tailnet), shell("l1", from: lan), kept("o1")]
        let both = [
            RunningShells.Listing(key: "kennt@100.64.0.20", saved: true, hostID: tailnet, boot: "boot-gpu", kept: shells),
            RunningShells.Listing(key: "kennt@192.168.1.120", saved: true, hostID: lan, boot: "boot-gpu", kept: shells),
        ]
        let out = RunningShells.distinct(both, here: [])
        #expect(out.map(\.kept.keeperID) == ["t1", "l1", "o1"])
        #expect(out.map(\.key) == ["kennt@100.64.0.20", "kennt@192.168.1.120", "kennt@100.64.0.20"],
                "each under the host it was opened from; one from neither by address")
        #expect(out.first { $0.kept.keeperID == "l1" }?.kept.origin == lan)
        // Only the LAN address reached: every shell is shown there, to be opened through it.
        #expect(RunningShells.distinct([both[1]], here: []).map(\.key) == Array(repeating: "kennt@192.168.1.120", count: 3))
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

    /// The sidebar's Running dot: grey with no shell running — it was green with none (2026-10-27) — green with some,
    /// wherever they are held, amber while one waits; an ended shell runs no more.
    @Test func theRunningDotSaysWhetherAShellRunsOrWaits() {
        #expect(RunningShells.mark(of: []) == .none)
        #expect(RunningShells.mark(of: [shell("e", on: "nas", .ended(code: 0, signal: ""))]) == .none)
        #expect(RunningShells.mark(of: [shell("h", on: "nas", .heldElsewhere("MacBook Pro"))]) == .running)
        #expect(RunningShells.mark(of: [shell("p", on: "gpu", .atPrompt(since: nil)),
                                        shell("w", on: "gpu", .waiting)]) == .waiting)
    }

    /// A shell of one machine saved twice, found by its LAN address, is continued from the card of the host it was
    /// opened from — its Tailscale one — not the LAN host's (2026-10-27).
    @Test func aShellIsContinuedFromTheCardOfTheHostItWasOpenedFrom() {
        var found = shell("t", on: "192.168.1.120", .atPrompt(since: nil))
        found.hostID = "TAILNET"
        let lan = SCDestination.with { $0.host = "192.168.1.120"; $0.user = "kennt" }
        let tailnet = SCDestination.with { $0.host = "100.64.0.20"; $0.user = "kennt" }
        #expect(RunningShells.continuable([found], on: tailnet, hostID: "TAILNET").map(\.id) == ["t"])
        #expect(RunningShells.continuable([found], on: lan, hostID: "LAN").isEmpty)
    }
}
