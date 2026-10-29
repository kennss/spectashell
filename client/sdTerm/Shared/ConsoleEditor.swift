//
//  @file        ConsoleEditor.swift
//  @description The host editor's fields for a console (Docs/design/02-CONNECTIONS.md §6): where it runs — this Mac's
//               keeper, the keeper of a host of the book, or, for telnet on an iPad or iPhone, the app itself — and a
//               serial port's device, speed, framing and flow control, with the Mac's own ports to choose from.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-29
//  @lastUpdated 2026-10-30
//
//  A serial port made on a Mac names that Mac by its machine digest (SavedHost.throughMachine, Ready.machine), so an
//  iPad opens it through the book's host that is that Mac; the picker says which host that is, or that there is none.
//  The hosts offered to run on are the book's SSH hosts: a console runs in a keeper, which only an SSH login puts
//  there.
//
//  The Mac lists its own ports from /dev (the callout devices, cu.*; the app is not sandboxed there). A host's are
//  listed by its keeper program (ListSerialPorts) when asked for with the field's button: it takes a login there, which
//  may ask for a password, so it is not made as the editor opens.
//

import Hosts
import SDCoreBridge
import SwiftUI

/// Where a console runs: here, or a host of the book.
struct ConsoleThroughPicker: View {
    let model: ConnectModel
    @Binding var host: SavedHost
    /// The name of "here" for this console on this device.
    let here: String

    var body: some View {
        EditorRow(icon: "point.3.connected.trianglepath.dotted", label: "Runs On") {
            Picker("", selection: Binding(get: { host.through }, set: { choose($0) })) {
                Text(hereName).tag(UUID?.none)
                ForEach(model.book.hosts.filter { $0.connection == .ssh && $0.id != host.id }) {
                    Text($0.title).tag(UUID?.some($0.id))
                }
            }
            .labelsHidden().fixedSize()
        }
        if host.through != nil {
            Text("Runs in the keeper of that host, which keeps it open with the app closed: a lab network only it "
                 + "reaches, or a cable plugged into it.")
                .font(.system(size: 12)).foregroundStyle(SD.faint)
        }
    }

    /// "Here", or, for a serial port made on another Mac, that Mac by the host the book has for it.
    private var hereName: String {
        guard host.connection == .serial, !host.throughMachine.isEmpty,
              host.throughMachine != model.thisMachine else { return here }
        if let mac = model.book.hosts.first(where: { $0.machine == host.throughMachine && $0.connection == .ssh }) {
            return "The Mac \(mac.title)"
        }
        return "The Mac it was made on (not in your hosts)"
    }

    private func choose(_ through: UUID?) {
        host.through = through
        #if os(macOS)
        // A serial port on this Mac names it, so the other devices find it through this Mac's host.
        if through == nil && host.connection == .serial { host.throughMachine = model.thisMachine }
        #endif
    }
}

/// A serial port's fields: where it is, its device, and its settings.
struct SerialPortFields: View {
    let model: ConnectModel
    @Binding var host: SavedHost
    /// The ports listed on the host it runs on, for that host; nil before they are asked for.
    @State private var listed: (through: UUID, ports: [SCSerialPort])?
    @State private var listing = false
    @State private var listError = ""

    var body: some View {
        EditorCard(title: "Serial Port") {
            ConsoleThroughPicker(model: model, host: $host, here: Self.here)
            HStack(spacing: 8) {
                EditorField(icon: "cable.connector", prompt: "/dev/cu.usbserial-…, /dev/ttyUSB0", text: device,
                            mono: true)
                #if os(macOS)
                if host.through == nil { localPorts }
                #endif
                if let through = host.through { hostPorts(through) }
            }
            if !listError.isEmpty {
                Text(listError).font(.system(size: 12)).foregroundStyle(SD.red)
            }
            EditorRow(icon: "speedometer", label: "Speed") {
                HStack(spacing: 6) {
                    Picker("", selection: settings.speed) {
                        ForEach(speeds, id: \.self) { Text(String($0)).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    Text("bit/s").font(.system(size: 12)).foregroundStyle(SD.faint)
                }
            }
            EditorRow(icon: "rectangle.split.3x1", label: "Data, Parity, Stop") {
                HStack(spacing: 4) {
                    Picker("", selection: settings.dataBits) { ForEach(5...8, id: \.self) { Text(String($0)).tag($0) } }
                        .labelsHidden().fixedSize()
                    Picker("", selection: settings.parity) {
                        Text("None").tag("none")
                        Text("Even").tag("even")
                        Text("Odd").tag("odd")
                    }
                    .labelsHidden().fixedSize()
                    Picker("", selection: settings.stopBits) { ForEach(1...2, id: \.self) { Text(String($0)).tag($0) } }
                        .labelsHidden().fixedSize()
                }
            }
            EditorRow(icon: "arrow.left.arrow.right", label: "Flow Control") {
                Picker("", selection: settings.flow) {
                    Text("None").tag("none")
                    Text("RTS/CTS").tag("rts/cts")
                    Text("XON/XOFF").tag("xon/xoff")
                }
                .labelsHidden().fixedSize()
            }
            Text("The machine's keeper holds the port, so it stays open with \(AppName.shown) closed, and your other "
                 + "devices open or watch it. Release Port lets a flashing tool have it. A Mac stays awake while it is "
                 + "open.")
                .font(.system(size: 12)).foregroundStyle(SD.faint)
        }
    }

    private static var here: String {
        #if os(macOS)
        "This Mac"
        #else
        "The Mac it was made on"
        #endif
    }

    /// The speeds offered: the usual ones, and the port's own when it is another.
    private var speeds: [Int] {
        let speed = host.serial?.speed ?? 115_200
        return SerialSettings.speeds.contains(speed) ? SerialSettings.speeds : (SerialSettings.speeds + [speed]).sorted()
    }

    private var settings: Binding<SerialSettings> {
        Binding(get: { host.serial ?? SerialSettings() }, set: { host.serial = $0 })
    }

    private var device: Binding<String> {
        Binding(get: { host.serial?.device ?? "" }, set: { settings.wrappedValue.device = $0 })
    }

    /// The ports of the host it runs on: asked for with the button (it takes a login there), then a menu of them.
    @ViewBuilder private func hostPorts(_ through: UUID) -> some View {
        if let listed, listed.through == through {
            Menu {
                if listed.ports.isEmpty { Text("No serial port is plugged in there") }
                ForEach(listed.ports, id: \.path) { port in
                    Button(port.name.isEmpty ? port.path : "\(port.path) — \(port.name)") { device.wrappedValue = port.path }
                }
            } label: {
                Image(systemName: "chevron.down.circle").font(.system(size: 15)).foregroundStyle(SD.tint)
            }
            .fixedSize()
            .accessibilityLabel("The Host's Serial Ports")
        } else if listing {
            ProgressView().controlSize(.small)
        } else {
            Button { list(through) } label: {
                Image(systemName: "magnifyingglass.circle").font(.system(size: 15)).foregroundStyle(SD.tint)
            }
            .buttonStyle(.plain)
            .help("List the host's serial ports")
            .accessibilityLabel("List the Host's Serial Ports")
        }
    }

    private func list(_ through: UUID) {
        guard let host = model.book.hosts.first(where: { $0.id == through }), let listSerialPorts = model.listSerialPorts
        else { return }
        listing = true
        listError = ""
        listSerialPorts(model.destination(host)) { answer in
            listing = false
            if answer.error.isEmpty {
                listed = (through, answer.ports)
            } else {
                listError = Sentence.of(answer.error)
            }
        }
    }

    #if os(macOS)
    /// This Mac's serial ports, to choose one.
    private var localPorts: some View {
        Menu {
            let ports = Self.macPorts()
            if ports.isEmpty { Text("No serial port is plugged in") }
            ForEach(ports, id: \.self) { path in
                Button(path) { device.wrappedValue = path }
            }
        } label: {
            Image(systemName: "chevron.down.circle").font(.system(size: 15)).foregroundStyle(SD.tint)
        }
        .menuStyle(.borderlessButton).fixedSize()
        .accessibilityLabel("This Mac's Serial Ports")
    }

    /// The callout devices of this Mac's serial ports, its Bluetooth and debug ports left out (as spectashell-keeper
    /// serial-ports lists them, engine/host/console).
    static func macPorts() -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: "/dev")) ?? []
        return names.filter { $0.hasPrefix("cu.") && !$0.contains("Bluetooth") && !$0.hasSuffix("debug-console") }
            .sorted().map { "/dev/" + $0 }
    }
    #endif
}
