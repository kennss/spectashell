// swift-tools-version: 6.0
//
//  @file        Package.swift
//  @description sdTermKit — sdTerm's app layer below its user interface (Docs/design/01-DESIGN.md §3.2): SDCoreBridge,
//               which links SDCore (the Go core, SDCore.xcframework) and speaks its messages; Layout, the windows' tabs
//               and panes and how they are saved; Identity, this device's SSH key; Hosts, the hosts the app keeps;
//               Snippets, the user's saved commands; Triggers, the patterns looked for in what shells print; Sync,
//               which syncs the hosts, snippets, triggers and trusted host keys through iCloud (06-SYNC.md §1); Cloud,
//               which lists a cloud's machines (DigitalOcean, AWS) with credentials kept in the Keychain (06-SYNC.md
//               §2); HelpBook, the user help of Docs/help as the Help page reads it (04-APP.md §7); and Push, a
//               device's side of push (08-PUSH.md): the relay's requests, the keys, a host's notification opened —
//               CryptoKit and Foundation alone, for the Notification Service Extension.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-30
//
//  The app layer depends on the engine (TerminalKit), never the reverse. SDCore.xcframework is built by
//  scripts/build-core.sh into Frameworks/ (not committed); the app's build runs it first. swift-protobuf is pinned
//  exactly, to the protoc-gen-swift the generated code was made with (scripts/protoc-gen-swift.sh). swift-markdown is
//  pre-1.0, so it is held to its minor version, as SiliconDesk holds it.
//

import PackageDescription

let package = Package(
    name: "sdTermKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "SDCoreBridge", targets: ["SDCoreBridge"]),
        .library(name: "Layout", targets: ["Layout"]),
        .library(name: "Identity", targets: ["Identity"]),
        .library(name: "Hosts", targets: ["Hosts"]),
        .library(name: "Snippets", targets: ["Snippets"]),
        .library(name: "Triggers", targets: ["Triggers"]),
        .library(name: "Sync", targets: ["Sync"]),
        .library(name: "Cloud", targets: ["Cloud"]),
        .library(name: "HelpBook", targets: ["HelpBook"]),
        .library(name: "Push", targets: ["Push"]),
    ],
    dependencies: [
        .package(path: "../TerminalKit"),
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.39.0"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", .upToNextMinor(from: "0.9.0")),
    ],
    targets: [
        .binaryTarget(name: "SDCore", path: "Frameworks/SDCore.xcframework"),
        .target(
            name: "SDCoreBridge",
            dependencies: [
                "SDCore",
                .product(name: "TerminalKit", package: "TerminalKit"),
                .product(name: "SwiftProtobuf", package: "swift-protobuf"),
            ],
            linkerSettings: [
                // What the Go runtime in SDCore calls.
                .linkedFramework("CoreFoundation"),
                .linkedFramework("Security"),
                .linkedLibrary("resolv"),
            ]
        ),
        .target(name: "Layout"),
        .testTarget(name: "LayoutTests", dependencies: ["Layout"]),
        .target(name: "Identity"),
        .testTarget(name: "IdentityTests", dependencies: ["Identity"]),
        .target(name: "Hosts"),
        .testTarget(name: "HostsTests", dependencies: ["Hosts"]),
        .target(name: "Snippets"),
        .testTarget(name: "SnippetsTests", dependencies: ["Snippets"]),
        .target(name: "Triggers"),
        .testTarget(name: "TriggersTests", dependencies: ["Triggers"]),
        .target(name: "Sync", dependencies: ["Hosts", "Snippets", "Triggers"]),
        .testTarget(name: "SyncTests", dependencies: ["Sync", "Hosts", "Snippets", "Triggers"]),
        .target(name: "Cloud", dependencies: ["Hosts"]),
        .testTarget(name: "CloudTests", dependencies: ["Cloud", "Hosts"]),
        .target(name: "HelpBook", dependencies: [.product(name: "Markdown", package: "swift-markdown")]),
        .testTarget(name: "HelpBookTests", dependencies: ["HelpBook"]),
        .target(name: "Push"),
        .testTarget(name: "PushTests", dependencies: ["Push"]),
        .testTarget(
            name: "SDCoreBridgeTests",
            dependencies: ["SDCoreBridge", .product(name: "TerminalKit", package: "TerminalKit")]
        ),
    ]
)
