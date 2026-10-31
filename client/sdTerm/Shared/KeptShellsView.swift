//
//  @file        KeptShellsView.swift
//  @description Running Shells… for one host (Docs/design/02-CONNECTIONS.md §3; design ROUND3.md §2.7): the shells kept
//               there, oldest first, each with what runs in it, its folder, how long it has run and who holds it, to
//               open here — taking it from the device or pane that holds it, as moving a shell from the Mac to the iPad
//               does.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-01
//
//  The list is read with the keepers' descriptions, so listing takes nothing over; opening one does, and the pane that
//  held it says another device took it (with Take Back). Listing may log in (it is asked for), unlike the Hosts view's
//  quiet listing.
//

import Hosts
import SDCoreBridge
import SwiftUI
import TerminalKit

struct KeptShellsView: View {
    let destination: SCDestination
    let session: TerminalSession
    /// The host's name, and its tile, whose colour its shells' tiles take.
    var hostName = ""
    var tile = TileLook.kind(.other, HostKind.other.colour)
    /// Opens a kept shell: the keeper's id and the host's boot.
    let open: (SCDestination, TKKeptTerminal, String) -> Void
    let done: () -> Void
    @State private var answer: SCKeptOnHost?

    private var name: String { hostName.isEmpty ? destination.host : hostName }

    var body: some View {
        SDSheet(title: "Shells on \(name)", confirm: "Done", canConfirm: true, onConfirm: done, onCancel: done) {
            FormSection(footer: answer?.error.isEmpty == false ? ""
                        : "Oldest first. Choosing one opens it here and takes it from the device that holds it.") {
                if let answer {
                    if !answer.error.isEmpty {
                        VStack(spacing: 10) {
                            Text("Could not connect to \(name): \(answer.error)")
                                .font(.system(size: 13)).foregroundStyle(SD.red)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Button("Try Again") { list() }.buttonStyle(.sdSecondary)
                        }
                        .padding(14)
                        .background(SD.redSoft)
                    } else if answer.kept.isEmpty {
                        Text("No shell is kept running on \(name).").font(.system(size: 13.5)).foregroundStyle(SD.sub)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                    } else {
                        ForEach(answer.kept, id: \.keeperID) { kept in row(kept, answer: answer) }
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView().controlSize(.small)
                        Text("Asking \(name) for its shells…").font(.system(size: 13.5)).foregroundStyle(SD.sub)
                        Spacer()
                    }
                    .padding(14)
                }
            }
        }
        .task { list() }
    }

    private func list() {
        answer = nil
        session.listKept(destination) { answer = $0 }
    }

    private func row(_ kept: TKKeptTerminal, answer: SCKeptOnHost) -> some View {
        Button {
            var destination = destination
            destination.keeper = true
            open(destination, kept, answer.hostBoot)
        } label: {
            HStack(spacing: 11) {
                if kept.exited {
                    HostTile(glyph: "■", colour: .gray, size: 30, radius: 8)
                } else {
                    HostTile(glyph: "$", colour: tile.colour, size: 30, radius: 8)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(program(kept)).font(.system(size: FormRow<EmptyView>.textSize)).lineLimit(1)
                    Text(detail(kept, home: answer.hostHome)).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Text(state(kept)).font(.system(size: 12)).foregroundStyle(isHere(kept) ? SD.alive : SD.faint)
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(SD.faint)
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// What runs in it now, else its title, else its folder's name.
    private func program(_ kept: TKKeptTerminal) -> String {
        if !kept.program.isEmpty { return kept.program }
        return kept.title.isEmpty ? (kept.workingDirectory as NSString).lastPathComponent : kept.title
    }

    private func detail(_ kept: TKKeptTerminal, home: String) -> String {
        var parts = [TerminalHandle.tilde(kept.workingDirectory, home: home)].filter { !$0.isEmpty }
        if kept.started > 0 { parts.append(durationText(since: Date(timeIntervalSince1970: TimeInterval(kept.started)))) }
        return parts.joined(separator: " · ")
    }

    private func isHere(_ kept: TKKeptTerminal) -> Bool {
        TerminalSession.holdsHere(kept)
    }

    private func state(_ kept: TKKeptTerminal) -> String {
        if kept.exited { return kept.exitSignal.isEmpty ? "exit \(kept.exitCode)" : kept.exitSignal }
        if isHere(kept) { return "open here" }
        if kept.attached && !kept.heldBy.isEmpty { return "on \(TerminalSession.holder(of: kept))" }
        return ["bash", "zsh", "fish", "sh", "-bash", "-zsh"].contains(kept.program) ? "at prompt" : ""
    }
}
