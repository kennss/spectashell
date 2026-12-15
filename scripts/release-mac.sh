#!/usr/bin/env bash
# release-mac.sh
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-12-16
#
# Purpose: makes the Mac app people download (AGENTS.md: the Mac app is distributed directly,
# Developer ID, notarized, not sandboxed): archive the Release build, export it signed with the
# Developer ID certificate against the production iCloud and push, check every signature and
# entitlement in it, notarize and staple the app, then a DMG of it, signed, notarized and stapled,
# and the appcast that offers it to the copies already installed (Sparkle 2, Updater.swift).
# Publishing them is scripts/publish-mac.sh's, then the website's.
#
# Usage: scripts/release-mac.sh                    (writes .build/release-mac/SpectaShell-<version>-<build>.dmg
#                                                   and .build/release-mac/appcast/appcast.xml)
#   SKIP_NOTARIZE=1 scripts/release-mac.sh         build, sign and check only, without Apple's notary
#   NOTARY_PROFILE=<name> scripts/release-mac.sh   another notarytool keychain profile
#
# Notes:
# - Notarizing uses a notarytool keychain profile, "WhisPlayInfo-notary" on Kennt's Mac (the same
#   team, 8677QL77VJ, as SiliconScope and SpectArk, whose releases use it). Made once with
#   `xcrun notarytool store-credentials <name> --apple-id <id> --team-id 8677QL77VJ` and an
#   app-specific password; nothing of it is in the repository.
# - iCloud and push: a debug build uses CloudKit's development environment and APNs' sandbox; the
#   export sets both to production (iCloudContainerEnvironment; the Developer ID profile's
#   aps-environment), which the check below insists on — a download on the development container
#   would sync with no one (06-SYNC.md §1).
# - The keepers are app bundles, SpectaShell Keeper (02-CONNECTIONS.md §1), signed by
#   scripts/build-keepers.sh in the build — Developer ID, the hardened runtime and, in Release, a
#   secure timestamp: the one in Contents/Helpers, and those the app puts on Macs, in gzipped tars
#   (Contents/Resources/keepers/*-darwin-*.app.tar.gz). The check below unpacks those and requires
#   all of them so signed, as the notary does — it opens the tars, and refused the app while the
#   keepers in them were signed ad hoc (2026-11-01) — and keepers/SHA256SUMS to name their
#   executables' checksums, the ones the security page publishes. Until 2026-11-07 the keepers were
#   lone binaries, signed again here after the export.
# - Sparkle.framework is embedded and signed by the export; the check below requires each of its
#   executables (the framework, Autoupdate, Updater.app, its XPC services) signed as the app is, as
#   the notary does. The archive resolves its packages into $OUT/packages, so Sparkle's tools are at
#   a known place.
# - The appcast: generate_appcast signs the notarized DMG with SpectaShell's EdDSA key (Sparkle's
#   keychain account "spectashell", made with generate_keys; never in the repository) and writes
#   appcast.xml for SUFeedURL, its download the DMG of the GitHub release v<version>-<build>, which
#   scripts/publish-mac.sh makes; the appcast goes to the website by hand after it, so it never
#   offers a download not there yet (Docs/design/01-DESIGN.md §8.2). Until 0.9.0 (13) the DMGs were
#   on the website too, under /spectashell/download/. Without the key the release stops before the
#   appcast.
# - The commit the release is built from is written to $OUT/commit, for publish-mac.sh's tag; with
#   changes not committed, "dirty" instead, and publish-mac.sh refuses it, since its source could
#   not be read.
# - The key reaches generate_appcast through generate_keys, the program that made it and so the one
#   the keychain lets read it without asking: exported into a folder of this user's alone (mktemp
#   -d), read on standard input, and erased at once, even on failure. generate_appcast reading the
#   keychain itself needs the user to allow it in a dialog, which a script run without a screen
#   cannot show (2026-11-02: errSecInteractionNotAllowed, -25308, and no appcast).

set -euo pipefail

cd "$(dirname "$0")/.."

TEAM_ID="8677QL77VJ"
DEV_ID="Developer ID Application: YONG SOO KIM (${TEAM_ID})"
NOTARY_PROFILE="${NOTARY_PROFILE:-WhisPlayInfo-notary}"
# RELEASE_MAC_OUT: another folder for the build, which this script empties first — the website's demo (shoot.sh desk),
# so a build for its pictures leaves the release's own files alone.
OUT="${RELEASE_MAC_OUT:-.build/release-mac}"
ARCHIVE="$OUT/SpectaShell.xcarchive"
EXPORT="$OUT/export"
APP="$EXPORT/SpectaShell.app"
PACKAGES="$OUT/packages"
SPARKLE_BIN="$PACKAGES/artifacts/sparkle/Sparkle/bin"
SPARKLE_ACCOUNT="spectashell"
RELEASES="https://github.com/kennss/spectashell/releases/download"

rm -rf "$OUT"
mkdir -p "$OUT"

if [ -z "$(git status --porcelain --untracked-files=no)" ]; then
  git rev-parse HEAD >"$OUT/commit"
else
  echo dirty >"$OUT/commit"
fi

echo "==> The project, from client/project.yml"
(cd client && xcodegen generate >/dev/null)

echo "==> Archiving the Release build"
xcodebuild archive -project client/sdTerm.xcodeproj -scheme sdTerm-macOS -configuration Release \
  -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" -allowProvisioningUpdates \
  -clonedSourcePackagesDirPath "$PACKAGES" \
  >"$OUT/archive.log" 2>&1 || { tail -30 "$OUT/archive.log"; exit 1; }
"$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p >/dev/null 2>&1 \
  || { echo "release-mac: no Sparkle key for \"$SPARKLE_ACCOUNT\" in the keychain (the notes)" >&2; exit 1; }

echo "==> Exporting, signed with Developer ID, for production iCloud and push"
cat >"$OUT/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>developer-id</string>
  <key>teamID</key><string>${TEAM_ID}</string>
  <key>signingStyle</key><string>automatic</string>
  <key>iCloudContainerEnvironment</key><string>Production</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates \
  >"$OUT/export.log" 2>&1 || { tail -30 "$OUT/export.log"; exit 1; }
[ -d "$APP" ] || { echo "release-mac: no $APP after the export" >&2; exit 1; }

echo "==> Unpacking the keepers for Mac hosts"
keepers="$APP/Contents/Resources/keepers"
work="$OUT/keepers"
mkdir -p "$work"
for tgz in "$keepers"/spectashell-keeper-darwin-*.app.tar.gz; do
  name="$(basename "$tgz" .app.tar.gz)"
  mkdir -p "$work/$name"
  tar -xzf "$tgz" -C "$work/$name"
done

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist")"
echo "==> SpectaShell $VERSION ($BUILD)"

echo "==> Checking signatures and entitlements"
codesign --verify --deep --strict "$APP"
fail=0
check_signed() { # <path> <what>: Developer ID, hardened runtime, a secure timestamp
  local info
  info="$(codesign -dvv "$1" 2>&1)"
  if ! grep -q "Authority=$DEV_ID" <<<"$info"; then echo "  ✗ $2: not signed with $DEV_ID"; fail=1; fi
  if ! grep -q "flags=.*runtime" <<<"$info"; then echo "  ✗ $2: not under the hardened runtime"; fail=1; fi
  if ! grep -q "^Timestamp=" <<<"$info"; then echo "  ✗ $2: no secure timestamp"; fail=1; fi
}
check_signed "$APP" "the app"
check_signed "$APP/Contents/Helpers/spectashell-keeper.app" "the keeper in Helpers"
for d in "$work"/spectashell-keeper-darwin-*; do
  name="$(basename "$d")"
  check_signed "$d/spectashell-keeper.app" "$name for Mac hosts"
  codesign --verify --strict "$d/spectashell-keeper.app" || { echo "  ✗ $name: its signature does not verify"; fail=1; }
  sum="$(shasum -a 256 "$d/spectashell-keeper.app/Contents/MacOS/spectashell-keeper" | cut -d' ' -f1)"
  grep -q "^$sum  $name$" "$keepers/SHA256SUMS" || { echo "  ✗ $name: keepers/SHA256SUMS does not name its executable"; fail=1; }
done
for ext in "$APP"/Contents/PlugIns/*.appex; do
  [ -e "$ext" ] && check_signed "$ext" "$(basename "$ext")"
done
sparkle="$APP/Contents/Frameworks/Sparkle.framework"
[ -d "$sparkle" ] || { echo "  ✗ no Sparkle.framework in the app"; fail=1; }
check_signed "$sparkle" "Sparkle.framework"
for part in "$sparkle"/Versions/Current/Autoupdate "$sparkle"/Versions/Current/Updater.app \
  "$sparkle"/Versions/Current/XPCServices/*.xpc; do
  [ -e "$part" ] && check_signed "$part" "Sparkle's $(basename "$part")"
done
entitlements="$(codesign -d --entitlements :- "$APP" 2>/dev/null)"
want() { # <key> <value>: the app's entitlement has it
  if ! /usr/bin/python3 -c 'import plistlib,sys; d=plistlib.loads(sys.stdin.buffer.read()); sys.exit(0 if d.get(sys.argv[1])==sys.argv[2] else 1)' "$1" "$2" <<<"$entitlements"; then
    echo "  ✗ the app's $1 is not $2"; fail=1
  fi
}
want com.apple.developer.icloud-container-environment Production
want com.apple.developer.aps-environment production
[ "$fail" = 0 ] || { echo "release-mac: the export is not what a release must be" >&2; exit 1; }
echo "  ✓ Developer ID, hardened runtime and timestamps; production iCloud and push"

if [ "${SKIP_NOTARIZE:-0}" = 1 ]; then
  echo "==> Not notarized (SKIP_NOTARIZE=1): $APP"
  exit 0
fi

echo "==> Notarizing the app"
ditto -c -k --keepParent "$APP" "$OUT/SpectaShell.zip"
xcrun notarytool submit "$OUT/SpectaShell.zip" --keychain-profile "$NOTARY_PROFILE" --wait | tee "$OUT/notary-app.log"
grep -q "status: Accepted" "$OUT/notary-app.log" || { echo "release-mac: the app was not accepted (notarytool log <id>)" >&2; exit 1; }
xcrun stapler staple "$APP"
spctl --assess --type execute --verbose "$APP"

echo "==> The DMG"
STAGING="$OUT/dmg"
# Named by its build too: a version's later build is a file of its own on the site, beside the one already there
# (2026-11-02: 0.9.0 (2) would have taken 0.9.0 (1)'s name).
DMG="$OUT/SpectaShell-$VERSION-$BUILD.dmg"
mkdir -p "$STAGING"
ditto "$APP" "$STAGING/SpectaShell.app"
ln -s /Applications "$STAGING/Applications"
hdiutil create -volname "SpectaShell $VERSION" -srcfolder "$STAGING" -ov -format UDZO "$DMG" >/dev/null
codesign --force --sign "$DEV_ID" --timestamp "$DMG"

echo "==> Notarizing the DMG"
xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait | tee "$OUT/notary-dmg.log"
grep -q "status: Accepted" "$OUT/notary-dmg.log" || { echo "release-mac: the DMG was not accepted" >&2; exit 1; }
xcrun stapler staple "$DMG"
xcrun stapler validate "$DMG"
spctl --assess --type open --context context:primary-signature --verbose "$DMG"

echo "==> The appcast"
APPCAST="$OUT/appcast"
mkdir -p "$APPCAST"
cp "$DMG" "$APPCAST/"
keydir="$(mktemp -d)"
trap 'rm -P -f "$keydir/key" 2>/dev/null; rm -rf "$keydir"' EXIT
"$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -x "$keydir/key" >/dev/null
"$SPARKLE_BIN/generate_appcast" --ed-key-file - --download-url-prefix "$RELEASES/v$VERSION-$BUILD/" "$APPCAST" <"$keydir/key"
rm -P -f "$keydir/key"
grep -q "sparkle:edSignature" "$APPCAST/appcast.xml" || { echo "release-mac: the appcast's update is not signed" >&2; exit 1; }

echo "==> Done: $DMG and $APPCAST/appcast.xml"
shasum -a 256 "$DMG"
if [ "$(cat "$OUT/commit")" = dirty ]; then
  echo "  (built with changes not committed: scripts/publish-mac.sh will refuse it)"
fi
echo "Next, when Kennt calls the release: scripts/publish-mac.sh <notes.md>"
