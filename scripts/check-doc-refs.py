#!/usr/bin/env python3
# check-doc-refs.py
# Author: Kennt Kim
# Created: 2026-10-30 · Last updated: 2026-10-30
#
# Purpose: checks that every reference to a section of this repository's design documents —
# `02-CONNECTIONS.md §3`, `Docs/design/01-DESIGN.md §3.2`, a bare `§2` inside one of them — names a
# section that document has (AGENTS.md, Writing documents). Run by scripts/check.sh; exits 1 with
# the list of references that lead nowhere.
#
# Notes:
# - The documents checked are those named in DOCUMENTS; any other document's sections (SiliconDesk's
#   PROTOCOL.md, the design handoff's README) are not this repository's to check.
# - A reference may break across two lines of a comment ("01-DESIGN.md" at a line's end, "§5" on the
#   next); a list after one (", §4", " and §6") names the same document.
# - A bare `§n` means the document it is written in, inside these documents only. In code a bare
#   section is not checked: which document it means is the comment's, which a script cannot know
#   (an RFC's, the design handoff's); a reference in code names its document.
# - A section of an RFC or of the design handoff's rounds ("RFC 4253 §6.6", "round 3 §8") is not a
#   reference to these documents.
# - A link to one of them followed by a section ([01-DESIGN.md](01-DESIGN.md) §5) names that
#   document's section; an inline code span in a document is an example and is not read.
# - Docs/DesignV3 (not tracked) and the engine's own files are read too: the engine is a submodule
#   whose comments name these documents.

import os
import re
import subprocess
import sys

DOCUMENTS = {
    '01-DESIGN.md': 'Docs/design/01-DESIGN.md',
    '02-CONNECTIONS.md': 'Docs/design/02-CONNECTIONS.md',
    '03-FILES.md': 'Docs/design/03-FILES.md',
    '04-APP.md': 'Docs/design/04-APP.md',
    '05-WINDOWS.md': 'Docs/design/05-WINDOWS.md',
    '06-SYNC.md': 'Docs/design/06-SYNC.md',
    '07-TEAMS.md': 'Docs/design/07-TEAMS.md',
    'USERS.md': 'Docs/USERS.md',
    'TEAM-ACCOUNTS.md': 'Docs/TEAM-ACCOUNTS.md',
    'KEEPER.md': 'engine/Docs/KEEPER.md',
}
SEP = r'(?:[ \t]*(?:\n[ \t]*(?://+|#+|>|\*)?[ \t]*)?)'
NAMES = '|'.join(re.escape(n) for n in DOCUMENTS)
EXPLICIT = re.compile(r'(?<![\w-])(?:Docs/|engine/Docs/)?(' + NAMES + r')' + SEP + r'§(\d+(?:\.\d+)*)')
# A link to one of them, then its section: [01-DESIGN.md](01-DESIGN.md) §5.
LINKED = re.compile(r'\[(?:[^\]]*/)?(' + NAMES + r')\]\([^)]*\)' + SEP + r'§(\d+(?:\.\d+)*)')
CHAIN = re.compile(r'(?:,|;| and|, and)' + SEP + r'§(\d+(?:\.\d+)*)')
BARE = re.compile(r'§(\d+(?:\.\d+)*)')
ANY_NAME_BEFORE = re.compile(r'([A-Za-z0-9_./-]+\.md|README|ARCHITECTURE|SDTERM-2|RFC ?\d+|[Rr]ound \d+)' + SEP + r'$')


def sections(path):
    found = set()
    for line in open(path):
        m = re.match(r'^#{2,4} (\d+(?:\.\d+)*)\.? ', line)
        if m:
            found.add(m.group(1))
    return found


def tracked(repo):
    out = subprocess.run(['git', 'ls-files'], cwd=repo, capture_output=True, text=True).stdout.split('\n')
    return [os.path.normpath(os.path.join(repo, f)) for f in out if f]


def main():
    here = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    os.chdir(here)
    have = {name: sections(path) for name, path in DOCUMENTS.items() if os.path.exists(path)}
    own = {path: name for name, path in DOCUMENTS.items()}
    broken = []
    for path in tracked('.') + tracked('engine'):
        if path.startswith('Docs/DesignV3') or not os.path.isfile(path):
            continue
        try:
            text = open(path).read()
        except UnicodeDecodeError:
            continue
        line = lambda i: text.count('\n', 0, i) + 1

        def check(name, number, at):
            if name in have and number not in have[name]:
                broken.append(f'{path}:{line(at)}: {name} §{number}')

        if path.endswith('.md'):
            # An inline code span is an example ("a bare `§2`"), not a reference.
            text = re.sub(r'`[^`\n]*`', lambda m: ' ' * len(m.group(0)), text)
        explicit_spans = []
        for m in list(EXPLICIT.finditer(text)) + list(LINKED.finditer(text)):
            check(m.group(1), m.group(2), m.start())
            end = m.end()
            while True:
                c = CHAIN.match(text, end)
                if not c:
                    break
                check(m.group(1), c.group(1), c.start())
                explicit_spans.append((c.start(), c.end()))
                end = c.end()
            explicit_spans.append((m.start(), end))
        inside = lambda i: any(a <= i < b for a, b in explicit_spans)
        for b in BARE.finditer(text):
            if inside(b.start()) or ANY_NAME_BEFORE.search(text[max(0, b.start() - 80):b.start()]):
                continue
            if path in own:
                check(own[path], b.group(1), b.start())
    if broken:
        print('check-doc-refs.py: these references name no section of their document:', file=sys.stderr)
        for b in broken:
            print('  ' + b, file=sys.stderr)
        sys.exit(1)
    print(f'check-doc-refs.py: every reference to {len(have)} documents names a section they have')


main()
