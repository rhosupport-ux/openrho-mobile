#!/usr/bin/env python3
"""Renders OpenRho's brand marks from the RHOBEAR claw key art
(`refs/rhobear-design/marks/claw-mask.png`) and OpenMono, our open mono
face (the Android app bundles it with its licence text):

- `AppIcon.icon/Assets/claw.png` — the slashes alone in white with their silver
  shading; `icon.json`'s fill is the navy ground (#10192E).
- `LaunchMark.imageset` — Rho, a still of the rho1 orb (the orb the PC Rho app
  loads, rendered headless on a transparent ground), at the existing 56x70 pt
  slot; the claw when no orb frame is given.
- `OpenRhoAppMark.imageset` — light/dark claw PNGs (the unused OpenCode app
  mark's slot, renamed).
- `OpenRhoWordmark.imageset` — "OpenRho" in OpenMono, two-tone, light and dark.

Usage: python3 scripts/render-openrho-marks.py [path/to/rhobear-design/marks [rho1-frame.png]]
"""

import json
import os
import sys

from PIL import Image, ImageDraw, ImageFont

IOS_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
REPO_ROOT = os.path.dirname(IOS_ROOT)
ASSETS = os.path.join(IOS_ROOT, "OpenCode", "Assets.xcassets")
ICON = os.path.join(IOS_ROOT, "AppIcon.icon", "Assets")
FONT = os.path.join(REPO_ROOT, "android", "core", "src", "main", "res", "font", "openmono_regular.ttf")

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


def app_icon_layer(marks_dir, size=1024):
    """The claws alone at the Play listing's proportion, drawn at four times the size and brought down."""
    mask = Image.open(os.path.join(marks_dir, "claw-mask.png")).convert("L")
    big = size * 4
    side = round(big * 0.787)
    layer = Image.new("L", (big, big), 0)
    layer.paste(mask.resize((side, side), Image.LANCZOS), ((big - side) // 2, (big - side) // 2))
    out = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    out.putalpha(layer.resize((size, size), Image.LANCZOS))
    return out


def render_claws(marks_dir, orb=None):
    alpha = claw_alpha(marks_dir)

    # App icon layer: the claws; the ground is icon.json's fill.
    app_icon_layer(marks_dir).save(os.path.join(ICON, "claw.png"))

    # Launch mark: the 56x70 pt slot at 1x/2x/3x, Rho (or the claw) fit to a 52 pt square.
    for name, color in (("light", INK_LIGHT), ("dark", INK_DARK)):
        for scale in (1, 2, 3):
            box = 52 * scale
            suffix = "" if scale == 1 else f"@{scale}x"
            path = os.path.join(ASSETS, "LaunchMark.imageset", f"launch-mark-{name}{suffix}.png")
            if orb is None:
                centered(56 * scale, 70 * scale, tinted(fit(alpha, box, box), color), color).save(path)
                continue
            # The orb's glass is translucent: composite it, so its alpha isn't applied twice.
            glyph = orb.crop(orb.getbbox())
            glyph = glyph.resize(fit(glyph.getchannel("A"), box, box).size, Image.LANCZOS)
            canvas = Image.new("RGBA", (56 * scale, 70 * scale))
            canvas.alpha_composite(glyph, ((canvas.width - glyph.width) // 2, (canvas.height - glyph.height) // 2))
            canvas.save(path)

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
    for name, muted, ink in (("light", MUTED_LIGHT, INK_LIGHT), ("dark", MUTED_DARK, INK_DARK)):
        render_wordmark(
            os.path.join(ASSETS, "OpenRhoWordmark.imageset", f"openrho-wordmark-{name}.png"),
            [("Open", muted), ("Rho", ink)])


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
    for folder in ("OpenRhoAppMark.imageset", "OpenRhoWordmark.imageset"):
        os.makedirs(os.path.join(ASSETS, folder), exist_ok=True)
    orb = Image.open(sys.argv[2]).convert("RGBA") if len(sys.argv) > 2 else None
    render_claws(marks_dir, orb)
    render_wordmarks()
    write_appmark_contents()
    print("Rendered claw.png, LaunchMark x6, OpenRhoAppMark x2, wordmarks x2")


if __name__ == "__main__":
    main()
