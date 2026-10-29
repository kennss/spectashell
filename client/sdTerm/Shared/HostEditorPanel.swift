//
//  @file        HostEditorPanel.swift
//  @description New Host and Edit Host as a panel beside the hosts (the Mac, and the iPad at a regular width), as
//               Termius edits a host (Kennt, 2026-10-25: the sheet in front of everything was the weaker way): the
//               address first beside the host's tile, which follows what is typed, then General, SSH, Shells and
//               Appearance in cards of fields with their icons, and Connect at the bottom, which saves and opens the
//               host. The fields are HostEditorFields, which the iPhone's sheet (HostEditorSheet) shows too.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  No password field: a password is never kept (02-CONNECTIONS.md §2) — it is asked when connecting, or this device's
//  key logs in. The hosts beside the panel stay in view, a new host's card among them as it is typed (`onDraft`).
//

import Hosts
import SDCoreBridge
import SwiftUI

/// The host editor's fields, in cards: how it is reached (SSH, telnet, a serial port; 02-CONNECTIONS.md §6) and that
/// connection's own — for SSH the address with the host's tile, SSH and Shells — then General, Appearance, and for a
/// host already kept its trusted key and Remove Host.
struct HostEditorFields: View {
    let model: ConnectModel
    @Binding var host: SavedHost
    @Binding var keep: HostEditorSheet.KeepSetting
    let original: SavedHost
    let isNew: Bool
    @Binding var removing: Bool
    @FocusState private var addressFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // How it is reached (02-CONNECTIONS.md §6): SSH, telnet, or a serial port held by a machine's keeper.
            Picker("", selection: $host.connection) {
                Text("SSH").tag(HostConnection.ssh)
                Text("Telnet").tag(HostConnection.telnet)
                Text("Serial Port").tag(HostConnection.serial)
            }
            .pickerStyle(.segmented).labelsHidden()
            .accessibilityIdentifier("hostEditor.connection")
            .onChange(of: host.connection) { _, connection in
                if connection == .serial && host.serial == nil { host.serial = SerialSettings() }
                #if os(macOS)
                // A serial port made here is this Mac's, until another host is chosen to run it.
                if connection == .serial && host.through == nil && host.throughMachine.isEmpty {
                    host.throughMachine = model.thisMachine
                }
                #endif
            }
            switch host.connection {
            case .ssh: sshFields
            case .telnet: telnetFields
            case .serial: SerialPortFields(model: model, host: $host)
            }
            EditorCard(title: "General") {
                EditorField(icon: "tag", prompt: "Label (the address names it when empty)", text: $host.label)
                EditorRow(icon: "square.grid.2x2", label: "Group") {
                    Picker("", selection: $host.groupID) {
                        Text("None").tag(UUID?.none)
                        // A team's group shared to view only takes no host (07-TEAMS.md §1).
                        ForEach(model.book.groups.filter { model.book.canEdit(group: $0.id) || $0.id == host.groupID }) {
                            Text($0.name).tag(UUID?.some($0.id))
                        }
                    }
                    .labelsHidden().fixedSize()
                }
            }
            EditorCard(title: "Appearance") {
                EditorRow(icon: "square.on.square", label: "Kind") {
                    Picker("", selection: $host.kind) {
                        Text(host.system.isEmpty ? "Automatic"
                             : "Automatic (\(HostKind(system: host.system, platform: host.platform)?.name ?? "Other"))")
                            .tag(HostKind?.none)
                        ForEach(HostKind.allCases, id: \.self) { Text($0.name).tag(HostKind?.some($0)) }
                    }
                    .labelsHidden().fixedSize()
                }
                ColourSwatches(colour: Binding(get: { host.shownColour }, set: { host.colour = $0 }))
                Text("Automatic is what the host is seen to be when it is connected to; its system's logo is its tile.")
                    .font(.system(size: 12)).foregroundStyle(SD.faint)
            }
            if !isNew {
                let keys = model.trustedKeys(of: original)
                if !keys.isEmpty {
                    EditorCard(title: "Trusted Host Key") {
                        ForEach(keys, id: \.self) { key in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(KeyText.algorithm(key.key)).font(.system(size: EditorField.textSize))
                                Text(KeyText.fingerprint(key.key)).font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(SD.sub).textSelection(.enabled)
                            }
                        }
                    }
                }
                Button { removing = true } label: {
                    Text("Remove Host").font(.system(size: EditorField.textSize, weight: .medium)).foregroundStyle(SD.red)
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.card))
                }
                .buttonStyle(.plain)
            }
        }
        .onAppear { if isNew { addressFocused = true } }
    }

    /// A host reached over SSH: its address, its login, and whether its shells are kept.
    @ViewBuilder private var sshFields: some View {
        EditorCard(title: "Address") {
            HStack(spacing: 12) {
                HostTile(look: .of(host), size: 40, radius: 11)
                EditorField(prompt: ConnectModel.needsUser ? "IP or host name" : "IP, host name or ~/.ssh/config name",
                            text: $host.address)
                    .focused($addressFocused)
            }
            if let origin = host.cloud, let cloud = model.book.cloud(origin.inventory) {
                // A cloud's machine (06-SYNC.md §2): the listing keeps its address current.
                Text("A \(String(cloud.provider.machines.dropLast())) of \(cloud.name): its address follows "
                     + "\(cloud.provider.name) at each listing.")
                    .font(.system(size: 12)).foregroundStyle(SD.faint)
            }
        }
        EditorCard(title: "SSH") {
            HStack(spacing: 8) {
                Text("SSH on").font(.system(size: EditorField.textSize, weight: .medium))
                EditorField(prompt: "22", text: portText).frame(width: 84)
                Text("port").font(.system(size: EditorField.textSize, weight: .medium))
                Spacer(minLength: 0)
            }
            EditorField(icon: "person", prompt: ConnectModel.needsUser ? "Username" : "Username (optional)",
                        text: $host.user)
            EditorField(icon: "point.3.connected.trianglepath.dotted", prompt: "Through: user@host:port, …",
                        text: $host.jump, mono: true)
            EditorRow(icon: "key.horizontal", label: "Agent Forwarding") {
                Toggle("", isOn: $host.forwardAgent).labelsHidden().toggleStyle(.switch)
            }
            if host.forwardAgent {
                // What root on the host can do with it, and what it cannot: this device's key signs only once its
                // owner says so, each time (02-CONNECTIONS.md §2).
                Text(Self.forwardingWarning).font(.system(size: 12)).foregroundStyle(SD.amber)
                Text("A shell the host keeps running gets the agent of the device that has it open, once it is "
                     + "started with this on.")
                    .font(.system(size: 12)).foregroundStyle(SD.faint)
            }
            Text("Passwords are never kept: one is asked when you connect, or this device's key logs in.")
                .font(.system(size: 12)).foregroundStyle(SD.faint)
        }
        EditorCard(title: "Shells") {
            Picker("", selection: $keep) {
                ForEach(HostEditorSheet.KeepSetting.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden()
            Text(keepFooter).font(.system(size: 12)).foregroundStyle(SD.faint)
        }
    }

    /// A telnet host (02-CONNECTIONS.md §6): its address and port, where it runs, and that it is cleartext.
    @ViewBuilder private var telnetFields: some View {
        EditorCard(title: "Address") {
            HStack(spacing: 12) {
                HostTile(look: .of(host), size: 40, radius: 11)
                EditorField(prompt: "IP or host name", text: $host.address)
                    .focused($addressFocused)
            }
        }
        EditorCard(title: "Telnet") {
            HStack(spacing: 8) {
                Text("Telnet on").font(.system(size: EditorField.textSize, weight: .medium))
                EditorField(prompt: "23", text: portText).frame(width: 84)
                Text("port").font(.system(size: EditorField.textSize, weight: .medium))
                Spacer(minLength: 0)
            }
            ConsoleThroughPicker(model: model, host: $host, here: Self.telnetHere)
            Text("Telnet is not encrypted: what you type, passwords included, crosses the network as it is. "
                 + "\(AppName.shown) never types a saved password into it.")
                .font(.system(size: 12)).foregroundStyle(SD.amber)
        }
    }

    /// What a forwarded agent lets root on the host do: on a Mac, use the SSH agent's keys as OpenSSH lets it; this
    /// device's key, forwarded from every device, only with its owner's answer each time.
    static var forwardingWarning: String {
        #if os(macOS)
        "Anyone with root on this host can use your SSH agent's keys while you are connected. This device's key is "
            + "forwarded too, and asks for \(DeviceOwner.checkName) each time the host wants it."
        #else
        "Anyone with root on this host can ask to use this device's key while you are connected. Each time, "
            + "\(DeviceOwner.checkName) is asked first, saying which host asks and what for."
        #endif
    }

    /// Where telnet runs with no host to go through.
    private static var telnetHere: String {
        #if os(macOS)
        "This Mac, kept running"
        #else
        "This device"
        #endif
    }

    private var keepFooter: String {
        switch keep {
        case .ask: "Asked the first time you connect."
        case .keep: "spectashell-keeper on the host keeps shells running when the connection drops or \(AppName.shown) leaves the screen."
        case .plain: "A shell ends with its connection."
        }
    }

    private var portText: Binding<String> {
        Binding(get: { host.port == 0 ? "" : String(host.port) },
                set: { host.port = Int(String($0.filter(\.isNumber).prefix(5))) ?? 0 })
    }
}

/// A card of the editor: its title, then its fields.
struct EditorCard<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 13, weight: .semibold))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(SD.card))
    }
}

/// A field of the editor: a rounded box with its icon and its prompt.
struct EditorField: View {
    var icon: String?
    let prompt: String
    @Binding var text: String
    var mono = false

    #if os(macOS)
    static let textSize: CGFloat = 13
    static let height: CGFloat = 34
    #else
    static let textSize: CGFloat = 15
    static let height: CGFloat = 42
    #endif

    var body: some View {
        HStack(spacing: 9) {
            if let icon {
                Image(systemName: icon).font(.system(size: Self.textSize - 1)).foregroundStyle(SD.faint).frame(width: 18)
            }
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(mono ? .system(size: Self.textSize - 1, design: .monospaced) : .system(size: Self.textSize))
                .plainEntry()
        }
        .padding(.horizontal, 11)
        .frame(height: Self.height)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(SD.field))
    }
}

/// A row of the editor in a field's box: its icon and label, then its control at the right.
struct EditorRow<Control: View>: View {
    let icon: String
    let label: String
    @ViewBuilder var control: () -> Control

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: icon).font(.system(size: EditorField.textSize - 1)).foregroundStyle(SD.faint).frame(width: 18)
            Text(label).font(.system(size: EditorField.textSize))
            Spacer(minLength: 8)
            control()
        }
        .padding(.horizontal, 11)
        .frame(height: EditorField.height)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(SD.field))
    }
}

/// The host editor beside the hosts: its fields, then Save and Connect.
struct HostEditorPanel: View {
    let model: ConnectModel
    let original: SavedHost
    let isNew: Bool
    /// Each change to the host, for its card among the hosts while it is new.
    var onDraft: (SavedHost) -> Void = { _ in }
    /// Opens the host saved (Connect): its shells, or the console it is.
    let connect: (SavedHost, SCDestination) -> Void
    let done: () -> Void
    @State private var host: SavedHost
    @State private var keep: HostEditorSheet.KeepSetting
    @State private var removing = false

    static let width: CGFloat = 380

    init(model: ConnectModel, host: SavedHost, isNew: Bool, onDraft: @escaping (SavedHost) -> Void = { _ in },
         connect: @escaping (SavedHost, SCDestination) -> Void, done: @escaping () -> Void) {
        self.model = model
        self.original = host
        self.isNew = isNew
        self.onDraft = onDraft
        self.connect = connect
        self.done = done
        _host = State(initialValue: host)
        _keep = State(initialValue: HostEditorSheet.keepSetting(model, host))
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(isNew ? "New Host" : "Edit Host").font(.system(size: 15, weight: .bold))
                Spacer()
                Button(action: done) {
                    Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(SD.sub)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 16).frame(height: 52)
            ScrollView {
                HostEditorFields(model: model, host: $host, keep: $keep, original: original, isNew: isNew,
                                 removing: $removing)
                    .padding(.horizontal, 14).padding(.bottom, 14)
            }
            HStack(spacing: 10) {
                Button("Save") { _ = store(); done() }
                    .buttonStyle(.sdSecondary).disabled(!HostEditorSheet.canSave(host))
                Button {
                    let destination = store()
                    done()
                    connect(host, destination)
                } label: {
                    Text("Connect").frame(maxWidth: .infinity)
                }
                .buttonStyle(.sdPrimary).disabled(!HostEditorSheet.canSave(host))
                .keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: Self.width)
        .background(SD.side)
        .overlay(alignment: .leading) { Rectangle().fill(SD.sep).frame(width: 1) }
        .onChange(of: host) { onDraft(host) }
        .confirmationDialog("Remove \(original.title)?", isPresented: $removing, titleVisibility: .visible) {
            Button("Remove Host", role: .destructive) {
                model.removeHost(original)
                done()
            }
        } message: {
            Text(model.removalNote(original))
        }
    }

    private func store() -> SCDestination {
        HostEditorSheet.store(host, original: original, isNew: isNew, keep: keep, model: model)
    }
}
