//
//  @file        ConsoleRouteTests.swift
//  @description Where a console runs (Docs/design/02-CONNECTIONS.md §6, ConnectModel.consoleRoute): a serial port made
//               on this Mac in its own keeper; on another device through the book's host seen to be that Mac, or said
//               to need one; through a host of the book when one is named, or said gone when it was removed; telnet in
//               this Mac's keeper, or connected by the app on an iPad or iPhone. And the program a keeper runs for
//               each, and what a console's card and its ended pane say.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-29
//  @lastUpdated 2026-10-30
//

import Foundation
import Hosts
import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct ConsoleRouteTests {
    private func model(_ hosts: [SavedHost]) -> ConnectModel {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        let model = ConnectModel(store: HostBookStore(url: url))
        for host in hosts { model.save(host) }
        return model
    }

    private let mac = SavedHost(label: "Studio", address: "100.64.0.30", user: "kennt", machine: "mac-digest")
    private let pi = SavedHost(label: "Pi", address: "10.0.0.9", user: "pi", machine: "pi-digest")

    @Test func aSerialPortOfThisMacRunsHereAndElsewhereThroughThatMac() {
        let port = SavedHost(label: "ESP32", connection: .serial, serial: SerialSettings(device: "/dev/cu.usbserial-110"),
                             throughMachine: "mac-digest")
        let book = model([mac, pi, port])
        #expect(book.consoleRoute(port, thisMachine: "mac-digest", isMac: true) == .success(.thisMac))
        guard case .success(.host(let destination)) = book.consoleRoute(port, thisMachine: "", isMac: false) else {
            Issue.record("not through the Mac's host")
            return
        }
        #expect(destination.host == "100.64.0.30" && destination.user == "kennt" && destination.keeper)
        // Another Mac than the one it was made on goes through that Mac too.
        if case .success(.host(let other)) = book.consoleRoute(port, thisMachine: "other-mac", isMac: true) {
            #expect(other.host == "100.64.0.30")
        } else {
            Issue.record("another Mac did not go through the port's Mac")
        }
        // An iPad whose book has no host for that Mac is told what to do.
        #expect(model([port]).consoleRoute(port, thisMachine: "", isMac: false) == .failure(.macNotInBook))
    }

    @Test func aConsoleThroughAHostRunsInItsKeeperUntilTheHostIsGone() {
        let console = SavedHost(label: "Board on the Pi", connection: .serial, serial: SerialSettings(device: "/dev/serial0"),
                                through: pi.id)
        if case .success(.host(let destination)) = model([pi, console]).consoleRoute(console, thisMachine: "m", isMac: true) {
            #expect(destination.host == "10.0.0.9" && destination.keeper)
        } else {
            Issue.record("not through the Pi")
        }
        #expect(model([console]).consoleRoute(console, thisMachine: "m", isMac: true) == .failure(.throughGone))
    }

    @Test func telnetRunsInTheMacsKeeperOrIsConnectedByTheApp() {
        let telnet = SavedHost(label: "Switch", address: "10.0.0.5", connection: .telnet)
        let book = model([telnet])
        #expect(book.consoleRoute(telnet, thisMachine: "m", isMac: true) == .success(.thisMac))
        #expect(book.consoleRoute(telnet, thisMachine: "", isMac: false)
                == .success(.direct(TelnetTarget(host: "10.0.0.5", port: 23))))
        #expect(book.consoleRoute(mac, thisMachine: "", isMac: false) == .failure(.notAConsole))
    }

    @Test func aKeeperRunsTheConsolesProgramByTheKeepersName() {
        let port = SavedHost(connection: .serial, serial: SerialSettings(device: "/dev/ttyUSB0", speed: 9600, parity: "even"))
        #expect(ConnectModel.console(port)?.argv == ["spectashell-keeper", "serial", "--speed", "9600", "--data", "8",
                                                     "--parity", "even", "--stop", "1", "--flow", "none", "/dev/ttyUSB0"])
        var telnet = SavedHost(address: " 10.0.0.5 ", connection: .telnet)
        telnet.port = 2003
        #expect(ConnectModel.console(telnet) == Console(kind: .telnet, argv: ["spectashell-keeper", "telnet", "10.0.0.5", "2003"]))
        #expect(ConnectModel.console(mac) == nil)
    }

    @Test func aConsolesCardSaysWhatItIs() {
        let telnet = SavedHost(label: "Switch", address: "10.0.0.5", connection: .telnet, through: pi.id)
        let port = SavedHost(label: "ESP32", connection: .serial,
                             serial: SerialSettings(device: "/dev/cu.usbserial-110", speed: 921_600))
        let book = model([pi, telnet, port])
        #expect(book.consoleSubtitle(telnet) == "telnet, not encrypted · on Pi")
        #expect(book.consoleSubtitle(port) == "serial 921600 8N1 · /dev/cu.usbserial-110")
        #expect(book.consoleSubtitle(mac) == nil)
    }

    /// A console that ended offers Reconnect, which runs it again; a local shell that ended does not.
    @Test func anEndedConsoleOffersReconnect() {
        let console = TerminalHandle(id: 1)
        console.console = Console(kind: .serial, argv: ["spectashell-keeper", "serial", "/dev/cu.x"])
        console.state = .exited(code: 1, signal: "")
        #expect(PaneState.of(console, hostName: "this Mac")?.actions.contains(.reconnect) == true)
        let shell = TerminalHandle(id: 2)
        shell.state = .exited(code: 0, signal: "")
        #expect(PaneState.of(shell, hostName: "this Mac")?.actions.contains(.reconnect) == false)
    }

    /// Running names a console by the title it set, not by its program, the keeper program itself.
    @Test func runningNamesAConsoleByItsTitle() {
        #expect(RunningShells.shown(program: "spectashell-keeper", title: "cu.usbserial-110") == "cu.usbserial-110")
        #expect(RunningShells.shown(program: "zsh", title: "kennt@mac: ~") == "zsh")
        #expect(RunningShells.shown(program: "", title: "vim") == "vim")
    }
}
