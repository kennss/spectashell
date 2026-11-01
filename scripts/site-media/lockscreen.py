#!/usr/bin/env python3
# lockscreen.py
# Author: Kennt Kim
# Created: 2026-11-01 · Last updated: 2026-11-01
#
# Purpose: an iPhone's lock screen receiving SpectaShell's notifications, drawn, for the website's
# videos (scripts/site-media/README.md): the simulator can neither take a wallpaper nor receive a
# push (its app gets no APNs token), so the Notifications scenes are drawn here instead of recorded
# — the icon's eyes as the wallpaper, and each notification in the words the app gives it.
#
# Usage: scripts/site-media/lockscreen.py --out <video> --notes <json> --seconds <s> [--focus <s>]
#                                         [--stack-out <file>]
#   notes: [{"at": 1.2, "title": "gpu-box · aurora", "body": "Claude Code: Needs your permission\n“…”"}, …]
#
# Notes:
# - The words are PushContent's (client/sdTermKit/Sources/Push/PushContent.swift): the title the
#   host and the shell the keeper named, the body the program and its state in the app's words, then
#   the program's own text in quotes. Write them so; nothing here makes words up.
# - The screen is an iPhone 17 Pro's, 1206 × 2622 pixels (3 per point); the wallpaper is
#   Docs/icons/SpectaShell-wallpaper-amber.png. Apple's SF font (/System/Library/Fonts/SFNS.ttf), whose
#   licence allows mock-ups of Apple platforms' interfaces, draws the time and the notifications.
# - Notifications come in at the bottom, newest on top, as iOS shows them. With --focus, from that
#   second the newest is shown as iOS shows a notification held: the lock screen blurred and dimmed
#   behind it, the notification in the middle, as wide as the screen — for a video shown without its device
#   (the Overview's phone), where a zoom has no room: a notification is nearly the screen's width.

import argparse
import json
import math
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter, ImageFont

ROOT = Path(__file__).resolve().parents[2]
W, H = 1206, 2622
P = 3  # pixels a point
FPS = 30
FONT = "/System/Library/Fonts/SFNS.ttf"
WALLPAPER = ROOT / "Docs/icons/SpectaShell-wallpaper-amber.png"
ICON = ROOT / "client/sdTerm/iOS/Assets.xcassets/AppIcon.appiconset"


def font(size_pt, weight):
    """SF at `size_pt` points: its axes are width, optical size, grade and weight, in that order."""
    f = ImageFont.truetype(FONT, round(size_pt * P))
    f.set_variation_by_axes([100, max(17, min(96, size_pt)), 400, weight])
    return f


def app_icon():
    largest = max(ICON.glob("*.png"), key=lambda p: Image.open(p).size[0])
    return Image.open(largest).convert("RGBA")


def lock_screen():
    """The lock screen without notifications: the wallpaper, the date and the time, the status icons, the buttons."""
    image = Image.open(WALLPAPER).convert("RGB").resize((W, H), Image.LANCZOS)
    d = ImageDraw.Draw(image, "RGBA")
    ink = (255, 247, 226, 235)
    centre = W / 2
    d.text((centre, 92 * P), "Sunday, November 1", font=font(21, 600), fill=ink, anchor="mm")
    d.text((centre, 152 * P), "9:41", font=font(92, 700), fill=ink, anchor="mm")
    # The status bar's right: signal, Wi-Fi, battery.
    y = 22 * P
    for i, h in enumerate((4, 6, 8, 10)):
        d.rounded_rectangle((W - 104 * P + i * 5 * P, y + (10 - h) * P, W - 101 * P + i * 5 * P, y + 10 * P),
                            radius=P, fill=ink)
    d.pieslice((W - 80 * P, y - 4 * P, W - 62 * P, y + 14 * P), 225, 315, fill=ink)
    d.rounded_rectangle((W - 54 * P, y - 1 * P, W - 28 * P, y + 11 * P), radius=4 * P, outline=ink, width=P)
    d.rounded_rectangle((W - 52 * P, y + 1 * P, W - 30 * P, y + 9 * P), radius=2 * P, fill=ink)
    # The flashlight and the camera, and the home indicator.
    for x in (68 * P, W - 68 * P):
        d.ellipse((x - 25 * P, H - 108 * P, x + 25 * P, H - 58 * P), fill=(0, 0, 0, 70))
    d.rounded_rectangle((centre - 70 * P, H - 15 * P, centre + 70 * P, H - 10 * P), radius=3 * P, fill=ink)
    return image


def banner(background, note, icon):
    """A notification as iOS draws it on the lock screen: a light frosted card, the app's icon, the title, "now",
    the body's lines; its size in points is 380 wide and as tall as its lines."""
    width = 380 * P
    title, body = note["title"], note["body"].split("\n")
    lines = len(body)
    height = (42 + 20 * lines) * P
    card = Image.new("RGBA", (width, height), (0, 0, 0, 0))
    d = ImageDraw.Draw(card)
    d.rounded_rectangle((0, 0, width - 1, height - 1), radius=24 * P, fill=(248, 244, 236, 205))
    small = icon.resize((38 * P, 38 * P), Image.LANCZOS)
    mask = Image.new("L", small.size, 0)
    ImageDraw.Draw(mask).rounded_rectangle((0, 0, small.size[0] - 1, small.size[1] - 1), radius=9 * P, fill=255)
    card.paste(small, (14 * P, (height - 38 * P) // 2), mask)
    text_x = 64 * P
    d.text((text_x, 14 * P), title, font=font(15, 650), fill=(20, 20, 22, 255))
    d.text((width - 16 * P, 15 * P), "now", font=font(13, 450), fill=(60, 60, 67, 170), anchor="ra")
    for i, line in enumerate(body):
        d.text((text_x, (34 + 20 * i) * P), line, font=font(15, 420), fill=(20, 20, 22, 255))
    return card


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", required=True)
    parser.add_argument("--notes", required=True, help="JSON: [{at, title, body}], body lines split by \\n")
    parser.add_argument("--seconds", type=float, required=True)
    parser.add_argument("--focus", type=float, help="from this second, show the newest notification held")
    parser.add_argument("--stack-out", help="write where the notifications ended up, as fractions of the screen")
    a = parser.parse_args()
    notes = json.loads(Path(a.notes).read_text()) if Path(a.notes).exists() else json.loads(a.notes)
    base = lock_screen()
    icon = app_icon()
    cards = [banner(base, n, icon) for n in notes]
    blurred = base.filter(ImageFilter.GaussianBlur(22))
    gap, bottom = 10 * P, H - 132 * P

    with tempfile.TemporaryDirectory() as folder:
        frames = Path(folder)
        for n in range(round(a.seconds * FPS)):
            t = n / FPS
            frame = base.copy()
            # The notifications that have come, stacked up from the bottom, the newest on top, each sliding up as it
            # comes.
            shown = [(c, notes[i]["at"]) for i, c in enumerate(cards) if t >= notes[i]["at"]]
            # Held, the newest leaves the stack and moves itself (below): drawn once, never twice (2026-11-01).
            held = a.focus is not None and t >= a.focus and bool(shown)
            y = bottom
            for card, at in (shown[:-1] if held else shown):
                p = min(1.0, (t - at) / 0.45)
                eased = 1 - (1 - p) ** 3
                top = y - card.size[1]
                slide = round((1 - eased) * 60 * P)
                x = (W - card.size[0]) // 2
                # The card's frost: the wallpaper blurred under it.
                region = blurred.crop((x, top + slide, x + card.size[0], top + slide + card.size[1]))
                mask = card.getchannel("A").point(lambda v: 255 if v else 0)
                frame.paste(region, (x, top + slide), mask)
                faded = card.copy()
                faded.putalpha(card.getchannel("A").point(lambda v: round(v * eased)))
                frame.paste(faded, (x, top + slide), faded)
                y = top - gap
            if held:
                # Held: over 0.5 s, eased, the lock screen behind blurred and dimmed, the newest notification moved
                # to the screen's middle and made as wide as the screen's margins allow.
                q = min(1.0, (t - a.focus) / 0.5)
                q = q * q * (3 - 2 * q)
                card = shown[-1][0]
                behind = Image.blend(frame, base.filter(ImageFilter.GaussianBlur(30)), q)
                behind = Image.blend(behind, Image.new("RGB", (W, H), (0, 0, 0)), 0.35 * q)
                scale = 1 + ((W - 12 * P) / card.size[0] - 1) * q
                big = card.resize((round(card.size[0] * scale), round(card.size[1] * scale)), Image.LANCZOS)
                start_top = bottom - card.size[1]
                top = round(start_top * (1 - q) + (H * 0.42 - big.size[1] / 2) * q)
                x = (W - big.size[0]) // 2
                region = blurred.crop((x, top, x + big.size[0], top + big.size[1]))
                behind.paste(region, (x, top), big.getchannel("A").point(lambda v: 255 if v else 0))
                behind.paste(big, (x, top), big)
                frame = behind
            frame.save(frames / f"{n:05d}.png")
        if a.stack_out:
            # The last frame's stack, for compose.py's --zoom: x, y, width, height as fractions of the screen.
            Path(a.stack_out).write_text(f"{6 * P / W:.4f},{(y + gap) / H:.4f},{1 - 12 * P / W:.4f},"
                                         f"{(bottom - y - gap) / H:.4f}")
        subprocess.run(["ffmpeg", "-loglevel", "error", "-y", "-framerate", str(FPS), "-i", str(frames / "%05d.png"),
                        "-c:v", "libx264", "-preset", "slow", "-crf", "20", "-pix_fmt", "yuv420p",
                        "-movflags", "+faststart", a.out], check=True)
    print(f"lockscreen: {a.out}")


if __name__ == "__main__":
    main()
