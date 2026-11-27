//
//  @file        OwnDevicesSheet.swift
//  @description Who may log in to a host of no team's with their own key: the user's other devices (Docs/design/06-SYNC.md
//               §1), each on or off the host's authorized_keys as the host says now, switched by the user, host by host,
//               from a device that logs in there. Saving puts on and takes off what changed, each listed first with its
//               key's fingerprint, over this device's own login there.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-11-27
//  @lastUpdated 2026-11-27
//
//  Why: a device learns a host's login only by one password login from itself and Add Key, and a cloud server's password
//  login is usually off. The host book syncs, so the iPhone listed CalidaLab's droplet, and Running its shells by their
//  listing keys, while every login from it was refused (2026-11-27). Keys never go on by themselves, as listing keys do:
//  a login key may do anything the host's account may, so the user decides, host by host (Kennt, 2026-11-27).
//
//  Offered: the user's other devices approved for the keys they publish now (Keys, Your Other Devices), each by its login
//  key. A device waiting for approval is shown, not offered; a device taken off the hosts is not shown, and the core
//  refuses its key anyway. This device is not listed: it logs in there already, and the core never takes its keys off.
//  Where a device stands is read from the host by its key, whatever the line's comment: Add Key from the device itself,
//  a line put on by hand and one put on from here are the same key.
//

import Hosts
import SDCoreBridge
import SwiftUI

struct OwnDevicesSheet: View {
    let host: SavedHost
    let connect: ConnectModel
    let session: TerminalSession
    let done: () -> Void
    /// The offered devices' login keys on the host, by blob; nil while the host is asked.
    @State private var present: Set<String>?
    /// The devices to let in, by id.
    @State private var wanted: Set<String> = []
    @State private var failure: String?
    @State private var saving = false

    /// The user's other devices approved for their keys now, with a login key.
    private var offered: [UserDevice] {
        connect.otherDevices.filter { device in
            guard device.loginBlob != nil, case .approved = connect.standing(of: device) else { return false }
            return true
        }
    }

    /// The user's other devices whose keys wait for approval.
    private var waiting: [UserDevice] {
        connect.otherDevices.filter { $0.loginBlob != nil && connect.standing(of: $0) == .waiting }
    }

    var body: some View {
        let account = ConnectModel.key(connect.destination(host))
        SDSheet(title: "Who May Log In", confirm: saving ? "Saving…" : "Save",
                canConfirm: present != nil && !saving && !changes.isEmpty, onConfirm: save, onCancel: done) {
            Text("A device let in may do anything \(account) may there, each time after its own Face ID, Touch ID or "
                 + "password.")
                .font(.system(size: 13)).foregroundStyle(SD.amber).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("owndevices.trust")
            FormSection(title: host.title,
                        footer: "Your devices each log in with their own key. Saving changes \(account)'s "
                            + "authorized_keys there.") {
                if present == nil && failure == nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Asking \(host.title) which keys it holds…").font(.system(size: 13)).foregroundStyle(SD.sub)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                } else if offered.isEmpty {
                    Text("None of your other devices is approved yet. Approve one in Keys, under Your Other Devices.")
                        .font(.system(size: 13)).foregroundStyle(SD.sub)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                }
                ForEach(offered) { device in
                    deviceRow(device)
                }
            }
            if !waiting.isEmpty {
                FormSection(title: "Not offered",
                            footer: "These devices wait for approval. Approve one in Keys, under Your Other Devices, "
                                + "and it is offered here.") {
                    ForEach(waiting) { device in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.deviceName.isEmpty ? "A device" : device.deviceName).font(.system(size: 13))
                            Text(keyFingerprint(device.loginBlob ?? "")).font(.system(size: 10.5, design: .monospaced))
                        }
                        .foregroundStyle(SD.faint)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 6)
                    }
                }
            }
            if present != nil && !changes.isEmpty {
                FormSection(title: "When you save",
                            footer: "Before you let a key in, compare its fingerprint with the one on that device, on "
                                + "its Keys page.") {
                    ForEach(changes, id: \.self) { change in
                        VStack(alignment: .leading, spacing: 1) {
                            Text((change.adds ? "Adds " : "Removes ") + change.name).font(.system(size: 13))
                            Text(change.fingerprint).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(SD.sub)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 5)
                    }
                }
            }
            if let failure {
                Text(failure).font(.system(size: 12.5)).foregroundStyle(SD.amber)
            }
        }
        .onAppear(perform: read)
    }

    /// A device: its switch, its name and its login key's fingerprint.
    private func deviceRow(_ device: UserDevice) -> some View {
        Toggle(isOn: Binding(get: { wanted.contains(device.deviceID) },
                             set: { on in if on { wanted.insert(device.deviceID) } else { wanted.remove(device.deviceID) } })) {
            VStack(alignment: .leading, spacing: 1) {
                Text(device.deviceName.isEmpty ? "A device" : device.deviceName).font(.system(size: 13.5))
                Text(keyFingerprint(device.loginBlob ?? "")).font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(SD.sub).textSelection(.enabled)
            }
        }
        .disabled(present == nil || saving)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 14).padding(.vertical, 6)
        .accessibilityIdentifier("owndevices.\(device.deviceName)")
    }

    /// What saving would do: the devices switched on whose key is not there, and those switched off whose key is.
    private var plan: (add: [UserDevice], remove: [UserDevice]) {
        guard let present else { return ([], []) }
        let held = { (device: UserDevice) in device.loginBlob.map(present.contains) ?? false }
        return (offered.filter { wanted.contains($0.deviceID) && !held($0) },
                offered.filter { !wanted.contains($0.deviceID) && held($0) })
    }

    /// Each key saving puts on or takes off, as the sheet lists it.
    private var changes: [GroupTeam.Change] {
        plan.add.map { GroupTeam.Change(adds: true, name: $0.deviceName, fingerprint: keyFingerprint($0.loginBlob ?? "")) }
            + plan.remove.map {
                GroupTeam.Change(adds: false, name: $0.deviceName, fingerprint: keyFingerprint($0.loginBlob ?? ""))
            }
    }

    /// The offered devices' login keys, by blob: which are on the host.
    private var blobs: [String] { offered.compactMap(\.loginBlob) }

    private func read() {
        session.ownDevicesOnHost(connect.destination(host), check: blobs) { answer in
            if !answer.error.isEmpty {
                failure = answer.error
                return
            }
            let there = Set(answer.present)
            present = there
            wanted = Set(offered.filter { $0.loginBlob.map(there.contains) ?? false }.map(\.deviceID))
        }
    }

    private func save() {
        guard present != nil else { return }
        let plan = plan
        saving = true
        failure = nil
        session.ownDevicesOnHost(connect.destination(host), add: plan.add.map(\.loginKey),
                                 remove: plan.remove.compactMap(\.loginBlob), check: blobs) { answer in
            saving = false
            if answer.error.isEmpty {
                done()
            } else {
                // Part may be done: the host holds what it says now, the switches as they were.
                failure = answer.error
                present = Set(answer.present)
            }
        }
    }
}
