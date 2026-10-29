//
//  @file        DigitalOcean.swift
//  @description A DigitalOcean account's droplets (Docs/design/06-SYNC.md §2): `GET /v2/droplets` with the account's
//               personal access token, 200 a page, each droplet a CloudMachine.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  The next page is the answer's `links.pages.next`, followed only to api.digitalocean.com over HTTPS: the token goes
//  with every request, and an answer naming another host would take it there.
//
//  A token that may not read droplets is answered 401 or 403; DigitalOcean has no endpoint that says what a token may
//  do, so a read-only one is asked for, not checked (06-SYNC.md §2).
//

import Foundation

struct DigitalOcean {
    static let api = URL(string: "https://api.digitalocean.com/v2/droplets?per_page=200")!
    /// More pages than any account has: a loop of `next` links ends here.
    static let maxPages = 100

    let token: String
    let transport: any HTTPTransport

    func machines() async throws -> [CloudMachine] {
        var machines: [CloudMachine] = []
        var next: URL? = Self.api
        var pages = 0
        while let url = next {
            pages += 1
            guard pages <= Self.maxPages else { throw CloudError.unreadable("more than \(Self.maxPages) pages") }
            var request = URLRequest(url: url)
            request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, response) = try await transport.send(request)
            guard response.statusCode == 200 else { throw Self.error(response.statusCode, data) }
            let page: Page
            do {
                page = try JSONDecoder().decode(Page.self, from: data)
            } catch {
                throw CloudError.unreadable(String(describing: error))
            }
            machines += page.droplets.map(\.machine)
            next = try page.links?.pages?.next.map(Self.checked)
        }
        return machines
    }

    /// A next page's address, which must be DigitalOcean's.
    private static func checked(_ link: String) throws -> URL {
        guard let url = URL(string: link), url.scheme == "https", url.host() == api.host() else {
            throw CloudError.unreadable("a next page away from DigitalOcean: \(link)")
        }
        return url
    }

    /// An answer other than the droplets: DigitalOcean's message where it gave one.
    private static func error(_ status: Int, _ data: Data) -> CloudError {
        let message = (try? JSONDecoder().decode(Failure.self, from: data))?.message ?? "HTTP \(status)"
        return status == 401 || status == 403 ? .refused(message) : .failed("DigitalOcean answered: \(message)")
    }

    private struct Failure: Decodable {
        let message: String
    }

    private struct Page: Decodable {
        let droplets: [Droplet]
        let links: Links?

        struct Links: Decodable {
            let pages: Pages?
        }

        struct Pages: Decodable {
            let next: String?
        }
    }

    private struct Droplet: Decodable {
        let id: Int
        let name: String
        let networks: Networks
        let region: Region?
        let image: Image?

        struct Networks: Decodable {
            let v4: [Address]
        }

        struct Address: Decodable {
            let ip_address: String
            let type: String
        }

        struct Region: Decodable {
            let slug: String
        }

        struct Image: Decodable {
            let distribution: String?
        }

        var machine: CloudMachine {
            let system = MachineSystem.digitalOcean(distribution: image?.distribution ?? "")
            return CloudMachine(id: String(id), name: name,
                                publicAddress: networks.v4.first { $0.type == "public" }?.ip_address ?? "",
                                privateAddress: networks.v4.first { $0.type == "private" }?.ip_address ?? "",
                                region: region?.slug ?? "", os: system.os, user: system.user)
        }
    }
}
