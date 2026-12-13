#!/bin/sh
# check.sh
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-12-13
#
# Purpose: runs every check of the repository (AGENTS.md): the protobuf files (buf lint), the
# generated code being up to date, the engine's, the core's and the push relay's Go (vet, tests
# with the race detector), the engine's independence (Docs/design/01-DESIGN.md §3.2) and the licences (§8.1); with
# --client, the Swift packages' tests, the Mac app's tests and a build of the iPad and iPhone app
# (a Mac with Xcode).
#
# Usage: scripts/check.sh [--client]

set -eu
here=$(cd "$(dirname "$0")/.." && pwd)
cd "$here"
PATH="$PATH:/opt/homebrew/bin:/usr/local/go/bin:/usr/local/bin"

echo "== protobuf"
buf lint
(cd engine && buf lint)

echo "== generated code is up to date"
gen_hash() { find engine/gen core/gen -name '*.pb.go' | LC_ALL=C sort | xargs cat | shasum -a 256; }
before=$(gen_hash)
(cd engine && go generate ./gen)
(cd core && go generate ./gen)
if [ "$(gen_hash)" != "$before" ]; then
	echo "check.sh: the generated Go code was out of date with proto/; it is regenerated now — commit it" >&2
	exit 1
fi

echo "== the engine depends on nothing above it"
# Its packages import nothing of sdTerm's, and none but the keeper program's own (host/, cmd/)
# import the keeper program's packages.
if (cd engine && go list -deps ./... | grep -q 'github.com/kennss/spectashell/'); then
	echo "check.sh: the engine imports the app layer (Docs/design/01-DESIGN.md §3.2)" >&2
	exit 1
fi
if (cd engine && go list -deps $(go list ./... | grep -v -e '/host/' -e '/cmd/') |
	grep -q -e 'spectashell-keeper/host/' -e 'spectashell-keeper/cmd/'); then
	echo "check.sh: the engine imports the keeper program's packages" \
		"(Docs/design/01-DESIGN.md §3.2)" >&2
	exit 1
fi
if grep -q '\.package(path:' client/TerminalKit/Package.swift; then
	echo "check.sh: TerminalKit depends on a local package (Docs/design/01-DESIGN.md §3.2)" >&2
	exit 1
fi

echo "== Go"
for module in engine core relay; do
	(cd "$module" && go vet ./... && go test -race ./...)
done

if command -v xcrun >/dev/null 2>&1; then
	echo "== the core builds for iOS"
	# GOOS=ios satisfies the darwin tag: Mac-only code (libproc) must stay out of the iPhone's build.
	(cd core && env GOOS=ios GOARCH=arm64 CGO_ENABLED=1 \
		CC="$(xcrun --sdk iphoneos -f clang) -isysroot $(xcrun --sdk iphoneos --show-sdk-path)" go build ./...)
fi

echo "== licences"
python3 scripts/check-licences.py

echo "== references to the design's sections"
python3 scripts/check-doc-refs.py

echo "== the website's manual can be made from the help"
manual=$(mktemp -d)
python3 scripts/build-manual.py "$manual"
rm -rf "$manual"

if [ "${1:-}" = "--client" ]; then
	echo "== Swift"
	scripts/build-core.sh
	# The core's Swift tests run real shells in keepers: a keeper of these sources, built for them.
	engine/scripts/build-keeper.sh .build/test-keeper check
	(cd client/TerminalKit && xcrun swift test)
	(cd client/sdTermKit && SDTERM_TEST_KEEPER="$here/.build/test-keeper/spectashell-keeper" xcrun swift test)
	(cd client && xcodegen generate >/dev/null && xcodebuild -project sdTerm.xcodeproj -scheme sdTerm-macOS \
		-destination 'platform=macOS' -derivedDataPath ../.build/xcode test -quiet)
	echo "== the iPad and iPhone app builds"
	(cd client && xcodebuild -project sdTerm.xcodeproj -scheme sdTerm-iOS -destination 'generic/platform=iOS' \
		-derivedDataPath ../.build/xcode-ios build -quiet)
fi
echo "check.sh: all passed"
