#!/usr/bin/env python3
# build-sitemap.py
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-21
#
# Purpose: writes SpectaShell's entries of calidalab.ai's sitemap from the pages themselves, so a
# page added to the site (a product page, a document of the manual) is never left out of it again:
# on 2026-11-01 the sitemap, kept by hand, named 4 of the 23 pages. The sitemap is the whole site's,
# with Calida Lab's other products in it; their entries are kept as they are, and only SpectaShell's
# (/spectashell/ and each language's, /<lang>/spectashell/) are made again.
#
# Usage: scripts/build-sitemap.py <site-root> <sitemap.xml>
#   <site-root>    the site as deployed, with spectashell/ and <lang>/spectashell/ (build-manual.py's)
#   <sitemap.xml>  the site's sitemap, a copy of the server's; rewritten in place
#
# Notes:
# - Each entry is what its page says of itself, never a list kept here: the address is the page's
#   canonical link, its languages are its hreflang links, as the page states them to search engines.
#   A page without a canonical link, or marked noindex, fails the build or is left out.
# - lastmod is written only where a page states its date — a document of the manual, "Last updated:
#   <date>", its help document's date. The product pages state none, and a sitemap's lastmod is
#   optional; a date guessed from the build (the files' times, today) would be wrong for most of
#   them, and search engines stop trusting a sitemap whose dates are wrong.
# - The other entries are copied byte for byte, so this changes nothing of the other products.
# - The languages are build-manual.py's (LANGS), the one place they are named.

import html
import importlib.util
import os
import re
import sys

_spec = importlib.util.spec_from_file_location(
    'build_manual', os.path.join(os.path.dirname(os.path.abspath(__file__)), 'build-manual.py'))
_manual = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(_manual)
LANGS = list(_manual.LANGS)
PRODUCT_DIRS = ('spectashell', *(os.path.join(lang, 'spectashell') for lang in LANGS))
SITE = 'https://www.calidalab.ai'


def language(path):
    """The language of a SpectaShell page's path, 'en' or a code of LANGS; None for another product's."""
    if path.startswith('/spectashell/'):
        return 'en'
    return next((lang for lang in LANGS if path.startswith(f'/{lang}/spectashell/')), None)


def ours(loc):
    return language(loc[len(SITE):] if loc.startswith(SITE) else '') is not None


def page_entry(path):
    text = open(path, encoding='utf-8').read()
    head = text.split('</head>', 1)[0]
    if re.search(r'<meta\s+name="robots"\s+content="[^"]*noindex', head, re.I):
        return None
    canonical = re.search(r'<link\s+rel="canonical"\s+href="([^"]+)"', head)
    if not canonical:
        raise SystemExit(f'build-sitemap: {path} has no canonical link')
    loc = html.unescape(canonical.group(1))
    if not ours(loc):
        raise SystemExit(f'build-sitemap: {path} names {loc}, not a SpectaShell page of {SITE}')
    alternates = [(lang, html.unescape(href)) for lang, href in
                  re.findall(r'<link\s+rel="alternate"\s+hreflang="([^"]+)"\s+href="([^"]+)"', head)]
    updated = re.search(r'Last updated: (\d{4}-\d{2}-\d{2})', text)
    return loc, alternates, updated.group(1) if updated else None


def entry_xml(loc, alternates, lastmod):
    lines = ['  <url>', f'    <loc>{html.escape(loc)}</loc>']
    lines += [f'    <xhtml:link rel="alternate" hreflang="{lang}" href="{html.escape(href)}"/>'
              for lang, href in alternates]
    if lastmod:
        lines.append(f'    <lastmod>{lastmod}</lastmod>')
    lines.append('  </url>')
    return '\n'.join(lines)


def main():
    if len(sys.argv) != 3:
        raise SystemExit('usage: build-sitemap.py <site-root> <sitemap.xml>')
    root, sitemap = sys.argv[1], sys.argv[2]

    entries = {}
    for product in PRODUCT_DIRS:
        for folder, _, files in os.walk(os.path.join(root, product)):
            if 'index.html' in files:
                entry = page_entry(os.path.join(folder, 'index.html'))
                if entry:
                    if entry[0] in entries:
                        raise SystemExit(f'build-sitemap: two pages name {entry[0]}')
                    entries[entry[0]] = entry
    if not entries:
        raise SystemExit(f'build-sitemap: no SpectaShell pages under {root}')

    # Every language a page names must be a page here too, or the sitemap would send search engines
    # to an address that is not on the site.
    for loc, alternates, _ in entries.values():
        for _, href in alternates:
            if ours(href) and href not in entries:
                raise SystemExit(f'build-sitemap: {loc} names {href}, which is not a page of {root}')

    def order(loc):
        path = loc[len(SITE):]
        lang = language(path)
        base = path if lang == 'en' else path[len(lang) + 1:]
        # The landing page first, then the product pages, then the manual; each English, then LANGS' order.
        return (base != '/spectashell/', base.startswith('/spectashell/manual/'), base,
                -1 if lang == 'en' else LANGS.index(lang))

    text = open(sitemap, encoding='utf-8').read()
    blocks = list(re.finditer(r'[ \t]*<url>.*?</url>\n?', text, re.S))
    if not blocks or '</urlset>' not in text:
        raise SystemExit(f'build-sitemap: {sitemap} is not a sitemap with entries')
    kept = []
    insert_at = None
    for block in blocks:
        loc = re.search(r'<loc>([^<]+)</loc>', block.group(0))
        if loc and ours(html.unescape(loc.group(1))):
            insert_at = len(kept) if insert_at is None else insert_at
        else:
            kept.append(block.group(0))
    if insert_at is None:
        insert_at = len(kept)
    generated = [entry_xml(*entries[loc]) + '\n' for loc in sorted(entries, key=order)]
    body = ''.join(kept[:insert_at] + generated + kept[insert_at:])
    out = text[:blocks[0].start()] + body + text[blocks[-1].end():]
    open(sitemap, 'w', encoding='utf-8').write(out)
    print(f'build-sitemap: {len(entries)} SpectaShell pages, {len(kept)} other entries kept')


if __name__ == '__main__':
    main()
