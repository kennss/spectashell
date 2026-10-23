//
//  @file        KeptShellsView.swift
//  @description The shells kept running on a host (Docs/DESIGN.md §5.3): each keeper there with what runs in it and
//               its folder, to open in a new tab — taking it over from the device or pane that holds it, as moving a
//               shell from the Mac to the iPad does.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The list is read with the keepers' descriptions, so listing takes nothing over; opening one does, and the pane that
//  held it says another device took it (with Take Back).
//

import SDCoreBridge
import SwiftUI
import TerminalKit

struct KeptShellsView: View {
    let destination: SCDestination
    let session: TerminalSession
    /// Opens a kept shell: the keeper's id and the host's boot.
    let open: (SCDestination, TKKeptTerminal, String) -> Void
    let done: () -> Void
    @State private var answer: SCKeptOnHost?

    var body: some View {
        Group {
            if let answer {
                if !answer.error.isEmpty {
                    ContentUnavailableView("Could Not List the Shells", systemImage: "exclamationmark.triangle",
                                           description: Text(answer.error))
                } else if answer.kept.isEmpty {
                    ContentUnavailableView("No Shells Running", systemImage: "terminal",
                                           description: Text("No shell is kept running on \(ConnectModel.key(destination))."))
                } else {
                    List(answer.kept, id: \.keeperID) { kept in
                        Button {
                            var destination = destination
                            destination.keeper = true
                            open(destination, kept, answer.hostBoot)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(name(kept))
                                    .lineLimit(1)
                                Text(kept.exited ? "Ended — \(kept.workingDirectory)" : kept.workingDirectory)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
            } else {
                ProgressView("Listing the shells on \(ConnectModel.key(destination))…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(minWidth: 380, minHeight: 280)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Done", action: done) }
        }
        .task {
            session.listKept(destination) { answer = $0 }
        }
    }

    /// What a shell is called in the list: the program running in it now ("btop"), which tells apart two shells in one
    /// folder that share a title (2026-10-23); else its title; else its folder's name.
    private func name(_ kept: TKKeptTerminal) -> String {
        if !kept.program.isEmpty { return kept.program }
        return kept.title.isEmpty ? (kept.workingDirectory as NSString).lastPathComponent : kept.title
    }
}
