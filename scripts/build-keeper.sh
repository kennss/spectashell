#!/bin/sh
# build-keeper.sh
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-10-23
#
# Purpose: builds sdterm-keeper (core/cmd/sdterm-keeper), the program that holds a shell
# (Docs/DESIGN.md §5.1, §5.3): for the Mac app's local shells, one universal binary (arm64 and
# x86_64); and for hosts, one gzipped binary per system and machine, which the core puts there.
#
# Usage: scripts/build-keeper.sh <out-dir> <build>
#   <out-dir>/sdterm-keeper        universal macOS binary; Xcode copies it into
#                                  Contents/Helpers and signs it with the app
#   <out-dir>/hosts/sdterm-keeper-<goos>-<goarch>.gz
#                                  linux-amd64, linux-arm64, darwin-arm64, darwin-amd64; the app
#                                  carries them as resources (keepers/), for the core to install
#   <out-dir>/hosts/build          the keepers' build id, which the app gives the core (Start.build)
#
# Notes:
# - Built with cgo, with Xcode's clang and the macOS SDK: on the Mac the keeper reads what runs in
#   its shell through libproc (engine/paneinfo), which only C reaches. The Linux keepers for hosts
#   are built without cgo, static; paneinfo reads /proc there. The Mac hosts' are the same two
#   cgo binaries as the universal one, apart: a host is sent only its own machine's.
# - The keepers' build id is <build>, a dot, and the hash below: it names the folder a host's keeper
#   is installed in (~/.local/share/sdterm/<id>), so a keeper whose sources changed is a new build
#   there even when the app's version did not change. With <build> alone (2026-10-23: "0.1.0+1"),
#   a host kept the keeper first installed, whatever was built after. The id is recorded in the
#   binary (main.build) and in each keeper's description.
# - Skipped when <out-dir> already holds a binary of the same build and sources (the hash of this
#   script, both go.mod and go.sum, and every non-test .go file of engine/ and core/).
# - A binary built here for a Mac host is signed ad hoc by the linker, which an arm64 Mac requires
#   to run it.

set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:?usage: build-keeper.sh <out-dir> <build>}
build=${2:?usage: build-keeper.sh <out-dir> <build>}
cd "$here"

PATH="$PATH:/opt/homebrew/bin:/usr/local/go/bin:/usr/local/bin"
command -v go >/dev/null || { echo "error: build-keeper.sh: Go is required (https://go.dev/dl/)" >&2; exit 1; }

hash=$( (echo "$build"; cat scripts/build-keeper.sh engine/go.mod engine/go.sum core/go.mod core/go.sum
	find engine core -name '*.go' ! -name '*_test.go' | LC_ALL=C sort | xargs cat) | shasum -a 256 | cut -c1-16)
id="$build.$hash"
if [ -f "$out/sdterm-keeper.hash" ] && [ "$(cat "$out/sdterm-keeper.hash")" = "$hash" ] && [ -x "$out/sdterm-keeper" ] \
	&& [ -f "$out/hosts/sdterm-keeper-linux-amd64.gz" ] && [ -f "$out/hosts/build" ]; then
	exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sysroot=$(xcrun --sdk macosx --show-sdk-path)
clang=$(xcrun --sdk macosx -f clang)
for arch in arm64 amd64; do
	flags="-arch $([ $arch = amd64 ] && echo x86_64 || echo arm64) -mmacosx-version-min=15.0"
	(cd core && env CGO_ENABLED=1 GOOS=darwin GOARCH=$arch CC="$clang -isysroot $sysroot $flags" \
		go build -trimpath -ldflags "-X main.build=$id" -o "$work/sdterm-keeper-$arch" ./cmd/sdterm-keeper)
done
for arch in amd64 arm64; do
	(cd core && env CGO_ENABLED=0 GOOS=linux GOARCH=$arch \
		go build -trimpath -ldflags "-s -w -X main.build=$id" -o "$work/sdterm-keeper-linux-$arch" ./cmd/sdterm-keeper)
done
mkdir -p "$out/hosts"
lipo -create "$work/sdterm-keeper-arm64" "$work/sdterm-keeper-amd64" -output "$out/sdterm-keeper"
for target in linux-amd64 linux-arm64 darwin-arm64 darwin-amd64; do
	case $target in
	darwin-*) src="$work/sdterm-keeper-${target#darwin-}" ;;
	*) src="$work/sdterm-keeper-$target" ;;
	esac
	gzip -9 -n -c "$src" > "$out/hosts/sdterm-keeper-$target.gz"
done
echo "$id" > "$out/hosts/build"
echo "$hash" > "$out/sdterm-keeper.hash"
echo "build-keeper.sh: built $out/sdterm-keeper ($id)"
