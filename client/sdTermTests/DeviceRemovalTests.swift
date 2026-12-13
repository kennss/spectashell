//
//  @file        DeviceRemovalTests.swift
//  @description A lost device taken off the user's hosts (Docs/design/06-SYNC.md §1, a review of 2026-10-27): every
//               host is tried one after another with the device's two keys, each host's outcome is kept, and Try Again
//               goes only to the hosts it could not be done on; the first device approves itself and those before it,
//               and a device taken off has its keys revoked, so its listing key goes on no host; a device waiting for
//               approval may neither approve nor remove, but may start over; and this device, taken off from another,
//               cannot give itself back.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-12-13
//

import Foundation
import Hosts
import SDCoreBridge
import Testing
@testable import sdTerm

@MainActor
struct DeviceRemovalTests {
    private let lost = UserDevice(deviceID: "ipad", deviceName: "Robin's iPad",
                                  listingKey: "ssh-ed25519 LISTING sdTerm listing on Robin's iPad",
                                  loginKey: "ecdsa-sha2-nistp256 LOGIN SpectaShell on Robin's iPad")

    private func host(_ name: String) -> DeviceRemoval.Host {
        DeviceRemoval.Host(id: UUID(), name: name, destination: SCDestination.with { $0.host = name })
    }

    @Test func aDevicesKeysAreItsLoginKeysAndListingKeysBlobs() {
        #expect(lost.blobs == ["LOGIN", "LISTING"])
        let old = UserDevice(deviceID: "old", deviceName: "Old", listingKey: "ssh-ed25519 OLD sdTerm listing")
        #expect(old.blobs == ["OLD"], "a device from before published its listing key alone")
    }

    /// Each host gets the device's keys in turn and keeps its outcome; Try Again asks only the host that failed.
    @Test func everyHostIsTriedAndTryAgainGoesToThoseThatFailed() async {
        var asked: [String] = []
        var down = true
        let removal = DeviceRemoval(device: lost, hosts: [host("gpu"), host("nas"), host("vps")]) { blobs, destination in
            #expect(blobs == ["LOGIN", "LISTING"])
            asked.append(destination.host)
            switch destination.host {
            case "gpu": return SCKeysRemoved.with { $0.removed = 2 }
            case "nas" where down: return SCKeysRemoved.with { $0.error = "no route to host" }
            case "nas": return SCKeysRemoved.with { $0.removed = 1 }
            default: return SCKeysRemoved()
            }
        }
        await removal.run()
        #expect(asked == ["gpu", "nas", "vps"])
        #expect(removal.hosts.map(\.outcome) == [.removed(2), .failed("No route to host."), .notThere])
        #expect(removal.failed == 1 && removal.finished)

        down = false
        await removal.run()
        #expect(asked == ["gpu", "nas", "vps", "nas"], "only the host that failed is tried again")
        #expect(removal.hosts.map(\.outcome) == [.removed(2), .removed(1), .notThere])
        #expect(removal.failed == 0)
    }

    @Test func aDeviceWithNoKnownKeyChangesNoHost() async {
        var asked = 0
        let unknown = UserDevice(deviceID: "x", deviceName: "X", listingKey: "")
        let removal = DeviceRemoval(device: unknown, hosts: [host("gpu")]) { _, _ in
            asked += 1
            return SCKeysRemoved()
        }
        await removal.run()
        #expect(asked == 0)
        #expect(removal.failed == 1)
    }

    private func model() -> ConnectModel {
        ConnectModel(store: HostBookStore(url: FileManager.default.temporaryDirectory
            .appendingPathComponent("hosts-\(UUID().uuidString).json")))
    }

    private let me = UserDevice(deviceID: TerminalSession.deviceID, deviceName: "This Mac",
                                listingKey: "ssh-ed25519 MELISTING sdTerm listing on This Mac",
                                loginKey: "ecdsa-sha2-nistp256 MELOGIN SpectaShell on This Mac")

    /// The first device to read iCloud whole approves itself and the devices before it; a device it takes off the hosts
    /// has its keys revoked at once — its listing key leaves what every host gets, and the core is told the keys.
    @Test func theFirstDeviceApprovesAndADeviceTakenOffIsRevoked() {
        let connect = model()
        var listing: [[String]] = [], revoked: [[String]] = []
        connect.onListingKeys = { listing.append($0) }
        connect.onRevokedKeys = { revoked.append($0) }
        connect.receive(devices: [me, lost], removing: [])
        #expect(connect.thisStanding == nil && !connect.mayApprove, "no device was approved yet")
        connect.devicesRead()
        #expect(connect.mayApprove)
        #expect(Set(connect.listingKeyLines) == [me.listingKey, lost.listingKey])

        #expect(connect.revoke(lost))
        #expect(connect.listingKeyLines == [me.listingKey])
        #expect(listing.last == [me.listingKey])
        #expect(revoked.last.map(Set.init) == ["LOGIN", "LISTING"])
        if case .revoked(let key) = connect.standing(of: lost) {
            #expect(key.revokedBy == TerminalSession.deviceName)
        } else {
            Issue.record("not taken off")
        }
    }

    /// A device waiting for approval may neither approve nor take off another — someone signed in to the user's iCloud
    /// on a device of theirs gets nothing by itself — but may start over when no approved device is at hand.
    @Test func aWaitingDeviceMayNotApproveOrRemoveButMayStartOver() {
        let connect = model()
        connect.receive(devices: [lost], removing: [])
        connect.receive(devices: [], removing: [], approvals: [DeviceApproval(deviceID: "ipad", listingKey: "LISTING",
                                                                              approvedBy: "Robin's iPad", approverID: "ipad")])
        connect.receive(devices: [me], removing: [])
        #expect(connect.thisStanding == .waiting && !connect.mayApprove)
        #expect(!connect.approve(lost) && !connect.revoke(lost))
        #expect(connect.listingKeyLines == [lost.listingKey])

        #expect(connect.startOver())
        #expect(connect.mayApprove)
        #expect(connect.listingKeyLines == [me.listingKey])
        if case .revoked = connect.standing(of: lost) {} else { Issue.record("the other device stays") }
    }

    /// This device, taken off the hosts from another, cannot give itself back: it neither starts over nor is approved
    /// until it makes new keys, which wait for an approved device.
    @Test func thisDeviceTakenOffElsewhereCannotGiveItselfBack() {
        let connect = model()
        connect.receive(devices: [me], removing: [])
        connect.devicesRead()
        connect.receive(devices: [], removing: [], revoked: [
            RevokedKey(key: "MELISTING", deviceID: me.deviceID, deviceName: "This Mac", revokedBy: "iPhone", revokerID: "iphone")])
        guard case .revoked(let key) = connect.thisStanding else {
            Issue.record("not taken off")
            return
        }
        #expect(key.revokedBy == "iPhone")
        #expect(!connect.mayApprove && !connect.startOver())
        #expect(connect.listingKeyLines.isEmpty)
    }
}
