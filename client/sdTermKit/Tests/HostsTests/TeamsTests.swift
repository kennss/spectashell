//
//  @file        TeamsTests.swift
//  @description Groups shared with a team, as the book keeps them (Teams.swift, Docs/design/07-TEAMS.md §1): which
//               groups are a team's, who owns each and what this user may change, kept in the book's file; a host
//               removed elsewhere leaves its forwards and favourites, which a host that moved into a team's zone must
//               not take along; a team that ended takes its group and hosts off this device, and nothing of the user's
//               own; and its members' device keys — offered to let in only when iCloud says someone in the team
//               published them, named and tagged in the line put on a host, and none of them this device's own; and
//               what saving Who May Log In… does, from the lines the host holds: a member let in gets both their keys,
//               one let out loses every line; a device replaced or a key made anew leaves no line behind; a key there
//               in another line is left; a member no longer in the team is let out unless kept; a name never forges a
//               tag; each change is listed with its key's fingerprint, as OpenSSH prints it; and a team's owner,
//               unnamed in the share a member reads, is named from what iCloud says of them, and stays named.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-12-13
//

import Foundation
import Testing
@testable import Hosts

struct TeamsTests {
    @Test func whoMayChangeATeamsGroupAndHosts() {
        var book = HostBook()
        let lab = HostGroup(name: "GPU Lab")
        book.add(lab)
        var gpu = SavedHost(address: "gpu")
        gpu.groupID = lab.id
        book.add(gpu)
        #expect(book.canEdit(gpu) && book.team(of: gpu) == nil)

        book.setTeam(GroupTeam(), for: lab.id)
        #expect(book.team(of: gpu)?.isMine == true && book.canEdit(gpu), "the owner")
        book.setTeam(GroupTeam(owner: "_0a1b", share: TeamShare(role: .viewer, people: [])), for: lab.id)
        #expect(!book.canEdit(gpu) && !book.canEdit(group: lab.id), "shared to view only")
        book.setTeam(GroupTeam(owner: "_0a1b", share: TeamShare(role: .editor, people: [])), for: lab.id)
        #expect(book.canEdit(gpu))
        book.setTeam(GroupTeam(owner: "_0a1b"), for: lab.id)
        #expect(!book.canEdit(gpu), "not known yet: changes nothing until its share says")
    }

    @Test func aTeamIsKeptInTheBooksFile() throws {
        var book = HostBook()
        let lab = HostGroup(name: "GPU Lab")
        book.add(lab)
        book.setTeam(GroupTeam(owner: "_0a1b", share: TeamShare(role: .editor, people: [
            .init(name: "Kennt Kim", role: .owner, accepted: true), .init(name: "Robin", role: .editor, accepted: true)])),
                     for: lab.id)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try HostBookStore(url: url).save(book)
        #expect(HostBookStore(url: url).load() == book)
        // A book saved before teams reads with none.
        let old = try JSONDecoder().decode(HostBook.self, from: Data(#"{"hosts":[]}"#.utf8))
        #expect(old.teams.isEmpty)
    }

    @Test func aHostRemovedElsewhereLeavesItsForwardsAndFavourites() {
        var book = HostBook()
        let gpu = SavedHost(address: "gpu")
        book.add(gpu)
        book.add(SavedForward(hostID: gpu.id, remotePort: 8188))
        book.add(SavedFavourite(hostID: gpu.id, path: "/data"))
        book.receiveRemoval(gpu.id)
        #expect(book.hosts.isEmpty && book.forwards.count == 1 && book.favourites.count == 1)
        // Removed here, a host takes them with it, and their removals sync of their own.
        book.add(gpu)
        book.remove(gpu.id)
        #expect(book.forwards.isEmpty && book.favourites.isEmpty)
    }

    @Test func aTeamThatEndedTakesItsGroupAndHostsAndNothingElse() {
        var book = HostBook()
        let lab = HostGroup(name: "GPU Lab"), home = HostGroup(name: "Home")
        book.add(lab)
        book.add(home)
        var gpu = SavedHost(address: "gpu"), nas = SavedHost(address: "nas"), mac = SavedHost(address: "mac")
        gpu.groupID = lab.id
        nas.groupID = home.id
        for host in [gpu, nas, mac] { book.add(host) }
        book.add(SavedForward(hostID: gpu.id, remotePort: 8188))
        book.setTeam(GroupTeam(owner: "_0a1b"), for: lab.id)
        #expect(book.dropTeam(lab.id) == [gpu.id])
        #expect(book.hosts.map(\.address) == ["nas", "mac"] && book.groups.map(\.name) == ["Home"])
        #expect(book.teams.isEmpty && book.forwards.count == 1)
    }

    @Test func aMembersKeyIsOfferedOnlyWhenSomeoneInTheTeamPublishedIt() {
        let robin = TeamShare.Person(name: "Robin Lee", role: .editor, accepted: true, userID: "_robin")
        let share = TeamShare(role: .owner, people: [.init(name: "Kennt Kim", role: .owner, accepted: true,
                                                           userID: "__defaultOwner__"), robin])
        let key = "ecdsa-sha2-nistp256 AAAAE2VjZHNh"
        var team = GroupTeam(share: share, memberKeys: [
            TeamMemberKey(deviceID: "robin-ipad", deviceName: "Robin's iPad", key: key, publisher: "_robin"),
            // Its record changed by someone else since: iCloud names no publisher.
            TeamMemberKey(deviceID: "robin-phone", deviceName: "Robin's iPhone", key: key, publisher: nil),
            // Published by someone no longer in the team.
            TeamMemberKey(deviceID: "mina-ipad", deviceName: "Mina's iPad", key: key, publisher: "_mina"),
            // This device's own.
            TeamMemberKey(deviceID: "this", deviceName: "Kennt's Mac", key: key, publisher: "__defaultOwner__")])
        let (offered, unoffered) = team.keysToLetIn(excluding: "this")
        #expect(offered.map(\.key.deviceID) == ["robin-ipad"] && offered.first?.person == robin)
        #expect(unoffered.map(\.deviceID) == ["robin-phone", "mina-ipad"])
        let lab0 = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
        #expect(GroupTeam.line(offered[0].key, person: robin, team: lab0, teamName: "GPU Lab")
                == "ecdsa-sha2-nistp256 AAAAE2VjZHNh SpectaShell team GPU Lab: Robin Lee on Robin's iPad "
                + "sdterm-team=00000000-0000-0000-0000-00000000000A sdterm-member=_robin sdterm-device=robin-ipad "
                + "sdterm-kind=login")
        #expect(offered[0].key.blob == "AAAAE2VjZHNh")

        // Who iCloud says published it is not part of what a device publishes.
        var published = team.memberKeys[0]
        published.publisher = nil
        #expect(published == team.memberKeys[0])

        // A key received again in its place, and one removed.
        var book = HostBook()
        let lab = HostGroup(name: "GPU Lab")
        book.add(lab)
        team.memberKeys = []
        book.setTeam(team, for: lab.id)
        book.receive(TeamMemberKey(deviceID: "b", deviceName: "B", key: key), deviceID: "b", in: lab.id)
        book.receive(TeamMemberKey(deviceID: "a", deviceName: "A", key: key), deviceID: "a", in: lab.id)
        book.receive(TeamMemberKey(deviceID: "a", deviceName: "A2", key: key), deviceID: "a", in: lab.id)
        #expect(book.teams[lab.id]?.memberKeys.map(\.deviceName) == ["A2", "B"])
        book.receive(nil, deviceID: "b", in: lab.id)
        #expect(book.teams[lab.id]?.memberKeys.map(\.deviceName) == ["A2"])
        // A team kept before members' keys reads with none.
        let old = try? JSONDecoder().decode(GroupTeam.self, from: Data(#"{"owner":"_x"}"#.utf8))
        #expect(old?.memberKeys.isEmpty == true && old?.owner == "_x")
    }

    // MARK: Who May Log In…

    static let team = UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!
    static let robin = TeamShare.Person(name: "Robin Lee", role: .editor, accepted: true, userID: "_robin")
    static let mina = TeamShare.Person(name: "Mina", role: .editor, accepted: true, userID: "_mina")
    static let f = TeamMemberKey(deviceID: "f", deviceName: "Robin's iPad", key: "ecdsa-sha2-nistp256 FKEY",
                                 listingKey: "ecdsa-sha2-nistp256 FLIST", publisher: "_robin")
    static let m = TeamMemberKey(deviceID: "m", deviceName: "Mina's iPad", key: "ecdsa-sha2-nistp256 MKEY",
                                 listingKey: "ecdsa-sha2-nistp256 MLIST", publisher: "_mina")

    /// A tagged line as the host reads it back.
    static func on(_ member: String, _ device: String, _ kind: String, _ blob: String, _ comment: String = "")
        -> HostLine {
        HostLine(member: member, device: device, kind: kind, blob: blob, comment: comment)
    }

    static func plan(_ offered: [(key: TeamMemberKey, person: TeamShare.Person)], _ tagged: [HostLine],
                     present: Set<String>? = nil, wanted: Set<String>, keep: Set<String> = []) -> GroupTeam.LetIn {
        GroupTeam.letIn(offered, tagged: tagged, present: present ?? Set(tagged.map(\.blob)), wanted: wanted, keep: keep,
                        team: team, teamName: "GPU Lab")
    }

    /// Letting a member in puts on their key and their listing key, tagged; one let in before their listing key was
    /// published gets it at the next save; letting one out takes every line of theirs off, by member.
    @Test func lettingAMemberInPutsOnBothTheirKeys() {
        let offered = [(key: Self.f, person: Self.robin), (key: Self.m, person: Self.mina)]
        let minaOn = [Self.on("_mina", "m", "login", "MKEY"), Self.on("_mina", "m", "listing", "MLIST")]

        // Robin in, Mina out; Mina was on the host with both her keys.
        let plan = Self.plan(offered, minaOn, wanted: ["_robin/f"])
        let tags = "sdterm-team=\(Self.team.uuidString) sdterm-member=_robin sdterm-device=f"
        #expect(plan.add == ["ecdsa-sha2-nistp256 FKEY SpectaShell team GPU Lab: Robin Lee on Robin's iPad \(tags) sdterm-kind=login"])
        #expect(plan.addListing == [
            "ecdsa-sha2-nistp256 FLIST SpectaShell team GPU Lab: Robin Lee's listing on Robin's iPad \(tags) sdterm-kind=listing"])
        #expect(plan.removeMembers == ["_mina"] && plan.removeTagged.isEmpty)
        #expect(plan.changes.map(\.adds) == [true, true, false, false])

        // Robin let in before his listing key was there: it alone goes on.
        let catchUp = Self.plan(offered, [Self.on("_robin", "f", "login", "FKEY")], wanted: ["_robin/f"])
        #expect(catchUp.add.isEmpty && catchUp.addListing.count == 1 && catchUp.removeMembers.isEmpty
                && catchUp.removeTagged.isEmpty)
        // Nothing to do when the host holds what is wanted.
        let both = [Self.on("_robin", "f", "login", "FKEY"), Self.on("_robin", "f", "listing", "FLIST")]
        #expect(Self.plan(offered, both, wanted: ["_robin/f"]).isEmpty)
        #expect(GroupTeam.standing(of: Self.f, person: Self.robin, tagged: both, present: ["FKEY", "FLIST"]) == .on)
        // A device from before listing keys were published: its key alone.
        var old = Self.f
        old.listingKey = ""
        let plain = Self.plan([(key: old, person: Self.robin)], [], wanted: ["_robin/f"])
        #expect(plain.add.count == 1 && plain.addListing.isEmpty)
        let decoded = try? JSONDecoder().decode(TeamMemberKey.self, from: Data(
            #"{"deviceID":"f","deviceName":"F","key":"ecdsa-sha2-nistp256 K","modified":0}"#.utf8))
        #expect(decoded?.listingKey == "" && decoded?.listingBlob == "")
    }

    /// A member who replaced their device leaves no line of the old one: it is no device offered now, so it is listed
    /// apart and goes at the save, by its keys while the member keeps a device on the host, else by member.
    @Test func aDeviceReplacedLeavesNoOrphan() {
        let offered = [(key: Self.f, person: Self.robin)]
        let oldDevice = [Self.on("_robin", "old", "login", "OLDKEY", "SpectaShell team GPU Lab: Robin Lee on Robin's old iPad"),
                         Self.on("_robin", "old", "listing", "OLDLIST")]
        #expect(GroupTeam.otherLines(oldDevice, offered: offered) == [oldDevice])
        #expect(GroupTeam.standing(of: Self.f, person: Self.robin, tagged: oldDevice, present: ["OLDKEY", "OLDLIST"]) == .off)

        let replaced = Self.plan(offered, oldDevice, wanted: ["_robin/f"])
        #expect(replaced.add.count == 1 && replaced.addListing.count == 1)
        #expect(replaced.removeTagged == ["OLDKEY", "OLDLIST"] && replaced.removeMembers.isEmpty)
        #expect(replaced.changes.contains(GroupTeam.Change(adds: false, name: "Robin Lee on Robin's old iPad",
                                                            fingerprint: keyFingerprint("OLDKEY"))))
        // The new device not let in: every line of Robin's goes, by member.
        let out = Self.plan(offered, oldDevice, wanted: [])
        #expect(out.removeMembers == ["_robin"] && out.removeTagged.isEmpty && out.add.isEmpty)
        // Kept, it stays.
        #expect(Self.plan(offered, oldDevice, wanted: [], keep: ["_robin/old"]).isEmpty)
    }

    /// A device that made its key anew stands changed: saving puts its key now in place of the one there, and its old
    /// listing key too.
    @Test func aKeyMadeAnewIsReplaced() {
        let offered = [(key: Self.f, person: Self.robin)]
        let before = [Self.on("_robin", "f", "login", "STALEKEY"), Self.on("_robin", "f", "listing", "STALELIST")]
        #expect(GroupTeam.standing(of: Self.f, person: Self.robin, tagged: before, present: ["STALEKEY", "STALELIST"])
                == .changed)
        let plan = Self.plan(offered, before, wanted: ["_robin/f"])
        #expect(plan.add.count == 1 && plan.addListing.count == 1)
        #expect(plan.removeTagged == ["STALEKEY", "STALELIST"] && plan.removeMembers.isEmpty)
        // Let out instead: every line of his, by member.
        #expect(Self.plan(offered, before, wanted: []).removeMembers == ["_robin"])
    }

    /// A device whose key is on the host in a line not its own — put on by hand, or as someone else's — is left alone:
    /// adding it would change nothing (the host has the key), and taking it off is not the sheet's to do.
    @Test func aKeyThereInAnotherLineIsLeft() {
        let offered = [(key: Self.f, person: Self.robin)]
        #expect(GroupTeam.standing(of: Self.f, person: Self.robin, tagged: [], present: ["FKEY"]) == .elsewhere)
        #expect(Self.plan(offered, [], present: ["FKEY"], wanted: ["_robin/f"]).isEmpty)
        #expect(Self.plan(offered, [], present: ["FKEY"], wanted: []).isEmpty)
        // As Mina's device.
        let minas = [Self.on("_mina", "m", "login", "FKEY")]
        #expect(GroupTeam.standing(of: Self.f, person: Self.robin, tagged: minas, present: ["FKEY"]) == .elsewhere)
    }

    /// The lines of someone no longer in the team are listed apart and go unless kept; a key someone sent stays unless
    /// let go, and goes by its key, never by member (every sent key is the same member).
    @Test func someoneNoLongerInTheTeamIsLetOutUnlessKept() {
        let offered = [(key: Self.f, person: Self.robin)]
        let lines = [Self.on("_mina", "m", "login", "MKEY"), Self.on("_mina", "m", "listing", "MLIST"),
                     Self.on("sent", "FP1", "login", "SENT1"), Self.on("sent", "FP2", "login", "SENT2")]
        #expect(GroupTeam.otherLines(lines, offered: offered).map { $0.map(\.blob) } == [["MKEY", "MLIST"], ["SENT1"], ["SENT2"]])
        let plan = Self.plan(offered, lines, wanted: [], keep: ["sent/FP1"])
        #expect(plan.removeMembers == ["_mina"] && plan.removeTagged == ["SENT2"])
        #expect(Self.plan(offered, lines, wanted: [], keep: ["_mina/m", "sent/FP1", "sent/FP2"]).isEmpty)
    }

    /// A name is a member's own to choose: what in it reads as a tag is taken out, so the line's tags are only the app's.
    @Test func aNameNeverForgesATag() {
        let sly = TeamShare.Person(name: "Robin sdterm-member=_kennt", role: .editor, accepted: true, userID: "_robin")
        var key = Self.f
        key.deviceName = "iPad\nsdterm-team=OTHER"
        let line = GroupTeam.line(key, person: sly, team: Self.team, teamName: "GPU Lab")
        #expect(!line.contains("_kennt") && !line.contains("OTHER") && !line.contains("\n"))
        #expect(line.hasSuffix("sdterm-member=_robin sdterm-device=f sdterm-kind=login"))
        // A key whose record carries more than its type and blob: only those two go in the line.
        key.key = "ecdsa-sha2-nistp256 FKEY sdterm-member=_kennt"
        let keyed = GroupTeam.line(key, person: Self.robin, team: Self.team, teamName: "Lab")
        #expect(keyed.hasPrefix("ecdsa-sha2-nistp256 FKEY SpectaShell team Lab: Robin Lee on iPad sdterm-team=")
                && !keyed.contains("_kennt"))
        // A publisher or device that would not be one field is not offered.
        let spaced = TeamMemberKey(deviceID: "a b", deviceName: "X", key: "ecdsa-sha2-nistp256 K", publisher: "_robin")
        let team = GroupTeam(share: TeamShare(role: .owner, people: [Self.robin]), memberKeys: [spaced])
        #expect(team.keysToLetIn(excluding: "this").offered.isEmpty)
    }

    /// A key someone sent goes on tagged as sent, by its fingerprint; what is no public key is not taken.
    @Test func aKeySomeoneSentIsTaggedByItsFingerprint() {
        let pasted = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMijygOplzYKopBimFKXa2H6YleIng0iabRSFcLo3R2b mina@phone\n"
        // As `ssh-keygen -lf` prints it.
        #expect(keyFingerprint("AAAAC3NzaC1lZDI1NTE5AAAAIMijygOplzYKopBimFKXa2H6YleIng0iabRSFcLo3R2b")
                == "SHA256:0xaFNho8qGSicnIKWP0/axiOXmX9nIAQq7tZ+JeTiDc")
        #expect(GroupTeam.sentLine(pasted, team: Self.team, teamName: "GPU Lab")
                == "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMijygOplzYKopBimFKXa2H6YleIng0iabRSFcLo3R2b SpectaShell team "
                + "GPU Lab: mina@phone sdterm-team=\(Self.team.uuidString) sdterm-member=sent "
                + "sdterm-device=0xaFNho8qGSicnIKWP0/axiOXmX9nIAQq7tZ+JeTiDc sdterm-kind=login")
        #expect(GroupTeam.sentLine("hello there", team: Self.team, teamName: "GPU Lab") == nil)
        #expect(GroupTeam.sentLine("ssh-ed25519 !!!", team: Self.team, teamName: "GPU Lab") == nil)
        #expect(keyFingerprint("not base64!") == "")
    }

    /// A member reads the share with its owner unnamed — an empty name, no contact (a member's iPad, 2026-10-27) — and
    /// learns them from the share's metadata: the owner is named where the share said nothing, no one else is, and a
    /// name known before stays when the share is read again without it.
    @Test func aTeamsOwnerIsNamedFromWhatICloudSaysOfThem() {
        let owner = TeamShare.Person(name: "", contact: "", role: .owner, accepted: true, userID: "_kennt")
        let me = TeamShare.Person(name: "Robin Lee", contact: "robin@example.com", role: .editor, accepted: true,
                                  userID: "__defaultOwner__")
        let read = TeamShare(role: .editor, people: [owner, me])
        let named = read.namingOwner("Yongsoo Kim", contact: "kennt@example.com")
        #expect(named.people[0].name == "Yongsoo Kim" && named.people[0].contact == "kennt@example.com")
        #expect(named.people[1] == me)
        // A name the share gives is kept over the metadata's.
        let given = TeamShare(role: .editor, people: [TeamShare.Person(name: "Kennt", role: .owner, accepted: true,
                                                                       userID: "_kennt")])
        #expect(given.namingOwner("Yongsoo Kim", contact: "").people[0].name == "Kennt")
        // Read again, unnamed, the next launch: what was known stays.
        #expect(read.keepingNames(from: named) == named)
        // Nothing is taken from someone else, or from a person with no iCloud user.
        let stranger = TeamShare(role: .editor, people: [TeamShare.Person(name: "Mina", role: .owner, accepted: true,
                                                                          userID: "_mina")])
        #expect(read.keepingNames(from: stranger).people[0].name.isEmpty)
        let unknown = TeamShare(role: .editor, people: [TeamShare.Person(name: "", role: .viewer, accepted: false)])
        #expect(unknown.keepingNames(from: TeamShare(role: .editor, people: [
            TeamShare.Person(name: "Someone", role: .viewer, accepted: false)])).people[0].name.isEmpty)
        #expect(read.keepingNames(from: nil) == read)
    }
}
