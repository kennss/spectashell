#!/bin/sh
# check.sh
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-10-23
#
# Purpose: runs every check of the repository (AGENTS.md): the protobuf files (buf lint), the
# generated code being up to date, the engine's and the core's Go (vet, tests with the race
# detector), the engine's independence (Docs/DESIGN.md §3.2) and the licences (§8.1); with
# --client, the Swift packages' tests too (a Mac with Xcode).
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
# Its go.mod may require only what the allowed list names; its packages import none of the core's.
if (cd engine && go list -deps ./... | grep -q 'github.com/kennss/sdTerm/core'); then
	echo "check.sh: the engine imports the app layer (Docs/DESIGN.md §3.2)" >&2
	exit 1
fi
if grep -q '\.package(path:' client/TerminalKit/Package.swift; then
	echo "check.sh: TerminalKit depends on a local package (Docs/DESIGN.md §3.2)" >&2
	exit 1
fi

echo "== Go"
for module in engine core; do
	(cd "$module" && go vet ./... && go test -race ./...)
done

echo "== licences"
python3 scripts/check-licences.py

if [ "${1:-}" = "--client" ]; then
	echo "== Swift"
	scripts/build-core.sh
	(cd client/TerminalKit && xcrun swift test)
	(cd client/sdTermKit && xcrun swift test)
fi
echo "check.sh: all passed"
