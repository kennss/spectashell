#!/usr/bin/env python3
# macdemo.py
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-01
#
# Purpose: the Mac app's demo world for the website's recordings (scripts/site-media/README.md): the
# folder the app reads as SPECTASHELL_DEMO (client/sdTerm/Shared/DemoMode.swift) — its host book,
# snippets, triggers and trusted host key, the same as the recording iPad's — and a layout whose one
# window holds a pane on a shell kept on the demo host, which the app opens at launch.
#
# Usage: scripts/site-media/macdemo.py world <demo folder> <the iPad app's data container>
#        scripts/site-media/macdemo.py layout <demo folder> <`spectashell-keeper list` output file>
#
# Notes:
# - The book is the iPad's (seed.py's world) but its devices: the Mac adds its own record at launch.
# - The window is a 14″ MacBook Pro's screen, 1512 × 982 points, at the main display's top left; the
#   frame is AppKit's, from the screen's bottom (its height read here, NSScreen's points).
# - The pane is the shell the keeper lists as attached and running Python (the dashboard), opened
#   from the demo host: the app attaches to it, taking it from the device that has it.

import json
import shutil
import subprocess
import sys
from pathlib import Path

WINDOW = (1512, 982)
STUDIO = {"host": "127.0.0.1", "user": "sam", "port": 2222, "jump": "", "forwardAgent": False}


def support(demo: Path) -> Path:
    folder = demo / "support" / "sdTerm"
    folder.mkdir(parents=True, exist_ok=True)
    return folder


def world(demo: Path, ipad: Path):
    source = ipad / "Library/Application Support/sdTerm"
    target = support(demo)
    book = json.loads((source / "hosts.json").read_text())
    own = target / "hosts.json"
    mac = json.loads(own.read_text()).get("devices", []) if own.exists() else []
    book["devices"] = [d for d in mac if d.get("deviceName") == "MacBook Pro"]
    own.write_text(json.dumps(book, indent=2, ensure_ascii=False))
    for name in ("snippets.json", "triggers.json", "known_hosts", "key-trust.json"):
        if (source / name).exists():
            shutil.copyfile(source / name, target / name)
    for name in ("layout.json", "history.json"):
        (target / name).unlink(missing_ok=True)
    print(f"macdemo: {target} from the iPad's")


def main_screen_height() -> float:
    script = 'import AppKit\nprint(NSScreen.main!.frame.height)'
    out = subprocess.run(["xcrun", "swift", "-e", script], capture_output=True, text=True, check=True).stdout
    return float(out.strip())


def layout(demo: Path, listing: Path):
    kept = json.loads(listing.read_text())
    shell = next(k for k in kept["keepers"]
                 if k.get("attached") and not k.get("exited") and "python" in k.get("program", "").lower())
    book = json.loads((support(demo) / "hosts.json").read_text())
    studio = next(h for h in book["hosts"] if h["label"] == "studio")
    pane = {"keeper": shell["keeper_id"], "host": STUDIO, "hostBoot": kept["boot"], "hostHome": kept["home"],
            "origin": studio["id"], "directory": shell["meta"].get("directory", "")}
    top = main_screen_height() - 40
    window = {"id": "", "tabs": [{"root": pane, "focus": shell["keeper_id"], "name": ""}], "selected": 0,
              "frame": [40, top - WINDOW[1], WINDOW[0], WINDOW[1]], "boot": "", "scene": ""}
    (support(demo) / "layout.json").write_text(json.dumps({"windows": [window]}, indent=2))
    print(f"macdemo: a window on {shell['keeper_id']} ({shell.get('program', '')})")


if __name__ == "__main__":
    if len(sys.argv) != 4 or sys.argv[1] not in ("world", "layout"):
        raise SystemExit("usage: macdemo.py world <demo> <ipad container> | layout <demo> <keeper list file>")
    (world if sys.argv[1] == "world" else layout)(Path(sys.argv[2]), Path(sys.argv[3]))
