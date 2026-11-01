#!/bin/sh
# Serves the page, then drives it beside this shell as an agent does, through the keeper's page command.
page() {
	echo "$(date +%T) page $*" >>"$HOME/.tour.log"
	"$HOME/.local/share/spectashell/current/spectashell-keeper" page "$@" >>"$HOME/.tour.log" 2>&1
	echo "$(date +%T) exit $?" >>"$HOME/.tour.log"
}
python3 -m http.server 8188 --bind ::1 >/dev/null 2>&1 &
server=$!
trap 'kill $server; git checkout -q index.html' EXIT
echo "Serving aurora on http://localhost:8188"
# The recording's cue: the tour starts when the take is rolling.
while [ ! -e "$HOME/.cue" ]; do sleep 0.2; done
rm -f "$HOME/.cue"
echo "→ open the page"
page open http://localhost:8188/
sleep 2.5
echo "→ edit index.html: tonight's low is −4°"
sed -i '' 's/−3°/−4°/' index.html
page reload
sleep 2
echo "→ check the 10-day forecast"
page click --text "10 days"
sleep 1.5
echo "→ check the radar"
page click --text "Radar"
sleep 1.5
page hover --text "Kp 5"
echo "✓ the page shows −4°"
sleep 3
