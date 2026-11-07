#!/usr/bin/env bash
# release-ios.sh
# Author: Kennt Kim
# Created: 2026-11-02 · Last updated: 2026-11-07
#
# Purpose: sends the iPad and iPhone app to App Store Connect, for TestFlight and then the App Store
# (01-DESIGN.md §8.2): archive the Release build, export it for the App Store against the
# production iCloud and push, check what the export signed, then upload that archive.
#
# Usage: scripts/release-ios.sh                 (archives, checks and uploads)
#   SKIP_UPLOAD=1 scripts/release-ios.sh        archive and check only; the .ipa is left in
#                                               .build/release-ios/export
#
# Notes:
# - Uploading uses the Apple ID signed in to Xcode (Settings › Accounts), through
#   -allowProvisioningUpdates, as the export's automatic signing does; nothing of it is in the
#   repository.
# - The build number is project.yml's CURRENT_PROJECT_VERSION, never changed by the export
#   (manageAppVersionAndBuildNumber off): the keepers' build id is made from it at build time
#   ("0.9.0+1.<hash>", build-keeper.sh), and App Store Connect renumbering the app after the build
#   would leave the app announcing one build while carrying keepers of another. App Store Connect
#   refuses a build number it already has, so each upload of a version raises it in project.yml.
# - iCloud and push: a debug build uses CloudKit's development environment and APNs' sandbox; the
#   App Store export uses production for both (iCloudContainerEnvironment; the App Store profile's
#   aps-environment), which the check below insists on, as release-mac.sh does — a TestFlight build
#   on the development container would sync with no one (06-SYNC.md §1).
# - The keepers the app puts on Macs (keepers/*-darwin-*.app.tar.gz) are app bundles signed by
#   Calida Lab's Developer ID in the build (scripts/build-keepers.sh), so macOS keeps one privacy
#   grant for them (02-CONNECTIONS.md §1); to the App Store they are data in a tar. The check below
#   unpacks them and requires that signature, with the hardened runtime and a timestamp.
# - Export compliance is answered in App Store Connect for each build (Docs/TODO), until the
#   questions the first upload asks are recorded and ITSAppUsesNonExemptEncryption can be set.

set -euo pipefail

cd "$(dirname "$0")/.."

TEAM_ID="8677QL77VJ"
OUT=".build/release-ios"
ARCHIVE="$OUT/SpectaShell.xcarchive"
EXPORT="$OUT/export"

rm -rf "$OUT"
mkdir -p "$OUT"

echo "==> The project, from client/project.yml"
(cd client && xcodegen generate >/dev/null)

echo "==> Archiving the Release build"
xcodebuild archive -project client/sdTerm.xcodeproj -scheme sdTerm-iOS -configuration Release \
  -destination 'generic/platform=iOS' -archivePath "$ARCHIVE" -allowProvisioningUpdates \
  >"$OUT/archive.log" 2>&1 || { tail -30 "$OUT/archive.log"; exit 1; }

options() { # <destination>: the export options, "export" to a folder or "upload" to App Store Connect
  cat <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$1</string>
  <key>teamID</key><string>${TEAM_ID}</string>
  <key>signingStyle</key><string>automatic</string>
  <key>iCloudContainerEnvironment</key><string>Production</string>
  <key>manageAppVersionAndBuildNumber</key><false/>
  <key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST
}

echo "==> Exporting for the App Store, for production iCloud and push"
options export >"$OUT/ExportOptions.plist"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$EXPORT" \
  -exportOptionsPlist "$OUT/ExportOptions.plist" -allowProvisioningUpdates \
  >"$OUT/export.log" 2>&1 || { tail -30 "$OUT/export.log"; exit 1; }
IPA="$(ls "$EXPORT"/*.ipa 2>/dev/null | head -1)"
[ -n "$IPA" ] || { echo "release-ios: no .ipa after the export" >&2; exit 1; }

echo "==> Checking what the export signed"
unpacked="$OUT/unpacked"
mkdir -p "$unpacked"
unzip -q "$IPA" -d "$unpacked"
APP="$(ls -d "$unpacked"/Payload/*.app | head -1)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Info.plist")"
BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Info.plist")"
echo "    SpectaShell $VERSION ($BUILD)"
fail=0
check() { # <bundle> <what> <key> <value>: the bundle's signed entitlement has it
  local entitlements
  entitlements="$(codesign -d --entitlements :- "$1" 2>/dev/null)"
  if ! /usr/bin/python3 -c 'import plistlib,sys; d=plistlib.loads(sys.stdin.buffer.read()); sys.exit(0 if d.get(sys.argv[1])==sys.argv[2] else 1)' "$3" "$4" <<<"$entitlements"; then
    echo "  ✗ $2: $3 is not $4"; fail=1
  fi
}
check "$APP" "the app" com.apple.developer.icloud-container-environment Production
check "$APP" "the app" aps-environment production
distribution() { # <bundle> <what>: signed with the Apple Distribution certificate
  local info
  # Read whole before grep: with pipefail, grep -q ending early fails codesign's pipe.
  info="$(codesign -dvv "$1" 2>&1)"
  grep -q "Authority=Apple Distribution" <<<"$info" || { echo "  ✗ $2 is not signed for distribution"; fail=1; }
}
distribution "$APP" "the app"
for ext in "$APP"/PlugIns/*.appex; do
  [ -e "$ext" ] && distribution "$ext" "$(basename "$ext")"
done
# The keepers the app carries were built for this build number (the notes).
keepers_build="$(cat "$APP/keepers/build" 2>/dev/null || true)"
case "$keepers_build" in
  "$VERSION+$BUILD."*) ;;
  *) echo "  ✗ the keepers are of build \"$keepers_build\", not $VERSION+$BUILD"; fail=1 ;;
esac
# The keepers for Macs: Developer ID bundles, whole (the notes).
for tgz in "$APP"/keepers/spectashell-keeper-darwin-*.app.tar.gz; do
  name="$(basename "$tgz" .app.tar.gz)"
  mkdir -p "$OUT/keepers/$name"
  tar -xzf "$tgz" -C "$OUT/keepers/$name"
  bundle="$OUT/keepers/$name/spectashell-keeper.app"
  info="$(codesign -dvv "$bundle" 2>&1)"
  grep -q "Authority=Developer ID Application: .*($TEAM_ID)" <<<"$info" || { echo "  ✗ $name is not signed with Developer ID"; fail=1; }
  grep -q "flags=.*runtime" <<<"$info" || { echo "  ✗ $name is not under the hardened runtime"; fail=1; }
  grep -q "^Timestamp=" <<<"$info" || { echo "  ✗ $name has no secure timestamp"; fail=1; }
  codesign --verify --strict "$bundle" || { echo "  ✗ $name: its signature does not verify"; fail=1; }
done
[ "$fail" = 0 ] || { echo "release-ios: the export is not what a release must be" >&2; exit 1; }
echo "  ✓ Apple Distribution; production iCloud and push; keepers $keepers_build, Developer ID for Macs"

if [ "${SKIP_UPLOAD:-0}" = 1 ]; then
  echo "==> Not uploaded (SKIP_UPLOAD=1): $IPA"
  exit 0
fi

echo "==> Uploading to App Store Connect"
options upload >"$OUT/UploadOptions.plist"
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath "$OUT/upload" \
  -exportOptionsPlist "$OUT/UploadOptions.plist" -allowProvisioningUpdates \
  >"$OUT/upload.log" 2>&1 || { tail -30 "$OUT/upload.log"; exit 1; }
grep -E "Upload succeeded|EXPORT SUCCEEDED|Uploaded" "$OUT/upload.log" | tail -3
echo "==> Done: SpectaShell $VERSION ($BUILD) sent; it appears in TestFlight once App Store Connect has processed it"
