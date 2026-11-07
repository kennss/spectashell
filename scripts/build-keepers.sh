#!/bin/sh
# build-keepers.sh
# Author: Kennt Kim
# Created: 2026-11-07 · Last updated: 2026-11-07
#
# Purpose: builds the keepers the apps carry (engine/scripts/build-keeper.sh) signed by Calida Lab's
# Developer ID, so macOS keeps one privacy grant for "SpectaShell Keeper" on every Mac, across
# builds (Docs/design/02-CONNECTIONS.md §1). Run by the Mac and iOS apps' "Bundle" phases.
#
# Usage: scripts/build-keepers.sh <out-dir> <build> <configuration>
#
# Notes:
# - The identity is the keychain's "Developer ID Application: … (8677QL77VJ)", the team the apps
#   are signed by. The iOS app carries the Mac hosts' keepers too, so it is not the build's own
#   identity (an iOS one), and the Mac app's debug builds sign with Apple Development: the keepers
#   are signed by the same Developer ID in every build, so a grant made for one serves the others.
# - Release: the identity is required, with a secure timestamp (the Mac app is notarized, and a
#   release is what users run). Debug: without it the keepers are signed ad hoc, with a warning;
#   they run, and macOS asks again for each build.
# - The keychain must be unlocked: over SSH it is not, and codesign fails with
#   errSecInternalComponent (`security unlock-keychain` first).

set -eu

out=${1:?usage: build-keepers.sh <out-dir> <build> <configuration>}
build=${2:?usage: build-keepers.sh <out-dir> <build> <configuration>}
configuration=${3:?usage: build-keepers.sh <out-dir> <build> <configuration>}
here=$(cd "$(dirname "$0")/.." && pwd)

team=8677QL77VJ
identity=$(security find-identity -v -p codesigning |
	sed -n "s/.*\"\(Developer ID Application: .*($team)\)\"$/\1/p" | head -1)
if [ "$configuration" = Release ]; then
	[ -n "$identity" ] || { echo "error: build-keepers.sh: no Developer ID Application identity of team $team in the keychain" >&2; exit 1; }
	export KEEPER_SIGN_TIMESTAMP=1
elif [ -z "$identity" ]; then
	echo "warning: build-keepers.sh: no Developer ID of team $team; the keepers are signed ad hoc, and macOS asks again for each build" >&2
fi
if [ -n "$identity" ]; then
	export KEEPER_SIGN_IDENTITY="$identity"
fi
exec "$here/engine/scripts/build-keeper.sh" "$out" "$build"
