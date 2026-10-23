//
//  @file        PortForwardingView.swift
//  @description Port Forwarding (design ROUND3.md §5): the ports of hosts open on this device now — each with its host
//               and port there, what listens there, the port here (and that the host's number was in use here), how
//               long it has run, Open in Browser and Stop — and the saved forwards, each started with its host's first
//               connection when switched on; New Forward; and on the iPad and iPhone the banner that says forwards run
//               only while the app is on screen.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  Running forwards are ForwardsModel's; saved ones are the host book's, synced with their hosts (DESIGN.md §5.7). A
//  forward is made from the Info panel's ports and the status line's too; New Forward here saves one for a host of the
//  book, and starts it.
//
//  Open in Browser opens Safari inside the app on the iPad and iPhone (InAppSafari): Safari itself would put the app in
//  the background, which stops the forward.
//

import Hosts
import SDCoreBridge
import SwiftUI

struct PortForwardingView: View {
    let forwards: ForwardsModel
    let connect: ConnectModel
    var showsHeaderButton = true
    /// Bumped by the Mac toolbar's "+".
    var newForwardRequest = 0
    @State private var editing: ForwardEditorItem?
    #if os(iOS)
    /// The forwarded page open in Safari inside the app (InAppSafari).
    @State private var browsing: BrowsedPage?
    #else
    @Environment(\.openURL) private var openURL
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                #if os(iOS)
                banner
                #endif
                running
                saved
            }
            .padding(24)
            .frame(maxWidth: 900, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(SD.bg)
        .onChange(of: newForwardRequest) { newForward() }
        .sheet(item: $editing) { item in
            ForwardEditorSheet(connect: connect, forwards: forwards, forward: item.forward, isNew: item.isNew) {
                editing = nil
            }
        }
        #if os(iOS)
        .fullScreenCover(item: $browsing) { page in
            InAppSafari(url: page.url) { browsing = nil }.ignoresSafeArea()
        }
        #endif
    }

    /// Opens a forwarded port's page: in Safari inside the app on the iPad and iPhone, where leaving for Safari would
    /// stop the forward (InAppSafari); in the browser on the Mac.
    private func openInBrowser(_ forward: RunningForward) {
        guard let url = URL(string: "http://localhost:\(forward.localPort)") else { return }
        #if os(iOS)
        browsing = BrowsedPage(url: url)
        #else
        openURL(url)
        #endif
    }

    private func newForward() {
        guard let host = connect.book.hosts.first else { return }
        editing = ForwardEditorItem(forward: SavedForward(hostID: host.id, remotePort: 0), isNew: true)
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Port Forwarding").font(.system(size: 22, weight: .bold))
                Text("Ports on your hosts, opened on this device").font(.system(size: 12.5)).foregroundStyle(SD.sub)
            }
            Spacer(minLength: 12)
            if showsHeaderButton {
                Button(action: newForward) { Label("New Forward", systemImage: "plus") }
                    .buttonStyle(.sdPrimary)
                    .disabled(connect.book.hosts.isEmpty)
            }
        }
    }

    private var banner: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.circle").foregroundStyle(SD.amber)
            Text("Forwards run only while \(AppName.shown) is on screen. They stop when you switch away, and start again "
                 + "when you come back.")
                .font(.system(size: 12.5)).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SD.amberSoft))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(SD.amberBd, lineWidth: 1))
    }

    // MARK: Running

    private var running: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Running now", note: "from the Info panel or the status line")
            if forwards.forwards.isEmpty {
                Text("No port is open here. Forward one from a pane's Info panel, its status line, or New Forward.")
                    .font(.system(size: 12.5)).foregroundStyle(SD.faint).padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .sdCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(forwards.forwards.enumerated()), id: \.element.id) { index, forward in
                        if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5).padding(.leading, 56) }
                        runningRow(forward)
                    }
                }
                .sdCard()
            }
        }
    }

    private func runningRow(_ forward: RunningForward) -> some View {
        HStack(spacing: 12) {
            RoundedRectangle(cornerRadius: 8, style: .continuous).fill(forward.state == .failed ? SD.redSoft : SD.tintSoft)
                .frame(width: 30, height: 30)
                .overlay(Text(":").font(.system(size: 15, weight: .bold, design: .monospaced))
                    .foregroundStyle(forward.state == .failed ? SD.red : SD.tint))
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(forward.host) :\(forward.remotePort)").font(.system(size: 13, weight: .medium, design: .monospaced))
                    .lineLimit(1)
                if !forward.process.isEmpty {
                    Text(forward.process).font(.system(size: 11.5)).foregroundStyle(SD.sub).lineLimit(1)
                }
            }
            .frame(minWidth: 140, alignment: .leading)
            VStack(alignment: .leading, spacing: 2) {
                switch forward.state {
                case .starting:
                    Text("connecting…").font(.system(size: 12.5)).foregroundStyle(SD.sub)
                case .running:
                    Text("→ localhost:\(String(forward.localPort))").font(.system(size: 12.5, design: .monospaced))
                        .foregroundStyle(SD.tint)
                    if forward.movedHere {
                        Text("\(String(forward.remotePort)) was in use here").font(.system(size: 11.5)).foregroundStyle(SD.sub)
                    }
                    if !forward.error.isEmpty {
                        Text(sentence(forward.error)).font(.system(size: 11.5)).foregroundStyle(SD.amber).lineLimit(2)
                    }
                case .failed:
                    Text(sentence(forward.error)).font(.system(size: 12)).foregroundStyle(SD.red).lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if forward.state == .running {
                // Ticks by itself: nothing else redraws the row while the forward runs.
                TimelineView(.periodic(from: forward.started, by: 1)) { context in
                    Text(durationText(since: forward.started, now: context.date)).font(.system(size: 12))
                        .foregroundStyle(SD.faint).monospacedDigit()
                }
                Button("Open in Browser") { openInBrowser(forward) }
                .buttonStyle(.plain)
                .font(.system(size: 12.5, weight: .medium)).foregroundStyle(SD.tint)
                .padding(.horizontal, 10).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(SD.tintSoft))
            }
            Button(forward.state == .failed ? "Dismiss" : "Stop") { forwards.stop(forward.id) }
                .buttonStyle(SDButtonStyle(kind: .secondary, height: 28))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func sentence(_ text: String) -> String {
        guard let first = text.first else { return "" }
        return first.uppercased() + text.dropFirst() + (text.hasSuffix(".") ? "" : ".")
    }

    // MARK: Saved

    private var saved: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionHeading(title: "Saved", note: "start with each host's first connection")
            if connect.book.forwards.isEmpty {
                Text("Save a forward to open it whenever you connect to its host, on each of your devices.")
                    .font(.system(size: 12.5)).foregroundStyle(SD.faint).padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .sdCard()
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(connect.book.forwards.enumerated()), id: \.element.id) { index, forward in
                        if index > 0 { Rectangle().fill(SD.sep).frame(height: 0.5).padding(.leading, 14) }
                        savedRow(forward)
                    }
                }
                .sdCard()
            }
        }
    }

    private func savedRow(_ saved: SavedForward) -> some View {
        let host = connect.book[saved.hostID]?.title ?? "a removed host"
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "\(host) :\(saved.remotePort) → localhost:\(saved.wantedHere)")
                    .font(.system(size: 13, design: .monospaced)).lineLimit(1)
                Text(savedDetail(saved)).font(.system(size: 11.5)).foregroundStyle(SD.sub).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if forwards.running(saved) == nil {
                Button("Start") { forwards.start(saved) }.buttonStyle(SDButtonStyle(kind: .secondary, height: 28))
            }
            Button("Edit") { editing = ForwardEditorItem(forward: saved, isNew: false) }
                .buttonStyle(SDButtonStyle(kind: .secondary, height: 28))
            Toggle("", isOn: Binding(get: { saved.startsWithConnection }, set: { on in
                var changed = saved
                changed.startsWithConnection = on
                connect.save(changed)
            }))
            .labelsHidden().toggleStyle(.switch)
            .help("Start it with the host's first connection")
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func savedDetail(_ saved: SavedForward) -> String {
        var parts: [String] = []
        if !saved.label.isEmpty { parts.append(saved.label) }
        parts.append("opens at localhost:\(saved.wantedHere)")
        parts.append(saved.startsWithConnection ? "starts with the first connection" : "started by hand")
        return parts.joined(separator: " · ")
    }
}

struct ForwardEditorItem: Identifiable {
    let forward: SavedForward
    let isNew: Bool
    var id: UUID { forward.id }
}

/// New Forward and Edit Forward: the host, its port, the port here, what listens there, and whether it starts with the
/// host's first connection; Delete for a saved one. Saving a new one starts it.
struct ForwardEditorSheet: View {
    let connect: ConnectModel
    let forwards: ForwardsModel
    let isNew: Bool
    let done: () -> Void
    @State private var forward: SavedForward
    @State private var deleting = false

    init(connect: ConnectModel, forwards: ForwardsModel, forward: SavedForward, isNew: Bool, done: @escaping () -> Void) {
        self.connect = connect
        self.forwards = forwards
        self.isNew = isNew
        self.done = done
        _forward = State(initialValue: forward)
    }

    var body: some View {
        SDSheet(title: isNew ? "New Forward" : "Edit Forward", confirm: isNew ? "Save and Start" : "Save",
                canConfirm: forward.isComplete, onConfirm: save, onCancel: done) {
            FormSection(footer: "Connections to the port here go to the port on the host, over its SSH connection. "
                        + "Empty Here: the host's number, or the next free one.") {
                FormRow(label: "Host") {
                    Picker("", selection: $forward.hostID) {
                        ForEach(connect.book.hosts) { Text($0.title).tag($0.id) }
                    }
                    .labelsHidden().fixedSize()
                }
                FormRow(label: "Port there") { FormField(prompt: "8188", text: port(\.remotePort), mono: true) }
                FormRow(label: "Here") { FormField(prompt: "The same", text: port(\.localPort), mono: true) }
                FormRow(label: "What it is") { FormField(prompt: "Optional: ComfyUI", text: $forward.label) }
            }
            FormSection(footer: "On each of your devices, when it first connects to the host.") {
                HStack {
                    Text("Start with the host's first connection").font(.system(size: FormRow<EmptyView>.textSize))
                    Spacer(minLength: 10)
                    Toggle("", isOn: $forward.startsWithConnection).labelsHidden().toggleStyle(.switch)
                }
                .padding(.horizontal, 14).frame(minHeight: FormRow<EmptyView>.rowHeight)
            }
            if !isNew {
                FormSection { FormDestructiveRow(title: "Delete Forward") { deleting = true } }
            }
        }
        .confirmationDialog("Delete this forward?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Delete Forward", role: .destructive) {
                connect.removeForward(forward.id)
                done()
            }
        } message: {
            Text("It is deleted on all your devices. A port open now stays open until you stop it.")
        }
    }

    private func port(_ key: WritableKeyPath<SavedForward, Int>) -> Binding<String> {
        Binding(get: { forward[keyPath: key] == 0 ? "" : String(forward[keyPath: key]) },
                set: { forward[keyPath: key] = Int(String($0.filter(\.isNumber).prefix(5))) ?? 0 })
    }

    private func save() {
        forward.label = forward.label.trimmingCharacters(in: .whitespaces)
        connect.save(forward)
        if isNew { forwards.start(forward) }
        done()
    }
}
