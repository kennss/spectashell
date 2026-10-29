//
//  @file        TabTitleTests.swift
//  @description How tabs are named (TabModel, Docs/design/05-WINDOWS.md §1): a pane on a host by the host's name, a
//               local shell by its program's title; tabs on one host told apart by what runs in each, then by its
//               folder; the user's own name kept as given; and what the iPhone's header says beside the name.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-24
//  @lastUpdated 2026-10-30
//
//  Three "MacBook pro" tabs on the iPad and two "GPU Box" ones could not be told apart (Kennt, 2026-10-24).
//

import Foundation
import Layout
import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct TabTitleTests {
    private static let box = SCDestination.with { $0.host = "100.88.12.4"; $0.user = "stan" }

    /// A tab whose one pane runs `program` in `folder` on `destination` (nil: this device), titled `title` by it.
    private func tab(_ id: UInt64, on destination: SCDestination? = box, program: String = "bash", folder: String = "",
                     title: String = "stan@gpu: ~", named: String = "")
        -> (tab: TabModel, focused: TerminalHandle?, hostName: String) {
        let handle = TerminalHandle(id: id, destination: destination)
        handle.title = title
        handle.info.program = program
        handle.info.directory = folder
        handle.hostHome = "/home/stan"
        let model = TabModel(tree: .leaf(.terminal(id)), focus: .terminal(id))
        model.name = named
        return (model, handle, destination == nil ? "" : "GPU Box")
    }

    @Test func aPaneOnAHostIsNamedAfterTheHostAndALocalOneAfterItsProgram() {
        let titles = TabModel.titles([tab(1), tab(2, on: nil, title: "vim notes.md")])
        #expect(titles == ["GPU Box", "vim notes.md"])
    }

    @Test func tabsOnOneHostSayWhatRunsInThem() {
        let titles = TabModel.titles([tab(1, program: "claude"), tab(2, program: "bash"), tab(3, program: "top")])
        #expect(titles == ["GPU Box · claude", "GPU Box · bash", "GPU Box · top"])
    }

    /// A desk is named "host · folder" (2026-10-29): desks on one host in other folders need nothing more.
    @Test func desksOnAHostAreNamedByTheirFolder() {
        let titles = TabModel.titles([tab(1, folder: "/home/stan/app"), tab(2, folder: "/home/stan/web"),
                                      tab(3, program: "claude")])
        #expect(titles == ["GPU Box · app", "GPU Box · web", "GPU Box"])
    }

    /// Two shells of this device in one folder were both named after it (a review of 2026-10-27): they are told apart
    /// as a host's are, without saying the folder twice.
    @Test func localTabsAlikeAreToldApartWithoutSayingAWordTwice() {
        func local(_ id: UInt64) -> (tab: TabModel, focused: TerminalHandle?, hostName: String) {
            let handle = TerminalHandle(id: id)
            handle.directory = "/tmp/work"
            handle.info.program = "zsh"
            handle.info.directory = "/tmp/work"
            return (TabModel(tree: .leaf(.terminal(id)), focus: .terminal(id)), handle, "")
        }
        #expect(TabModel.titles([local(1), local(2)]) == ["work · zsh", "work · zsh 2"])
    }

    @Test func aNameTheUserGaveStaysAsGiven() {
        let titles = TabModel.titles([tab(1, named: "logs"), tab(2), tab(3)])
        #expect(titles == ["logs", "GPU Box · bash", "GPU Box · bash 2"])
    }

    @Test func tabsAlikeInEverythingAreNumberedFromTheSecond() {
        let shells = (1...3).map { tab(UInt64($0), program: "zsh", folder: "/home/stan") }
        let titles = TabModel.titles(shells)
        #expect(titles == ["GPU Box · zsh · ~", "GPU Box · zsh · ~ 2", "GPU Box · zsh · ~ 3"])
    }

    @Test func theHeaderSaysWhatTheNameDoesNot() {
        let shell = tab(1, folder: "/home/stan", title: "stan@gpu: ~")
        #expect(shell.tab.detail(focused: shell.focused, hostName: "GPU Box", folder: "~") == "stan@gpu: ~")
        let claude = tab(2, program: "claude", title: "Claude Code")
        #expect(claude.tab.detail(focused: claude.focused, hostName: "GPU Box", folder: "~/app") == "Claude Code · ~/app")
        let named = tab(3, title: "Claude Code", named: "agent")
        #expect(named.tab.detail(focused: named.focused, hostName: "GPU Box", folder: "~") == "GPU Box · Claude Code · ~")
    }
}
