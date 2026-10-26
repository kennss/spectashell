//
//  @file        TeamsTests.swift
//  @description Groups shared with a team, as the book keeps them (Teams.swift, Docs/DESIGN.md §6.9): which groups are
//               a team's, who owns each and what this user may change, kept in the book's file; a host removed
//               elsewhere leaves its forwards and favourites, which a host that moved into a team's zone must not take
//               along; a team that ended takes its group and hosts off this device, and nothing of the user's own; and
//               its members' device keys — offered to let in only when iCloud says someone in the team published them,
//               named in the line put on a host, and none of them this device's own.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-26
//  @lastUpdated 2026-10-26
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
        #expect(GroupTeam.line(offered[0].key, person: robin, team: "GPU Lab")
                == "ecdsa-sha2-nistp256 AAAAE2VjZHNh SpectaShell team GPU Lab: Robin Lee on Robin's iPad")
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
}
