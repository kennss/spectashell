#!/bin/sh
# shoot.sh
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-20
#
# Purpose: records the website's scenes (scripts/site-media/README.md): each a UI test of
# client/sdTermUITests/SiteScenes.swift played in a simulator of its own against the demo host
# (studio.sh), the screen recorded while the scene says so, then made a web video and its poster.
#
# Usage: scripts/site-media/shoot.sh prepare <ipad|iphone>   the simulator, built app, demo host
#        scripts/site-media/shoot.sh setup <ipad|iphone>     the demo host in the app's host book
#        scripts/site-media/shoot.sh scene <ipad|iphone> <Scene>   records testScene<Scene>
#        scripts/site-media/shoot.sh pair <SameShell|Watch|NoWindow>  the iPad and the iPhone on one shell
#        scripts/site-media/shoot.sh stills                  the SSH Client page's pictures, with seed.py's data
#        scripts/site-media/shoot.sh firstlaunch             the app's first launch, on a simulator made for it
#        scripts/site-media/shoot.sh mac SameShell           the Mac (its demo mode), the iPad and the iPhone
#        scripts/site-media/shoot.sh desk                    the Overview's desk: the Mac's window of agents,
#                                                            the iPad's and the iPhone's screens before it
#        scripts/site-media/shoot.sh desk-compose <png>      the desk again from a window taken by hand
#        scripts/site-media/shoot.sh files                   SFTP's two panes and a drag between them (iPad)
#        scripts/site-media/shoot.sh scrollback              a pane's scrollback, restored (iPad)
#        scripts/site-media/shoot.sh switch                  Settings' Notify This Device turned on (iPhone)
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

# Builds the app and its tests for the kind's simulator.
build() {
	(cd "$ROOT/client" && xcodegen generate >/dev/null && xcodebuild build-for-testing -project sdTerm.xcodeproj \
		-scheme sdTerm-iOS -destination "id=$1" -derivedDataPath "$DD" -quiet)
}

# Runs one test of SiteScenes on a simulator, its steps saved in the folder it is given.
# (sh has no local variables: its own are t_*, so a caller's $dir and $dev stay theirs.)
test_in() {
	t_dev=$1 t_test=$2 t_dir=$3
	if ! (cd "$ROOT/client" && TEST_RUNNER_SDTERM_SCENE_DIR="$t_dir" xcodebuild test-without-building \
		-project sdTerm.xcodeproj -scheme sdTerm-iOS -destination "id=$t_dev" -derivedDataPath "$DD" \
		-only-testing "sdTermUITests/SiteScenes/$t_test" >"$t_dir/test.log" 2>&1); then
		grep -E "error:" "$t_dir/test.log" | head -5 >&2
		echo "shoot: $t_test failed; its steps are in $t_dir" >&2
		exit 1
	fi
}

# The app launched afresh on a simulator, with no tab to restore and seed.py's demo data, so every scene starts
# from the same world; the test then activates it, so it outlives the test.
launch_app() {
	xcrun simctl terminate "$1" ai.calidalab.sdterm 2>/dev/null || true
	data=$(xcrun simctl get_app_container "$1" ai.calidalab.sdterm data)
	rm -f "$data/Library/Application Support/sdTerm/layout.json"
	python3 "$HERE/seed.py" "$data" >/dev/null
	# No take's cue left from an earlier scene: a demo script would act on it at once.
	rm -f /Users/Shared/sam/.cue
	xcrun simctl launch "$1" ai.calidalab.sdterm >/dev/null
	sleep 3
}

# A scene's folder, empty.
scene_dir() {
	rm -rf "$STATE/scenes/$1"
	mkdir -p "$STATE/scenes/$1" "$OUT"
	echo "$STATE/scenes/$1"
}

# Runs testName on the kind's simulator against a running app: the test only gets the scene ready (it activates
# the app this script launched, so the app outlives it) and saves its steps in the scene's folder.
run() {
	kind=$1 test=$2 name=$3
	dev=$(udid "$kind")
	boot "$dev" "$kind"
	build "$dev"
	# Every scene starts alike: no shell on the demo host, no tab the app would restore.
	"$HERE/studio.sh" fresh
	dir=$(scene_dir "$name")
	launch_app "$dev"
	test_in "$dev" "$test" "$dir"
}

# The take, recorded once the test is gone: simctl's recorder gets no frames while a UI test holds the simulator
# (2026-11-01: none for 18 of 19 seconds, whatever the test did), and records them at once after.
# record_start <simulator> <folder> [file]: records to <folder>/<file> (raw.mp4), its recorder's pid in $recorder;
# record_stop writes the seconds it recorded beside it (<file>.seconds), which the recorder's file may not last.
record_start() {
	file=${3:-raw.mp4}
	echo "$2/$file $(date +%s)" >"$STATE/recording-$(basename "$file")"
	xcrun simctl io "$1" recordVideo --codec=h264 --force "$2/$file" >"$2/$file.log" 2>&1 &
	recorder=$!
	until grep -q "Recording started" "$2/$file.log" 2>/dev/null; do
		if ! kill -0 "$recorder" 2>/dev/null; then
			# A recording left by a run cut short holds the recorder ("Host recording is already in progress",
			# 2026-11-01); shutting the simulator down ends it.
			cat "$2/$file.log" >&2
			echo "shoot: the recorder did not start; xcrun simctl shutdown $1, then again" >&2
			exit 1
		fi
		sleep 0.1
	done
}

# record_stop [pid]: the recorder given, else the last one started.
record_stop() {
	pid=${1:-$recorder}
	kill -INT "$pid"
	wait "$pid" || true
	for note in "$STATE"/recording-*; do
		[ -f "$note" ] || continue
		read -r path started <"$note"
		[ -f "$path.seconds" ] || echo $(($(date +%s) - started)) >"$path.seconds"
		rm -f "$note"
	done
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
	TriggerNaN)
		# The dashboard in the pane in front; beside it the run's log, where the loss goes to nan on the cue: the
		# trigger lights the line, marks the pane, and notifies, as the pane is not the one looked at.
		rm -f /Users/Shared/sam/.cue
		record_start "$dev" "$dir"
		sleep 3
		touch /Users/Shared/sam/.cue
		sleep 9
		record_stop
		# Close on the banner, top centre, as it comes in.
		echo "3.8,ipad,0.27,0,0.46,0.13" >"$dir/zoom"
		;;
	PageTour)
		# The tour starts on its cue: the page opens beside the shell, is edited, reloaded and clicked through.
		rm -f /Users/Shared/sam/.cue
		record_start "$dev" "$dir"
		sleep 1.5
		touch /Users/Shared/sam/.cue
		sleep 45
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

# encode <kind> <name>: a scene's take in its device (compose.py), from its trim to the end it was recorded to.
encode() {
	kind=$1 name=$2
	raw="$STATE/scenes/$name/raw.mp4"
	[ -f "$raw" ] || { echo "shoot: the scene recorded nothing" >&2; exit 1; }
	from=0
	[ -f "$STATE/scenes/$name/trim" ] && from=$(cat "$STATE/scenes/$name/trim")
	seconds=$(python3 -c "print($(cat "$raw.seconds") - $from)")
	# A take may push in on what is too small to read (its `zoom`, compose.py's --zoom).
	zoom=""
	[ -f "$STATE/scenes/$name/zoom" ] && zoom="--zoom=$(cat "$STATE/scenes/$name/zoom")"
	python3 "$HERE/compose.py" --out "$OUT/$name.mp4" --$kind "$raw" --$kind-from "$from" --seconds "$seconds" $zoom \
		>/dev/null
	poster "$name"
}

# frames_video <folder of frames named by milliseconds> <out> [landscape]: a scene's own screenshots (SiteScenes'
# `frames`, and shoot.sh's beside a test) as a video, each shown until the next one's time; the last for half a
# second. A test's screenshot of a landscape iPad is the screen as the device holds it, upright: turned here.
frames_video() {
	python3 - "$1" "$2" "${3:-}" <<'PY'
import subprocess, sys
from pathlib import Path
from PIL import Image
folder, out, landscape = Path(sys.argv[1]), sys.argv[2], sys.argv[3] == "landscape"
shots = sorted(folder.glob("*.png"), key=lambda p: int(p.stem))
for shot in shots:
    image = Image.open(shot)
    if landscape and image.size[1] > image.size[0]:
        image.rotate(90, expand=True).save(shot)
times = [int(p.stem) / 1000 for p in shots]
lines = []
for i, shot in enumerate(shots):
    lines.append(f"file '{shot}'")
    lines.append(f"duration {(times[i + 1] - times[i]) if i + 1 < len(shots) else 0.5:.3f}")
lines.append(f"file '{shots[-1]}'")  # concat's last duration needs the file again
listing = folder / "frames.txt"
listing.write_text("\n".join(lines) + "\n")
subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-f", "concat", "-safe", "0", "-i", str(listing),
                "-vf", "fps=30", "-c:v", "libx264", "-crf", "18", "-pix_fmt", "yuv420p", out], check=True)
print(f"{times[-1] + 0.5:.2f}")
PY
}

# poster <name>: the video's last frame, its poster.
poster() {
	ffmpeg -loglevel error -y -sseof -0.1 -i "$OUT/$1.mp4" -frames:v 1 -q:v 3 "$OUT/$1.jpg"
	echo "shoot: $OUT/$1.mp4 ($(du -h "$OUT/$1.mp4" | cut -f1)), poster $OUT/$1.jpg"
}


# ---- Scenes of two devices: the iPad and the iPhone on one shell of the demo host (scripts/site-media/README.md).
# Each device's test gets it ready and ends; the takes are recorded after, both at once where both show.

# alone <recording> <seconds> <out>: the iPad's recording alone, in its device (compose.py).
alone() {
	python3 "$HERE/compose.py" --out "$3" --ipad "$1" --seconds "$2" >/dev/null
}

# together <iPad's> <iPhone's> <seconds> <out>: the two recorded at once, each in its device, at their true sizes.
together() {
	python3 "$HERE/compose.py" --out "$4" --ipad "$1" --iphone "$2" --seconds "$3" >/dev/null
}

# amber_at <recording>: the second at which the waiting amber first shows: the first frame the recorder wrote (one
# per change) with clearly more amber pixels (#f5b301 and its neighbours) than its first frame had.
amber_at() {
	frames="$STATE/frames"
	rm -rf "$frames"; mkdir -p "$frames"
	# showinfo logs at the info level; -fps_mode passthrough keeps one image per frame written.
	ffmpeg -loglevel info -i "$1" -vf showinfo -fps_mode passthrough "$frames/%d.png" 2>"$frames/info.txt"
	python3 - "$frames" <<'PY'
import re, sys
from pathlib import Path
from PIL import Image
folder = Path(sys.argv[1])
times = [float(t) for t in re.findall(r'pts_time:([0-9.]+)', (folder / 'info.txt').read_text())]
def amber(n):
    image = Image.open(folder / f'{n + 1}.png').convert('RGB')
    return sum(1 for r, g, b in image.getdata() if r > 200 and 120 < g < 200 and b < 90)
base = amber(0)
for n, t in enumerate(times[1:], 1):
    if amber(n) > base * 1.3 + 40:
        print(f'{t:.2f}')
        break
PY
}

# drawn_at <recording>: the second at which an app first drew after a black screen: the first frame the recorder
# wrote, after one that was nearly all black, that is not.
drawn_at() {
	frames="$STATE/frames"
	rm -rf "$frames"; mkdir -p "$frames"
	ffmpeg -loglevel info -i "$1" -vf showinfo -fps_mode passthrough "$frames/%d.png" 2>"$frames/info.txt"
	python3 - "$frames" <<'PY'
import re, sys
from pathlib import Path
from PIL import Image, ImageStat
folder = Path(sys.argv[1])
times = [float(t) for t in re.findall(r'pts_time:([0-9.]+)', (folder / 'info.txt').read_text())]
seen_black = False
for n, t in enumerate(times):
    image = Image.open(folder / f'{n + 1}.png').convert('L')
    # The status bar stays drawn on a black launch: below it, the screen.
    lit = sum(1 for v in image.crop((0, image.size[1] // 10, image.size[0], image.size[1])).getdata() if v > 60)
    if lit < 2000:
        seen_black = True
    elif seen_black:
        print(f'{t:.2f}')
        break
PY
}

# Parts joined into the scene's video, and its poster.
join() {
	out=$1; shift
	list="$STATE/join.txt"
	: >"$list"
	for part in "$@"; do echo "file '$part'" >>"$list"; done
	ffmpeg -loglevel error -y -f concat -safe 0 -i "$list" -c:v libx264 -preset slow -crf 24 -pix_fmt yuv420p \
		-movflags +faststart -an "$OUT/$out.mp4"
	poster "$out"
}

# Both simulators booted and built, the demo host's shells ended, and the iPad running the training (Sessions'
# test), the shell the iPhone then opens.
pair_ready() {
	ipad=$(udid ipad) iphone=$(udid iphone)
	boot "$ipad" ipad
	boot "$iphone" iphone
	build "$ipad"
	"$HERE/studio.sh" fresh
	dir=$(scene_dir "$1")
	mkdir -p "$dir/ipad" "$dir/iphone"
	launch_app "$ipad"
	test_in "$ipad" testSceneSessions "$dir/ipad"
	launch_app "$iphone"
}

pair() {
	case "$1" in
	SameShell)
		# The training on the iPad; then the iPhone opens the same shell, and the iPad's pane says another device
		# took it while the phone goes on with it.
		pair_ready same-shell
		record_start "$ipad" "$dir" ipad-1.mp4
		sleep 5
		record_stop
		test_in "$iphone" testSceneTakeOver "$dir/iphone"
		record_start "$ipad" "$dir" ipad-2.mp4; a=$recorder
		record_start "$iphone" "$dir" iphone-2.mp4; b=$recorder
		sleep 6
		record_stop "$a"; record_stop "$b"
		alone "$dir/ipad-1.mp4" 5 "$dir/part-1.mp4"
		together "$dir/ipad-2.mp4" "$dir/iphone-2.mp4" 6 "$dir/part-2.mp4"
		join same-shell "$dir/part-1.mp4" "$dir/part-2.mp4"
		;;
	Watch)
		# The iPhone watches the iPad's shell: the training goes on in both, the iPad keeping the keyboard.
		pair_ready watch
		test_in "$iphone" testSceneWatchIt "$dir/iphone"
		record_start "$ipad" "$dir" ipad.mp4; a=$recorder
		record_start "$iphone" "$dir" iphone.mp4; b=$recorder
		sleep 8
		record_stop "$a"; record_stop "$b"
		together "$dir/ipad.mp4" "$dir/iphone.mp4" 8 "$dir/part.mp4"
		join watch "$dir/part.mp4"
		;;
	NoWindow)
		# The iPad starts a deploy in a kept shell and its app quits: no window has the shell. On the iPhone's Hosts,
		# the shell's card turns amber when the deploy asks — at the next listing, within RunningShells.refreshEvery
		# (30 s) of the question, which the take cues and then waits for.
		ipad=$(udid ipad) iphone=$(udid iphone)
		boot "$ipad" ipad
		boot "$iphone" iphone
		build "$ipad"
		"$HERE/studio.sh" fresh
		dir=$(scene_dir no-window)
		mkdir -p "$dir/ipad" "$dir/iphone"
		launch_app "$ipad"
		test_in "$ipad" testSceneDeployStarts "$dir/ipad"
		xcrun simctl terminate "$ipad" ai.calidalab.sdterm
		launch_app "$iphone"
		test_in "$iphone" testSceneRunningList "$dir/iphone"
		rm -f /Users/Shared/sam/.cue
		record_start "$iphone" "$dir"
		sleep 2
		touch /Users/Shared/sam/.cue
		sleep 38
		record_stop
		# The take from 3 seconds before the card turned amber to 5 after.
		turned=$(amber_at "$dir/raw.mp4")
		[ -n "$turned" ] || { echo "shoot: the card never turned amber; see $dir/raw.mp4" >&2; exit 1; }
		from=$(python3 -c "print(max(0, $turned - 3))")
		# Close on the Running card, at the screen's top, as it turns.
		python3 "$HERE/compose.py" --out "$OUT/no-window.mp4" --iphone "$dir/raw.mp4" --iphone-from "$from" --seconds 8 \
			--zoom "3.3,iphone,0,0.08,1,0.36" >/dev/null
		poster no-window
		echo "shoot: the card turned amber at ${turned}s of the take"
		;;
	*) echo "shoot: no pair scene $1" >&2; exit 2 ;;
	esac
}

# ---- The Mac (the app's demo mode, client/sdTerm/Shared/DemoMode.swift): run apart from this Mac's user — its own
# files, settings, keys and keepers, no iCloud and no push — on macdemo.py's world, and recorded by its window alone.

# The demo is the Release build, signed with the Developer ID as the installed app is (release-mac.sh, not notarized),
# and kept outside ~/Desktop, where the repository may be. macOS keeps one privacy grant a bundle id, checked against
# the signature it was given to: a Debug build, of the app's bundle id but another signature, asking for the Desktop or
# Screen Recording replaced the installed app's grant, whose shells then lost the Desktop (2026-11-20).
MAC_STATE="$HOME/Library/Caches/ai.calidalab.sdterm.site-media"
MAC_APP="$MAC_STATE/release/export/SpectaShell.app"
MAC_DEMO="$MAC_STATE/mac-demo"
KEEPER=/Users/Shared/sam/.local/share/spectashell/current/spectashell-keeper

mac_build() {
	SKIP_NOTARIZE=1 RELEASE_MAC_OUT="$MAC_STATE/release" "$ROOT/scripts/release-mac.sh" >/dev/null
}

# The demo's running app (only the one this script built: the user's own app is never touched).
mac_pid() { pgrep -f "$MAC_APP/Contents/MacOS/SpectaShell" | tail -1; }

mac_quit() {
	pid=$(mac_pid)
	[ -z "$pid" ] || { kill "$pid"; while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done; }
}

# mac_open: the demo launched, until its window is on screen.
# open passes on the environment it is run in; the demo is given none of this shell's (a terminal's own variables, such
# as the keeper id of the shell the script runs in), only what a login gives.
mac_open() {
	env -i HOME="$HOME" USER="$USER" LOGNAME="$USER" PATH=/usr/bin:/bin:/usr/sbin:/sbin \
		open -n -a "$MAC_APP" --env SPECTASHELL_DEMO="$MAC_DEMO" --args -ApplePersistenceIgnoreState YES
	until [ -n "$(mac_pid)" ] && xcrun swift "$HERE/window.swift" "$(mac_pid)" >/dev/null 2>&1; do sleep 0.5; done
}

# Launches the demo, named "MacBook Pro" in its own settings (never this Mac's name). Its device key is made at its
# first launch: the demo host is then told it, and the demo launched again, so it connects.
# mac_launch [points]: the terminal's font size, 16 unless given — read in a video a third of a page wide, larger than
# the Mac's own 14.
mac_launch() {
	mac_quit
	defaults write ai.calidalab.sdterm.demo app.deviceName "MacBook Pro"
	defaults write ai.calidalab.sdterm.demo terminal.fontSize -float "${1:-16}"
	mac_open
	keys=/Users/Shared/sam/.ssh/authorized_keys
	before=$(wc -l <"$keys")
	"$HERE/studio.sh" authorize "$MAC_DEMO/support/sdTerm/hosts.json" >/dev/null
	if [ "$(wc -l <"$keys")" != "$before" ]; then
		mac_quit
		mac_open
	fi
}

# mac_front_shell: the restored shell's tab in front of the Hosts page the app shows at launch (MacWindows.restore), as
# the user would: Select Next Tab, Shift-Command-].
mac_front_shell() {
	osascript -e "tell application \"System Events\" to tell (first process whose unix id is $(mac_pid)) to set frontmost to true" \
		-e 'delay 0.5' -e 'tell application "System Events" to keystroke "]" using {command down, shift down}' >/dev/null
}

# mac_record <seconds> <file>: the demo's window alone, in the background (its pid in $mac_recorder).
mac_record() {
	rect=$(xcrun swift "$HERE/window.swift" "$(mac_pid)")
	screencapture -x -v -V "$1" -R"$rect" "$2" </dev/null >/dev/null 2>&1 &
	mac_recorder=$!
}

# mac_still <file>: the demo's window alone with its shadow, at the screen's pixels. Needs Screen Recording for the
# terminal the script runs in; without it, says how to take it by hand.
mac_still() {
	if ! screencapture -x -l "$(xcrun swift "$HERE/window.swift" --id "$(mac_pid)")" "$1" 2>/dev/null || [ ! -s "$1" ]; then
		echo "shoot: no Screen Recording here; take the window by hand (Shift-Command-4, Space, click it) as $1" >&2
		return 1
	fi
}

# desk_mac_end: the Mac desk's own shells ended, found by their sockets in the demo's keepers' folder (the user's own
# keepers are left alone); the demo host's are ended by each run (studio.sh fresh).
desk_mac_end() {
	for pid in $(pgrep -f spectashell-keeper 2>/dev/null || true); do
		if lsof -a -p "$pid" -U -Fn 2>/dev/null | grep -q "^n$MAC_DEMO/keepers/"; then
			kill "$pid" 2>/dev/null || true
		fi
	done
}

# desk: the Overview's picture (still.py, out/desk.jpg). First the devices, each starting from a demo host with no
# shells (run): the iPad on a training run's dashboard (testSceneSessions), the iPhone on a deploy that asks before
# production (testSceneDeployAsks, its question on the cue), each screen taken as it is. Then the Mac (macdemo.py desk):
# agents at work on this Mac beside the run on the demo host, its first tab in front, its window taken alone.
desk() {
	"$HERE/studio.sh" up >/dev/null
	# The home is made once; the run's script is the one the projects have now.
	cp "$HERE/host/demo/vit-train/train.py" /Users/Shared/sam/vit-train/train.py
	run ipad testSceneSessions desk-ipad
	sleep 3
	xcrun simctl io "$(udid ipad)" screenshot --type=png "$STATE/scenes/desk-ipad/screen.png" >/dev/null
	run iphone testSceneDeployAsks desk-iphone
	touch /Users/Shared/sam/.cue
	sleep 4
	xcrun simctl io "$(udid iphone)" screenshot --type=png "$STATE/scenes/desk-iphone/screen.png" >/dev/null
	dir=$(scene_dir desk)
	mac_build
	if [ ! -f "$MAC_DEMO/support/sdTerm/hosts.json" ]; then
		python3 "$HERE/macdemo.py" world "$MAC_DEMO" "$(xcrun simctl get_app_container "$(udid ipad)" ai.calidalab.sdterm data)"
	fi
	mac_quit
	desk_mac_end
	python3 "$HERE/macdemo.py" desk "$MAC_DEMO" "$MAC_APP/Contents/Helpers/spectashell-keeper" "$KEEPER"
	mac_launch 13
	# Claude Code reaches its question, where it stays (its default permission mode asks before any edit or command);
	# 25 seconds were too few when it thought longer (2026-11-20).
	sleep 90
	mac_front_shell || echo "shoot: bring the desk's first tab to the front by hand" >&2
	sleep 2
	mac_still "$dir/mac.png" || exit 1
	desk_compose "$dir/mac.png"
}

# desk_compose <window.png>: the desk's picture from the Mac's window and the devices' screens.
desk_compose() {
	python3 "$HERE/still.py" --mac "$1" --ipad "$STATE/scenes/desk-ipad/screen.png" \
		--iphone "$STATE/scenes/desk-iphone/screen.png" --out "$OUT/desk.jpg"
}

mac() {
	case "$1" in
	SameShell)
		# The training on the iPad, then on the Mac, which opens the same shell at launch (macdemo.py's layout);
		# then the iPhone takes it from the Mac, and the Mac and the iPad say another device took it.
		pair_ready mac-same-shell
		mac_build
		python3 "$HERE/macdemo.py" world "$MAC_DEMO" "$(xcrun simctl get_app_container "$ipad" ai.calidalab.sdterm data)"
		HOME=/Users/Shared/sam "$KEEPER" list >"$dir/kept.json"
		python3 "$HERE/macdemo.py" layout "$MAC_DEMO" "$dir/kept.json"
		mac_launch
		sleep 6
		mac_front_shell
		sleep 2
		mac_record 5 "$dir/mac-1.mov"
		wait "$mac_recorder"
		test_in "$iphone" testSceneTakeOver "$dir/iphone"
		mac_record 6 "$dir/mac-2.mov"
		record_start "$ipad" "$dir" ipad-2.mp4; a=$recorder
		record_start "$iphone" "$dir" iphone-2.mp4; b=$recorder
		wait "$mac_recorder"
		record_stop "$a"; record_stop "$b"
		mac_quit
		python3 "$HERE/compose.py" --out "$dir/part-1.mp4" --mac "$dir/mac-1.mov" --seconds 5 >/dev/null
		python3 "$HERE/compose.py" --out "$dir/part-2.mp4" --mac "$dir/mac-2.mov" --ipad "$dir/ipad-2.mp4" \
			--iphone "$dir/iphone-2.mp4" --seconds 6 >/dev/null
		join mac-same-shell "$dir/part-1.mp4" "$dir/part-2.mp4"
		;;
	*) echo "shoot: no Mac scene $1" >&2; exit 2 ;;
	esac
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
pair) pair "${2:?the scene: SameShell, Watch or NoWindow}" ;;
mac) mac "${2:?the scene: SameShell}" ;;
desk) desk ;;
desk-compose) desk_compose "${2:?the window of the Mac, a PNG}" ;;
files)
	# Files: SFTP's two panes and a drag from this iPad's to the demo host's (testSceneFiles). The test cannot take
	# screenshots while it drags: two loops here take them meanwhile, by the clock, put in with the test's own.
	dev=$(udid ipad)
	beside="$STATE/scenes/files-beside"
	rm -rf "$beside"; mkdir -p "$beside"
	for offset in 0 0.25; do
		( sleep "$offset"; while :; do
			xcrun simctl io "$dev" screenshot --type=png "$beside/tmp-$offset.png" >/dev/null 2>&1 &&
				mv "$beside/tmp-$offset.png" "$beside/$(perl -MTime::HiRes=time -e 'printf "%d", time*1000').png"
		done ) &
		echo $! >>"$beside/loops"
	done
	# The loops end with the script, however it ends: left running, they held its output open (2026-11-01).
	trap 'for pid in $(cat "$beside/loops" 2>/dev/null); do kill "$pid" 2>/dev/null; done' EXIT
	run ipad testSceneFiles files
	for pid in $(cat "$beside/loops"); do kill "$pid" 2>/dev/null; done
	dir="$STATE/scenes/files"
	start=$(cat "$dir/frames.start")
	# The screenshots beside the test, between its first and last frame, named by milliseconds since its start.
	last=$(ls "$dir/frames" | sed 's/.png//' | sort -n | tail -1)
	for shot in "$beside"/[0-9]*.png; do
		at=$(( $(basename "$shot" .png) - start ))
		[ "$at" -ge 0 ] && [ "$at" -le "$last" ] && cp "$shot" "$dir/frames/$(printf %07d "$at").png"
	done
	seconds=$(frames_video "$dir/frames" "$dir/raw.mp4" landscape)
	python3 "$HERE/compose.py" --out "$OUT/files.mp4" --ipad "$dir/raw.mp4" --seconds "$seconds" >/dev/null
	poster files
	;;
scrollback)
	# Scrollback, restored: the iPad's own frames (testSceneScrollback), in its device.
	run ipad testSceneScrollback scrollback
	dir="$STATE/scenes/scrollback"
	seconds=$(frames_video "$dir/frames" "$dir/raw.mp4" landscape)
	python3 "$HERE/compose.py" --out "$OUT/scrollback.mp4" --ipad "$dir/raw.mp4" --seconds "$seconds" >/dev/null
	poster scrollback
	;;
switch)
	# One switch per device: the iPhone's Settings, from the scene's own frames, closing in on Notify This Device
	# before it turns on (testSceneNotifySwitch).
	run iphone testSceneNotifySwitch notify-switch
	dir="$STATE/scenes/notify-switch"
	# On, a device shows the switch on and nothing under it once its push token comes; the simulator, which gets
	# none, shows "This Device — Waiting for Apple…" under it for good (PushViews.swift, push.waitingForApple). The
	# frames after the tap are the frame before it with the switch's own pixels from after it: the device's picture.
	python3 - "$dir" <<'PY'
import sys
from pathlib import Path
from PIL import Image
folder = Path(sys.argv[1])
tap = int((folder / "tap.at").read_text())
x, y, w, h = (float(v) for v in (folder / "switch.rect").read_text().split(","))
shots = sorted((folder / "frames").glob("*.png"), key=lambda p: int(p.stem))
before = [p for p in shots if int(p.stem) <= tap][-1]
after = [p for p in shots if int(p.stem) > tap]
base = Image.open(before).convert("RGB")
on = Image.open(after[-1]).convert("RGB")
W, H = base.size
# The switch alone: inset from the row's edges, which on the frame after hold the waiting row's separator.
box = (round((x + w * 0.7) * W), round((y + h * 0.14) * H), round((x + w * 0.985) * W), round((y + h * 0.86) * H))
device = base.copy()
device.paste(on.crop(box), box[:2])
for shot in after:
    device.save(shot)
PY
	seconds=$(frames_video "$dir/frames" "$dir/raw.mp4")
	zoom_at=$(python3 -c "print($(cat "$dir/zoom.at") / 1000)")
	python3 "$HERE/compose.py" --out "$OUT/notify-switch.mp4" --iphone "$dir/raw.mp4" --seconds "$seconds" \
		--zoom "$zoom_at,iphone,$(cat "$dir/switch.rect")" >/dev/null
	poster notify-switch
	;;
firstlaunch)
	# The app's first launch, recorded from the tap: no sign-in, straight to Hosts. On a simulator of its own, made
	# for it and removed after, so the recording iPhone keeps its device key and the demo host.
	dev=$(xcrun simctl create "iPhone" "$(kind_type iphone)" "$RUNTIME")
	boot "$dev"
	build "$dev"
	dir=$(scene_dir first-launch)
	xcrun simctl install "$dev" "$DD/Build/Products/Debug-iphonesimulator/SpectaShell.app"
	xcrun simctl spawn "$dev" defaults write ai.calidalab.sdterm terminal.fontSize -float "$(font_size iphone)"
	record_start "$dev" "$dir"
	sleep 1
	xcrun simctl launch "$dev" ai.calidalab.sdterm >/dev/null
	sleep 12
	record_stop
	xcrun simctl shutdown "$dev"
	xcrun simctl delete "$dev"
	# A Debug build's cold start is seconds of black: the Home Screen for a second, then from the app's first frame.
	drawn=$(drawn_at "$dir/raw.mp4")
	[ -n "$drawn" ] || { echo "shoot: the app never drew; see $dir/raw.mp4" >&2; exit 1; }
	python3 "$HERE/compose.py" --out "$dir/part-1.mp4" --iphone "$dir/raw.mp4" --seconds 1 >/dev/null
	python3 "$HERE/compose.py" --out "$dir/part-2.mp4" --iphone "$dir/raw.mp4" --iphone-from "$drawn" --seconds 5 \
		>/dev/null
	join first-launch "$dir/part-1.mp4" "$dir/part-2.mp4"
	echo "shoot: the app drew at ${drawn}s"
	;;
stills)
	# The SSH Client page's stills, on the iPad with seed.py's demo data: .build/site-media/scenes/stills/still-*.png.
	dev=$(udid ipad)
	boot "$dev" ipad
	build "$dev"
	"$HERE/studio.sh" fresh
	dir=$(scene_dir stills)
	launch_app "$dev"
	test_in "$dev" testStills "$dir"
	# The test's pictures are the screen as the device holds it (portrait): turned, the sidebar and status bar left
	# out as the site's pictures always had them, down to what the page shows, as JPEG.
	mkdir -p "$OUT/stills"
	python3 - "$dir" "$OUT/stills" <<'PY'
import sys
from pathlib import Path
from PIL import Image
source, out = Path(sys.argv[1]), Path(sys.argv[2])
for picture in sorted(source.glob("still-*.png")):
    image = Image.open(picture).convert("RGB").rotate(90, expand=True)
    w, h = image.size
    page = image.crop((round(w * 0.1745), round(h * 0.03), w, h))
    # Down to the last row that is not the background, and a margin; the window's resize handle, in the bottom
    # right corner, is not the page's.
    grey = page.convert("L").point(lambda v: 255 if v > 40 else 0)
    grey.paste(0, (grey.size[0] - 90, grey.size[1] - 90, grey.size[0], grey.size[1]))
    box = grey.getbbox()
    bottom = min(page.size[1], (box[3] if box else page.size[1]) + 40)
    page = page.crop((0, 0, page.size[0], bottom))
    page = page.resize((1800, round(1800 * page.size[1] / page.size[0])), Image.LANCZOS)
    name = "feat-" + picture.stem[len("still-"):] + ".jpg"
    page.save(out / name, quality=85, optimize=True, progressive=True)
    print(f"shoot: {out / name} {page.size[0]}x{page.size[1]}")
PY
	;;
*)
	sed -n '9,17p' "$0" >&2
	exit 2
	;;
esac
