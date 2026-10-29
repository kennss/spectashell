#!/bin/sh
# build-core.sh
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-10-30
#
# Purpose: builds SDCore.xcframework — the Go core (core/cmd/sdcore, with the engine) as a C
# archive for the iPhone and iPad, the iOS Simulator and the Mac (arm64 and x86_64), with the
# header and module map Swift imports it by (Docs/design/01-DESIGN.md §4.1).
#
# Usage: scripts/build-core.sh [--verify] [<out-dir>]   (default: client/sdTermKit/Frameworks)
#   <out-dir>/SDCore.xcframework
#   --verify   for the build, after the schemes' pre-action built it: a framework already built from
#              these sources passes; one that is not is built, and the build fails, saying to build
#              again (see the notes)
#
# Notes:
# - Skipped when <out-dir> already holds a framework built from the same sources: the hash of this
#   script, both modules' go.mod and go.sum, and every file of theirs that goes into the archive —
#   Go, cgo, C and embedded files, as `go list` names them — is kept beside it (Xcode runs this
#   script on every build). Until 2026-10-29 it was every non-test .go file, which left out the
#   shell integration scripts (shellinteg's go:embed): a changed script did not rebuild the core.
# - cgo builds with Xcode's clang and each SDK's -isysroot; deployment targets are the app's
#   (macOS 15, iOS 18).
# - Go's symbols are kept (no -s -w), so a crash report's Go frames are named (01-DESIGN.md §4.4).
# - Xcode builds it before it plans the build, in each scheme's build pre-action (client/project.yml):
#   the Swift package that links the framework checks it once, early, and run any later in the
#   build this script left the app linked to the previous core, and its bundle unsigned after its
#   keepers changed (2026-10-25). Xcode ignores a pre-action's failure, so the SDCore target runs
#   this again with --verify, which turns a framework not built from the current sources — the
#   pre-action failed, or the build was started without a scheme — into the build's error.

set -eu

verify=false
if [ "${1:-}" = "--verify" ]; then
	verify=true
	shift
fi
here=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-"$here/client/sdTermKit/Frameworks"}
cd "$here"

# Xcode runs build scripts with a minimal PATH.
PATH="$PATH:/opt/homebrew/bin:/usr/local/go/bin:/usr/local/bin"
command -v go >/dev/null || { echo "error: build-core.sh: Go is required (https://go.dev/dl/)" >&2; exit 1; }

# inputs lists the files of the core and the engine that go into the archive, for the iPhone and
# iPad and for the Mac.
inputs() {
	for goos in ios darwin; do
		(cd core && GOOS=$goos CGO_ENABLED=1 go list -deps -f '{{if .Module}}{{if or .Module.Main (eq .Module.Path "github.com/kennss/spectashell-keeper")}}{{$d := .Dir}}
{{- range .GoFiles}}{{$d}}/{{.}}{{"\n"}}{{end}}{{range .CgoFiles}}{{$d}}/{{.}}{{"\n"}}{{end}}
{{- range .CFiles}}{{$d}}/{{.}}{{"\n"}}{{end}}{{range .HFiles}}{{$d}}/{{.}}{{"\n"}}{{end}}
{{- range .EmbedFiles}}{{$d}}/{{.}}{{"\n"}}{{end}}{{end}}{{end}}' ./cmd/sdcore)
	done | LC_ALL=C sort -u
}
files=$(inputs)
[ -n "$files" ] || { echo "error: build-core.sh: go list named no sources" >&2; exit 1; }
hash=$( (cat scripts/build-core.sh engine/go.mod engine/go.sum core/go.mod core/go.sum
	echo "$files" | tr '\n' '\0' | xargs -0 cat) | shasum -a 256 | cut -c1-16)
framework="$out/SDCore.xcframework"
if [ -f "$out/SDCore.hash" ] && [ "$(cat "$out/SDCore.hash")" = "$hash" ] && [ -d "$framework" ]; then
	exit 0
fi

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# archive <name> <goos> <goarch> <sdk> <clang target flags>
archive() {
	name=$1 goos=$2 goarch=$3 sdk=$4 flags=$5
	sysroot=$(xcrun --sdk "$sdk" --show-sdk-path)
	clang=$(xcrun --sdk "$sdk" -f clang)
	(cd core && env CGO_ENABLED=1 GOOS="$goos" GOARCH="$goarch" \
		CC="$clang -isysroot $sysroot $flags" CGO_CFLAGS="-isysroot $sysroot $flags" \
		CGO_LDFLAGS="-isysroot $sysroot $flags" \
		go build -trimpath -buildmode=c-archive -o "$work/$name/libsdcore.a" ./cmd/sdcore)
}

archive ios ios arm64 iphoneos "-arch arm64 -miphoneos-version-min=18.0"
archive sim ios arm64 iphonesimulator "-arch arm64 -target arm64-apple-ios18.0-simulator"
archive mac-arm64 darwin arm64 macosx "-arch arm64 -mmacosx-version-min=15.0"
archive mac-amd64 darwin amd64 macosx "-arch x86_64 -mmacosx-version-min=15.0"
mkdir -p "$work/mac"
lipo -create "$work/mac-arm64/libsdcore.a" "$work/mac-amd64/libsdcore.a" -output "$work/mac/libsdcore.a"

mkdir -p "$work/headers"
cp "$work/mac-arm64/libsdcore.h" "$work/headers/libsdcore.h"
cat > "$work/headers/module.modulemap" <<'MODULEMAP'
module SDCore {
    header "libsdcore.h"
    export *
}
MODULEMAP

rm -rf "$framework"
mkdir -p "$out"
xcodebuild -create-xcframework \
	-library "$work/ios/libsdcore.a" -headers "$work/headers" \
	-library "$work/sim/libsdcore.a" -headers "$work/headers" \
	-library "$work/mac/libsdcore.a" -headers "$work/headers" \
	-output "$framework" >/dev/null
echo "$hash" > "$out/SDCore.hash"
echo "build-core.sh: built $framework ($hash)"
if $verify; then
	echo "error: SDCore.xcframework was not built from the current Go sources when this build began" \
		"(the scheme's pre-action builds it); it is built now: build again, so the app links it." >&2
	exit 1
fi
