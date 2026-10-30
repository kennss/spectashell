#!/usr/bin/env python3
# check-licences.py
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-10-30
#
# Purpose: fails when any dependency of sdTerm is not under a licence that lets it be sold
# (Docs/design/01-DESIGN.md §8.1): every Go module the engine, the core and the push relay require, and every Swift
# package the Swift packages pin. It reads each one's licence file and names it; GPL, LGPL, AGPL,
# SSPL, the Commons Clause and anything it cannot name fail.
#
# Usage: scripts/check-licences.py   (exit status 0: every dependency allowed)
#
# Notes:
# - Allowed: MIT, BSD (2- and 3-clause), Apache 2.0, ISC, zlib. Public domain and anything else
#   only through EXCEPTIONS below, each with the reason Kennt agreed to it.
# - Go modules are read from the module cache (`go list -m -json all`, after `go mod download`).
# - Swift packages are resolved into each package's .build (`xcrun swift package resolve`), and
#   their checkouts' licence files read.
# - A file is classified by phrases every copy of the licence carries; one that names a forbidden
#   licence anywhere in its first 4 KiB fails even if it also names an allowed one (dual licences
#   are decided by hand, through EXCEPTIONS).

import json
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
GO_MODULES = ["engine", "core", "relay"]
SWIFT_PACKAGES = ["client/TerminalKit", "client/sdTermKit"]

# Dependencies decided by hand: module or package name → (licence, why it is allowed).
EXCEPTIONS: dict[str, tuple[str, str]] = {}

FORBIDDEN = [
    ("AGPL", re.compile(r"GNU AFFERO GENERAL PUBLIC LICENSE", re.I)),
    ("LGPL", re.compile(r"GNU LESSER GENERAL PUBLIC LICENSE|GNU LIBRARY GENERAL PUBLIC LICENSE", re.I)),
    ("GPL", re.compile(r"GNU GENERAL PUBLIC LICENSE", re.I)),
    ("SSPL", re.compile(r"Server Side Public License", re.I)),
    ("Commons Clause", re.compile(r"Commons Clause", re.I)),
]
ALLOWED = [
    ("Apache-2.0", re.compile(r"Apache License,?\s+Version 2\.0", re.I)),
    ("MIT", re.compile(r"Permission is hereby granted, free of charge", re.I)),
    ("BSD", re.compile(r"Redistribution and use in source and binary forms", re.I)),
    ("ISC", re.compile(r"Permission to use, copy, modify, and/or distribute this software for any", re.I)),
    ("zlib", re.compile(r"This notice may not be removed or altered from any source distribution", re.I)),
]
LICENCE_FILE = re.compile(r"^(LICEN[CS]E|COPYING)(\..*)?$", re.I)


def classify(directory: pathlib.Path) -> str:
    files = sorted(p for p in directory.iterdir() if p.is_file() and LICENCE_FILE.match(p.name))
    if not files:
        return "no licence file"
    text = files[0].read_text(encoding="utf-8", errors="replace")[:4096]
    for name, pattern in FORBIDDEN:
        if pattern.search(text):
            return "forbidden: " + name
    for name, pattern in ALLOWED:
        if pattern.search(text):
            return name
    return "unknown licence (" + files[0].name + ")"


def go_dependencies() -> dict[str, pathlib.Path]:
    out: dict[str, pathlib.Path] = {}
    for module in GO_MODULES:
        cwd = ROOT / module
        subprocess.run(["go", "mod", "download"], cwd=cwd, check=True)
        listing = subprocess.run(["go", "list", "-m", "-json", "all"], cwd=cwd, check=True,
                                 capture_output=True, text=True).stdout
        for raw in re.findall(r"\{.*?\n\}", listing, re.S):
            m = json.loads(raw)
            if m.get("Main") or m.get("Replace") or not m.get("Dir"):
                continue  # this repository's own modules
            out[m["Path"] + "@" + m["Version"]] = pathlib.Path(m["Dir"])
    return out


def swift_dependencies() -> dict[str, pathlib.Path]:
    out: dict[str, pathlib.Path] = {}
    for package in SWIFT_PACKAGES:
        cwd = ROOT / package
        subprocess.run(["xcrun", "swift", "package", "resolve"], cwd=cwd, check=True, capture_output=True)
        resolved = cwd / "Package.resolved"
        if not resolved.exists():
            continue  # no remote dependencies
        for pin in json.loads(resolved.read_text())["pins"]:
            name = pin["identity"]
            version = pin["state"].get("version") or pin["state"].get("revision", "?")
            out[name + "@" + version] = cwd / ".build" / "checkouts" / name
    return out


def main() -> int:
    failures = 0
    deps = {**go_dependencies(), **swift_dependencies()}
    for name, directory in sorted(deps.items()):
        bare = name.split("@")[0]
        if bare in EXCEPTIONS:
            licence, why = EXCEPTIONS[bare]
            print(f"  {name}: {licence} (exception: {why})")
            continue
        verdict = classify(directory) if directory.is_dir() else "not found at " + str(directory)
        ok = verdict in {n for n, _ in ALLOWED}
        print(f"{'  ' if ok else '✗ '}{name}: {verdict}")
        failures += not ok
    if failures:
        print(f"check-licences: {failures} dependenc{'y' if failures == 1 else 'ies'} not allowed "
              "(Docs/design/01-DESIGN.md §8.1)", file=sys.stderr)
        return 1
    print(f"check-licences: {len(deps)} dependencies, all allowed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
