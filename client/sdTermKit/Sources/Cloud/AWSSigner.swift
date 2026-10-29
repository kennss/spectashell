//
//  @file        AWSSigner.swift
//  @description AWS Signature Version 4 (Docs/design/06-SYNC.md §2): the Authorization header an AWS API takes, made
//               from the request, the access key and the time — written here with CryptoKit's HMAC-SHA256 rather than
//               taken from an AWS SDK, and checked against the AWS signing test suite (CloudTests).
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-25
//  @lastUpdated 2026-10-30
//
//  As AWS's "Create a signed AWS API request" gives it:
//    canonical request: method, URI, query, headers ("name:value" each), signed header names, the body's SHA-256;
//    string to sign:    "AWS4-HMAC-SHA256", the time, the scope (date/region/service/aws4_request), the canonical
//                       request's SHA-256;
//    signing key:       HMAC of "AWS4" + secret over the date, then the region, the service and "aws4_request".
//  Query names and values, and the path's segments, are percent-encoded but for A-Z a-z 0-9 - . _ ~, after decoding
//  what came encoded; parameters sort by name, then value. Header names are lower-cased and sorted, values trimmed and
//  their inner runs of spaces made one. The path is normalized (no empty, "." or ".." segments), as every service but
//  S3 wants.
//
//  The Host header is signed from the URL: URLSession sets it, and refuses one set by hand.
//

import CryptoKit
import Foundation

struct AWSSigner {
    let accessKey: String
    let secret: String
    let region: String
    let service: String

    /// Signs `request`, whose body is `body`, at `date`: adds X-Amz-Date (and X-Amz-Content-SHA256 when `signsBody`)
    /// and Authorization.
    func sign(_ request: inout URLRequest, body: Data, date: Date, signsBody: Bool = false) {
        var headers = request.allHTTPHeaderFields ?? [:]
        if let host = request.url?.host() {
            let port = request.url?.port.map { ":\($0)" } ?? ""
            headers["Host"] = host + port
        }
        let added = authorization(method: request.httpMethod ?? "GET", url: request.url!, headers: headers, body: body,
                                  date: date, signsBody: signsBody)
        for (name, value) in added { request.setValue(value, forHTTPHeaderField: name) }
    }

    /// The headers signing adds, for a request whose headers (Host among them) are `headers`.
    func authorization(method: String, url: URL, headers: [String: String], body: Data, date: Date,
                       signsBody: Bool) -> [String: String] {
        let time = Self.time(date)
        let day = String(time.prefix(8))
        let payload = Self.hex(SHA256.hash(data: body))
        var headers = headers
        headers["X-Amz-Date"] = time
        if signsBody { headers["X-Amz-Content-SHA256"] = payload }
        let (canonical, signed) = Self.canonicalRequest(method: method, url: url, headers: headers, payload: payload)
        let scope = "\(day)/\(region)/\(service)/aws4_request"
        let toSign = ["AWS4-HMAC-SHA256", time, scope, Self.hex(SHA256.hash(data: Data(canonical.utf8)))]
            .joined(separator: "\n")
        var key = SymmetricKey(data: Data(("AWS4" + secret).utf8))
        for part in [day, region, service, "aws4_request"] {
            key = SymmetricKey(data: Data(HMAC<SHA256>.authenticationCode(for: Data(part.utf8), using: key)))
        }
        let signature = Self.hex(HMAC<SHA256>.authenticationCode(for: Data(toSign.utf8), using: key))
        var added = ["X-Amz-Date": time,
                     "Authorization": "AWS4-HMAC-SHA256 Credential=\(accessKey)/\(scope), SignedHeaders=\(signed), "
                        + "Signature=\(signature)"]
        if signsBody { added["X-Amz-Content-SHA256"] = payload }
        return added
    }

    /// The canonical request, and the signed headers' names.
    static func canonicalRequest(method: String, url: URL, headers: [String: String],
                                 payload: String) -> (String, String) {
        var byName: [String: [String]] = [:]
        for (name, value) in headers {
            let trimmed = value.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            byName[name.lowercased(), default: []].append(trimmed)
        }
        let names = byName.keys.sorted()
        let lines = names.map { "\($0):\(byName[$0]!.joined(separator: ","))\n" }.joined()
        let signed = names.joined(separator: ";")
        let request = [method.uppercased(), path(url), query(url), lines, signed, payload].joined(separator: "\n")
        return (request, signed)
    }

    /// The URI's path, normalized, each segment encoded.
    static func path(_ url: URL) -> String {
        let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath ?? "/"
        var segments: [String] = []
        for segment in raw.split(separator: "/", omittingEmptySubsequences: true) {
            switch segment {
            case ".": continue
            case "..": _ = segments.popLast()
            default: segments.append(encode(String(segment).removingPercentEncoding ?? String(segment)))
            }
        }
        let path = "/" + segments.joined(separator: "/")
        return raw.hasSuffix("/") && !segments.isEmpty ? path + "/" : path
    }

    /// The query, its parameters encoded and sorted.
    static func query(_ url: URL) -> String {
        guard let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedQuery, !raw.isEmpty
        else { return "" }
        let pairs = raw.split(separator: "&", omittingEmptySubsequences: true).map { part -> (String, String) in
            let field = part.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let name = field[0].removingPercentEncoding ?? field[0]
            let value = field.count > 1 ? (field[1].removingPercentEncoding ?? field[1]) : ""
            return (encode(name), encode(value))
        }
        return pairs.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }.map { "\($0.0)=\($0.1)" }
            .joined(separator: "&")
    }

    /// Percent-encodes all but the unreserved characters, as AWS asks (upper-case hex).
    static func encode(_ text: String) -> String {
        var out = ""
        for byte in text.utf8 {
            switch byte {
            case UInt8(ascii: "A")...UInt8(ascii: "Z"), UInt8(ascii: "a")...UInt8(ascii: "z"),
                 UInt8(ascii: "0")...UInt8(ascii: "9"), UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"),
                 UInt8(ascii: "~"):
                out.append(Character(UnicodeScalar(byte)))
            default:
                out += String(format: "%%%02X", byte)
            }
        }
        return out
    }

    /// The time as AWS writes it: 20150830T123600Z, in UTC.
    static func time(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(format: "%04d%02d%02dT%02d%02d%02dZ", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0,
                      c.minute ?? 0, c.second ?? 0)
    }

    static func hex<D: Sequence>(_ digest: D) -> String where D.Element == UInt8 {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
