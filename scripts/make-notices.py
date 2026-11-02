#!/usr/bin/env python3
# make-notices.py
# Author: Kennt Kim
# Created: 2026-10-31 · Last updated: 2026-11-02
#
# Purpose: writes client/sdTerm/Shared/Generated/Libraries.json, the libraries built into
# SpectaShell's binaries and the keepers it carries, each with its licence text exactly as it ships
# it, for Settings ▸ About ▸ Licences (Docs/design/09-LOOKS.md §8): BSD, MIT and Apache ask for their
# notices "in the documentation and/or other materials" of a binary.
#
# Usage: scripts/make-notices.py   (commit what it writes; scripts/check-licences.py fails when it is
#        out of date)
#
# Notes:
# - The libraries are those linked, not those required: the Go modules of SDCore (core/cmd/sdcore,
#   for iOS and macOS, as scripts/build-core.sh builds it) and of the keeper
#   (engine/cmd/spectashell-keeper, for macOS and Linux, as engine/scripts/build-keeper.sh builds it,
#   under the engine's pinned toolchain), from `go list -deps`; the Go runtime and standard library
#   themselves ("Go"); every pin of the Swift packages' Package.resolved files; and the remote
#   packages the app's project declares itself (client/project.yml's `packages:` with a url: Sparkle,
#   in the Mac app alone, 2026-11-02).
# - A Go module's texts are read from the module cache, a Swift package's from its checkout
#   (`swift package resolve`), which must be at its pinned revision; an app package's from a clone
#   of its exactVersion tag in .build/app-packages (app_packages), made without Xcode, so a fresh
#   clone checks it too. When the Xcode project exists, its own Package.resolved must pin the same
#   revisions as all of these together: that is what the app links.
# - Go's LICENSE is in GOROOT, or beside it where Homebrew moves it (GOROOT is its libexec).
# - Each entry: name (module path, "Go" or the package's identity), version (the module's, Go's
#   GOVERSION or the package's tag; two versions of one module — SDCore's and the keeper's — are
#   one entry, "v0.47.0, v0.49.0", when their texts are the same), licence (an SPDX expression),
#   url, text (every LICENSE/LICENCE/COPYING file, in name order) and notice (every NOTICE file, only
#   when there is one). Sorted by name, case-insensitively; a rerun writes the same bytes.
# - The licence is read from the text. A text naming more than one licence, or one this script does
#   not allow (MPL, Creative Commons, GPL ...), is accepted only through REVIEWED: its SPDX
#   expression, decided by reading it, and the SHA-256 of the text so read, so a changed text is read
#   again. An unknown or forbidden licence, or a missing text, fails the run.
# - The Go version comes from the machine's toolchain, so a Go upgrade changes the file, as it
#   changes the runtime in the binaries.

import hashlib
import json
import os
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUTPUT = ROOT / "client/sdTerm/Shared/Generated/Libraries.json"

# The Go programs linked into the app or carried by it: (module folder, package, [(GOOS, GOARCH,
# CGO_ENABLED)], whether the module's go.mod toolchain line is used, as build-keeper.sh does).
GO_PROGRAMS = [
    ("core", "./cmd/sdcore", [("ios", "arm64", "1"), ("darwin", "arm64", "1"), ("darwin", "amd64", "1")], False),
    ("engine", "./cmd/spectashell-keeper",
     [("darwin", "arm64", "1"), ("darwin", "amd64", "1"), ("linux", "arm64", "0"), ("linux", "amd64", "0")], True),
]
SWIFT_PACKAGES = ["client/TerminalKit", "client/sdTermKit"]
APP_SPEC = ROOT / "client/project.yml"
APP_CHECKOUTS = ROOT / ".build/app-packages"
APP_RESOLVED = ROOT / "client/sdTerm.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"

LICENCE_FILE = re.compile(r"^(LICEN[CS]E|COPYING)(\..*)?$", re.I)
NOTICE_FILE = re.compile(r"^NOTICE(\..*)?$", re.I)

# Licences recognised by phrases every copy carries. BSD is 3-clause when it forbids using the
# authors' names, 2-clause otherwise.
DETECTED = [
    ("Apache-2.0", re.compile(r"Apache License,?\s+Version 2\.0", re.I)),
    ("MIT", re.compile(r"Permission is hereby granted, free of charge", re.I)),
    ("BSD", re.compile(r"Redistribution and use in source and binary forms", re.I)),
    ("ISC", re.compile(r"Permission to use, copy, modify, and/or distribute this software for any", re.I)),
    ("Zlib", re.compile(r"This notice may not be removed or altered from any source distribution", re.I)),
]
BSD_THREE = re.compile(r"Neither the name|names of its\s+contributors\s+may\s+be\s+used", re.I)
SWIFT_EXCEPTION = re.compile(r"Runtime Library Exception to the Apache 2\.0 License", re.I)
# Licences that are never accepted without reading the text by hand (REVIEWED).
OTHER = re.compile(r"GNU (AFFERO |LESSER |LIBRARY )?GENERAL PUBLIC LICENSE|Server Side Public License|"
                   r"Commons Clause|Creative Commons|CC-BY|Mozilla Public License|Eclipse Public License",
                   re.I)
# The SPDX licences and exceptions an expression may use (Docs/design/01-DESIGN.md §8.1).
ALLOWED = {"Apache-2.0", "MIT", "BSD-2-Clause", "BSD-3-Clause", "ISC", "Zlib"}
ALLOWED_EXCEPTIONS = {"Swift-exception"}

# Texts read by hand: name → (SPDX expression, SHA-256 of the text as written to the output, why).
REVIEWED: dict[str, tuple[str, str, str]] = {
    "swift-cmark": (
        "BSD-2-Clause AND MIT",
        "c22e885f33b821bddb24cf007145e5540655b6c0f403e49e6c76a93c28e6d9a9",
        "its COPYING holds cmark's BSD-2-Clause and the MIT of the code it derives from (houdini, "
        "buffer, utf8proc, normalize.py); the CommonMark spec under CC-BY-SA 4.0 is a test file, not "
        "built into the app (Docs/design/01-DESIGN.md §8.1)",
    ),
    "sparkle": (
        "MIT AND BSD-2-Clause AND Zlib",
        "389a4e4e9a32f059775b13a06e25a591445ba229d2838d26dd3e7c0c45127cfe",
        "its LICENSE holds Sparkle's MIT and, under EXTERNAL LICENSES, bsdiff 4.3 (BSD, two clauses), "
        "sais-lite (MIT), orlp's Ed25519 (zlib) and SUSignatureVerifier.m (BSD, two clauses); read "
        "2026-11-02 (Docs/design/01-DESIGN.md §8.1)",
    ),
}


class NoticeError(Exception):
    pass


def run(args: list[str], cwd: pathlib.Path, env: dict[str, str] | None = None) -> str:
    result = subprocess.run(args, cwd=cwd, env={**os.environ, **(env or {})}, capture_output=True, text=True)
    if result.returncode != 0:
        raise NoticeError(f"{' '.join(args)} (in {cwd.relative_to(ROOT)}) failed:\n{result.stderr.strip()}")
    return result.stdout


def read_texts(directory: pathlib.Path, pattern: re.Pattern[str]) -> str | None:
    """Every file in the folder whose name matches, in name order, joined; None when there is none."""
    files = sorted((p for p in directory.iterdir() if p.is_file() and pattern.match(p.name)),
                   key=lambda p: p.name)
    if not files:
        return None
    return "\n\n".join(p.read_bytes().decode("utf-8") for p in files)


def licence_of(name: str, text: str) -> str:
    """The text's SPDX expression, or NoticeError when it is not one this script accepts."""
    if name in REVIEWED:
        expression, digest, _ = REVIEWED[name]
        actual = hashlib.sha256(text.encode("utf-8")).hexdigest()
        if actual != digest:
            raise NoticeError(f"{name}: its licence text changed since it was read by hand (SHA-256 {actual}); "
                              "read it again and update REVIEWED in scripts/make-notices.py")
        return expression
    if OTHER.search(text):
        raise NoticeError(f"{name}: its licence text names {OTHER.search(text).group(0)!r}; read it and decide "
                          "(Docs/design/01-DESIGN.md §8.1), then add it to REVIEWED")
    found = [spdx for spdx, pattern in DETECTED if pattern.search(text)]
    if len(found) != 1:
        raise NoticeError(f"{name}: its licence text names {found or 'no known licence'}; read it and decide "
                          "(Docs/design/01-DESIGN.md §8.1), then add it to REVIEWED")
    spdx = found[0]
    if spdx == "BSD":
        return "BSD-3-Clause" if BSD_THREE.search(text) else "BSD-2-Clause"
    if spdx == "Apache-2.0" and SWIFT_EXCEPTION.search(text):
        return "Apache-2.0 WITH Swift-exception"
    return spdx


def check_allowed(name: str, expression: str) -> None:
    for term in re.split(r"\s+(?:AND|OR)\s+", expression):
        licence, _, exception = term.partition(" WITH ")
        if licence not in ALLOWED or (exception and exception not in ALLOWED_EXCEPTIONS):
            raise NoticeError(f"{name}: {expression} is not allowed (Docs/design/01-DESIGN.md §8.1)")


def entry(name: str, version: str, url: str, directory: pathlib.Path) -> dict[str, str]:
    if not directory.is_dir():
        raise NoticeError(f"{name} {version}: not found at {directory}")
    text = read_texts(directory, LICENCE_FILE)
    if text is None:
        raise NoticeError(f"{name} {version}: no licence file in {directory}")
    licence = licence_of(name, text)
    check_allowed(name, licence)
    out = {"name": name, "version": version, "licence": licence, "url": url, "text": text}
    notice = read_texts(directory, NOTICE_FILE)
    if notice is not None:
        out["notice"] = notice
    return out


def go_url(path: str) -> str:
    if path.startswith("github.com/"):
        return "https://" + "/".join(path.split("/")[:3])
    return "https://pkg.go.dev/" + path


def go_entries() -> list[dict[str, str]]:
    modules: dict[tuple[str, str], pathlib.Path] = {}
    toolchains: dict[str, pathlib.Path] = {}
    template = ("{{with .Module}}{{if not .Main}}{{with .Replace}}{{.Path}}\t{{.Version}}\t{{.Dir}}{{else}}"
                "{{.Path}}\t{{.Version}}\t{{.Dir}}{{end}}{{end}}{{end}}")
    for folder, package, targets, pinned in GO_PROGRAMS:
        cwd = ROOT / folder
        env: dict[str, str] = {}
        if pinned:
            match = re.search(r"^toolchain (\S+)$", (cwd / "go.mod").read_text(), re.M)
            if match:
                env["GOTOOLCHAIN"] = match.group(1)
        run(["go", "mod", "download"], cwd, env)
        version, goroot = run(["go", "env", "GOVERSION", "GOROOT"], cwd, env).split()
        toolchains[version] = pathlib.Path(goroot)
        for goos, goarch, cgo in targets:
            listing = run(["go", "list", "-deps", "-f", template, package], cwd,
                          {**env, "GOOS": goos, "GOARCH": goarch, "CGO_ENABLED": cgo})
            for line in filter(None, listing.splitlines()):
                path, version, directory = line.split("\t")
                if not version:
                    continue  # a replacement by a folder: this repository's own module (the engine)
                if not directory:
                    raise NoticeError(f"{path}@{version}: not in the module cache")
                modules[(path, version)] = pathlib.Path(directory)
    entries = [entry(path, version, go_url(path), directory) for (path, version), directory in modules.items()]
    for version, goroot in toolchains.items():
        # Homebrew keeps Go's LICENSE beside GOROOT (its libexec), not in it.
        home = goroot if read_texts(goroot, LICENCE_FILE) is not None else goroot.parent
        entries.append(entry("Go", version, "https://go.dev", home))
    return entries


def app_packages() -> dict[str, tuple[str, str, pathlib.Path]]:
    """The remote packages client/project.yml declares for the app itself, each cloned at its exactVersion tag into
    APP_CHECKOUTS: identity (as Package.resolved names it) → (version, url, checkout)."""
    text = APP_SPEC.read_text()
    block = re.search(r"^packages:\n((?:[ #].*\n|\n)*)", text, re.M)
    if block is None:
        raise NoticeError(f"{APP_SPEC.relative_to(ROOT)}: no packages")
    out: dict[str, tuple[str, str, pathlib.Path]] = {}
    for name, body in re.findall(r"^  (\w[\w-]*):\n((?:    .*\n|  #.*\n)*)", block.group(1), re.M):
        url = re.search(r"^    url: *(\S+)", body, re.M)
        if url is None:
            continue  # a local package (TerminalKit, sdTermKit), read above
        version = re.search(r"^    exactVersion: *\"?([^\s\"]+)", body, re.M)
        if version is None:
            raise NoticeError(f"{APP_SPEC.relative_to(ROOT)}: package {name} is not pinned with exactVersion")
        url_text = url.group(1).removesuffix(".git")
        identity = url_text.rsplit("/", 1)[-1].lower()
        checkout = APP_CHECKOUTS / identity
        tag = version.group(1)
        if checkout.is_dir():
            at = subprocess.run(["git", "describe", "--tags", "--exact-match"], cwd=checkout, capture_output=True,
                                text=True).stdout.strip()
            if at != tag:  # another version, or not a clone of a tag: cloned again
                subprocess.run(["rm", "-rf", str(checkout)], check=True)
        if not checkout.is_dir():
            checkout.parent.mkdir(parents=True, exist_ok=True)
            run(["git", "clone", "--quiet", "--depth", "1", "--branch", tag, url_text, str(checkout)], ROOT)
        out[identity] = (tag, url_text, checkout)
    return out


def swift_entries() -> list[dict[str, str]]:
    pins: dict[str, tuple[str, str, str, pathlib.Path]] = {}
    for package in SWIFT_PACKAGES:
        cwd = ROOT / package
        run(["xcrun", "swift", "package", "resolve"], cwd)
        resolved = cwd / "Package.resolved"
        if not resolved.exists():
            continue  # no remote dependencies
        for pin in json.loads(resolved.read_text())["pins"]:
            name, state = pin["identity"], pin["state"]
            key = (state.get("version") or state["revision"], state["revision"],
                   pin["location"].removesuffix(".git"), cwd / ".build/checkouts" / name)
            if name in pins and pins[name][:3] != key[:3]:
                raise NoticeError(f"{name}: pinned at {pins[name][0]} and {key[0]} by the Swift packages")
            pins.setdefault(name, key)
    for name, (version, url, checkout) in app_packages().items():
        if name in pins:
            raise NoticeError(f"{name}: declared by the app and pinned by a Swift package; keep one")
        pins[name] = (version, run(["git", "rev-parse", "HEAD"], checkout).strip(), url, checkout)
    if APP_RESOLVED.exists():
        app = {pin["identity"]: pin["state"]["revision"] for pin in json.loads(APP_RESOLVED.read_text())["pins"]}
        ours = {name: key[1] for name, key in pins.items()}
        if app != ours:
            raise NoticeError(f"the app's Package.resolved ({APP_RESOLVED.relative_to(ROOT)}) pins {app}, the "
                              f"Swift packages and the app's own {ours}: resolve them alike")
    entries = []
    for name, (version, revision, url, checkout) in pins.items():
        head = run(["git", "rev-parse", "HEAD"], checkout).strip() if checkout.is_dir() else "none"
        if head != revision:
            raise NoticeError(f"{name}: its checkout {checkout} is at {head}, not the pinned {revision}")
        entries.append(entry(name, version, url, checkout))
    return entries


def merge(entries: list[dict[str, str]]) -> list[dict[str, str]]:
    """One entry per name and text: versions of a module with the same texts are listed together."""
    groups: dict[tuple[str, str, str, str, str], list[str]] = {}
    for e in entries:
        groups.setdefault((e["name"], e["licence"], e["url"], e["text"], e.get("notice", "")), []).append(e["version"])
    out = []
    for (name, licence, url, text, notice), versions in groups.items():
        e = {"name": name, "version": ", ".join(sorted(set(versions), key=version_key)), "licence": licence,
             "url": url, "text": text}
        if notice:
            e["notice"] = notice
        out.append(e)
    return sorted(out, key=lambda e: (e["name"].lower(), e["name"], version_key(e["version"])))


def version_key(version: str) -> list[tuple[int, str]]:
    return [(int(part), "") if part.isdigit() else (-1, part) for part in re.split(r"[.\-+, ]+", version.lstrip("vgo"))]


def render() -> bytes:
    """Libraries.json as it should be now; NoticeError when a library cannot be listed."""
    entries = merge(go_entries() + swift_entries())
    return (json.dumps(entries, indent=2, ensure_ascii=False, sort_keys=True) + "\n").encode("utf-8")


def main() -> int:
    try:
        data = render()
    except NoticeError as error:
        print("make-notices: " + str(error), file=sys.stderr)
        return 1
    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    OUTPUT.write_bytes(data)
    count = len(json.loads(data))
    print(f"make-notices: {count} libraries in {OUTPUT.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
