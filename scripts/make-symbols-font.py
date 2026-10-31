#!/usr/bin/env python3
# make-symbols-font.py
# Author: Kennt Kim
# Created: 2026-10-31 · Last updated: 2026-10-31
#
# Purpose: makes SpectaShell's symbols font (Docs/design/09-LOOKS.md §3.7, option B), the font the
# renderer draws Nerd Fonts' icons in when the chosen font lacks them (09-LOOKS.md §3.2): the
# released Symbols Nerd Font Mono without Codicons and without the Font Awesome glyphs Nerd Fonts
# built from Font Awesome's SVGs (both CC BY 4.0, outside AGENTS.md's licence list), and Font
# Awesome's glyphs put back from Font Awesome Free's desktop fonts (OFL 1.1), at Nerd Fonts' code
# points, by Nerd Fonts' own mapping. It writes
#   client/TerminalKit/Sources/TerminalKit/Resources/Fonts/SpectaShellSymbols.ttf
#   client/TerminalKit/Sources/TerminalKit/Resources/Fonts/SpectaShellSymbols-LICENSES.txt
#   scripts/make-symbols-font.review.txt
# and fails when its checks fail.
#
# Usage: scripts/make-symbols-font.py [cache folder]
#   (default cache: ~/Library/Caches/spectashell-symbols; commit what it writes in the repository)
#
# Notes:
# - Every input is pinned by URL and SHA-256 (INPUTS) and downloaded into the cache folder, outside
#   the repository; a download whose hash differs fails. Nothing downloaded is committed.
# - Font Awesome's glyphs are taken by the icon's name, never by code point. Nerd Fonts' mapping
#   (src/glyphs/font-awesome/mapping at v3.5.1: "FA-code NF-code style/file.svg names...") says
#   which Font Awesome SVG its generator drew at each Nerd Fonts code point; the desktop fonts name
#   each glyph after the same file (solid/house.svg is glyph "house" in the Solid font). Its first
#   column is a Font Awesome 4 code point, which in Font Awesome 6 may name another icon, so it is
#   not used. One icon, solid/volume.svg, is Font Awesome 7.3.1's (Nerd Fonts' generator copies it in,
#   src/glyphs/font-awesome/volume.svg); it is taken from Font Awesome Free 7.3.1's Solid font.
# - Placement: each Font Awesome glyph is scaled, keeping its proportions, and centred into the box
#   the released font gives that code point. font-patcher fits Font Awesome to the Mono cell with
#   scale groups (stars, arrows, volume icons... share one scale) and per-glyph alignment
#   (FONTA_SCALE_LIST and SYM_ATTR_FONTA in font-patcher); reading the result from the release
#   follows every such rule exactly, where re-implementing them would follow them only as far as
#   the copy is right. Only the box's position and size are read from the CC BY glyph; the outline is
#   Font Awesome's OFL font's.
# - Font Awesome's desktop fonts are CFF (cubic) at 512 units per em; the font is TrueType (glyf,
#   quadratic) at 2048. Curves are converted with fontTools' cu2qu (CU2QU_MAX_ERR font units) after
#   scaling. TrueType winds outer contours clockwise; Font Awesome's CFF glyphs wind either way, so
#   each glyph is reversed or not as its area's sign says.
# - The whole font is then OFL 1.1 (OFL §5); its name is "SpectaShell Symbols", never a reserved
#   name ("Font Awesome", "Pomicons") nor the authors' "Symbols Nerd Font". Font Awesome's copyright
#   lines, read from its LICENSE.txt, are kept in name IDs 0 and 13, as Font Awesome asks.
# - FontForge's private table (PfEd: Nerd Fonts' patcher log) is dropped; every other table is kept.
# - Checks, each failing the run: the output's cmap is the release's minus Codicons, exactly; every
#   glyph not Font Awesome's is unchanged, outline and advance; every Font Awesome code point has an
#   outline and the font's one advance. Then each replaced code point is drawn in the release and in
#   the output (RASTER_SIZE samples a side, nonzero winding) and compared; those differing by more
#   than REVIEW_PERCENT of the release's ink are listed in make-symbols-font.review.txt, which a person
#   reads once per version and commits beside this script; a difference over FAIL_PERCENT, a
#   different icon rather than a different drawing of it, fails.
# - Deterministic: the same inputs give the same bytes (fixed timestamps, BUILD_DATE).

import calendar
import datetime
import hashlib
import io
import json
import math
import pathlib
import re
import sys
import urllib.request
import zipfile

from fontTools import subset
from fontTools.misc.timeTools import epoch_diff
from fontTools.pens.areaPen import AreaPen
from fontTools.pens.basePen import BasePen
from fontTools.pens.boundsPen import BoundsPen
from fontTools.pens.cu2quPen import Cu2QuPen
from fontTools.pens.transformPen import TransformPen
from fontTools.pens.ttGlyphPen import TTGlyphPen
from fontTools.ttLib import TTFont

ROOT = pathlib.Path(__file__).resolve().parent.parent
FONTS = ROOT / "client/TerminalKit/Sources/TerminalKit/Resources/Fonts"
OUTPUT = FONTS / "SpectaShellSymbols.ttf"
LICENSES = FONTS / "SpectaShellSymbols-LICENSES.txt"
REVIEW = ROOT / "scripts/make-symbols-font.review.txt"
DEFAULT_CACHE = pathlib.Path.home() / "Library/Caches/spectashell-symbols"

FAMILY = "SpectaShell Symbols"
POSTSCRIPT_NAME = "SpectaShellSymbols-Regular"
# The font's own version; raise it whenever the output changes.
VERSION = "1.000"
# The date written into head.created and head.modified, so two runs give the same bytes. Change it
# with VERSION.
BUILD_DATE = datetime.datetime(2026, 10, 31, tzinfo=datetime.timezone.utc)

NERD_FONTS_VERSION = "3.5.1"
FA_VERSION = "6.5.1"
FA7_VERSION = "7.3.1"
NF_RAW = f"https://raw.githubusercontent.com/ryanoasis/nerd-fonts/v{NERD_FONTS_VERSION}"

# Every input: name -> (URL, SHA-256). URLs name a release, a tag or a commit, never a branch.
INPUTS = {
    # The released font and the Font Awesome desktop fonts.
    "NerdFontsSymbolsOnly.zip": (
        f"https://github.com/ryanoasis/nerd-fonts/releases/download/v{NERD_FONTS_VERSION}/NerdFontsSymbolsOnly.zip",
        "fdca3682534f6f65e1ccb2345b0362ccf67d9b8eca7c8025330946e93e2473bc"),
    "fontawesome-free-6.5.1-desktop.zip": (
        f"https://github.com/FortAwesome/Font-Awesome/releases/download/{FA_VERSION}/fontawesome-free-{FA_VERSION}-desktop.zip",
        "88d13abdade8b24b5fbdf6fe7d3ee55507d2827be91990a066ed96b8a2a58003"),
    "fontawesome-free-7.3.1-desktop.zip": (
        f"https://github.com/FortAwesome/Font-Awesome/releases/download/{FA7_VERSION}/fontawesome-free-{FA7_VERSION}-desktop.zip",
        "c61edde261707f33376a28e9a30bb8c70c1a20bf0bd975206b809f3b3b70add5"),
    # Nerd Fonts' sources at the release's tag: the Font Awesome mapping and the glyph names.
    "nf-font-awesome-mapping": (
        f"{NF_RAW}/src/glyphs/font-awesome/mapping",
        "1da3b841d1ac4bb4f43329a58fb212979afdd9e2e2a0a1b283e726387cf35936"),
    "nf-glyphnames.json": (
        f"{NF_RAW}/glyphnames.json",
        "d2fa6615a38eb527462cb71ff17aa44b1d6453d437ed263ab8d5b458393669e8"),
    # Licence texts, each from the glyph set's own source.
    "nf-LICENSE": (f"{NF_RAW}/LICENSE", "1f6ad4edae6479aaace3112ede5279a23284ae54b2a34db66357aef5f64df160"),
    "pomicons-LICENSE": (f"{NF_RAW}/src/glyphs/pomicons/LICENSE", "cb4797a9745683f287c28833db596e9d68ec43082d59359b3a49c504f0f610ce"),
    "weather-icons-OFL.txt": (f"{NF_RAW}/src/glyphs/weather-icons/OFL.txt", "69cdedc8a4f57a30d68e4f045af8b9cce0ec3b1a6e7eec1ad41737c894f26790"),
    "weather-icons-README.md": (
        "https://raw.githubusercontent.com/erikflowers/weather-icons/bb80982bf1f43f2d57f9dd753e7413bf88beb9ed/README.md",
        "fe5d8059a785adb47571fbae05d55ae88059224f1817dc1e797504a6098d6161"),
    "weather-icons-font.ttf": (f"{NF_RAW}/src/glyphs/weather-icons/weathericons-regular-webfont.ttf", "176bda6661f213dde47c2114d76e476ec8ca9aae07dd54f9550d2d28fe02b4fd"),
    "materialdesign-LICENSE": (f"{NF_RAW}/src/glyphs/materialdesign/LICENSE", "3bae6305bcaa6d10219b999f65c342034c2d40b1c0e8567fa08605e73ccba829"),
    "apache-2.0.txt": ("https://www.apache.org/licenses/LICENSE-2.0.txt", "cfc7749b96f63bd31c3c42b5c471bf756814053e847c10f3eb003417bc523d30"),
    "octicons-LICENSE": (f"{NF_RAW}/src/glyphs/octicons/LICENSE", "4f886642f9e8d99eeadd484acdac011c3fde8a338faf52f5ca1408c13b9a9b63"),
    "devicon-LICENSE": (
        "https://raw.githubusercontent.com/devicons/devicon/v2.17.0/LICENSE", "121194741d4a915b9f5890fdd6dd95121f9b1f816517c792358d72d7c838d664"),
    "seti-ui-LICENSE.md": (
        "https://raw.githubusercontent.com/jesseweed/seti-ui/2d6c5e68b4ded73c92dac291845ee44e1182d511/LICENSE.md",
        "d4d2d888c6a0a220a7b0e2d6013cf37539b0e05ef937002b3b33bdb364575b88"),
    "powerline-LICENSE.txt": (f"{NF_RAW}/src/glyphs/powerline-symbols/LICENSE.txt", "46d5355e4734468135d8e4a30d0916292cc4df2b3ec30aa68c866f82497933be"),
    "powerline-extra-LICENSE": (f"{NF_RAW}/src/glyphs/powerline-extra/LICENSE", "544307a58e6826c24145b2af1c3578b53e2e21ae0e6c67ab4c6abd544304d26a"),
    "iec-LICENSE.txt": (
        "https://raw.githubusercontent.com/jloughry/Unicode/805536fb6f93604da985d80e0c6b099f98f8b4d9/LICENSE.txt",
        "11aef1cdf2d58d822e6857e2574870ccc59d4900052bf5c098e319d750e7ac3d"),
    "font-awesome-extension-LICENCE": (
        "https://raw.githubusercontent.com/AndreLZGava/font-awesome-extension/09d80249058ee8018a45da30add4339289dbb466/LICENCE",
        "b47b15d771c4507a75ff65beca3a78168d6af4cca9b45177a1aa817139c64ba5"),
    "hack-LICENSE.md": (
        "https://raw.githubusercontent.com/source-foundry/Hack/v3.003/LICENSE.md", "1f61bb7c790c59b4b0ecdf304628b94e42ae4c8020094a8c3da73381ab212623"),
    "font-logos.ttf": (f"{NF_RAW}/src/glyphs/font-logos.ttf", "25d0d6ba1c1ea4700c861c29f18022aa759079fc919b2baa01bd99f377712857"),
    "font-logos-LICENSE": (
        "https://raw.githubusercontent.com/lukas-w/font-logos/v1.3.0/LICENSE", "88d9b4eb60579c191ec391ca04c16130572d7eedc4a86daa58bf28c6e14c9bcd"),
}

MONO_MEMBER = "SymbolsNerdFontMono-Regular.ttf"
FA_FONTS = {
    "solid": f"fontawesome-free-{FA_VERSION}-desktop/otfs/Font Awesome 6 Free-Solid-900.otf",
    "regular": f"fontawesome-free-{FA_VERSION}-desktop/otfs/Font Awesome 6 Free-Regular-400.otf",
    "brands": f"fontawesome-free-{FA_VERSION}-desktop/otfs/Font Awesome 6 Brands-Regular-400.otf",
}
FA_LICENSE_MEMBER = f"fontawesome-free-{FA_VERSION}-desktop/LICENSE.txt"
FA7_SOLID = f"fontawesome-free-{FA7_VERSION}-desktop/otfs/Font Awesome 7 Free-Solid-900.otf"
FA7_LICENSE_MEMBER = f"fontawesome-free-{FA7_VERSION}-desktop/LICENSE.txt"
# The icons Nerd Fonts' set takes from Font Awesome 7 rather than 6 (its generator's "Sneaking in
# FA 7.3.1 volume.svg"); any other icon missing from 6.5.1 fails.
FA7_ICONS = {"solid/volume.svg"}

# Codicons' block, which stays out (glyphnames.json's "cod-" names must all lie in it).
CODICONS = range(0xEA60, 0xEC84 + 1)
# Font Awesome's blocks in Nerd Fonts: U+EE00–EE0B inside them are Nerd Fonts' progress indicators
# (glyphnames.json "extra-progress_*", from its extraglyphs.sfd), which stay.
FA_BLOCKS = [range(0xED00, 0xEFFF + 1), range(0xF000, 0xF2FF + 1)]
NF_PROGRESS = range(0xEE00, 0xEE0B + 1)

CU2QU_MAX_ERR = 1.0          # font units at 2048 per em
RASTER_SIZE = 128            # samples a side for the comparison
REVIEW_PERCENT = 2.0         # listed for a person above this
FAIL_PERCENT = 30.0          # a different icon above this


def fetch(cache: pathlib.Path, name: str) -> bytes:
    """Returns an input's bytes, downloading it into the cache when missing; fails on a wrong hash."""
    url, sha = INPUTS[name]
    path = cache / name
    if not path.exists():
        print(f"  downloading {url}")
        request = urllib.request.Request(url, headers={"User-Agent": "make-symbols-font"})
        with urllib.request.urlopen(request) as response:
            data = response.read()
        path.write_bytes(data)
    data = path.read_bytes()
    got = hashlib.sha256(data).hexdigest()
    if got != sha:
        sys.exit(f"error: {name} has SHA-256 {got}, pinned {sha} ({url})")
    return data


def member(archive: bytes, name: str) -> bytes:
    """Returns one file of a zip archive, found by its path's end."""
    with zipfile.ZipFile(io.BytesIO(archive)) as z:
        matches = [n for n in z.namelist() if n == name or n.endswith("/" + name)]
        if len(matches) != 1:
            sys.exit(f"error: {name} is {len(matches)} files in the archive")
        return z.read(matches[0])


def bounds(glyph_set, name):
    pen = BoundsPen(glyph_set)
    glyph_set[name].draw(pen)
    return pen.bounds


# ---------------------------------------------------------------------------------------------
# Font Awesome: the mapping and the glyphs.

def read_mapping(text: str):
    """Nerd Fonts' mapping: [(code point, 'style/file.svg', [names])], by code point."""
    rows = []
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        _fa4, nf_code, path, *names = re.split(r" +", line)
        rows.append((int(nf_code, 16), path, names))
    rows.sort()
    if len({r[0] for r in rows}) != len(rows):
        sys.exit("error: the mapping places two icons at one code point")
    return rows


def fa_glyph(sources, path):
    """The Font Awesome font and glyph name for a mapping's 'style/file.svg'."""
    style, file = path.split("/")
    name = file.removesuffix(".svg")
    if path in FA7_ICONS:
        font = sources["fa7-solid"]
    else:
        font = sources[style]
    if name not in font.getGlyphSet():
        sys.exit(f"error: {path}: no glyph {name!r} in the Font Awesome font")
    return font, name


def place(release, glyph_name, source, source_name):
    """Draws a Font Awesome glyph into the box the release gives the code point; returns a glyf
    glyph and the scale's two candidates (width ratio, height ratio)."""
    ox0, oy0, ox1, oy1 = bounds(release.getGlyphSet(), glyph_name)
    sgs = source.getGlyphSet()
    sx0, sy0, sx1, sy1 = bounds(sgs, source_name)
    by_width = (ox1 - ox0) / (sx1 - sx0)
    by_height = (oy1 - oy0) / (sy1 - sy0)
    scale = min(by_width, by_height)
    dx = (ox0 + ox1) / 2 - scale * (sx0 + sx1) / 2
    dy = (oy0 + oy1) / 2 - scale * (sy0 + sy1) / 2
    def draw(reverse):
        tt = TTGlyphPen(None)
        pen = TransformPen(Cu2QuPen(tt, CU2QU_MAX_ERR, reverse_direction=reverse),
                           (scale, 0, 0, scale, dx, dy))
        sgs[source_name].draw(pen)
        return tt.glyph()

    # Font Awesome's CFF outlines wind either way (CFF does not care, and about two glyphs in five
    # have their outer contours clockwise); TrueType wants them clockwise, as the release has them.
    # A glyph whose area comes out counter-clockwise after reversing is drawn again unreversed.
    glyph = draw(True)
    area = AreaPen()
    glyph.draw(area, None)
    if area.value > 0:
        glyph = draw(False)
    return glyph, (by_width, by_height)


# ---------------------------------------------------------------------------------------------
# The comparison: a small nonzero-winding rasteriser over flattened outlines.

class EdgePen(BasePen):
    """Collects a glyph's outline as straight edges, curves cut into STEPS lines."""
    STEPS = 12

    def __init__(self, glyph_set):
        super().__init__(glyph_set)
        self.edges = []
        self.start = self.current = None

    def _moveTo(self, p):
        self.start = self.current = p

    def _lineTo(self, p):
        self.edges.append((*self.current, *p))
        self.current = p

    def _curveToOne(self, p1, p2, p3):
        (x0, y0) = self.current
        for i in range(1, self.STEPS + 1):
            t = i / self.STEPS
            u = 1 - t
            self._lineTo((u * u * u * x0 + 3 * u * u * t * p1[0] + 3 * u * t * t * p2[0] + t * t * t * p3[0],
                          u * u * u * y0 + 3 * u * u * t * p1[1] + 3 * u * t * t * p2[1] + t * t * t * p3[1]))

    def _qCurveToOne(self, p1, p2):
        (x0, y0) = self.current
        for i in range(1, self.STEPS + 1):
            t = i / self.STEPS
            u = 1 - t
            self._lineTo((u * u * x0 + 2 * u * t * p1[0] + t * t * p2[0],
                          u * u * y0 + 2 * u * t * p1[1] + t * t * p2[1]))

    def _closePath(self):
        if self.current != self.start:
            self._lineTo(self.start)

    _endPath = _closePath


def rasterise(edges, box, n):
    """Each of n sample rows as a list of [start, end) column runs where the winding is nonzero."""
    x0, y0, x1, y1 = box
    dx, dy = (x1 - x0) / n, (y1 - y0) / n
    crossings = [[] for _ in range(n)]
    for ax, ay, bx, by in edges:
        if ay == by:
            continue
        lo, hi = min(ay, by), max(ay, by)
        first = max(math.ceil((lo - y0) / dy - 0.5), 0)
        last = min(math.ceil((hi - y0) / dy - 0.5) - 1, n - 1)
        winding = 1 if by > ay else -1
        for r in range(first, last + 1):
            yc = y0 + (r + 0.5) * dy
            crossings[r].append((ax + (yc - ay) * (bx - ax) / (by - ay), winding))
    rows = []
    for row in crossings:
        row.sort()
        runs, winding, start = [], 0, None
        for x, w in row:
            before = winding
            winding += w
            if before == 0 and winding != 0:
                start = x
            elif before != 0 and winding == 0:
                a = max(math.ceil((start - x0) / dx - 0.5), 0)
                b = min(math.ceil((x - x0) / dx - 0.5), n)
                if b > a:
                    if runs and runs[-1][1] >= a:
                        runs[-1][1] = max(runs[-1][1], b)
                    else:
                        runs.append([a, b])
        rows.append(runs)
    return rows


def ink(rows):
    return sum(b - a for runs in rows for a, b in runs)


def overlap(ra, rb):
    total, i, j = 0, 0, 0
    while i < len(ra) and j < len(rb):
        lo, hi = max(ra[i][0], rb[j][0]), min(ra[i][1], rb[j][1])
        if hi > lo:
            total += hi - lo
        if ra[i][1] < rb[j][1]:
            i += 1
        else:
            j += 1
    return total


def difference(release, release_name, output, output_name, cell):
    """Percentage of the release glyph's ink that differs from the output glyph's."""
    pens = []
    for font, name in ((release, release_name), (output, output_name)):
        pen = EdgePen(font.getGlyphSet())
        font.getGlyphSet()[name].draw(pen)
        pens.append(pen)
    xs = [v for p in pens for e in p.edges for v in (e[0], e[2])]
    ys = [v for p in pens for e in p.edges for v in (e[1], e[3])]
    box = (min(cell[0], *xs), min(cell[1], *ys), max(cell[2], *xs), max(cell[3], *ys))
    a, b = (rasterise(p.edges, box, RASTER_SIZE) for p in pens)
    differing = sum(ink([ra]) + ink([rb]) - 2 * overlap(ra, rb) for ra, rb in zip(a, b))
    return 100 * differing / max(ink(a), 1)


# ---------------------------------------------------------------------------------------------
# Names and licences.

def fa_copyright(licence_text: str) -> str:
    """Font Awesome's font copyright line, from its LICENSE.txt's OFL section."""
    section = licence_text.split("# Fonts: SIL OFL 1.1 License", 1)[1]
    m = re.search(r"^Copyright \(c\) \d{4} Fonticons, Inc\. \(https://fontawesome\.com\)$", section, re.M)
    if not m:
        sys.exit("error: no copyright line in Font Awesome's OFL section")
    return m.group(0)


def fa_ofl(licence_text: str) -> str:
    """Font Awesome's OFL section, from its copyright line through the licence's end."""
    section = licence_text.split("# Fonts: SIL OFL 1.1 License", 1)[1]
    section = section.split("-" * 80, 1)[0]
    start = section.index("Copyright (c)")
    if "with Reserved Font Name: \"Font Awesome\"." not in section or "DISCLAIMER" not in section:
        sys.exit("error: Font Awesome's OFL section is not as expected")
    return section[start:].strip()


def ofl_body(text: str) -> str:
    """An OFL file from "This Font Software is licensed..." on, without its copyright lines."""
    return text[text.index("This Font Software is licensed"):].strip()


def font_copyright(cache, name) -> str:
    """A glyph set's own font's copyright field (name ID 0), for the sets whose licence file has none."""
    return TTFont(io.BytesIO(fetch(cache, name)))["name"].getDebugName(0)


def licences_text(cache, fa_licence, fa7_licence, mono_font, weather_copyright, logos_copyright) -> str:
    def get(name):
        return fetch(cache, name).decode("utf-8").replace("\r\n", "\n").strip()

    fa = fa_ofl(fa_licence)
    if ofl_body(fa) != ofl_body(fa_ofl(fa7_licence)):
        sys.exit("error: Font Awesome 6.5.1's and 7.3.1's OFL texts differ")
    weather_readme = get("weather-icons-README.md")
    weather_lines = re.search(r"## Licensing\n\n((?:\* .*\n?)+)", weather_readme + "\n")
    credit = re.search(r"^The icon designs are originally by .*$", weather_readme, re.M)
    if not weather_lines or not credit:
        sys.exit("error: Weather Icons' README has no Licensing section")
    hack = get("hack-LICENSE.md")
    hack_mit = hack.split("### BITSTREAM VERA LICENSE", 1)[0].strip()

    sections = [
        ("Font Awesome Free 6.5.1 and 7.3.1, desktop fonts (SIL Open Font License 1.1)",
         "The Font Awesome glyphs (U+ED00–EFCF except U+EE00–EE0B, and U+F000–F2FF) are drawn from Font\n"
         "Awesome Free's desktop fonts, which Font Awesome licenses under the SIL OFL 1.1 (\"the SIL OFL\n"
         "license applies to all icons packaged as web and desktop font files\", its LICENSE.txt). One\n"
         "glyph, the solid volume icon at U+EFCF, is from Font Awesome Free 7.3.1, whose font\n"
         f"copyright line is:\n\n{fa_copyright(fa7_licence)}\n"
         "with Reserved Font Name: \"Font Awesome\".\n\n"
         "The rest are from Font Awesome Free 6.5.1:\n\n" + fa),
        ("Nerd Fonts 3.5.1 (MIT; its fonts SIL OFL 1.1)",
         "SpectaShell Symbols is made from Symbols Nerd Font Mono 3.5.1, whose name table reads\n"
         f"\"{mono_font}\". Nerd Fonts' licence, as in its repository:\n\n" + get("nf-LICENSE")),
        ("Pomicons (SIL Open Font License 1.1, Reserved Font Name \"Pomicons\")",
         get("pomicons-LICENSE")),
        ("Weather Icons (SIL Open Font License 1.1)",
         "Weather Icons has no copyright line: its font's copyright field reads\n"
         f"\"{weather_copyright}\", and its README says:\n\n"
         + credit.group(0) + "\n\n" + weather_lines.group(1).strip() + "\n\n"
         "The OFL file Nerd Fonts keeps with Weather Icons has only the licence template's placeholder\n"
         "copyright lines, left out here; its licence text:\n\n" + ofl_body(get("weather-icons-OFL.txt"))),
        ("Material Design Icons (Apache License 2.0)",
         "Material Design Icons, by the Pictogrammers icon group (https://pictogrammers.com), has no\n"
         "copyright line and no NOTICE file. Its licence, as in its font's repository:\n\n"
         + get("materialdesign-LICENSE") + "\n\n" + get("apache-2.0.txt")),
        ("Octicons (MIT)", get("octicons-LICENSE")),
        ("Devicons (MIT)", get("devicon-LICENSE")),
        ("Seti-UI (MIT)", get("seti-ui-LICENSE.md")),
        ("Powerline Symbols (MIT)", get("powerline-LICENSE.txt")),
        ("Powerline Extra Symbols (MIT)", get("powerline-extra-LICENSE")),
        ("IEC Power Symbols (MIT)", get("iec-LICENSE.txt")),
        ("Font Awesome Extension (MIT)", get("font-awesome-extension-LICENCE")),
        ("Hack's extra glyphs (MIT)",
         "The heavy angle brackets U+276C–2771 are Hack's. Hack's LICENSE.md, up to its Bitstream Vera\n"
         "License, which covers Bitstream Vera Sans Mono's glyphs, none of them in this font:\n\n" + hack_mit),
        ("Font Logos (The Unlicense)",
         f"Font Logos' font says \"{logos_copyright}\"; its licence:\n\n" + get("font-logos-LICENSE")),
    ]
    head = (
        "SpectaShell Symbols — licences\n"
        "\n"
        "Generated by scripts/make-symbols-font.py; never edited by hand.\n"
        "\n"
        "SpectaShell Symbols is a Modified Version of Symbols Nerd Font Mono "
        f"{NERD_FONTS_VERSION}: its Codicons are\n"
        "removed, and its Font Awesome glyphs are replaced by Font Awesome Free's desktop font glyphs.\n"
        "As a whole it is distributed under the SIL Open Font License 1.1 (OFL §5). Each glyph set in it\n"
        "keeps its authors' notice, below. Brand icons (Font Awesome Brands, Devicons, Font Logos) are\n"
        "trademarks of their owners, drawn to name them.\n")
    rule = "=" * 100
    body = "\n\n".join(f"{rule}\n{i}. {title}\n{rule}\n\n{text}"
                       for i, (title, text) in enumerate(sections, 1))
    return head + "\n\n" + body + "\n"


def set_names(font, nerd_fonts_copyright, fa_copyrights):
    """Replaces the release's names: SpectaShell's family, Nerd Fonts' and Font Awesome's copyright
    lines (ID 0), and the OFL with Font Awesome's lines and reserved name (IDs 13 and 14)."""
    name = font["name"]
    name.names = []
    fa_lines = "; ".join(fa_copyrights)
    copyright = (f"{nerd_fonts_copyright} (Nerd Fonts). Font Awesome glyphs: {fa_lines}; "
                 "with Reserved Font Name \"Font Awesome\". "
                 "Other glyph sets: see SpectaShellSymbols-LICENSES.txt.")
    version = (f"Version {VERSION}; Symbols Nerd Font Mono {NERD_FONTS_VERSION}; "
               f"Font Awesome Free {FA_VERSION} desktop, and {FA7_VERSION} for one icon")
    licence = ("This Font Software is licensed under the SIL Open Font License, Version 1.1 "
               "(https://openfontlicense.org). Font Awesome glyphs: "
               f"{fa_lines}; with Reserved Font Name \"Font Awesome\". The notices of every glyph "
               "set in this font are in SpectaShellSymbols-LICENSES.txt.")
    records = {
        0: copyright,
        1: FAMILY,
        2: "Regular",
        3: f"{FAMILY} {VERSION}",
        4: FAMILY,
        5: version,
        6: POSTSCRIPT_NAME,
        13: licence,
        14: "https://openfontlicense.org",
    }
    for name_id, text in records.items():
        name.setName(text, name_id, 3, 1, 0x409)
        name.setName(text, name_id, 1, 0, 0)


# ---------------------------------------------------------------------------------------------

def outline(font, glyph_name):
    glyph = font["glyf"][glyph_name]
    coordinates, ends, flags = glyph.getCoordinates(font["glyf"])
    return list(coordinates), list(ends), bytes(flags), font["hmtx"][glyph_name]


def main() -> None:
    cache = pathlib.Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_CACHE
    cache.mkdir(parents=True, exist_ok=True)
    print(f"Inputs (cache {cache}):")

    nerd_zip = fetch(cache, "NerdFontsSymbolsOnly.zip")
    fa_zip = fetch(cache, "fontawesome-free-6.5.1-desktop.zip")
    fa7_zip = fetch(cache, "fontawesome-free-7.3.1-desktop.zip")
    mapping = read_mapping(fetch(cache, "nf-font-awesome-mapping").decode("utf-8"))
    glyphnames = json.loads(fetch(cache, "nf-glyphnames.json"))
    for name in INPUTS:
        fetch(cache, name)

    mono_bytes = member(nerd_zip, MONO_MEMBER)
    release = TTFont(io.BytesIO(mono_bytes))
    font = TTFont(io.BytesIO(mono_bytes), recalcTimestamp=False)
    sources = {style: TTFont(io.BytesIO(member(fa_zip, path))) for style, path in FA_FONTS.items()}
    sources["fa7-solid"] = TTFont(io.BytesIO(member(fa7_zip, FA7_SOLID)))
    fa_licence = member(fa_zip, FA_LICENSE_MEMBER).decode("utf-8")
    fa7_licence = member(fa7_zip, FA7_LICENSE_MEMBER).decode("utf-8")

    cmap = release.getBestCmap()
    upem = release["head"].unitsPerEm
    advance = release["hmtx"][cmap[0xF015]][0]
    # The cell every glyph is fitted to: one advance wide, from the descent to the ascent.
    cell = (0, release["hhea"].descent, advance, release["hhea"].ascent)

    # Which code points are whose: glyphnames.json against the font's cmap and the mapping.
    by_prefix = {}
    for key, value in glyphnames.items():
        if key == "METADATA":
            continue
        by_prefix.setdefault(key.split("-", 1)[0], set()).add(int(value["code"], 16))
    codicons = {c for c in cmap if c in CODICONS}
    if codicons != by_prefix["cod"]:
        sys.exit("error: Codicons in the font and in glyphnames.json differ: "
                 + " ".join(f"U+{c:04X}" for c in sorted(codicons ^ by_prefix["cod"])))
    fa_points = {c for c in cmap if any(c in r for r in FA_BLOCKS) and c not in NF_PROGRESS}
    mapped = {row[0] for row in mapping}
    if fa_points != mapped or fa_points != by_prefix["fa"] & set(cmap) - set(NF_PROGRESS):
        sys.exit("error: Font Awesome's code points differ between the font, its mapping and "
                 "glyphnames.json: " + " ".join(f"U+{c:04X}" for c in sorted(fa_points ^ mapped)))
    if not all(c in by_prefix["extra"] for c in NF_PROGRESS):
        sys.exit("error: U+EE00–EE0B are not Nerd Fonts' progress indicators")

    # Font Awesome's glyphs, put back.
    print(f"Replacing {len(mapping)} Font Awesome glyphs")
    glyf, hmtx = font["glyf"], font["hmtx"]
    aspect_warnings = []
    for code, path, names in mapping:
        glyph_name = cmap[code]
        if glyph_name.removeprefix("fa-") not in names:
            sys.exit(f"error: U+{code:04X} is {glyph_name} in the font but {names} in the mapping")
        source, source_name = fa_glyph(sources, path)
        if source["head"].unitsPerEm * 4 != upem:
            sys.exit("error: unexpected Font Awesome units per em")
        glyph, (by_width, by_height) = place(release, glyph_name, source, source_name)
        if abs(by_width / by_height - 1) > 0.01:
            aspect_warnings.append((code, by_width / by_height))
        glyph.recalcBounds(glyf)
        glyf[glyph_name] = glyph
        hmtx[glyph_name] = (advance, glyph.xMin)

    # Codicons, removed; nothing else.
    keep = sorted(set(cmap) - codicons)
    options = subset.Options()
    options.glyph_names = True
    options.name_IDs = ["*"]
    options.name_languages = ["*"]
    options.name_legacy = True
    options.legacy_cmap = True
    options.symbol_cmap = True
    options.notdef_glyph = True
    options.notdef_outline = True
    options.hinting = True
    options.layout_features = ["*"]
    options.drop_tables = ["PfEd"]
    options.passthrough_tables = False
    subsetter = subset.Subsetter(options)
    subsetter.populate(unicodes=keep, glyphs=[".null", "nonmarkingreturn"])
    subsetter.subset(font)

    fa_copyrights = [fa_copyright(fa_licence), fa_copyright(fa7_licence)]
    set_names(font, release["name"].getDebugName(0), fa_copyrights)
    stamp = calendar.timegm(BUILD_DATE.timetuple()) - epoch_diff
    font["head"].created = font["head"].modified = stamp
    font["head"].fontRevision = float(VERSION)

    OUTPUT.parent.mkdir(parents=True, exist_ok=True)
    buffer = io.BytesIO()
    font.save(buffer)
    data = buffer.getvalue()

    # Checks.
    output = TTFont(io.BytesIO(data))
    failures = []
    out_cmap = output.getBestCmap()
    expected = {c: cmap[c] for c in keep}
    if set(out_cmap) != set(expected):
        failures.append("cmap differs from the release's minus Codicons: "
                        + " ".join(f"U+{c:04X}" for c in sorted(set(out_cmap) ^ set(expected))))
    for c in sorted(set(out_cmap) & set(expected)):
        if out_cmap[c] != expected[c]:
            failures.append(f"U+{c:04X} is glyph {out_cmap[c]}, was {expected[c]}")
        elif c not in fa_points:
            if outline(output, out_cmap[c]) != outline(release, expected[c]):
                failures.append(f"U+{c:04X} ({expected[c]}) changed, though not Font Awesome's")
        else:
            g = output["glyf"][out_cmap[c]]
            if g.numberOfContours <= 0 or output["hmtx"][out_cmap[c]][0] != advance:
                failures.append(f"U+{c:04X} ({out_cmap[c]}) has no outline or another advance")
    for n in output["name"].names:
        if n.nameID in (1, 3, 4, 6, 16, 17, 21, 22) and any(
                reserved in n.toUnicode() for reserved in ("Font Awesome", "Pomicons", "Nerd Font")):
            failures.append(f"name ID {n.nameID} carries a reserved or the authors' name")

    print(f"Comparing {len(mapping)} replaced glyphs with the release's")
    review = []
    differences = []
    for code, path, names in mapping:
        percent = difference(release, cmap[code], output, out_cmap.get(code, ".notdef"), cell)
        differences.append(percent)
        if percent > REVIEW_PERCENT:
            review.append((code, cmap[code], path, percent))
        if percent > FAIL_PERCENT:
            failures.append(f"U+{code:04X} ({cmap[code]} <- {path}) differs by {percent:.1f}%")

    lines = [
        "# make-symbols-font.review.txt — written by make-symbols-font.py; read once per version",
        f"# Symbols Nerd Font Mono {NERD_FONTS_VERSION} against SpectaShell Symbols {VERSION} "
        f"(Font Awesome Free {FA_VERSION}, {FA7_VERSION} for {', '.join(sorted(FA7_ICONS))})",
        f"# Each Font Awesome code point whose drawing differs from the release's by more than "
        f"{REVIEW_PERCENT}% of its ink",
        f"# ({RASTER_SIZE} x {RASTER_SIZE} samples over the cell). Over {FAIL_PERCENT}% fails the run.",
        "#",
        "# code point  difference  Nerd Fonts name  Font Awesome icon",
    ]
    for code, glyph_name, path, percent in review:
        lines.append(f"U+{code:04X}  {percent:6.2f}%  {glyph_name}  {path}")
    if not review:
        lines.append("# (none)")
    for code, ratio in aspect_warnings:
        lines.append(f"# U+{code:04X}: the release's box and Font Awesome's glyph differ in proportions "
                     f"by {100 * (ratio - 1):+.1f}%")

    if failures:
        for f in failures:
            print(f"FAIL: {f}")
        sys.exit(f"error: {len(failures)} check(s) failed; nothing written")

    OUTPUT.write_bytes(data)
    LICENSES.write_text(licences_text(cache, fa_licence, fa7_licence,
                                      release["name"].getDebugName(0),
                                      font_copyright(cache, "weather-icons-font.ttf"),
                                      font_copyright(cache, "font-logos.ttf")), encoding="utf-8")
    REVIEW.write_text("\n".join(lines) + "\n", encoding="utf-8")

    differences.sort()
    print(f"Wrote {OUTPUT.relative_to(ROOT)} ({len(data):,} bytes, "
          f"{len(output.getGlyphOrder())} glyphs, {len(out_cmap)} code points)")
    print(f"  removed {len(codicons)} Codicons; replaced {len(mapping)} Font Awesome glyphs")
    print(f"  difference: median {differences[len(differences) // 2]:.2f}%, "
          f"max {differences[-1]:.2f}%; {len(review)} over {REVIEW_PERCENT}% "
          f"listed in {REVIEW.relative_to(ROOT)}")
    print(f"Wrote {LICENSES.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
