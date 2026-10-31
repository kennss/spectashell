#!/usr/bin/env python3
# build-manual.py
# Author: Kennt Kim
# Created: 2026-10-30 · Last updated: 2026-11-01
#
# Purpose: writes SpectaShell's manual for calidalab.ai from the user help in Docs/help — its one
# source (04-APP.md §7) — as a contents page and a page per document, in the site's design
# (/assets/spectashell/site.css). Checks that every link between the pages and every heading it
# names exists, and fails otherwise.
#
# Usage: scripts/build-manual.py <site-root>
#   <site-root>/spectashell/manual/index.html          the contents, in contents.md's groups
#   <site-root>/spectashell/manual/<document>/index.html  each document, e.g. keepers/
#
# Notes:
# - The Markdown is the help's, a known part of CommonMark: headings, paragraphs, lists nested by
#   indent, block quotes, tables, fenced code, emphasis, code spans and links. Anything else in a
#   document would show as text; the help's own tests keep its form (HelpBookTests).
# - Headings take GitHub's anchors, as the app's viewer does (HelpBook's AnchorNames: lower case,
#   punctuation dropped, spaces as hyphens, a repeated name with -1, -2), so a link written for the
#   app goes to the same heading here.
# - A document's third line (the author line) is shown as "Last updated: <date>", as the app shows
#   it; the title is the page's.
# - The manual is in English only, as the help is; the Korean pages link to it and say so.
# - Every page says the version it is the help of — "For SpectaShell 0.5.0 (1)",
#   client/project.yml's MARKETING_VERSION and CURRENT_PROJECT_VERSION — as the app's Help page says
#   it (AppName.version), so a reader can match the two (Kennt, 2026-10-30). Each page's head names
#   the commit it was made from, marked when Docs/help or project.yml had changes not committed.
# - The pages are never edited on the server: change Docs/help, run this, then build-sitemap.py
#   (a document added or removed changes the sitemap), and deploy.
# - The menu and the foot are the product pages' (Docs/design_handoff_website, built 2026-10-31):
#   Overview · Sessions · Agents · Notifications · SSH Client · Compare · Security · Manual · 한국어
#   and "Get notified", Manual marked; a change to that menu is made in both (Kennt, 2026-10-31:
#   the manual and Security read as another site beside the new pages).

import html
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELP = os.path.join(ROOT, 'Docs', 'help')
CSS_VERSION = '11'


# Inline: code spans, links, emphasis.

def inline(text, link):
    """text as HTML; link maps a Markdown link target to the page's."""
    codes = []

    def keep_code(m):
        codes.append('<code>' + html.escape(m.group(2)) + '</code>')
        return f'\x00{len(codes) - 1}\x00'
    text = re.sub(r'(`+)(.+?)\1', keep_code, text)
    text = text.replace('\\*', '\x01').replace('\\_', '\x02')
    text = html.escape(text, quote=False)

    def make_link(m):
        label, target = m.group(1), m.group(2)
        href = link(html.unescape(target))
        external = href.startswith(('http://', 'https://', 'mailto:'))
        extra = ' rel="noopener"' if external else ''
        return f'<a href="{html.escape(href)}"{extra}>{label}</a>'
    text = re.sub(r'\[([^\]]+)\]\(([^)\s]+)\)', make_link, text)
    text = re.sub(r'\*\*(.+?)\*\*(?!\*)', r'<strong>\1</strong>', text)
    text = re.sub(r'(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])', r'<em>\1</em>', text)
    text = text.replace('\x01', '*').replace('\x02', '_')
    return re.sub(r'\x00(\d+)\x00', lambda m: codes[int(m.group(1))], text)


# Blocks.

class Anchors:
    """HelpBook's AnchorNames."""
    def __init__(self):
        self.used = {}

    @staticmethod
    def slug(text):
        out = ''
        for c in text.lower():
            if c.isalnum() or c in '-_':
                out += c
            elif c == ' ':
                out += '-'
        return out

    def next(self, text):
        base = self.slug(text)
        n = self.used.get(base, 0)
        self.used[base] = n + 1
        return base if n == 0 else f'{base}-{n}'


LIST = re.compile(r'^( *)([-*]|\d+\.) (.*)$')


def plain(heading):
    """A heading's text as its anchor reads it: no Markdown marks."""
    t = re.sub(r'\[([^\]]+)\]\([^)]*\)', r'\1', heading)
    return t.replace('`', '').replace('**', '').replace('*', '')


def blocks(lines, link, anchors, toc):
    out = []
    i = 0
    while i < len(lines):
        line = lines[i]
        if not line.strip():
            i += 1
            continue
        m = re.match(r'^(#{1,4}) (.*)$', line)
        if m:
            level, text = len(m.group(1)), m.group(2).strip()
            anchor = anchors.next(plain(text))
            if level in (2, 3):
                toc.append((level, anchor, plain(text)))
            out.append(f'<h{level} id="{anchor}">{inline(text, link)}'
                       f'<a class="hash" href="#{anchor}" aria-label="Link to this section">#</a></h{level}>')
            i += 1
            continue
        if line.startswith('```'):
            lang = line[3:].strip()
            j = i + 1
            while j < len(lines) and not lines[j].startswith('```'):
                j += 1
            code = html.escape('\n'.join(lines[i + 1:j]))
            out.append(f'<pre class="code"><code data-lang="{html.escape(lang)}">{code}</code></pre>')
            i = j + 1
            continue
        if line.startswith('|'):
            j = i
            while j < len(lines) and lines[j].startswith('|'):
                j += 1
            rows = [split_row(r) for r in lines[i:j]]
            head, body = rows[0], [r for r in rows[2:]]
            t = ['<div class="tw"><table><thead><tr>']
            t += [f'<th>{inline(c, link)}</th>' for c in head]
            t += ['</tr></thead><tbody>']
            for r in body:
                t += ['<tr>'] + [f'<td>{inline(c, link)}</td>' for c in r] + ['</tr>']
            t += ['</tbody></table></div>']
            out.append(''.join(t))
            i = j
            continue
        if line.startswith('>'):
            j = i
            while j < len(lines) and lines[j].startswith('>'):
                j += 1
            inner = [re.sub(r'^> ?', '', l) for l in lines[i:j]]
            out.append('<blockquote>' + blocks(inner, link, anchors, toc) + '</blockquote>')
            i = j
            continue
        if LIST.match(line):
            html_list, i = parse_list(lines, i, link, anchors, toc)
            out.append(html_list)
            continue
        j = i
        para = []
        while j < len(lines) and lines[j].strip() and not re.match(r'^(#{1,4} |```|\||>)', lines[j]) \
                and not LIST.match(lines[j]):
            para.append(lines[j].strip())
            j += 1
        out.append('<p>' + inline(' '.join(para), link) + '</p>')
        i = j
    return '\n'.join(out)


def split_row(row):
    cells = re.split(r'(?<!\\)\|', row.strip().strip('|'))
    return [c.strip().replace('\\|', '|') for c in cells]


def parse_list(lines, i, link, anchors, toc):
    """The list that starts at line i, and the line after it. A line indented deeper than the list
    is its item's; a marker of the list's kind at its indent starts the next item; after a blank
    line, the list goes on only with its next item or a line indented deeper."""
    first = LIST.match(lines[i])
    indent = len(first.group(1))
    ordered = first.group(2)[0].isdigit()

    def same_list(l):
        m = LIST.match(l)
        return m and len(m.group(1)) == indent and m.group(2)[0].isdigit() == ordered

    def lead(l):
        return len(l) - len(l.lstrip())

    items = []
    while i < len(lines) and same_list(lines[i]):
        m = LIST.match(lines[i])
        content_col = indent + len(m.group(2)) + 1
        body = [m.group(3)]
        j = i + 1
        while j < len(lines):
            l = lines[j]
            if not l.strip():
                k = j
                while k < len(lines) and not lines[k].strip():
                    k += 1
                if k < len(lines) and lead(lines[k]) > indent:
                    body += [''] * (k - j)
                    j = k
                    continue
                break
            if lead(l) > indent:
                body.append(l[min(lead(l), content_col):])
            elif same_list(l):
                break
            elif not LIST.match(l) and not re.match(r'^(#|```|\||>)', l):
                body.append(l.strip())  # a lazy continuation of the item's paragraph
            else:
                break
            j += 1
        items.append(blocks(body, link, anchors, toc))
        k = j
        while k < len(lines) and not lines[k].strip():
            k += 1
        if k < len(lines) and same_list(lines[k]):
            i = k
        else:
            i = j
            break
    tag = 'ol' if ordered else 'ul'
    inner = ''.join('<li>' + re.sub(r'^<p>(.*?)</p>(?=\n|$)', r'\1', item, count=1, flags=re.S) + '</li>'
                    for item in items)
    return f'<{tag}>{inner}</{tag}>', i


# The version.

def version():
    """("SpectaShell 0.5.0 (1)", "a1b2c3d" or "a1b2c3d + uncommitted changes")."""
    project = open(os.path.join(ROOT, 'client', 'project.yml')).read()
    short = re.search(r'^\s*MARKETING_VERSION:\s*"?([^"\s]+)"?', project, re.M).group(1)
    build = re.search(r'^\s*CURRENT_PROJECT_VERSION:\s*"?([^"\s]+)"?', project, re.M).group(1)
    git = lambda *a: subprocess.run(['git', *a], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    commit = git('rev-parse', '--short', 'HEAD')
    if git('status', '--porcelain', '--', 'Docs/help', 'client/project.yml'):
        commit += ' + uncommitted changes'
    return f'SpectaShell {short} ({build})', commit


# The help.

def documents():
    """contents.md's groups: [(group, [(file, title)])]."""
    groups = []
    for line in open(os.path.join(HELP, 'contents.md')):
        m = re.match(r'^## (.+)$', line)
        if m:
            groups.append((m.group(1).strip(), []))
        m = re.match(r'^- \[([^\]]+)\]\(([^)]+\.md)\)', line)
        if m and groups:
            groups[-1][1].append((m.group(2), m.group(1)))
    return groups


def read(name):
    text = open(os.path.join(HELP, name)).read().split('\n')
    title = re.sub(r'^# ', '', text[0]).strip()
    updated = ''
    k = 1
    while k < len(text) and (not text[k].strip() or text[k].startswith('>')):
        m = re.search(r'Last updated: (\d{4}-\d{2}-\d{2})', text[k])
        if m:
            updated = m.group(1)
        k += 1
    return title, updated, text[k:]


def page_link(name):
    return '/spectashell/manual/' + name[:-3] + '/'


def link_for(here):
    def link(target):
        if target.startswith(('http://', 'https://', 'mailto:')):
            return target
        if target.startswith('#'):
            return target
        path, _, anchor = target.partition('#')
        if path.endswith('.md') and '/' not in path:
            return page_link(path) + ('#' + anchor if anchor else '')
        raise SystemExit(f'build-manual.py: {here} links to {target}, which is not a help document')
    return link


HEAD = '''<!DOCTYPE html>
<html lang="en">
<head>
<!--
  @file        {file}
  @description Made by sdTerm's scripts/build-manual.py from Docs/help/{source} at {commit}, the help of
               {version}; not edited by hand.
  @author      Kennt Kim
  @company     Calida Lab
-->
<meta charset="UTF-8" />
<meta name="viewport" content="width=device-width, initial-scale=1" />
<title>{title}</title>
<meta name="description" content="{description}" />
<meta property="og:type" content="website" />
<meta property="og:title" content="{title}" />
<meta property="og:url" content="https://www.calidalab.ai{url}" />
<meta property="og:image" content="https://www.calidalab.ai/assets/spectashell/icon-1024.png" />
<meta name="theme-color" content="#0a0a0a" />
<link rel="canonical" href="https://www.calidalab.ai{url}" />
<link rel="icon" type="image/png" href="/assets/icons/spectashell.png" />
<link rel="preconnect" href="https://fonts.googleapis.com" />
<link rel="preconnect" href="https://fonts.gstatic.com" crossorigin />
<link href="https://fonts.googleapis.com/css2?family=Bricolage+Grotesque:opsz,wght@12..96,600;12..96,700;12..96,800&family=Geist+Mono:wght@400;500;600&family=Inter:wght@400;500;600&display=swap" rel="stylesheet" />
<link rel="stylesheet" href="/assets/spectashell/site.css?v={css}" />
</head>
<body class="ss-page">
{menu}
  <div class="wrap">
'''

NOTIFY = 'mailto:kennt@calidalab.ai?subject=SpectaShell%20launch'

# The product pages' menu, as their design has it (header): (path, label).
MENU = [('/spectashell/', 'Overview'), ('/spectashell/sessions/', 'Sessions'), ('/spectashell/agents/', 'Agents'),
        ('/spectashell/notifications/', 'Notifications'), ('/spectashell/ssh/', 'SSH Client'),
        ('/spectashell/compare/', 'Compare'), ('/spectashell/security/', 'Security'),
        ('/spectashell/manual/', 'Manual')]


def menu(current):
    """The product pages' top bar, `current` (a path of MENU) marked."""
    links = '\n'.join(
        f'<a class="ss-nl ss-on" aria-current="page" href="{path}">{label}</a>' if path == current
        else f'<a class="ss-nl" href="{path}">{label}</a>' for path, label in MENU)
    return f'''<div class="ss-root">
<div style="position: relative; z-index: 5; border-bottom: 1px solid #1b1d21; background: rgba(11,12,14,.85)">
<nav class="ss-nav" style="max-width: 1240px; margin: 0 auto; padding: 8px clamp(16px,4vw,40px); display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 4px 24px">
<a href="/spectashell/" style="display: flex; align-items: center; gap: 10px; min-height: 44px; color: #e9eaed; font-weight: 600; font-size: 16px"><img src="/assets/icons/spectashell.png" alt="" style="width: 28px; height: 28px; border-radius: 7px">SpectaShell</a>
<div style="display: flex; flex-wrap: wrap; align-items: center; gap: 0 20px">
{links}
<a class="ss-nl" href="/ko/spectashell/" lang="ko" style="font-family: 'Geist Mono',monospace; font-size: 12px">한국어</a>
<a class="ss-btn" href="{NOTIFY}" style="display: inline-flex; align-items: center; min-height: 38px; margin-left: 4px; padding: 0 14px; border-radius: 10px; background: #ffb84d; color: #1a1410; font-weight: 600; font-size: 14px">Get notified</a>
</div>
</nav>
</div>
</div>'''


FOOT = f'''  </div>
<div class="ss-root">
<section style="max-width: 1200px; margin: 0 auto; padding: clamp(56px,7vw,88px) clamp(16px,4vw,40px); display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 20px; border-top: 1px solid #1b1d21; border-bottom: 1px solid #1b1d21">
<a href="/spectashell/" style="display: flex; flex-direction: column; gap: 6px; min-height: 44px"><span style="font: 500 12px 'Geist Mono',monospace; letter-spacing: .08em; text-transform: uppercase; color: #8a8e98">Back to</span><span style="font: 700 clamp(24px,2.6vw,32px) 'Bricolage Grotesque',sans-serif; color: #e9eaed">Overview →</span></a>
<a class="ss-btn" href="{NOTIFY}" style="display: inline-flex; align-items: center; min-height: 52px; padding: 0 24px; border-radius: 12px; background: #ffb84d; color: #1a1410; font-weight: 600; font-size: 16px">Get notified at launch</a>
</section>
<footer style="max-width: 1240px; margin: 0 auto; padding: 28px clamp(16px,4vw,40px); display: flex; flex-wrap: wrap; justify-content: space-between; gap: 12px 24px; font-size: 13px; color: #8a8e98">
<span>© 2026 Calida Lab · The manual is made from the help inside SpectaShell</span>
<div style="display: flex; flex-wrap: wrap; gap: 8px 20px"><a href="/spectashell/security/" style="color: #a8acb4">Security</a><a href="/spectashell/manual/" style="color: #a8acb4">Manual</a><a href="mailto:kennt@calidalab.ai" style="color: #a8acb4">kennt@calidalab.ai</a></div>
</footer>
</div>
</body>
</html>
'''


def sidebar(groups, current):
    """The contents beside the document; on a phone, the same list folded above it. Two lists, as a
    closed <details> shows nothing on a wide screen whatever its style says."""
    items = []
    for group, docs in groups:
        items.append(f'<div class="mgroup"><div class="mglbl">{html.escape(group)}</div><ul>')
        for name, title in docs:
            on = ' class="on" aria-current="page"' if name == current else ''
            items.append(f'<li><a{on} href="{page_link(name)}">{html.escape(title)}</a></li>')
        items.append('</ul></div>')
    listed = '\n'.join(items)
    return (f'<nav class="mside" aria-label="Manual">\n{listed}\n</nav>\n'
            f'<details class="mfold"><summary>Contents</summary>\n{listed}\n</details>')


def first_sentence(lines):
    para = []
    for l in lines:
        if not l.strip():
            if para:
                break
            continue
        if l.startswith(('#', '|', '```', '>', '-', '*')) or LIST.match(l):
            if para:
                break
            continue
        para.append(l.strip())
    text = re.sub(r'\[([^\]]+)\]\([^)]*\)', r'\1', ' '.join(para)).replace('**', '').replace('`', '')
    m = re.match(r'(.+?[.!?])(\s|$)', text)
    return (m.group(1) if m else text)[:200]


def write(root, rel, content):
    path = os.path.join(root, rel)
    os.makedirs(os.path.dirname(path), exist_ok=True)
    open(path, 'w').write(content)


def main():
    if len(sys.argv) != 2:
        raise SystemExit('usage: build-manual.py <site-root>')
    root = sys.argv[1]
    ver, commit = version()
    groups = documents()
    order = [name for _, docs in groups for name, _ in docs]
    titles = {name: title for _, docs in groups for name, title in docs}
    anchors_of = {}
    pages = {}
    for name in order:
        title, updated, lines = read(name)
        toc = []
        anchors = Anchors()
        anchors.next(title)
        body = blocks(lines, link_for(name), anchors, toc)
        anchors_of[name] = set(anchors.used) | {f'{a}-{n}' for a, c in anchors.used.items() for n in range(1, c)}
        pages[name] = (title, updated, body, toc, first_sentence(lines))

    for k, name in enumerate(order):
        title, updated, body, toc, description = pages[name]
        url = page_link(name)
        prev = order[k - 1] if k > 0 else None
        nxt = order[k + 1] if k + 1 < len(order) else None
        on_page = ''
        if len([t for t in toc if t[0] == 2]) > 1:
            on_page = '<nav class="monpage" aria-label="On this page"><div class="mglbl">On this page</div><ul>' + ''.join(
                f'<li><a href="#{a}">{html.escape(t)}</a></li>' for lvl, a, t in toc if lvl == 2) + '</ul></nav>'
        steps = '<nav class="msteps" aria-label="Next and previous">'
        steps += (f'<a class="prev" href="{page_link(prev)}"><span>Previous</span>{html.escape(titles[prev])}</a>'
                  if prev else '<span></span>')
        steps += (f'<a class="next" href="{page_link(nxt)}"><span>Next</span>{html.escape(titles[nxt])}</a>'
                  if nxt else '<span></span>')
        steps += '</nav>'
        page = HEAD.format(file=f'spectashell/manual/{name[:-3]}/index.html', source=name,
                           title=f'{html.escape(title)} — SpectaShell Manual', description=html.escape(description),
                           url=url, css=CSS_VERSION, version=ver, commit=commit,
                           menu=menu('/spectashell/manual/'))
        page += (f'    <nav class="crumb" aria-label="Breadcrumb"><a href="/spectashell/manual/">Manual</a><span>/</span>'
                 f'<span>{html.escape(title)}</span></nav>\n')
        page += '<div class="manual">\n' + sidebar(groups, name) + '\n<article class="mdoc">\n'
        page += f'<h1>{html.escape(title)}</h1>\n'
        page += f'<p class="mupd">For {ver}' + (f' · Last updated: {updated}' if updated else '') + '</p>\n'
        page += on_page + '\n' + body + '\n' + steps + '\n</article>\n</div>\n' + FOOT
        write(root, f'spectashell/manual/{name[:-3]}/index.html', page)

    # The contents.
    url = '/spectashell/manual/'
    page = HEAD.format(file='spectashell/manual/index.html', source='contents.md', title='Manual — SpectaShell',
                       description='The SpectaShell manual: connecting to hosts, shells that keep running, the '
                                   'terminal, files, ports and pages, devices and keys, teams, and reference.',
                       url=url, css=CSS_VERSION, version=ver, commit=commit,
                           menu=menu('/spectashell/manual/'))
    page += ('<section class="hero mhero"><span class="eyebrow">SpectaShell · Manual</span><h1>Manual</h1>'
             '<p class="lede">The help that comes with SpectaShell, to read before you install it: how to connect '
             'to your hosts, keep shells running, work in the terminal, and share with a team.</p>'
             f'<p class="mver">For {ver}. The app’s Help shows the same version, on every page.</p></section>\n')
    page += '<div class="mcards">\n'
    for group, docs in groups:
        page += f'<section class="mcgroup"><h2>{html.escape(group)}</h2><div class="mcgrid">\n'
        for name, title in docs:
            page += (f'<a class="mcard" href="{page_link(name)}"><h3>{html.escape(title)}</h3>'
                     f'<p>{html.escape(pages[name][4])}</p></a>\n')
        page += '</div></section>\n'
    page += '</div>\n' + FOOT
    write(root, 'spectashell/manual/index.html', page)

    # Every link between the pages leads to a page and a heading that exist.
    broken = []
    for name in order:
        body = pages[name][2]
        for href in re.findall(r'href="(/spectashell/manual/[^"]*|#[^"]*)"', body):
            target, _, anchor = href.partition('#')
            doc = name if not target else next((n for n in order if page_link(n) == target), None)
            if doc is None:
                broken.append(f'{name}: {href}')
            elif anchor and anchor not in anchors_of[doc]:
                broken.append(f'{name}: {href} (no such heading)')
    if broken:
        raise SystemExit('build-manual.py: links that lead nowhere:\n  ' + '\n  '.join(broken))
    print(f'build-manual.py: {len(order)} documents of {ver}, from {commit}, written to {root}/spectashell/manual/')


main()
