//
//  @file        CloudTests.swift
//  @description Listing a cloud's machines (the Cloud module, DESIGN.md §6.8) without the clouds: Signature Version 4
//               against the AWS signing test suite; DigitalOcean's droplets page by page, the token sent only to
//               DigitalOcean; EC2's instances across regions and pages with their images' systems and users, a key
//               that may not describe images listing without them, and a key turned down; a machine as a host of its
//               inventory (address, user).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-25
//
//  The signing cases are from the AWS signing test suite (github.com/awslabs/aws-c-auth,
//  tests/aws-signing-test-suite/v4: get-vanilla, get-vanilla-query-order-encoded, get-vanilla-query-unreserved,
//  post-vanilla-query, post-x-www-form-urlencoded), Apache License 2.0: their requests, credentials, time and the
//  signatures expected, written out here.
//

import Foundation
import Hosts
import Testing
@testable import Cloud

/// Answers requests with `answer`, keeping each.
private final class FakeTransport: HTTPTransport, @unchecked Sendable {
    private let lock = NSLock()
    private var sent: [URLRequest] = []
    let answer: @Sendable (URLRequest) -> (Int, String)

    init(_ answer: @escaping @Sendable (URLRequest) -> (Int, String)) {
        self.answer = answer
    }

    var requests: [URLRequest] { lock.withLock { sent } }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        lock.withLock { sent.append(request) }
        let (status, body) = answer(request)
        return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                                 headerFields: nil)!)
    }
}

/// A form body's fields.
private func form(_ request: URLRequest) -> [String: String] {
    let body = String(decoding: request.httpBody ?? Data(), as: UTF8.self)
    var fields: [String: String] = [:]
    for pair in body.split(separator: "&") {
        let parts = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
        fields[parts[0]] = parts.count > 1 ? parts[1] : ""
    }
    return fields
}

struct SignatureV4Tests {
    private let signer = AWSSigner(accessKey: "AKIDEXAMPLE", secret: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY",
                                   region: "us-east-1", service: "service")
    private let date = Date(timeIntervalSince1970: 1_440_938_160)  // 2015-08-30T12:36:00Z

    private func signature(_ method: String, _ url: String, headers: [String: String] = [:], body: String = "",
                           signsBody: Bool = false) -> String {
        var all = headers
        all["Host"] = "example.amazonaws.com"
        let auth = signer.authorization(method: method, url: URL(string: url)!, headers: all, body: Data(body.utf8),
                                        date: date, signsBody: signsBody)["Authorization"] ?? ""
        return String(auth.split(separator: "=").last ?? "")
    }

    @Test func theSuitesCasesSignAsAWSDoes() {
        #expect(AWSSigner.time(date) == "20150830T123600Z")
        #expect(signature("GET", "https://example.amazonaws.com/")
                == "5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31")
        #expect(signature("GET", "https://example.amazonaws.com/?Param-3=Value3&Param=Value2&%E1%88%B4=Value1")
                == "371d3713e185cc334048618a97f809c9ffe339c62934c032af5a0e595648fcac")
        let unreserved = "-._~0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"
        #expect(signature("GET", "https://example.amazonaws.com/?\(unreserved)=\(unreserved)")
                == "9c3e54bfcdf0b19771a7f523ee5669cdf59bc7cc0884027167c21bb143a40197")
        #expect(signature("POST", "https://example.amazonaws.com/?Param1=value1")
                == "28038455d6de14eafc1f9222cf5aa6f1a96197d7deb8263271d420d138af7f11")
        #expect(signature("POST", "https://example.amazonaws.com/",
                          headers: ["Content-Type": "application/x-www-form-urlencoded", "Content-Length": "13"],
                          body: "Param1=value1", signsBody: true)
                == "d3875051da38690788ef43de4db0d8f280229d82040bfac253562e56c3f20e0b")
    }

    @Test func theCanonicalRequestIsTheSuites() {
        let (request, signed) = AWSSigner.canonicalRequest(
            method: "GET", url: URL(string: "https://example.amazonaws.com/?Param-3=Value3&Param=Value2&%E1%88%B4=Value1")!,
            headers: ["Host": "example.amazonaws.com", "X-Amz-Date": "20150830T123600Z"],
            payload: "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
        #expect(request == """
            GET
            /
            %E1%88%B4=Value1&Param=Value2&Param-3=Value3
            host:example.amazonaws.com
            x-amz-date:20150830T123600Z

            host;x-amz-date
            e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855
            """)
        #expect(signed == "host;x-amz-date")
        #expect(AWSSigner.path(URL(string: "https://e.com/a/./b/../c//d")!) == "/a/c/d")
    }
}

struct DigitalOceanTests {
    private static func droplet(_ id: Int, _ name: String, distribution: String) -> String {
        """
        {"id": \(id), "name": "\(name)", "status": "active", "region": {"slug": "sgp1"},
         "image": {"distribution": "\(distribution)", "name": "24.04 (LTS) x64"},
         "networks": {"v4": [{"ip_address": "10.10.0.\(id % 250)", "type": "private"},
                             {"ip_address": "203.0.113.\(id % 250)", "type": "public"}], "v6": []}}
        """
    }

    @Test func dropletsArePagedAndEachIsAMachine() async throws {
        let transport = FakeTransport { request in
            if request.url?.query()?.hasPrefix("page=2") == true {
                return (200, #"{"droplets": [\#(Self.droplet(7, "db", distribution: "Rocky Linux"))], "links": {}, "meta": {"total": 2}}"#)
            }
            return (200, #"{"droplets": [\#(Self.droplet(34, "web-1", distribution: "Ubuntu"))], "links": {"pages": {"next": "https://api.digitalocean.com/v2/droplets?page=2&per_page=200"}}, "meta": {"total": 2}}"#)
        }
        let machines = try await DigitalOcean(token: "dop_v1_test", transport: transport).machines()
        #expect(machines.map(\.name) == ["web-1", "db"])
        #expect(machines[0] == CloudMachine(id: "34", name: "web-1", publicAddress: "203.0.113.10",
                                            privateAddress: "10.10.0.34", region: "sgp1", os: "ubuntu", user: "root"))
        #expect(machines[1].os == "rocky" && machines[1].user == "root")
        #expect(transport.requests.count == 2)
        #expect(transport.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer dop_v1_test" })
        #expect(transport.requests[0].url?.absoluteString == "https://api.digitalocean.com/v2/droplets?per_page=200")
    }

    @Test func theTokenGoesOnlyToDigitalOcean() async {
        let transport = FakeTransport { _ in
            (200, #"{"droplets": [], "links": {"pages": {"next": "https://example.com/steal?page=2"}}}"#)
        }
        await #expect(throws: CloudError.self) { try await DigitalOcean(token: "t", transport: transport).machines() }
        #expect(transport.requests.count == 1)
    }

    @Test func aTokenTurnedDownSaysSo() async {
        let transport = FakeTransport { _ in (401, #"{"id": "Unauthorized", "message": "Unable to authenticate you"}"#) }
        await #expect(throws: CloudError.refused("Unable to authenticate you")) {
            try await DigitalOcean(token: "bad", transport: transport).machines()
        }
    }
}

struct EC2Tests {
    private static let regions = """
        <DescribeRegionsResponse xmlns="http://ec2.amazonaws.com/doc/2016-11-15/"><requestId>r</requestId>
        <regionInfo><item><regionName>eu-west-1</regionName><regionEndpoint>ec2.eu-west-1.amazonaws.com</regionEndpoint>
        <optInStatus>opt-in-not-required</optInStatus></item><item><regionName>ap-southeast-1</regionName>
        <regionEndpoint>ec2.ap-southeast-1.amazonaws.com</regionEndpoint></item></regionInfo></DescribeRegionsResponse>
        """

    private static func instance(_ id: String, name: String?, image: String, state: String, ip: String) -> String {
        let tags = name.map { "<tagSet><item><key>Name</key><value>\($0)</value></item></tagSet>" } ?? "<tagSet/>"
        return """
            <item><instanceId>\(id)</instanceId><imageId>\(image)</imageId>
            <instanceState><code>16</code><name>\(state)</name></instanceState>
            <privateIpAddress>172.31.0.\(ip)</privateIpAddress><ipAddress>54.0.0.\(ip)</ipAddress>
            <networkInterfaceSet><item><privateIpAddress>172.31.9.9</privateIpAddress></item></networkInterfaceSet>
            \(tags)<platformDetails>Linux/UNIX</platformDetails></item>
            """
    }

    private static func instances(_ items: [String], next: String?) -> String {
        """
        <DescribeInstancesResponse xmlns="http://ec2.amazonaws.com/doc/2016-11-15/"><requestId>r</requestId>
        <reservationSet><item><reservationId>r-1</reservationId><instancesSet>\(items.joined())</instancesSet></item>
        </reservationSet>\(next.map { "<nextToken>\($0)</nextToken>" } ?? "")</DescribeInstancesResponse>
        """
    }

    private static let images = """
        <DescribeImagesResponse><imagesSet>
        <item><imageId>ami-ubuntu</imageId><name>ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-20250101</name></item>
        <item><imageId>ami-al</imageId><name>al2023-ami-2023.6.20250101.0-kernel-6.1-x86_64</name></item>
        </imagesSet></DescribeImagesResponse>
        """

    private static let fault = """
        <Response><Errors><Error><Code>%@</Code><Message>%@</Message></Error></Errors><RequestID>x</RequestID></Response>
        """

    @Test func instancesAcrossRegionsAndPagesWithTheirSystems() async throws {
        let transport = FakeTransport { request in
            let fields = form(request)
            let host = request.url?.host() ?? ""
            switch fields["Action"] {
            case "DescribeRegions": return (200, Self.regions)
            case "DescribeImages": return (200, Self.images)
            case "DescribeInstances" where host.contains("eu-west-1"):
                if fields["NextToken"] == "page2" {
                    return (200, Self.instances([Self.instance("i-2", name: nil, image: "ami-al", state: "stopped",
                                                               ip: "2")], next: nil))
                }
                return (200, Self.instances([Self.instance("i-1", name: "web", image: "ami-ubuntu", state: "running",
                                                           ip: "1"),
                                             Self.instance("i-x", name: "gone", image: "ami-ubuntu",
                                                           state: "terminated", ip: "9")], next: "page2"))
            default:
                return (200, Self.instances([], next: nil))
            }
        }
        var ec2 = EC2(accessKey: "AKIDEXAMPLE", secret: "secret", transport: transport)
        ec2.now = { Date(timeIntervalSince1970: 1_440_938_160) }
        let machines = try await ec2.machines(regions: [])
        #expect(machines == [
            CloudMachine(id: "i-1", name: "web", publicAddress: "54.0.0.1", privateAddress: "172.31.0.1",
                         region: "eu-west-1", os: "ubuntu", user: "ubuntu"),
            CloudMachine(id: "i-2", name: "i-2", region: "eu-west-1", os: "amzn", user: "ec2-user"),
        ])
        let first = try #require(transport.requests.first)
        #expect(first.url?.absoluteString == "https://ec2.us-east-1.amazonaws.com/" && first.httpMethod == "POST")
        #expect(form(first)["Version"] == "2016-11-15")
        let auth = first.value(forHTTPHeaderField: "Authorization") ?? ""
        #expect(auth.hasPrefix("AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/ec2/aws4_request, "
                               + "SignedHeaders=content-type;host;x-amz-date, Signature="))
        #expect(first.value(forHTTPHeaderField: "X-Amz-Date") == "20150830T123600Z")
        let singapore = transport.requests.first { $0.url?.host() == "ec2.ap-southeast-1.amazonaws.com" }
        #expect(singapore?.value(forHTTPHeaderField: "Authorization")?.contains("/ap-southeast-1/ec2/") == true)
    }

    @Test func aKeyThatMayNotDescribeImagesListsWithoutTheirSystems() async throws {
        let transport = FakeTransport { request in
            switch form(request)["Action"] {
            case "DescribeImages":
                return (403, String(format: Self.fault, "UnauthorizedOperation", "You are not authorized"))
            default:
                return (200, Self.instances([Self.instance("i-1", name: "web", image: "ami-ubuntu", state: "running",
                                                           ip: "1")], next: nil))
            }
        }
        let machines = try await EC2(accessKey: "a", secret: "s", transport: transport).machines(regions: ["eu-west-1"])
        #expect(machines.map(\.os) == [""] && machines.map(\.user) == ["ec2-user"])
        #expect(!transport.requests.contains { form($0)["Action"] == "DescribeRegions" }, "the inventory's regions only")
    }

    @Test func aKeyTurnedDownSaysSo() async {
        let transport = FakeTransport { _ in
            (401, String(format: Self.fault, "AuthFailure", "AWS was not able to validate the provided access credentials"))
        }
        await #expect(throws: CloudError.refused("AuthFailure: AWS was not able to validate the provided access credentials")) {
            try await EC2(accessKey: "a", secret: "s", transport: transport).machines(regions: [])
        }
    }
}

struct ListedMachineTests {
    @Test func aMachineIsAHostOfItsInventory() {
        let machine = CloudMachine(id: "i-1", name: "web", publicAddress: "54.0.0.1", privateAddress: "172.31.0.1",
                                   os: "ubuntu", user: "ubuntu")
        var cloud = CloudInventory(provider: .aws, name: "AWS", groupID: UUID())
        #expect(machine.listed(in: cloud) == ListedMachine(id: "i-1", name: "web", address: "54.0.0.1", user: "ubuntu",
                                                           os: "ubuntu"))
        cloud.privateAddresses = true
        cloud.user = " deploy "
        #expect(machine.listed(in: cloud).address == "172.31.0.1" && machine.listed(in: cloud).user == "deploy")
        let inner = CloudMachine(id: "i-2", name: "db", privateAddress: "172.31.0.2", user: "ec2-user")
        cloud.privateAddresses = false
        #expect(inner.listed(in: cloud).address == "172.31.0.2", "the only address it has")
        #expect(CloudCredentials.token("t").fits(.digitalOcean) && !CloudCredentials.token("t").fits(.aws))
        #expect(MachineSystem.digitalOcean(distribution: "FreeBSD") == ("freebsd", "freebsd"))
    }
}
