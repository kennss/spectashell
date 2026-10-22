#!/bin/sh
# protoc-gen-swift.sh
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-10-23
#
# Purpose: prints the path of protoc-gen-swift at the version the Swift packages pin
# (swift-protobuf 1.39.0), building it once from Apple's source into .build/tools.
#
# Usage: scripts/protoc-gen-swift.sh   → /…/sdTerm/.build/tools/protoc-gen-swift-1.39.0
#
# Notes:
# - The app layer's messages (core.proto) import the engine's, whose Swift types live in another
#   module (TerminalKit); only a local plugin can be given the file that maps one to the other
#   (ProtoPathModuleMappings), which buf's remote plugin cannot read.
# - The version must match swift-protobuf in client/*/Package.swift; bump them together.
# - Built with Xcode's Swift (xcrun): a `swift` found first on PATH (swiftly's, say) may not match
#   the SDK.

set -eu
version=1.39.0
here=$(cd "$(dirname "$0")/.." && pwd)
tools="$here/.build/tools"
plugin="$tools/protoc-gen-swift-$version"
if [ ! -x "$plugin" ]; then
	src="$tools/swift-protobuf-$version"
	rm -rf "$src"
	mkdir -p "$tools"
	git clone --quiet --depth 1 --branch "$version" https://github.com/apple/swift-protobuf.git "$src" >&2
	xcrun swift build --package-path "$src" -c release --product protoc-gen-swift >&2
	cp "$src/.build/release/protoc-gen-swift" "$plugin"
fi
echo "$plugin"
