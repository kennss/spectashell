//
//  @file        ConnectModel.swift
//  @description The app's hosts and how to reach them (Docs/design/02-CONNECTIONS.md §2, 01-DESIGN.md §6): the host
//               book with its groups, the hosts of ~/.ssh/config on the Mac, the choice of keeping shells on each host,
//               and where a host or a typed "user@host" goes — for the Hosts view, the host editor and every
//               connection.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-27
//
//  Taken out of ConnectView.swift on 2026-10-23, when the Hosts view (HostsView.swift, design round 3) replaced New
//  Connection.
//
//  The app's hosts are kept in Application Support/sdTerm/hosts.json (Hosts' HostBookStore) and sync through iCloud
//  (06-SYNC.md §1, AppSync): a change made here is told to `onChange`; one from another device comes to `receive`.
//  ~/.ssh/config is the Mac's file: read through SDCore, never written, never synced.
//
//  Whether a host's shells are kept running there (a keeper, 02-CONNECTIONS.md §3) is asked the first time the host is
//  connected to (keepShells) and kept in the book; the host's menu and editor change it.
//
//  The book also holds each of the user's devices as its public keys (02-CONNECTIONS.md §3, 06-SYNC.md §1), synced like
//  the rest: this device puts its own there (`shareDeviceKeys`), and the session hands the core every device's listing
//  key, which it puts on a host whenever a key logs in there — so a shell started on the Mac is listed on the iPad with
//  no Face ID (Kennt, 2026-10-25). A lost device is taken off the hosts from another (DeviceRemoval): its record says
//  so, and its listing key goes on no host after.
//
//  A host saved without a user is reached as each device's own user — the Mac's login name, an iPad's "mobile", which is
//  no one's on a host — so its first connection writes in the user it logged in as (`noteLogin`), and every device
//  then logs in as that user; until then a destination with no user is read as this device's own (`savedHost`), which
//  is what the core logs in as. MacbookPro, saved on the Mac with no user, named none of its shells on the iPad, opened
//  as kennt@ (2026-10-25).
//
//  Whether a host's agents may use the pages beside their shells here (05-WINDOWS.md §3) is this device's choice, kept
//  in its UserDefaults by the host's key, not synced: a page and its website data are the device's. It is on unless
//  turned off.
//
//  A group shared with a team (07-TEAMS.md §1) and its hosts sync in the team's zone (`shareGroup`, `receiveTeam`);
//  whoever it is shared with to view only changes none of them (`book.canEdit`), and a team's host saved with no user
//  keeps none: each person logs in as their own user, so the first login does not write one in for everyone. The hosts
//  of teams someone else shares go to the core (`shareTeamHosts`), which then changes no keys on their accounts by
//  itself: who may log in there is their owner's to say (Kennt's review, 2026-10-26). Until iCloud has been read in the
//  run (`teamsKnown`) the list is not whole, and the core leaves every host's keys alone: a device that has not yet
//  heard of a team must not write to its accounts.
//
//  A host removed on another device leaves its forwards, favourites and snippets' hosts here (`receive`): the device
//  that removed it removes them too, and those removals sync of their own; a host that moved into a team's zone looks
//  removed from the user's own, and took them along until 2026-10-26.
//
//  Hosts also come from elsewhere (06-SYNC.md §2): copied from an ssh config file (`importable`, `importHosts`), and
//  listed from a cloud (`clouds`, CloudInventories.swift), whose inventory and machines are kept here like the rest.
//

import Cloud
import Hosts
import SDCoreBridge
import Sync
import SwiftUI

/// The app's hosts, and those of ~/.ssh/config.
@MainActor @Observable
final class ConnectModel {
    var configHosts: [SCConfigHost] = []
    var configError = ""
    private(set) var book: HostBook {
        didSet { sendTeamHosts() }
    }
    /// The host keys sdTerm trusts (the core's known_hosts, AppSync keeps it current), for the host editor.
    var trustedKeys: [TrustedKey] = []
    /// The user changed the book here (not another device): for the sync to send.
    @ObservationIgnored var onChange: (() -> Void)?
    /// Hosts left the book here: what names them (snippets) forgets them, and the change syncs.
    @ObservationIgnored var onHostsRemoved: (([UUID]) -> Void)?
    /// What notifications from hosts follow changed, here or on another device — the devices and their seal keys, the
    /// rules, the host keys recorded, a host's name (PushModel.bookChanged, 08-PUSH.md §3).
    @ObservationIgnored var onPushChanged: (() -> Void)?
    /// A group this user shared was deleted: its team ends (AppSync deletes its zone).
    @ObservationIgnored var onTeamEnded: ((UUID) -> Void)?
    /// A team's group is about to be acted on — its page opened, Who May Log In… for one of its hosts: AppSync reads its
    /// zone from iCloud now, since a push of a teammate's change can come minutes late (CloudSync.read).
    @ObservationIgnored var onTeamLooked: ((UUID) -> Void)?

    /// Asks for a team's group to be read from iCloud now, when `group` is a team's (`onTeamLooked`).
    func lookedAtTeam(_ group: UUID?) {
        guard let group, book.teams[group] != nil else { return }
        onTeamLooked?(group)
    }
    /// The devices' listing keys changed, here or on another device: every one, for the core.
    @ObservationIgnored var onListingKeys: (([String]) -> Void)?
    /// The revoked keys changed: every one, for the core (`shareDeviceKeys`), and the list last sent.
    @ObservationIgnored var onRevokedKeys: (([String]) -> Void)?
    @ObservationIgnored private var sentRevoked: [String]?
    /// The hosts of teams someone else shares changed: every one, for the core (`shareTeamHosts`).
    @ObservationIgnored private var onTeamHosts: (([SCDestination], Bool) -> Void)?
    /// The hosts of teams someone else shares, and whether the list was whole, as the core was last told.
    @ObservationIgnored private var sentTeamHosts: (hosts: [SCDestination], known: Bool)?
    /// Every team this user is in is in the book: iCloud was read in this run, or nothing syncs (`teamsKnown`). Until
    /// then the core leaves every host's keys alone.
    private(set) var teamHostsKnown = false
    /// This device's listing and login keys as authorized_keys lines, and when the login key was made, once shared.
    @ObservationIgnored private var ownKeys: (listing: String, login: String, made: Date?)?
    /// This device's seal key for notifications as push last said it (nil: not said yet in this run, the record's
    /// kept), published with its keys whenever they are.
    @ObservationIgnored private var ownPushSealKey: String?
    @ObservationIgnored private let store: HostBookStore
    @ObservationIgnored private let cloudStore: any CloudCredentialStore
    @ObservationIgnored private let transport: any HTTPTransport
    @ObservationIgnored private let defaults: UserDefaults
    /// The hosts, by key, whose agents may not use this device's pages.
    private(set) var agentPagesOff: Set<String>
    static let agentPagesOffKey = "pages.agentsOff"
    /// The clouds' listings, made the first time they are asked for.
    @ObservationIgnored lazy var clouds = CloudInventories(connect: self, store: cloudStore, transport: transport)

    init(store: HostBookStore, cloudStore: any CloudCredentialStore = CloudKeychain(),
         transport: any HTTPTransport = URLSessionTransport(), defaults: UserDefaults = AppDefaults.store) {
        self.store = store
        self.cloudStore = cloudStore
        self.transport = transport
        self.defaults = defaults
        self.book = store.load()
        agentPagesOff = Set(defaults.stringArray(forKey: Self.agentPagesOffKey) ?? [])
    }

    /// Whether agents in shells on `destination`'s host may use the pages beside them here (05-WINDOWS.md §3).
    func agentsUsePages(_ destination: SCDestination) -> Bool {
        !agentPagesOff.contains(Self.key(destination))
    }

    func setAgentsUsePages(_ on: Bool, _ destination: SCDestination) {
        let key = Self.key(destination)
        if on { agentPagesOff.remove(key) } else { agentPagesOff.insert(key) }
        defaults.set(agentPagesOff.sorted(), forKey: Self.agentPagesOffKey)
    }

    func save(_ host: SavedHost) {
        // A team's host or group shared to view only is not changed (07-TEAMS.md §1): sent, the change would be
        // refused.
        if let old = book[host.id], !book.canEdit(old) { return }
        if let group = host.groupID, !book.canEdit(group: group) { return }
        book.add(host)
        persist()
        onChange?()
    }

    func remove(_ id: UUID) {
        guard let host = book[id], book.canEdit(host) else { return }
        book.remove(id)
        persist()
        onChange?()
        onHostsRemoved?([id])
    }

    /// Saves a port forward of one of the app's hosts (Port Forwarding).
    func save(_ forward: SavedForward) {
        book.add(forward)
        persist()
        onChange?()
    }

    func removeForward(_ id: UUID) {
        book.removeForward(id)
        persist()
        onChange?()
    }

    /// Saves a favourite folder of one of the app's hosts (the file manager's sidebar).
    func save(_ favourite: SavedFavourite) {
        book.add(favourite)
        persist()
        onChange?()
    }

    func removeFavourite(_ id: UUID) {
        book.removeFavourite(id)
        persist()
        onChange?()
    }

    /// Hosts, groups, choices, forwards and favourites another device added, changed or removed.
    func receive(hosts: [SavedHost], removing removedHosts: [UUID], groups: [HostGroup] = [],
                 removingGroups removedGroups: [UUID] = [], choices: [String: KeepChoice?],
                 forwards: [SavedForward] = [], removingForwards removedForwards: [UUID] = [],
                 favourites: [SavedFavourite] = [], removingFavourites removedFavourites: [UUID] = []) {
        for forward in forwards { book.receive(forward) }
        for id in removedForwards { book.removeForward(id) }
        for favourite in favourites { book.receive(favourite) }
        for id in removedFavourites { book.removeFavourite(id) }
        for group in groups {
            // A group in the user's own zone is no team's: one this user shared came back when its team ended.
            if book.teams[group.id]?.isMine == true { book.setTeam(nil, for: group.id) }
            book.receive(group)
        }
        for host in hosts { book.receive(host) }
        // A host or group of a team now left the user's own zone for the team's: it stays (AppSync, header).
        for id in removedHosts where book[id].map({ book.team(of: $0) == nil }) ?? true { book.receiveRemoval(id) }
        for id in removedGroups where book.teams[id] == nil { book.receiveGroupRemoval(id) }
        for (host, choice) in choices { book.receiveKeepsShells(choice, on: host) }
        persist()
        if !hosts.isEmpty { onPushChanged?() }
    }

    // MARK: Notifications from hosts (08-PUSH.md §3)

    /// This device's seal key, published in its record ("" while it does not receive).
    func setOwnPushSealKey(_ key: String) {
        ownPushSealKey = key
        setOwnDevice(name: TerminalSession.deviceName)
    }

    /// The rules, changed here.
    func setPushRules(_ rules: PushRules) {
        guard book.setRules(rules) else { return }
        persist()
        onChange?()
        onPushChanged?()
    }

    /// Host keys this device wrote a host's files with, and the records no longer true; one recorded and dropped at
    /// once (a file written again with the key it had) stays.
    func updatePushHostKeys(adding added: [PushHostKey], dropping dropped: [String]) {
        let kept = Set(added.map(\.keyID))
        for keyID in dropped where !kept.contains(keyID) { book.removePushHostKey(keyID) }
        for key in added { book.receive(key) }
        persist()
        onChange?()
        onPushChanged?()
    }

    /// The rules and host keys another device changed.
    func receive(pushRules: PushRules?, removingRules: Bool, pushHostKeys: [PushHostKey], removingHostKeys: [String]) {
        if let pushRules { book.receive(pushRules) }
        if removingRules { book.removeRules() }
        for key in pushHostKeys { book.receive(key) }
        for keyID in removingHostKeys { book.removePushHostKey(keyID) }
        persist()
        onPushChanged?()
    }

    // MARK: Teams (07-TEAMS.md §1)

    /// Shares `group` with a team: it and its hosts sync in the team's zone from now on.
    func shareGroup(_ group: UUID) {
        guard book.teams[group] == nil else { return }
        book.setTeam(GroupTeam(), for: group)
        persist()
        onChange?()
    }

    /// Makes a group this user shared their own again: it and its hosts go back to the user's own zone.
    func unshareGroup(_ group: UUID) {
        guard book.teams[group]?.isMine == true else { return }
        book.setTeam(nil, for: group)
        persist()
        onChange?()
    }

    /// A team's group and hosts as its zone holds them, changed or removed by whoever may: `owner` owns the team
    /// ("" this user).
    func receiveTeam(_ group: UUID, owner: String, hosts: [SavedHost], removing removedHosts: [UUID],
                     groups: [HostGroup], removingGroups removedGroups: [UUID], memberKeys: [TeamMemberKey] = [],
                     removingMemberKeys removedKeys: [String] = []) {
        if book.teams[group] == nil { book.setTeam(GroupTeam(owner: owner), for: group) }
        for changed in groups where changed.id == group { book.receive(changed) }
        for host in hosts where host.groupID == group { book.receive(host) }
        for id in removedHosts { book.receiveRemoval(id) }
        for key in memberKeys { book.receive(key, deviceID: key.deviceID, in: group) }
        for device in removedKeys { book.receive(nil, deviceID: device, in: group) }
        if removedGroups.contains(group) { book.dropTeam(group) }
        persist()
    }

    /// Publishes or changes a member's device key in a team's zone: this device's own, or (nil) one its owner removes.
    func setMemberKey(_ key: TeamMemberKey?, deviceID: String? = nil, in group: UUID) {
        guard let id = key?.deviceID ?? deviceID, book.teams[group] != nil else { return }
        book.receive(key, deviceID: id, in: group)
        persist()
        onChange?()
    }

    /// Who a team's group is shared with, as its share says.
    func teamShared(_ group: UUID, owner: String, share: TeamShare) {
        var team = book.teams[group] ?? GroupTeam(owner: owner)
        // Who is known stays known: a share read before its owner's name is (TeamShare.keepingNames).
        let share = share.keepingNames(from: team.share)
        guard team.owner == owner, team.share != share else { return }
        team.share = share
        book.setTeam(team, for: group)
        persist()
    }

    /// A team is gone — it ended, or this user left it or was removed: its group and hosts leave this device. One
    /// this user shared that is their own again (its group came back to the user's own zone first) stays.
    func teamGone(_ group: UUID, owner: String) {
        guard book.teams[group]?.owner == owner else { return }
        book.dropTeam(group)
        persist()
    }

    // MARK: Importing (06-SYNC.md §2)

    /// A host of an ssh config file as a host of the book: what ssh would take for it, not its alias, which means
    /// nothing on a device without the file.
    static func importable(_ config: SCConfigHost) -> SavedHost {
        let jump = config.proxyJump.trimmingCharacters(in: .whitespaces)
        return SavedHost(label: config.alias, address: config.hostName.isEmpty ? config.alias : config.hostName,
                         user: config.user, port: Int(config.port) ?? 0,
                         jump: jump.lowercased() == "none" ? "" : jump)
    }

    /// The book's host that goes where `host` goes (the same address, user and port), if any.
    func bookHost(like host: SavedHost) -> SavedHost? {
        let port = host.port == 0 ? 22 : host.port
        return book.hosts.first {
            $0.address.trimmingCharacters(in: .whitespaces).lowercased()
                == host.address.trimmingCharacters(in: .whitespaces).lowercased()
                && $0.user.trimmingCharacters(in: .whitespaces) == host.user.trimmingCharacters(in: .whitespaces)
                && ($0.port == 0 ? 22 : $0.port) == port
        }
    }

    /// Whether a host of ~/.ssh/config is in the book already, copied by Import.
    func isInBook(_ config: SCConfigHost) -> Bool {
        bookHost(like: Self.importable(config)) != nil
    }

    /// ~/.ssh/config's hosts not copied into the book: the ones shown apart from it (a copied one is shown once).
    var configHostsApart: [SCConfigHost] {
        configHosts.filter { !isInBook($0) }
    }

    /// Adds hosts copied from an ssh config file, into `group` (nil: none); those already in the book are left.
    func importHosts(_ hosts: [SavedHost], into group: UUID?) {
        var added = false
        for var host in hosts where bookHost(like: host) == nil {
            host.groupID = group
            book.add(host)
            added = true
        }
        guard added else { return }
        persist()
        onChange?()
    }

    // MARK: Clouds (06-SYNC.md §2)

    /// Adds an inventory with its group, or keeps a changed one.
    func save(_ cloud: CloudInventory, group: HostGroup? = nil) {
        if let group { book.add(group) }
        book.add(cloud)
        persist()
        onChange?()
    }

    /// Removes an inventory with its hosts and group.
    func removeCloud(_ id: UUID) {
        let gone = book.removeCloud(id)
        persist()
        onChange?()
        if !gone.isEmpty { onHostsRemoved?(gone) }
    }

    /// Takes a listing of an inventory in; nothing is saved or sent when nothing changed.
    func merge(_ machines: [ListedMachine], into cloud: UUID) {
        let (changed, gone) = book.merge(machines, into: cloud)
        guard changed else { return }
        persist()
        onChange?()
        if !gone.isEmpty { onHostsRemoved?(gone) }
    }

    /// Removes a host as the user asked to — from its card's menu or its editor: a cloud's is kept from being listed
    /// again (removeFromCloud), any other is removed (remove). Until 2026-10-28 the editors removed a cloud's host
    /// with `remove`, and its cloud's next listing brought it back.
    func removeHost(_ host: SavedHost) {
        if host.cloud != nil { removeFromCloud(host.id) } else { remove(host.id) }
    }

    /// What removing `host` does, as its confirmation says.
    func removalNote(_ host: SavedHost) -> String {
        guard let origin = host.cloud, let cloud = book.cloud(origin.inventory) else {
            return "It is removed on all your devices. Shells running there keep running."
        }
        return "It is removed on all your devices and not listed from \(cloud.name) again. Nothing changes in "
            + "\(cloud.provider.name)."
    }

    /// Removes a cloud's host, which its listing does not bring back.
    func removeFromCloud(_ id: UUID) {
        book.removeFromCloud(id)
        persist()
        onChange?()
        onHostsRemoved?([id])
    }

    /// Inventories another device added, changed or removed; a removed one's credentials kept only here go too.
    func receive(clouds: [CloudInventory], removing removed: [UUID]) {
        for cloud in clouds { book.receive(cloud) }
        for id in removed {
            book.receiveCloudRemoval(id)
            self.clouds.forget(id)
        }
        persist()
    }

    // MARK: Devices

    /// The listing keys hosts get, as authorized_keys lines: the approved devices' (06-SYNC.md §1).
    var listingKeyLines: [String] { book.listingKeyLines }

    /// This device, as the book holds it.
    var thisDevice: UserDevice? { book.devices.first { $0.deviceID == TerminalSession.deviceID } }

    /// The user's other devices, by name.
    var otherDevices: [UserDevice] {
        book.devices.filter { $0.deviceID != TerminalSession.deviceID }
            .sorted { $0.deviceName.localizedStandardCompare($1.deviceName) == .orderedAscending }
    }

    func standing(of device: UserDevice) -> DeviceStanding {
        book.standing(of: device)
    }

    /// Where this device stands; nil before its keys are in the book, and while no device was ever approved and none of
    /// its keys is revoked — iCloud not read yet, or nothing syncs — when nothing waits for anything.
    var thisStanding: DeviceStanding? {
        guard let thisDevice, book.hasApprovals || book.revocation(of: thisDevice) != nil else { return nil }
        return book.standing(of: thisDevice)
    }

    /// Whether this device may approve another or take one off the hosts: only an approved device may, so a device
    /// signed in to the user's iCloud by someone else gets nothing by itself (06-SYNC.md §1).
    var mayApprove: Bool {
        if case .approved = thisStanding { true } else { false }
    }

    /// Puts this device's public keys in the book for the other devices, under the device's name as it changes, and
    /// hands `session` the approved devices' listing keys and the revoked keys, now and at each change.
    func shareDeviceKeys(_ session: TerminalSession) {
        onListingKeys = { [weak session] keys in session?.setListingKeys(keys) }
        onRevokedKeys = { [weak session] blobs in session?.setRevokedKeys(blobs) }
        if keysChanged(session) {
            DeviceName.shared.observe { [weak self] name in self?.setOwnDevice(name: name) }
        }
        session.setListingKeys(listingKeyLines)
        sentRevoked = book.revokedBlobs
        session.setRevokedKeys(book.revokedBlobs)
    }

    /// This device's keys as `session` holds them now — at start, and after it made new ones (makeNewKeys) — published
    /// in its record; whether it has them.
    @discardableResult
    func keysChanged(_ session: TerminalSession) -> Bool {
        guard let listing = session.listingIdentity?.authorizedKeysLine else { return false }
        ownKeys = (listing, session.identity?.authorizedKeysLine ?? "", session.identity?.made)
        setOwnDevice(name: TerminalSession.deviceName)
        return true
    }

    /// iCloud was read whole in this run (AppSync.everythingRead): in a book where no device was ever approved, this
    /// device is the first of all, and approves itself and the devices before it (HostBook.approveAsFirst).
    func devicesRead() {
        guard book.approveAsFirst(TerminalSession.deviceID, named: TerminalSession.deviceName) else { return }
        devicesChanged()
    }

    /// Approves `device`, waiting, from this approved device: the others put its listing key on hosts from now on.
    /// Whether it was approved.
    @discardableResult
    func approve(_ device: UserDevice) -> Bool {
        guard mayApprove, device.deviceID != TerminalSession.deviceID,
              book.approve(device.deviceID, by: TerminalSession.deviceID, named: TerminalSession.deviceName)
        else { return false }
        devicesChanged()
        return true
    }

    /// Revokes `device`'s keys from this approved device: no device puts its listing key on a host from now on, and every
    /// login of any device takes its keys off the host (DeviceRemoval takes them off each host of the book at once).
    /// Whether this device may; asked again for a device already revoked, nothing changes.
    @discardableResult
    func revoke(_ device: UserDevice) -> Bool {
        guard mayApprove, device.deviceID != TerminalSession.deviceID else { return false }
        if book.revoke(device.deviceID, by: TerminalSession.deviceID, named: TerminalSession.deviceName) {
            devicesChanged()
        }
        return true
    }

    /// Starts over from this device, waiting for an approval no approved device can give — the user has none at hand:
    /// every other device's keys are revoked, and this one is approved (HostBook.startOver). Whether it did.
    @discardableResult
    func startOver() -> Bool {
        guard thisStanding == .waiting,
              book.startOver(TerminalSession.deviceID, named: TerminalSession.deviceName) else { return false }
        devicesChanged()
        return true
    }

    /// The devices, approvals or revoked keys changed here or on another device: kept, and the core told.
    private func devicesChanged() {
        persist()
        onChange?()
        onPushChanged?()
        onListingKeys?(listingKeyLines)
        let revoked = book.revokedBlobs
        if revoked != sentRevoked {
            sentRevoked = revoked
            onRevokedKeys?(revoked)
        }
    }

    // MARK: Teams' hosts

    /// The hosts of teams someone else shares, as the core reaches them: the core changes no keys on their accounts by
    /// itself (07-TEAMS.md §1) — their owner says who may log in there.
    var teamHosts: [SCDestination] {
        book.hosts.filter { book.team(of: $0).map { !$0.isMine } ?? false }.map(destination)
    }

    /// Hands `session` the hosts of teams someone else shares, now — before any terminal opens — and at each change;
    /// `known`: they are whole already (nothing syncs, so no team can arrive).
    func shareTeamHosts(_ session: TerminalSession, known: Bool) {
        shareTeamHosts(known: known) { [weak session] hosts, known in session?.setTeamHosts(hosts, complete: known) }
    }

    /// `shareTeamHosts(_:known:)`, handing each list and whether it is whole to `send`.
    func shareTeamHosts(known: Bool, send: @escaping ([SCDestination], Bool) -> Void) {
        onTeamHosts = send
        if known { teamHostsKnown = true }
        sendTeamHosts()
    }

    /// Every team this user is in is in the book now: iCloud was read whole in this run, or nothing syncs.
    func teamsKnown() {
        guard !teamHostsKnown else { return }
        teamHostsKnown = true
        sendTeamHosts()
    }

    private func sendTeamHosts() {
        guard let onTeamHosts else { return }
        let now = (hosts: teamHosts, known: teamHostsKnown)
        if let sent = sentTeamHosts, sent.hosts == now.hosts, sent.known == now.known { return }
        sentTeamHosts = now
        onTeamHosts(now.hosts, now.known)
    }

    /// Devices, approvals and revoked keys another device added, changed or removed. This device's own record, deleted
    /// elsewhere, is put back: the device is still here, and its shells would go unlisted on the others. A record of
    /// this device's under an id it had before, with its keys, goes (HostBook.dropFormerSelves).
    func receive(devices: [UserDevice], removing removedDevices: [String], approvals: [DeviceApproval] = [],
                 removingApprovals removedApprovals: [DeviceApproval] = [], revoked: [RevokedKey] = [],
                 removingRevoked removedRevoked: [RevokedKey] = []) {
        for device in devices { book.receive(device) }
        for device in removedDevices { book.removeDevice(device) }
        for approval in approvals { book.receive(approval) }
        for approval in removedApprovals { book.removeApproval(approval) }
        for key in revoked { book.receive(key) }
        for key in removedRevoked { book.removeRevoked(key) }
        if removedDevices.contains(TerminalSession.deviceID) {
            setOwnDevice(name: TerminalSession.deviceName)
        }
        book.dropFormerSelves(of: TerminalSession.deviceID)
        devicesChanged()
    }

    private func setOwnDevice(name: String) {
        guard let ownKeys,
              book.setOwnDevice(deviceID: TerminalSession.deviceID, deviceName: name, listingKey: ownKeys.listing,
                                loginKey: ownKeys.login, loginKeyMade: ownKeys.made, pushSealKey: ownPushSealKey)
        else { return }
        devicesChanged()
    }

    /// The user's choice of keeping shells running on the host `destination` goes to, nil when not made yet.
    func keepsShells(_ destination: SCDestination) -> Bool? {
        book.keepsShells(on: Self.key(destination))
    }

    /// Sets the choice of keeping shells on `destination`'s host: keep, plain shells, or nil to ask again.
    func setKeepChoice(_ keep: Bool?, _ destination: SCDestination) {
        let key = Self.key(destination)
        if let keep { book.setKeepsShells(keep, on: key) } else { book.forgetKeepsShells(on: key) }
        persist()
        onChange?()
    }

    /// A host's address, user or port changed: its choices follow it — keeping its shells, and its agents' use of
    /// pages here.
    func moveHostChoices(from old: SCDestination, to new: SCDestination) {
        let from = Self.key(old), to = Self.key(new)
        guard from != to else { return }
        if agentPagesOff.contains(from) {
            setAgentsUsePages(true, old)
            setAgentsUsePages(false, new)
        }
        guard let keep = book.keepsShells(on: from) else { return }
        book.forgetKeepsShells(on: from)
        book.setKeepsShells(keep, on: to)
        persist()
        onChange?()
    }

    /// The keys trusted for a host, as known_hosts names it: the address, or "[address]:port" off port 22.
    func trustedKeys(of host: SavedHost) -> [TrustedKey] {
        let name = Self.knownHostsName(address: host.address, port: host.port)
        return trustedKeys.filter { $0.host.lowercased() == name }
    }

    /// A shell's connection logged in: the saved host it went to, saved with no user, gets the user it logged in as
    /// (see the header), its choices following it to its new key.
    func noteLogin(of handle: TerminalHandle) {
        guard let destination = handle.destination, !handle.loginUser.isEmpty, var host = savedHost(destination),
              host.user.trimmingCharacters(in: .whitespaces).isEmpty, book.team(of: host) == nil else { return }
        let old = self.destination(host)
        host.user = handle.loginUser
        moveHostChoices(from: old, to: self.destination(host))
        save(host)
    }

    /// The user a destination with none logs in as from this device: the core's ($USER, else the system's name for
    /// the app's user).
    nonisolated static var localUser: String {
        ProcessInfo.processInfo.environment["USER"].flatMap { $0.isEmpty ? nil : $0 } ?? NSUserName()
    }

    /// Who `user` logs in as from this device: itself, or for none, this device's own user.
    nonisolated static func loginUser(_ user: String) -> String {
        let user = user.trimmingCharacters(in: .whitespaces)
        return user.isEmpty ? localUser : user
    }

    func setKeepsShells(_ keep: Bool, _ destination: SCDestination) {
        book.setKeepsShells(keep, on: Self.key(destination))
        persist()
        onChange?()
    }

    /// A host as the choice is kept under: [user@]host[:port].
    nonisolated static func key(_ d: SCDestination) -> String {
        if d.thisDevice { return thisDeviceKey }
        var s = d.user.isEmpty ? d.host : "\(d.user)@\(d.host)"
        if d.port != 0 && d.port != 22 { s += ":\(d.port)" }
        return s
    }

    /// The key of this device's own files (DeviceFiles), which no host's key can be: a host's has a name.
    nonisolated static let thisDeviceKey = "@this-device"

    private func persist() {
        do {
            try store.save(book)
        } catch {
            NSLog("sdTerm: the hosts could not be saved: %@", String(describing: error))
        }
    }

    /// Whether a host needs its user given: on the iPad and iPhone, where there is no ~/.ssh/config to name it and the
    /// app's own user ("mobile") is no one's on a host.
    nonisolated static var needsUser: Bool {
        #if os(macOS)
        false
        #else
        true
        #endif
    }

    /// Where `text` goes: "[user@]host[:port]" or a name from ~/.ssh/config; nil when it names nothing (or, where a
    /// user is needed, names no user).
    static func destination(_ text: String) -> SCDestination? {
        var text = text.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty, !text.contains(" ") else { return nil }
        var user = ""
        if let at = text.lastIndex(of: "@") {
            user = String(text[..<at])
            text = String(text[text.index(after: at)...])
        }
        if needsUser && user.isEmpty { return nil }
        var host = text
        var port: UInt32 = 0
        // A port after the last colon, unless the host is an IPv6 address (more than one colon, or in brackets).
        if let colon = text.lastIndex(of: ":"), text.filter({ $0 == ":" }).count == 1,
           let p = UInt32(text[text.index(after: colon)...]), (1...65_535).contains(p) {
            host = String(text[..<colon])
            port = p
        } else if text.hasPrefix("["), let close = text.lastIndex(of: "]") {
            host = String(text[text.index(after: text.startIndex)..<close])
            if let p = UInt32(text[text.index(after: close)...].dropFirst()), (1...65_535).contains(p) { port = p }
        }
        guard !host.isEmpty else { return nil }
        return SCDestination.with { $0.host = host; $0.user = user; $0.port = port }
    }

    /// Where a saved host goes: its own Through, else its group's (HostBook.jump(for:)).
    func destination(_ host: SavedHost) -> SCDestination {
        SCDestination.with {
            $0.host = host.address.trimmingCharacters(in: .whitespaces)
            $0.user = host.user.trimmingCharacters(in: .whitespaces)
            $0.port = UInt32(host.port)
            $0.jump = book.jump(for: host)
            $0.forwardAgent = host.forwardAgent
        }
    }

    /// The saved host `destination` goes to, if it is one: the host it names, or, when it names a host of
    /// ~/.ssh/config by its alias, the saved host that alias goes to (its HostName, User and Port, the destination's own
    /// user and port before them). Without the alias, `ssh calidalab` was another host than the book's CalidaLab at
    /// 203.0.113.10: its commands, tab and system were kept apart (2026-10-25).
    ///
    /// Else the same machine by another address — its Tailscale address beside its public one — is the saved host,
    /// with the same user, that was seen to be that machine (`SavedHost.machine`, a digest of its machine id read on
    /// connecting): the iPad named the CalidaLab droplet's shell "100.64.0.10", the Mac "CalidaLab" (2026-10-25). Its
    /// host key could not tell: a host has several (ECDSA, Ed25519, RSA) and shows the one the connecting side trusts,
    /// and the iPad had never trusted one for the public address. Two saved hosts seen to be the machine (one machine
    /// saved twice) leave it to neither.
    func savedHost(_ destination: SCDestination) -> SavedHost? {
        // The same login: no user, on either side, is this device's own, as the core logs in (see the header).
        let user = Self.loginUser(destination.user)
        if let host = book.hosts.first(where: { host in
            host.address.trimmingCharacters(in: .whitespaces) == destination.host
                && Self.loginUser(host.user) == user && UInt32(host.port) == destination.port
        }) {
            return host
        }
        if !destination.host.isEmpty, let config = configHosts.first(where: {
            $0.alias == destination.host || $0.aliases.contains(destination.host)
        }) {
            var host = Self.importable(config)
            if !destination.user.isEmpty { host.user = destination.user }
            if destination.port != 0 { host.port = Int(destination.port) }
            return bookHost(like: host)
        }
        return savedHost(sameMachineAs: destination)
    }

    /// The book's hosts that `text` finds, as the Hosts search shows them: its name, address or user holds it, or the
    /// way it is written to connect to — "kennt@192.168.1.120", with ":2222" off port 22 — does. Typing a saved host's
    /// user@address found none and offered to add it again (2026-10-27).
    func hosts(matching text: String) -> [SavedHost] {
        let text = text.trimmingCharacters(in: .whitespaces).lowercased()
        guard !text.isEmpty else { return book.hosts }
        return book.hosts.filter { Self.host($0, matches: text) }
    }

    /// Whether `host` is found by `text`, lower-cased (`hosts(matching:)`).
    nonisolated static func host(_ host: SavedHost, matches text: String) -> Bool {
        let address = host.address.trimmingCharacters(in: .whitespaces)
        let user = host.user.trimmingCharacters(in: .whitespaces)
        var written = user.isEmpty ? address : user + "@" + address
        if host.port != 0 && host.port != 22 { written += ":\(host.port)" }
        return [host.title, address, user, written].contains { $0.lowercased().contains(text) }
    }

    /// The saved host a shell was opened from, by its id (TerminalHandle.origin, KeptTerminal.origin); nil when the id is
    /// empty or names no host of this book — a host another user keeps for themselves, or one removed since.
    func savedHost(origin: String) -> SavedHost? {
        guard let id = UUID(uuidString: origin) else { return nil }
        return book.hosts.first { $0.id == id }
    }

    /// The saved host a shell on `destination` is named after: the one it was opened from, whichever address reaches it
    /// here, else the one `destination` is. Two saved hosts of one machine — the GPU box by its LAN address and by its
    /// Tailscale one, in a team's group — each named the same shell after itself, on whichever device listed it by its
    /// address (2026-10-27).
    func savedHost(_ destination: SCDestination?, origin: String) -> SavedHost? {
        savedHost(origin: origin) ?? destination.flatMap { savedHost($0) }
    }

    /// The origin of a new shell on `destination` (TerminalOpen.origin): the saved host it is, by its id; empty when it
    /// is none.
    func origin(of destination: SCDestination) -> String { savedHost(destination)?.id.uuidString ?? "" }

    // MARK: Consoles (02-CONNECTIONS.md §6)

    /// This Mac as hosts are named (Ready.machine), which a serial port made on it keeps; empty on the iPad and iPhone.
    var thisMachine = ""
    /// Lists a host's serial ports for the editor (TerminalSession.listSerialPorts); the app sets it.
    var listSerialPorts: ((SCDestination, @escaping (SCSerialPorts) -> Void) -> Void)?

    /// Where a console runs, as `consoleRoute` finds it.
    enum ConsoleRoute: Equatable {
        /// In this Mac's own keeper.
        case thisMac
        /// In the keeper of a host of the book, reached as `destination` (with a keeper).
        case host(SCDestination)
        /// A telnet session the app connects itself: no keeper.
        case direct(TelnetTarget)
    }

    /// Where `host`, a console, runs from this device: through the host of the book it names; else, for a serial port
    /// made on a Mac, that Mac — itself here, or the book's host seen to be that machine elsewhere; else telnet in
    /// this Mac's keeper, or connected by the app on an iPad or iPhone. Nil, with why, when it cannot run here.
    func consoleRoute(_ host: SavedHost, thisMachine: String, isMac: Bool) -> Result<ConsoleRoute, ConsoleProblem> {
        if let throughID = host.through {
            guard let through = book.hosts.first(where: { $0.id == throughID }) else { return .failure(.throughGone) }
            var destination = self.destination(through)
            destination.keeper = true
            return .success(.host(destination))
        }
        switch host.connection {
        case .serial:
            if isMac && (host.throughMachine.isEmpty || host.throughMachine == thisMachine) { return .success(.thisMac) }
            guard !host.throughMachine.isEmpty,
                  let mac = book.hosts.first(where: { $0.machine == host.throughMachine && $0.connection == .ssh })
            else { return .failure(.macNotInBook) }
            var destination = self.destination(mac)
            destination.keeper = true
            return .success(.host(destination))
        case .telnet:
            return isMac ? .success(.thisMac)
                : .success(.direct(TelnetTarget(host: host.address.trimmingCharacters(in: .whitespaces),
                                                port: host.telnetPort)))
        case .ssh:
            return .failure(.notAConsole)
        }
    }

    /// Why a console cannot run from this device.
    enum ConsoleProblem: Error, Equatable {
        case notAConsole
        /// The host it goes through was removed from the book.
        case throughGone
        /// A serial port of a Mac this device has no host for.
        case macNotInBook

        var sentence: String {
            switch self {
            case .notAConsole: "This host is reached over SSH."
            case .throughGone: "The host it runs on is no longer in your hosts. Choose another in Edit Host."
            case .macNotInBook: "It is a serial port of a Mac. Add that Mac to your hosts, with Remote Login on, and "
                + "connect to it once, so this device can reach the port through it."
            }
        }
    }

    /// What a console's card says under its name (02-CONNECTIONS.md §6): "telnet · not encrypted", or a serial port's
    /// speed and framing, and the host it runs on; nil for an SSH host.
    func consoleSubtitle(_ host: SavedHost) -> String? {
        let on = host.through.flatMap { id in book.hosts.first { $0.id == id } }.map { "on " + $0.title }
        switch host.connection {
        case .ssh:
            return nil
        case .telnet:
            return (["telnet, not encrypted"] + [on].compactMap { $0 }).joined(separator: " · ")
        case .serial:
            let serial = host.serial ?? SerialSettings()
            var parts = ["serial \(serial.speed) \(serial.framing)"]
            if !host.label.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(serial.device) }
            if let on { parts.append(on) }
            return parts.joined(separator: " · ")
        }
    }

    /// The console the saved host `origin` names, for its panes (TerminalSession.consoleOf): what it is, and the
    /// program a keeper runs for it.
    func console(origin: String) -> Console? {
        guard let id = UUID(uuidString: origin), let host = book.hosts.first(where: { $0.id == id }) else { return nil }
        return Self.console(host)
    }

    /// `host`'s console: the keeper program's command for it (spectashell-keeper serial …, telnet …); nil for SSH.
    nonisolated static func console(_ host: SavedHost) -> Console? {
        switch host.connection {
        case .ssh: return nil
        case .serial: return Console(kind: .serial, argv: ["spectashell-keeper"] + (host.serial ?? SerialSettings()).arguments)
        case .telnet: return Console(kind: .telnet, argv: ["spectashell-keeper", "telnet",
                                                           host.address.trimmingCharacters(in: .whitespaces),
                                                           String(host.telnetPort)])
        }
    }

    /// The saved host, with `destination`'s user, that is the machine `destination` was seen to be on this device.
    private func savedHost(sameMachineAs destination: SCDestination) -> SavedHost? {
        guard let machine = book.seen[Self.key(destination)]?.machine, !machine.isEmpty else { return nil }
        let user = Self.loginUser(destination.user)
        let holders = book.hosts.filter { $0.machine == machine && Self.loginUser($0.user) == user }
        return holders.count == 1 ? holders[0] : nil
    }

    /// How known_hosts names an address and port: the address, or "[address]:port" off port 22; lower case.
    nonisolated static func knownHostsName(address: String, port: Int) -> String {
        let address = address.trimmingCharacters(in: .whitespaces).lowercased()
        return port == 0 || port == 22 ? address : "[\(address)]:\(port)"
    }

    /// The book's hosts a host key is trusted for, by the name known_hosts gives it ("203.0.113.10", "[nas]:2222"):
    /// those going to that address and port, whatever their user; an alias of ~/.ssh/config is read as where it goes.
    func savedHosts(knownAs name: String) -> [SavedHost] {
        var address = name
        var port = 22
        if name.hasPrefix("["), let close = name.firstIndex(of: "]") {
            address = String(name[name.index(after: name.startIndex)..<close])
            port = Int(name[close...].dropFirst(2)) ?? 22
        }
        address = address.lowercased()
        if let config = configHosts.first(where: { $0.alias.lowercased() == address }), !config.hostName.isEmpty {
            address = config.hostName.lowercased()
        }
        return book.hosts.filter {
            $0.address.trimmingCharacters(in: .whitespaces).lowercased() == address && ($0.port == 0 ? 22 : $0.port) == port
        }
    }

    /// The saved host a place written as History keeps it names ("calidalab", "root@203.0.113.10:2222"), if any.
    func savedHost(written place: String) -> SavedHost? {
        var rest = place.trimmingCharacters(in: .whitespaces)
        var user = ""
        if let at = rest.lastIndex(of: "@") {
            user = String(rest[..<at])
            rest = String(rest[rest.index(after: at)...])
        }
        var port: UInt32 = 0
        if let colon = rest.lastIndex(of: ":"), let number = UInt32(rest[rest.index(after: colon)...]), !rest.contains("]") {
            port = number
            rest = String(rest[..<colon])
        }
        guard !rest.isEmpty else { return nil }
        return savedHost(SCDestination.with { $0.host = rest; $0.user = user; $0.port = port })
    }

    /// What a host was seen to be on connecting to it (its system and platform): a saved host's kind follows when left
    /// automatic; another's is remembered on this device, for its card and tabs.
    func noteSystem(of handle: TerminalHandle) {
        guard let destination = handle.destination, !handle.hostSystem.isEmpty else { return }
        let seen = handle.seen
        if let host = savedHost(destination) {
            guard book.canEdit(host) else { return }
            book.noteSystem(seen, of: host.id)
            guard book[host.id] != host else { return }
        } else {
            guard book.noteSeen(seen, of: Self.key(destination)) else { return }
        }
        persist()
        onChange?()
    }

    /// A host's tile: a saved host's kind and colour; another's as it was last seen (`seen`, a pane's, first), else
    /// Other; this Mac's for no host. With the host's operating system, for its logo, when it is known.
    func look(of destination: SCDestination?, seen: SeenSystem? = nil, origin: String = "") -> TileLook {
        if let host = savedHost(origin: origin) { return .of(host) }
        guard let destination else { return TileLook(face: .kind(.macOS), colour: HostKind.macOS.colour, os: "macos") }
        if let host = savedHost(destination) { return .of(host) }
        let known = seen.flatMap { $0.os.isEmpty ? nil : $0 } ?? book.seen[Self.key(destination)]
        let kind = known?.kind ?? seen?.kind ?? .other
        let system = known?.system ?? seen?.system ?? ""
        return TileLook(face: .kind(kind), colour: kind.colour, os: TileLook.os(known?.os ?? "", system: system))
    }

    func save(_ group: HostGroup) {
        guard book.canEdit(group: group.id) else { return }
        book.add(group)
        persist()
        onChange?()
    }

    /// Deletes a group; its hosts stay, without one. A group this user shared ends its team with it; a team's group
    /// someone else shares is not theirs to delete (07-TEAMS.md §1).
    func removeGroup(_ id: UUID) {
        let team = book.teams[id]
        guard team?.isMine ?? true else { return }
        book.setTeam(nil, for: id)
        book.removeGroup(id)
        persist()
        onChange?()
        if team != nil { onTeamEnded?(id) }
    }
}

extension View {
    /// A field for a name, an address or a number: no capitals, corrections or smart punctuation.
    @ViewBuilder func plainEntry() -> some View {
        #if os(iOS)
        textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.none)
        #else
        autocorrectionDisabled()
        #endif
    }
}
