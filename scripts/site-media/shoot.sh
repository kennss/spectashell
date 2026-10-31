#!/bin/sh
# shoot.sh
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-01
#
# Purpose: records the website's scenes (scripts/site-media/README.md): each a UI test of
# client/sdTermUITests/SiteScenes.swift played in a simulator of its own against the demo host
# (studio.sh), the screen recorded while the scene says so, then made a web video and its poster.
#
# Usage: scripts/site-media/shoot.sh prepare <ipad|iphone>   the simulator, built app, demo host
#        scripts/site-media/shoot.sh setup <ipad|iphone>     the demo host in the app's host book
#        scripts/site-media/shoot.sh scene <ipad|iphone> <Scene>   records testScene<Scene>
#   .build/site-media/out/<scene>.mp4 and <scene>.jpg
#
# Notes:
# - Each kind has a simulator of its own, named "iPad Pro" or "iPhone" (the name the app shows),
#   made once and found again by the UDID kept in .build/site-media/<kind>.udid: dark, its status
#   bar at 9:41 with a full battery, iCloud sync off in the app, so no demo data reaches an account.
# - A scene is two parts: its test (SiteScenes.swift) gets it ready — a shell open, a command
#   running — against the app this script launched, and ends; then its take (take(), here) is
#   recorded, the script making the network go away and waiting. simctl's recorder gets no frames
#   while a UI test holds the simulator, so nothing is recorded during a test.
# - simctl writes a frame only when the screen changes: the encoding makes a steady 30 a second.

set -eu

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HERE="$ROOT/scripts/site-media"
STATE="$ROOT/.build/site-media"
DD="$STATE/dd"
OUT="$STATE/out"
RUNTIME=com.apple.CoreSimulator.SimRuntime.iOS-27-0

kind_type() {
	case "$1" in
	ipad) echo com.apple.CoreSimulator.SimDeviceType.iPad-Pro-13-inch-M5-12GB ;;
	iphone) echo com.apple.CoreSimulator.SimDeviceType.iPhone-17-Pro ;;
	*) echo "shoot: ipad or iphone, not $1" >&2; exit 2 ;;
	esac
}
kind_name() { case "$1" in ipad) echo "iPad Pro" ;; iphone) echo "iPhone" ;; esac; }

# The kind's simulator, made the first time.
udid() {
	file="$STATE/$1.udid"
	if [ -f "$file" ] && xcrun simctl list devices | grep -q "$(cat "$file")"; then
		cat "$file"
		return
	fi
	mkdir -p "$STATE"
	xcrun simctl create "$(kind_name "$1")" "$(kind_type "$1")" "$RUNTIME" >"$file"
	cat "$file"
}

# The text size the terminal is recorded at: the app's own 14 points on an iPad is too small to read in a web
# video a third of the screen's width.
font_size() { case "$1" in ipad) echo 22 ;; iphone) echo 17 ;; esac; }

boot() {
	xcrun simctl boot "$1" 2>/dev/null || true
	xcrun simctl bootstatus "$1" -b >/dev/null
	xcrun simctl ui "$1" appearance dark
	xcrun simctl status_bar "$1" override --time "9:41" --batteryState charged --batteryLevel 100 \
		--wifiBars 3 --dataNetwork wifi
	xcrun simctl spawn "$1" defaults write ai.calidalab.sdterm sync.enabled -bool false
	[ -z "${2:-}" ] || xcrun simctl spawn "$1" defaults write ai.calidalab.sdterm terminal.fontSize -float "$(font_size "$2")"
}

prepare() {
	dev=$(udid "$1")
	boot "$dev" "$1"
	(cd "$ROOT/client" && xcodegen generate >/dev/null &&
		xcodebuild build-for-testing -project sdTerm.xcodeproj -scheme sdTerm-iOS -destination "id=$dev" \
			-derivedDataPath "$DD" -quiet)
	xcrun simctl install "$dev" "$DD/Build/Products/Debug-iphonesimulator/SpectaShell.app"
	# The app makes the device key at its first launch; the demo host is told it.
	xcrun simctl launch "$dev" ai.calidalab.sdterm >/dev/null
	sleep 6
	xcrun simctl terminate "$dev" ai.calidalab.sdterm || true
	"$HERE/studio.sh" authorize "$dev"
	"$HERE/studio.sh" up
	echo "shoot: $1 is $dev, ready"
}

# Runs testName on the kind's simulator against a running app: the test only gets the scene ready (it activates
# the app this script launched, so the app outlives it) and saves its steps in the scene's folder.
run() {
	kind=$1 test=$2 name=$3
	dev=$(udid "$kind")
	boot "$dev" "$kind"
	(cd "$ROOT/client" && xcodegen generate >/dev/null && xcodebuild build-for-testing -project sdTerm.xcodeproj \
		-scheme sdTerm-iOS -destination "id=$dev" -derivedDataPath "$DD" -quiet)
	# Every scene starts alike: no shell on the demo host, no tab the app would restore.
	"$HERE/studio.sh" fresh
	xcrun simctl terminate "$dev" ai.calidalab.sdterm 2>/dev/null || true
	data=$(xcrun simctl get_app_container "$dev" ai.calidalab.sdterm data)
	rm -f "$data/Library/Application Support/sdTerm/layout.json"
	dir="$STATE/scenes/$name"
	rm -rf "$dir"
	mkdir -p "$dir" "$OUT"
	xcrun simctl launch "$dev" ai.calidalab.sdterm >/dev/null
	sleep 3
	if ! (cd "$ROOT/client" && TEST_RUNNER_SDTERM_SCENE_DIR="$dir" xcodebuild test-without-building \
		-project sdTerm.xcodeproj -scheme sdTerm-iOS -destination "id=$dev" -derivedDataPath "$DD" \
		-only-testing "sdTermUITests/SiteScenes/$test" >"$dir/test.log" 2>&1); then
		grep -E "error:" "$dir/test.log" | head -5 >&2
		echo "shoot: $test failed; its steps are in $dir" >&2
		exit 1
	fi
}

# The take, recorded once the test is gone: simctl's recorder gets no frames while a UI test holds the simulator
# (2026-11-01: none for 18 of 19 seconds, whatever the test did), and records them at once after.
record_start() {
	xcrun simctl io "$1" recordVideo --codec=h264 --force "$2/raw.mp4" >"$2/recorder.log" 2>&1 &
	recorder=$!
	until grep -q "Recording started" "$2/recorder.log" 2>/dev/null; do
		if ! kill -0 "$recorder" 2>/dev/null; then
			# A recording left by a run cut short holds the recorder ("Host recording is already in progress",
			# 2026-11-01); shutting the simulator down ends it.
			cat "$2/recorder.log" >&2
			echo "shoot: the recorder did not start; xcrun simctl shutdown $1, then again" >&2
			exit 1
		fi
		sleep 0.1
	done
}

record_stop() {
	kill -INT "$recorder"
	wait "$recorder" || true
}

# Each scene's take: what happens while it is recorded, played by this script.
take() {
	dev=$(udid "$1") dir="$STATE/scenes/$3"
	case "$2" in
	Sessions)
		# The run goes on; the network goes for 5 seconds; the pane comes back, the run still going, once the app
		# tries again (a few seconds after the network is back).
		record_start "$dev" "$dir"
		sleep 4
		"$HERE/studio.sh" drop 5 >/dev/null
		sleep 15
		record_stop
		;;
	Notifications)
		# The Home Screen, until the notification the scene's command sends is due and a few seconds after; the
		# video starts 3 seconds before it is due (the test wrote when, in `due`).
		due=$(cut -d. -f1 "$dir/due")
		record_start "$dev" "$dir"
		started=$(date +%s)
		wait_for=$((due - started + 7))
		[ "$wait_for" -gt 0 ] || wait_for=7
		sleep "$wait_for"
		record_stop
		from=$((due - started - 3))
		[ "$from" -gt 0 ] || from=0
		echo "$from" >"$dir/trim"
		;;
	*) echo "shoot: no take for $2" >&2; exit 2 ;;
	esac
}

encode() {
	kind=$1 name=$2
	raw="$STATE/scenes/$name/raw.mp4"
	[ -f "$raw" ] || { echo "shoot: the scene recorded nothing" >&2; exit 1; }
	# The recorder writes a frame only when the screen changes; fps=30 makes a steady video of them, and ffmpeg
	# turns the picture as the recorder marked it.
	from=0
	[ -f "$STATE/scenes/$name/trim" ] && from=$(cat "$STATE/scenes/$name/trim")
	ffmpeg -loglevel error -y -ss "$from" -i "$raw" -vf "fps=30,scale='min(1920,iw)':-2:flags=lanczos" \
		-c:v libx264 -preset slow -crf 24 -pix_fmt yuv420p -movflags +faststart -an "$OUT/$name.mp4"
	ffmpeg -loglevel error -y -sseof -0.1 -i "$OUT/$name.mp4" -frames:v 1 -q:v 3 "$OUT/$name.jpg"
	echo "shoot: $OUT/$name.mp4 ($(du -h "$OUT/$name.mp4" | cut -f1)), poster $OUT/$name.jpg"
}

case "${1:-}" in
prepare) prepare "${2:?ipad or iphone}" ;;
setup) run "${2:?ipad or iphone}" testSetUpTheDemo setup ;;
scene)
	kind=${2:?ipad or iphone} scene=${3:?the scene, as SiteScenes.swift names it}
	name=$(echo "$scene" | tr '[:upper:]' '[:lower:]')-$kind
	run "$kind" "testScene$scene" "$name"
	take "$kind" "$scene" "$name"
	encode "$kind" "$name"
	;;
*)
	sed -n '9,13p' "$0" >&2
	exit 2
	;;
esac
