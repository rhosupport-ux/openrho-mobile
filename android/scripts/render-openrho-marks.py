#!/usr/bin/env python3
"""Renders OpenRho's Android launcher icon from the approved RHOBEAR marks
(rhobear-design `marks/`, the files listed in the brand manifest):

- `ic_launcher_claw.png`: the adaptive icon's foreground, the slashes alone in
  white with their silver shading (`claw-mask.png`); the ground is the colour
  `ic_launcher_background` (#0B0B0F).
- `ic_launcher_claw_monochrome.png`: the claw alone (`claw-mask.png`) for
  themed icons, inside the 66 dp safe zone.
- `splash_rho.png`: Rho on the splash, a still of the rho1 orb (the orb the PC
  Rho app loads: rhobear-north-star `tools/sprintboard/web/orb.html`, rendered
  headless on a transparent ground at 1200 px, idle frame 8), filling the
  splash icon's 192 dp circle.

Usage: python3 scripts/render-openrho-marks.py path/to/rhobear-design/marks [rho1-frame.png]
"""

import os
import sys

from PIL import Image

ANDROID_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ANDROID_ROOT, "app", "src", "main", "res", "drawable-xxxhdpi")

LAYER = 432          # 108 dp at xxxhdpi
VIEWPORT = 288       # the 72 dp a launcher shows
SAFE = 264           # the 66 dp every mask keeps
SPLASH = 1152        # the splash icon's 288 dp at xxxhdpi
SPLASH_CIRCLE = 768  # the 192 dp circle the splash shows

CLAWS = 0.787 * 2 / 3   # the drawing's width as a share of the layer: the Play listing's proportion


def foreground(claw_mask):
    """The claws alone, drawn at four times the size and brought down."""
    big = LAYER * 4
    side = round(big * CLAWS)
    layer = Image.new("L", (big, big), 0)
    layer.paste(claw_mask.convert("L").resize((side, side), Image.LANCZOS), ((big - side) // 2, (big - side) // 2))
    out = Image.new("RGBA", (LAYER, LAYER), (255, 255, 255, 0))
    out.putalpha(layer.resize((LAYER, LAYER), Image.LANCZOS))
    return out


def keep_strokes(ink):
    """Drops the mask's small reflection under the lowest stroke: any inked
    region under a tenth of the largest one."""
    w, h = ink.size
    px = ink.load()
    seen, regions = set(), []
    for y in range(h):
        for x in range(w):
            if px[x, y] and (x, y) not in seen:
                region, todo = [], [(x, y)]
                seen.add((x, y))
                while todo:
                    cx, cy = todo.pop()
                    region.append((cx, cy))
                    for nx, ny in ((cx + 1, cy), (cx - 1, cy), (cx, cy + 1), (cx, cy - 1)):
                        if 0 <= nx < w and 0 <= ny < h and px[nx, ny] and (nx, ny) not in seen:
                            seen.add((nx, ny))
                            todo.append((nx, ny))
                regions.append(region)
    largest = max(len(r) for r in regions)
    for region in regions:
        if len(region) < largest / 10:
            for x, y in region:
                px[x, y] = 0
    return ink


def monochrome(claw_mask):
    ink = keep_strokes(claw_mask.convert("L").point(lambda v: 0 if v < 24 else v))
    box = ink.point(lambda v: 255 if v else 0).getbbox()
    ink = ink.crop(box)
    scale = SAFE * 0.78 / max(ink.size)
    ink = ink.resize((round(ink.width * scale), round(ink.height * scale)), Image.LANCZOS)
    out = Image.new("RGBA", (LAYER, LAYER), (255, 255, 255, 0))
    white = Image.new("RGBA", ink.size, (255, 255, 255, 255))
    white.putalpha(ink)
    out.paste(white, ((LAYER - ink.width) // 2, (LAYER - ink.height) // 2))
    return out


def splash(orb):
    orb = orb.crop(orb.getbbox())
    scale = SPLASH_CIRCLE * 0.94 / max(orb.size)
    orb = orb.resize((round(orb.width * scale), round(orb.height * scale)), Image.LANCZOS)
    out = Image.new("RGBA", (SPLASH, SPLASH))
    out.paste(orb, ((SPLASH - orb.width) // 2, (SPLASH - orb.height) // 2))
    return out


def main():
    marks = sys.argv[1] if len(sys.argv) > 1 else None
    if not marks:
        raise SystemExit(__doc__)
    claw = Image.open(os.path.join(marks, "claw-mask.png"))
    os.makedirs(OUT, exist_ok=True)
    foreground(claw).save(os.path.join(OUT, "ic_launcher_claw.png"), optimize=True)
    monochrome(claw).save(os.path.join(OUT, "ic_launcher_claw_monochrome.png"), optimize=True)
    if len(sys.argv) > 2:
        orb = Image.open(sys.argv[2]).convert("RGBA")
        splash(orb).save(os.path.join(OUT, "splash_rho.png"), optimize=True)


if __name__ == "__main__":
    main()
