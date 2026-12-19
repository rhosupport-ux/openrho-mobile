#!/usr/bin/env python3
"""Renders OpenRho's brand marks from the RHOBEAR claw key art
(`refs/rhobear-design/marks/claw-mask.png`) and the bundled Berkeley Mono:

- `AppIcon.icon/Assets/claw.png` — the white claw glyph the Icon Composer
  stack glasses over the midnight ground (replaces OpenCode's `logo.svg`).
- `LaunchMark.imageset` — light/dark claw PNGs at the existing 56x70 pt slot.
- `OpenRhoAppMark.imageset` — light/dark claw PNGs (the unused OpenCode app
  mark's slot, renamed).
- `OpenRhoWordmark.imageset` / `OpenRhoWordmarkSimple.imageset` — "OpenRho" in
  Berkeley Mono, two-tone and single-tone, light and dark (renamed slots).

Usage: python3 scripts/render-openrho-marks.py [path/to/rhobear-design/marks]
"""

import json
import os
import sys

from PIL import Image, ImageDraw, ImageFont

IOS_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO_ROOT = os.path.dirname(IOS_ROOT)
ASSETS = os.path.join(IOS_ROOT, "OpenCode", "Assets.xcassets")
ICON = os.path.join(IOS_ROOT, "AppIcon.icon", "Assets")
FONT = os.path.join(IOS_ROOT, "OpenCode", "Fonts", "BerkeleyMonoVariable.ttf")

INK_LIGHT = (29, 29, 31)        # --rb-ink #1d1d1f
INK_DARK = (245, 245, 247)      # night --rb-ink #f5f5f7
MUTED_LIGHT = (110, 110, 115)   # --rb-muted #6e6e73
MUTED_DARK = (169, 177, 199)    # night --rb-muted #a9b1c7


def claw_alpha(marks_dir):
    mask = Image.open(os.path.join(marks_dir, "claw-mask.png")).convert("L")
    bbox = mask.point(lambda v: 255 if v > 10 else 0).getbbox()
    if not bbox:
        raise SystemExit("claw-mask.png has no ink")
    return mask.crop(bbox)


def tinted(alpha, color):
    solid = Image.new("RGBA", alpha.size, color + (255,))
    solid.putalpha(alpha)
    return solid


def fit(alpha, box_w, box_h):
    scale = min(box_w / alpha.width, box_h / alpha.height)
    size = (max(1, round(alpha.width * scale)), max(1, round(alpha.height * scale)))
    return alpha.resize(size, Image.LANCZOS)


def centered(canvas_w, canvas_h, glyph, color):
    canvas = Image.new("RGBA", (canvas_w, canvas_h), color + (0,))
    canvas.paste(glyph, ((canvas_w - glyph.width) // 2, (canvas_h - glyph.height) // 2), glyph)
    return canvas


def render_claws(marks_dir):
    alpha = claw_alpha(marks_dir)

    # App icon layer: white claw holding the central ~52%, like the old mark's
    # 420/820 box, under Icon Composer's glass.
    icon_glyph = tinted(fit(alpha, 533, 533), (255, 255, 255))
    centered(1024, 1024, icon_glyph, (255, 255, 255)).save(os.path.join(ICON, "claw.png"))

    # Launch mark: the 56x70 pt slot at 1x/2x/3x, claw fit to a 52 pt square.
    for name, color in (("light", INK_LIGHT), ("dark", INK_DARK)):
        for scale in (1, 2, 3):
            box = 52 * scale
            glyph = tinted(fit(alpha, box, box), color)
            suffix = "" if scale == 1 else f"@{scale}x"
            centered(56 * scale, 70 * scale, glyph, color).save(
                os.path.join(ASSETS, "LaunchMark.imageset", f"launch-mark-{name}{suffix}.png"))

    # App mark: the claw at the old SVG's presence (~62% of a 1024 canvas).
    for name, color in (("light", INK_LIGHT), ("dark", (255, 255, 255))):
        glyph = tinted(fit(alpha, 635, 635), color)
        centered(1024, 1024, glyph, color).save(
            os.path.join(ASSETS, "OpenRhoAppMark.imageset", f"openrho-app-mark-{name}.png"))


def render_wordmark(path, parts):
    """Renders [(text, color), ...] at 4x, crops to the ink, lands at 230 px tall."""
    size = 760
    font = ImageFont.truetype(FONT, size)
    probe = Image.new("RGBA", (10, 10))
    draw = ImageDraw.Draw(probe)
    widths = [draw.textlength(text, font=font) for text, _ in parts]
    ascent, descent = font.getmetrics()
    canvas = Image.new("RGBA", (int(sum(widths)) + 40, ascent + descent + 40), (0, 0, 0, 0))
    draw = ImageDraw.Draw(canvas)
    x = 20
    for (text, color), width in zip(parts, widths):
        draw.text((x, 20), text, font=font, fill=color + (255,))
        x += width
    bbox = canvas.getbbox()
    cropped = canvas.crop(bbox)
    height = 230
    width = round(cropped.width * height / cropped.height)
    cropped.resize((width, height), Image.LANCZOS).save(path)


def render_wordmarks():
    render_wordmark(
        os.path.join(ASSETS, "OpenRhoWordmark.imageset", "openrho-wordmark-light.png"),
        [("Open", MUTED_LIGHT), ("Rho", INK_LIGHT)])
    render_wordmark(
        os.path.join(ASSETS, "OpenRhoWordmark.imageset", "openrho-wordmark-dark.png"),
        [("Open", MUTED_DARK), ("Rho", INK_DARK)])
    render_wordmark(
        os.path.join(ASSETS, "OpenRhoWordmarkSimple.imageset", "openrho-wordmark-simple-light.png"),
        [("OpenRho", INK_LIGHT)])
    render_wordmark(
        os.path.join(ASSETS, "OpenRhoWordmarkSimple.imageset", "openrho-wordmark-simple-dark.png"),
        [("OpenRho", INK_DARK)])


def write_appmark_contents():
    contents = {
        "images": [
            {"filename": "openrho-app-mark-light.png", "idiom": "universal"},
            {"appearances": [{"appearance": "luminosity", "value": "dark"}],
             "filename": "openrho-app-mark-dark.png", "idiom": "universal"},
        ],
        "info": {"author": "xcode", "version": 1},
        "properties": {"template-rendering-intent": "original"},
    }
    with open(os.path.join(ASSETS, "OpenRhoAppMark.imageset", "Contents.json"), "w", encoding="utf-8") as f:
        json.dump(contents, f, indent=2, ensure_ascii=False)
        f.write("\n")


def main():
    marks_dir = sys.argv[1] if len(sys.argv) > 1 else os.path.join(REPO_ROOT, "..", "refs", "rhobear-design", "marks")
    if not os.path.isdir(marks_dir):
        raise SystemExit(f"marks not found: {marks_dir}")
    for folder in ("OpenRhoAppMark.imageset", "OpenRhoWordmark.imageset", "OpenRhoWordmarkSimple.imageset"):
        os.makedirs(os.path.join(ASSETS, folder), exist_ok=True)
    render_claws(marks_dir)
    render_wordmarks()
    write_appmark_contents()
    print("Rendered claw.png, LaunchMark x6, OpenRhoAppMark x2, wordmarks x4")


if __name__ == "__main__":
    main()
