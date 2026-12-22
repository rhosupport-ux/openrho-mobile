#!/usr/bin/env python3
"""Renders OpenRho's Android launcher icon from the approved RHOBEAR marks
(rhobear-design `marks/`, the files listed in the brand manifest):

- `ic_launcher_claw.png`: the adaptive icon's foreground, the claw tile
  (`rhobear-claw-key.png`, OpenRho's approved app icon) full bleed. The
  tile's own glass rim falls outside the 72 dp the launcher shows, so the
  launcher's mask gives it its shape, and a blurred copy of the glass fills
  the 18 dp edge that only parallax reveals.
- `ic_launcher_claw_monochrome.png`: the claw alone (`claw-mask.png`) for
  themed icons, inside the 66 dp safe zone.
- `splash_rho.png`: Rho on the splash, a still of the rho1 orb (the orb the PC
  Rho app loads: rhobear-north-star `tools/sprintboard/web/orb.html`, rendered
  headless on a transparent ground at 1200 px, idle frame 8), filling the
  splash icon's 192 dp circle.
- `resonance_orb.png` (`:feature:settings`) and iOS's `ResonanceOrb.imageset`: the
  same still, cut from `splash_rho.png`, as the first screen's mark.

Usage: python3 scripts/render-openrho-marks.py path/to/rhobear-design/marks [rho1-frame.png]
"""

import json
import os
import sys

from PIL import Image, ImageChops, ImageDraw, ImageFilter

ANDROID_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ANDROID_ROOT, "app", "src", "main", "res", "drawable-xxxhdpi")

LAYER = 432          # 108 dp at xxxhdpi
VIEWPORT = 288       # the 72 dp a launcher shows
SAFE = 264           # the 66 dp every mask keeps
SPLASH = 1152        # the splash icon's 288 dp at xxxhdpi
SPLASH_CIRCLE = 768  # the 192 dp circle the splash shows

# The tile's glass inside its rim, in the 512 px source (measured: the rim
# runs from 23 to about 50 px in from each edge).
GLASS = (56, 456)
GLASS_INNER = (50, 462, 92)   # rounded rect just inside the rim: from, to, radius


def foreground(tile):
    scale = VIEWPORT / (GLASS[1] - GLASS[0])
    size = round(tile.width * scale)
    offset = round((LAYER - VIEWPORT) / 2 - GLASS[0] * scale)
    placed = Image.new("RGBA", (LAYER, LAYER))
    placed.paste(tile.resize((size, size), Image.LANCZOS), (offset, offset))

    inner = Image.new("L", tile.size, 0)
    lo, hi, radius = GLASS_INNER
    ImageDraw.Draw(inner).rounded_rectangle((lo, lo, hi, hi), radius, fill=255)
    inner = inner.filter(ImageFilter.GaussianBlur(4)).resize((size, size), Image.LANCZOS)
    mask = Image.new("L", (LAYER, LAYER), 0)
    mask.paste(inner, (offset, offset))
    mask = ImageChops.multiply(mask, placed.getchannel("A"))

    fill = tile.crop((120, 120, 392, 392)).resize((LAYER, LAYER), Image.LANCZOS)
    fill = fill.filter(ImageFilter.GaussianBlur(24)).convert("RGBA")
    fill.paste(placed, (0, 0), mask)
    return fill.convert("RGB")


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


def first_screen():
    """The first screen's 90 dp/pt mark, on both phones, cut from the splash."""
    orb = Image.open(os.path.join(OUT, "splash_rho.png")).convert("RGBA")
    orb = orb.crop(orb.getbbox())
    side = max(orb.size)
    square = Image.new("RGBA", (side, side))
    square.paste(orb, ((side - orb.width) // 2, (side - orb.height) // 2))
    folder = os.path.join(ANDROID_ROOT, "feature", "settings", "src", "main", "res", "drawable-nodpi")
    os.makedirs(folder, exist_ok=True)
    square.resize((360, 360), Image.LANCZOS).save(os.path.join(folder, "resonance_orb.png"), optimize=True)
    folder = os.path.join(os.path.dirname(ANDROID_ROOT), "ios", "OpenCode", "Assets.xcassets", "ResonanceOrb.imageset")
    os.makedirs(folder, exist_ok=True)
    images = []
    for scale in (1, 2, 3):
        name = "resonance-orb.png" if scale == 1 else f"resonance-orb@{scale}x.png"
        square.resize((90 * scale, 90 * scale), Image.LANCZOS).save(os.path.join(folder, name), optimize=True)
        images.append({"filename": name, "idiom": "universal", "scale": f"{scale}x"})
    with open(os.path.join(folder, "Contents.json"), "w") as out:
        json.dump({"images": images, "info": {"author": "xcode", "version": 1}}, out, indent=2)
        out.write("\n")


def main():
    marks = sys.argv[1] if len(sys.argv) > 1 else None
    if not marks:
        raise SystemExit(__doc__)
    tile = Image.open(os.path.join(marks, "rhobear-claw-key.png")).convert("RGBA")
    claw = Image.open(os.path.join(marks, "claw-mask.png"))
    os.makedirs(OUT, exist_ok=True)
    foreground(tile).save(os.path.join(OUT, "ic_launcher_claw.png"), optimize=True)
    monochrome(claw).save(os.path.join(OUT, "ic_launcher_claw_monochrome.png"), optimize=True)
    if len(sys.argv) > 2:
        orb = Image.open(sys.argv[2]).convert("RGBA")
        splash(orb).save(os.path.join(OUT, "splash_rho.png"), optimize=True)
    first_screen()


if __name__ == "__main__":
    main()
