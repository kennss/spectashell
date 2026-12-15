#!/usr/bin/env bash
# publish-mac.sh
# Author: Kennt Kim
# Created: 2026-12-16 · Last updated: 2026-12-16
#
# Purpose: publishes the Mac release scripts/release-mac.sh made as a GitHub release of
# kennss/spectashell (Docs/design/01-DESIGN.md §8.2): tagged v<version>-<build> at the commit it was
# built from, with its DMG twice — under its own name, which the appcast's update points at, and
# as SpectaShell.dmg, which the website's Download buttons reach through
# releases/latest/download/SpectaShell.dmg — then checks that both downloads give the DMG's bytes.
# The appcast goes to the website after this, by hand, so it never offers a download not there yet.
#
# Usage: scripts/publish-mac.sh <notes.md>   the release's notes, in Markdown
#
# Notes:
# - Only when Kennt calls a release: the release is public at once, and the website's buttons serve
#   its DMG from then on.
# - Not part of release-mac.sh: the website's demo builds with it too (scripts/site-media/shoot.sh
#   desk), and that build must never be published.
# - The tag carries the build, as the DMG's name does: a version is released in several builds
#   (0.9.0 in builds 2 to 13).
# - The release is made at the commit release-mac.sh wrote to .build/release-mac/commit, which must
#   be on origin's main (GitHub makes the tag there); a build with changes not committed ("dirty")
#   is refused, since its source could not be read.
# - Marked the latest release, never a pre-release: releases/latest skips pre-releases, so the
#   buttons would keep the previous DMG.

set -euo pipefail

cd "$(dirname "$0")/.."

REPO="kennss/spectashell"
OUT=".build/release-mac"
NOTES="${1:-}"
[ -s "$NOTES" ] || { echo "usage: scripts/publish-mac.sh <notes.md> (the release's notes)" >&2; exit 1; }

shopt -s nullglob
dmgs=("$OUT"/SpectaShell-*-*.dmg)
[ "${#dmgs[@]}" = 1 ] || { echo "publish-mac: ${#dmgs[@]} DMGs in $OUT, not one (scripts/release-mac.sh)" >&2; exit 1; }
DMG="${dmgs[0]}"
NAME="$(basename "$DMG")"
rest="${NAME#SpectaShell-}"
rest="${rest%.dmg}"
VERSION="${rest%-*}"
BUILD="${rest##*-}"
TAG="v$VERSION-$BUILD"
URL="https://github.com/$REPO/releases/download/$TAG/$NAME"
LATEST="https://github.com/$REPO/releases/latest/download/SpectaShell.dmg"
APPCAST="$OUT/appcast/appcast.xml"
echo "==> SpectaShell $VERSION ($BUILD), $TAG"

echo "==> Checking what is published"
xcrun stapler validate "$DMG" >/dev/null || { echo "publish-mac: $NAME is not notarized and stapled" >&2; exit 1; }
grep -qF "url=\"$URL\"" "$APPCAST" || { echo "publish-mac: $APPCAST does not offer $URL" >&2; exit 1; }
COMMIT="$(cat "$OUT/commit" 2>/dev/null || true)"
[[ "$COMMIT" =~ ^[0-9a-f]{40}$ ]] \
  || { echo "publish-mac: no commit the build was made from ($OUT/commit: ${COMMIT:-none}; the notes)" >&2; exit 1; }
git fetch -q origin main
git merge-base --is-ancestor "$COMMIT" origin/main \
  || { echo "publish-mac: $COMMIT is not on origin's main; push it first" >&2; exit 1; }
if gh release view "$TAG" -R "$REPO" >/dev/null 2>&1; then
  echo "publish-mac: $TAG is released already" >&2; exit 1
fi

echo "==> The release"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
cp "$DMG" "$stage/$NAME"
cp "$DMG" "$stage/SpectaShell.dmg"
gh release create "$TAG" -R "$REPO" --target "$COMMIT" --title "SpectaShell $VERSION ($BUILD)" \
  --notes-file "$NOTES" --latest "$stage/$NAME" "$stage/SpectaShell.dmg"

echo "==> Checking the downloads"
sum="$(shasum -a 256 "$DMG" | cut -d' ' -f1)"
for url in "$URL" "$LATEST"; do
  got="$(curl -fsSL "$url" | shasum -a 256 | cut -d' ' -f1)"
  [ "$got" = "$sum" ] || { echo "publish-mac: $url does not give $NAME" >&2; exit 1; }
  echo "  ✓ $url"
done

echo "==> Done. Next: $APPCAST to the website's /spectashell/appcast.xml (01-DESIGN.md §8.2)"
