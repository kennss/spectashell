//
//  @file        SavedHostTests.swift
//  @description Which saved host a connection goes to (ConnectModel.savedHost): by its address, user and port, and by
//               an alias of ~/.ssh/config that goes to the same machine — `ssh calidalab` is the book's CalidaLab at
//               203.0.113.10 — with the connection's own user and port before the alias'; and by a place as History
//               wrote it ("calidalab", "root@203.0.113.10:2222"); by another address of the same machine, seen to be
//               the machine the saved host is; a host saved with no user, which is this device's own user, getting the
//               user its first login was as; Known Hosts and Keys showing each thing once; and the Hosts search
//               finding a host by the way it is written to connect to.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-12-13
//

import Foundation
import Hosts
import SDCoreBridge
import Sync
import Testing
@testable import sdTerm

@MainActor
struct SavedHostTests {
    private func model() -> (ConnectModel, SavedHost) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        let connect = ConnectModel(store: HostBookStore(url: url))
        let host = SavedHost(label: "CalidaLab", address: "203.0.113.10", user: "root")
        connect.importHosts([host], into: nil)
        connect.configHosts = [SCConfigHost.with {
            $0.alias = "calidalab"
            $0.aliases = ["cl"]
            $0.hostName = "203.0.113.10"
            $0.user = "root"
        }]
        return (connect, host)
    }

    /// The Hosts search finds a saved host by its user@address, as typed to connect to it; "kennt@192.168.1.120" found
    /// none and offered to add the host again (2026-10-27).
    @Test func theSearchFindsAHostByTheWayItIsWrittenToConnectTo() {
        let (connect, host) = model()
        let gpu = SavedHost(label: "GPU Box LAN", address: "192.168.1.120", user: "kennt", port: 2222)
        connect.importHosts([gpu], into: nil)
        #expect(connect.hosts(matching: "kennt@192.168.1.120").map(\.id) == [gpu.id])
        #expect(connect.hosts(matching: "kennt@192.168").map(\.id) == [gpu.id], "as it is typed")
        #expect(connect.hosts(matching: "kennt@192.168.1.120:2222").map(\.id) == [gpu.id])
        #expect(connect.hosts(matching: " ROOT@203.0.113.10 ").map(\.id) == [host.id])
        #expect(connect.hosts(matching: "gpu box").map(\.id) == [gpu.id])
        #expect(connect.hosts(matching: "kennt@10.0.0.1").isEmpty)
        #expect(connect.hosts(matching: "").count == 2)
    }

    @Test func anAliasOfTheSSHConfigIsTheSavedHostItGoesTo() {
        let (connect, host) = model()
        #expect(connect.savedHost(SCDestination.with { $0.host = "203.0.113.10"; $0.user = "root" })?.id == host.id)
        #expect(connect.savedHost(SCDestination.with { $0.host = "calidalab" })?.id == host.id, "the alias goes there")
        #expect(connect.savedHost(SCDestination.with { $0.host = "cl" })?.id == host.id, "and its other names")
        #expect(connect.savedHost(SCDestination.with { $0.host = "calidalab"; $0.user = "deploy" }) == nil,
                "another user is another login")
        #expect(connect.savedHost(SCDestination.with { $0.host = "calidalab"; $0.port = 2222 }) == nil,
                "another port is another server")
        #expect(connect.savedHost(SCDestination.with { $0.host = "nas" }) == nil)
    }

    /// A shell opened on `destination`, its host seen to be machine `machine` (Opened), noted as the app notes it.
    private func opened(_ destination: SCDestination, machine: String, in connect: ConnectModel) {
        let handle = TerminalHandle(id: 1, destination: destination)
        handle.hostSystem = "Linux"
        handle.hostPlatform = "cloud"
        handle.hostOS = "ubuntu"
        handle.hostMachine = machine
        connect.noteSystem(of: handle)
    }

    /// The CalidaLab droplet by its Tailscale address: the machine it was seen to be is the saved host's (2026-10-25).
    @Test func theSameMachineByAnotherAddressIsTheSavedHostSeenToBeIt() {
        let (connect, host) = model()
        let saved = SCDestination.with { $0.host = "203.0.113.10"; $0.user = "root" }
        let tailscale = SCDestination.with { $0.host = "100.64.0.10"; $0.user = "root" }
        opened(tailscale, machine: "m-droplet", in: connect)
        #expect(connect.savedHost(tailscale) == nil, "the saved host not seen to be a machine yet")
        // The saved host connected to (here, or on another device and synced): it is the machine too.
        opened(saved, machine: "m-droplet", in: connect)
        #expect(connect.book[host.id]?.machine == "m-droplet")
        #expect(connect.savedHost(tailscale)?.id == host.id)
        let deploy = SCDestination.with { $0.host = "100.64.0.10"; $0.user = "deploy" }
        opened(deploy, machine: "m-droplet", in: connect)
        #expect(connect.savedHost(deploy) == nil, "another user is another login")
        let gpu = SCDestination.with { $0.host = "100.64.0.20"; $0.user = "root" }
        opened(gpu, machine: "m-gpu", in: connect)
        #expect(connect.savedHost(gpu) == nil, "another machine")
        // One machine saved twice: neither is guessed.
        let other = SavedHost(label: "Droplet", address: "calidalab.ai", user: "root")
        connect.importHosts([other], into: nil)
        opened(SCDestination.with { $0.host = "calidalab.ai"; $0.user = "root" }, machine: "m-droplet", in: connect)
        #expect(connect.savedHost(tailscale) == nil)
    }

    /// MacbookPro, saved on the Mac with no user, named none of its shells on the iPad, opened as kennt@ (2026-10-25).
    @Test func noUserIsThisDevicesOwnAndTheFirstLoginWritesItIn() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        let suite = "saved-host-\(UUID().uuidString)"
        defer {
            try? FileManager.default.removeItem(at: url)
            UserDefaults().removePersistentDomain(forName: suite)
        }
        let connect = ConnectModel(store: HostBookStore(url: url), defaults: UserDefaults(suiteName: suite)!)
        let mac = SavedHost(label: "MacbookPro", address: "100.64.0.30", user: "")
        connect.importHosts([mac], into: nil)
        let me = ConnectModel.localUser
        let bare = SCDestination.with { $0.host = "100.64.0.30" }
        let asMe = SCDestination.with { $0.host = "100.64.0.30"; $0.user = me }
        // No user is this device's own, on either side: what the core logs in as.
        #expect(connect.savedHost(asMe)?.id == mac.id && connect.savedHost(bare)?.id == mac.id)
        #expect(connect.savedHost(SCDestination.with { $0.host = "100.64.0.30"; $0.user = "nobody-\(me)" }) == nil)
        connect.setKeepsShells(true, bare)
        connect.setAgentsUsePages(false, bare)

        // Its first login writes the user in, for every device; its choices follow it to its new key.
        let handle = TerminalHandle(id: 1, destination: bare)
        handle.loginUser = me
        connect.noteLogin(of: handle)
        #expect(connect.book[mac.id]?.user == me)
        #expect(connect.keepsShells(asMe) == true && connect.book.keepShells[ConnectModel.key(bare)] == nil)
        #expect(!connect.agentsUsePages(asMe) && connect.agentsUsePages(bare))
        #expect(connect.savedHost(asMe)?.id == mac.id && connect.savedHost(bare)?.id == mac.id)

        // A host saved with a user keeps it, whoever logged in.
        let root = SavedHost(label: "CalidaLab", address: "203.0.113.10", user: "root")
        connect.importHosts([root], into: nil)
        let other = TerminalHandle(id: 2, destination: SCDestination.with { $0.host = "203.0.113.10"; $0.user = "root" })
        other.loginUser = "root"
        connect.noteLogin(of: other)
        #expect(connect.book[root.id]?.user == "root")
    }

    @Test func aPlaceAsHistoryWroteItIsTheSavedHostItGoesTo() {
        let (connect, host) = model()
        #expect(connect.savedHost(written: "calidalab")?.id == host.id)
        #expect(connect.savedHost(written: "root@203.0.113.10")?.id == host.id)
        #expect(connect.savedHost(written: "root@203.0.113.10:2222") == nil)
        #expect(connect.savedHost(written: "this Mac") == nil && connect.savedHost(written: "") == nil)
    }
}

/// Known Hosts and Keys show each thing once (a review of 2026-10-25): a trusted key with the book's hosts it is for, the
/// user's known_hosts by host, a key in ~/.ssh and the agent as one.
@MainActor
struct KeyListsTests {
    @Test func aTrustedKeyNamesTheBooksHostsItIsFor() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("hosts-\(UUID().uuidString).json")
        let connect = ConnectModel(store: HostBookStore(url: url))
        connect.importHosts([SavedHost(label: "GPU Box", address: "100.64.0.20", user: "kennt"),
                             SavedHost(label: "NAS admin", address: "nas.local", user: "admin", port: 2222)], into: nil)
        connect.configHosts = [SCConfigHost.with { $0.alias = "gpu"; $0.hostName = "100.64.0.20" }]
        #expect(connect.savedHosts(knownAs: "100.64.0.20").map(\.title) == ["GPU Box"])
        #expect(connect.savedHosts(knownAs: "gpu").map(\.title) == ["GPU Box"], "an alias as known_hosts may name it")
        #expect(connect.savedHosts(knownAs: "[nas.local]:2222").map(\.title) == ["NAS admin"])
        #expect(connect.savedHosts(knownAs: "nas.local").isEmpty, "port 22 is another server")
    }

    @Test func knownHostsLinesAreOneEntryPerHost() {
        func line(_ hosts: String, _ algorithm: String) -> SCKnownHostEntry {
            SCKnownHostEntry.with { $0.hosts = hosts; $0.algorithm = algorithm; $0.fingerprint = "SHA256:" + algorithm }
        }
        let grouped = KnownHostsView.byHost([line("gpu", "ssh-ed25519"), line("nas", "ssh-rsa"), line("gpu", "ssh-rsa"),
                                             line("|1|a=|b=", "ssh-rsa"), line("|1|a=|b=", "ssh-ed25519")])
        #expect(grouped.map(\.hosts) == ["gpu", "nas", "|1|a=|b=", "|1|a=|b="], "hashed lines stay apart")
        #expect(grouped[0].lines.map(\.algorithm) == ["ssh-ed25519", "ssh-rsa"])
    }

    @Test func aKeyInTheFolderAndTheAgentIsOneRow() {
        func key(_ path: String, _ fingerprint: String) -> SCLocalKey {
            SCLocalKey.with { $0.path = path; $0.fingerprint = fingerprint }
        }
        let merged = KeysView.merged(files: [key("~/.ssh/id_ed25519.pub", "SHA256:a")],
                                     agent: [key("", "SHA256:a"), key("", "SHA256:b")])
        #expect(merged.map(\.places) == [["~/.ssh", "agent"], ["agent"]])
        #expect(merged[0].key.path == "~/.ssh/id_ed25519.pub", "the file names it")
    }
}
