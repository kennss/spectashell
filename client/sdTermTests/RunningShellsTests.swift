//
//  @file        RunningShellsTests.swift
//  @description The Running section's shells (RunningShells.swift), and its dot — red for a shell in trouble, a link
//               lost or a crash, and said in words: a host kept under two names — the book's and
//               ~/.ssh/config's — lists each of its shells once, under the book's name; a shell open here is left to its
//               pane; two machines' keepers stay apart; this Mac's own shells, which a host of the book that is this
//               Mac lists too, are this Mac's; a device of this one's name, another by its id, holds its shells.
//               Remove is offered for an ended shell only; a host's card continues its shells that run. One machine
//               saved twice shows, opens and continues a shell under the host it was opened from. A shell elsewhere whose
//               program is blocked waits; a card's title is its project folder; a team's host is marked so. Another
//               device's desk of several shells is offered of those that can be opened here, under its first shell's
//               machine (2026-10-30), and its shells have no cards of their own; and a desk of this device's, of its
//               shells open here, is shown first — taken back in its panes when another device took them over.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//

import Foundation
import Testing
import SDCoreBridge
import Hosts
import Layout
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
        // "<seconds>.<microseconds>", the microseconds in six digits (engine/host/hostboot).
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

    /// A shell that needs the user is red, before any waiting one (a review of 2026-10-27): its link ended for good, or
    /// a crash signal ended it. An exit code is no crash — bash exits with its last command's status, and the GPU box's
    /// keepers ended 0 and 130 from ordinary closes — nor are the signals a shell is closed with. A pane reconnecting
    /// by itself is neither running nor in trouble.
    @Test func aShellInTroubleIsRedAndAnExitCodeIsNoCrash() {
        #expect(RunningShells.mark(of: [shell("w", on: "gpu", .waiting), shell("l", on: "gpu", .lost("the host closed it"))])
                == .trouble)
        #expect(RunningShells.mark(of: [shell("k", on: "gpu", .ended(code: -1, signal: "SIGKILL"))]) == .trouble)
        #expect(RunningShells.mark(of: [shell("s", on: "gpu", .ended(code: -1, signal: "SIGSEGV"))]) == .trouble)
        for ordinary in [RunningShell.State.ended(code: 130, signal: ""), .ended(code: 1, signal: ""),
                         .ended(code: -1, signal: "SIGHUP"), .ended(code: -1, signal: "SIGTERM")] {
            #expect(RunningShells.mark(of: [shell("e", on: "gpu", ordinary)]) == .none)
        }
        #expect(RunningShells.mark(of: [shell("r", on: "gpu", .reconnecting)]) == .none)
        #expect(RunningShells.mark(of: [shell("r", on: "gpu", .reconnecting), shell("p", on: "gpu", .atPrompt(since: nil))])
                == .running)
    }

    /// The Running row's words, for its tooltip and VoiceOver: what needs the user first.
    @Test func theRunningRowSaysInWordsWhatItsDotMeans() {
        #expect(RunningShells.summary(of: []) == "No shell running")
        let shells = [shell("p", on: "gpu", .atPrompt(since: nil)), shell("q", on: "gpu", .running(since: nil)),
                      shell("w", on: "gpu", .waiting), shell("l", on: "nas", .lost("")),
                      shell("k", on: "nas", .ended(code: -1, signal: "SIGKILL")), shell("e", on: "nas", .ended(code: 0, signal: ""))]
        #expect(RunningShells.summary(of: shells) == "1 connection lost, 1 crashed or killed, 1 waiting for you, 2 running")
    }

    /// A link that has not come back for a minute is red, its host not reached — a wake or a change of network brings
    /// one back within seconds, so red does not light at each — and its pane and card offer Reconnect (a review of
    /// 2026-10-27).
    @MainActor @Test func aLinkNotBackAfterAMinuteIsRedWithReconnect() throws {
        let handle = TerminalHandle(id: 1, destination: SCDestination.with { $0.host = "gpu" })
        handle.keeperID = "k1"
        handle.state = .reconnecting
        let lost = Date(timeIntervalSince1970: 1_800_000_000)
        handle.reconnectingSince = lost
        handle.noteStillTrying(now: lost + 20)
        #expect(!handle.stillTrying && RunningShells.state(of: handle, started: nil) == .reconnecting)
        handle.noteStillTrying(now: lost + TerminalSession.stillTryingAfter)
        #expect(handle.stillTrying && RunningShells.state(of: handle, started: nil) == .stillTrying)
        let pane = try #require(PaneState.of(handle, hostName: "GPU Box"))
        #expect(pane.actions.contains(.reconnect) && pane.title.contains("cannot be reached"))

        let here = RunningShell(id: "k1", name: "zsh", host: "GPU Box", folder: "~", state: .stillTrying, preview: [],
                                handle: handle, destination: handle.destination, kept: nil, hostBoot: "",
                                look: .kind(.linux, .hue(242)))
        #expect(here.isTrouble && here.canBeReconnected)
        #expect(RunningShells.summary(of: [here]) == "1 host not reached")
        #expect(!shell("e", on: "gpu", .lost("")).canBeReconnected, "a shell not open here has no pane to reconnect")

        handle.state = .running   // came back; a later lost link starts again
        handle.noteStillTrying(now: lost + 120)
        #expect(RunningShells.state(of: handle, started: nil) != .stillTrying)
    }

    /// Shells that would read alike — one host, the same program, the same folder — are numbered from the second on, by
    /// their ids: two cards both read "this Mac ~" (a review of 2026-10-27).
    @Test func shellsThatReadAlikeAreNumbered() {
        let shells = RunningShells.numbered([shell("b", on: "this Mac", .atPrompt(since: nil)),
                                             shell("a", on: "this Mac", .atPrompt(since: nil)),
                                             shell("c", on: "gpu", .atPrompt(since: nil))])
        #expect(shells.map(\.hostTitle) == ["this Mac · 2", "this Mac", "gpu"])
    }

    /// A shell waiting behind a red dot is counted in amber beside the row's count, so it is not lost behind one in
    /// trouble; ended shells can all be removed at once.
    @Test func aShellWaitingBehindARedDotIsCountedAndEndedOnesGoTogether() {
        let shells = [shell("l", on: "gpu", .lost("")), shell("w", on: "gpu", .waiting), shell("x", on: "gpu", .waiting),
                      shell("e", on: "nas", .ended(code: 0, signal: "")), shell("f", on: "nas", .ended(code: 1, signal: ""))]
        #expect(RunningShells.waitingBehind(shells) == 2)
        #expect(RunningShells.waitingBehind(Array(shells.dropFirst())) == 0, "an amber dot says it itself")
        #expect(RunningShells.removable(shells).map(\.id) == ["e", "f"])
    }

    /// A pane whose link to its keeper ended for good stays in Running, lost, until Reconnect — it was left out, and a
    /// shell in trouble vanished; one another device took over, or whose keeper ended, is left out.
    @MainActor @Test func aPaneWhoseLinkEndedStaysInRunningAsLost() {
        let handle = TerminalHandle(id: 1, destination: SCDestination.with { $0.host = "gpu" })
        handle.keeperID = "k1"
        handle.state = .lost(takenOver: false, reason: "the host closed it")
        #expect(RunningShells.state(of: handle, started: nil) == .lost("the host closed it"))
        handle.state = .reconnecting
        #expect(RunningShells.state(of: handle, started: nil) == .reconnecting)
        handle.state = .lost(takenOver: true, reason: "")
        #expect(RunningShells.state(of: handle, started: nil) == nil)
        handle.state = .running
        handle.gone = .ended(nil)
        #expect(RunningShells.state(of: handle, started: nil) == nil)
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

    // MARK: Lines per machine (2026-10-29)

    private func shell(_ id: String, host: String, hostID: String = "", state: RunningShell.State) -> RunningShell {
        RunningShell(id: id, name: "bash", host: host, folder: "~", state: state, preview: [], handle: nil, destination: nil,
                     kept: nil, hostBoot: "", look: .glyph("G", .gray), hostID: hostID)
    }

    /// Shells are lined up by machine — the book's host, else the place's name — those needing the user first.
    @Test func runningListsALinePerMachineThoseNeedingTheUserFirst() {
        let shells = [shell("a", host: "this Mac", state: .running(since: nil)),
                      shell("b", host: "GPU Box", hostID: "gpu", state: .running(since: nil)),
                      shell("c", host: "GPU Box", hostID: "gpu", state: .waiting),
                      shell("d", host: "NAS", hostID: "nas", state: .lost("reset"))]
        let groups = RunningShells.groups(shells)
        #expect(groups.map(\.host) == ["NAS", "GPU Box", "this Mac"])
        #expect(groups[1].shells.map(\.id) == ["b", "c"] && groups[1].mark == .waiting)
        #expect(groups[1].summary == "2 shells · 1 waiting" && groups[0].summary == "1 shell · 1 need you")
        #expect(groups[0].opensByItself && groups[1].opensByItself && !groups[2].opensByItself)
    }

    /// The user's open or closed line is kept on the device, until the line asks more of them than when they chose.
    @MainActor @Test func aLineStaysAsTheUserLeftItUntilItAsksMore() {
        let defaults = UserDefaults(suiteName: "running-groups-\(UUID().uuidString)")!
        let choices = RunningGroupChoices(defaults: defaults)
        var quiet = RunningShells.groups([shell("a", host: "GPU Box", hostID: "gpu", state: .running(since: nil))])[0]
        #expect(!choices.isOpen(quiet))
        choices.toggle(quiet)
        #expect(choices.isOpen(quiet))
        #expect(RunningGroupChoices(defaults: defaults).isOpen(quiet)) // kept on the device
        choices.toggle(quiet)
        #expect(!choices.isOpen(quiet))
        // Closed while running: a shell waiting there opens it again.
        quiet = RunningShells.groups([shell("a", host: "GPU Box", hostID: "gpu", state: .waiting)])[0]
        #expect(choices.isOpen(quiet))
        choices.toggle(quiet)
        #expect(!choices.isOpen(quiet))
    }

    /// A shell kept elsewhere waits while its program says it is blocked, as its keeper reads it (KEEPER.md §4) — before
    /// it is held by another device, which matters less than what it asks — so its machine's line opens by itself and
    /// the sidebar's dot is amber on every device, not only the one whose pane it is (a review of 2026-10-29).
    @MainActor @Test func aShellElsewhereWhoseProgramIsBlockedWaits() {
        let blocked = TKKeptTerminal.with {
            $0.keeperID = "k1"; $0.program = "claude"; $0.status = "blocked"; $0.statusKind = "permission"
            $0.attached = true; $0.heldBy = "Someone's iPad"; $0.heldByID = "another-device"
        }
        #expect(RunningShells.state(of: blocked) == .waiting)
        var working = blocked
        working.status = "working"
        #expect(RunningShells.state(of: working) == .heldElsewhere("Someone's iPad"))
        var ended = blocked
        ended.exited = true
        #expect(RunningShells.state(of: ended) == .ended(code: 0, signal: ""))
        let group = RunningShells.groups([shell("a", host: "MacbookPro", hostID: "mac", state: .running(since: nil)),
                                          shell("b", host: "MacbookPro", hostID: "mac",
                                                state: RunningShells.state(of: blocked))])[0]
        #expect(group.mark == .waiting && group.summary == "2 shells · 1 waiting" && group.opensByItself)
    }
}

/// A Running card's words under its machine's line (a review of 2026-10-29): the project it works on in bold, what runs
/// small under it, without the ids a person cannot read.
struct RunningCardWordsTests {
    private func shell(_ name: String, folder: String) -> RunningShell {
        RunningShell(id: "k1", name: name, host: "MacbookPro", folder: folder, state: .running(since: nil), preview: [],
                     handle: nil, destination: nil, kept: nil, hostBoot: "", look: .glyph("M", .gray))
    }

    @Test func theTitleIsTheFolderAndTheCommandLosesItsIDs() {
        let claude = shell("claude --resume 3f2a9c1e-7b4d-4e8a-9c0f-1d2e3f4a5b6c", folder: "~/Desktop/Developments/ktop")
        #expect(claude.titleInGroup == "ktop")
        #expect(claude.command == "claude --resume")
        #expect(claude.detailLinesInGroup == ["claude --resume"])
        #expect(RunningShell.readable("git checkout 9fceb02d0ae598e95dc970b74767f19372d61af8") == "git checkout")
        #expect(RunningShell.readable("python train.py --epochs 12") == "python train.py --epochs 12")
        #expect(RunningShell.readable("printf deadbeefcafe") == "printf deadbeefcafe", "letters alone are a word")
        // At its prompt the folder alone says it; with no folder known, what runs is the title.
        #expect(shell("zsh", folder: "~").titleInGroup == "~")
        #expect(shell("zsh", folder: "~").detailLinesInGroup == [""])
        #expect(shell("btop", folder: "").titleInGroup == "btop")
        #expect(shell("btop", folder: "").detailLinesInGroup == [""])
    }
}

/// A host shared with a team says so on its card and row (a review of 2026-10-29), with whose team it is.
struct TeamMarkTests {
    @MainActor @Test func aTeamsHostIsMarkedWithItsTeamAndAnotherIsNot() {
        let mine = HostGroup(name: "Team Test"), theirs = HostGroup(name: "Lab")
        let shared = SavedHost(address: "192.168.1.120", groupID: mine.id)
        let viewed = SavedHost(address: "10.0.0.2", groupID: theirs.id)
        let plain = SavedHost(address: "nas.local")
        let book = HostBook(hosts: [shared, viewed, plain], groups: [mine, theirs],
                            teams: [mine.id: GroupTeam(), theirs.id: GroupTeam(owner: "Kennt Kim")])
        let mark = TeamMark.of(shared, in: book)
        #expect(mark?.name == "Team Test" && mark?.words == "Shared with the team Team Test")
        #expect(TeamMark.of(viewed, in: book)?.words == "Kennt Kim's team Lab, view only")
        #expect(TeamMark.of(plain, in: book) == nil)
        #expect(TeamMark.of(shared, in: book, named: false)?.named == false)
    }
}


/// Another device's desk of several shells in Running (05-WINDOWS.md §1): offered of the shells that can be opened here —
/// kept elsewhere, not open here, not ended — when two or more can, under the line of its first shell's machine.
struct RunningDeskTests {
    private let desk = SharedArrangement(id: "d1", device: "MacBook Pro", at: 1, tab: SavedTab(
        root: SavedPane(axis: .horizontal, children: [SavedPane(keeper: "a"), SavedPane(keeper: "b"), SavedPane(keeper: "c")],
                        fractions: [1 / 3, 1 / 3, 1 / 3]), focus: "a")).encoded

    private func shell(_ id: String, on host: String, _ state: RunningShell.State) -> RunningShell {
        RunningShell(id: id, name: "claude", host: host, folder: "~/dev/\(id)", state: state, preview: [], handle: nil,
                     destination: SCDestination.with { $0.host = host; $0.user = "kennt" },
                     kept: TKKeptTerminal.with { $0.keeperID = id; $0.arrangement = desk }, hostBoot: "",
                     look: .kind(.macOS, .gray))
    }

    @Test func aDeskIsOfferedOfTheShellsThatCanBeOpenedHere() {
        let shells = [shell("a", on: "mac", .running(since: nil)), shell("b", on: "mac", .heldElsewhere("MacBook Pro")),
                      shell("c", on: "mac", .ended(code: 0, signal: ""))]
        let desks = RunningShells.desks(shells)
        #expect(desks.map(\.members) == [["a", "b"]])
        #expect(desks.first?.arrangement.device == "MacBook Pro")
        // With one left to open, there is no desk to offer.
        #expect(RunningShells.desks([shells[0], shells[2]]).isEmpty)
    }

    @Test func aDeskIsShownUnderItsFirstShellsMachine() {
        let shells = [shell("a", on: "mac", .running(since: nil)), shell("b", on: "gpu", .running(since: nil))]
        let desks = RunningShells.desks(shells)
        let groups = RunningShells.groups(shells)
        let mac = groups.first { $0.host == "mac" }!
        let gpu = groups.first { $0.host == "gpu" }!
        #expect(RunningShells.desks(desks, of: mac).map(\.id) == ["d1"])
        #expect(RunningShells.desks(desks, of: gpu).isEmpty)
    }

    @MainActor @Test func aDeskOfThisDeviceIsShownToo() throws {
        func openHere(_ id: String) -> RunningShell {
            RunningShell(id: id, name: "zsh", host: "mac", folder: "~", state: .atPrompt(since: nil), preview: [],
                         handle: TerminalHandle(id: 1, destination: nil), destination: nil, kept: nil, hostBoot: "",
                         look: .kind(.macOS, .gray))
        }
        let own = try #require(SharedArrangement(id: "here", device: "iPad", tab: SavedTab(
            root: SavedPane(axis: .horizontal, children: [SavedPane(keeper: "x"), SavedPane(keeper: "y")],
                            fractions: [0.5, 0.5]), focus: "x")))
        let shells = [openHere("x"), openHere("y"), shell("a", on: "mac", .running(since: nil)),
                      shell("b", on: "mac", .running(since: nil))]
        let desks = RunningShells.desks(shells, here: [own])
        // This device's first, then the other device's.
        #expect(desks.map(\.id) == ["here", "d1"] && desks[0].members == ["x", "y"])
        #expect(RunningDeskCard.isHere([shells[0], shells[1]]) && !RunningDeskCard.isHere([shells[2]]))
        // A desk here with one of its shells listed is no desk to show.
        #expect(RunningShells.desks([openHere("x")], here: [own]).isEmpty)
    }

    /// Kennt, 2026-10-30: the Mac's own desk, which the iPad took over, read "Open as on MacBook Pro" on the Mac, and
    /// opened a second desk beside the panes the shells were taken from.
    @MainActor @Test func aDeskOfThisDeviceTakenOverIsTakenBack() throws {
        let own = try #require(SharedArrangement(id: "here", device: "MacBook Pro", tab: SavedTab(
            root: SavedPane(axis: .horizontal, children: [SavedPane(keeper: "a"), SavedPane(keeper: "b")],
                            fractions: [0.5, 0.5]), focus: "a")))
        var shells = [shell("a", on: "mac", .heldElsewhere("iPad")), shell("b", on: "mac", .heldElsewhere("iPad"))]
        for index in shells.indices {
            let pane = TerminalHandle(id: UInt64(index + 1), destination: nil)
            pane.keeperID = shells[index].id
            pane.state = .lost(takenOver: true, reason: "")
            #expect(RunningShells.wasTakenOver(pane))
            shells[index].takenFrom = pane
        }
        // This device's desk, once: not offered again as the keepers' to open in a new desk.
        let desks = RunningShells.desks(shells, here: [own])
        #expect(desks.map(\.id) == ["here"] && desks[0].members == ["a", "b"])
        #expect(RunningDeskCard.isHere(shells))
        #expect(RunningDeskCard.action(desks[0], shells) == "Take Back")
        // Nothing here to take back in: the device that has the desk is named.
        let away = [shell("a", on: "mac", .heldElsewhere("iPad")), shell("b", on: "mac", .heldElsewhere("iPad"))]
        #expect(RunningDeskCard.action(RunningShells.desks(away)[0], away) == "Open as on MacBook Pro")
    }

    @MainActor @Test func aPaneThatLostItsLinkWasNotTakenOver() {
        let pane = TerminalHandle(id: 1, destination: nil)
        pane.keeperID = "a"
        pane.state = .lost(takenOver: false, reason: "network")
        #expect(!RunningShells.wasTakenOver(pane))
    }

    @Test func aDesksShellsHaveNoCardsOfTheirOwn() {
        let shells = [shell("a", on: "mac", .running(since: nil)), shell("b", on: "mac", .running(since: nil)),
                      shell("c", on: "mac", .ended(code: 0, signal: ""))]
        let desks = RunningShells.desks(shells)
        // The ended one, not in the desk offered, keeps its card.
        #expect(RunningShells.outsideDesks(shells, desks).map(\.id) == ["c"])
        #expect(RunningShells.outsideDesks(shells, []).map(\.id) == ["a", "b", "c"])
    }
}
