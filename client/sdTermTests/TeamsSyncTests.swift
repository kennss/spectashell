//
//  @file        TeamsSyncTests.swift
//  @description A group shared with a team, as the app syncs it (AppSync, ConnectModel, Docs/design/07-TEAMS.md §1),
//               without iCloud: the group and its hosts are its team's zone's items and nothing else is; a team shared
//               with this user comes with its zone's records, takes only a group and hosts from there, and leaves with
//               its zone; a group moving into a team's zone is heard of by the user's other devices in either order —
//               its hosts' forwards and the snippets that name them stay; a team ended comes back as the user's own;
//               whoever it is shared with to view only changes nothing; a group someone else shares is not theirs to
//               delete; its line names the people invited who have not accepted by where they were invited; and its
//               owner is warned while its link is open to anyone; its members' device keys are its zone's items; and
//               the core is told the hosts of teams someone else shares, not whole until iCloud was read or nothing
//               syncs; and a team's page or Who May Log In… asks for its zone to be read now, a group of no team's for
//               nothing.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-12-13
//

import CloudKit
import Foundation
import Hosts
import Snippets
import Sync
import Testing
import Triggers
@testable import sdTerm

@MainActor
struct TeamsSyncTests {
    /// The app's models, in files of their own, with no iCloud.
    @MainActor private final class App {
        let folder: URL
        let connect: ConnectModel
        let snippets: SnippetsModel
        let session = TerminalSession()
        let sync: AppSync

        init() {
            folder = FileManager.default.temporaryDirectory.appendingPathComponent("teams-\(UUID().uuidString)")
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            connect = ConnectModel(store: HostBookStore(url: folder.appendingPathComponent("hosts.json")))
            snippets = SnippetsModel(store: SnippetBookStore(url: folder.appendingPathComponent("snippets.json")))
            let triggers = TriggersModel(store: TriggerBookStore(url: folder.appendingPathComponent("triggers.json")),
                                         session: session)
            sync = AppSync(connect: connect, snippets: snippets, triggers: triggers, session: session, folder: folder,
                           allowed: false)
            connect.onHostsRemoved = { [snippets] ids in for id in ids { snippets.forgetHost(.saved(id)) } }
        }

        deinit { try? FileManager.default.removeItem(at: folder) }
    }

    private static let day = Date(timeIntervalSince1970: 1_700_000_000)

    /// A book with the group GPU Lab (gpu, its forward) and Home (nas), and a snippet for gpu.
    private func app() -> (App, lab: HostGroup, gpu: SavedHost, nas: SavedHost) {
        let app = App()
        let lab = HostGroup(name: "GPU Lab"), home = HostGroup(name: "Home")
        app.connect.save(lab)
        app.connect.save(home)
        var gpu = SavedHost(address: "gpu"), nas = SavedHost(address: "nas")
        gpu.groupID = lab.id
        nas.groupID = home.id
        app.connect.save(gpu)
        app.connect.save(nas)
        app.connect.save(SavedForward(hostID: gpu.id, remotePort: 8188))
        app.snippets.save(Snippet(name: "smi", text: "nvidia-smi", hosts: [.saved(gpu.id)]))
        return (app, lab, app.connect.book[gpu.id]!, app.connect.book[nas.id]!)
    }

    private func names(_ items: [SyncedItem]) -> Set<String> { Set(items.map(\.name)) }

    @Test func aSharedGroupAndItsHostsAreItsTeamsAndNothingElse() {
        let (app, lab, gpu, nas) = app()
        #expect(app.sync.syncedZones == [.personal])
        app.connect.shareGroup(lab.id)
        let zone = SyncZone.team(lab.id)
        #expect(app.sync.syncedZones == [.personal, zone])
        #expect(names(app.sync.syncedItems(in: zone)) == [SyncedItem.group(lab).name, SyncedItem.host(gpu).name])
        let personal = names(app.sync.syncedItems(in: .personal))
        #expect(!personal.contains(SyncedItem.host(gpu).name) && !personal.contains(SyncedItem.group(lab).name))
        #expect(personal.contains(SyncedItem.host(nas).name))
        // Its hosts' forwards and the snippets that name them stay the user's own.
        #expect(personal.contains { $0.hasPrefix("forward-") } && personal.contains { $0.hasPrefix("snippet-") })
        // Another user's team with the same name is not this one.
        #expect(app.sync.syncedItems(in: .team(lab.id, owner: "_0a1b")).isEmpty)
    }

    /// A team about to be acted on is read from iCloud now: a teammate's change reached the running Mac 4 min 12 s late,
    /// its push held by APNs (2026-10-27). A group that is no team's, or none, asks for nothing.
    @Test func aTeamLookedAtIsAskedToBeReadNow() {
        let (app, lab, _, _) = app()
        var asked: [UUID] = []
        app.connect.onTeamLooked = { asked.append($0) }
        app.connect.lookedAtTeam(lab.id)
        app.connect.lookedAtTeam(nil)
        #expect(asked.isEmpty, "not a team's yet")
        app.connect.shareGroup(lab.id)
        app.connect.lookedAtTeam(lab.id)
        #expect(asked == [lab.id])
    }

    @Test func aTeamSharedWithThisUserComesAndGoesWithItsZone() {
        let app = App()
        let zone = SyncZone.team(UUID(), owner: "_0a1b")
        let group = HostGroup(id: zone.teamGroup!, name: "Kennt's Lab", created: Self.day, modified: Self.day)
        var gpu = SavedHost(address: "gpu", created: Self.day, modified: Self.day)
        gpu.groupID = group.id
        app.sync.receive(changed: [.group(group), .host(gpu),
                                   .snippet(Snippet(name: "not a team's", text: "ls"))], removed: [], in: zone)
        #expect(app.connect.book.teams[group.id]?.owner == "_0a1b")
        #expect(app.connect.book.group(group.id) != nil && app.connect.book[gpu.id] != nil)
        #expect(app.snippets.book.snippets.isEmpty, "a team's zone holds a group and hosts only")
        #expect(app.sync.syncedZones == [.personal, zone])
        #expect(names(app.sync.syncedItems(in: zone)) == [SyncedItem.group(group).name, SyncedItem.host(gpu).name])
        #expect(!app.sync.syncedItems(in: .personal).contains { $0.name.hasPrefix("host-") || $0.name.hasPrefix("group-") })

        app.sync.shareChanged(TeamShare(role: .viewer, people: [.init(name: "Kennt Kim", role: .owner, accepted: true)]),
                              in: zone)
        #expect(app.connect.book.teams[group.id]?.share?.role == .viewer)
        #expect(teamLine(app.connect.book.teams[group.id]) == "Kennt Kim's team · view only")

        app.sync.zoneGone(zone)
        #expect(app.connect.book.teams.isEmpty && app.connect.book.groups.isEmpty && app.connect.book.hosts.isEmpty)
    }

    /// The user's other device hears a group moving into its team's zone as a deletion in the user's own zone and
    /// records in the team's: whichever comes first, the hosts end up the team's, their forwards and snippets kept.
    @Test func aGroupMovingIntoItsTeamIsHeardInEitherOrder() {
        for deletionFirst in [true, false] {
            let (app, lab, gpu, _) = app()
            let zone = SyncZone.team(lab.id)
            let deletion = { app.sync.receive(changed: [], removed: [.group(lab), .host(gpu)], in: .personal) }
            let arrival = { app.sync.receive(changed: [.group(lab), .host(gpu)], removed: [], in: zone) }
            if deletionFirst {
                deletion()
                arrival()
            } else {
                arrival()
                deletion()
            }
            #expect(app.connect.book.teams[lab.id]?.isMine == true, "deletion first: \(deletionFirst)")
            #expect(app.connect.book[gpu.id]?.groupID == lab.id && app.connect.book.group(lab.id) != nil,
                    "deletion first: \(deletionFirst)")
            #expect(app.connect.book.forwards(of: gpu.id).count == 1)
            #expect(app.snippets.book.snippets.first?.hosts == [.saved(gpu.id)])
        }
    }

    @Test func aTeamEndedComesBackAsTheUsersOwn() {
        for zoneGoneFirst in [true, false] {
            let (app, lab, gpu, _) = app()
            app.connect.shareGroup(lab.id)
            let back = { app.sync.receive(changed: [.group(lab), .host(gpu)], removed: [], in: .personal) }
            if zoneGoneFirst {
                app.sync.zoneGone(.team(lab.id))
                back()
            } else {
                back()
                app.sync.zoneGone(.team(lab.id))
            }
            #expect(app.connect.book.teams.isEmpty, "zone gone first: \(zoneGoneFirst)")
            #expect(app.connect.book[gpu.id]?.groupID == lab.id && app.connect.book.group(lab.id) != nil)
            #expect(app.connect.book.forwards(of: gpu.id).count == 1)
            #expect(app.sync.syncedZones == [.personal])
        }
    }

    @Test func aViewerChangesNothingAndNoOneDeletesAnothersTeam() {
        let app = App()
        let zone = SyncZone.team(UUID(), owner: "_0a1b")
        let group = HostGroup(id: zone.teamGroup!, name: "Kennt's Lab")
        var gpu = SavedHost(address: "gpu")
        gpu.groupID = group.id
        app.sync.receive(changed: [.group(group), .host(gpu)], removed: [], in: zone)
        app.sync.shareChanged(TeamShare(role: .viewer, people: []), in: zone)

        var renamed = gpu
        renamed.label = "mine now"
        app.connect.save(renamed)
        app.connect.remove(gpu.id)
        var mine = SavedHost(address: "nas")
        mine.groupID = group.id
        app.connect.save(mine)
        #expect(app.connect.book.hosts.map(\.address) == ["gpu"] && app.connect.book[gpu.id]?.label == "")

        // An editor changes its hosts, but deletes no team's group but their own.
        app.sync.shareChanged(TeamShare(role: .editor, people: []), in: zone)
        app.connect.save(renamed)
        #expect(app.connect.book[gpu.id]?.label == "mine now")
        app.connect.removeGroup(group.id)
        #expect(app.connect.book.group(group.id) != nil && app.connect.book.teams[group.id] != nil)
    }

    /// Someone invited who has not accepted has no name iCloud gives: they are named by where they were invited, and
    /// said to be invited (2026-10-26: the Mac said "Shared with someone, " and the name of the one who had accepted).
    @Test func theLineNamesThePeopleInvitedByWhereTheyWereInvited() {
        let share = TeamShare(role: .owner, people: [
            .init(name: "Kennt Kim", role: .owner, accepted: true),
            .init(name: "", contact: "robin@example.com", role: .editor, accepted: false),
            .init(name: "Robin Lee", role: .editor, accepted: true),
            .init(name: "", role: .viewer, accepted: false)])
        #expect(teamLine(GroupTeam(share: share)) == "Shared with robin@example.com (invited), Robin Lee, someone (invited)")
        #expect(teamLine(GroupTeam(share: TeamShare(role: .owner, people: []))) == "Shared · no one has joined yet")
        // To a member: the owner by name, else by where they can be reached, else a team's.
        func line(_ owner: TeamShare.Person) -> String? {
            teamLine(GroupTeam(owner: "_kennt", share: TeamShare(role: .editor, people: [owner])))
        }
        #expect(line(.init(name: "Yongsoo Kim", contact: "kennt@example.com", role: .owner, accepted: true)) == "Yongsoo Kim's team")
        #expect(line(.init(name: "", contact: "kennt@example.com", role: .owner, accepted: true)) == "kennt@example.com's team")
        #expect(line(.init(name: "", role: .owner, accepted: true)) == "A team")
    }

    /// The system's Copy Link offers to open a team's link to anyone (2026-10-26, on the Mac): its owner is warned while
    /// it is open; the people it is shared with are not, the choice being the owner's.
    @Test func theOwnerIsWarnedWhileATeamsLinkIsOpenToAnyone() throws {
        var team = GroupTeam(share: TeamShare(role: .owner, people: [], openLink: true))
        #expect(teamWarning(team)?.hasPrefix("Anyone with the link can join this group") == true)
        team.share?.openLink = false
        #expect(teamWarning(team) == nil)
        #expect(teamWarning(GroupTeam(owner: "_0a1b", share: TeamShare(role: .editor, people: [], openLink: true))) == nil)
        // A share kept before this was read reads as invited only.
        let old = try JSONDecoder().decode(TeamShare.self, from: Data(#"{"role":"owner","people":[]}"#.utf8))
        #expect(!old.openLink)
    }

    /// A team's members' device keys come and go with its zone, and stay out of the user's own.
    @Test func membersKeysAreTheTeamsItems() {
        let app = App()
        let zone = SyncZone.team(UUID(), owner: "_0a1b")
        let group = HostGroup(id: zone.teamGroup!, name: "Kennt's Lab")
        let robin = TeamMemberKey(deviceID: "robin-ipad", deviceName: "Robin's iPad", key: "ecdsa-sha2-nistp256 AAAA",
                                  publisher: "_robin")
        app.sync.receive(changed: [.group(group), .memberKey(robin)], removed: [], in: zone)
        #expect(app.connect.book.teams[group.id]?.memberKeys == [robin])
        #expect(app.connect.book.teams[group.id]?.memberKeys.first?.publisher == "_robin")
        #expect(names(app.sync.syncedItems(in: zone)).contains(SyncedItem.memberKey(robin).name))
        #expect(!app.sync.syncedItems(in: .personal).contains { $0.name.hasPrefix("member-") })
        app.sync.receive(changed: [], removed: [.memberKey(robin)], in: zone)
        #expect(app.connect.book.teams[group.id]?.memberKeys.isEmpty == true)
        // In the user's own zone a member's key is no one's: not taken.
        app.sync.receive(changed: [.memberKey(robin)], removed: [], in: .personal)
        #expect(app.connect.book.teams[group.id]?.memberKeys.isEmpty == true)
    }

    @Test func deletingAGroupThisUserSharedEndsItsTeam() {
        let (app, lab, gpu, _) = app()
        app.connect.shareGroup(lab.id)
        var ended: [UUID] = []
        app.connect.onTeamEnded = { ended.append($0) }
        app.connect.removeGroup(lab.id)
        #expect(ended == [lab.id] && app.connect.book.teams.isEmpty)
        #expect(app.connect.book[gpu.id]?.groupID == nil, "its hosts stay the user's own")
        #expect(names(app.sync.syncedItems(in: .personal)).contains(SyncedItem.host(app.connect.book[gpu.id]!).name))
    }

    /// The core is told the hosts of teams someone else shares — the team's own address, not the user's — and that the
    /// list is not whole until iCloud was read in the run (AppSync.everythingRead), or at once when nothing syncs; it is
    /// told again when the list changes, and not when nothing did.
    @Test func theCoreIsToldTheTeamsHostsAndWhenTheListIsWhole() {
        let (app, lab, gpu, _) = app()
        var told: [(hosts: [String], whole: Bool)] = []
        app.connect.shareTeamHosts(known: false) { hosts, whole in told.append((hosts.map(\.host), whole)) }
        #expect(told.count == 1 && told[0].hosts.isEmpty && !told[0].whole)
        #expect(app.sync.keysWaitForICloud == false)  // this test's AppSync has no iCloud

        // Someone else's team: its host goes to the core; the user's own team's would not.
        app.connect.receiveTeam(lab.id, owner: "_robin", hosts: [gpu], removing: [], groups: [lab], removingGroups: [])
        #expect(told.last?.hosts == [gpu.address] && told.last?.whole == false)
        let before = told.count
        app.connect.save(SavedHost(address: "elsewhere"))
        #expect(told.count == before)

        app.sync.everythingRead()
        #expect(told.last?.hosts == [gpu.address] && told.last?.whole == true && app.connect.teamHostsKnown)
        app.sync.everythingRead()
        #expect(told.count == before + 1)

        // Nothing syncs: whole from the start.
        let other = App()
        var whole: [Bool] = []
        other.connect.shareTeamHosts(known: true) { _, known in whole.append(known) }
        #expect(whole == [true])
    }
}
