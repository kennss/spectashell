#!/usr/bin/env python3
# build-manual.py
# Author: Kennt Kim
# Created: 2026-10-30 · Last updated: 2026-12-16
#
# Purpose: writes the pages of SpectaShell's website that are made from this repository, in the
# site's design (/assets/spectashell/site.css): the manual, from the user help in Docs/help — its
# one source (04-APP.md §7) — as a contents page and a page per document; the privacy policy and the
# support page, from Docs/site; and the product pages' menu, which every English page shares, with
# its script and its rules. Checks that every link between the manual's pages and every heading it
# names exists, and fails otherwise.
#
# Usage: scripts/build-manual.py <site-root>
#   <site-root>/spectashell/manual/index.html          the contents, in contents.md's groups
#   <site-root>/spectashell/manual/<document>/index.html  each document, e.g. keepers/
#   <site-root>/spectashell/privacy/index.html, support/index.html   Docs/site's pages
#   <site-root>/assets/spectashell/menu.js, and the menu's block of site.css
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
# - The manual is in English only, as the help is; the other languages' pages link to it and say so.
# - The pages name no version (Kennt, 2026-11-01): "For SpectaShell 0.5.0 (1)" beside the site's
#   "Coming soon" read as a question — a beta or a development build? — to the agents that read the
#   site for their users. Each page's head names the commit it was made from, marked when Docs/help
#   had changes not committed.
# - The pages are never edited on the server: change Docs/help, run this, then build-sitemap.py
#   (a document added or removed changes the sitemap), and deploy.
# - The menu and the foot are the product pages' (Docs/design_handoff_website, built 2026-10-31):
#   Overview · Sessions · Agents · Notifications · SSH Client · Compare · Security · Manual, the
#   language list (English, 한국어, 日本語, 简体中文; LANGS) and "Get the Beta", Manual marked (Kennt, 2026-10-31: the manual and Security read as another
#   site beside the new pages). The menu is made here alone, nav(); the design pages' build
#   (Docs/design_handoff_website/build/build_site.py) imports it for the product pages and Security.
# - On a narrow screen the menu folds behind a button (Kennt, 2026-11-01: on a phone its nine links
#   took a quarter of the first screen), "Get the Beta" staying beside it.
# - The calls to be told at launch became the Mac app's download on 2026-11-02 (0.9.0, a beta, and
#   named so on every button: "Download the Mac Beta"; Kennt), and from 2026-11-04 the iPad and iPhone's TestFlight
#   beta beside it, the menu's "Get the Beta" going to the home page's buttons: the
#   menu's button, the foot's and the product pages' (download_button), each with what it needs and
#   that iPad and iPhone follow beside it. They link a name that stays, SpectaShell.dmg, which the
#   release points at its newest disk image (01-DESIGN.md §8.2), so no page changes with a release. The fold is the script's:
#   without it the links wrap as before, so the menu is never out of reach.
# - The source is linked from every page since the repository went public (Kennt, 2026-12-14): the
#   GitHub mark last in the menu's links (with its name where they fold behind the button: beside
#   "Get the Beta" it pushed the bar onto two lines on a phone), and "GitHub" in the foot, both to
#   REPOSITORY.
# - The Mac download is the repository's newest GitHub release since 2026-12-16 (Kennt: a public
#   repository with no release reads as abandoned, and a release counts its downloads and tells its
#   watchers): DOWNLOAD, a name that stays from one release to the next (scripts/publish-mac.sh).
#   The site's own /spectashell/download/SpectaShell.dmg, which the buttons led to before
#   (DOWNLOAD_BEFORE), is sent there by the web server, for the links to it already out.
# - Docs/site's pages are written like the help, but a link in them is a whole address, as they
#   are read on the website alone.

import html
import os
import re
import subprocess
import sys

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
HELP = os.path.join(ROOT, 'Docs', 'help')
SITE_DOCS = os.path.join(ROOT, 'Docs', 'site')
# The stylesheet's version in every page's link to it, raised with each change to its rules, so a browser or Cloudflare
# holding the last one fetches it again (16: the menu's GitHub mark, 2026-12-14).
CSS_VERSION = '16'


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


# The commit the pages are made from.

def made_from():
    """"a1b2c3d", or "a1b2c3d + uncommitted changes" when the help had changes not committed."""
    git = lambda *a: subprocess.run(['git', *a], cwd=ROOT, capture_output=True, text=True).stdout.strip()
    commit = git('rev-parse', '--short', 'HEAD')
    if git('status', '--porcelain', '--', 'Docs/help', 'Docs/site'):
        commit += ' + uncommitted changes'
    return commit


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


def read(name, folder=HELP):
    text = open(os.path.join(folder, name)).read().split('\n')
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


def site_link(here):
    """A link of Docs/site's pages: a whole address, as they are read on the website alone."""
    def link(target):
        if target.startswith(('https://', 'mailto:', '#')):
            return target
        raise SystemExit(f'build-manual.py: Docs/site/{here} links to {target}, which is not a whole address')
    return link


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
  @description Made by sdTerm's scripts/build-manual.py from Docs/{source} at {commit};
               not edited by hand.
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
<script src="/assets/spectashell/menu.js?v={css}" defer></script>
</head>
<body class="ss-page">
{menu}
  <div class="wrap">
'''

# The Mac app's newest disk image, under a name that stays (the notes); and what is said beside its button.
DOWNLOAD = 'https://github.com/kennss/spectashell/releases/latest/download/SpectaShell.dmg'
# Where the buttons led before, so a build finds a button made then (build_site.py's downloads) and makes it again.
DOWNLOAD_BEFORE = ('/spectashell/download/SpectaShell.dmg',)
# The iPad and iPhone beta's public TestFlight link (Kennt, 2026-11-04: the beta review passed).
TESTFLIGHT = 'https://testflight.apple.com/join/wMgwwcKb'
DOWNLOAD_NOTE = 'Free · macOS 15, iPadOS 18, iOS 18 or later'
# SpectaShell's source (README.md), linked from the menu and the foot.
REPOSITORY = 'https://github.com/kennss/spectashell'
# Where the menu's Get the Beta goes: the home page's buttons (build_site.py puts the anchor there).
BETA = '/spectashell/#beta'
# The end of a download group, so a build finds a group it made before and makes it again (build_site.py's downloads).
DOWNLOAD_END = '<!--/ss-dl-->'

# The product pages' menu, as their design has it (header): (path, label).
MENU = [('/spectashell/', 'Overview'), ('/spectashell/sessions/', 'Sessions'), ('/spectashell/agents/', 'Agents'),
        ('/spectashell/notifications/', 'Notifications'), ('/spectashell/ssh/', 'SSH Client'),
        ('/spectashell/compare/', 'Compare'), ('/spectashell/security/', 'Security'),
        ('/spectashell/manual/', 'Manual')]

# The site's languages beside English (Kennt: Korean on 2026-11-01, Japanese and Simplified Chinese on 2026-11-21,
# each on a par with the English and written anew in it, not translated). A language's pages are under
# /<code>/spectashell/, and the code is their lang and hreflang too, as calidalab.ai's own /ja/ and /zh-Hans/ (its /zh/
# is Traditional Chinese). The product pages and Security have a page in each; the manual, the privacy policy and the
# support page are the help's and Docs/site's, in English only, and every language's menu and foot say so.
LANGS = {
    'ko': {'name': '한국어', 'language': '언어', 'menu_label': '메뉴', 'beta': '베타 받기',
           'source': 'GitHub의 SpectaShell 소스',
           'menu': ('개요', 'Sessions', 'Agents', '알림', 'SSH 클라이언트', '비교', '보안', '매뉴얼(영문)'),
           'download': ('Mac 베타 다운로드', 'iPad·iPhone 베타 참여', '무료 · macOS 15, iPadOS 18, iOS 18 이상'),
           'foot': ('보안', '매뉴얼(영문)', '개인정보 처리방침(영문)', '지원(영문)')},
    'ja': {'name': '日本語', 'language': '言語', 'menu_label': 'メニュー', 'beta': 'ベータ版を入手',
           'source': 'GitHubのSpectaShellのソース',
           'menu': ('概要', 'セッション', 'エージェント', '通知', 'SSHクライアント', '比較', 'セキュリティ',
                    'マニュアル（英語）'),
           'download': ('Mac版ベータをダウンロード', 'iPad・iPhoneのベータに参加', '無料 · macOS 15、iPadOS 18、iOS 18以降'),
           'foot': ('セキュリティ', 'マニュアル（英語）', 'プライバシーポリシー（英語）', 'サポート（英語）')},
    'zh-Hans': {'name': '简体中文', 'language': '语言', 'menu_label': '菜单', 'beta': '获取测试版',
                'source': 'GitHub 上的 SpectaShell 源代码',
                'menu': ('概览', '会话', '智能体', '通知', 'SSH 客户端', '对比', '安全', '使用手册（英文）'),
                'download': ('下载 Mac 测试版', '加入 iPad 和 iPhone 测试', '免费 · 支持 macOS 15、iPadOS 18、iOS 18 及更高版本'),
                'foot': ('安全', '使用手册（英文）', '隐私政策（英文）', '帮助与支持（英文）')},
}
ENGLISH = {'name': 'English', 'language': 'Language', 'menu_label': 'Menu', 'beta': 'Get the Beta',
           'source': 'SpectaShell’s source on GitHub',
           'menu': tuple(label for _, label in MENU),
           'download': ('Download the Mac Beta', 'Join the iPad & iPhone Beta', DOWNLOAD_NOTE),
           'foot': ('Security', 'Manual', 'Privacy', 'Support')}
assert all(len(words['menu']) == len(MENU) for words in LANGS.values())
# The pages in English only: a link to one stays English on every language's page.
ENGLISH_ONLY = ('/spectashell/manual/', '/spectashell/privacy/', '/spectashell/support/')


def words_of(lang):
    return ENGLISH if lang == 'en' else LANGS[lang]


def localized(path, lang):
    """Where a link to the English page `path` leads on a page in `lang` ('en' or a code of LANGS): its twin in that
    language, but for the pages in English only."""
    return path if lang == 'en' or path.startswith(ENGLISH_ONLY) else f'/{lang}{path}'


def download_button(style: str, lang: str = 'en', note: bool = True) -> str:
    """A call's buttons as the beta's: the Mac app's download, styled as the call was, and the iPad and iPhone's
    TestFlight beta beside it, outlined in the same colour (Kennt, 2026-11-04), with what they need under them: one group,
    so they stay together wherever the call stood; in `lang`'s words. Without the note, the buttons alone: the home's
    hero puts it under its row of buttons instead, where it would otherwise push them apart (build_site.py's
    HERO_NOTE)."""
    mac, ios, words = words_of(lang)['download']
    outline = style.replace('background: #ffb84d; color: #1a1410', 'border: 1px solid #ffb84d; color: #ffb84d')
    buttons = (f'<a class="ss-btn" href="{DOWNLOAD}" style="{style}">{mac}</a>'
               f'<a class="ss-ghost" href="{TESTFLIGHT}" rel="noopener" style="{outline}">{ios}</a>')
    if not note:
        return buttons
    return (f'<span class="ss-dl" style="display: inline-flex; flex-direction: column; align-items: center; gap: 8px">'
            f'<span style="display: inline-flex; flex-wrap: wrap; justify-content: center; gap: 10px">{buttons}</span>'
            f'<span style="font-size: 13px; color: #8a8e98">{words}</span></span>{DOWNLOAD_END}')


# The source's link in the menu: GitHub's mark (Octicons' mark-github, MIT), drawn in the link's colour.
GITHUB = ('<svg viewBox="0 0 16 16" width="20" height="20" aria-hidden="true" fill="currentColor"><path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.06-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27.68 0 1.36.09 2 .27 1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.013 8.013 0 0016 8c0-4.42-3.58-8-8-8z"/></svg>')

# The language list's mark: a globe, drawn in the link's colour.
GLOBE = ('<svg viewBox="0 0 16 16" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="1.3">'
         '<circle cx="8" cy="8" r="6.5"/><path d="M1.5 8h13M8 1.5c1.9 2 2.8 4.1 2.8 6.5S9.9 12.5 8 14.5'
         'M8 1.5C6.1 3.5 5.2 5.6 5.2 8s.9 4.5 2.8 6.5"/></svg>')


def nav(current, lang='en', page=None):
    """The product pages' top bar in `lang`, `current` (a path of MENU, or None) marked: the links, folded behind the
    button on a narrow screen by menu.js, the language list, and "Get the Beta" beside them. The language list leads to
    `page`'s twin in each language (the English path of the page the bar is on); for a page in English only, or none
    given, to each language's Overview. Until 2026-11-21 it was one link, to Korean or back to English."""
    words = words_of(lang)
    def link(path, label):
        target = localized(path, lang)
        extra = ' hreflang="en"' if lang != 'en' and target == path else ''
        if path == current:
            return f'<a class="ss-nl ss-on" aria-current="page" href="{target}"{extra}>{label}</a>'
        return f'<a class="ss-nl" href="{target}"{extra}>{label}</a>'
    links = '\n'.join(link(path, label) for (path, _), label in zip(MENU, words['menu']))
    twin = page if page and not page.startswith(ENGLISH_ONLY) else '/spectashell/'
    choices = '\n'.join(
        f'<a class="ss-nl" href="{localized(twin, code)}" lang="{code}" hreflang="{code}"'
        + (' aria-current="true"' if code == lang else '') + f'>{words_of(code)["name"]}</a>'
        for code in ['en', *LANGS])
    switch = (f'<details class="ss-lang"><summary aria-label="{words["language"]}: {words["name"]}">{GLOBE}'
              f'{words["name"]}</summary><div class="ss-lang-list">\n{choices}\n</div></details>')
    home = localized('/spectashell/', lang)
    beta = localized('/spectashell/', lang) + '#beta'
    return f'''<nav class="ss-nav" aria-label="SpectaShell" style="max-width: 1240px; margin: 0 auto; padding: 8px clamp(16px,4vw,40px); display: flex; flex-wrap: wrap; align-items: center; justify-content: space-between; gap: 4px 24px">
<a href="{home}" style="display: flex; align-items: center; gap: 10px; min-height: 44px; color: #e9eaed; font-weight: 600; font-size: 16px"><img src="/assets/icons/spectashell.png" alt="" style="width: 28px; height: 28px; border-radius: 7px">SpectaShell</a>
<div class="ss-navr">
<div class="ss-links" id="ss-links">
{links}
{switch}
<a class="ss-nl ss-gh" href="{REPOSITORY}" rel="noopener" aria-label="{words['source']}" title="{words['source']}">{GITHUB}<span class="ss-gh-t">GitHub</span></a>
</div>
<a class="ss-btn" href="{beta}" style="display: inline-flex; align-items: center; min-height: 38px; margin-left: 4px; padding: 0 14px; border-radius: 10px; background: #ffb84d; color: #1a1410; font-weight: 600; font-size: 14px">{words['beta']}</a>
<button class="ss-menu" type="button" aria-controls="ss-links" aria-expanded="false" aria-label="{words['menu_label']}" hidden><span></span><span></span><span></span></button>
</div>
</nav>'''


def menu(current, page=None):
    """The top bar with its band, for a page of its own (the manual's, Docs/site's), in English."""
    return f'''<div class="ss-root">
<div style="position: relative; z-index: 5; border-bottom: 1px solid #1b1d21; background: rgba(11,12,14,.85)">
{nav(current, page=page)}
</div>
</div>'''


def foot_links(lang='en'):
    """The foot's links on a page in `lang`: Security in that language; the manual, Privacy and Support in English, and
    on another language's page marked so; the source on GitHub; the address to write to."""
    def a(path, label):
        target = localized(path, lang)
        extra = ' hreflang="en"' if lang != 'en' and target == path else ''
        return f'<a href="{target}"{extra} style="color: #a8acb4">{label}</a>'
    paths = ('/spectashell/security/', '/spectashell/manual/', '/spectashell/privacy/', '/spectashell/support/')
    return ('<div style="display: flex; flex-wrap: wrap; gap: 8px 20px">'
            + ''.join(a(path, label) for path, label in zip(paths, words_of(lang)['foot']))
            + f'<a href="{REPOSITORY}" rel="noopener" style="color: #a8acb4">GitHub</a>'
            + '<a href="mailto:kennt@calidalab.ai" style="color: #a8acb4">kennt@calidalab.ai</a></div>')


# The foot's links, the same on every English page.
FOOT_LINKS = foot_links()

# What the foot's links were before Privacy and Support, as the design pages still have them.
FOOT_LINKS_DESIGN = ('<div style="display: flex; flex-wrap: wrap; gap: 8px 20px">'
                     '<a href="/spectashell/security/" style="color: #a8acb4">Security</a>'
                     '<a href="/spectashell/manual/" style="color: #a8acb4">Manual</a>'
                     '<a href="mailto:kennt@calidalab.ai" style="color: #a8acb4">kennt@calidalab.ai</a></div>')

# The menu's script: it folds the links behind the button on a narrow screen. Escape, a link, a
# click outside and a wider window close it. The language list is a <details>, open and closed by
# the browser without the script; the script closes it too on Escape and a click outside it.
MENU_JS = """// menu.js — made by sdTerm's scripts/build-manual.py; not edited by hand.
// Folds the product pages' menu behind its button on a narrow screen (site.css, the menu's block),
// and closes the language list on Escape or a click outside it.
(function () {
  var nav = document.querySelector('.ss-nav');
  if (!nav) return;
  var lang = nav.querySelector('.ss-lang');
  if (lang) {
    document.addEventListener('click', function (e) { if (lang.open && !lang.contains(e.target)) lang.open = false; });
    document.addEventListener('keydown', function (e) {
      if (e.key !== 'Escape' || !lang.open) return;
      lang.open = false;
      lang.querySelector('summary').focus();
      e.stopImmediatePropagation();  // the list closes first; a second Escape closes the menu
    });
  }
  var button = nav.querySelector('.ss-menu'), links = document.getElementById('ss-links');
  if (!button || !links) return;
  nav.classList.add('ss-js');
  button.hidden = false;
  function open(on) {
    nav.classList.toggle('ss-open', on);
    button.setAttribute('aria-expanded', on ? 'true' : 'false');
  }
  button.addEventListener('click', function () { open(button.getAttribute('aria-expanded') !== 'true'); });
  links.addEventListener('click', function (e) { if (e.target.closest('a')) open(false); });
  document.addEventListener('click', function (e) { if (!nav.contains(e.target)) open(false); });
  document.addEventListener('keydown', function (e) {
    if (e.key === 'Escape' && nav.classList.contains('ss-open')) { open(false); button.focus(); }
  });
  if (window.matchMedia) {
    var wide = matchMedia('(min-width: 1081px)');
    (wide.addEventListener ? wide.addEventListener.bind(wide, 'change') : wide.addListener.bind(wide))(
      function (e) { if (e.matches) open(false); });
  }
})();
"""

# The menu's rules: wide, the links and "Get notified" in a row; 1080 pixels or narrower, where the
# nine links would wrap (they did at 1024), the links behind the button, in a panel under the bar.
MENU_CSS = """.ss-navr{display:flex;align-items:center;gap:0 20px}
.ss-links{display:flex;flex-wrap:wrap;align-items:center;gap:0 20px}
.ss-nav a.ss-nl.ss-on{color:#e9eaed;box-shadow:inset 0 -2px 0 #ffb84d}
.ss-menu{display:none;align-items:center;justify-content:center;flex-direction:column;gap:5px;width:44px;height:44px;margin-right:-8px;padding:0;border:0;border-radius:10px;background:transparent;cursor:pointer}
.ss-menu span{display:block;width:20px;height:2px;border-radius:1px;background:#e9eaed;transition:transform .2s ease,opacity .2s ease}
.ss-menu:focus-visible{outline:2px solid #ffb84d;outline-offset:2px}
.ss-nav a.ss-gh{display:inline-flex;align-items:center;gap:10px;min-height:44px;color:#a8acb4}
.ss-nav a.ss-gh:hover{color:#e9eaed}
.ss-nav a.ss-gh:focus-visible{outline:2px solid #ffb84d;outline-offset:2px;border-radius:6px}
.ss-nav a.ss-gh svg{flex:none;width:20px;height:20px}
.ss-nav .ss-gh-t{display:none}
.ss-lang{position:relative}
.ss-lang>summary{display:inline-flex;align-items:center;gap:7px;min-height:44px;color:#a8acb4;font-size:14px;cursor:pointer;list-style:none;-webkit-user-select:none;user-select:none}
.ss-lang>summary::-webkit-details-marker{display:none}
.ss-lang>summary::after{content:'';width:5px;height:5px;margin:0 2px 3px 1px;border-right:1.5px solid currentColor;border-bottom:1.5px solid currentColor;transform:rotate(45deg)}
.ss-lang>summary:hover,.ss-lang[open]>summary{color:#e9eaed}
.ss-lang>summary:focus-visible{outline:2px solid #ffb84d;outline-offset:2px;border-radius:6px}
.ss-lang>summary svg{width:15px;height:15px;flex:none}
.ss-lang-list{position:absolute;top:100%;right:-10px;z-index:10;display:flex;flex-direction:column;min-width:160px;padding:6px;background:#121417;border:1px solid #23262b;border-radius:10px;box-shadow:0 16px 32px rgba(0,0,0,.45)}
.ss-nav .ss-lang-list a.ss-nl{display:flex;min-height:40px;padding:0 10px;border-radius:6px}
.ss-nav .ss-lang-list a.ss-nl:hover{background:#1b1d21}
.ss-nav .ss-lang-list a.ss-nl[aria-current]{color:#ffb84d}
@media (max-width:1080px){
.ss-nav.ss-js{position:relative;flex-wrap:nowrap}
.ss-nav.ss-js .ss-navr{gap:0 12px}
.ss-nav.ss-js .ss-menu{display:inline-flex}
.ss-nav.ss-js .ss-links{display:none;position:absolute;top:100%;left:0;right:0;flex-direction:column;align-items:stretch;gap:0;padding:4px clamp(16px,4vw,40px) 12px;background:#0b0c0e;border-bottom:1px solid #1b1d21;box-shadow:0 16px 32px rgba(0,0,0,.45)}
.ss-nav.ss-js.ss-open .ss-links{display:flex}
.ss-nav.ss-js .ss-links .ss-nl{display:flex;align-items:center;min-height:48px;font-size:16px;border-bottom:1px solid #16181c}
.ss-nav.ss-js .ss-links .ss-nl:last-child{border-bottom:0}
.ss-nav.ss-js .ss-links .ss-gh-t{display:inline}
.ss-nav.ss-js .ss-lang>summary{display:flex;min-height:48px;font-size:16px}
.ss-nav.ss-js .ss-lang-list{position:static;min-width:0;padding:0 0 6px 22px;background:none;border:0;box-shadow:none}
.ss-nav.ss-js .ss-links .ss-lang-list .ss-nl{min-height:44px;padding:0;font-size:15px;border-bottom:0}
.ss-nav.ss-js .ss-links .ss-lang-list .ss-nl:hover{background:none}
.ss-nav.ss-js.ss-open .ss-menu span:nth-child(1){transform:translateY(7px) rotate(45deg)}
.ss-nav.ss-js.ss-open .ss-menu span:nth-child(2){opacity:0}
.ss-nav.ss-js.ss-open .ss-menu span:nth-child(3){transform:translateY(-7px) rotate(-45deg)}
}
@media (prefers-reduced-motion:reduce){.ss-menu span{transition:none}}
.mdoc.mpage{margin:clamp(40px,6vw,72px) auto clamp(56px,7vw,88px)}
"""
MENU_CSS_BEGIN = "/* ---- The menu and Docs/site's pages (made by scripts/build-manual.py) ---- */"
MENU_CSS_END = "/* ---- end of the menu and Docs/site's pages ---- */"


def write_menu_assets(root):
    """menu.js, and the menu's block of site.css in place of the last one."""
    write(root, 'assets/spectashell/menu.js', MENU_JS)
    path = os.path.join(root, 'assets', 'spectashell', 'site.css')
    # A folder the site was never built in (scripts/check.sh's) has no site.css yet: the menu's block
    # starts it.
    css = open(path).read() if os.path.exists(path) else ''
    css = re.sub(re.escape(MENU_CSS_BEGIN) + '.*?' + re.escape(MENU_CSS_END) + '\n?', '', css, flags=re.S)
    # The blank line each block is put after would stay where the block was, one more at each build.
    css = re.sub(r'\n{3,}', '\n\n', css)
    before = css.rstrip('\n') + '\n\n' if css.strip() else ''
    open(path, 'w').write(before + MENU_CSS_BEGIN + '\n' + MENU_CSS + MENU_CSS_END + '\n')


def foot(note):
    """The page's end: back to the overview, the Mac app's download, and the foot."""
    return f'''  </div>
<div class="ss-root">
<section style="max-width: 1200px; margin: 0 auto; padding: clamp(56px,7vw,88px) clamp(16px,4vw,40px); display: flex; flex-wrap: wrap; justify-content: space-between; align-items: center; gap: 20px; border-top: 1px solid #1b1d21; border-bottom: 1px solid #1b1d21">
<a href="/spectashell/" style="display: flex; flex-direction: column; gap: 6px; min-height: 44px"><span style="font: 500 12px 'Geist Mono',monospace; letter-spacing: .08em; text-transform: uppercase; color: #8a8e98">Back to</span><span style="font: 700 clamp(24px,2.6vw,32px) 'Bricolage Grotesque',sans-serif; color: #e9eaed">Overview →</span></a>
{download_button('display: inline-flex; align-items: center; min-height: 52px; padding: 0 24px; border-radius: 12px; background: #ffb84d; color: #1a1410; font-weight: 600; font-size: 16px')}
</section>
<footer style="max-width: 1240px; margin: 0 auto; padding: 28px clamp(16px,4vw,40px); display: flex; flex-wrap: wrap; justify-content: space-between; gap: 12px 24px; font-size: 13px; color: #8a8e98">
<span>{note}</span>
{FOOT_LINKS}
</footer>
</div>
</body>
</html>
'''


FOOT = foot('© 2026 Calida Lab · The manual is made from the help inside SpectaShell')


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
    commit = made_from()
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
        page = HEAD.format(file=f'spectashell/manual/{name[:-3]}/index.html', source='help/' + name,
                           title=f'{html.escape(title)} — SpectaShell Manual', description=html.escape(description),
                           url=url, css=CSS_VERSION, commit=commit,
                           menu=menu('/spectashell/manual/'))
        page += (f'    <nav class="crumb" aria-label="Breadcrumb"><a href="/spectashell/manual/">Manual</a><span>/</span>'
                 f'<span>{html.escape(title)}</span></nav>\n')
        page += '<div class="manual">\n' + sidebar(groups, name) + '\n<article class="mdoc">\n'
        page += f'<h1>{html.escape(title)}</h1>\n'
        page += f'<p class="mupd">Last updated: {updated}</p>\n' if updated else ''
        page += on_page + '\n' + body + '\n' + steps + '\n</article>\n</div>\n' + FOOT
        write(root, f'spectashell/manual/{name[:-3]}/index.html', page)

    # The contents.
    url = '/spectashell/manual/'
    page = HEAD.format(file='spectashell/manual/index.html', source='help/contents.md', title='Manual — SpectaShell',
                       description='The SpectaShell manual: connecting to hosts, shells that keep running, the '
                                   'terminal, files, ports and pages, devices and keys, teams, and reference.',
                       url=url, css=CSS_VERSION, commit=commit,
                           menu=menu('/spectashell/manual/'))
    page += ('<section class="hero mhero"><span class="eyebrow">SpectaShell · Manual</span><h1>Manual</h1>'
             '<p class="lede">The help that comes with SpectaShell, to read before you install it: how to connect '
             'to your hosts, keep shells running, work in the terminal, and share with a team.</p></section>\n')
    page += '<div class="mcards">\n'
    for group, docs in groups:
        page += f'<section class="mcgroup"><h2>{html.escape(group)}</h2><div class="mcgrid">\n'
        for name, title in docs:
            page += (f'<a class="mcard" href="{page_link(name)}"><h3>{html.escape(title)}</h3>'
                     f'<p>{html.escape(pages[name][4])}</p></a>\n')
        page += '</div></section>\n'
    page += '</div>\n' + FOOT
    write(root, 'spectashell/manual/index.html', page)

    # Docs/site's pages: the privacy policy and the support page, each at /spectashell/<name>/.
    for name in sorted(f for f in os.listdir(SITE_DOCS) if f.endswith('.md')):
        title, updated, lines = read(name, SITE_DOCS)
        path = f'spectashell/{name[:-3]}/'
        body = blocks(lines, site_link(name), Anchors(), [])
        page = HEAD.format(file=path + 'index.html', source='site/' + name,
                           title=f'{html.escape(title)} — SpectaShell', description=html.escape(first_sentence(lines)),
                           url='/' + path, css=CSS_VERSION, commit=commit, menu=menu(None))
        page += '<article class="mdoc mpage">\n' + f'<h1>{html.escape(title)}</h1>\n'
        page += (f'<p class="mupd">Last updated: {updated}</p>\n' if updated else '') + body + '\n</article>\n'
        write(root, path + 'index.html', page + foot('© 2026 Calida Lab'))
    write_menu_assets(root)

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
    print(f'build-manual.py: {len(order)} documents, from {commit}, written to {root}/spectashell/manual/;'
          f' Docs/site\'s pages and the menu too')


if __name__ == '__main__':
    main()
