//
//  @file        EC2.swift
//  @description An AWS account's EC2 instances (Docs/design/06-SYNC.md §2), through EC2's Query API signed with
//               Signature Version 4: DescribeRegions for the regions the account has enabled (unless the inventory
//               names some), DescribeInstances in each, page by page, and DescribeImages for the images in use — what
//               each runs and whom it logs in as.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  Each call is a POST of form fields (Action, Version 2016-11-15, and its own) to ec2.<region>.amazonaws.com, and its
//  answer XML. The policy asked for (06-SYNC.md §2) allows DescribeRegions, DescribeInstances and DescribeImages; a key
//  allowed only the first two lists its instances without their systems (DescribeImages' UnauthorizedOperation is not
//  an error). A key turned down is AuthFailure (401) or UnauthorizedOperation (403).
//
//  Instances terminated or shutting down are left out; one not running has no address (AWS gives a stopped one only its
//  private address, which reaches nothing until it runs). An instance's name is its Name tag, else its id. The regions
//  are listed side by side, at most `parallelRegions` at once.
//

import Foundation

struct EC2 {
    static let version = "2016-11-15"
    static let parallelRegions = 6
    /// More pages than any account has: a loop of next tokens ends here.
    static let maxPages = 100

    let accessKey: String
    let secret: String
    let transport: any HTTPTransport
    /// The clock signatures are made at.
    var now: @Sendable () -> Date = { .now }

    /// The instances of `regions`, or of every region the account has enabled when it is empty.
    func machines(regions: [String]) async throws -> [CloudMachine] {
        let regions = regions.isEmpty ? try await enabledRegions() : regions
        var found: [String: [CloudMachine]] = [:]
        try await withThrowingTaskGroup(of: (String, [CloudMachine]).self) { group in
            var pending = regions[...]
            func start() {
                guard let region = pending.popFirst() else { return }
                group.addTask { (region, try await self.machines(in: region)) }
            }
            for _ in 0..<Self.parallelRegions { start() }
            while let (region, machines) = try await group.next() {
                found[region] = machines
                start()
            }
        }
        return regions.flatMap { found[$0] ?? [] }
    }

    /// The regions the account has enabled.
    func enabledRegions() async throws -> [String] {
        let answer = try await call("DescribeRegions", in: "us-east-1")
        return answer.children("regionInfo").flatMap { $0.children("item") }.compactMap { $0.text("regionName") }
    }

    /// One region's instances, with what their images run.
    func machines(in region: String) async throws -> [CloudMachine] {
        var instances: [(node: XMLNode, image: String)] = []
        var token: String?
        var pages = 0
        repeat {
            pages += 1
            guard pages <= Self.maxPages else { throw CloudError.unreadable("more than \(Self.maxPages) pages") }
            var fields = ["MaxResults": "1000"]
            if let token { fields["NextToken"] = token }
            let answer = try await call("DescribeInstances", in: region, fields: fields)
            for reservation in answer.children("reservationSet").flatMap({ $0.children("item") }) {
                for instance in reservation.children("instancesSet").flatMap({ $0.children("item") }) {
                    let state = instance.child("instanceState")?.text("name") ?? ""
                    guard state != "terminated", state != "shutting-down" else { continue }
                    instances.append((instance, instance.text("imageId") ?? ""))
                }
            }
            token = answer.text("nextToken").flatMap { $0.isEmpty ? nil : $0 }
        } while token != nil
        let images = try await imageSystems(Set(instances.map(\.image)).sorted(), in: region)
        return instances.map { instance, image in
            let node = instance
            let running = node.child("instanceState")?.text("name") == "running"
            let id = node.text("instanceId") ?? ""
            let tags = node.children("tagSet").flatMap { $0.children("item") }
            let name = tags.first { $0.text("key") == "Name" }?.text("value") ?? ""
            let system = images[image] ?? MachineSystem.aws(imageName: "", platform: node.text("platform") ?? "")
            return CloudMachine(id: id, name: name.isEmpty ? id : name,
                                publicAddress: running ? node.text("ipAddress") ?? "" : "",
                                privateAddress: running ? node.text("privateIpAddress") ?? "" : "",
                                region: region, os: system.os, user: system.user)
        }
    }

    /// What each image runs, by its id; empty when the key may not describe images.
    func imageSystems(_ images: [String], in region: String) async throws -> [String: (os: String, user: String)] {
        guard !images.isEmpty else { return [:] }
        var fields: [String: String] = [:]
        for (index, image) in images.enumerated() { fields["ImageId.\(index + 1)"] = image }
        let answer: XMLNode
        do {
            answer = try await call("DescribeImages", in: region, fields: fields)
        } catch CloudError.refused {
            return [:]
        }
        var systems: [String: (os: String, user: String)] = [:]
        for image in answer.children("imagesSet").flatMap({ $0.children("item") }) {
            guard let id = image.text("imageId") else { continue }
            systems[id] = MachineSystem.aws(imageName: image.text("name") ?? "", platform: image.text("platform") ?? "")
        }
        return systems
    }

    /// Calls `action` in `region` with `fields`, and returns its answer's root.
    func call(_ action: String, in region: String, fields: [String: String] = [:]) async throws -> XMLNode {
        let url = URL(string: "https://ec2.\(region).amazonaws.com/")!
        var form = fields
        form["Action"] = action
        form["Version"] = Self.version
        let body = Data(form.sorted { $0.key < $1.key }
            .map { AWSSigner.encode($0.key) + "=" + AWSSigner.encode($0.value) }.joined(separator: "&").utf8)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue("application/x-www-form-urlencoded; charset=utf-8", forHTTPHeaderField: "Content-Type")
        AWSSigner(accessKey: accessKey, secret: secret, region: region, service: "ec2")
            .sign(&request, body: body, date: now())
        let (data, response) = try await transport.send(request)
        let root: XMLNode
        do {
            root = try XMLNode.parse(data)
        } catch {
            throw CloudError.unreadable("\(action) in \(region): \(error)")
        }
        guard response.statusCode == 200 else { throw Self.error(root, status: response.statusCode, action, region) }
        return root
    }

    /// An answer other than the action's: EC2's error code and message.
    private static func error(_ root: XMLNode, status: Int, _ action: String, _ region: String) -> CloudError {
        let error = root.child("Errors")?.child("Error")
        let code = error?.text("Code") ?? "HTTP \(status)"
        let message = error?.text("Message") ?? ""
        let said = message.isEmpty ? code : "\(code): \(message)"
        switch code {
        case "AuthFailure", "UnauthorizedOperation", "InvalidClientTokenId", "SignatureDoesNotMatch",
             "OptInRequired", "Blocked":
            return .refused(said)
        default:
            return .failed("AWS answered \(action) in \(region) with \(said)")
        }
    }
}

/// An XML element with its text and children, enough to read EC2's answers.
final class XMLNode: @unchecked Sendable {
    let name: String
    private(set) var children: [XMLNode] = []
    fileprivate(set) var value = ""

    init(name: String) {
        self.name = name
    }

    /// The first child named `name`.
    func child(_ name: String) -> XMLNode? {
        children.first { $0.name == name }
    }

    /// The children named `name`.
    func children(_ name: String) -> [XMLNode] {
        children.filter { $0.name == name }
    }

    /// The text of the first child named `name`.
    func text(_ name: String) -> String? {
        child(name)?.value.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The document's root element.
    static func parse(_ data: Data) throws -> XMLNode {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse(), let root = reader.root else {
            throw CloudError.unreadable(parser.parserError.map { String(describing: $0) } ?? "no document")
        }
        return root
    }

    private final class Reader: NSObject, XMLParserDelegate {
        var root: XMLNode?
        private var open: [XMLNode] = []

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                    attributes: [String: String] = [:]) {
            let node = XMLNode(name: name)
            open.last?.children.append(node)
            if root == nil { root = node }
            open.append(node)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            open.last?.value += string
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            _ = open.popLast()
        }
    }
}
