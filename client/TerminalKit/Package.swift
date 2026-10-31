// swift-tools-version: 6.0
//
//  @file        Package.swift
//  @description TerminalKit — the terminal engine's Swift side (Docs/design/01-DESIGN.md §3.2): the engine's
//               messages, the terminal model that applies frames, and the views that draw it on the Mac,
//               the iPad and the iPhone, with their renderer, fonts, themes, find, links and key row.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-31
//
//  The engine depends on nothing above it: this package knows neither sdTerm's app layer nor SiliconDesk, and its only
//  dependency is swift-protobuf, for the generated messages (Apache 2.0, Docs/design/01-DESIGN.md §8.1). swift-protobuf
//  is pinned exactly: it must match the protoc-gen-swift version in buf.gen.yaml.
//

import PackageDescription

let package = Package(
    name: "TerminalKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "TerminalKit", targets: ["TerminalKit"]),
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.39.0"),
    ],
    targets: [
        .target(
            name: "TerminalKit",
            dependencies: [.product(name: "SwiftProtobuf", package: "swift-protobuf")],
            // The terminal's bundled font, D2Coding (OFL 1.1, shipped whole with its licence; TerminalFonts.swift).
            resources: [.copy("Resources/Fonts"), .copy("Resources/Themes"), .copy("Resources/Licences")]
        ),
        .testTarget(
            name: "TerminalKitTests",
            dependencies: ["TerminalKit"]
        ),
    ]
)
