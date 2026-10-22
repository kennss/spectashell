#!/usr/bin/env python3
# take-from-silicondesk.py
# Author: Kennt Kim
# Created: 2026-10-23 · Last updated: 2026-10-23
#
# Purpose: copies a file from the SiliconDesk repository into sdTerm the way AGENTS.md asks: the
# header keeps its created date and notes, gains a note naming the SiliconDesk file it came from,
# and its last-updated date becomes today. Later edits to the copy are made by hand.
#
# Usage: scripts/take-from-silicondesk.py <silicondesk-root> <relative source> <destination>
#
# Notes:
# - Go, shell, TOML and proto headers: `// name` or `# name`, `Created: … · Last updated: …`, an
#   optional `Notes:` section. Swift headers: `//  @lastUpdated`, notes after the header block.
# - The origin note is added once; running it again on the same file does not add another.

import datetime
import pathlib
import re
import sys

TODAY = datetime.date.today().isoformat()


def take(root: pathlib.Path, rel: str, dest: pathlib.Path) -> None:
    text = (root / rel).read_text(encoding="utf-8")
    origin = f"Taken from SiliconDesk's {rel} on {TODAY}."
    lines = text.split("\n")
    if dest.suffix == ".swift":
        lines = [re.sub(r"(//  @lastUpdated\s+)\S+", rf"\g<1>{TODAY}", l) for l in lines]
        # Swift: the notes follow the header block, after a `//` line; add the origin as a paragraph.
        for i, l in enumerate(lines):
            if l.startswith("//  @lastUpdated"):
                lines[i + 1:i + 1] = ["//", f"//  {origin}"]
                break
    else:
        mark = "#" if lines[0].startswith("#") and not lines[0].startswith("#!") else "//"
        if lines[0].startswith("#!"):
            mark = "#"
        lines = [re.sub(r"(Last updated: )\d{4}-\d{2}-\d{2}", rf"\g<1>{TODAY}", l) for l in lines]
        notes = next((i for i, l in enumerate(lines) if l.strip() == f"{mark} Notes:"), None)
        if notes is not None:
            lines.insert(notes + 1, f"{mark} - {origin}")
        else:
            # No Notes section: add one at the end of the header comment block.
            end = next(i for i, l in enumerate(lines) if i > 0 and not l.startswith(mark))
            lines[end:end] = [mark, f"{mark} Notes:", f"{mark} - {origin}"]
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_text("\n".join(lines), encoding="utf-8")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__ or "usage: take-from-silicondesk.py <root> <rel> <dest>")
    take(pathlib.Path(sys.argv[1]), sys.argv[2], pathlib.Path(sys.argv[3]))
