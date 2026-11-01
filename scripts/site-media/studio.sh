#!/bin/sh
# studio.sh
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-01
#
# Purpose: the demo host the website's recordings log in to (scripts/site-media/README.md): a demo
# home of projects at /Users/Shared/sam, and core/cmd/sitehost serving it on this Mac's loopback as
# "sam@studio", so what a recording shows is the demo's, never this Mac's user or files.
#
# Usage: scripts/site-media/studio.sh up        build sitehost, make the home (once), start it
#        scripts/site-media/studio.sh authorize <simulator|hosts.json>   let that app log in: its
#                                               device key, read from its host book (a simulator's app's,
#                                               or the Mac demo's file)
#        scripts/site-media/studio.sh fresh     end every keeper and program it started, keeping it up
#        scripts/site-media/studio.sh down      stop it, and every keeper and program it started
#        scripts/site-media/studio.sh drop <s>  drop every connection, refusing new ones for <s>
#        scripts/site-media/studio.sh status
#        scripts/site-media/studio.sh reset     down, then remove the home and its keepers
#
# Notes:
# - The home is made from host/demo (the projects, each a Git repository of a few commits by a demo
#   author) and host/zshrc; an existing home is kept, so a keeper and its shells live from one
#   recording to the next. `reset` starts it anew.
# - sitehost takes no password: only the keys in the demo home's .ssh/authorized_keys, which
#   `authorize` puts there — each a recording simulator's device key, public, from the host book
#   its app keeps (the app makes the key at its first launch). So nothing else can log in to it.
# - State — sitehost's binary, its host key (made once, so the simulators trust it from one run to
#   the next), its pid and log — is in .build/site-media, which git ignores.
# - Keepers started over sitehost keep their folder in the demo home (HOME is the demo's), so
#   `down` ends them by that folder, leaving this Mac's own keepers alone.

set -eu

ROOT=$(cd "$(dirname "$0")/../.." && pwd)
HERE="$ROOT/scripts/site-media"
STATE="$ROOT/.build/site-media"
DEMO_HOME=/Users/Shared/sam
LISTEN=127.0.0.1:2222
CONTROL=127.0.0.1:2299

running() { [ -f "$STATE/sitehost.pid" ] && kill -0 "$(cat "$STATE/sitehost.pid")" 2>/dev/null; }

make_home() {
	[ -d "$DEMO_HOME" ] && return 0
	mkdir -p "$DEMO_HOME"
	chmod 700 "$DEMO_HOME"
	cp "$HERE/host/zshrc" "$DEMO_HOME/.zshrc"
	for project in "$HERE"/host/demo/*/; do
		name=$(basename "$project")
		cp -R "$project" "$DEMO_HOME/$name"
		(
			cd "$DEMO_HOME/$name"
			export GIT_AUTHOR_NAME="Sam Rivera" GIT_AUTHOR_EMAIL=sam@example.com
			export GIT_COMMITTER_NAME="Sam Rivera" GIT_COMMITTER_EMAIL=sam@example.com
			git init -q -b main
			git add -A
			GIT_AUTHOR_DATE="2026-10-20T10:12:00" GIT_COMMITTER_DATE="2026-10-20T10:12:00" \
				git commit -q -m "First version of $name"
		)
	done
	echo "studio: made $DEMO_HOME"
}

up() {
	mkdir -p "$STATE"
	(cd "$ROOT/core" && go build -o "$STATE/sitehost" ./cmd/sitehost)
	make_home
	if running; then
		echo "studio: already up ($(cat "$STATE/sitehost.pid"))"
		return 0
	fi
	nohup "$STATE/sitehost" -dir "$STATE" -home "$DEMO_HOME" -listen "$LISTEN" -control "$CONTROL" \
		>"$STATE/sitehost.log" 2>&1 &
	echo $! >"$STATE/sitehost.pid"
	for _ in 1 2 3 4 5 6 7 8 9 10; do
		if curl -fsS "http://$CONTROL/health" >/dev/null 2>&1; then
			echo "studio: up on $LISTEN, $(curl -fsS "http://$CONTROL/health")"
			return 0
		fi
		sleep 0.5
	done
	echo "studio: sitehost did not start; see $STATE/sitehost.log" >&2
	exit 1
}

down() {
	if running; then
		kill "$(cat "$STATE/sitehost.pid")"
	fi
	rm -f "$STATE/sitehost.pid"
	fresh
	echo "studio: down"
}

fresh() {
	# The keepers it started, and what runs under them: found by the demo home in their command line
	# or their working folder, never by name, so this Mac's own keepers are left alone.
	pkill -f "$DEMO_HOME/" 2>/dev/null || true
	for pid in $(pgrep -f spectashell-keeper 2>/dev/null || true); do
		if lsof -a -p "$pid" -d cwd -Fn 2>/dev/null | grep -q "^n$DEMO_HOME"; then
			kill "$pid" 2>/dev/null || true
		fi
	done
}

authorize() {
	# A simulator's app, by its container; or a host book's file itself (the Mac's demo, scripts/site-media/shoot.sh).
	if [ -f "$1" ]; then
		book_file=$1
	else
		book_file="$(xcrun simctl get_app_container "$1" ai.calidalab.sdterm data)/Library/Application Support/sdTerm/hosts.json"
	fi
	key=$(/usr/bin/python3 -c 'import json,sys
book = json.load(open(sys.argv[1]))
keys = [d["loginKey"] for d in book.get("devices", []) if d.get("loginKey")]
print(keys[0] if len(keys) == 1 else "")' "$book_file")
	[ -n "$key" ] || { echo "studio: no single device key in $1's app; launch the app there once" >&2; exit 1; }
	make_home
	mkdir -p "$DEMO_HOME/.ssh"
	chmod 700 "$DEMO_HOME/.ssh"
	touch "$DEMO_HOME/.ssh/authorized_keys"
	grep -qxF "$key" "$DEMO_HOME/.ssh/authorized_keys" || echo "$key" >>"$DEMO_HOME/.ssh/authorized_keys"
	chmod 600 "$DEMO_HOME/.ssh/authorized_keys"
	echo "studio: $1 may log in (${key##* })"
}

case "${1:-}" in
up) up ;;
authorize)
	[ $# -eq 2 ] || { echo "usage: studio.sh authorize <simulator|hosts.json>" >&2; exit 2; }
	authorize "$2"
	;;
down) down ;;
fresh) fresh ;;
drop)
	[ $# -eq 2 ] || { echo "usage: studio.sh drop <seconds>" >&2; exit 2; }
	curl -fsS -X POST "http://$CONTROL/drop?seconds=$2"
	;;
status)
	if running; then echo "studio: up ($(cat "$STATE/sitehost.pid")), $(curl -fsS "http://$CONTROL/health")"; else echo "studio: down"; fi
	;;
reset)
	down
	rm -rf "$DEMO_HOME"
	echo "studio: removed $DEMO_HOME"
	;;
*)
	sed -n '9,14p' "$0" >&2
	exit 2
	;;
esac
