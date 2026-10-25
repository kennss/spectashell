//
//  @file        ConnectLog.swift
//  @description Connecting to a host, as the pane shows it (Docs/DESIGN.md §5.2): while a shell on a host connects, its
//               host's tile, name and address over a track of the connection's stages — reaching the host, its key,
//               the login, the shell — filling as the core tells how far it has come (ConnectProgress), with the
//               last thing it did and Show Logs; and the log itself, every attempt's lines with how long each step
//               took, to read and copy when a connection is slow or fails.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//
//  Kennt, 2026-10-25: a short animation like Termius's while a server connects, and its logs. The view shows only once
//  connecting has taken longer than `ConnectingView.delay` — a shell back on a connection already open is there in a
//  few milliseconds, and a card flashing up and away for it would only flicker — and the terminal stays hidden behind it
//  until the shell's first frame. The log keeps the last attempts (`ConnectLine.kept` lines): a pane reconnecting by
//  itself for days tries every 30 seconds.
//

import SDCoreBridge
import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A line of a connection's log.
struct ConnectLine: Identifiable, Equatable {
    /// How many lines a pane keeps: the attempts before go, oldest first, the one in progress never.
    static let kept = 400

    let id: Int
    /// Which attempt it belongs to, counted from 1.
    let attempt: Int
    /// When its attempt began.
    let began: Date
    /// Milliseconds since its attempt began.
    let elapsedMS: UInt32
    let stage: SCConnectProgress.Stage
    let text: String
}

/// The stages a connection goes through, in order, as the track draws them.
enum ConnectStep: Int, CaseIterable {
    case reaching, hostKey, login, shell

    init(_ stage: SCConnectProgress.Stage) {
        switch stage {
        case .hostKey: self = .hostKey
        case .login: self = .login
        case .shell: self = .shell
        default: self = .reaching
        }
    }

    var symbol: String {
        switch self {
        case .reaching: "network"
        case .hostKey: "checkmark.shield"
        case .login: "key"
        case .shell: "terminal"
        }
    }

    var title: String {
        switch self {
        case .reaching: "Reaching the host"
        case .hostKey: "Checking its key"
        case .login: "Logging in"
        case .shell: "Starting the shell"
        }
    }
}

/// A shell on a host connecting: the host, the track of its stages, the last line, and Show Logs.
struct ConnectingView: View {
    /// How long connecting goes before the view shows.
    static let delay: Duration = .milliseconds(400)

    let handle: TerminalHandle
    let hostName: String
    let look: TileLook
    /// How long before it shows (`Self.delay`); zero: at once (the screens' pictures).
    var delay: Duration = Self.delay
    let showLog: () -> Void
    @State private var shown = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(spacing: 14) {
                HostTile(look: look, size: 44, radius: 12)
                VStack(alignment: .leading, spacing: 3) {
                    Text(hostName).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    Text(address).font(.system(size: 12, design: .monospaced)).foregroundStyle(SD.sub).lineLimit(1)
                }
                Spacer(minLength: 24)
                Button("Show Logs", action: showLog)
                    .buttonStyle(SDButtonStyle(kind: .secondary, height: 30))
                    .accessibilityIdentifier("pane.connect.logs")
            }
            ConnectTrack(step: ConnectStep(handle.connectStage))
            Text(handle.connectLog.last?.text ?? ConnectStep.reaching.title + "…")
                .font(.system(size: 12)).foregroundStyle(SD.sub).lineLimit(1).truncationMode(.middle)
                .contentTransition(.opacity)
                .animation(.easeOut(duration: 0.2), value: handle.connectLog.last?.id)
        }
        .frame(maxWidth: 460)
        .padding(28)
        .opacity(shown || delay == .zero ? 1 : 0)
        .animation(.easeOut(duration: 0.25), value: shown)
        .task {
            guard delay > .zero else { return }
            try? await Task.sleep(for: delay)
            shown = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pane.connecting")
    }

    /// "SSH kennt@100.64.0.20:22 · via bastion".
    private var address: String {
        guard let destination = handle.destination else { return "" }
        let user = destination.user.isEmpty ? "" : destination.user + "@"
        let port = destination.port == 0 ? 22 : destination.port
        let via = destination.jump.isEmpty ? "" : " · via " + destination.jump
        return "SSH \(user)\(destination.host):\(port)\(via)"
    }
}

/// The stages as nodes on a line: those done and the one in progress in the tint, the bar after the one in progress
/// filling while it lasts.
struct ConnectTrack: View {
    let step: ConnectStep

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ConnectStep.allCases, id: \.self) { node in
                Circle()
                    .fill(node.rawValue <= step.rawValue ? SD.tint : SD.field)
                    .frame(width: 30, height: 30)
                    .overlay {
                        Image(systemName: node.symbol).font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(node.rawValue <= step.rawValue ? SD.onTint : SD.faint)
                    }
                    .overlay {
                        if node == step { Pulse() }
                    }
                    .accessibilityLabel(node.title)
                    .accessibilityValue(node.rawValue < step.rawValue ? "done"
                        : node == step ? "in progress" : "to come")
                if node != ConnectStep.allCases.last {
                    TrackBar(state: node.rawValue < step.rawValue ? .done : node == step ? .active : .pending)
                }
            }
        }
        .animation(.easeOut(duration: 0.3), value: step)
    }
}

/// A ring growing out of the node in progress, again and again.
private struct Pulse: View {
    var body: some View {
        Circle().stroke(SD.tint, lineWidth: 2)
            .phaseAnimator([false, true]) { ring, out in
                ring.scaleEffect(out ? 1.6 : 1).opacity(out ? 0 : 0.7)
            } animation: { out in
                out ? .easeOut(duration: 1.1) : .linear(duration: 0)
            }
            .allowsHitTesting(false)
    }
}

/// The bar between two nodes: empty, full, or filling while its stage lasts — most of the way, slowing, until the
/// next stage fills it.
private struct TrackBar: View {
    enum State { case pending, active, done }
    let state: State
    @SwiftUI.State private var fill: CGFloat = 0

    var body: some View {
        Capsule().fill(SD.field)
            .frame(height: 4)
            .overlay(alignment: .leading) {
                Capsule().fill(SD.tint).scaleEffect(x: fill, anchor: .leading)
            }
            .padding(.horizontal, 6)
            .onAppear { follow(state) }
            .onChange(of: state) { _, new in follow(new) }
    }

    private func follow(_ state: State) {
        switch state {
        case .pending: fill = 0
        case .active: withAnimation(.easeOut(duration: 4)) { fill = 0.85 }
        case .done: withAnimation(.easeOut(duration: 0.25)) { fill = 1 }
        }
    }
}

/// A pane's connection log: each attempt under the time it began, its lines with the milliseconds since; Copy takes it
/// all as text.
struct ConnectLogView: View {
    let handle: TerminalHandle
    let hostName: String
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Connection Log").font(.system(size: 15, weight: .semibold))
                    Text(hostName).font(.system(size: 12)).foregroundStyle(SD.sub)
                }
                Spacer()
                Button("Copy", systemImage: "doc.on.doc") { copy() }
                    .buttonStyle(SDButtonStyle(kind: .secondary, height: 30))
                    .disabled(handle.connectLog.isEmpty)
                Button("Done", action: done)
                    .buttonStyle(SDButtonStyle(kind: .primary, height: 30))
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
            Rectangle().fill(SD.sep).frame(height: 1)
            if handle.connectLog.isEmpty {
                Text("Nothing was logged: this shell did not connect to a host.")
                    .font(.system(size: 12.5)).foregroundStyle(SD.sub)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { scroller in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 3) {
                            ForEach(handle.connectLog) { line in
                                if line.id == firstID(of: line.attempt) {
                                    Text("Connecting at " + line.began.formatted(date: .abbreviated, time: .standard))
                                        .font(.system(size: 11.5, weight: .semibold)).foregroundStyle(SD.sub)
                                        .padding(.top, line.attempt == handle.connectLog.first?.attempt ? 0 : 12)
                                        .padding(.bottom, 2)
                                }
                                HStack(alignment: .firstTextBaseline, spacing: 12) {
                                    Text(verbatim: "+\(line.elapsedMS) ms").foregroundStyle(SD.faint)
                                        .frame(width: 76, alignment: .trailing)
                                    Text(verbatim: line.text).foregroundStyle(line.text.hasPrefix("Could not") ? SD.red : SD.text)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                .font(.system(size: 12, design: .monospaced))
                                .id(line.id)
                            }
                        }
                        .textSelection(.enabled)
                        .padding(16)
                    }
                    .onAppear { scroller.scrollTo(handle.connectLog.last?.id, anchor: .bottom) }
                }
            }
        }
        .frame(minWidth: 560, idealWidth: 680, minHeight: 360, idealHeight: 460)
        .background(SD.win)
        .accessibilityIdentifier("pane.connect.log")
    }

    private func firstID(of attempt: Int) -> Int? {
        handle.connectLog.first { $0.attempt == attempt }?.id
    }

    /// The log as text, an attempt under each time it began.
    static func text(of lines: [ConnectLine]) -> String {
        var out: [String] = []
        var attempt = 0
        for line in lines {
            if line.attempt != attempt {
                if attempt != 0 { out.append("") }
                attempt = line.attempt
                out.append("Connecting at " + line.began.formatted(date: .abbreviated, time: .standard))
            }
            out.append("+\(line.elapsedMS) ms  \(line.text)")
        }
        return out.joined(separator: "\n")
    }

    private func copy() {
        let text = Self.text(of: handle.connectLog)
        #if os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
