#!/bin/sh
# build-keeper.sh
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-10-23
#
# Purpose: builds sdterm-keeper (core/cmd/sdterm-keeper), the program that holds a shell
# (Docs/DESIGN.md §5.1): for the Mac app's local shells, one universal binary (arm64 and x86_64).
#
# Usage: scripts/build-keeper.sh <out-dir> <build>
#   <out-dir>/sdterm-keeper        universal macOS binary; Xcode copies it into
#                                  Contents/Helpers and signs it with the app
#
# Notes:
# - Built with cgo, with Xcode's clang and the macOS SDK: on the Mac the keeper reads what runs in
#   its shell through libproc (engine/paneinfo), which only C reaches. The Linux keepers for hosts
#   (M3) are built without cgo, static; paneinfo reads /proc there.
# - <build> is recorded in the binary (main.build) and in each keeper's description.
# - Skipped when <out-dir> already holds a binary of the same build and sources (the hash of this
#   script, both go.mod and go.sum, and every non-test .go file of engine/ and core/).
# - The Linux builds for hosts (x86_64 and aarch64, static) come with M3 (DESIGN.md §5.3, §9).

set -eu

here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:?usage: build-keeper.sh <out-dir> <build>}
build=${2:?usage: build-keeper.sh <out-dir> <build>}
cd "$here"

PATH="$PATH:/opt/homebrew/bin:/usr/local/go/bin:/usr/local/bin"
command -v go >/dev/null || { echo "error: build-keeper.sh: Go is required (https://go.dev/dl/)" >&2; exit 1; }

hash=$( (echo "$build"; cat scripts/build-keeper.sh engine/go.mod engine/go.sum core/go.mod core/go.sum
	find engine core -name '*.go' ! -name '*_test.go' | LC_ALL=C sort | xargs cat) | shasum -a 256 | cut -c1-16)
if [ -f "$out/sdterm-keeper.hash" ] && [ "$(cat "$out/sdterm-keeper.hash")" = "$hash" ] && [ -x "$out/sdterm-keeper" ]; then
	exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sysroot=$(xcrun --sdk macosx --show-sdk-path)
clang=$(xcrun --sdk macosx -f clang)
for arch in arm64 amd64; do
	flags="-arch $([ $arch = amd64 ] && echo x86_64 || echo arm64) -mmacosx-version-min=15.0"
	(cd core && env CGO_ENABLED=1 GOOS=darwin GOARCH=$arch CC="$clang -isysroot $sysroot $flags" \
		go build -trimpath -ldflags "-X main.build=$build" -o "$work/sdterm-keeper-$arch" ./cmd/sdterm-keeper)
done
mkdir -p "$out"
lipo -create "$work/sdterm-keeper-arm64" "$work/sdterm-keeper-amd64" -output "$out/sdterm-keeper"
echo "$hash" > "$out/sdterm-keeper.hash"
echo "build-keeper.sh: built $out/sdterm-keeper ($build)"
