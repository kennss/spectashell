//
//  @file        AppSync.swift
//  @description What the app syncs through iCloud and how (Docs/design/06-SYNC.md §1): the host book (ConnectModel)
//               with the devices' public keys, their approvals and revoked keys, push's rules and host keys, and the
//               clouds (not their credentials, which iCloud Keychain syncs), the snippets (SnippetsModel), the
//               triggers (TriggersModel), the terminal's looks with the imported themes and fonts
//               (TerminalSettingsStore, Docs/design/09-LOOKS.md §6) and the core's
//               trusted host keys with when and where each was trusted, handed to Sync's CloudSync as its source;
//               another device's changes put back into them; the switch in Settings; and whether this build may reach
//               iCloud at all.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-11-27
//
//  The trusted host keys are the core's (its known_hosts file); the app holds the list the core last sent. A key from
//  another device is sent to the core and counted as trusted at once, until the core's answer to that request
//  (TrustedHostKeys.request_id) shows the file with it — a list the core sent meanwhile, read before the request, would
//  otherwise look like the key forgotten here, and its record would be deleted on every device. Forgetting is the same.
//  Nothing syncs before the core's first list: an empty list would read as every key forgotten.
//
//  When and on which device a key was trusted (KeyTrust) is kept beside the core's list, in key-trust.json: a key that
//  appears in the core's list after its first, and did not come from another device, was trusted here just now; one
//  from another device brings its own. Keys trusted before this was kept, and those in the core's first list, carry
//  none (04-APP.md §1, round 3).
//
//  Teams (07-TEAMS.md §1): a group shared with a team and its hosts are the team's zone's items, not the user's own;
//  every other item stays in the user's own zone. Sharing a group moves them (`share`): CloudKit has no move, so they
//  are deleted from one zone and saved in the other, and a device of the same user may hear of the two in either order
//  — ConnectModel takes either. Ending a team moves them back before its zone is deleted (`endTeam`). A team's zone
//  also holds its members' device keys: a device of someone the team is shared with to edit publishes its own there
//  (`publishOwnKeys`), for whoever logs in to a team's host to let them in. Snippets, triggers and trusted host keys
//  stay each user's own, so a teammate's device never trusts a host key it did not check (07-TEAMS.md §1).
//
//  Reaching iCloud needs the container in the app's signature: `CKContainer(identifier:)` raises otherwise, and a build
//  can lack it unnoticed (2026-10-23: XcodeGen had emptied the entitlements files, and both apps were signed with the
//  wildcard profile and no iCloud). So `isEntitled` reads the signature: on the Mac the running app's entitlements; on the iPad and iPhone, which
//  have no public way to read them, the profile in the app (embedded.mobileprovision) — a build from the App Store or
//  TestFlight has none, and is always signed with the container.
//
//  The looks: one record, merged field by field (Sync's SyncLedger); imported themes and fonts a record each, a font's
//  file its record's asset. A font whose record came without its file (a read of the whole zone leaves files out) is
//  fetched by its record (`fetchMissingFonts`), once per run and file.
//
//  Key declared values:
//    containerID   iCloud.ai.calidalab.sdterm, as in both entitlements files.
//    enabledKey    the Settings switch (on unless turned off).
//    trustFile     key-trust.json in the app's folder: [{key, trust}], mode 0600.
//

import CloudKit
import Foundation
import Hosts
import Observation
import SDCoreBridge
import Snippets
import Sync
import Triggers
#if os(macOS)
import Security
#endif

@MainActor @Observable
final class AppSync: SyncSource {
    nonisolated static let containerID = "iCloud.ai.calidalab.sdterm"
    private static let enabledKey = "sync.enabled"

    /// The engine; nil in a build not signed with iCloud.
    let cloud: CloudSync?
    @ObservationIgnored private let connect: ConnectModel
    @ObservationIgnored private let snippets: SnippetsModel
    @ObservationIgnored private let triggers: TriggersModel
    @ObservationIgnored private let session: TerminalSession
    /// The looks and the imported themes and fonts; nil where they are not synced (tests of other things).
    @ObservationIgnored private let looks: TerminalSettingsStore?
    /// Font files asked of iCloud in this run, by hash.
    @ObservationIgnored private var fontsAsked: Set<String> = []
    /// When and where each key was trusted, where known.
    private(set) var trust: [TrustedKey: KeyTrust] = [:]
    @ObservationIgnored private let trustFile: URL
    /// The core's known_hosts as it last sent it; nil until it first did.
    @ObservationIgnored private var coreKeys: [TrustedKey]?
    /// Keys sent to the core to trust or forget, by request, until its answer shows them.
    @ObservationIgnored private var requests: [UInt64: (trust: [TrustedKey], forget: [TrustedKey])] = [:]
    @ObservationIgnored private var nextRequest: UInt64 = 1

    init(connect: ConnectModel, snippets: SnippetsModel, triggers: TriggersModel, session: TerminalSession, folder: URL,
         looks: TerminalSettingsStore? = nil, allowed: Bool = true) {
        self.connect = connect
        self.snippets = snippets
        self.triggers = triggers
        self.session = session
        self.looks = looks
        trustFile = folder.appendingPathComponent("key-trust.json")
        AppDefaults.store.register(defaults: [Self.enabledKey: true])
        // The demo never syncs: its hosts must not reach the user's iCloud (DemoMode).
        cloud = allowed && Self.isEntitled && !DemoMode.isOn
            ? CloudSync(containerID: Self.containerID, ledgerURL: folder.appendingPathComponent("sync.plist")) : nil
        trust = Self.loadTrust(trustFile)
        connect.onChange = { [weak self] in self?.cloud?.localChanged() }
        snippets.onChange = { [weak self] in self?.cloud?.localChanged() }
        triggers.onChange = { [weak self] in self?.cloud?.localChanged() }
        looks?.onLooksChange = { [weak self] in self?.cloud?.localChanged() }
        looks?.themes.onChange = { [weak self] in self?.cloud?.localChanged() }
        looks?.fonts.onChange = { [weak self] in self?.cloud?.localChanged() }
        connect.onTeamEnded = { [weak self] group in self?.cloud?.endTeam(.team(group)) }
        connect.onTeamLooked = { [weak self] group in self?.readTeam(group) }
        session.onTrustedHostKeys = { [weak self] keys, request in self?.coreSent(keys, answering: request) }
    }

    /// The Settings switch.
    var isEnabled: Bool {
        get {
            access(keyPath: \.isEnabled)
            return AppDefaults.store.bool(forKey: Self.enabledKey)
        }
        set {
            withMutation(keyPath: \.isEnabled) { AppDefaults.store.set(newValue, forKey: Self.enabledKey) }
            if newValue {
                startIfReady()
            } else {
                cloud?.stop()
                // No team arrives with sync off: the book's teams are all there are.
                connect.teamsKnown()
            }
        }
    }

    /// Whether what syncs is syncing: this build reaches iCloud and the switch is on.
    var isSyncing: Bool { cloud != nil && isEnabled }

    /// Whether the core leaves every host's keys alone, waiting for iCloud to be read in this run (07-TEAMS.md §1): a
    /// device that has not heard of a team yet must not write to its hosts' accounts. Shown beside the sync's state.
    var keysWaitForICloud: Bool { isSyncing && !connect.teamHostsKnown }

    /// The app came forward (pushes are best effort).
    func cameForward() {
        cloud?.cameForward()
    }

    /// A remote notification: CloudKit's are fetched.
    func receivedPush(_ userInfo: [AnyHashable: Any]) {
        cloud?.receivedPush(userInfo)
    }

    private func startIfReady() {
        guard let cloud, isEnabled, coreKeys != nil else { return }
        publishOwnKeys()
        cloud.start(self)
    }

    // MARK: The core's keys

    private func coreSent(_ keys: [SCTrustedHostKey], answering request: UInt64) {
        let first = coreKeys == nil
        let before = Set(trustedKeys)
        // Read before the answered requests go: a key another device trusted is in one until the core shows it.
        let fromElsewhere = Set(requests.values.flatMap(\.trust))
        coreKeys = keys.map { TrustedKey(host: $0.host, key: $0.key) }
        // The core answers in order: an answer covers every request before it.
        if request != 0 { requests = requests.filter { $0.key > request } }
        noteTrust(new: first ? [] : Set(coreKeys ?? []).subtracting(before).subtracting(fromElsewhere))
        connect.trustedKeys = trustedKeys
        if first { startIfReady() } else { cloud?.localChanged() }
    }

    /// The keys this device trusts: the core's, with what was asked of it and not yet answered.
    private var trustedKeys: [TrustedKey] {
        var keys = coreKeys ?? []
        for id in requests.keys.sorted() {
            guard let request = requests[id] else { continue }
            keys.removeAll { request.forget.contains($0) }
            keys += request.trust.filter { !keys.contains($0) }
        }
        return keys
    }

    // MARK: Teams

    /// The zone of a team's group.
    static func zone(of group: UUID, _ team: GroupTeam) -> SyncZone {
        .team(group, owner: team.isMine ? CKCurrentUserDefaultName : team.owner)
    }

    /// Reads a team's zone whole from iCloud now: its members' keys or people are about to be acted on (CloudSync.read).
    func readTeam(_ group: UUID) {
        guard isSyncing, let team = connect.book.teams[group] else { return }
        cloud?.read(Self.zone(of: group, team))
    }

    /// A team's owner as the book keeps it: "" for this user.
    private static func owner(of zone: SyncZone) -> String { zone.isShared ? zone.owner : "" }

    /// Shares a group: it and its hosts move to its team's zone, and the share people are invited to is made.
    func share(_ group: HostGroup) async throws -> CKShare {
        guard let cloud else { throw CKError(.notAuthenticated) }
        connect.shareGroup(group.id)
        return try await cloud.share(.team(group.id), title: group.name)
    }

    /// Ends a team this user shared: its group and hosts come back to the user's own zone, then its zone goes, for
    /// everyone it was shared with.
    func endTeam(_ group: UUID) {
        guard connect.book.teams[group]?.isMine == true else { return }
        connect.unshareGroup(group)
        cloud?.endTeam(.team(group))
    }

    /// Leaves a team another user shared: its group and hosts leave this user's devices.
    func leave(_ group: UUID) async throws {
        guard let team = connect.book.teams[group], !team.isMine, let cloud else { return }
        try await cloud.leave(Self.zone(of: group, team))
    }

    /// This device's key as authorized_keys writes it, for a member the team is shared with to view only, who sends it
    /// to whoever lets them in (07-TEAMS.md §1); nil before the key is loaded.
    var deviceKeyLine: String? { session.identity?.authorizedKeysLine }

    /// The share of a group this user shared, as iCloud has it now, for managing it; nil when none.
    func existingShare(of group: UUID) async -> CKShare? {
        await cloud?.existingShare(.team(group))
    }

    /// Why the last invitation could not be taken, for the windows to say; nil when it was.
    var acceptFailure: String?

    /// Takes an invitation the user accepted (the system hands it to the app); a failure is kept in `acceptFailure`.
    func accept(_ metadata: CKShare.Metadata) {
        guard let cloud else {
            acceptFailure = "This build of \(AppName.shown) does not sync through iCloud, which teams need."
            return
        }
        Task {
            do {
                try await cloud.accept(metadata)
            } catch {
                acceptFailure = error.localizedDescription
            }
        }
    }

    // MARK: SyncSource

    var syncedZones: [SyncZone] {
        [.personal] + connect.book.teams.map { Self.zone(of: $0.key, $0.value) }
    }

    func syncedItems(in zone: SyncZone) -> [SyncedItem] {
        let book = connect.book
        if let group = zone.teamGroup {
            guard let team = book.teams[group], Self.zone(of: group, team) == zone else { return [] }
            return (book.group(group).map { [.group($0)] } ?? []) + book.hosts(in: group).map { .host($0) }
                + team.memberKeys.map { .memberKey($0) }
        }
        guard zone == .personal else { return [] }
        return personalItems
    }

    /// The items of the user's own zone: everything but the teams' groups and hosts.
    private var personalItems: [SyncedItem] {
        let teams = Set(connect.book.teams.keys)
        return connect.book.hosts.filter { $0.groupID.map { !teams.contains($0) } ?? true }.map { .host($0) }
            + connect.book.groups.filter { !teams.contains($0.id) }.map { .group($0) }
            + connect.book.keepShells.map { .keepShells(host: $0.key, choice: $0.value) }
            + trustedKeys.map { .hostKey($0, trust: trust[$0]) }
            + snippets.book.snippets.map { .snippet($0) }
            + triggers.book.triggers.map { .trigger($0) }
            + connect.book.forwards.map { .forward($0) }
            + connect.book.favourites.map { .favourite($0) }
            + connect.book.devices.map { .device($0) }
            + connect.book.approvals.map { .approval($0) }
            + connect.book.revokedKeys.map { .revokedKey($0) }
            + connect.book.clouds.map { .cloud($0) }
            + (connect.book.pushRules.map { [.pushRules($0)] } ?? [])
            + connect.book.pushHostKeys.map { .pushHostKey($0) }
            + looksItems
    }

    /// The looks, the imported themes, and the imported fonts that may go (09-LOOKS.md §6).
    private var looksItems: [SyncedItem] {
        guard let looks else { return [] }
        return (looks.looks.isEmpty ? [] : [.looks(looks.looks)]) + looks.themes.synced.map { .theme($0) }
            // A font whose file has not come yet is still one: its record stays, sent without a file, which leaves
            // iCloud's alone.
            + looks.fonts.syncing.map { .font($0) }
    }

    func file(for item: SyncedItem) -> URL? {
        guard case .font(let font) = item, let fonts = looks?.fonts, fonts.has(font) else { return nil }
        return fonts.url(font)
    }

    func received(file: URL, for name: String, in zone: SyncZone) {
        guard zone == .personal, name.hasPrefix("font-") else { return }
        looks?.fonts.received(file: file, hash: String(name.dropFirst(5)))
    }

    /// Fetches the files of fonts whose records came without them, one at a time, once per run each.
    private func fetchMissingFonts() {
        guard let cloud, let fonts = looks?.fonts else { return }
        let wanted = fonts.missing.filter { !fontsAsked.contains($0.hash) }
        guard !wanted.isEmpty else { return }
        fontsAsked.formUnion(wanted.map(\.hash))
        Task {
            for font in wanted {
                if let data = await cloud.fetchFile(SyncedItem.font(font).name) { fonts.store(data, hash: font.hash) }
            }
        }
    }

    func receive(changed: [SyncedItem], removed: [SyncedItem], in zone: SyncZone) {
        if let group = zone.teamGroup {
            receiveTeam(group, owner: Self.owner(of: zone), changed: changed, removed: removed)
        } else if zone == .personal {
            receive(changed: changed, removed: removed)
        }
    }

    func zoneGone(_ zone: SyncZone) {
        guard let group = zone.teamGroup else { return }
        connect.teamGone(group, owner: Self.owner(of: zone))
    }

    func everythingRead() {
        connect.teamsKnown()
        connect.devicesRead()
        fetchMissingFonts()
    }

    func shareChanged(_ share: TeamShare, in zone: SyncZone) {
        guard let group = zone.teamGroup else { return }
        connect.teamShared(group, owner: Self.owner(of: zone), share: share)
        publishOwnKeys()
    }

    /// A team's zone holds its group and hosts only; anything else there is not taken.
    private func receiveTeam(_ group: UUID, owner: String, changed: [SyncedItem], removed: [SyncedItem]) {
        var hosts: [SavedHost] = [], groups: [HostGroup] = [], removedHosts: [UUID] = [], removedGroups: [UUID] = []
        var keys: [TeamMemberKey] = [], removedKeys: [String] = []
        for item in changed {
            switch item {
            case .host(let host): hosts.append(host)
            case .group(let changed): groups.append(changed)
            case .memberKey(let key): keys.append(key)
            default: break
            }
        }
        for item in removed {
            switch item {
            case .host(let host): removedHosts.append(host.id)
            case .group(let gone): removedGroups.append(gone.id)
            case .memberKey(let key): removedKeys.append(key.deviceID)
            default: break
            }
        }
        connect.receiveTeam(group, owner: owner, hosts: hosts, removing: removedHosts, groups: groups,
                            removingGroups: removedGroups, memberKeys: keys, removingMemberKeys: removedKeys)
        publishOwnKeys()
    }

    /// Puts this device's key in each team it may change and does not own (07-TEAMS.md §1), or brings it up to date
    /// there — its name, or a key made anew; a team it may only view gets none, which it could not write. Its keys
    /// published under an id it had before go: the same device, installed again by a build that kept its id in the
    /// defaults (Identity's DeviceID), would be offered twice.
    func publishOwnKeys() {
        guard let identity = session.identity else { return }
        let key = "\(identity.algorithm) \(identity.keyBlob)"
        let listing = session.listingIdentity.map { "\($0.algorithm) \($0.keyBlob)" } ?? ""
        for (group, team) in connect.book.teams where !team.isMine && team.canEdit {
            for former in team.memberKeys where former.deviceID != TerminalSession.deviceID
                && (former.key == key || (!listing.isEmpty && former.listingKey == listing)) {
                connect.setMemberKey(nil, deviceID: former.deviceID, in: group)
            }
            let own = team.memberKeys.first { $0.deviceID == TerminalSession.deviceID }
            guard own?.key != key || own?.listingKey != listing || own?.deviceName != TerminalSession.deviceName
            else { continue }
            connect.setMemberKey(TeamMemberKey(deviceID: TerminalSession.deviceID, deviceName: TerminalSession.deviceName,
                                               key: key, listingKey: listing), in: group)
        }
    }

    /// Changes in the user's own zone.
    private func receive(changed: [SyncedItem], removed: [SyncedItem]) {
        var hosts: [SavedHost] = []
        var removedHosts: [UUID] = []
        var groups: [HostGroup] = []
        var removedGroups: [UUID] = []
        var choices: [String: KeepChoice?] = [:]
        var toTrust: [TrustedKey] = []
        var forget: [TrustedKey] = []
        var trusted: [TrustedKey: KeyTrust] = [:]
        var changedSnippets: [Snippet] = []
        var removedSnippets: [UUID] = []
        var changedTriggers: [Trigger] = []
        var removedTriggers: [String] = []
        var forwards: [SavedForward] = []
        var removedForwards: [UUID] = []
        var favourites: [SavedFavourite] = []
        var removedFavourites: [UUID] = []
        var devices: [UserDevice] = []
        var removedDevices: [String] = []
        var approvals: [DeviceApproval] = [], removedApprovals: [DeviceApproval] = []
        var revoked: [RevokedKey] = [], removedRevoked: [RevokedKey] = []
        var clouds: [CloudInventory] = []
        var removedClouds: [UUID] = []
        var rules: PushRules?, removedRules = false
        var pushKeys: [PushHostKey] = [], removedPushKeys: [String] = []
        var syncedLooks: Looks?
        var themes: [SyncedTheme] = [], removedThemes: [String] = []
        var fonts: [SyncedFont] = [], removedFonts: [String] = []
        for item in changed {
            switch item {
            case .host(let host): hosts.append(host)
            case .group(let group): groups.append(group)
            case .keepShells(let host, let choice): choices[host] = choice
            case .hostKey(let key, let when):
                toTrust.append(key)
                if let when { trusted[key] = when }
            case .snippet(let snippet): changedSnippets.append(snippet)
            case .trigger(let trigger): changedTriggers.append(trigger)
            case .forward(let forward): forwards.append(forward)
            case .favourite(let favourite): favourites.append(favourite)
            case .device(let device): devices.append(device)
            case .approval(let approval): approvals.append(approval)
            case .revokedKey(let key): revoked.append(key)
            case .cloud(let cloud): clouds.append(cloud)
            case .memberKey: break   // a team's, never in the user's own zone
            case .pushRules(let changed): rules = changed
            case .pushHostKey(let key): pushKeys.append(key)
            case .looks(let changed): syncedLooks = changed
            case .theme(let theme): themes.append(theme)
            case .font(let font): fonts.append(font)
            }
        }
        for item in removed {
            switch item {
            case .host(let host): removedHosts.append(host.id)
            case .group(let group): removedGroups.append(group.id)
            case .keepShells(let host, _): choices[host] = .some(nil)
            case .hostKey(let key, _): forget.append(key)
            case .snippet(let snippet): removedSnippets.append(snippet.id)
            case .trigger(let trigger): removedTriggers.append(trigger.id)
            case .forward(let forward): removedForwards.append(forward.id)
            case .favourite(let favourite): removedFavourites.append(favourite.id)
            case .device(let device): removedDevices.append(device.deviceID)
            case .approval(let approval): removedApprovals.append(approval)
            case .revokedKey(let key): removedRevoked.append(key)
            case .cloud(let cloud): removedClouds.append(cloud.id)
            case .memberKey: break
            case .pushRules: removedRules = true
            case .pushHostKey(let key): removedPushKeys.append(key.keyID)
            case .looks: break   // the looks are never removed; one removed by hand is set again from here
            case .theme(let theme): removedThemes.append(theme.id)
            case .font(let font): removedFonts.append(font.hash)
            }
        }
        if let looks {
            if !themes.isEmpty || !removedThemes.isEmpty { looks.themes.receive(themes, removing: removedThemes) }
            if !fonts.isEmpty || !removedFonts.isEmpty {
                looks.fonts.receive(fonts, removing: removedFonts)
                fetchMissingFonts()
            }
            // Set without telling sync again: what came is what iCloud has (a merge goes back by itself).
            if let syncedLooks {
                let tell = looks.onLooksChange
                looks.onLooksChange = {}
                looks.looks = syncedLooks
                looks.onLooksChange = tell
            }
        }
        if !changedTriggers.isEmpty || !removedTriggers.isEmpty {
            triggers.receive(changedTriggers, removing: removedTriggers)
        }
        if !changedSnippets.isEmpty || !removedSnippets.isEmpty {
            snippets.receive(changedSnippets, removing: removedSnippets)
        }
        if !trusted.isEmpty {
            trust.merge(trusted) { here, _ in here }
            saveTrust()
        }
        if !hosts.isEmpty || !removedHosts.isEmpty || !groups.isEmpty || !removedGroups.isEmpty || !choices.isEmpty
            || !forwards.isEmpty || !removedForwards.isEmpty || !favourites.isEmpty || !removedFavourites.isEmpty {
            connect.receive(hosts: hosts, removing: removedHosts, groups: groups, removingGroups: removedGroups,
                            choices: choices, forwards: forwards, removingForwards: removedForwards,
                            favourites: favourites, removingFavourites: removedFavourites)
        }
        if !clouds.isEmpty || !removedClouds.isEmpty {
            connect.receive(clouds: clouds, removing: removedClouds)
        }
        if !devices.isEmpty || !removedDevices.isEmpty || !approvals.isEmpty || !removedApprovals.isEmpty
            || !revoked.isEmpty || !removedRevoked.isEmpty {
            connect.receive(devices: devices, removing: removedDevices, approvals: approvals,
                            removingApprovals: removedApprovals, revoked: revoked, removingRevoked: removedRevoked)
        }
        if rules != nil || removedRules || !pushKeys.isEmpty || !removedPushKeys.isEmpty {
            connect.receive(pushRules: rules, removingRules: removedRules, pushHostKeys: pushKeys,
                            removingHostKeys: removedPushKeys)
        }
        if !toTrust.isEmpty {
            let id = takeRequest(trust: toTrust, forget: [])
            session.trustHostKeys(toTrust.map { key in SCTrustedHostKey.with { $0.host = key.host; $0.key = key.key } },
                                  request: id)
        }
        for key in forget {
            session.forgetHostKey(key.host, key: key.key, request: takeRequest(trust: [], forget: [key]))
        }
    }

    // MARK: When keys were trusted

    /// Keys that appeared in the core's list now and were not asked for by another device: trusted here, now. Keys no
    /// longer trusted lose theirs.
    private func noteTrust(new: Set<TrustedKey>) {
        var changed = false
        for key in new where trust[key] == nil {
            trust[key] = KeyTrust(trusted: .now, device: TerminalSession.deviceName)
            changed = true
        }
        let current = Set(trustedKeys)
        for key in trust.keys where !current.contains(key) {
            trust[key] = nil
            changed = true
        }
        if changed { saveTrust() }
    }

    private struct TrustEntry: Codable {
        var key: TrustedKey
        var trust: KeyTrust
    }

    private static func loadTrust(_ url: URL) -> [TrustedKey: KeyTrust] {
        guard let data = try? Data(contentsOf: url),
              let entries = try? JSONDecoder().decode([TrustEntry].self, from: data) else { return [:] }
        return Dictionary(entries.map { ($0.key, $0.trust) }, uniquingKeysWith: { first, _ in first })
    }

    private func saveTrust() {
        let entries = trust.map { TrustEntry(key: $0.key, trust: $0.value) }.sorted { ($0.key.host, $0.key.key) < ($1.key.host, $1.key.key) }
        do {
            try JSONEncoder().encode(entries).write(to: trustFile, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: trustFile.path)
        } catch {
            NSLog("sdTerm: when keys were trusted could not be saved: %@", String(describing: error))
        }
    }

    private func takeRequest(trust: [TrustedKey], forget: [TrustedKey]) -> UInt64 {
        let id = nextRequest
        nextRequest += 1
        requests[id] = (trust, forget)
        return id
    }

    // MARK: Entitlement

    /// Whether this build is signed with the iCloud container (see the header).
    static let isEntitled: Bool = {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(kCFAllocatorDefault),
              let value = SecTaskCopyValueForEntitlement(task, "com.apple.developer.icloud-container-identifiers" as CFString,
                                                         nil)
        else { return false }
        return (value as? [String])?.contains(containerID) ?? false
        #else
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision") else {
            return true   // the App Store's or TestFlight's signature, which always has it
        }
        return profileContainers(url).contains(containerID)
        #endif
    }()

    /// The iCloud containers a provisioning profile grants: its property list sits as text inside the signed file.
    static func profileContainers(_ url: URL) -> [String] {
        guard let data = try? Data(contentsOf: url),
              let start = data.range(of: Data("<?xml".utf8)),
              let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let plist = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound],
                                                                      format: nil) as? [String: Any],
              let entitlements = plist["Entitlements"] as? [String: Any]
        else { return [] }
        return entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] ?? []
    }
}
