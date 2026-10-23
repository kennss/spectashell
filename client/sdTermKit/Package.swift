// swift-tools-version: 6.0
//
//  @file        Package.swift
//  @description sdTermKit — sdTerm's app layer below its user interface (Docs/DESIGN.md §3.2): SDCoreBridge, which
//               links SDCore (the Go core, SDCore.xcframework) and speaks its messages, and Layout, the windows' tabs
//               and panes and how they are saved.
//  @author      Kennt Kim
//  @company     Calida Lab
//  @created     2026-10-23
//  @lastUpdated 2026-10-23
//
//  The app layer depends on the engine (TerminalKit), never the reverse. SDCore.xcframework is built by
//  scripts/build-core.sh into Frameworks/ (not committed); the app's build runs it first. swift-protobuf is pinned
//  exactly, to the protoc-gen-swift the generated code was made with (scripts/protoc-gen-swift.sh).
//

import PackageDescription

let package = Package(
    name: "sdTermKit",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [
        .library(name: "SDCoreBridge", targets: ["SDCoreBridge"]),
        .library(name: "Layout", targets: ["Layout"]),
    ],
    dependencies: [
        .package(path: "../TerminalKit"),
        .package(url: "https://github.com/apple/swift-protobuf.git", exact: "1.39.0"),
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
        .testTarget(
            name: "SDCoreBridgeTests",
            dependencies: ["SDCoreBridge", .product(name: "TerminalKit", package: "TerminalKit")]
        ),
    ]
)
