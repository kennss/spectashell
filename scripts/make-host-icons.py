#!/usr/bin/env python3
# make-host-icons.py
# Author: Kennt Kim
# Created: 2026-10-25 · Last updated: 2026-10-30
#
# Purpose: writes the asset catalog client/sdTerm/Shared/HostIcons.xcassets (Docs/design/04-APP.md
# §1): the host kinds' icons, drawn here, one template image set per HostKind named
# `kind.<raw value>`, which HostTile and the Mac's tab titles tint with the tile's colour; and the
# operating systems' logos, one per name SDCore's probe gives (`os.<name>`: "ubuntu", "synology",
# "macos"…), each with its brand's colour (`os.<name>.fill`) and the colour its logo is drawn in on
# it (`os.<name>.mark`, white or black, whichever reads on the fill), for a host tile's badge; and
# the clouds' logos (`provider.<CloudProvider raw value>`, with `.fill` and `.mark` the same way),
# for a cloud's group (06-SYNC.md §2).
#
# Usage: scripts/make-host-icons.py   (rewrites the catalog; commit what it writes)
#
# Notes:
# - Drawn for sdTerm on 2026-10-25, original pictures of the things, not of any brand's logo: no
#   Apple logo (App Store guideline 5.2.5), Tux, Docker whale, Raspberry Pi logo or Windows flag.
# - Each is 24 x 24 with 2 points kept clear at its edges, lines 1.75 wide with round caps and
#   joins, in currentColor; every element carries its own attributes, since some SVG readers do not
#   inherit them. Only path, rect, circle and polyline, which CoreSVG (the asset catalog's) draws as
#   browsers do.
# - The kinds' colours are HostKind.colour in HostBook.swift, chosen with these icons.
# - The logos are Simple Icons' (simple-icons 13.21.0, CC0 1.0, https://simpleicons.org), kept in
#   client/Icon/OS/ as they came: `curl -o client/Icon/OS/<slug>.svg
#   https://unpkg.com/simple-icons@13.21.0/icons/<slug>.svg`. Their brand colours are Simple Icons'
#   too (OS below). CC0 frees the drawings, not the marks: each stays its owner's trademark, shown
#   only to say which system a host runs (Kennt asked for them, 2026-10-25, as Termius shows them).

import json
import pathlib
import re
import shutil

ROOT = pathlib.Path(__file__).resolve().parent.parent
CATALOG = ROOT / "client/sdTerm/Shared/HostIcons.xcassets"
LOGOS = ROOT / "client/Icon/OS"
PROVIDER_LOGOS = ROOT / "client/Icon/Providers"

# Each cloud (HostBook's CloudProvider) with its Simple Icons logo (in client/Icon/Providers/, fetched
# as the systems' are) and that logo's brand colour.
PROVIDERS = {
    "digitalOcean": ("digitalocean", "0080FF"),
    "aws": ("amazonwebservices", "232F3E"),
}

# Each name SDCore's probe gives (/etc/os-release's ID, or a NAS or hypervisor system's own) with its
# Simple Icons logo and that logo's brand colour. Names not here show no badge: Synology's and QNAP's
# logos are their names written out, which a badge cannot show (their NAS kind icon says enough).
OS = {
    "macos": ("apple", "000000"),
    "ubuntu": ("ubuntu", "E95420"),
    "debian": ("debian", "A81D33"),
    "raspbian": ("raspberrypi", "A22846"),
    "fedora": ("fedora", "51A2DA"),
    "arch": ("archlinux", "1793D1"),
    "alpine": ("alpinelinux", "0D597F"),
    "centos": ("centos", "262577"),
    "rocky": ("rockylinux", "10B981"),
    "almalinux": ("almalinux", "000000"),
    "rhel": ("redhat", "EE0000"),
    "opensuse": ("opensuse", "73BA25"),
    "opensuse-leap": ("opensuse", "73BA25"),
    "opensuse-tumbleweed": ("opensuse", "73BA25"),
    "sles": ("opensuse", "73BA25"),
    "linuxmint": ("linuxmint", "86BE43"),
    "pop": ("popos", "48B9C7"),
    "manjaro": ("manjaro", "35BF5C"),
    "kali": ("kalilinux", "557C94"),
    "nixos": ("nixos", "5277C3"),
    "gentoo": ("gentoo", "54487A"),
    "void": ("voidlinux", "478061"),
    "endeavouros": ("endeavouros", "7F7FFF"),
    "zorin": ("zorin", "15A6F0"),
    "elementary": ("elementary", "64BAFF"),
    "proxmox": ("proxmox", "E57000"),
    "truenas": ("truenas", "0095D5"),
    "unraid": ("unraid", "F15A2C"),
    "openmediavault": ("openmediavault", "5DACDF"),
    "openwrt": ("openwrt", "00B5E2"),
    "freebsd": ("freebsd", "AB2B28"),
    "linux": ("linux", "FCC624"),
}

S = 'fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round"'
DOT = 'fill="currentColor" stroke="none"'
def path(d): return f'<path d="{d}" {S}/>'
def rect(x, y, w, h, rx): return f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" {S}/>'
def circle(cx, cy, r): return f'<circle cx="{cx}" cy="{cy}" r="{r}" {S}/>'
def dot(cx, cy, r=1.1): return f'<circle cx="{cx}" cy="{cy}" r="{r}" {DOT}/>'
def poly(pts): return f'<polyline points="{pts}" {S}/>'

ICONS = {
    # A laptop: a notch-less screen over a wider base.
    "macOS": [rect(4, 4.75, 16, 11.25, 2), path("M3 18.75H21")],
    # A rack server: two wide units, each with a status light and a vent line.
    "linux": [rect(3, 3.75, 18, 7, 2), rect(3, 13.25, 18, 7, 2),
              dot(7, 7.25), dot(7, 16.75), path("M12 7.25H17"), path("M12 16.75H17")],
    # A graphics card: a fan, cooling fins, and the edge connector below.
    "gpu": [rect(3, 4.5, 18, 11.5, 2), circle(9, 10.25, 3.25), dot(9, 10.25, 1),
            path("M15.25 7.75V12.75"), path("M18 7.75V12.75"), path("M6.5 16V19.5H13.5V16")],
    # A storage box standing up: three tall drive bays, a light under each.
    "nas": [rect(4, 3, 16, 18, 2.5), path("M9.33 6.5V14.5"), path("M14.67 6.5V14.5"),
            dot(6.67, 17.5, 1), dot(12, 17.5, 1), dot(17.33, 17.5, 1)],
    # A router: a low box with lights and two antennas.
    "router": [rect(3, 12, 18, 7.5, 2), path("M7.5 12L6 4.5"), path("M16.5 12L18 4.5"),
               dot(7.5, 15.75), dot(11, 15.75), path("M14.5 15.75H17")],
    # A container: a cube, its three faces drawn.
    "container": [path("M12 3L19.75 7.5V16.5L12 21L4.25 16.5V7.5Z"), path("M4.25 7.5L12 12L19.75 7.5"), path("M12 12V21")],
    # A small board computer: the board, its GPIO pins standing up from one edge, and the chip.
    "raspberryPi": [rect(3, 7, 18, 12, 2), path("M7.5 7V4.5M10.5 7V4.5M13.5 7V4.5M16.5 7V4.5"),
                    rect(8.5, 10.75, 7, 4.75, 1)],
    # A database: the stacked cylinder.
    "database": [path("M5 6.25A7 2.75 0 1 0 19 6.25A7 2.75 0 1 0 5 6.25Z"),
                 path("M5 6.25V17.75A7 2.75 0 0 0 19 17.75V6.25"), path("M5 12A7 2.75 0 0 0 19 12")],
    # A cloud.
    "cloud": [path("M7 18.75A3.9 3.9 0 0 1 5.84 11.13A5.4 5.4 0 1 1 16.6 10.46A4.15 4.15 0 1 1 16.9 18.75Z")],
    # A PC: a monitor on a stand, its taskbar along the bottom of the screen.
    "windows": [rect(3, 3.5, 18, 13, 2), path("M3 12.75H21"), path("M12 16.5V20.25"), path("M8.5 20.25H15.5")],
    # Unknown: a shell prompt.
    "other": [poly("4.5,5.75 10.75,12 4.5,18.25"), path("M13 18.25H19.5")],
}



ARGS = {"M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "S": 4, "Q": 4, "T": 2, "A": 7, "Z": 0}
NUMBER = re.compile(r"[-+]?(?:\d+\.?\d*|\.\d+)(?:[eE][-+]?\d+)?")


def spelled_out(d):
    """Path data with every number apart: Simple Icons writes an arc's two flags run together with what follows
    ("a1 1 0 011 1"), which SVG allows and CoreSVG misreads ("A/a command was given the wrong number of floats")."""
    out, i, command = [], 0, None
    while i < len(d):
        c = d[i]
        if c in " ,\t\n":
            i += 1
            continue
        if c.upper() in ARGS:
            command = c
            out.append(c)
            i += 1
            continue
        for n in range(ARGS[command.upper()]):
            while d[i] in " ,\t\n":
                i += 1
            if command.upper() == "A" and n in (3, 4):
                out.append(d[i])  # a flag: one digit, 0 or 1
                i += 1
            else:
                number = NUMBER.match(d, i)
                out.append(number.group())
                i = number.end()
        if command == "m":
            command = "l"  # numbers after a moveto's first pair are linetos
        elif command == "M":
            command = "L"
    return " ".join(out)


def logo(svg):
    """A Simple Icons logo with its paths' data spelled out."""
    return re.sub(r'd="([^"]*)"', lambda m: f'd="{spelled_out(m.group(1))}"', svg)


def colour_set(folder, hex):
    """A colour set of one sRGB colour, the same in light and dark."""
    folder.mkdir()
    r, g, b = (int(hex[i:i + 2], 16) / 255 for i in (0, 2, 4))
    components = {"alpha": "1.000", "red": f"{r:.3f}", "green": f"{g:.3f}", "blue": f"{b:.3f}"}
    contents = {"colors": [{"color": {"color-space": "srgb", "components": components}, "idiom": "universal"}],
                "info": {"author": "xcode", "version": 1}}
    (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


def luminance(hex):
    """WCAG relative luminance."""
    def channel(c):
        c = c / 255
        return c / 12.92 if c <= 0.03928 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (channel(int(hex[i:i + 2], 16)) for i in (0, 2, 4))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def mark(fill):
    """White or black, whichever contrasts more with fill."""
    l = luminance(fill)
    return "FFFFFF" if (1.05 / (l + 0.05)) >= ((l + 0.05) / 0.05) else "000000"


def image_set(name, filename, svg):
    folder = CATALOG / f"{name}.imageset"
    folder.mkdir()
    (folder / filename).write_text(svg)
    contents = {
        "images": [{"filename": filename, "idiom": "universal"}],
        "info": {"author": "xcode", "version": 1},
        "properties": {"preserves-vector-representation": True, "template-rendering-intent": "template"},
    }
    (folder / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n")


def main():
    if CATALOG.exists():
        shutil.rmtree(CATALOG)
    CATALOG.mkdir(parents=True)
    (CATALOG / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
    for name, (slug, fill) in OS.items():
        image_set(f"os.{name}", f"{slug}.svg", logo((LOGOS / f"{slug}.svg").read_text()))
        colour_set(CATALOG / f"os.{name}.fill.colorset", fill)
        colour_set(CATALOG / f"os.{name}.mark.colorset", mark(fill))
    for name, (slug, fill) in PROVIDERS.items():
        image_set(f"provider.{name}", f"{slug}.svg", logo((PROVIDER_LOGOS / f"{slug}.svg").read_text()))
        colour_set(CATALOG / f"provider.{name}.fill.colorset", fill)
        colour_set(CATALOG / f"provider.{name}.mark.colorset", mark(fill))
    for kind, elements in ICONS.items():
        body = "\n  ".join(elements)
        svg = f'<svg xmlns="http://www.w3.org/2000/svg" width="24" height="24" viewBox="0 0 24 24">\n  {body}\n</svg>\n'
        image_set(f"kind.{kind}", f"{kind}.svg", svg)
    print(f"make-host-icons.py: wrote {len(ICONS)} icons, {len(OS)} logos and {len(PROVIDERS)} clouds' logos "
          f"to {CATALOG.relative_to(ROOT)}")


if __name__ == "__main__":
    main()
