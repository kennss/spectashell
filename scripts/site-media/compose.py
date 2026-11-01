#!/usr/bin/env python3
# compose.py
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-01
#
# Purpose: the website's videos as devices on a table (scripts/site-media/README.md): each recording
# put in a drawn device — a MacBook Pro, an iPad Pro in landscape, an iPhone Pro upright — at the
# screens' true sizes to each other, with their shadows, on the site's background, in a 16:9 frame.
#
# Usage: scripts/site-media/compose.py --out <video> [--mac <recording>] [--ipad <recording>]
#                                      [--iphone <recording>] [--<device>-from <s>] --seconds <s>
#
# Notes:
# - The devices are drawn here (PIL), not Apple's product images, whose use has terms of its own.
#   A device is its body, its glass's black border, its screen's rounded corners, its camera, and
#   on the iPhone its side buttons; the recording shows through the screen, its corners hidden.
# - True sizes: the MacBook Pro 14″ shows 3024×1964 at 254 pixels an inch (30.2 × 19.6 cm), the iPad
#   Pro 13″ 2752×2064 at 264 (26.5 × 19.9 cm), the iPhone 17 Pro 1206×2622 at 460 (6.7 × 14.5 cm).
#   The iPad and the iPhone together: the iPhone in front of the iPad's lower right corner. All three:
#   the MacBook behind in the middle, the iPad in front on its left, the iPhone in front on its right,
#   standing on one line.
# - The recorder writes a frame only when the screen changes: each recording is held on its last
#   frame to the seconds asked, from where it is asked to start, as a steady 30 a second.
# - --zoom START,DEVICE[,x,y,w,h] pushes in, from START seconds, on that device's screen, or the part
#   of it given as fractions of its width and height (a banner, a switch), and holds there: what is
#   too small to read at a third of a page's width is shown close. A zoomed video is drawn at twice
#   the size (K) and zoomed down to 1920 × 1080, so the close view stays sharp.
# - Together, the MacBook stands large in the middle, the iPad (drawn smaller than its true size, as
#   Kennt asked, 2026-11-01) in front of its lower left corner, the iPhone in front of its lower right.

import argparse
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

OUT_W, OUT_H = 1920, 1080
K = 1  # the drawing's scale: 2 when the video zooms
W, H = OUT_W, OUT_H
BACKGROUND = (11, 12, 14)
GLOW = (255, 184, 77)
SS = 3  # drawing is made this many times larger, then scaled down, for smooth edges

# The screens' sizes in centimetres (pixels / pixels per inch × 2.54).
MAC_CM = (3024 / 254 * 2.54, 1964 / 254 * 2.54)
IPAD_CM = (2752 / 264 * 2.54, 2064 / 264 * 2.54)
IPHONE_CM = (1206 / 460 * 2.54, 2622 / 460 * 2.54)


def rounded(draw, box, radius, fill):
    draw.rounded_rectangle([round(v) for v in box], radius=round(radius), fill=fill)


def background():
    """The site's dark, with the amber glow the Overview's hero has, low and wide."""
    image = Image.new("RGB", (W, H), BACKGROUND)
    glow = Image.new("L", (W, H), 0)
    ImageDraw.Draw(glow).ellipse([W * 0.12, H * 0.38, W * 0.88, H * 1.25], fill=60)
    glow = glow.filter(ImageFilter.GaussianBlur(160 * K))
    image.paste(Image.new("RGB", (W, H), GLOW), (0, 0), glow.point(lambda v: v * 0.35))
    return image


def device(kind, screen_w, screen_h):
    """A device's picture (RGBA) around a screen of screen_w × screen_h pixels, the screen left clear; and where the
    screen sits in it (x, y), and the picture's size. Its shadow is in the picture, below it."""
    if kind == "mac":
        return macbook(screen_w, screen_h)
    if kind == "ipad":
        bezel = screen_h * 0.052          # glass border around the screen
        rim = screen_h * 0.012            # the aluminium edge
        screen_radius = screen_h * 0.028
    else:
        bezel = screen_w * 0.034
        rim = screen_w * 0.016
        screen_radius = screen_w * 0.135
    body_w, body_h = screen_w + 2 * (bezel + rim), screen_h + 2 * (bezel + rim)
    pad = max(body_w, body_h) * 0.16      # room for the shadow
    size = (round((body_w + 2 * pad) * SS), round((body_h + 2 * pad) * SS))
    s = SS
    picture = Image.new("RGBA", size, (0, 0, 0, 0))

    # The shadow: soft, below.
    shadow = Image.new("L", size, 0)
    sd = ImageDraw.Draw(shadow)
    drop = body_h * 0.05
    rounded(sd, ((pad + body_w * 0.03) * s, (pad + drop) * s, (pad + body_w * 0.97) * s, (pad + body_h + drop) * s),
            (screen_radius + bezel + rim) * s, 190)
    shadow = shadow.filter(ImageFilter.GaussianBlur(body_h * 0.045 * s))
    picture.paste(Image.new("RGBA", size, (0, 0, 0, 255)), (0, 0), shadow)

    d = ImageDraw.Draw(picture)
    outer = (pad * s, pad * s, (pad + body_w) * s, (pad + body_h) * s)
    outer_radius = (screen_radius + bezel + rim) * s
    # The edge: a lighter line outside, the metal, then the black glass.
    rounded(d, outer, outer_radius, (74, 74, 78, 255))
    inset = s * 1.5
    rounded(d, (outer[0] + inset, outer[1] + inset, outer[2] - inset, outer[3] - inset), outer_radius - inset,
            (44, 44, 48, 255))
    glass = rim * s
    rounded(d, (outer[0] + glass, outer[1] + glass, outer[2] - glass, outer[3] - glass), outer_radius - glass,
            (6, 6, 7, 255))
    # The screen, clear.
    sx, sy = (pad + rim + bezel) * s, (pad + rim + bezel) * s
    hole = Image.new("L", size, 0)
    rounded(ImageDraw.Draw(hole), (sx, sy, sx + screen_w * s, sy + screen_h * s), screen_radius * s, 255)
    picture.putalpha(Image.composite(Image.new("L", size, 0), picture.getchannel("A"), hole))

    d = ImageDraw.Draw(picture)
    if kind == "ipad":
        # The front camera, centred on the long edge above the screen in landscape.
        cx, cy, r = (pad + body_w / 2) * s, (pad + rim + bezel / 2) * s, bezel * 0.12 * s
        d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(28, 30, 38, 255))
    else:
        # The side buttons: the action button and the volume on the left, the side button and the camera control
        # on the right, standing out of the edge.
        depth = rim * 0.9 * s
        def button(left, top, length):
            x = pad * s - depth if left else (pad + body_w) * s
            rounded(d, (x, (pad + top) * s, x + depth, (pad + top + length) * s), depth / 2, (60, 60, 64, 255))
        button(True, body_h * 0.17, body_h * 0.045)
        button(True, body_h * 0.25, body_h * 0.08)
        button(True, body_h * 0.35, body_h * 0.08)
        button(False, body_h * 0.27, body_h * 0.11)
        button(False, body_h * 0.62, body_h * 0.07)
    picture = picture.resize((round(size[0] / s), round(size[1] / s)), Image.LANCZOS)
    return picture, (round(pad + rim + bezel), round(pad + rim + bezel)), picture.size


def macbook(screen_w, screen_h):
    """A MacBook Pro, open, seen from the front: its lid (a thin black border, the notch, the aluminium edge) and its
    base below, wider, with the notch for opening it; the screen clear. As device()."""
    s = SS
    side, top, bottom = screen_w * 0.018, screen_h * 0.035, screen_h * 0.035
    rim = screen_w * 0.004
    lid_w, lid_h = screen_w + 2 * (side + rim), screen_h + top + bottom + 2 * rim
    base_w, base_h = lid_w * 1.12, screen_h * 0.045
    body_w, body_h = base_w, lid_h + base_h
    pad = body_w * 0.08
    size = (round((body_w + 2 * pad) * s), round((body_h + 2 * pad) * s))
    picture = Image.new("RGBA", size, (0, 0, 0, 0))
    lid_x = pad + (base_w - lid_w) / 2

    shadow = Image.new("L", size, 0)
    sd = ImageDraw.Draw(shadow)
    sd.ellipse(((pad - base_w * 0.02) * s, (pad + body_h - base_h * 0.8) * s, (pad + base_w * 1.02) * s,
                (pad + body_h + base_h * 1.6) * s), fill=210)
    rounded(sd, ((lid_x + lid_w * 0.04) * s, (pad + lid_h * 0.1) * s, (lid_x + lid_w * 0.96) * s,
                 (pad + lid_h) * s), lid_w * 0.02 * s, 120)
    shadow = shadow.filter(ImageFilter.GaussianBlur(body_h * 0.035 * s))
    picture.paste(Image.new("RGBA", size, (0, 0, 0, 255)), (0, 0), shadow)

    d = ImageDraw.Draw(picture)
    corner = screen_h * 0.03
    lid = (lid_x * s, pad * s, (lid_x + lid_w) * s, (pad + lid_h) * s)
    rounded(d, lid, corner * s, (78, 79, 84, 255))
    edge = rim * s
    rounded(d, (lid[0] + edge, lid[1] + edge, lid[2] - edge, lid[3] - edge), corner * s - edge, (8, 8, 9, 255))
    sx, sy = (lid_x + rim + side) * s, (pad + rim + top) * s
    hole = Image.new("L", size, 0)
    rounded(ImageDraw.Draw(hole), (sx, sy, sx + screen_w * s, sy + screen_h * s), screen_h * 0.012 * s, 255)
    picture.putalpha(Image.composite(Image.new("L", size, 0), picture.getchannel("A"), hole))
    d = ImageDraw.Draw(picture)
    # The notch, in the screen's top edge, with its camera.
    notch_w, notch_h = screen_w * 0.075, top * 0.95
    nx = lid_x + lid_w / 2 - notch_w / 2
    rounded(d, (nx * s, (pad + rim + top - 2) * s, (nx + notch_w) * s, (pad + rim + top + notch_h * 0.55) * s),
            notch_h * 0.3 * s, (8, 8, 9, 255))
    cx, cy, r = (lid_x + lid_w / 2) * s, (pad + rim + top * 0.55) * s, top * 0.16 * s
    d.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(30, 32, 40, 255))
    # The base: an aluminium slab, lighter at its top edge, with the notch to open the lid.
    by = pad + lid_h
    rounded(d, (pad * s, by * s, (pad + base_w) * s, (by + base_h) * s), base_h * 0.45 * s, (152, 154, 160, 255))
    d.rectangle((pad * s, by * s, (pad + base_w) * s, (by + base_h * 0.32) * s), fill=(196, 198, 204, 255))
    gw = base_w * 0.12
    gx = pad + base_w / 2 - gw / 2
    rounded(d, (gx * s, by * s, (gx + gw) * s, (by + base_h * 0.36) * s), base_h * 0.18 * s, (118, 120, 126, 255))
    picture = picture.resize((round(size[0] / s), round(size[1] / s)), Image.LANCZOS)
    return picture, (round(lid_x + rim + side), round(pad + rim + top)), picture.size


def held(seconds, start):
    """A recording as a steady 30 a second from `start` for `seconds`: made steady before it is cut, so a cut between
    two of the recorder's frames shows the one before (the screen as it was), not the next."""
    return (f"tpad=stop_mode=clone:stop_duration={start + seconds},fps=30,trim=start={start}:duration={seconds},"
            f"setpts=PTS-STARTPTS")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    for kind in ("mac", "ipad", "iphone"):
        parser.add_argument(f"--{kind}")
        parser.add_argument(f"--{kind}-from", type=float, default=0)
    parser.add_argument("--seconds", type=float, required=True)
    parser.add_argument("--zoom", help="START,DEVICE[,x,y,w,h]: push in on that device's screen, or a part of it")
    a = parser.parse_args()
    assert a.mac or a.ipad or a.iphone, "a recording of a device"
    global K, W, H
    if a.zoom:
        K = 2
        W, H = OUT_W * K, OUT_H * K
    if a.mac:
        placed = trio_or_mac(a)
    else:
        placed = ipad_and_iphone(a)
    write(a, placed)


def place(kind, recording, start, px_per_cm, x, y, anchor="center"):
    """A device of `kind` at true size for px_per_cm, its picture's centre (or bottom) at (x, y)."""
    cm = {"mac": MAC_CM, "ipad": IPAD_CM, "iphone": IPHONE_CM}[kind]
    size = (round(cm[0] * px_per_cm), round(cm[1] * px_per_cm))
    picture, at, whole = device(kind, *size)
    left = x - whole[0] / 2
    top = y - whole[1] / 2 if anchor == "center" else y - whole[1]
    return (kind, recording, start, size, picture, at, (round(left), round(top)))


def trio_or_mac(a):
    """The MacBook alone, centred; or with the others, standing on one line: the iPad in front on its left, the
    iPhone in front on its right. Drawn back to front."""
    if not (a.ipad or a.iphone):
        return [place("mac", a.mac, a.mac_from, 820 * K / MAC_CM[1] * 0.92, W / 2, H / 2)]
    scale = 30 * K  # pixels a centimetre: the MacBook large; the iPhone at its true size to it
    # The pictures' bottoms are their shadows' room, below the devices.
    placed = [place("mac", a.mac, a.mac_from, scale, W * 0.5, H * 0.91, "bottom")]
    if a.ipad:
        placed.append(place("ipad", a.ipad, a.ipad_from, scale * 0.66, W * 0.205, H * 1.04, "bottom"))
    if a.iphone:
        placed.append(place("iphone", a.iphone, a.iphone_from, scale, W * 0.835, H * 1.04, "bottom"))
    return placed


def ipad_and_iphone(a):
    """The iPad or the iPhone alone, centred; or both, the iPhone in front of the iPad's lower right corner."""
    # The iPad's screen height in the frame sets the scale; the iPhone's follows its true size to it.
    if a.ipad and a.iphone:
        ipad_h = 780 * K
    elif a.ipad:
        ipad_h = 830 * K
    else:
        ipad_h = 0
    px_per_cm = ipad_h / IPAD_CM[1] if ipad_h else 880 * K / IPHONE_CM[1]
    placed = []  # (kind, recording, start, screen size, device picture, its top-left in the frame)
    if a.ipad:
        size = (round(IPAD_CM[0] * px_per_cm), round(IPAD_CM[1] * px_per_cm))
        picture, at, whole = device("ipad", *size)
        x = (W - whole[0]) / 2 - (W * 0.06 if a.iphone else 0)
        y = (H - whole[1]) / 2 - (H * 0.01 if a.iphone else 0)
        placed.append(("ipad", a.ipad, a.ipad_from, size, picture, at, (round(x), round(y))))
    if a.iphone:
        size = (round(IPHONE_CM[0] * px_per_cm), round(IPHONE_CM[1] * px_per_cm))
        picture, at, whole = device("iphone", *size)
        if a.ipad:
            ipad_x, ipad_y = placed[0][6]
            ipad_whole = placed[0][4].size
            x = ipad_x + ipad_whole[0] * 0.80 - whole[0] * 0.30
            y = H - whole[1] + whole[1] * 0.10
        else:
            x, y = (W - whole[0]) / 2, (H - whole[1]) / 2
        placed.append(("iphone", a.iphone, a.iphone_from, size, picture, at, (round(x), round(y))))
    return placed


def zoom(spec, placed):
    """zoompan's filter for --zoom START,DEVICE[,x,y,w,h]: from START, over 0.8 seconds eased, from the whole frame to
    the part of the device's screen asked, filling 92% of the frame; held there; out at 1920 × 1080."""
    parts = spec.split(",")
    start, kind = float(parts[0]), parts[1]
    fx, fy, fw, fh = (float(v) for v in parts[2:6]) if len(parts) == 6 else (0, 0, 1, 1)
    _, _, _, size, _, at, where = next(p for p in placed if p[0] == kind)
    rx, ry = where[0] + at[0] + fx * size[0], where[1] + at[1] + fy * size[1]
    rw, rh = fw * size[0], fh * size[1]
    target = min(W / rw, H / rh) * 0.92
    cx, cy = rx + rw / 2, ry + rh / 2
    # p: 0 before START, eased to 1 over 0.8 s (smoothstep), kept in register 1 for x and y.
    ease = f"st(0,clip((on/30-{start})/0.8,0,1));st(1,ld(0)*ld(0)*(3-2*ld(0)))"
    z = f"{ease};1+({target}-1)*ld(1)"
    x = f"{ease};clip({W / 2}+({cx}-{W / 2})*ld(1)-iw/zoom/2,0,iw-iw/zoom)"
    y = f"{ease};clip({H / 2}+({cy}-{H / 2})*ld(1)-ih/zoom/2,0,ih-ih/zoom)"
    return f"zoompan=z='{z}':x='{x}':y='{y}':d=1:s={OUT_W}x{OUT_H}:fps=30"


def write(a, placed):
    """The devices' recordings, each in its picture, drawn in order on the background."""
    with tempfile.TemporaryDirectory() as folder:
        folder = Path(folder)
        background().save(folder / "background.png")
        inputs = ["-loop", "1", "-framerate", "30", "-t", str(a.seconds), "-i", str(folder / "background.png")]
        graph, last = [], "0:v"
        for n, (kind, recording, start, size, picture, at, where) in enumerate(placed):
            picture.save(folder / f"{kind}.png")
            inputs += ["-i", recording, "-loop", "1", "-framerate", "30", "-t", str(a.seconds), "-i",
                       str(folder / f"{kind}.png")]
            video, frame = 1 + 2 * n, 2 + 2 * n
            graph.append(f"[{video}:v]{held(a.seconds, start)},scale={size[0]}:{size[1]}:flags=lanczos[s{n}]")
            graph.append(f"[{last}][s{n}]overlay={where[0] + at[0]}:{where[1] + at[1]}[b{n}]")
            graph.append(f"[b{n}][{frame}:v]overlay={where[0]}:{where[1]}[d{n}]")
            last = f"d{n}"
        if a.zoom:
            graph.append(f"[{last}]{zoom(a.zoom, placed)}[z]")
            last = "z"
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", *inputs, "-filter_complex", ";".join(graph), "-map",
                        f"[{last}]", "-t", str(a.seconds), "-c:v", "libx264", "-preset", "slow", "-crf", "22",
                        "-pix_fmt", "yuv420p", "-movflags", "+faststart", "-an", a.out], check=True)
    print(f"compose: {a.out}")


if __name__ == "__main__":
    main()
