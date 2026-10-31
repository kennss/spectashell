//
//  @file        DeviceRemovalViews.swift
//  @description Keys' part for the user's devices (Docs/design/06-SYNC.md §1): each other device with its login key and
//               listing key and where it stands — approved, waiting, taken off — with Approve… for one waiting and
//               Remove from Every Host… for one lost or sold, each asked first and then checked with Face ID; each
//               host's outcome as a device is taken off, with Try Again for those it could not be done on; and this
//               device's own standing when it is not approved: waiting, with Start Over… for a user with no approved
//               device at hand, or taken off, with Make New Keys….
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-11-01
//
//  The review of 2026-10-27 asked for it as the answer to a lost device: until then no device could tell which line on a
//  host was another's, and the Keys page showed this device alone. A second review that day had a device taken off give
//  itself back no more: it makes new keys, and another device approves them. The rules are ConnectModel's and the
//  book's (Devices.swift); the run is DeviceRemoval's; this file only shows them.
//

import Hosts
import SDCoreBridge
import SwiftUI

/// What Keys says of the user's devices and asks before anything is done with them.
enum DeviceRemovalText {
    static let heading = "Your Other Devices"
    static let note = "Each of your devices logs in with its own key. A new one waits until one of yours approves it; "
        + "then the others put its listing key on your hosts. One that is lost or sold is taken off your hosts here."

    /// "Login key ECDSA P-256 · SHA256:…", or what a device from before published.
    static func loginKey(_ device: UserDevice) -> String {
        device.loginKey.isEmpty ? "Login key not published: the device has not run this version yet"
            : "Login key \(KeyText.algorithm(device.loginKey)) · \(KeyText.fingerprint(device.loginKey))"
    }

    static func listingKey(_ device: UserDevice) -> String {
        device.listingKey.isEmpty ? "" : "Listing key \(KeyText.fingerprint(device.listingKey))"
    }

    private static func date(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    /// "Approved from MacBook Pro on 27 Oct", "Waiting for your approval", "Taken off your hosts on 27 Oct from …".
    static func standing(_ standing: DeviceStanding) -> String {
        switch standing {
        case .approved(let approval):
            approval.approvedBy.isEmpty ? "Approved on \(date(approval.approved))"
                : "Approved from \(approval.approvedBy) on \(date(approval.approved))"
        case .waiting: "Waiting for your approval"
        case .revoked(let key): taken(key)
        }
    }

    /// "Taken off your hosts on 27 Oct from MacBook Pro."
    static func taken(_ key: RevokedKey) -> String {
        "Taken off your hosts on \(date(key.revoked))\(key.revokedBy.isEmpty ? "" : " from \(key.revokedBy)")."
    }

    /// Asked before a device is taken off the hosts.
    static func askToRemove(_ device: UserDevice, hosts: Int, run: @escaping () -> Void) -> DialogContent {
        DialogContent(
            icon: .glyph("!", .error),
            title: "Remove \(device.deviceName) from every host?",
            paragraphs: [
                "Its keys come out of the authorized_keys of each host in your book, \(hosts == 1 ? "1 host" : "\(hosts) hosts"), "
                    + "one after another, and your other devices take them off any host they log in to. Each host may ask "
                    + "for \(DeviceOwner.checkName) or its password. The keys never go on a host again: to use the device "
                    + "again, it makes new keys and you approve it.",
                "Erase the device in Find My and remove it from your Apple Account: whoever holds it may be signed in to "
                    + "your iCloud. A host not in your book is not changed.",
            ],
            actions: [.init(title: "Cancel") { _ in },
                      .init(title: "Remove from Every Host", kind: .destructiveFill) { _ in run() }])
    }

    /// Asked before a waiting device is approved.
    static func askToApprove(_ device: UserDevice, run: @escaping () -> Void) -> DialogContent {
        DialogContent(
            icon: .glyph("?", .tint),
            title: "Approve \(device.deviceName)?",
            paragraphs: [
                "Your devices will put its listing key on your hosts, so it lists the shells running there with their "
                    + "names and last lines. \(DeviceRemovalText.loginKey(device)).",
                "Approve it only if it is in your hands: a device of someone signed in to your Apple Account would wait "
                    + "here too.",
            ],
            actions: [.init(title: "Cancel") { _ in },
                      .init(title: "Approve", kind: .primary) { _ in run() }])
    }

    /// Asked before this device starts over.
    static func askToStartOver(run: @escaping () -> Void) -> DialogContent {
        DialogContent(
            icon: .glyph("!", .error),
            title: "Start over from this device?",
            paragraphs: [
                "Only when none of your approved devices is at hand: the one that could approve this device was lost.",
                "Every other device's keys are taken off your hosts, at the next login to each, and this device is "
                    + "approved. Each of them then makes new keys, and you approve it from here.",
            ],
            actions: [.init(title: "Cancel") { _ in },
                      .init(title: "Start Over", kind: .destructiveFill) { _ in run() }])
    }

    /// Asked before this device, taken off the hosts, makes new keys.
    static func askForNewKeys(run: @escaping () -> Void) -> DialogContent {
        DialogContent(
            icon: .glyph("?", .tint),
            title: "Make new keys for this device?",
            paragraphs: [
                "Its old keys are deleted from this device for good. Then approve it from another of your devices, and "
                    + "log in to each host once with its password, which adds the new key there.",
            ],
            actions: [.init(title: "Cancel") { _ in },
                      .init(title: "Make New Keys", kind: .primary) { _ in run() }])
    }
}

/// A device of the user's, another than this one, with what this device may do with it.
struct OtherDeviceRow: View {
    let device: UserDevice
    let standing: DeviceStanding
    /// This device is approved, and may approve and remove others.
    let mayApprove: Bool
    let approve: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(SD.field).frame(width: 40, height: 40)
                .overlay(Image(systemName: "laptopcomputer.and.iphone").font(.system(size: 15)).foregroundStyle(SD.sub))
            VStack(alignment: .leading, spacing: 3) {
                Text(device.deviceName.isEmpty ? "A device" : device.deviceName).font(.system(size: 14, weight: .semibold))
                Text(DeviceRemovalText.loginKey(device)).font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(SD.sub).textSelection(.enabled)
                let listing = DeviceRemovalText.listingKey(device)
                if !listing.isEmpty {
                    Text(listing).font(.system(size: 11.5, design: .monospaced)).foregroundStyle(SD.faint)
                        .textSelection(.enabled)
                }
                Text(DeviceRemovalText.standing(standing)).font(.system(size: 12)).foregroundStyle(tone)
            }
            Spacer(minLength: 8)
            if mayApprove {
                VStack(alignment: .trailing, spacing: 8) {
                    if standing == .waiting {
                        Button("Approve…", action: approve).buttonStyle(.sdPrimary)
                            .accessibilityIdentifier("keys.device.approve.\(device.deviceName)")
                    }
                    Button(isRevoked ? "Remove Again…" : "Remove from Every Host…", role: .destructive, action: remove)
                        .buttonStyle(.sdSecondary)
                        .accessibilityIdentifier("keys.device.remove.\(device.deviceName)")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var isRevoked: Bool {
        if case .revoked = standing { true } else { false }
    }

    private var tone: Color {
        switch standing {
        case .approved: SD.sub
        case .waiting: SD.tint
        case .revoked: SD.amber
        }
    }
}

/// This device when it is not approved: waiting, with Start Over…, or taken off the hosts, with Make New Keys….
struct ThisDeviceStandingCard: View {
    let standing: DeviceStanding
    let startOver: () -> Void
    let makeNewKeys: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            switch standing {
            case .approved:
                EmptyView()
            case .waiting:
                Label("This device waits for your approval", systemImage: "hourglass")
                    .font(.system(size: 14.5, weight: .semibold)).foregroundStyle(SD.tint)
                Text("Open Keys on another of your devices and approve \(TerminalSession.deviceName). Until then your other "
                     + "devices do not put this device's listing key on your hosts; it logs in to them as before.")
                    .font(.system(size: 12.5)).foregroundStyle(SD.sub).fixedSize(horizontal: false, vertical: true)
                Button("Start Over…", action: startOver).buttonStyle(.sdSecondary)
                    .accessibilityIdentifier("keys.thisDevice.startOver")
                Text("Only if none of your approved devices is at hand.").font(.system(size: 11.5)).foregroundStyle(SD.faint)
            case .revoked(let key):
                Label("This device was taken off your hosts", systemImage: "exclamationmark.shield")
                    .font(.system(size: 14.5, weight: .semibold)).foregroundStyle(SD.amber)
                Text(DeviceRemovalText.taken(key) + " Its keys came out of your hosts' authorized_keys and go on none "
                     + "again. If that was not you, change your Apple Account's password: someone else is signed in to it.")
                    .font(.system(size: 12.5)).foregroundStyle(SD.sub).fixedSize(horizontal: false, vertical: true)
                Button("Make New Keys…", action: makeNewKeys).buttonStyle(.sdSecondary)
                    .accessibilityIdentifier("keys.thisDevice.newKeys")
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .sdCard(radius: 14)
    }
}

/// A device being taken off the hosts: each host's outcome as it comes, then Try Again and Done.
struct DeviceRemovalSheet: View {
    let removal: DeviceRemoval
    let done: () -> Void

    var body: some View {
        SDSheet(title: "Removing \(removal.device.deviceName)", confirm: "Done", canConfirm: !removal.running,
                onConfirm: done, onCancel: done) {
            FormSection(title: "Hosts", footer: footer) {
                ForEach(removal.hosts) { host in
                    HStack(spacing: 10) {
                        symbol(host.outcome).frame(width: 18)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(host.name).font(.system(size: 13.5))
                            Text(text(host.outcome)).font(.system(size: 11.5))
                                .foregroundStyle(isFailed(host.outcome) ? SD.red : SD.sub)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 6)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("removal.host.\(host.name)")
                }
            }
            if removal.failed > 0 && !removal.running {
                Button("Try Again on \(removal.failed == 1 ? "1 Host" : "\(removal.failed) Hosts")") {
                    Task { await removal.run() }
                }
                .buttonStyle(.sdSecondary)
                .accessibilityIdentifier("removal.retry")
            }
        }
    }

    private var footer: String {
        if removal.running { return "Taking its keys off, one host after another." }
        if removal.failed > 0 {
            return "Its keys may still be on the hosts marked so. Any of your devices takes them off at its next login "
                + "there; or try again once you can log in."
        }
        return "Its keys are on none of these hosts now."
    }

    private func isFailed(_ outcome: DeviceRemoval.Outcome) -> Bool {
        if case .failed = outcome { true } else { false }
    }

    private func text(_ outcome: DeviceRemoval.Outcome) -> String {
        switch outcome {
        case .waiting: "Waiting"
        case .working: "Logging in and taking its keys off…"
        case .removed(let n): n == 1 ? "Taken off: 1 line" : "Taken off: \(n) lines"
        case .notThere: "Its keys were not there"
        case .failed(let why): why
        }
    }

    @ViewBuilder private func symbol(_ outcome: DeviceRemoval.Outcome) -> some View {
        switch outcome {
        case .waiting: Image(systemName: "circle").foregroundStyle(SD.faint)
        case .working: ProgressView().controlSize(.small)
        case .removed: Image(systemName: "checkmark.circle.fill").foregroundStyle(SD.alive)
        case .notThere: Image(systemName: "minus.circle").foregroundStyle(SD.sub)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(SD.red)
        }
    }
}
