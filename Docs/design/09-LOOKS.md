# Looks — the terminal's fonts and colours

> Author: Kennt Kim · Created: 2026-10-31 · Last updated: 2026-11-02
>
> Status: **designed, reviewed, decided (§10) and built** (2026-10-31, §12), but for what §10.9
> leaves for later and the few parts §12 lists as not built. Decided with Kennt on 2026-10-31 to
> design fonts and colour themes together, in a document of their own ("폰트 문제도 있어 같이 묶어서 설계하자"; "별도
> 문서 09로 하자"), fonts first: a theme is how the screen looks, a font whether it breaks. Reviewed the
> same day by three reviewers — the renderer and the engine, with CoreText probes against the fonts
> themselves; the product and the rest of the design; licences, against the projects' own files —
> and revised (§11). What Kennt decided is in §10. Part of SpectaShell's design,
> [01-DESIGN.md](01-DESIGN.md); sections of other documents are named with them (`04-APP.md §3`); a
> bare `§2` is this document's. It takes over the colour schemes and the font from 04-APP.md §3.

## 1. The problem

**What breaks.** A prompt made by starship or powerlevel10k draws icons from the Nerd Fonts'
private-use code points — a branch, a language, a folder — and no font SpectaShell offers has them:
CoreText falls back to LastResort, whose box is 14.3 points wide in a 7.8-point cell at 13 pt, and
the prompt fills with boxes that spill over their neighbours on the first connection. A user who
sees that leaves. Hangul in any font but D2Coding is drawn by Apple SD Gothic Neo, CoreText's
fallback, whose syllables fill 66 % of their two cells (TerminalFonts.swift). Box-drawing characters
come from the font, and a font whose lines stop short of its cell's edges leaves gaps in htop's
meters and tmux's borders; braille, btop's graphs, falls to AppleBraille, wider than the cell;
Legacy Computing's sextants, which chafa draws pictures with, fall to LastResort.

**What is missing.** Six colour schemes written into the code (`TerminalColorScheme`): Automatic,
Basic Light and Dark, CDE, Solarized Light and Dark. The themes developers know by name are not
among them, and none can be brought in. The fonts are SF Mono, the bundled D2Coding, a font
installed on the Mac, and a font file added on the iPad or iPhone, which stays on that device.

What the terminals people come from do (2026-10-31): Ghostty and WezTerm bundle JetBrains Mono and
draw box-drawing and block characters themselves, as kitty and iTerm2 do; Ghostty, kitty and WezTerm
fall back to a symbols font for Nerd Font icons; iTerm2 and Ghostty import colour schemes from files
(`.itermcolors`, Ghostty's theme files) — hundreds of them, from collections such as
iTerm2-Color-Schemes. Blink, on iOS, bundles a few fonts and lets the user add more.

## 2. Principles

**Nothing breaks, whichever font is chosen.** Icons, Hangul, box drawing and braille are drawn right
with every font; choosing a font changes how text looks, never whether it can be read. That is the
first part to build (§3.2–§3.5).

**Bundle few, import the rest.** Three fonts and the themes developers name are bundled, chosen for
who comes to SpectaShell; everything else is imported — a font file, an `.itermcolors` or a Ghostty
theme. Each bundled file is a cost in the app's size and a licence to keep.

**Permissive licences only, every notice shipped** (AGENTS.md; 01-DESIGN.md §8.1). Fonts and glyphs
under the SIL Open Font License 1.1, MIT, Apache 2.0 or The Unlicense; themes under MIT or Apache
2.0. Each licence was read in the project's own repository and release on 2026-10-31. A theme or
glyph set whose licence is missing or not in the list is left out (§3.7, §4.3). Every bundled file
is in a manifest that `scripts/check-licences.py` checks (§8), and every notice is in one Licences
screen (§8).

**The engine draws, the app chooses.** The fonts, the fallback, the drawn characters, themes as
values and reading theme files are TerminalKit's, the engine's Swift (01-DESIGN.md §3.2) —
`.itermcolors` and Ghostty's format are terminal formats, naming no app. Settings, importing, the
fonts folder, syncing and the Licences screen are the app's; it hands TerminalKit the URLs of the
font files and the themes, and TerminalKit never knows where they came from.

## 3. Fonts

### 3.1 What is offered

| Font | Where from | Why |
|---|---|---|
| JetBrains Mono | bundled, four static faces | The default today's terminals start with (Ghostty, WezTerm) |
| Fira Code | bundled, Regular and Bold | Ligatures, for those who want them |
| Cascadia Code | bundled, four static faces | Windows Terminal's font, for those who come from it |
| D2Coding | bundled (already) | Hangul two cells wide; the Hangul fallback (§3.2) |
| UDEV Gothic | bundled, Regular and Bold | Japanese two cells wide, its Latin JetBrains Mono's; the kana and kanji fallback (§3.2) |
| VT323 | bundled, Regular | A DEC VT320's face, for the Phosphor themes (§4.4) |
| SF Mono, Menlo | the system's | Apple's, never bundled: SF Mono offered on the Mac and iOS, Menlo on the Mac among its installed fonts |
| Any installed font | the Mac's own | As today: every monospaced font of the Mac |
| A font the user adds | imported (§3.8) | On every device, synced |

Static files, not the variable ones: given JetBrains Mono's variable file, `faces(fromFile:)`
(TerminalFonts.swift) takes its first upright instance, Thin, for regular. Each bundled family is
several files, one a face, so TerminalFonts gains a loader for a family made of files (§9). Fira
Code has no italic (its release has none; issue #513 is open): its italic is slanted, as
TerminalFonts makes a missing face. Not bundled: Source Code Pro, IBM Plex Mono, Iosevka, Hack —
importable, not worth the app's size for everyone; a Chinese font (§3.3).

The bundled fonts' licences, read in each project's repository and release on 2026-10-31, their
files measured with fontTools; every one ships unmodified, with its licence text beside it (§9):

| Font | Version | Licence | Files and size |
|---|---|---|---|
| JetBrains Mono | 2.304 | OFL 1.1, no reserved name | four static TTF, ~1.1 MB |
| Fira Code | 6.2 | OFL 1.1, no reserved name | Regular, Bold, ~0.6 MB; its LICENSE from the repository, as the release zip has none |
| Cascadia Code | 2407.24 | OFL 1.1, reserved name "Cascadia Code" | four static TTF, ~2.1 MB |
| D2Coding | 1.4.0 | OFL 1.1, reserved name "D2Coding" | as today, 8.5 MB |
| UDEV Gothic | 2.2.0 | OFL 1.1, reserved name "UDEV Gothic"; made of JetBrains Mono NL (OFL 1.1), BIZ UDGothic (OFL 1.1) and seven Powerline glyphs (MIT) | Regular, Bold, ~7.7 MB; not its "35" builds, whose kanji are 5:3 of its Latin, not 2:1 |
| VT323 | 2.000 | OFL 1.1, no reserved name | Regular, 150 KB; Google Fonts' file and licence, from google/fonts at a pinned commit, as it has no release of its own |

**What it costs**: the app grows by about 14 MB — UDEV Gothic 7.7, the symbols font about 3,
Cascadia Code 2.1, JetBrains Mono 1.1, Fira Code 0.6 — beside D2Coding's 8.5 already there. Were it
to shrink, Cascadia Code would be the first to go, importable as any font; it stays for now (Kennt,
2026-10-31: "Cascadia 남기자"). Not Cascadia Code NF or Mono NF, which carry the glyphs §3.7 leaves
out. Japanese fonts weighed and left out: HackGen, Cica, PlemolJP and Moralerspace take Hack's
glyphs, under the Bitstream Vera licence, outside the list; Source Han Code JP's kanji are 3:2 of
its Latin; Myrica has no LICENSE file.

**JetBrains Mono is the default; D2Coding where Korean is among the device's languages, UDEV Gothic
where Japanese is** (Kennt, 2026-10-31: "JetBrains Mono 를 기본으로 변경", then "한국어 기기는 D2Coding으로 하자 모험
할필요없지" and "일본어는 UDEV Gothic을 앱에 넣고 일본어 기기의 기본 폰트로한다"): the rule of 2026-10-19 stays for Korean
devices, whose users have had D2Coding all along, and Japanese devices get the same, a font whose
own script fills two cells; everywhere else JetBrains Mono replaces SF Mono. A device with both
takes the language listed first. The default is computed per device, not stored
(`TerminalFontChoice.automatic`), so a device whose user never chose a font changes to JetBrains
Mono on update, as intended; a font chosen stays chosen. JetBrains Mono's lines are 17.16 points at
13 pt against SF Mono's 15.31, 12 % taller, so a pane shows fewer rows — a desk fitted to a screen,
and the iPhone's 12 pt, lose some — accepted with the default.

### 3.2 The fallback

**The renderer chooses the font for the characters the chosen font lacks, by range; CoreText's
cascade does the rest.** A cascade list (`kCTFontCascadeListAttribute`) was tried and rejected:
given D2Coding, CoreText took it for 漢, あ and ★ as well as Hangul, and narrowing it with
`kCTFontCharacterSetAttribute` was ignored for fallback (probe, 2026-10-31). So when the renderer
builds a run's attributed string, it sets the font of each stretch itself:

1. **Hangul** the chosen face lacks — U+1100–11FF, U+3130–318F, U+A960–A97F, U+AC00–D7A3,
   U+D7B0–D7FF — in D2Coding (Bold for bold; italic slanted). A grapheme cluster takes the font of
   its first scalar, so old Hangul's jamo, which the engine counts as zero-width (engine
   term/width.go), compose in one font.
2. **The Nerd Fonts' icons** — any scalar in U+E000–F8FF, U+F0000–FFFFD or U+100000–10FFFD the
   chosen face lacks — in SpectaShell's symbols font (§3.7), never offered as a font to choose.
   Kennt, 2026-10-31: the first thing to build — a prompt of boxes loses the user on day one.
3. **Kana and kanji, and Chinese** — kana U+3040–30FF, U+31F0–31FF, U+FF66–FF9F (half-width, one
   cell); ideographs U+3400–4DBF, U+4E00–9FFF, U+F900–FAFF, U+20000–3134F; CJK punctuation
   U+3000–303F and full-width forms U+FF01–FF60 — the chosen face lacks: kana in UDEV Gothic;
   ideographs, punctuation and full-width forms by the device's first East Asian language, as one
   code point is drawn differently in each (Han unification), and as CoreText otherwise chooses by
   the system's locale — this Mac, set to Korean, drew あ and 漢 in Apple SD Gothic Neo (probe,
   2026-10-31): Japanese, or none of them, in UDEV Gothic; Korean in D2Coding where it has the
   ideograph, else UDEV Gothic; Chinese in the Chinese font of §3.3.
4. **Everything else** — emoji, other scripts, symbols no font above has — to CoreText's own
   fallback, as today.

A face that has a glyph of its own keeps it: a Nerd Font the user imported draws its own icons; a
Chinese font imported draws its own kana and Hangul when chosen as the font. Each face's coverage
(`CTFontCopyCharacterSet`) is read once when the renderer is made, never per draw.

**D2Coding is sized to the chosen font's cell.** Its Hangul is twice its own Latin (1000 and 500
units), not twice another font's cell: at 13 pt its syllable is 13.0 points against JetBrains Mono's
two cells of 15.6, so drawn at the same size it fills 83 %, and §1's sparse Korean returns. The
Hangul face is therefore made at `fontSize × min(widthFit, heightFit)`:
`widthFit = 2 × cellWidth ÷ the syllable's advance at fontSize`, so a syllable is two cells wide,
and `heightFit = cellHeight ÷ D2Coding's ascent and descent at fontSize`, so it never reaches into
the next row. Whichever is smaller wins: at JetBrains Mono's 13 pt the width (16.9 points high in a
17.16-point line); with a wide font whose lines are tight, or a smaller Line Spacing (§3.9), the
height, and the syllable is then a little narrower than its cells, centred in them. Its baseline is
the chosen font's, unless its descent would then pass the cell's bottom; then it is raised just
enough. Enlarging was rejected for Apple SD Gothic Neo (TerminalRenderer.swift) because it distorted
a font made for proportional text; D2Coding scaled as a whole keeps its own proportions. Every
fallback draws on the chosen font's baseline.

**So are UDEV Gothic and the Chinese font.** Each is a font whose ideographs are exactly twice its
own Latin (UDEV Gothic's 2048 and 1024 units; every kana and kanji measured) or, for the system's
Chinese fonts, one em square (PingFang's 13.0 points at 13 pt, against JetBrains Mono's two cells of
15.6): each is sized by the same rule as D2Coding, the smaller of two cells' width and the cell's
height, and drawn on the chosen font's baseline, raised only as far as its descent would leave the
cell (`TerminalFallbacks.sized`).

**An icon is fitted to one cell.** The engine counts a private-use scalar as one cell (Ambiguous,
engine term/width.go), and the renderer today shrinks only a wide run's glyphs (`wideScale`), so a
narrow fallback glyph wider than its cell — the icons, LastResort's box, AppleBraille's dots —
spills over its neighbour. A glyph from a fallback in a one-cell run is scaled to fit the cell's
width and height, keeping its proportions, and centred on the cell's middle, not its baseline.
Ghostty and kitty let an icon followed by a space spread over two cells; that is a later step
(§10.8), as the engine's widths, which every client shares, stay as they are.

### 3.3 Chinese: the user's own font

**No Chinese font is bundled or served; the user adds one** (Kennt, 2026-10-31: "중국어는 내려받게 해 … 받아서
어디 폴더에 넣으라고 안내만"). The one that fits — Sarasa Fixed SC or TC (OFL 1.1, be5invis/Sarasa-Gothic:
ideographs exactly twice its Latin, 20,992 of them, kana and Hangul too; unhinted, about 14 MB a
weight, as Apple's platforms ignore hinting) — is too large to bundle for every user, and
SpectaShell runs no server to give it from. The help says where to get it and which files: the
release's `SarasaFixedSC-TTF-Unhinted` (or TC for Traditional shapes), Regular and Bold; it comes as
a 7z archive, which the Mac opens. It is added as any font is (§3.8): installed on the Mac, or Add
Font…; added on the Mac, it syncs to the iPad and iPhone, which cannot open the archive.

**Settings ▸ Text ▸ Chinese** chooses the font Chinese ideographs fall back to (§3.2, step 3):
**System** — PingFang SC, TC or HK by the device's language, sized to the cell — by default, or any
installed or added font that has the ideographs. On a device whose first East Asian language is
Chinese, the row says, while it is System, that a Chinese font can be added, and the help's page
links from there; nothing else asks.

### 3.4 Drawn, not taken from a font

**The renderer draws the characters that must meet their neighbours**, ahead of every font, the
chosen one too — JetBrains Mono has its own Powerline arrows, drawn at its own height — as Ghostty,
kitty, WezTerm and iTerm2 do:

- **box drawing**, U+2500–257F: light and heavy lines, double and dashed lines, the arcs U+256D–2570
  and the diagonals U+2571–2573, which are curves and slanted lines, not rectangles;
- **block elements**, U+2580–259F: the halves, eighths and quadrants as fills; the shades ░ ▒ ▓ as
  fills of the foreground at 25, 50 and 75 %;
- **Powerline separators**, U+E0B0–E0BF: the arrows, the rounded caps (U+E0B4–E0B7) that starship's
  presets use and powerlevel10k's rounded style, the slants (U+E0B8–E0BF), filling the cell's full
  height. Its icons — branch, line number, lock (U+E0A0–E0A3) — are not drawn: like any icon they
  are the chosen font's when it has them (JetBrains Mono does), else the symbols font's (§3.2);
- **braille**, U+2800–28FF: eight dots in a two-by-four grid of the cell;
- **Legacy Computing**, U+1FB00–1FB8B: sextants, wedges and eighths.

How they are drawn: in `drawGlyphs`, a drawn scalar is taken out of the run's shaped text and
replaced by as many spaces as its UTF-16 length — one for box drawing, two for Legacy Computing's
U+1FB00 onwards, a surrogate pair — keeping the offsets that map glyphs to cells, the second space
mapping to no cell — and drawn as a path cached by scalar, cell width, cell height and scale, filled
in the run's colour; so the cursor's inverse pass and faint apply to it as to text. Lines are
`max(1, round(fontSize / 13))` thick, the underline's weight; bold does not thicken them — heavy and
light are the code point's. Edges fall on whole device pixels (`pixel = 1 / scale`), so two cells'
lines meet without a seam; under the fit-to-screen zoom, whose context is scaled, they are snapped
in the scaled space.

### 3.5 Ligatures

**The bundled fonts' ligatures are drawn already; what is new is turning them off, and ending them
at the cursor.** JetBrains Mono's, Fira Code's and Cascadia Code's programming ligatures are
contextual alternates (`calt`): each character keeps a glyph of one cell's advance, and the glyphs
are redrawn to join — the last overhanging to its left. A probe shaped "!= ->" in JetBrains Mono
into five such glyphs, each 7.8 points wide; the renderer, placing each glyph at its cell, draws
them joined today. TerminalRenderer's note that ligatures are off is wrong: its
`kCTLigatureAttributeName: 0` changes none of these glyphs, as it reaches only `liga`. A ligature
that is one glyph for several characters (`liga`) lands at its first character's cell and is not
centred, which the renderer already does too.

**Settings ▸ Text ▸ Ligatures.** Off turns the font's ligature features off, not the font (Kennt
asked, 2026-10-31, against bundling JetBrains Mono NL, its build without them): the four faces are
made with `kCTFontFeatureSettingsAttribute` disabling the OpenType features `liga`, `calt` and
`dlig` — `calt` included, as that is where these fonts' ligatures are; the probe's glyphs changed
then. Made once per renderer, it costs nothing per draw. One switch works for every font, imported
ones too, and bundles nothing twice; it is what Ghostty (`font-feature = -calt, -liga`), kitty
(`disable_ligatures`) and WezTerm (`harfbuzz_features`) do. A separate build without them exists for
one font only (JetBrains Mono NL, Cascadia Mono); Fira Code has none. The unused
`kCTLigatureAttributeName` goes, and the renderer's note is corrected. The features are set on the
chosen font's four faces alone, never on a fallback: Arabic or Devanagari falling back to the
system's fonts keeps the contextual forms it needs to join, which a test holds (a fallback run
shaped with Ligatures off draws as with them on).

**The cursor ends a ligature.** A run is already one style and width — the engine sends a run per
style (engine termhost/frame.go) and the renderer shapes each alone — but the cursor does not end
one: a block cursor redraws the line clipped to its cell, showing an inverted slice of a joined
glyph instead of the character under it. `drawText` and `drawCursor` split the run at the cursor's
column, so `!=` under the cursor shows as `!` and `=`, as in Ghostty and iTerm2. The selection, a
fill behind text whose colour does not change, splits nothing — except a theme's selection that
inverts or recolours its text (§4.1). This adds no shaping: a CTLine is built for every run on every
draw already, and FrameCostTests guard the frame's cost.

**Off by default** (Kennt, 2026-10-31: "끔 방식으로"), as iTerm2 ships them: `!=` stays two characters
until the user turns Ligatures on, so nothing a user coming from another terminal reads changes on
day one. Ghostty, kitty, WezTerm and Windows Terminal ship them on; Fira Code and Cascadia Code are
bundled for those who turn them on.

### 3.6 Bold, italic and faint

Unchanged, and written down: bold draws the bold face and never brightens the colour
(TerminalRenderer.swift); a theme's or a file's "Bold Color" and "Use Bright Bold" are not read. A
missing bold is the regular face; a missing italic is the upright face slanted. Faint is the colour
at 55 % alpha, at draw time.

### 3.7 SpectaShell's symbols font

**The released Symbols Nerd Font cannot be bundled as it is.** nerd-fonts v3.5.1's
`NerdFontsSymbolsOnly` (2.6 MB) says MIT in its zip's LICENSE, and the repository's LICENSE says the
fonts are OFL 1.1; but the README beside it lists each glyph set under the licence it came with, and
two are CC BY 4.0, outside AGENTS.md's list:

| Glyph set | Licence | Code points |
|---|---|---|
| Codicons (VS Code's) | CC BY 4.0 — not allowed | U+EA60–EC84 (540) |
| Font Awesome, built from its SVGs | CC BY 4.0 — not allowed | U+ED00–EDFF, U+EE0C–EFCF, U+F000–F2FF (1,476) |
| Material Design Icons | Apache 2.0 (Pictogrammers) | U+F0001–F1AF0 (6,896) |
| Octicons (GitHub), Devicons, Seti-UI and Nerd Fonts' own, Font Awesome Extension, Powerline and Powerline Extra, IEC power symbols, Hack's extra glyphs | MIT | U+F400–F533, U+E700–E958, U+E5FA–E6BB, U+E200–E2A9, U+E0A0–E0D7, U+23FB–23FE, U+276C–2771, U+EE00–EE0B, … |
| Pomicons (reserved name), Weather Icons | OFL 1.1 | U+E000–E00A, U+E300–E3E3 |
| Font Logos | The Unlicense | U+F300–F385 |

Font Awesome's range holds many prompts' icons — a folder, a lock, a clock — so leaving it out
leaves boxes. Two ways were weighed; **Kennt chose B** (2026-10-31: "B안 받아들임"):

- **B — chosen: SpectaShell's own symbols font, made by a script.** The released Symbols Nerd Font
  Mono (icons fitted to one advance) without Codicons' and Font Awesome's ranges, and Font Awesome's
  glyphs put back from Font Awesome Free's desktop fonts, which Font Awesome licenses under OFL 1.1
  ("the SIL OFL license applies to all icons packaged as web and desktop font files", its
  LICENSE.txt) — Free **6.5.1** (Solid, Regular, Brands), the release Nerd Fonts' set is cut from,
  plus the one 7.x glyph it adds, placed at Nerd Fonts' code points by nerd-fonts' own mapping.
  `scripts/make-symbols-font.py` (fontTools) makes it from pinned releases and their hashes, as the
  host icons are made. It takes each Font Awesome glyph by the icon's name in nerd-fonts' mapping,
  not by code point — some of Font Awesome 4's code points name another icon, or another drawing, in
  6 — and checks the result twice: its coverage against the release's, and each replaced code point
  drawn in both fonts and compared pixel by pixel, the ones differing past a threshold listed in a
  file a person reads once, at each version, and keeps beside the script. Under OFL §5 the whole
  font is then OFL 1.1, the MIT, Apache and Unlicense glyphs inside it being compatible; its name is
  "SpectaShell Symbols" — not "Font Awesome" or "Pomicons", the reserved names, nor "Symbols Nerd
  Font", the authors' — with Font Awesome's copyright kept in its name table (IDs 0 and 13), as Font
  Awesome asks. Codicons, VS Code's own icons, have no allowed source and stay out; few prompts use
  them. It stays inside the licence list as it is.
- **A, not taken: allow CC BY 4.0 for the icons**, and bundle the release unmodified. CC BY 4.0
  allows selling and changing; it asks for credit — the creator, the copyright notice, the licence's
  name and link, a link to the material, and a note of changes that keeps earlier ones — and forbids
  adding terms or technical measures that restrict the material (§2(a)(5)(C)). The fonts are not
  encrypted in either app, but the App Store's licence agreement is such terms, and sits uneasily
  with that clause. It changes AGENTS.md, 01-DESIGN.md §8.1 and the script's exceptions. It does not
  save B's notices: the zip carries one MIT file, so either way every set's full text and copyright
  line is SpectaShell's to ship, and every nerd-fonts release is audited again.

The Licences screen (§8) carries each part's notice: Nerd Fonts' OFL and MIT; Pomicons' OFL with its
reserved name; Weather Icons' OFL; Apache 2.0 in full for Material Design Icons (no NOTICE file
exists); MIT for Octicons, Devicons, Seti-UI, Powerline, Powerline Extra, IEC and Font Awesome
Extension; the Unlicense for Font Logos; Font Awesome's OFL with its reserved name (B). The brand
icons — Font Awesome Brands, Devicons, Font Logos — are trademarks of their owners, drawn to name
them, as Font Awesome allows; the screen says so, as 01-DESIGN.md §8.1 does for Simple Icons.

### 3.8 Importing a font

**A font is imported as a family.** Most fonts come as a file a face — MesloLGS NF, JetBrainsMono NF
— and `faces(fromFile:)` reads one file, so four files would be four fonts, each with a made-up
bold. Settings ▸ Text ▸ Add Font… takes several `.ttf`, `.otf` and `.ttc` files at once, from Files
on the iPad and iPhone and from an open panel or a drop on the Mac, groups them by family name into
one choice, and copies them into the app's fonts folder; read from there, never registered with the
system (no entitlement). The choice's id is the hash of its files' hashes, sorted, with its family
name beside it (`family:<sha256>:<name>`, the hash first so a name with a colon reads back;
`FontLibrary.familyID`), the same on every device; today's `file:<name>` choices become families of
one on the first launch.

**A Mac font can go to every device, if it may.** An installed font chosen on the Mac stays the
Mac's — the iPad cannot read it — but its row offers **Use on All Devices**, which reads the font's
files (`kCTFontURLAttribute`) and imports them as above. Not for every font: the Mac's own — Menlo,
Monaco, Andale Mono, Courier New — are licensed for that Mac, and so are fonts other software
installs (Microsoft Office's in /Library/Fonts). The row offers it only for a font whose files are
outside `/System/` and Apple's downloadable fonts (`/System/Library/AssetsV2/`), and whose OS/2
`fsType` does not mark a restricted licence (bit 1); and it says beside it, "for fonts you may use
on all your devices": a font the user bought is theirs to judge, as it is when they install it on
another Mac.

**Remove** deletes an imported family here and, synced, everywhere; a device whose choice it was
falls back to its default and says so under the font's name.

### 3.9 Line spacing

**Settings ▸ Text ▸ Line Spacing, 0.9 to 1.2, 1.0 by default**, as Ghostty's `adjust-cell-height`:
the cell's height is the font's line times it, the text centred in the taller or shorter cell. It
gives back the rows JetBrains Mono takes (§3.1) to whoever wants them — at 0.9, 15.4 points at 13
pt, near SF Mono's 15.3 — and the fallback faces (§3.2) and the drawn characters (§3.4) take the
cell as it then is: a smaller spacing can make D2Coding's syllables fit by height, not width. Set
beside the text size, it syncs as one of the looks (§6), as the text size does not.

## 4. Colours

### 4.1 A theme is a value, the choice is an id

**A theme is a small file, the same for the bundled ones and the imported**, read into
`TerminalTheme`, the struct the renderer draws with; `TerminalColorScheme`, the enum of six, goes.

```json
{ "id": "catppuccin-mocha", "name": "Catppuccin Mocha", "family": "Catppuccin",
  "appearance": "dark",
  "background": "#1e1e2e", "foreground": "#cdd6f4",
  "cursor": "#f5e0dc", "cursorText": "#11111b",
  "selectionBackground": "#353749", "selectionForeground": "#cdd6f4",
  "ansi": ["#45475a", "…16 in all…"],
  "source": "<the source file's URL, pinned by commit>", "converted": "2026-10-31" }
```

- Colours are sRGB `#RRGGBB`. A theme that gives `#RRGGBBAA` (Night Owl's and Ayu's selection) is
  blended over its background once, when it is read; the theme's colours are then opaque. A file
  without exactly 16 `ansi` colours, or with a malformed one, is refused.
- **A missing cursor** draws the block in the cell's own foreground, with the cell's own background
  as its text; a bar or underline cursor in the foreground; and asking for the cursor's colour (OSC
  12) answers the foreground. `cursorText` is the colour of the character under a block cursor;
  missing, the theme's background, as today.
- **A missing selection colour** swaps each selected cell's foreground and background;
  `selectionForeground` draws selected text in that colour. Either splits runs at the selection's
  edges (§3.5); a selection with a background alone stays a fill behind unchanged text.
- Colours 16–255 stay xterm's cube and ramp in every theme (TerminalTheme.swift, engine
  term/osc.go): a light theme shows a program's dark 256-colour backgrounds as the program chose
  them. Deliberate — the program chose them.

**The choice is stored apart from the themes.** Settings ▸ Colours keeps a mode — **Automatic**, or
one theme — and the pair Automatic uses, **When Light** and **When Dark**. Automatic follows the
app's Appearance (at the top of Settings ▸ Colours; 04-APP.md §3), not the system's: on the Mac,
`NSApp.appearance`; on the iPad and iPhone, each window's. The app resolves the choice through a
registry of the bundled and imported themes and hands TerminalKit a `TerminalTheme`; an id not found
— an imported theme still syncing — draws with Automatic's pair, without changing the stored choice.
Today's stored values keep their meaning: `automatic` is Automatic with the pair Basic Light and
Basic Dark; `basicLight`, `cde`, `solarizedDark` and the rest are those themes' ids.

**A host may have a theme of its own — the place kept now, the feature later.** A production server
drawn reddish, so a command typed there is typed knowing it: the choice is resolved in layers, and a
saved host's own theme — a field of the host in the book, synced with it, empty by default — is the
first, before the device's and the user's (§6). Nothing sets it in the first version; keeping its
place now spares a migration when it comes (§10.8).

**The theme is the terminal's, not the app's.** The panes, their margins and what is drawn in them
take the theme; the windows, the tab strip, the sidebar and the sheets keep the platform's look in
SpectaShell's colours (AGENTS.md: "the look is the platform's own"), whichever theme is chosen.

What a theme reaches, beyond the panes: what programs are told when they ask (OSC 4, 10, 11 and 12),
sent to the core as today (`reported`; AppDelegate.swift, WindowView.swift); the file viewer
(FileTextModel, FileTextView); the swatches. Programs setting colours (OSC 4, 10, 11 writes) stay
ignored (engine term/osc.go), so tinted-shell theming does not change the theme; a later step if
asked for.

### 4.2 What is bundled

Every colour copied from the theme's own terminal port, read on 2026-10-31 and converted to the file
of §4.1. Where a theme's official `.itermcolors` stores calibrated colours — Dracula's, Nord's,
Solarized's — the sRGB port is taken instead: read as sRGB, Dracula's background came out `#1e1f29`
for `#282a36`.

| Family | Variants | Licence and notice | Taken from |
|---|---|---|---|
| Basic, CDE | as today | ours | the app |
| Solarized | Dark, Light | MIT, Ethan Schoonover | altercation/solarized |
| Dracula | Dracula | MIT, Dracula Theme | dracula/ghostty |
| Catppuccin | Latte (light), Frappé, Macchiato, Mocha | MIT, Catppuccin | catppuccin/ghostty |
| Tokyo Night | Night, Storm, Moon, Day (light) | Apache 2.0, Folke Lemaitre (no copyright line given); from Enkia's MIT theme | folke/tokyonight.nvim |
| Nord | Nord | MIT, Sven Greb | nordtheme/alacritty |
| One Dark | One Dark | MIT, Joshua Dick; from Atom's, MIT, GitHub Inc. | joshdick/onedark.vim |
| Rosé Pine | Rosé Pine, Moon, Dawn (light) | MIT, Rosé Pine | rose-pine/ghostty |
| Kanagawa | Wave, Dragon, Lotus (light) | MIT, Tommaso Laurenzi | rebelot/kanagawa.nvim |
| Everforest | Dark, Light (medium) | MIT, sainnhe | sainnhe/everforest's Vim colours |
| Night Owl | Night Owl, Light Owl (light) | MIT, Sarah Drasner | sdras/night-owl-vscode-theme |
| Ayu | Dark, Mirage, Light (light) | MIT, Ike Kurghinyan; colours MIT, Konstantin Pschera | ayu-theme/vscode-ayu |
| Tomorrow | Tomorrow Night, Tomorrow (light) | MIT, Chris Kempson | chriskempson/tomorrow-theme |
| GitHub | Dark, Light | MIT, projekt0n; from Primer's, MIT | projekt0n/github-theme-contrib |
| Gruvbox | Dark, Light | MIT declared in its README; Pavel Pertsev | morhetz/gruvbox's palette, checked against its Vim colours |
| Phosphor | Green, Amber | ours | §4.4 |

**Gruvbox is bundled** (Kennt, 2026-10-31: "넣어"): its repository has no LICENSE file and no
copyright line, its README says "License: MIT/X11" and its package.json names Pavel Pertsev, and its
terminal ports carry no licence; a licence declared in a README is still a grant. It carries the MIT
text and "Copyright (c) Pavel Pertsev", the manifest noting the licence as declared in the README;
its palette was read from the README's palette, label by label, and checked against
`colors/gruvbox.vim`, as no licensed port exists. Where a theme came through a port, both notices
are shown, the port's and the original's. Tokyo Night's Apache 2.0 needs its full text and a notice
that the files were changed — converted to §4.1's format, which each file's `source` and `converted`
record; its LICENSE leaves the copyright line unfilled and there is no NOTICE file, so none is
invented. Where two official ports of a theme disagree, the Ghostty port is taken: Rosé Pine's iTerm
port swaps green and blue; Catppuccin's lightens its bright colours. Tomorrow (light) publishes
white as `#ffffff` on a white background, invisible as published: kept as published, and made
visible by Minimum Contrast (§5).

The names are the themes' own, used to name the palettes they are; "GitHub Dark" and "GitHub Light"
as their port names them, with no logo, the Licences screen saying "GitHub Theme by projekt0n, not
affiliated with GitHub".

### 4.3 What is not

- **Monokai** — no licence: no repository, and its site says only "copyright © 2009–2026 Monokai";
  Monokai Pro, which people mean today, is sold. Importable by whoever has it.
- **One Light** — no official terminal palette.

### 4.4 SpectaShell's own

**Green Phosphor and Amber Phosphor**: the screens of the terminals before colour — a VT100's green,
a VT220's amber — beside CDE, which is SpectaShell's own past too. Each is one hue in steps of
brightness on near-black: the 16 colours are that hue's levels, so a program's colours read as
brighter and dimmer, as they did. The values are ours, chosen for a contrast of at least 4.5:1 for
the normal foreground.

**VT323 is bundled for them, and offered, not imposed** (Kennt, 2026-10-31: "VT323 폰트를 사용한
vt323 테마"). VT323, a DEC VT320's face (Peter Hull, OFL 1.1, one Regular, 150 KB), makes the
Phosphor screens read as the terminals they recall. A theme stays colours alone (§4.1): choosing
Green or Amber Phosphor while another font is drawn asks "Use VT323 too?", with Keep, as a family's
other side is offered (§4.5), and the font stays the user's to keep or change
(`LooksSettings.familyFonts`). VT323 is Latin only: Hangul, kana and kanji fall back as in any font
(§3.2); its bold is its regular (§3.6). *Turned down:* a theme that carries a font, which would
make a theme change the font of every device it syncs to and break the rule that a theme is
colours.

### 4.5 Choosing

**Settings ▸ Colours chooses in three rows, each opening a list**: **Theme** (Automatic, or a
theme's name), and, with Automatic, **When Light** and **When Dark**. Each opens a list of themes —
on the iPhone and iPad pushed, on the Mac in a sheet over the Colours tab — with a search field,
grouped by family, each row a swatch of its background, foreground and six colours, as today's grid
shows them; imported themes under their own heading. A list opened from When Light shows the light
themes, from When Dark the dark. Choosing a theme in the Theme list sets one theme; choosing a
family's variant while Automatic is on sets that appearance's side, and offers the family's other
side for the other ("Use Catppuccin Latte when light?"; bundled families only). Today's grid inline
in the form would be 37 swatches long on an iPhone, the themes bundled.

A choice shows at once in the terminals open, as today. **Restore Defaults**, at the foot of Text
and of Colours, sets that pane's choices back.

### 4.6 Importing a theme

**Settings ▸ Colours ▸ Import Theme…** — and on the Mac a file dropped on the Colours pane — takes:

- **`.itermcolors`**, iTerm2's property list. Each colour carries a colour space — `sRGB`,
  `Calibrated` (generic RGB), `P3`, or none, which iTerm2 reads as calibrated — and is converted to
  sRGB (`CGColor.converted(to:intent:options:)`) before it is kept. Read: "Ansi 0–15 Color",
  "Background Color", "Foreground Color", "Cursor Color", "Cursor Text Color" (`cursorText`),
  "Selection Color", "Selected Text Color" (`selectionForeground`). Ignored: "Bold Color", "Link
  Color", "Cursor Guide Color", "Badge Color".
- **Ghostty theme files**, `key = value` lines: `palette = N=…`, `background`, `foreground`,
  `cursor-color`, `cursor-text`, `selection-background`, `selection-foreground`; a colour as
  `#rrggbb` or `rrggbb`. An X11 colour name, or any other key, is refused or ignored respectively,
  and the import says which.

An imported theme is kept as the file of §4.1 under a new id, named after its file; its appearance
is dark when its background gives white text more contrast than black — a relative luminance under
about 0.18, where the two are equal; at 0.5, `#a0a0a0` would have counted as dark, though black
reads better on it. Remove deletes it here and, synced, everywhere; a device whose choice it was
falls back to Automatic's pair and says so. Alacritty, kitty and Windows Terminal files are a later
step (§10.8).

## 5. Contrast

**Settings ▸ Colours ▸ Minimum Contrast** (Kennt, 2026-10-31: "당연히 넣어야"), as iTerm2's Minimum
Contrast and Ghostty's `minimum-contrast` do: text whose colour is closer to its background than the
minimum is drawn lighter or darker — towards white on a dark background, towards black on a light
one — until it reaches it; the hue is kept. The measure is WCAG's contrast ratio of relative
luminances, from 1:1 to 21:1.

- **On by default at 1.5:1**: high enough that no text is invisible, low enough that a theme's
  dimmed comment is still dimmed. It does change bundled themes where their authors made a colour
  too close to their background, and that is meant: Solarized Dark's bright black (colour 8) is
  `#002b36`, its background, 1:1 — the colour zsh-autosuggestions draws its suggestion in, invisible
  there and known for it — and Tomorrow (light)'s white is white on white. Which bundled colours
  fall under 1.5:1 against their background is a list a test holds, so a theme updated shows what
  changed. Off, and steps up to 7:1 (WCAG's AAA for text), for those who want more.
- **What it applies to**: the foreground of text, and of the drawn box lines and braille (§3.4),
  against the background behind them — the cell's, or the selection's. **Never the block elements
  (U+2580–259F) and Legacy Computing (U+1FB00–1FB8B)**: chafa, timg and viu draw pictures with half
  blocks and sextants whose foreground and background are both a pixel's colour, so pushing the
  foreground away from the background puts noise and bands into the picture, as it does in iTerm2.
  **Nor the filled Powerline separators** (U+E0B0, E0B2, E0B4, E0B6, E0B8, E0BA, E0BC, E0BE): a
  prompt draws them in the next segment's background on the last one's, so their foreground is a
  background colour, and moving it would leave a seam between the segments; their line versions
  are text and take it (`TerminalDrawnCharacters.takesContrast`). Not backgrounds, the cursor's
  block or a program's colours chosen as backgrounds.
- **Where**: the renderer, once per distinct pair of colours in a frame, cached by the pair; a
  theme's own colours are never rewritten, so what programs are told (OSC 4, 10, 11) stays the
  theme's.

## 6. What syncs

**What is imported and what is chosen sync** (Kennt, 2026-10-31: "동기화하자"), as "the same shell, the
same screen" asks; the text size stays the device's, as an iPhone's 12 pt is not an iPad's 14. It
reverses 06-SYNC.md §1's rule — settings stay on the device, "fonts and sizes differ by device" —
for the looks alone, and that section says so. What is chosen syncs only where every device can load
it: a bundled or system font, an imported family, a theme. A Mac's installed font, which the iPad
cannot read, stays the Mac's choice, unless the user takes it to every device (Use on All Devices,
§3.8); the Chinese font chosen syncs as any added font does.

**How**, in the personal zone only, never a team's (07-TEAMS.md §1):

- **A font**: a record of its own, `Font`, named `font-<sha256 of its file>` — the same file
  imported on two devices is one record — with the family name, the PostScript name, the file's
  name, its size, the hash and when it was added in fields (`SyncedFont`), and the file in an asset
  field. The ledger (SyncLedger) keeps the fields, never the bytes. The whole-zone read at launch,
  at Sync Now and on coming forward (06-SYNC.md §1) asks for every field but the asset
  (`desiredKeys`); a device fetches a font's asset by its record's id only when the hash is new to
  it, and copies the file CloudKit hands it — a temporary one — into its fonts folder. Nothing uses
  an asset today; this is the first. A font file over 50 MB stays on its device and says so —
  CloudKit's limit per asset; and imports count against the user's iCloud storage.
- **A theme**: a record, `Theme`, named `theme-` and the SHA-256 of its id, its file whole in one
  field (`themeFile`, §12).
- **The choice**: one record, `looks`, as push's rules are one (SyncedItem's `push-rules`), with
  each field's own time beside it: font choice, Chinese font, ligatures, line spacing, minimum
  contrast, theme mode, theme id, light id, dark id. Of two devices' changes the later wins field by
  field, so a theme changed on the iPad and Ligatures on the Mac at once both stay. A device that
  never chose writes none: its default is computed from its languages, and a Korean iPad must not
  take an English Mac's JetBrains Mono, nor a Japanese one a Korean Mac's D2Coding. Once a field is
  set, every device follows it.
- **This device's own**, above the synced record: what only it can have — a Mac's installed font
  chosen, not taken to every device (§3.8) — kept in its defaults, field by field, and resolved
  first; choosing a font every device can load clears it. The layers, from the first: the host's
  theme (§4.1), this device's own, the synced record, the device's default.

The new record types need CloudKit's production schema deployed before a TestFlight build
(06-SYNC.md §1).

## 7. Where the code goes

- **TerminalKit**: line spacing in the cell's height (§3.9); `TerminalFonts` — the bundled families,
  the loader of a family of files, the fallback faces by range and language, sized to the cell —
  D2Coding, UDEV Gothic, the Chinese font (§3.2, §3.3), the feature settings (§3.5);
  `TerminalRenderer` — per-range font attribution and its coverage cache, fitting a narrow fallback
  glyph, the drawn characters' path cache (§3.4), splitting at the cursor and the selection, a
  cursor and selection without theme colours (§4.1); `TerminalTheme` — the theme value and its
  reader, the `.itermcolors` and Ghostty readers (§4.6), the bundled theme files as resources; the
  tests in TerminalFindAndLinksTests that name the schemes.
- **The app**: Settings' Text — with Chinese (§3.3) — and Colours (§3.8, §4.5), importing, the fonts
  folder, the theme registry and the stored choice's migration (§4.1), the records that sync (§6),
  the Licences screen (§8).
- **The script**: `scripts/make-symbols-font.py` (§3.7, B).

## 8. Licences shipped and checked

**One Licences screen, Settings ▸ About ▸ Licences, for everything SpectaShell ships**, which Text
and Colours link to: the bundled fonts' OFL texts with their reserved names; every part of the
symbols font (§3.7); each bundled theme's licence with its copyright lines, the port's and the
original's (§4.2); and the libraries in the app's binary — the Go modules, swift-protobuf,
swift-markdown, cmark, Sparkle — whose BSD, MIT and Apache licences ask for their notices "in the
documentation and/or other materials", and which no screen shows today. One sentence closes it:
these are licensed by their authors under the licences shown, and neither SpectaShell's terms nor
the App Store's restrict them; theme and font names are their owners', and SpectaShell is not
affiliated with them. A theme's notice is shown though sixteen colours are hardly a work anyone owns
(US 37 CFR 202.1(a)) — the conservative reading, which costs nothing.

**A manifest, checked.** TerminalKit's resources gain `Licences/manifest.json`: an entry for every
bundled font file, glyph set and theme — licence, copyright lines, source, version, its licence
file. `scripts/check-licences.py`, which reads only Go modules and Swift packages today, gains
bundled resources: a font or theme without an entry, an entry without its licence file, or a licence
not in the list fails; OFL 1.1 is classified as allowed; the bundled fonts' hashes must equal their
releases' — any change to a file, its format included, makes it a Modified Version under OFL, which
may not carry "Cascadia Code" or "D2Coding". At a nerd-fonts upgrade, the script compares the
release README's glyph sets with the manifest, so a new set or a changed licence fails the check.

## 9. What changes elsewhere

- **04-APP.md §1 and §3**: the six schemes and round 3's swatches, and the font, point here.
- **06-SYNC.md §1**: imported fonts and themes and the looks chosen join what syncs, the rule that
  settings stay on the device kept for the rest; the production schema's new record types.
- **01-DESIGN.md**: this document in the list of parts; every font, glyph set and theme in §8.1.
- **AGENTS.md**: this document in the design's list; the symbols font's script among the generated
  files.
- **scripts/check-licences.py**: bundled resources (§8).
- **The code's notes**: TerminalRenderer's on ligatures (§3.5); TerminalFonts' on the fallback to SF
  Mono and on `file:` choices; TerminalSettingsStore's on settings staying on the device.
- **The help**: a page on adding a Chinese font — where Sarasa Fixed is, which files, adding it on
  the Mac (§3.3); terminal.md's Text and Colours and its "These settings belong to this device";
  devices.md's table of what syncs.

## 10. Decided

Kennt decided on 2026-10-31:

1. **The symbols font: B**, SpectaShell's own, made by `scripts/make-symbols-font.py` (§3.7).
2. **JetBrains Mono the default, D2Coding on a Korean device, UDEV Gothic on a Japanese one**, a
   device that never chose moving to its default (§3.1); UDEV Gothic bundled as the kana and kanji
   fallback (§3.2).
3. **No Chinese font bundled or served**: the help says where to get Sarasa Fixed, the user adds it,
   and Settings ▸ Text ▸ Chinese chooses it (§3.3).
4. **Ligatures off by default** (§3.5).
5. **Gruvbox bundled**, on its README's "MIT/X11" (§4.2).
6. **Minimum Contrast**, on at 1.5:1 (§5).
7. **The looks chosen sync**, with what is imported, field by field; the text size stays the
   device's (§6).
8. **Cascadia Code stays** bundled (§3.1); Line Spacing, the host's theme's place, the terminal-only
   theme and the second review's fixes taken (§11).

Still to come:

9. **Later steps** — a host's own theme set by the user (§4.1); icons spreading over two cells
   (§3.2); Alacritty, kitty and Windows Terminal themes (§4.6); programs setting colours (§4.1).

## 11. The review, 2026-10-31

Three reviewers read the first draft. What changed because of them:

- **Ligatures are already drawn** (renderer): the bundled fonts' are `calt` glyphs of one cell each,
  which today's renderer places right; what is new is the switch, by OpenType features, and
  splitting at the cursor (§3.5).
- **The fallback by range, not a cascade list** (renderer): a probe showed a cascade list takes
  D2Coding for kanji and kana too (§3.2).
- **D2Coding sized to the cell, icons fitted to theirs** (renderer, product): at the same size its
  Hangul filled 83 % of JetBrains Mono's two cells, and narrow fallback glyphs were never scaled
  (§3.2).
- **The drawn characters widened and specified** (renderer, product): Powerline's rounded and
  slanted separators, Legacy Computing, the arcs and diagonals, drawn ahead of every font (§3.4).
- **The symbols font: B, not A** (licences): the release carries one MIT file for five licences; CC
  BY 4.0's clause against added terms sits badly with the App Store's; B stays inside the licence
  list (§3.7).
- **A manifest the licence script checks** (licences, product): the script read nothing the design
  bundles (§8).
- **Fonts as families, synced as assets left out of the whole-zone read** (product, renderer): one
  file a face; every launch would have downloaded every font (§3.8, §6).
- **The choice apart from the themes, its migration, the picker as three rows** (renderer, product):
  the enum's every use, Automatic following the app's Appearance, an iPhone's forty-five swatches
  (§4.1, §4.5).
- **Cursor and selection without theme colours, OSC 12, bold, faint, the 256 colours** (renderer)
  (§3.6, §4.1).
- **Two notices for themes that came through a port; Tokyo Night's Apache obligations; one Licences
  screen for everything shipped** (licences) (§4.2, §8).

A second review, of the revised design, the same day (Kennt passed it on):

- **Minimum Contrast never touches block elements or Legacy Computing** (§5): pictures drawn with
  half blocks and sextants would get noise; and it does change bundled themes — Solarized Dark's
  bright black is its background — which a test now lists.
- **A drawn character's replacement as long as it in UTF-16** (§3.4): Legacy Computing is a
  surrogate pair, and one space would have shifted every glyph after it.
- **The fallbacks sized by the smaller of width and height** (§3.2): sized by width alone, a font
  with tight lines would have had Hangul reach into the next row.
- **Use on All Devices for fonts that may go** (§3.8): never the Mac's own fonts, nor one whose
  licence restricts it.
- **The Powerline icons the chosen font's when it has them** (§3.4), **the symbols font checked
  pixel by pixel** (§3.7), **ligatures off for the chosen font alone** (§3.5), **an import's
  appearance by contrast** (§4.6).
- **The looks synced field by field, under a layer of this device's own** (§6).
- **Added**: Line Spacing (§3.9); a host's own theme's place (§4.1); the theme the terminal's, not
  the app's (§4.1); what the fonts cost (§3.1).

## 12. Built, 2026-10-31

Built as designed, all of it but §10.9 and these, found not built when the code was read against
this document on 2026-10-31:

- **A font dropped on the Mac's Settings** (§3.8). Add Font… opens a panel only
  (`TextSettingsSection`, `fileImporter`); the one drop on Settings is Colours', which imports a
  theme.
- **The Chinese row's note and link** (§3.3). The row is a bare picker; the Text section's footer
  says, on a device that reads Chinese whether or not the row is System, that Help ▸ Terminal says
  how to add a font — in words, not a link.
- **The host's theme field** (§4.1). No field of a saved host holds a theme yet
  (`TerminalSettingsStore`'s notes say so); the layer is resolved without it.
- **Saying so when the theme chosen is removed** (§4.6). The terminal falls back to Automatic's pair
  silently (`TerminalSettingsStore.themePair`); a font not on the device does say so.

Where the building learned something, or chose what the design left open:

- **A family's choice is `family:<sha256>:<name>`** (§3.8), the hash first; a choice whose family
  gained a file since, and with it a new hash, is found again by its name (`FontLibrary`). A file is
  kept in the app's folder as `<sha256>.<ext>`, its facts in `fonts.json`.
- **A font file can arrive before its record** — CloudKit hands it while the record is read — and
  waits under its hash until the record comes; one whose record came without it, from a read of the
  whole zone, is fetched by its record once per run (§6). A file that is not the bytes its hash
  names is not kept.
- **A theme's record keeps its file in `themeFile`**, not `file`: the read of the whole zone leaves
  out the field named `file`, a font's asset, and lists every other field there is
  (`SyncedItem.readKeys`, which a test holds against every kind of record).
- **The looks merge in the ledger** (Sync's `SyncLedger`): a record of the looks against this
  device's changed copy is merged field by field, the merge taken here and sent back when it differs
  from iCloud's. The looks are never removed; a record removed by hand is written again.
- **The themes' sources** (`scripts/make-themes.py`, every source pinned by commit and SHA-256):
  Tokyo Night's from folke's Ghostty files, whose bright colours 9–14 are lighter than his iTerm
  files' (§4.2's rule, the Ghostty port first); Solarized's from its official Xresources, with the
  selection and cursor text of its iTerm files mapped to their colours' sRGB values — not the
  calibrated numbers, and not the selection colours the code had before; Gruvbox's read from
  `colors/gruvbox.vim`, which gives the README's palette; a cursor's text colour wherever a theme's
  source defines one. Dracula's licence reads "Copyright (c) 2023 Dracula Theme".
- **Green and Amber Phosphor** (§4.4): backgrounds `#0a100b` and `#110c04`, full brightness
  `#33ff66` and `#ffb000`; each colour at the brightness a monochrome screen gave it by its luma,
  the bright ones a step above; text at 0.85 of full (10.4:1 and 7.8:1), the cursor at full, the
  selection at a quarter. The script fails if the text falls under 4.5:1.
- **Under Minimum Contrast's 1.5:1, as bundled** (§5): colour 0 of most dark themes (their black is
  near their background), 15 or 7 and 15 of most light ones, 0 and 8 of Solarized Dark, One Dark and
  Tomorrow Night; no theme's foreground. `TerminalThemeTests` holds the list. Minimum Contrast
  reaches its ratio after rounding to whole 8-bit channels, stepping on where rounding fell short.
- **A glyph set's notice is per licence** (§8): the symbols font's sets share one licence file, so
  the Licences screen groups them by the licence each carries. The libraries' notices are
  `Libraries.json` (`scripts/make-notices.py`): the Go modules linked into SDCore and the keeper,
  the Go runtime, and the Swift packages pinned. Sparkle is not linked yet (01-DESIGN.md §8.2): its
  notice comes with it.
- **About** is a pane of Settings of its own: the version, and the Licences inline on the Mac, a
  page on the iPad and iPhone.
- **Hack's extra glyphs are not Bitstream Vera's** (checked 2026-11-02): the symbols font takes
  them (U+276C–2771) under Hack's MIT part, and none of the six is in Bitstream Vera 1.10, Hack's
  other source, whose ten faces map 256 characters each (GNOME's `ttf-bitstream-vera-1.10.tar.bz2`,
  SHA-256 `db5b27df…d178dc`, read with fontTools). They came after it, in DejaVu, whose changes are
  public domain, or in Hack itself, MIT: both on the list (§8).
