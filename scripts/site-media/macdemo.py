#!/usr/bin/env python3
# macdemo.py
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-20
#
# Purpose: the Mac app's demo world for the website's recordings (scripts/site-media/README.md): the
# folder the app reads as SPECTASHELL_DEMO (client/sdTerm/Shared/DemoMode.swift) — its host book,
# snippets, triggers and trusted host key, the same as the recording iPad's — and a layout whose one
# window holds a pane on a shell kept on the demo host, which the app opens at launch; or the
# Overview's desk (shoot.sh desk): agents at work on this Mac beside a run on the demo host.
#
# Usage: scripts/site-media/macdemo.py world <demo folder> <the iPad app's data container>
#        scripts/site-media/macdemo.py layout <demo folder> <`spectashell-keeper list` output file>
#        scripts/site-media/macdemo.py desk <demo folder> <the demo app's keeper> <the demo host's keeper>
#
# Notes:
# - The book is the iPad's (seed.py's world) but its devices: the Mac adds its own record at launch.
# - The window is a 14″ MacBook Pro's screen, 1512 × 982 points, at the main display's top left; the
#   frame is AppKit's, from the screen's bottom (its height read here, NSScreen's points).
# - The pane is the shell the keeper lists as attached and running Python (the dashboard), opened
#   from the demo host: the app attaches to it, taking it from the device that has it.
# - The desk's shells are started here, each by its keeper's `start`, then laid out: this Mac's in
#   the demo's keepers' folder, by the demo app's own keeper, in ~/demo (made from host/demo, as the
#   demo host's home is, when missing); the demo host's by its keeper, in its home. The agents are
#   the user's own Claude Code and Codex, signed in as they are: the demo host's HOME is the demo's,
#   where macOS finds no login keychain, so they run on this Mac. Claude Code is started in its
#   default permission mode, so it stops to ask; nothing of the user's account is on its screen once
#   it is at work.

import json
import os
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


HERE = Path(__file__).resolve().parent
LOCAL_DEMO = Path.home() / "demo"
STUDIO_HOME = Path("/Users/Shared/sam")
STUDIO_ORIGIN_LABEL = "studio"
CLAUDE_ASKS = ("Add a °C / °F switch to the header. Remember the choice in localStorage and convert every "
               "temperature on the page.")
CODEX_REVIEWS = ("Review style.css and index.html for accessibility: contrast, focus states, reduced motion, "
                 "labels and alt text. List concrete fixes with line numbers.")
CLAUDE_TESTS = "Add tests for rounding negative amounts in src/, then run them."


def local_projects():
    """~/demo, made from host/demo (each project a Git repository of a demo author) when missing."""
    for project in sorted((HERE / "host" / "demo").iterdir()):
        target = LOCAL_DEMO / project.name
        if target.exists():
            continue
        shutil.copytree(project, target)
        who = {"GIT_AUTHOR_NAME": "Sam Rivera", "GIT_AUTHOR_EMAIL": "sam@example.com",
               "GIT_COMMITTER_NAME": "Sam Rivera", "GIT_COMMITTER_EMAIL": "sam@example.com",
               "GIT_AUTHOR_DATE": "2026-10-20T10:12:00", "GIT_COMMITTER_DATE": "2026-10-20T10:12:00"}
        env = {**os.environ, **who}
        for argv in (["git", "init", "-q", "-b", "main"], ["git", "add", "-A"],
                     ["git", "commit", "-q", "-m", f"First version of {project.name}"]):
            subprocess.run(argv, cwd=target, env=env, check=True)


def start(keeper: str, env: dict, folder: Path, argv: list, size=(80, 40)) -> str:
    """A shell started by keeper's `start` (hostkeeper.StartRequest), running argv in folder: its keeper's id."""
    request = {"argv": argv, "dir": str(folder), "term_program": "sdTerm", "columns": size[0], "rows": size[1],
               "meta": {"owner": "sdTerm", "persist": True, "title": "", "directory": str(folder)}}
    out = subprocess.run([keeper, "start"], input=json.dumps(request), capture_output=True, text=True, env=env,
                         cwd=folder)
    answer = json.loads(out.stdout or "{}")
    if not answer.get("keeper_id"):
        raise SystemExit(f"macdemo: {argv[0]} did not start: {answer.get('error') or out.stderr.strip()}")
    return answer["keeper_id"]


def login_env(home: Path) -> dict:
    """What a login gives, with HOME home: nothing of the shell this script runs in."""
    env = {k: os.environ[k] for k in ("USER", "LOGNAME", "SHELL", "TMPDIR") if k in os.environ}
    path = [str(Path.home() / ".local" / "bin")]
    for tool in ("codex", "node"):
        found = shutil.which(tool)
        if found:
            path.append(str(Path(found).parent))
    path += ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]
    return {**env, "HOME": str(home), "PATH": ":".join(dict.fromkeys(path)), "LANG": "en_US.UTF-8"}


def desk(demo: Path, app_keeper: str, studio_keeper: str):
    local_projects()
    here = {**login_env(Path.home()), "SPECTASHELL_RUNTIME_DIR": str(demo / "keepers")}
    there = login_env(STUDIO_HOME)
    aurora, ledger = LOCAL_DEMO / "aurora", LOCAL_DEMO / "ledger-api"
    claude, codex = shutil.which("claude", path=here["PATH"]), shutil.which("codex", path=here["PATH"])
    if not claude or not codex:
        raise SystemExit("macdemo: the desk needs Claude Code and Codex, signed in, on this Mac")
    # No MCP servers: the user's own are none of the picture's (one asking to sign in showed, 2026-11-20).
    plain = ["--permission-mode", "default", "--strict-mcp-config"]
    asks = start(app_keeper, here, aurora, [claude, *plain, CLAUDE_ASKS], (64, 56))
    reviews = start(app_keeper, here, aurora, [codex, CODEX_REVIEWS], (66, 32))
    serves = start(app_keeper, here, aurora, ["/usr/bin/python3", "-m", "http.server", "5173"], (54, 22))
    tests = start(app_keeper, here, ledger, [claude, *plain, CLAUDE_TESTS])
    log = start(studio_keeper, there, STUDIO_HOME / "vit-train", ["/usr/bin/python3", "train.py", "--log"], (66, 22))
    run = start(studio_keeper, there, STUDIO_HOME / "vit-train", ["/usr/bin/python3", "train.py"])

    book = json.loads((support(demo) / "hosts.json").read_text())
    studio = next(h for h in book["hosts"] if h["label"] == STUDIO_ORIGIN_LABEL)
    boot = json.loads(subprocess.run([app_keeper, "list"], capture_output=True, text=True, env=here,
                                     check=True).stdout)["boot"]

    def mine(keeper, folder):
        return {"keeper": keeper, "directory": str(folder)}

    def theirs(keeper, folder):
        return {"keeper": keeper, "host": STUDIO, "hostBoot": boot, "hostHome": str(STUDIO_HOME),
                "origin": studio["id"], "directory": str(folder)}

    def split(axis, children, fractions):
        return {"keeper": "", "axis": axis, "children": children, "fractions": fractions}

    page = {"keeper": "", "page": {"id": "desk-aurora", "port": 5173, "path": "/"}}
    agents = split("horizontal", [
        mine(asks, aurora),
        split("vertical", [mine(reviews, aurora), theirs(log, STUDIO_HOME / "vit-train")], [0.58, 0.42]),
        page,
    ], [0.38, 0.34, 0.28])
    # The page's server has a tab of its own: the iPad and the iPhone stand before the window's lower right.
    tabs = [{"root": agents, "focus": asks, "name": ""},
            {"root": mine(tests, ledger), "focus": tests, "name": ""},
            {"root": mine(serves, aurora), "focus": serves, "name": ""},
            {"root": theirs(run, STUDIO_HOME / "vit-train"), "focus": run, "name": ""}]
    top = main_screen_height() - 40
    window = {"id": "", "tabs": tabs, "selected": 0, "frame": [40, top - WINDOW[1], WINDOW[0], WINDOW[1]],
              "boot": boot, "scene": ""}
    (support(demo) / "layout.json").write_text(json.dumps({"windows": [window]}, indent=2))
    print(f"macdemo: the desk, {len(tabs)} tabs: agents {asks} {reviews} {tests}, the run {log} {run}")


if __name__ == "__main__":
    if len(sys.argv) == 5 and sys.argv[1] == "desk":
        desk(Path(sys.argv[2]), sys.argv[3], sys.argv[4])
        sys.exit()
    if len(sys.argv) != 4 or sys.argv[1] not in ("world", "layout"):
        raise SystemExit("usage: macdemo.py world <demo> <ipad container> | layout <demo> <keeper list file>")
    (world if sys.argv[1] == "world" else layout)(Path(sys.argv[2]), Path(sys.argv[3]))
