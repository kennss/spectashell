//
//  @file        CloudMachine.swift
//  @description What the Cloud module lists and with what (Docs/design/06-SYNC.md §2): a provider's machine as both
//               providers describe one, the credentials a listing takes, the errors it can end in, and the HTTP it
//               goes over — URLSession in the app, a fake in the tests.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  The listing is Swift's on purpose: the credentials come from the Keychain and go to the provider over HTTPS, and
//  never cross into SDCore (01-DESIGN.md §4.2).
//

import Foundation
import Hosts

/// A machine of a cloud account, as listed.
public struct CloudMachine: Hashable, Sendable {
    /// The provider's id for it (a droplet's number, an instance's "i-0abc…").
    public var id: String
    public var name: String
    /// Its addresses now; empty: none (a stopped AWS instance has neither).
    public var publicAddress: String
    public var privateAddress: String
    public var region: String
    /// Its operating system as SDCore's probe names one ("ubuntu"); empty: not known.
    public var os: String
    /// The user its image logs in as by the provider's custom ("root", "ubuntu", "ec2-user").
    public var user: String

    public init(id: String, name: String, publicAddress: String = "", privateAddress: String = "", region: String = "",
                os: String = "", user: String) {
        self.id = id
        self.name = name
        self.publicAddress = publicAddress
        self.privateAddress = privateAddress
        self.region = region
        self.os = os
        self.user = user
    }

    /// As a host of `cloud`: its public address, or its private one when the inventory says (each when it is the only
    /// one), and the inventory's user over the image's.
    public func listed(in cloud: CloudInventory) -> ListedMachine {
        let first = cloud.privateAddresses ? privateAddress : publicAddress
        let other = cloud.privateAddresses ? publicAddress : privateAddress
        let user = cloud.user.trimmingCharacters(in: .whitespaces)
        return ListedMachine(id: id, name: name, address: first.isEmpty ? other : first,
                             user: user.isEmpty ? self.user : user, os: os)
    }
}

/// What a listing logs in to the provider with.
public enum CloudCredentials: Codable, Hashable, Sendable {
    /// DigitalOcean's personal access token.
    case token(String)
    /// An AWS access key: its id ("AKIA…") and secret.
    case accessKey(id: String, secret: String)

    /// Whether it has what its provider needs.
    public func fits(_ provider: CloudProvider) -> Bool {
        switch (self, provider) {
        case (.token(let token), .digitalOcean): !token.isEmpty
        case (.accessKey(let id, let secret), .aws): !id.isEmpty && !secret.isEmpty
        default: false
        }
    }
}

/// Why a listing failed, as the user reads it.
public enum CloudError: Error, Equatable, Sendable, CustomStringConvertible {
    /// The provider turned the credentials down, or they may not list.
    case refused(String)
    /// Any other answer than the listing.
    case failed(String)
    /// An answer that could not be read.
    case unreadable(String)

    public var description: String {
        switch self {
        case .refused(let why): "The credentials were turned down: \(why)"
        case .failed(let why): why
        case .unreadable(let why): "The answer could not be read: \(why)"
        }
    }
}

/// Sends a request and returns what came back.
public protocol HTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

/// HTTP over URLSession.
public struct URLSessionTransport: HTTPTransport {
    public init() {}

    public func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw CloudError.unreadable("not an HTTP answer") }
        return (data, http)
    }
}

/// Lists one inventory's machines with its credentials.
public enum CloudListing {
    public static func machines(of cloud: CloudInventory, credentials: CloudCredentials,
                                transport: any HTTPTransport = URLSessionTransport()) async throws -> [CloudMachine] {
        switch (cloud.provider, credentials) {
        case (.digitalOcean, .token(let token)):
            return try await DigitalOcean(token: token, transport: transport).machines()
        case (.aws, .accessKey(let id, let secret)):
            return try await EC2(accessKey: id, secret: secret, transport: transport).machines(regions: cloud.regions)
        default:
            throw CloudError.refused("these credentials are not \(cloud.provider.name)'s")
        }
    }
}
