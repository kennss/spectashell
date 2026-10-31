#!/usr/bin/env python3
# make-themes.py
# Author: Kennt Kim
# Created: 2026-10-31 · Last updated: 2026-10-31
#
# Purpose: makes the terminal's bundled colour themes (Docs/design/09-LOOKS.md §4.2, §4.4) and the
# manifest of every bundled font, glyph set and theme with its licence (09-LOOKS.md §8). It writes
#   client/TerminalKit/Sources/TerminalKit/Resources/Themes/<id>.json          (one per theme, §4.1)
#   client/TerminalKit/Sources/TerminalKit/Resources/Themes/Licences/<Family>.txt
#   client/TerminalKit/Sources/TerminalKit/Resources/Licences/manifest.json
# from each theme's own port, pinned to a commit, and from SpectaShell's own themes below.
#
# Usage: scripts/make-themes.py [cache folder]   (default ~/Library/Caches/spectashell-themes;
# commit what it writes)
#
# Notes:
# - Every download is pinned by a commit in its URL and by its SHA-256 (SOURCES); a mismatch stops
#   the run. Nothing downloaded is committed. The output is deterministic: a rerun gives the same
#   bytes, so a changed file in a diff is a changed theme.
# - Colours are written lowercase "#rrggbb". A "#rrggbbaa" colour (Night Owl's and Ayu's selection)
#   is blended over the theme's background here, once (§4.1). A role the source does not define is
#   null, never invented: a missing cursor, cursor text or selection colour has its meaning in §4.1.
# - Where a theme has a Ghostty port, it is read (§4.2: where two official ports disagree, Ghostty's
#   is taken); Tokyo Night's own Ghostty file is taken over its iTerm file, whose brights differ.
# - Calibrated colours are never read as sRGB (§4.2). Solarized's official iTerm files are
#   calibrated, so only their roles are read from them — which of the 16 colours is the selection,
#   the cursor's text — and each role is given the canonical sRGB value of that colour from the
#   official Xresources file. Tomorrow's iTerm files name no colour space, but their components are
#   exactly the theme's published hex (background #1d1f21), so they are read as sRGB (TRUSTED_SRGB).
# - Vim colour schemes (Gruvbox, Everforest) are evaluated for their defaults: the palette, the
#   terminal colours the scheme sets for Vim's own terminal, Normal's colours; a cursor or a
#   selection the scheme draws in reverse video is null. The lines read are matched exactly, so an
#   upstream change fails here rather than being misread.
# - VS Code themes (Night Owl, Ayu) are read with VS Code's own fallbacks: terminal.background, else
#   panel.background; terminal.foreground, else editor.foreground (VS Code's default would be its
#   own grey, not the theme's); terminalCursor.foreground, else editorCursor.foreground;
#   terminalCursor.background is the cursor's text; terminal.selectionBackground, else
#   editor.selectionBackground.
# - SpectaShell's own themes: Basic Light, Basic Dark and CDE are the values TerminalTheme.swift had
#   on 2026-10-31; Green and Amber Phosphor are designed here (§4.4): one hue at 16 levels on
#   near-black, each ANSI colour at the level a monochrome monitor would show it, by its luma, so a
#   program's colours read brighter and dimmer. Their normal foreground is checked to reach 4.5:1.
# - The manifest's fonts are those of scripts/fetch-fonts.py (its FILES table, read from it, so their
#   hashes have one source), D2Coding (NAVER's VER1.4.0 release, its hash below) and the symbols font
#   of scripts/make-symbols-font.py, with its glyph sets as "glyphs" entries (§3.7; Codicons are not
#   in it). Every copyright line the manifest names is checked to appear in its licence file.
#   scripts/check-licences.py checks the manifest against the files.

import hashlib
import importlib.util
import json
import plistlib
import re
import sys
import unicodedata
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "client/TerminalKit/Sources/TerminalKit/Resources"
THEMES = RESOURCES / "Themes"
THEME_LICENCES = THEMES / "Licences"
MANIFEST = RESOURCES / "Licences/manifest.json"
CONVERTED = "2026-10-31"
DEFAULT_CACHE = Path.home() / "Library/Caches/spectashell-themes"

# Each repository's commit, resolved once on 2026-10-31 (git ls-remote … HEAD).
COMMITS = {
    "dracula/ghostty": "b0e64590232331d9837c82cc1c5138e11ea39f76",
    "catppuccin/ghostty": "b0b03ccee7ae8f16b13bd4fdfe267616defdb2b7",
    "rose-pine/ghostty": "d8b4ec06e0cde80fb2bfbf59021ff0a332c77388",
    "rebelot/kanagawa.nvim": "bb85e4bfc8d89b0e62c8fa53ccdd13d12e2f77b3",
    "folke/tokyonight.nvim": "cdc07ac78467a233fd62c493de29a17e0cf2b2b6",
    "tokyo-night/tokyo-night-vscode-theme": "7c0f11eaef322f293621ca7befe462214b7ea468",
    "joshdick/onedark.vim": "47bec7a6196a843dad195d2666c3ac84c6e80c78",
    "atom/one-dark-syntax": "9c96f4454362267ac45322063e193ccf9d2debb1",
    "chriskempson/tomorrow-theme": "ccf6666d888198d341b26b3a99d0bc96500ad503",
    "nordtheme/alacritty": "9949642f3903e8fcb62bfc03f09410e3d78440c2",
    "projekt0n/github-theme-contrib": "a1c07099528be70b6273b13e2a19d5d2c3ce4661",
    "primer/github-vscode-theme": "cd78e5e4e7bcf132a6f428ae0f32264bb1b729cf",
    "altercation/solarized": "62f656a02f93c5190a8753159e34b385588d5ff3",
    "morhetz/gruvbox": "ef8864bb42bf244f0295d1c5a403b27e3d139695",
    "sainnhe/everforest": "85a86eb62409e3ec88713bff3d1b9d7374e112e4",
    "sdras/night-owl-vscode-theme": "cc291eba7976b20d7c66bde6883c27b902196b07",
    "ayu-theme/vscode-ayu": "7f438df22446f02e79cdfc2f3771b0b273f34654",
    "ayu-theme/ayu-colors": "d461f02983546636bc6e1e0c48190fdb74036426",
}

# Every input: (repository, path in it) -> SHA-256 of the file at the pinned commit.
SOURCES = {
    ("dracula/ghostty", "dracula"): "edc3e75c13daaeb3fa3ec837800a5172564cc091a125ac7a3d7c2941424a1be5",
    ("dracula/ghostty", "LICENSE"): "2d58b85d277b33f4866b1c3d11e0f43c72e0767ac4bfd70effb24ceda98abe69",
    ("catppuccin/ghostty", "themes/catppuccin-latte.conf"): "4be5760d759a90f007a70ca1819ae09ab1db0c849c462f3f3b44590f5110aef5",
    ("catppuccin/ghostty", "themes/catppuccin-frappe.conf"): "fb090c112aaac0cc07b456c88771ca7c53aae56adcd5b162da898def18f86574",
    ("catppuccin/ghostty", "themes/catppuccin-macchiato.conf"): "b3c8cfbd5dc87250f69da03c52df66730c8f01e6983de05695993712d86c1421",
    ("catppuccin/ghostty", "themes/catppuccin-mocha.conf"): "fcdc0f045f68d7a8797ff5f1d3a76788bc17dd53b467c05b7bd65bd14a01331e",
    ("catppuccin/ghostty", "LICENSE"): "814096d2c34cc216c624738a49356f32b7237733b4f7edb0685f4e50ef5074ba",
    ("rose-pine/ghostty", "dist/rose-pine"): "23075d6407b3e9f0dd2a7f9d67555deedc2e31805ddde34a03d6a66725f86197",
    ("rose-pine/ghostty", "dist/rose-pine-moon"): "09969baac980a7e1bbaed18b681aee0cb8063579ebced9e330ccc4ae5ee04419",
    ("rose-pine/ghostty", "dist/rose-pine-dawn"): "4b9d68bc9f5ed906c0aa723b380317841bd1953d22146423689174cfe7f032bf",
    ("rose-pine/ghostty", "LICENSE"): "b2ec9e48689252be5807d35d80689bbc40481c54d1f228c94dde8ffad1bdc824",
    ("rebelot/kanagawa.nvim", "extras/ghostty/kanagawa-wave"): "f52da716fc190df8929184b9d545dab0d464036f7d0f189d5327f915a7174708",
    ("rebelot/kanagawa.nvim", "extras/ghostty/kanagawa-dragon"): "85d55962236a061b06fa8ca58490288563f25c1e006b86c11c6ab461cf584db8",
    ("rebelot/kanagawa.nvim", "extras/ghostty/kanagawa-lotus"): "522d21eabb45e6fc9a04463ce2ae6b7908f3107f627b8c2f53a055fb722b0d47",
    ("rebelot/kanagawa.nvim", "LICENSE"): "dfce81e2e5bf5b5b1b440269abc551ddf96a673be9fdf64f082d5802787a4b04",
    ("folke/tokyonight.nvim", "extras/ghostty/tokyonight_night"): "24ba9d48aa598db047005d3c3cd12ff6ea12bc87a539bdc5c3a84f404652a696",
    ("folke/tokyonight.nvim", "extras/ghostty/tokyonight_storm"): "0573784079bae89ffa0f20b5dc36882ae8edd46eea0c13e1f733f6769f03c173",
    ("folke/tokyonight.nvim", "extras/ghostty/tokyonight_moon"): "1e1b774c34aecfc662d42b5fa2b351a7076671c0bbda469b9bc808e2695559bf",
    ("folke/tokyonight.nvim", "extras/ghostty/tokyonight_day"): "299cbfbe4442e5ee4ff868862b3d55af85fcc85a0f4ca350365a98834b956083",
    ("folke/tokyonight.nvim", "LICENSE"): "c71d239df91726fc519c6eb72d318ec65820627232b2f796219e87dcf35d0ab4",
    ("tokyo-night/tokyo-night-vscode-theme", "LICENSE.txt"): "e3f5d0d772cda0f4f67405696f15a0f335460a2b3944eff40f00675aadacb31b",
    ("joshdick/onedark.vim", "term/One Dark.itermcolors"): "bc0b79f15d198834dadf23464fc3acec215dbdb51dee87b8083227cb943ab384",
    ("joshdick/onedark.vim", "LICENSE"): "ae99c6b8673c66c951b5a90d0b18e92714c18681c534fcd7cd635784c46c59a5",
    ("atom/one-dark-syntax", "LICENSE.md"): "e1bd6bab503e4d7990504df1e646f6e7465a9096648304335e4c0b55c88f1f54",
    ("chriskempson/tomorrow-theme", "iTerm2/Tomorrow Night.itermcolors"): "97a045c26bea957051e5c2f1ea10fe6fdae01a7e740d556f3ad2361b6326057c",
    ("chriskempson/tomorrow-theme", "iTerm2/Tomorrow.itermcolors"): "f03b979dcd583d0bb9924cd19bc440292f852550a9ab93f744361d268de7215f",
    ("chriskempson/tomorrow-theme", "LICENSE.md"): "a9773fd575f48ea3648b54eeaf09d1512a9f0c7c20d284dc3f8295bd92123bf9",
    ("nordtheme/alacritty", "src/nord.yaml"): "7a26913d28f4c9b038cce7f92eb4dbbd45f1df708bd684f80d929fc44f0bf8e9",
    ("nordtheme/alacritty", "license"): "25ac8188d670bd2ad2ce2f4f55ab88573010ee9f7a4502543cb1eea1e2274f8a",
    ("projekt0n/github-theme-contrib", "themes/alacritty/github_dark_default.yml"): "a85ec71fffd6164cc5bead69af2e098abdacda0d430a5098c1d03c2aa870e3e8",
    ("projekt0n/github-theme-contrib", "themes/alacritty/github_light_default.yml"): "8625604b22a4901d83d2c72898d16eae343e52d62b4be778f23c7da3ec02087c",
    ("projekt0n/github-theme-contrib", "LICENSE"): "f9ed4263a317570af83e162e90dc76913013f5db227f8ac2df3fa15a0111d405",
    ("primer/github-vscode-theme", "LICENSE"): "e2c871bb6effe9f6ec8d94d6596db33c4bfe4dd94969a6a9a2fb0473ebe6442e",
    ("altercation/solarized", "xresources/solarized"): "e08a83d94acc1380d497f6770c22752c9e419b2ac9de81ebf7fb9d0a006b7987",
    ("altercation/solarized", "iterm2-colors-solarized/Solarized Dark.itermcolors"): "b17fd6ccd78663088e3c396a3cdc894e41e2db5acad2f51f6c6114506c33fb2c",
    ("altercation/solarized", "iterm2-colors-solarized/Solarized Light.itermcolors"): "8c6875470be3038f96ceacd89c2ba60f02b0395595d93556547b0707f91ddfc2",
    ("altercation/solarized", "LICENSE"): "494aefdabf86acce06bd63001ad8aedad4ee38da23509d3f917d95aa3368b9a6",
    ("morhetz/gruvbox", "colors/gruvbox.vim"): "55116926ba2b625837d9ae89349a5688d60d0b32acdbd8887e1c0d225f079c3d",
    ("morhetz/gruvbox", "README.md"): "6e6575904dc53bdfc5745ec3edcf019b3e44b43b9a96570d59a33465ed2b954c",
    ("morhetz/gruvbox", "package.json"): "394c454f753fd4d1dbfe20248bdc56aeb1e9edd9866f6f5e7b786de4b1b2b958",
    ("sainnhe/everforest", "colors/everforest.vim"): "77c27d92c190b9dcf875e7dc8e9d514fa12418ab3c88aebf90f05f31fba61e5d",
    ("sainnhe/everforest", "autoload/everforest.vim"): "4ddab3c8d96e29310a21441a797e69a2c520ec074db9c20a7eaea866d8b5a8c4",
    ("sainnhe/everforest", "LICENSE"): "6504b9e62794cb58b61c90ea5fe598274086119f2126b8d8245708b2bfcc0e36",
    ("sdras/night-owl-vscode-theme", "themes/Night Owl-color-theme.json"): "5f7a6aebcb28e803f30b54dc4d401a8c5f9ca42d83a31d1fadcb2494fe1dc78b",
    ("sdras/night-owl-vscode-theme", "themes/Night Owl-Light-color-theme.json"): "366bafde28045d2e6f0287ac2ff9b35e5d056ae61865af762cc5bd9565476360",
    ("sdras/night-owl-vscode-theme", "LICENSE.md"): "7167d2a386e197ad4bf85f9bc60653ddce195bfc1243733dc92975e77dc94968",
    ("ayu-theme/vscode-ayu", "ayu-dark.json"): "8782e9876207553f84cdfe2f5bd2b625561b72b6b03f0bb747eac2ecee3648ca",
    ("ayu-theme/vscode-ayu", "ayu-mirage.json"): "e08c742afbbeb686d9447caa16d95e4897cedf2591b554eed74778d9d4087b5e",
    ("ayu-theme/vscode-ayu", "ayu-light.json"): "3d748e7a3666978e34fbab2830ce3c311da24a8b38d7a955fe833ca1d536f646",
    ("ayu-theme/vscode-ayu", "LICENSE"): "b2c797d3cd2f1c96c609ec99485f08a5ac1dfdec80c9cffdec11d35feb37ab52",
    ("ayu-theme/ayu-colors", "license"): "0e516038e9348d278dd886a2f07826b78e851f6e5f002c62096529d508c55be1",
}

# iTerm files that name no colour space but whose components are the theme's published sRGB hex.
TRUSTED_SRGB = {("chriskempson/tomorrow-theme", "iTerm2/Tomorrow Night.itermcolors"),
                ("chriskempson/tomorrow-theme", "iTerm2/Tomorrow.itermcolors")}

# Licence texts' parts: (repository, path, heading or None). A heading introduces a part when a
# theme came through a port and both notices are shown (§4.2).
LICENCES = {
    "Solarized": {"spdx": "MIT", "parts": [("altercation/solarized", "LICENSE", None)]},
    "Dracula": {"spdx": "MIT", "parts": [("dracula/ghostty", "LICENSE", None)]},
    "Catppuccin": {"spdx": "MIT", "parts": [("catppuccin/ghostty", "LICENSE", None)]},
    "TokyoNight": {"spdx": "Apache-2.0", "parts": [
        ("folke/tokyonight.nvim", "LICENSE",
         "Tokyo Night's terminal colours, from folke/tokyonight.nvim (https://github.com/folke/tokyonight.nvim),\n"
         "by Folke Lemaitre, licensed under the Apache License, Version 2.0. The files were changed:\n"
         f"converted to SpectaShell's theme format on {CONVERTED}."),
        ("tokyo-night/tokyo-night-vscode-theme", "LICENSE.txt",
         "Tokyo Night's original, the Visual Studio Code theme by Enkia\n"
         "(https://github.com/tokyo-night/tokyo-night-vscode-theme):")]},
    "Nord": {"spdx": "MIT", "parts": [("nordtheme/alacritty", "license", None)]},
    "OneDark": {"spdx": "MIT", "parts": [
        ("joshdick/onedark.vim", "LICENSE", "One Dark's terminal colours, from joshdick/onedark.vim:"),
        ("atom/one-dark-syntax", "LICENSE.md", "One Dark's original, Atom's One Dark syntax theme:")]},
    "RosePine": {"spdx": "MIT", "parts": [("rose-pine/ghostty", "LICENSE", None)]},
    "Kanagawa": {"spdx": "MIT", "parts": [("rebelot/kanagawa.nvim", "LICENSE", None)]},
    "Everforest": {"spdx": "MIT", "parts": [("sainnhe/everforest", "LICENSE", None)]},
    "NightOwl": {"spdx": "MIT", "parts": [("sdras/night-owl-vscode-theme", "LICENSE.md", None)]},
    "Ayu": {"spdx": "MIT", "parts": [
        ("ayu-theme/vscode-ayu", "LICENSE", "Ayu's Visual Studio Code theme, ayu-theme/vscode-ayu:"),
        ("ayu-theme/ayu-colors", "license", "Ayu's colours, ayu-theme/ayu-colors:")]},
    "Tomorrow": {"spdx": "MIT", "parts": [("chriskempson/tomorrow-theme", "LICENSE.md", None)]},
    "GitHub": {"spdx": "MIT", "parts": [
        ("projekt0n/github-theme-contrib", "LICENSE",
         "GitHub Theme's terminal colours, from projekt0n/github-theme-contrib (not affiliated with GitHub):"),
        ("primer/github-vscode-theme", "LICENSE", "Their original, Primer's GitHub theme for Visual Studio Code:")]},
    # Gruvbox has no licence file: its README declares "License: MIT/X11" (checked below) and its
    # package.json names its author. The MIT text with that author is written (§4.2).
    "Gruvbox": {"spdx": "MIT", "declared": "README", "parts": []},
}

GRUVBOX_LICENCE = """\
Gruvbox (https://github.com/morhetz/gruvbox) has no licence file. This is the licence its README
declares ("License: MIT/X11"), with its author as named in its package.json.

MIT License

Copyright (c) Pavel Pertsev

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
"""

# Each family: its display name, licence file (or None, SpectaShell's own) and copyright lines,
# each of which must appear in the licence file as published.
FAMILIES = {
    "Basic": (None, []),
    "CDE": (None, []),
    "Phosphor": (None, []),
    "Solarized": ("Solarized", ["Copyright (c) 2011 Ethan Schoonover"]),
    "Dracula": ("Dracula", ["Copyright (c) 2023 Dracula Theme"]),
    "Catppuccin": ("Catppuccin", ["Copyright (c) 2021 Catppuccin"]),
    # Tokyo Night's Apache licence leaves its copyright line unfilled; none is invented.
    "Tokyo Night": ("TokyoNight", ["Copyright (c) 2018-present Enkia"]),
    "Nord": ("Nord", ["Copyright (c) 2016-present Sven Greb <development@svengreb.de> (https://www.svengreb.de)"]),
    "One Dark": ("OneDark", ["Copyright (c) 2015 Joshua Dick", "Copyright (c) 2016 GitHub Inc."]),
    "Rosé Pine": ("RosePine", ["Copyright (c) Rosé Pine"]),
    "Kanagawa": ("Kanagawa", ["Copyright (c) 2021 Tommaso Laurenzi"]),
    "Everforest": ("Everforest", ["Copyright (c) 2019 sainnhe"]),
    "Night Owl": ("NightOwl", ["Copyright (c) 2018 Sarah Drasner"]),
    "Ayu": ("Ayu", ["Copyright (c) 2016 Ike Kurghinyan", "Copyright (c) Konstantin Pschera <me@kons.ch> (kons.ch)"]),
    "Tomorrow": ("Tomorrow", ["Copyright (C) 2011 [Chris Kempson](https://github.com/chriskempson)"]),
    # As published, with the combining overline its LICENSE carries after the name.
    "GitHub": ("GitHub", ["Copyright (c) 2022 projekt0n\u0305", "Copyright (c) 2020 Primer"]),
    "Gruvbox": ("Gruvbox", ["Copyright (c) Pavel Pertsev"]),
}
OWN_COPYRIGHT = []

# SpectaShell's own themes. Basic Light, Basic Dark and CDE: TerminalTheme.swift's values on
# 2026-10-31 (light, dark, cde), which had no cursor-text or selected-text colour.
OWN = [
    {"name": "Basic Light", "family": "Basic", "appearance": "light",
     "background": "#ffffff", "foreground": "#1d1d1f", "cursor": "#1d1d1f", "selectionBackground": "#b4d7ff",
     "ansi": ["#000000", "#b21818", "#18a218", "#9a8a00", "#1e3fc8", "#a21fa2", "#0e8a96", "#b0b0b0",
              "#666666", "#e01f1f", "#22c022", "#b8a400", "#3b5cff", "#d030d0", "#15a8b8", "#d8d8d8"]},
    {"name": "Basic Dark", "family": "Basic", "appearance": "dark",
     "background": "#1e1e1e", "foreground": "#e5e5e7", "cursor": "#e5e5e7", "selectionBackground": "#3a5a8c",
     "ansi": ["#1e1e1e", "#f2564d", "#4fc94f", "#d9c24a", "#5c8df2", "#d670d6", "#45c5d6", "#c8c8c8",
              "#6e6e6e", "#ff7a70", "#76e576", "#f2de6a", "#82aaff", "#f08cf0", "#6fe2f0", "#ffffff"]},
    {"name": "CDE", "family": "CDE", "appearance": "light",
     "background": "#e3e5ec", "foreground": "#101018", "cursor": "#101018", "selectionBackground": "#a9b4d6",
     "ansi": ["#000000", "#b21818", "#18821c", "#8a7a00", "#1e3fa8", "#922092", "#0e7a86", "#a0a2aa",
              "#5b5f70", "#d02020", "#22a022", "#a89400", "#3b5ce0", "#c030c0", "#15a0b0", "#f2f3f7"]},
]

# Green and Amber Phosphor (§4.4): a VT100's green and a VT220's amber, each from its background
# (near-black, tinted by the phosphor's glow) to its full brightness.
PHOSPHORS = [
    ("Green Phosphor", "#0a100b", "#33ff66"),
    ("Amber Phosphor", "#110c04", "#ffb000"),
]
# Each ANSI colour's level, 0 the background and 1 the phosphor's full brightness: a monochrome
# monitor showed a colour signal by its luma, so blue is dimmest and yellow brightest of the normal
# six, and each bright colour a step above its normal one. Black and bright black stay above the
# background so text in them is still there, dimly.
PHOSPHOR_LEVELS = [0.22, 0.55, 0.70, 0.80, 0.45, 0.60, 0.75, 0.85,
                   0.40, 0.75, 0.90, 0.97, 0.68, 0.80, 0.93, 1.00]
PHOSPHOR_FOREGROUND = 0.85   # the normal text, as white (7)
PHOSPHOR_CURSOR = 1.00       # the bright level
PHOSPHOR_SELECTION = 0.25    # a dim level, behind unchanged text
PHOSPHOR_MIN_CONTRAST = 4.5  # WCAG AA for the normal foreground (§4.4)

# D2Coding, the font bundled since M0 (TerminalFonts.swift): NAVER's release VER1.4.0, the .ttc of
# D2Coding-Ver1.4.0-20261003.zip, whose bytes it is.
D2CODING = {
    "source": "https://github.com/naver/d2-coding-font/releases/download/VER1.4.0/D2Coding-Ver1.4.0-20261003.zip",
    "version": "1.4.0",
    "sha256": "4a87b1806605201ee63f03ab2341206fe01e95800dad34f4cfcbe08d17c77c71",
}

# The bundled text fonts (scripts/fetch-fonts.py): family -> name, version, copyright lines.
FONT_FAMILIES = {
    "JetBrainsMono": ("JetBrains Mono", "2.304",
                      ["Copyright 2020 The JetBrains Mono Project Authors (https://github.com/JetBrains/JetBrainsMono)"]),
    "FiraCode": ("Fira Code", "6.2",
                 ["Copyright (c) 2014, The Fira Code Project Authors (https://github.com/tonsky/FiraCode)"]),
    "CascadiaCode": ("Cascadia Code", "2407.24", ["Copyright (c) 2019 - Present, Microsoft Corporation, with Reserved Font Name Cascadia Code."]),
    "UDEVGothic": ("UDEV Gothic", "2.2.0",
                   ['Copyright (c) 2022 Yuko OTAWARA. with Reserved Font Name "UDEV Gothic"',
                    "Copyright 2020 The JetBrains Mono Project Authors (https://github.com/JetBrains/JetBrainsMono)",
                    "Copyright 2022 The BIZ UDGothic Project Authors (https://github.com/googlefonts/morisawa-biz-ud-mincho)"]),
    "VT323": ("VT323", "2.000", ["Copyright 2011, The VT323 Project Authors (peter.hull@oikoi.com)"]),
}

# SpectaShell Symbols (scripts/make-symbols-font.py) and the glyph sets in it (§3.7), each under
# its own licence, all texts in its LICENSES file. Codicons are left out of the font.
NF_RELEASE = "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.5.1/NerdFontsSymbolsOnly.zip"
SYMBOLS_FONT = {
    "path": "Fonts/SpectaShellSymbols.ttf", "name": "SpectaShell Symbols", "licence": "OFL-1.1",
    "copyright": ["Copyright (c) 2016, Ryan McIntyre",
                  "Copyright (c) 2023 Fonticons, Inc. (https://fontawesome.com)",
                  "Copyright (c) 2026 Fonticons, Inc. (https://fontawesome.com)"],
    "source": "scripts/make-symbols-font.py", "version": "1.000",
}
GLYPH_SETS = [
    # (slug, name, SPDX, copyright lines, source, version)
    ("font-awesome", "Font Awesome Free", "OFL-1.1",
     ["Copyright (c) 2023 Fonticons, Inc. (https://fontawesome.com)",
      "Copyright (c) 2026 Fonticons, Inc. (https://fontawesome.com)"],
     "https://github.com/FortAwesome/Font-Awesome/releases/download/6.5.1/fontawesome-free-6.5.1-desktop.zip",
     "6.5.1; 7.3.1 for U+EFCF"),
    ("nerd-fonts", "Nerd Fonts", "MIT",
     ["Copyright (c) 2014 Ryan L McIntyre", "Copyright (c) 2014, Ryan L McIntyre (https://ryanlmcintyre.com)."],
     NF_RELEASE, "3.5.1"),
    ("pomicons", "Pomicons", "OFL-1.1", ["Copyright (c) 2021, Gabriele Lana gabriele.lana@gmail.com"],
     NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("weather-icons", "Weather Icons", "OFL-1.1", [], NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("material-design-icons", "Material Design Icons", "Apache-2.0", [], NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("octicons", "Octicons", "MIT", ["Copyright (c) 2023 GitHub Inc."], NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("devicons", "Devicons", "MIT", ["Copyright (c) 2015 konpa"], NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("seti-ui", "Seti-UI", "MIT", ["Copyright (c) 2014 Jesse Weed"], NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("powerline-symbols", "Powerline Symbols", "MIT", ["Copyright 2013 Kim Silkebækken and other contributors"],
     NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("powerline-extra", "Powerline Extra Symbols", "MIT", ["Copyright (c) 2016 Ryan L McIntyre"],
     NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("iec-power-symbols", "IEC Power Symbols", "MIT", ["Copyright (c) 2013 Joe Loughry"], NF_RELEASE,
     "Nerd Fonts 3.5.1"),
    ("font-awesome-extension", "Font Awesome Extension", "MIT", ["Copyright (c) 2017 André Luiz Gava"],
     NF_RELEASE, "Nerd Fonts 3.5.1"),
    ("hack", "Hack's extra glyphs", "MIT", ["Copyright 2018 Source Foundry Authors"], NF_RELEASE,
     "Nerd Fonts 3.5.1"),
    ("font-logos", "Font Logos", "Unlicense", ["Copyright (c) 2014-2026, Lukas W"], NF_RELEASE,
     "Nerd Fonts 3.5.1"),
]
SYMBOLS_LICENCE_FILE = "Fonts/SpectaShellSymbols-LICENSES.txt"


# ---------------------------------------------------------------------------------------------
# Downloads.

def raw_url(repo: str, path: str) -> str:
    quoted = urllib.request.quote(path)
    return f"https://raw.githubusercontent.com/{repo}/{COMMITS[repo]}/{quoted}"


def tree_url(repo: str) -> str:
    return f"https://github.com/{repo}/tree/{COMMITS[repo]}"


class Inputs:
    def __init__(self, cache: Path):
        self.cache = cache

    def bytes(self, repo: str, path: str) -> bytes:
        digest = SOURCES[(repo, path)]
        file = self.cache / (repo.replace("/", "_") + "_" + path.replace("/", "_"))
        if not file.exists():
            url = raw_url(repo, path)
            print(f"  downloading {url}")
            request = urllib.request.Request(url, headers={"User-Agent": "make-themes"})
            with urllib.request.urlopen(request) as response:
                file.write_bytes(response.read())
        data = file.read_bytes()
        got = hashlib.sha256(data).hexdigest()
        if got != digest:
            sys.exit(f"make-themes: {repo}/{path} has SHA-256 {got}, pinned {digest}")
        return data

    def text(self, repo: str, path: str) -> str:
        return self.bytes(repo, path).decode("utf-8")


# ---------------------------------------------------------------------------------------------
# Colours.

def fail(message: str):
    sys.exit("make-themes: " + message)


def colour(value: str, background: str | None = None) -> str:
    """'#rrggbb', 'rrggbb' or '0xrrggbb' as '#rrggbb'; '#rrggbbaa' blended over the background."""
    v = value.strip().lower()
    v = v.removeprefix("#").removeprefix("0x")
    if not re.fullmatch(r"[0-9a-f]{6}([0-9a-f]{2})?", v):
        fail(f"not a colour: {value!r}")
    if len(v) == 8:
        if background is None:
            fail(f"{value} has an alpha but no background to blend it over")
        alpha = int(v[6:], 16) / 255
        bg = rgb(background)
        fg = [int(v[i:i + 2], 16) for i in (0, 2, 4)]
        mixed = [round(f * alpha + b * (1 - alpha)) for f, b in zip(fg, bg)]
        return "#" + "".join(f"{c:02x}" for c in mixed)
    return "#" + v


def rgb(hex_colour: str) -> list[int]:
    return [int(hex_colour[i:i + 2], 16) for i in (1, 3, 5)]


def luminance(hex_colour: str) -> float:
    """WCAG 2 relative luminance of an sRGB colour."""
    def linear(c):
        c /= 255
        return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (linear(c) for c in rgb(hex_colour))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a: str, b: str) -> float:
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def appearance(background: str) -> str:
    # §4.6: dark when white text has more contrast than black, a luminance under about 0.18.
    return "dark" if contrast(background, "#ffffff") > contrast(background, "#000000") else "light"


# ---------------------------------------------------------------------------------------------
# Readers, each returning the roles of §4.1 (colours not yet normalised where they carry alpha).

def read_ghostty(text: str) -> dict:
    roles = {"cursor": None, "cursorText": None, "selectionBackground": None, "selectionForeground": None}
    keys = {"background": "background", "foreground": "foreground", "cursor-color": "cursor",
            "cursor-text": "cursorText", "selection-background": "selectionBackground",
            "selection-foreground": "selectionForeground"}
    ansi = [None] * 16
    for line in text.splitlines():
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        key, _, value = (part.strip() for part in line.partition("="))
        if key == "palette":
            index, _, value = value.partition("=")
            ansi[int(index)] = value
        elif key in keys:
            roles[keys[key]] = value
    roles["ansi"] = ansi
    return roles


ITERM_KEYS = {"Background Color": "background", "Foreground Color": "foreground", "Cursor Color": "cursor",
              "Cursor Text Color": "cursorText", "Selection Color": "selectionBackground",
              "Selected Text Color": "selectionForeground"}


def iterm_hex(entry: dict) -> str:
    return "#" + "".join(f"{round(entry[c + ' Component'] * 255):02x}" for c in ("Red", "Green", "Blue"))


def read_iterm(data: bytes, trusted_srgb: bool) -> dict:
    plist = plistlib.loads(data)
    for key, entry in plist.items():
        space = entry.get("Color Space")
        if space != "sRGB" and not (space is None and trusted_srgb):
            fail(f"iTerm colour {key!r} is in colour space {space!r}, not sRGB")
        if entry.get("Alpha Component", 1) != 1 and (key in ITERM_KEYS or key.startswith("Ansi ")):
            fail(f"iTerm colour {key!r} has an alpha")
    roles = {role: (iterm_hex(plist[key]) if key in plist else None) for key, role in ITERM_KEYS.items()}
    roles["ansi"] = [iterm_hex(plist[f"Ansi {i} Color"]) for i in range(16)]
    return roles


def read_simple_yaml(text: str) -> dict:
    """The nested maps of scalars an Alacritty YAML theme is."""
    root: dict = {}
    stack = [(-1, root)]
    for raw in text.splitlines():
        stripped = raw.strip()
        if not stripped or stripped.startswith("#"):
            continue
        indent = len(raw) - len(raw.lstrip(" "))
        key, _, value = stripped.partition(":")
        value = value.strip()
        if value[:1] in ("'", '"'):
            value = value[1:value.index(value[0], 1)]
        else:
            value = value.split(" #")[0].strip()
        while stack[-1][0] >= indent:
            stack.pop()
        parent = stack[-1][1]
        if value == "":
            parent[key] = {}
            stack.append((indent, parent[key]))
        else:
            parent[key] = value
    return root


ALACRITTY_ORDER = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white"]


def read_alacritty(text: str) -> dict:
    c = read_simple_yaml(text)["colors"]
    def defined(v):
        # Alacritty's CellForeground and CellBackground keep the cell's own colours: no colour.
        return None if v is None or v.startswith("Cell") else v
    return {
        "background": c["primary"]["background"], "foreground": c["primary"]["foreground"],
        "cursor": defined(c.get("cursor", {}).get("cursor")),
        "cursorText": defined(c.get("cursor", {}).get("text")),
        "selectionBackground": defined(c.get("selection", {}).get("background")),
        "selectionForeground": defined(c.get("selection", {}).get("text")),
        "ansi": [c["normal"][n] for n in ALACRITTY_ORDER] + [c["bright"][n] for n in ALACRITTY_ORDER],
    }


def strip_jsonc(text: str) -> str:
    """JSON with comments and trailing commas (VS Code's theme files) as JSON."""
    out, i, n = [], 0, len(text)
    while i < n:
        ch = text[i]
        if ch == '"':
            j = i + 1
            while text[j] != '"':
                j += 2 if text[j] == "\\" else 1
            out.append(text[i:j + 1])
            i = j + 1
        elif text.startswith("//", i):
            i = text.find("\n", i)
            i = n if i < 0 else i
        elif text.startswith("/*", i):
            i = text.index("*/", i) + 2
        else:
            out.append(ch)
            i += 1
    return re.sub(r",(\s*[}\]])", r"\1", "".join(out))


VSCODE_ORDER = ["Black", "Red", "Green", "Yellow", "Blue", "Magenta", "Cyan", "White"]


def read_vscode(text: str) -> dict:
    c = {k: v for k, v in json.loads(strip_jsonc(text))["colors"].items()}
    def first(*keys):
        return next((c[k] for k in keys if k in c), None)
    return {
        "background": first("terminal.background", "panel.background"),
        "foreground": first("terminal.foreground", "editor.foreground"),
        "cursor": first("terminalCursor.foreground", "editorCursor.foreground"),
        "cursorText": first("terminalCursor.background"),
        "selectionBackground": first("terminal.selectionBackground", "editor.selectionBackground"),
        "selectionForeground": first("terminal.selectionForeground"),
        "ansi": [c[f"terminal.ansi{n}"] for n in VSCODE_ORDER] + [c[f"terminal.ansiBright{n}"] for n in VSCODE_ORDER],
    }


def read_solarized(inputs: Inputs, light: bool) -> dict:
    """Solarized: canonical sRGB values from the Xresources file, roles from the iTerm file."""
    xres = inputs.text("altercation/solarized", "xresources/solarized")
    defines = dict(re.findall(r"^#define\s+(S_\w+)\s+(#[0-9a-fA-F]{6})\s*$", xres, re.M))
    assigned = dict(re.findall(r"^\*(\w+):\s+(S_\w+)\s*$", xres, re.M))
    ansi = [defines[assigned[f"color{i}"]] for i in range(16)]
    name = "Light" if light else "Dark"
    plist = plistlib.loads(inputs.bytes("altercation/solarized", f"iterm2-colors-solarized/Solarized {name}.itermcolors"))
    # The iTerm file is calibrated: its values are not sRGB, but each role is one of its 16 ANSI
    # colours, the same 16 as the Xresources file's, index for index.
    iterm_ansi = [iterm_hex(plist[f"Ansi {i} Color"]) for i in range(16)]
    if len(set(iterm_ansi)) != 16:
        fail("Solarized's iTerm colours are not 16 distinct colours")
    def role(key):
        value = iterm_hex(plist[key])
        if value not in iterm_ansi:
            fail(f"Solarized {name}: {key} is none of its ANSI colours")
        return ansi[iterm_ansi.index(value)]
    roles = {r: role(k) for k, r in ITERM_KEYS.items()}
    if not light:
        # The Xresources file is the dark theme itself: its own roles where it has them.
        roles["background"] = defines[assigned["background"]]
        roles["foreground"] = defines[assigned["foreground"]]
        roles["cursor"] = defines[assigned["cursorColor"]]
        if roles["background"] != role("Background Color") or roles["foreground"] != role("Foreground Color"):
            fail("Solarized Dark: the Xresources and iTerm files disagree on the background or foreground")
    roles["ansi"] = ansi
    return roles


def vim_blocks(lines: list[str], start: int) -> tuple[list[str], list[str]]:
    """The top-level lines of an if/else/endif starting at lines[start], split at its else."""
    first, second, depth, current = [], [], 0, None
    for line in lines[start:]:
        s = line.strip()
        if re.match(r"if\b", s):
            depth += 1
            if depth == 1:
                current = first
                continue
        elif re.match(r"endif\b", s):
            depth -= 1
            if depth == 0:
                return first, second
        elif re.match(r"else\b", s) and depth == 1:
            current = second
            continue
        if depth == 1:
            current.append(s)
    fail("unterminated if in a Vim file")


def read_gruvbox(inputs: Inputs, light: bool) -> dict:
    vim = inputs.text("morhetz/gruvbox", "colors/gruvbox.vim")
    readme = inputs.text("morhetz/gruvbox", "README.md")
    if "[MIT/X11]" not in readme or '"license": "MIT"' not in inputs.text("morhetz/gruvbox", "package.json"):
        fail("Gruvbox's README or package.json no longer declare MIT")
    gb = dict(re.findall(r"^let s:gb\.(\w+)\s*=\s*\['(#[0-9a-f]{6})', \d+\]", vim, re.M))
    lines = vim.splitlines()
    start = next(i for i, line in enumerate(lines) if line.strip() == "if s:is_dark")
    dark, bright = vim_blocks(lines, start)
    block = bright if light else dark
    relative = dict(re.findall(r"^let s:(\w+)\s*=\s*s:gb\.(\w+)$", "\n".join(block), re.M))
    def resolve(expr: str) -> str:
        m = re.fullmatch(r"s:(gb\.)?(\w+)(\[0\])?", expr)
        return gb[m.group(2)] if m.group(1) else gb[relative[m.group(2)]]
    terminal = dict(re.findall(r"^\s*let g:terminal_color_(\d+) = (\S+)$", vim, re.M))
    if sorted(map(int, terminal)) != list(range(16)):
        fail("Gruvbox's terminal colours are not 0-15")
    normal = re.search(r"^call s:HL\('Normal', (s:\w+), (s:\w+)\)$", vim, re.M)
    # The cursor and the selection are drawn in reverse video (Visual's invert_selection is on by
    # default): no colour of their own.
    for expected in ("call s:HL('Cursor', s:none, s:none, s:inverse)",
                     "call s:HL('Visual',    s:none,  s:bg3, s:invert_selection)",
                     "let s:invert_selection = s:inverse"):
        if expected not in vim:
            fail(f"Gruvbox no longer has {expected!r}")
    return {"background": resolve(normal.group(2)), "foreground": resolve(normal.group(1)),
            "cursor": None, "cursorText": None, "selectionBackground": None, "selectionForeground": None,
            "ansi": [resolve(terminal[str(i)]) for i in range(16)]}


def read_everforest(inputs: Inputs, light: bool) -> dict:
    """Everforest's medium contrast, its default (g:everforest_background 'medium')."""
    autoload = inputs.text("sainnhe/everforest", "autoload/everforest.vim")
    colors = inputs.text("sainnhe/everforest", "colors/everforest.vim")
    if "'background': get(g:, 'everforest_background', 'medium')" not in autoload:
        fail("Everforest's default contrast is no longer medium")
    medium = autoload[autoload.index("elseif a:background ==# 'medium'"):]
    medium = medium[:medium.index("  else \"{{{")]
    palette1 = re.findall(r"let palette1 = \{(.*?)\}", medium, re.S)
    tail = autoload[autoload.index("if &background ==# 'dark' \"{{{\n    let palette2"):]
    palette2 = re.findall(r"let palette2 = \{(.*?)\}", tail, re.S)
    if len(palette1) != 2 or len(palette2) < 2:
        fail("Everforest's palettes are not where they were")
    side = 1 if light else 0
    palette = {}
    for block in (palette1[side], palette2[side]):
        palette.update(re.findall(r"'(\w+)':\s*\['(#[0-9a-f]{6})'", block))
    terminal_block = colors[colors.index("let s:terminal = {"):]
    terminal_block = terminal_block[:terminal_block.index("\\ }")]
    terminal = {}
    for name, dark_key, light_key, key in re.findall(
            r"'(\w+)':\s*(?:&background ==# 'dark' \? s:palette\.(\w+) : s:palette\.(\w+)|s:palette\.(\w+))",
            terminal_block):
        terminal[name] = palette[key or (light_key if light else dark_key)]
    order_text = colors[colors.index("let g:terminal_ansi_colors = ["):]
    order_text = order_text[:order_text.index("]]") + 2]
    order = re.findall(r"s:terminal\.(\w+)\[0\]", order_text)
    if len(order) != 16:
        fail("Everforest's terminal colours are not 16")
    for expected in ("call everforest#highlight('Normal', s:palette.fg, s:palette.bg0)",
                     "call everforest#highlight('Visual', s:palette.none, s:palette.bg_visual)",
                     "'cursor': get(g:, 'everforest_cursor', ''),"):
        if expected not in colors + autoload:
            fail(f"Everforest no longer has {expected!r}")
    # The cursor: with everforest_cursor unset, the scheme sets no Cursor colour. The selection is
    # a background behind unchanged text.
    return {"background": palette["bg0"], "foreground": palette["fg"], "cursor": None, "cursorText": None,
            "selectionBackground": palette["bg_visual"], "selectionForeground": None,
            "ansi": [terminal[n] for n in order]}


# ---------------------------------------------------------------------------------------------
# The bundled themes (§4.2): name, family, licence file, reader, source URL.

def bundled(inputs: Inputs) -> list[dict]:
    def ghostty(repo, path):
        return read_ghostty(inputs.text(repo, path)), raw_url(repo, path)
    def iterm(repo, path):
        return read_iterm(inputs.bytes(repo, path), (repo, path) in TRUSTED_SRGB), raw_url(repo, path)
    def alacritty(repo, path):
        return read_alacritty(inputs.text(repo, path)), raw_url(repo, path)
    def vscode(repo, path):
        return read_vscode(inputs.text(repo, path)), raw_url(repo, path)
    sol = "altercation/solarized"
    themes = [
        ("Solarized Dark", "Solarized", (read_solarized(inputs, False), tree_url(sol))),
        ("Solarized Light", "Solarized", (read_solarized(inputs, True), tree_url(sol))),
        ("Dracula", "Dracula", ghostty("dracula/ghostty", "dracula")),
        ("Catppuccin Latte", "Catppuccin", ghostty("catppuccin/ghostty", "themes/catppuccin-latte.conf")),
        ("Catppuccin Frappé", "Catppuccin", ghostty("catppuccin/ghostty", "themes/catppuccin-frappe.conf")),
        ("Catppuccin Macchiato", "Catppuccin", ghostty("catppuccin/ghostty", "themes/catppuccin-macchiato.conf")),
        ("Catppuccin Mocha", "Catppuccin", ghostty("catppuccin/ghostty", "themes/catppuccin-mocha.conf")),
        ("Tokyo Night", "Tokyo Night", ghostty("folke/tokyonight.nvim", "extras/ghostty/tokyonight_night")),
        ("Tokyo Night Storm", "Tokyo Night", ghostty("folke/tokyonight.nvim", "extras/ghostty/tokyonight_storm")),
        ("Tokyo Night Moon", "Tokyo Night", ghostty("folke/tokyonight.nvim", "extras/ghostty/tokyonight_moon")),
        ("Tokyo Night Day", "Tokyo Night", ghostty("folke/tokyonight.nvim", "extras/ghostty/tokyonight_day")),
        ("Nord", "Nord", alacritty("nordtheme/alacritty", "src/nord.yaml")),
        ("One Dark", "One Dark", iterm("joshdick/onedark.vim", "term/One Dark.itermcolors")),
        ("Rosé Pine", "Rosé Pine", ghostty("rose-pine/ghostty", "dist/rose-pine")),
        ("Rosé Pine Moon", "Rosé Pine", ghostty("rose-pine/ghostty", "dist/rose-pine-moon")),
        ("Rosé Pine Dawn", "Rosé Pine", ghostty("rose-pine/ghostty", "dist/rose-pine-dawn")),
        ("Kanagawa Wave", "Kanagawa", ghostty("rebelot/kanagawa.nvim", "extras/ghostty/kanagawa-wave")),
        ("Kanagawa Dragon", "Kanagawa", ghostty("rebelot/kanagawa.nvim", "extras/ghostty/kanagawa-dragon")),
        ("Kanagawa Lotus", "Kanagawa", ghostty("rebelot/kanagawa.nvim", "extras/ghostty/kanagawa-lotus")),
        ("Everforest Dark", "Everforest", (read_everforest(inputs, False), tree_url("sainnhe/everforest"))),
        ("Everforest Light", "Everforest", (read_everforest(inputs, True), tree_url("sainnhe/everforest"))),
        ("Night Owl", "Night Owl", vscode("sdras/night-owl-vscode-theme", "themes/Night Owl-color-theme.json")),
        ("Light Owl", "Night Owl", vscode("sdras/night-owl-vscode-theme", "themes/Night Owl-Light-color-theme.json")),
        ("Ayu Dark", "Ayu", vscode("ayu-theme/vscode-ayu", "ayu-dark.json")),
        ("Ayu Mirage", "Ayu", vscode("ayu-theme/vscode-ayu", "ayu-mirage.json")),
        ("Ayu Light", "Ayu", vscode("ayu-theme/vscode-ayu", "ayu-light.json")),
        ("Tomorrow Night", "Tomorrow", iterm("chriskempson/tomorrow-theme", "iTerm2/Tomorrow Night.itermcolors")),
        ("Tomorrow", "Tomorrow", iterm("chriskempson/tomorrow-theme", "iTerm2/Tomorrow.itermcolors")),
        ("GitHub Dark", "GitHub", alacritty("projekt0n/github-theme-contrib", "themes/alacritty/github_dark_default.yml")),
        ("GitHub Light", "GitHub", alacritty("projekt0n/github-theme-contrib", "themes/alacritty/github_light_default.yml")),
        ("Gruvbox Dark", "Gruvbox", (read_gruvbox(inputs, False), tree_url("morhetz/gruvbox"))),
        ("Gruvbox Light", "Gruvbox", (read_gruvbox(inputs, True), tree_url("morhetz/gruvbox"))),
    ]
    out = []
    for name, family, (roles, source) in themes:
        out.append(theme(name, family, roles, source))
    return out


def theme(name: str, family: str, roles: dict, source: str, appearance_: str | None = None) -> dict:
    background = colour(roles["background"])
    def optional(key):
        return None if roles.get(key) is None else colour(roles[key], background)
    ansi = roles["ansi"]
    if len(ansi) != 16 or any(a is None for a in ansi):
        fail(f"{name}: not 16 ANSI colours")
    t = {
        "id": theme_id(name), "name": name, "family": family,
        "appearance": appearance_ or appearance(background),
        "background": background, "foreground": colour(roles["foreground"], background),
        "cursor": optional("cursor"), "cursorText": optional("cursorText"),
        "selectionBackground": optional("selectionBackground"),
        "selectionForeground": optional("selectionForeground"),
        "ansi": [colour(a, background) for a in ansi],
        "source": source, "converted": CONVERTED,
    }
    return t


def theme_id(name: str) -> str:
    ascii_name = unicodedata.normalize("NFKD", name).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", ascii_name.lower()).strip("-")


def own_themes() -> list[dict]:
    out = []
    for t in OWN:
        roles = dict(t, cursorText=None, selectionForeground=None)
        out.append(theme(t["name"], t["family"], roles, "SpectaShell", t["appearance"]))
    for name, background, peak in PHOSPHORS:
        def level(t: float) -> str:
            return "#" + "".join(f"{round(b + t * (p - b)):02x}" for b, p in zip(rgb(background), rgb(peak)))
        roles = {"background": background, "foreground": level(PHOSPHOR_FOREGROUND),
                 "cursor": level(PHOSPHOR_CURSOR), "cursorText": None,
                 "selectionBackground": level(PHOSPHOR_SELECTION), "selectionForeground": None,
                 "ansi": [level(t) for t in PHOSPHOR_LEVELS]}
        t = theme(name, "Phosphor", roles, "SpectaShell", "dark")
        ratio = contrast(t["foreground"], t["background"])
        if ratio < PHOSPHOR_MIN_CONTRAST:
            fail(f"{name}: its foreground's contrast is {ratio:.2f}:1, under {PHOSPHOR_MIN_CONTRAST}:1")
        if appearance(t["background"]) != "dark":
            fail(f"{name}: its background is not dark")
        out.append(t)
    return out


# ---------------------------------------------------------------------------------------------
# Writing.

def json_bytes(value) -> bytes:
    return (json.dumps(value, indent=2, ensure_ascii=False) + "\n").encode("utf-8")


def write(path: Path, data: bytes):
    path.parent.mkdir(parents=True, exist_ok=True)
    if not path.exists() or path.read_bytes() != data:
        path.write_bytes(data)
        print(f"  wrote {path.relative_to(ROOT)}")


def licence_texts(inputs: Inputs) -> dict[str, str]:
    out = {}
    for file, spec in LICENCES.items():
        if file == "Gruvbox":
            out[file] = GRUVBOX_LICENCE
            continue
        parts = []
        for repo, path, heading in spec["parts"]:
            text = inputs.text(repo, path).rstrip()
            parts.append(f"{heading}\n\n{text}" if heading else text)
        separator = "\n\n" + "=" * 100 + "\n\n"
        out[file] = separator.join(parts) + "\n"
    return out


def fetch_fonts_table() -> list:
    """scripts/fetch-fonts.py's RELEASES and FILES, read from it so the hashes have one source."""
    spec = importlib.util.spec_from_file_location("fetch_fonts", ROOT / "scripts/fetch-fonts.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module.RELEASES, module.FILES


def manifest(themes: list[dict], licence_text: dict[str, str]) -> list[dict]:
    entries = []
    releases, files = fetch_fonts_table()
    for release, _member, bundled_name, digest in files:
        family = bundled_name.split("-")[0]
        name, version, copyright_ = FONT_FAMILIES[family]
        entries.append({"path": f"Fonts/{bundled_name}", "kind": "font", "name": name, "licence": "OFL-1.1",
                        "copyright": copyright_, "source": releases[release][0], "version": version,
                        "licenceFile": f"Fonts/{family}-OFL.txt", "sha256": digest})
    entries.append({"path": "Fonts/D2Coding.ttc", "kind": "font", "name": "D2Coding", "licence": "OFL-1.1",
                    "copyright": ["Copyright (c) 2015, NAVER Corporation (https://www.navercorp.com), with Reserved Font Name D2Coding.",
                                  "Copyright (c) 2015, NAVER Corporation (https://www.navercorp.com), with Reserved Font Name D2Coding-Bold."],
                    "source": D2CODING["source"], "version": D2CODING["version"],
                    "licenceFile": "Fonts/D2Coding-OFL.txt", "sha256": D2CODING["sha256"]})
    entries.append({"path": SYMBOLS_FONT["path"], "kind": "font", "name": SYMBOLS_FONT["name"],
                    "licence": SYMBOLS_FONT["licence"], "copyright": SYMBOLS_FONT["copyright"],
                    "source": SYMBOLS_FONT["source"], "version": SYMBOLS_FONT["version"],
                    "licenceFile": SYMBOLS_LICENCE_FILE})
    for slug, name, spdx, copyright_, source, version in GLYPH_SETS:
        entries.append({"path": f"{SYMBOLS_FONT['path']}#{slug}", "kind": "glyphs", "name": name, "licence": spdx,
                        "copyright": copyright_, "source": source, "version": version,
                        "licenceFile": SYMBOLS_LICENCE_FILE})
    for t in themes:
        file, copyright_ = FAMILIES[t["family"]]
        entry = {"path": f"Themes/{t['id']}.json", "kind": "theme", "name": t["name"]}
        if file is None:
            # SpectaShell's own: no licence of another's to carry.
            entry.update({"licence": "SpectaShell", "copyright": OWN_COPYRIGHT, "source": "SpectaShell",
                          "version": CONVERTED, "licenceFile": None})
        else:
            spec = LICENCES[file]
            entry["licence"] = spec["spdx"]
            if "declared" in spec:
                entry["declared"] = spec["declared"]
            commit = re.search(r"/([0-9a-f]{40})(/|$)", t["source"]).group(1)
            entry.update({"copyright": copyright_, "source": t["source"], "version": commit,
                          "licenceFile": f"Themes/Licences/{file}.txt"})
        entries.append(entry)
    # Every copyright line named must be in its licence file as published.
    for e in entries:
        if not e["licenceFile"]:
            continue
        if e["licenceFile"].startswith("Themes/Licences/"):
            text = licence_text[Path(e["licenceFile"]).stem]
        else:
            text = (RESOURCES / e["licenceFile"]).read_text(encoding="utf-8")
        flat = " ".join(text.split())
        for line in e["copyright"]:
            if " ".join(line.split()) not in flat:
                fail(f"{e['path']}: {line!r} is not in {e['licenceFile']}")
    return sorted(entries, key=lambda e: e["path"])


def main() -> None:
    cache = Path(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_CACHE
    cache.mkdir(parents=True, exist_ok=True)
    inputs = Inputs(cache)
    themes = own_themes() + bundled(inputs)
    ids = [t["id"] for t in themes]
    if len(set(ids)) != len(ids):
        fail("two themes have one id")
    texts = licence_texts(inputs)
    wanted = {f"{t['id']}.json" for t in themes}
    for stale in THEMES.glob("*.json"):
        if stale.name not in wanted:
            stale.unlink()
            print(f"  removed {stale.relative_to(ROOT)}")
    for stale in THEME_LICENCES.glob("*.txt"):
        if stale.stem not in texts:
            stale.unlink()
            print(f"  removed {stale.relative_to(ROOT)}")
    for t in themes:
        write(THEMES / f"{t['id']}.json", json_bytes(t))
    for file, text in texts.items():
        write(THEME_LICENCES / f"{file}.txt", text.encode("utf-8"))
    write(MANIFEST, json_bytes(manifest(themes, texts)))
    print(f"make-themes: {len(themes)} themes, {len(texts)} licence files, the manifest")


if __name__ == "__main__":
    main()
