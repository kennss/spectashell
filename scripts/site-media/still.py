#!/usr/bin/env python3
# still.py
# Author: Kennt Kim
# Created: 2026-11-20 · Last updated: 2026-11-20
#
# Purpose: the Overview's desk picture (scripts/site-media/README.md, shoot.sh desk): the Mac app's
# whole window, large, with the iPad's and the iPhone's screens in their drawn devices before its
# lower right, on the site's background — what the app looks like at work, on every device.
#
# Usage: scripts/site-media/still.py --mac <window.png> --ipad <screen.png> --iphone <screen.png>
#                                    --out <picture.jpg>
#
# Notes:
# - The window is screencapture's (-l), or one taken by hand (Shift-Command-4, Space): its shadow
#   and its rounded corners are in the picture's alpha, and it is kept so, not drawn in a device.
# - The iPad and the iPhone are compose.py's drawn devices around simctl's screenshots, at their
#   screens' true sizes to each other (compose.IPAD_CM, IPHONE_CM); the iPhone stands in front of the
#   iPad's lower right corner, as in compose.py's pairs.
# - WIDTH is the picture's width in pixels: twice what the page shows it at, so it stays sharp on a
#   Retina screen. The window fills MAC_SHARE of it.
# - The background is the page's own, flat (compose.BACKGROUND, #0b0c0e): with the videos' amber glow
#   the picture showed on the page as a lighter box (2026-11-20).

import argparse
from pathlib import Path

from PIL import Image

import compose

WIDTH, HEIGHT = 2400, 1560
MAC_SHARE = 0.84             # the window's width, of the picture's
IPAD_SCREEN_H = 0.34         # the iPad's screen height, of the picture's height


def device_picture(kind, screen_png):
    """A drawn device (compose.device) with the screenshot showing through its screen."""
    shot = Image.open(screen_png).convert("RGB")
    cm = compose.IPAD_CM if kind == "ipad" else compose.IPHONE_CM
    px_per_cm = IPAD_SCREEN_H * HEIGHT / compose.IPAD_CM[1]
    size = (round(cm[0] * px_per_cm), round(cm[1] * px_per_cm))
    if (shot.width > shot.height) != (size[0] > size[1]):
        raise SystemExit(f"still: {screen_png} is not turned as the {kind} is drawn")
    frame, at, whole = compose.device(kind, *size)
    picture = Image.new("RGBA", whole, (0, 0, 0, 0))
    picture.paste(shot.resize(size, Image.LANCZOS), at)
    return Image.alpha_composite(picture, frame)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--mac", required=True)
    parser.add_argument("--ipad", required=True)
    parser.add_argument("--iphone", required=True)
    parser.add_argument("--out", required=True)
    a = parser.parse_args()
    picture = Image.new("RGBA", (WIDTH, HEIGHT), compose.BACKGROUND + (255,))

    window = Image.open(a.mac).convert("RGBA")
    scale = WIDTH * MAC_SHARE / window.width
    window = window.resize((round(window.width * scale), round(window.height * scale)), Image.LANCZOS)
    picture.alpha_composite(window, (round(WIDTH * 0.02), round(HEIGHT * 0.015)))

    ipad = device_picture("ipad", a.ipad)
    iphone = device_picture("iphone", a.iphone)
    ipad_at = (WIDTH - ipad.width + round(ipad.width * 0.06), HEIGHT - ipad.height + round(ipad.height * 0.08))
    picture.alpha_composite(ipad, ipad_at)
    phone_at = (ipad_at[0] + round(ipad.width * 0.62), HEIGHT - iphone.height + round(iphone.height * 0.09))
    picture.alpha_composite(iphone, phone_at)

    picture.convert("RGB").save(a.out, quality=88, optimize=True, progressive=True)
    print(f"still: {a.out}")


if __name__ == "__main__":
    main()
