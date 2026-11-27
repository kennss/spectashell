//
//  @file        Devices.swift
//  @description The user's devices in the host book (Docs/design/02-CONNECTIONS.md §3, 06-SYNC.md §1): each as its
//               public keys, published by the device itself; which of them are approved, so the others put their
//               listing keys on hosts; and the keys taken off the user's hosts for good, a lost device's — each a
//               record of its own, synced.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-27
//  @lastUpdated 2026-11-27
//
//  A device that receives notifications from hosts publishes its seal key in its record (`pushSealKey`, 08-PUSH.md
//  §3.1), so any other device can write a host's file for it.
//
//  Three kinds of record, each written by one side only, so no device's write undoes another's: a device writes its own
//  UserDevice (its name and keys); an approved device writes a DeviceApproval for another's keys, or a RevokedKey for
//  each key of a device it takes off the hosts. Approvals and revoked keys are never changed, only added: the later of
//  two writes to one record cannot lose either. (A device's record held "taken off" in its own fields at first, and a
//  device renamed while it was taken off wrote it back as not taken off: the later record won.)
//
//  A device's standing (`standing(of:)`): its keys revoked, else approved for the listing key it publishes now, else
//  waiting. Approval is of keys, not of a device: new keys wait for approval again, a revoked key is never put on a host
//  again, and an approved one stays approved, under whatever device id it comes back. A device id lived in the app's
//  defaults until 2026-11-27, and an app installed again kept its Keychain keys under a new id; it is in the Keychain now
//  (Identity's DeviceID), and a device drops its former selves' records (`dropFormerSelves`).
//
//  Who may approve and revoke is the app's to say (ConnectModel): only an approved device, but for the first device of
//  all and the escape of a user with no approved device at hand (`startOver`). The records can be trusted to hold only
//  what the app wrote: the container is in no other app's signature, and no web token is ever made for it.
//
//  A key here is its base64 blob, as the second field of its authorized_keys line (`blob(of:)`).
//

import Foundation

/// One of the user's devices, as its public keys: synced, so a device logging in to a host puts the approved devices'
/// listing keys on it — a shell started on the Mac is listed on the iPad (Kennt, 2026-10-25) — and a lost device's keys
/// can be taken off every host from another (2026-10-27). Public keys only: nothing secret leaves the device. Written
/// by the device itself alone. Was DeviceListingKey, with the listing key alone, until the lost device's login key was
/// needed: no other device could tell which line on a host was its.
public struct UserDevice: Codable, Hashable, Identifiable, Sendable {
    /// The device's own id (TerminalSession.deviceID).
    public let deviceID: String
    /// Its name, for the user reading authorized_keys or the book.
    public var deviceName: String
    /// Its listing key's authorized_keys line: "ecdsa-sha2-nistp256 AAAA… SpectaShell listing on iPad-Pro-11-inch-(M5)".
    public var listingKey: String
    /// Its login key's line ("ecdsa-sha2-nistp256 AAAA… SpectaShell on iPad"), and when it was made; empty and nil from a
    /// device before 2026-10-27.
    public var loginKey: String
    public var loginKeyMade: Date?
    /// Its seal key for notifications from hosts (Docs/design/08-PUSH.md §3.1), the X25519 public key, base64: the
    /// device receives them while it publishes one; empty when it does not.
    public var pushSealKey: String
    public var modified: Date

    public var id: String { deviceID }

    public init(deviceID: String, deviceName: String, listingKey: String, loginKey: String = "",
                loginKeyMade: Date? = nil, pushSealKey: String = "", modified: Date = .now) {
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.listingKey = listingKey
        self.loginKey = loginKey
        self.loginKeyMade = loginKeyMade
        self.pushSealKey = pushSealKey
        self.modified = modified
    }

    /// Whether it receives notifications from hosts.
    public var receivesPush: Bool { !pushSealKey.isEmpty }

    /// Its listing key's blob and its login key's, nil where it has none.
    public var listingBlob: String? { HostBook.blob(of: listingKey) }
    public var loginBlob: String? { HostBook.blob(of: loginKey) }
    /// Both, its login key's first.
    public var blobs: [String] { [loginBlob, listingBlob].compactMap { $0 } }

    private enum CodingKeys: String, CodingKey {
        case deviceID, deviceName, listingKey, loginKey, loginKeyMade, pushSealKey, modified
        /// DeviceListingKey's name for the listing key, in a book saved before 2026-10-27.
        case key
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        deviceID = try c.decode(String.self, forKey: .deviceID)
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? ""
        listingKey = try c.decodeIfPresent(String.self, forKey: .listingKey)
            ?? c.decodeIfPresent(String.self, forKey: .key) ?? ""
        loginKey = try c.decodeIfPresent(String.self, forKey: .loginKey) ?? ""
        loginKeyMade = try c.decodeIfPresent(Date.self, forKey: .loginKeyMade)
        pushSealKey = try c.decodeIfPresent(String.self, forKey: .pushSealKey) ?? ""
        modified = try c.decodeIfPresent(Date.self, forKey: .modified) ?? .distantPast
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(deviceID, forKey: .deviceID)
        try c.encode(deviceName, forKey: .deviceName)
        try c.encode(listingKey, forKey: .listingKey)
        if !loginKey.isEmpty { try c.encode(loginKey, forKey: .loginKey) }
        try c.encodeIfPresent(loginKeyMade, forKey: .loginKeyMade)
        if !pushSealKey.isEmpty { try c.encode(pushSealKey, forKey: .pushSealKey) }
        try c.encode(modified, forKey: .modified)
    }
}

/// A device's listing key approved by an approved device of the user's: the others put it on hosts from then on.
public struct DeviceApproval: Codable, Hashable, Sendable {
    /// The device approved, and the blob of the listing key it was approved with: keys made anew wait again.
    public let deviceID: String
    public let listingKey: String
    /// The device that approved it: its name, for the user, and its id.
    public let approvedBy: String
    public let approverID: String
    public let approved: Date

    public init(deviceID: String, listingKey: String, approvedBy: String, approverID: String, approved: Date = .now) {
        self.deviceID = deviceID
        self.listingKey = listingKey
        self.approvedBy = approvedBy
        self.approverID = approverID
        self.approved = approved
    }
}

/// A key of a device taken off the user's hosts: every login takes it off the host, and it goes on none again.
public struct RevokedKey: Codable, Hashable, Sendable {
    /// The key's blob.
    public let key: String
    /// The device it was of, as it was named then.
    public let deviceID: String
    public let deviceName: String
    /// The device that took it off: its name, for the user, and its id.
    public let revokedBy: String
    public let revokerID: String
    public let revoked: Date

    public init(key: String, deviceID: String, deviceName: String, revokedBy: String, revokerID: String,
                revoked: Date = .now) {
        self.key = key
        self.deviceID = deviceID
        self.deviceName = deviceName
        self.revokedBy = revokedBy
        self.revokerID = revokerID
        self.revoked = revoked
    }
}

/// Where a device stands with the user's hosts.
public enum DeviceStanding: Equatable, Sendable {
    /// Its listing key goes on the hosts, as an approved device approved it.
    case approved(DeviceApproval)
    /// Its keys wait for an approved device to approve them.
    case waiting
    /// Its keys were taken off the hosts.
    case revoked(RevokedKey)
}

extension HostBook {
    /// The blob of an authorized_keys line ("type blob comment"), nil for no key.
    public static func blob(of line: String) -> String? {
        let fields = line.split(separator: " ")
        return fields.count >= 2 ? String(fields[1]) : nil
    }

    /// Where `device` stands, by the keys it publishes now.
    public func standing(of device: UserDevice) -> DeviceStanding {
        if let revoked = revocation(of: device) { return .revoked(revoked) }
        // By the key alone: only the device holding it can publish it and sign with it, under whichever id.
        if let listing = device.listingBlob, let approval = approvals.first(where: { $0.listingKey == listing }) {
            return .approved(approval)
        }
        return .waiting
    }

    /// The revocation of one of `device`'s keys, nil when none is revoked.
    public func revocation(of device: UserDevice) -> RevokedKey? {
        revokedKeys.first { device.blobs.contains($0.key) }
    }

    /// Whether any device was ever approved: none was, and the first device to read iCloud whole approves itself
    /// (`approveAsFirst`).
    public var hasApprovals: Bool { !approvals.isEmpty }

    /// The listing keys hosts get, as authorized_keys lines: the approved devices'.
    public var listingKeyLines: [String] {
        devices.filter { if case .approved = standing(of: $0) { true } else { false } }.map(\.listingKey)
    }

    /// The revoked keys' blobs, for the core.
    public var revokedBlobs: [String] { revokedKeys.map(\.key) }

    /// This device's record, its keys and name as they are now, its seal key for notifications kept unless given
    /// (`pushSealKey`, "" for none); whether it changed.
    @discardableResult
    public mutating func setOwnDevice(deviceID: String, deviceName: String, listingKey: String, loginKey: String,
                                      loginKeyMade: Date?, pushSealKey: String? = nil) -> Bool {
        let kept = devices.first { $0.deviceID == deviceID }
        let seal = pushSealKey ?? kept?.pushSealKey ?? ""
        if let kept, kept.listingKey == listingKey, kept.loginKey == loginKey, kept.deviceName == deviceName,
           kept.loginKeyMade == loginKeyMade, kept.pushSealKey == seal {
            return dropFormerSelves(of: deviceID)
        }
        receive(UserDevice(deviceID: deviceID, deviceName: deviceName, listingKey: listingKey, loginKey: loginKey,
                           loginKeyMade: loginKeyMade, pushSealKey: seal))
        dropFormerSelves(of: deviceID)
        return true
    }

    /// Drops the records of device `deviceID`'s former selves: another id publishing one of the keys it publishes now —
    /// the same device, installed again by a build whose id lived in the app's defaults, which kept its Keychain keys
    /// under a new id (2026-11-27: the M5 iPad, approved under its old id and waiting under its new one). Only the device
    /// itself does this, for its own keys, as only it writes its record. Whether any went.
    @discardableResult
    public mutating func dropFormerSelves(of deviceID: String) -> Bool {
        guard let own = devices.first(where: { $0.deviceID == deviceID }) else { return false }
        let keys = Set(own.blobs)
        let before = devices.count
        devices.removeAll { $0.deviceID != deviceID && !keys.isDisjoint(with: $0.blobs) }
        return devices.count != before
    }

    /// The devices that receive notifications from hosts (08-PUSH.md §3.1).
    public var pushReceivers: [UserDevice] { devices.filter(\.receivesPush) }

    /// A device's record, as synced: the later of two wins.
    public mutating func receive(_ device: UserDevice) {
        if let kept = devices.first(where: { $0.deviceID == device.deviceID }), kept.modified > device.modified {
            return
        }
        devices.removeAll { $0.deviceID == device.deviceID }
        devices.append(device)
        devices.sort { $0.deviceID < $1.deviceID }
    }

    public mutating func removeDevice(_ deviceID: String) {
        devices.removeAll { $0.deviceID == deviceID }
    }

    /// Approves device `deviceID`'s listing key as it publishes it now, by the device `by` (named `approver`); whether
    /// it changed. A device whose keys are revoked is not approved: it makes new keys first.
    @discardableResult
    public mutating func approve(_ deviceID: String, by approverID: String, named approver: String,
                                 at date: Date = .now) -> Bool {
        guard let device = devices.first(where: { $0.deviceID == deviceID }), let listing = device.listingBlob,
              standing(of: device) == .waiting else { return false }
        receive(DeviceApproval(deviceID: deviceID, listingKey: listing, approvedBy: approver, approverID: approverID,
                               approved: date))
        return true
    }

    public mutating func receive(_ approval: DeviceApproval) {
        guard !approvals.contains(where: { $0.deviceID == approval.deviceID && $0.listingKey == approval.listingKey })
        else { return }
        approvals.append(approval)
        approvals.sort { ($0.deviceID, $0.listingKey) < ($1.deviceID, $1.listingKey) }
    }

    public mutating func removeApproval(_ approval: DeviceApproval) {
        approvals.removeAll { $0.deviceID == approval.deviceID && $0.listingKey == approval.listingKey }
    }

    /// Takes device `deviceID`'s keys off the user's hosts for good, by the device `by` (named `revoker`); whether it
    /// changed.
    @discardableResult
    public mutating func revoke(_ deviceID: String, by revokerID: String, named revoker: String,
                                at date: Date = .now) -> Bool {
        guard let device = devices.first(where: { $0.deviceID == deviceID }) else { return false }
        var changed = false
        for blob in device.blobs where !revokedKeys.contains(where: { $0.key == blob }) {
            receive(RevokedKey(key: blob, deviceID: deviceID, deviceName: device.deviceName, revokedBy: revoker,
                               revokerID: revokerID, revoked: date))
            changed = true
        }
        return changed
    }

    public mutating func receive(_ revoked: RevokedKey) {
        guard !revokedKeys.contains(where: { $0.key == revoked.key }) else { return }
        revokedKeys.append(revoked)
        revokedKeys.sort { $0.key < $1.key }
    }

    public mutating func removeRevoked(_ revoked: RevokedKey) {
        revokedKeys.removeAll { $0.key == revoked.key }
    }

    /// The first device of all — no device was ever approved — approves itself and every device in the book whose keys
    /// are not revoked: their listing keys went on hosts before approvals were kept, so approving them changes nothing
    /// (2026-10-27). Whether it changed.
    @discardableResult
    public mutating func approveAsFirst(_ deviceID: String, named name: String, at date: Date = .now) -> Bool {
        guard !hasApprovals, devices.contains(where: { $0.deviceID == deviceID }) else { return false }
        var changed = false
        for device in devices where standing(of: device) == .waiting {
            changed = approve(device.deviceID, by: deviceID, named: name, at: date) || changed
        }
        return changed
    }

    /// Starts over from device `deviceID` (named `name`), for a user with no approved device at hand: every other
    /// device's keys are revoked, and this one is approved. Whether it changed; nothing when this device's own keys are
    /// revoked — it makes new ones first.
    @discardableResult
    public mutating func startOver(_ deviceID: String, named name: String, at date: Date = .now) -> Bool {
        guard let own = devices.first(where: { $0.deviceID == deviceID }), revocation(of: own) == nil else { return false }
        var changed = false
        for device in devices where device.deviceID != deviceID {
            changed = revoke(device.deviceID, by: deviceID, named: name, at: date) || changed
        }
        return approve(deviceID, by: deviceID, named: name, at: date) || changed
    }
}
