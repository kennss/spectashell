#!/usr/bin/env python3
# check-licences.py
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-11-02
#
# Purpose: fails when any dependency of sdTerm is not under a licence that lets it be sold
# (Docs/design/01-DESIGN.md §8.1): every Go module the engine, the core and the push relay require, and every Swift
# package the Swift packages pin. It reads each one's licence file and names it; GPL, LGPL, AGPL,
# SSPL, the Commons Clause and anything it cannot name fail. It also checks the fonts, glyph sets
# and colour themes TerminalKit bundles against their manifest (Docs/design/09-LOOKS.md §8).
#
# Usage: scripts/check-licences.py   (exit status 0: every dependency allowed)
#
# Notes:
# - Allowed: MIT, BSD (2- and 3-clause), Apache 2.0, ISC, zlib. Public domain and anything else
#   only through EXCEPTIONS below, each with the reason Kennt agreed to it.
# - Go modules are read from the module cache (`go list -m -json all`, after `go mod download`).
# - Swift packages are resolved into each package's .build (`xcrun swift package resolve`), and
#   their checkouts' licence files read; so are the packages the app's project declares itself
#   (client/project.yml), cloned by scripts/make-notices.py's app_packages.
# - A file is classified by phrases every copy of the licence carries; one that names a forbidden
#   licence anywhere in its first 4 KiB fails even if it also names an allowed one (dual licences
#   are decided by hand, through EXCEPTIONS).
# - Bundled resources: every file under TerminalKit's Resources/Fonts and Resources/Themes has an
#   entry in Resources/Licences/manifest.json (written by scripts/make-themes.py), but the licence
#   texts entries name; every entry's file and licence file exist; every licence is in
#   RESOURCE_LICENCES; a font's bytes are its release's (its sha256), since a font changed in any
#   way is a Modified Version under the OFL and may not carry a reserved name. An entry "file#set"
#   is a glyph set inside a font file. SpectaShell's own themes carry the licence "SpectaShell" and
#   no licence file.
# - The libraries' notices the app shows (client/sdTerm/Shared/Generated/Libraries.json, 09-LOOKS.md
#   §8) are made again in memory by scripts/make-notices.py and must equal the file: a dependency
#   added, removed or upgraded without running it fails.

import hashlib
import importlib.util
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

RESOURCES = ROOT / "client/TerminalKit/Sources/TerminalKit/Resources"
RESOURCE_MANIFEST = RESOURCES / "Licences/manifest.json"
RESOURCE_FOLDERS = ["Fonts", "Themes"]
# Licences a bundled resource may carry (SPDX ids; 01-DESIGN.md §8.1, 09-LOOKS.md §2), and
# SpectaShell's own work.
RESOURCE_LICENCES = {"OFL-1.1", "MIT", "Apache-2.0", "BSD-2-Clause", "BSD-3-Clause", "ISC", "Zlib",
                     "Unlicense"}
OWN_LICENCE = "SpectaShell"
RESOURCE_KINDS = {"font", "glyphs", "theme"}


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
    for name, (version, _, checkout) in make_notices().app_packages().items():
        out[name + "@" + version] = checkout
    return out


def check_resources() -> list[str]:
    """The bundled fonts, glyph sets and themes against their manifest: a list of failures."""
    if not RESOURCE_MANIFEST.exists():
        return [f"no manifest at {RESOURCE_MANIFEST.relative_to(ROOT)} (scripts/make-themes.py writes it)"]
    entries = json.loads(RESOURCE_MANIFEST.read_text(encoding="utf-8"))
    problems: list[str] = []
    paths = [e["path"] for e in entries]
    if len(set(paths)) != len(paths):
        problems.append("the manifest lists a path twice")
    files = {p.relative_to(RESOURCES).as_posix() for folder in RESOURCE_FOLDERS
             for p in (RESOURCES / folder).rglob("*") if p.is_file() and p.name != ".DS_Store"}
    licence_files = {e["licenceFile"] for e in entries if e.get("licenceFile")}
    for path in sorted(files - licence_files - set(paths)):
        problems.append(f"{path}: bundled but not in the manifest")
    for e in entries:
        path, licence = e["path"], e.get("licence")
        file = path.split("#")[0]
        if file not in files:
            problems.append(f"{path}: in the manifest but not bundled")
        if e.get("kind") not in RESOURCE_KINDS:
            problems.append(f"{path}: unknown kind {e.get('kind')!r}")
        if licence == OWN_LICENCE:
            if e.get("kind") != "theme" or e.get("licenceFile"):
                problems.append(f"{path}: only SpectaShell's own themes carry the licence {OWN_LICENCE}")
            continue
        if licence not in RESOURCE_LICENCES:
            problems.append(f"{path}: licence {licence!r} not allowed (Docs/design/01-DESIGN.md §8.1)")
        if not e.get("licenceFile"):
            problems.append(f"{path}: no licence file")
        elif e["licenceFile"] not in files:
            problems.append(f"{path}: its licence file {e['licenceFile']} is not bundled")
        if e.get("kind") == "font" and "sha256" in e and file in files:
            digest = hashlib.sha256((RESOURCES / file).read_bytes()).hexdigest()
            if digest != e["sha256"]:
                problems.append(f"{path}: not its release's bytes (SHA-256 {digest}); a changed font is a "
                                "Modified Version under the OFL")
    return problems


def make_notices():
    """scripts/make-notices.py, as a module."""
    spec = importlib.util.spec_from_file_location("make_notices", ROOT / "scripts/make-notices.py")
    notices = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(notices)
    return notices


def check_notices() -> list[str]:
    """Libraries.json against what scripts/make-notices.py makes now: a list of failures."""
    notices = make_notices()
    try:
        expected = notices.render()
    except notices.NoticeError as error:
        return [f"libraries' notices: {error}"]
    output = notices.OUTPUT
    if not output.exists() or output.read_bytes() != expected:
        return [f"{output.relative_to(ROOT)} is out of date with the dependencies: run scripts/make-notices.py"]
    return []


def main() -> int:
    failures = 0
    problems = check_resources() + check_notices()
    for problem in problems:
        print("✗ " + problem)
    failures += len(problems)
    if not problems:
        print("  bundled resources: every font, glyph set and theme in the manifest, all allowed; the "
              "libraries' notices up to date")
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
        print(f"check-licences: {failures} dependenc{'y' if failures == 1 else 'ies'} or bundled resource"
              f"{'' if failures == 1 else 's'} not allowed (Docs/design/01-DESIGN.md §8.1)", file=sys.stderr)
        return 1
    print(f"check-licences: {len(deps)} dependencies and the bundled resources, all allowed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
