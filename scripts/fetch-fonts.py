#!/usr/bin/env python3
# fetch-fonts.py
# Author: Kennt Kim
# Created: 2026-10-31 · Last updated: 2026-10-31
#
# Purpose: puts the terminal's bundled text fonts into
# client/TerminalKit/Sources/TerminalKit/Resources/Fonts (Docs/design/09-LOOKS.md §3.1) — JetBrains
# Mono, Fira Code, Cascadia Code, UDEV Gothic and VT323 — each file taken unmodified from its
# project's release, with its licence beside it.
#
# Usage: scripts/fetch-fonts.py [cache folder]   (default ~/Library/Caches/spectashell-fonts; commit
# what it writes)
#
# Notes:
# - Every input is pinned by its release and its SHA-256, and every file taken out of a release by
#   its own SHA-256: a font changed in any way, its format included, is a Modified Version under the
#   OFL and may not carry a reserved name ("Cascadia Code", "UDEV Gothic"), so the bundle holds the
#   release's bytes exactly (§8). A mismatch stops the run.
# - Static faces, never a variable file: given JetBrains Mono's variable file, TerminalFonts took its
#   first upright instance, Thin, for regular (§3.1). Fira Code has no italic (its release has none);
#   the renderer slants it.
# - UDEV Gothic is its plain build: its "35" builds make kanji 5:3 of the Latin, not 2:1. Its licence
#   file here is its own followed by its two sources' (JetBrains Mono NL, BIZ UDGothic), all OFL 1.1.
# - Fira Code's, Cascadia Code's and UDEV Gothic's releases carry no licence file: theirs are taken
#   from their repositories at the release's tag.
# - VT323 has no release of its own: its file and licence are Google Fonts', from google/fonts at a
#   pinned commit (ofl/vt323), a single file rather than an archive (FILES' member None). One face,
#   Regular, drawn for bold too (§3.6). Bundled for the Phosphor themes (§4.4; Kennt, 2026-10-31).
# - The symbols font is made, not fetched: scripts/make-symbols-font.py.

import hashlib
import shutil
import sys
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "client/TerminalKit/Sources/TerminalKit/Resources/Fonts"

# google/fonts at the commit VT323 is taken from.
GOOGLE_FONTS = "https://raw.githubusercontent.com/google/fonts/2da41909d08a7bfeab32cfc163edb7be0c34395d"

RELEASES = {
    "JetBrainsMono-2.304.zip": (
        "https://github.com/JetBrains/JetBrainsMono/releases/download/v2.304/JetBrainsMono-2.304.zip",
        "6f6376c6ed2960ea8a963cd7387ec9d76e3f629125bc33d1fdcd7eb7012f7bbf"),
    "Fira_Code_v6.2.zip": (
        "https://github.com/tonsky/FiraCode/releases/download/6.2/Fira_Code_v6.2.zip",
        "0949915ba8eb24d89fd93d10a7ff623f42830d7c5ffc3ecbf960e4ecad3e3e79"),
    "CascadiaCode-2407.24.zip": (
        "https://github.com/microsoft/cascadia-code/releases/download/v2407.24/CascadiaCode-2407.24.zip",
        "e67a68ee3386db63f48b9054bd196ea752bc6a4ebb4df35adce6733da50c8474"),
    "UDEVGothic_v2.2.0.zip": (
        "https://github.com/yuru7/udev-gothic/releases/download/v2.2.0/UDEVGothic_v2.2.0.zip",
        "c104c171f6ed8922ca52d74cd915a271e427f1e884e51431aae71d99e8b3b47b"),
    "VT323-Regular.ttf": (
        f"{GOOGLE_FONTS}/ofl/vt323/VT323-Regular.ttf",
        "cf4de751ada78ceac033dbe16a687742939995b77bc2a052ae17a4957958594d"),
}

# (release, member — None when the release is the file itself —, bundled name, SHA-256 of the member)
FILES = [
    ("JetBrainsMono-2.304.zip", "fonts/ttf/JetBrainsMono-Regular.ttf", "JetBrainsMono-Regular.ttf",
     "a0bf60ef0f83c5ed4d7a75d45838548b1f6873372dfac88f71804491898d138f"),
    ("JetBrainsMono-2.304.zip", "fonts/ttf/JetBrainsMono-Bold.ttf", "JetBrainsMono-Bold.ttf",
     "5590990c82e097397517f275f430af4546e1c45cff408bde4255dad142479dcb"),
    ("JetBrainsMono-2.304.zip", "fonts/ttf/JetBrainsMono-Italic.ttf", "JetBrainsMono-Italic.ttf",
     "9d0a1f7a708e6af183f1193b7e81d40da294f5c67682c085d8401c60aac8ded4"),
    ("JetBrainsMono-2.304.zip", "fonts/ttf/JetBrainsMono-BoldItalic.ttf", "JetBrainsMono-BoldItalic.ttf",
     "4039d5ce0ed225bf9c8b2c8c6436290ae2f356b7e90d70fa666227238324aa3b"),
    ("Fira_Code_v6.2.zip", "ttf/FiraCode-Regular.ttf", "FiraCode-Regular.ttf",
     "5992ab9640e2df491b2f609467b1de60e8bc39b2c28db184342a0592d98f6117"),
    ("Fira_Code_v6.2.zip", "ttf/FiraCode-Bold.ttf", "FiraCode-Bold.ttf",
     "41f6554e845e2f5b70adad3950122334b866aac436793b7742ade600067701be"),
    ("CascadiaCode-2407.24.zip", "ttf/static/CascadiaCode-Regular.ttf", "CascadiaCode-Regular.ttf",
     "c33ef522cdfeff99907fb54f3e97152bb18bfb9b56ec2fef4d4ceec51c8974a4"),
    ("CascadiaCode-2407.24.zip", "ttf/static/CascadiaCode-Bold.ttf", "CascadiaCode-Bold.ttf",
     "58197c5c3ba2967d4780b0ef8aee72d0cbbfa42885ddede9ec96fa7a1df5aead"),
    ("CascadiaCode-2407.24.zip", "ttf/static/CascadiaCode-Italic.ttf", "CascadiaCode-Italic.ttf",
     "1f0676937792fe550effeafb7f4622080c2a5d62715d1245d471258fa1a23b8c"),
    ("CascadiaCode-2407.24.zip", "ttf/static/CascadiaCode-BoldItalic.ttf", "CascadiaCode-BoldItalic.ttf",
     "aff1984cbbdd990137691ae9567b87e7b1190f6a4e146017c6a0893ca4b000e7"),
    ("UDEVGothic_v2.2.0.zip", "UDEVGothic_v2.2.0/UDEVGothic-Regular.ttf", "UDEVGothic-Regular.ttf",
     "25fa0eca4be611ac125f03411d280c85494153da01dfa02ba734399c05f6289d"),
    ("UDEVGothic_v2.2.0.zip", "UDEVGothic_v2.2.0/UDEVGothic-Bold.ttf", "UDEVGothic-Bold.ttf",
     "1a1a7188a6b10195994cde6a30cca1cc7cbbc8badf0420bd29216035baa3d541"),
    ("VT323-Regular.ttf", None, "VT323-Regular.ttf",
     "cf4de751ada78ceac033dbe16a687742939995b77bc2a052ae17a4957958594d"),
]

# Licence files: the bundled name and its parts, each (URL or "release:member", SHA-256).
LICENCES = {
    "JetBrainsMono-OFL.txt": [
        ("JetBrainsMono-2.304.zip:OFL.txt", None)],
    "FiraCode-OFL.txt": [
        ("https://raw.githubusercontent.com/tonsky/FiraCode/6.2/LICENSE",
         "1d41e10031ab125302780a05ec4c91d218e47db0c7e37cf315cce5e608cdc25c")],
    "CascadiaCode-OFL.txt": [
        ("https://raw.githubusercontent.com/microsoft/cascadia-code/v2407.24/LICENSE",
         "51882cd3cdba4e16f220f44ddb08a635c38c44ea6e0975db2574f4be6f958238")],
    "UDEVGothic-OFL.txt": [
        ("https://raw.githubusercontent.com/yuru7/udev-gothic/v2.2.0/LICENSE",
         "3e04c747c9c9535224f6163a290caf022877759db5183a00aef6134d3f5643f0"),
        ("https://raw.githubusercontent.com/yuru7/udev-gothic/v2.2.0/source/LICENSE_JetBrainsMono",
         "30f0c136e3c88e422d0791acd97238870f9054a9729bc34cf2ff0d4ed8cac4ad"),
        ("https://raw.githubusercontent.com/yuru7/udev-gothic/v2.2.0/source/LICENSE_BIZUDGothic",
         "e753d7155d53c747d037a445e584c8ecfca6dd79846db610417e282a736b28bc")],
    "VT323-OFL.txt": [
        (f"{GOOGLE_FONTS}/ofl/vt323/OFL.txt",
         "27d9af34210253e7ca1251fbace86c6f65b40031d6ce1a75493a1b2093631298")],
}


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def fetch(url: str, path: Path, digest: str | None) -> bytes:
    if not path.exists():
        with urllib.request.urlopen(url) as response, open(path, "wb") as out:
            shutil.copyfileobj(response, out)
    data = path.read_bytes()
    if digest and sha256(data) != digest:
        sys.exit(f"fetch-fonts: {path.name} is not the pinned release ({sha256(data)})")
    return data


def main() -> None:
    cache = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.home() / "Library/Caches/spectashell-fonts"
    cache.mkdir(parents=True, exist_ok=True)
    archives = {}
    for name, (url, digest) in RELEASES.items():
        fetch(url, cache / name, digest)
        if name.endswith(".zip"):
            archives[name] = zipfile.ZipFile(cache / name)
    OUT.mkdir(parents=True, exist_ok=True)
    for release, member, bundled, digest in FILES:
        data = (cache / release).read_bytes() if member is None else archives[release].read(member)
        if sha256(data) != digest:
            sys.exit(f"fetch-fonts: {member} in {release} is not the pinned file ({sha256(data)})")
        (OUT / bundled).write_bytes(data)
        print(f"{bundled}: {len(data):,} bytes")
    for bundled, parts in LICENCES.items():
        texts = []
        for source, digest in parts:
            if source.startswith("http"):
                name = source.removeprefix("https://raw.githubusercontent.com/").replace("/", "_")
                texts.append(fetch(source, cache / name, digest).decode("utf-8"))
            else:
                release, member = source.split(":", 1)
                texts.append(archives[release].read(member).decode("utf-8"))
        (OUT / bundled).write_text("\n\n".join(t.rstrip() for t in texts) + "\n", encoding="utf-8")
        print(f"{bundled}: from {len(parts)} file(s)")


if __name__ == "__main__":
    main()
