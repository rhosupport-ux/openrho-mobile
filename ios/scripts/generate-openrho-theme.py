#!/usr/bin/env python3
"""Pre-resolves the OpenRho theme (the RHOBEAR house look) into
`OpenCode/Core/Theme/ThemePalette+OpenRho.swift`.

This is `generate-themes.ts`'s exact colour pipeline ported to Python so the
OpenRho palette can be generated without the desktop repo's theme JSONs: the
same OKLab/OKLCH math, the same contrast floors (text 7:1, body/weak 4.5/4.2,
syntax 4.2 on the code band, diff text 4.5), the same gamut mapping. Seeds are
the RHOBEAR design tokens (`tokens.css` in rhobear-design, cited per line).

The house skins (Graphite, Pink, Clear Colors) go the same way into
`ThemePalette+Skins.swift`: `shared/skins/skins.json` says their colours, and
what it says is taken as it is; the pipeline adds only what it leaves out.

Usage: python3 scripts/generate-openrho-theme.py
"""

import json
import math
import os

REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUTPUT = os.path.join(REPO_ROOT, "OpenCode", "Core", "Theme", "ThemePalette+OpenRho.swift")
SKINS = os.path.join(os.path.dirname(REPO_ROOT), "shared", "skins", "skins.json")
SKINS_OUTPUT = os.path.join(REPO_ROOT, "OpenCode", "Core", "Theme", "ThemePalette+Skins.swift")


def clamp(v, lo, hi):
    return max(lo, min(hi, v))


def srgb_to_linear(c):
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def linear_to_srgb(c):
    return 12.92 * c if c <= 0.0031308 else 1.055 * (c ** (1 / 2.4)) - 0.055


def rgb_to_oklab(rgb):
    lr, lg, lb = (srgb_to_linear(rgb[k]) for k in ("r", "g", "b"))
    l = (0.4122214708 * lr + 0.5363325363 * lg + 0.0514459929 * lb) ** (1 / 3)
    m = (0.2119034982 * lr + 0.6806995451 * lg + 0.1073969566 * lb) ** (1 / 3)
    s = (0.0883024619 * lr + 0.2817188376 * lg + 0.6299787005 * lb) ** (1 / 3)
    return {
        "L": 0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s,
        "a": 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s,
        "b": 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s,
    }


def oklab_to_unclamped_rgb(lab):
    l = lab["L"] + 0.3963377774 * lab["a"] + 0.2158037573 * lab["b"]
    m = lab["L"] - 0.1055613458 * lab["a"] - 0.0638541728 * lab["b"]
    s = lab["L"] - 0.0894841775 * lab["a"] - 1.291485548 * lab["b"]
    l3, m3, s3 = l * l * l, m * m * m, s * s * s
    return {
        "r": linear_to_srgb(4.0767416621 * l3 - 3.3077115913 * m3 + 0.2309699292 * s3),
        "g": linear_to_srgb(-1.2684380046 * l3 + 2.6097574011 * m3 - 0.3413193965 * s3),
        "b": linear_to_srgb(-0.0041960863 * l3 - 0.7034186147 * m3 + 1.707614701 * s3),
    }


def normalize_hue(h):
    return ((h % 360) + 360) % 360


def oklab_to_oklch(lab):
    C = math.hypot(lab["a"], lab["b"])
    h = 0 if C < 1e-6 else normalize_hue(math.degrees(math.atan2(lab["b"], lab["a"])))
    return {"L": lab["L"], "C": C, "h": h}


def rgb_to_oklch(rgb):
    return oklab_to_oklch(rgb_to_oklab(rgb))


def oklch_to_oklab(lch):
    rad = math.radians(lch["h"])
    return {"L": lch["L"], "a": lch["C"] * math.cos(rad), "b": lch["C"] * math.sin(rad)}


def in_srgb_gamut(rgb, eps=1e-4):
    return all(-eps <= rgb[k] <= 1 + eps for k in ("r", "g", "b"))


def gamut_map_oklch(lch, alpha=1):
    L = clamp(lch["L"], 0, 1)
    if L <= 0:
        return {"r": 0, "g": 0, "b": 0, "a": alpha}
    if L >= 1:
        return {"r": 1, "g": 1, "b": 1, "a": alpha}
    h = normalize_hue(lch["h"])
    target_c = max(0, lch["C"])
    direct = oklab_to_unclamped_rgb(oklch_to_oklab({"L": L, "C": target_c, "h": h}))
    if in_srgb_gamut(direct):
        return {k: clamp(direct[k], 0, 1) for k in ("r", "g", "b")} | {"a": alpha}
    low, high = 0, target_c
    for _ in range(24):
        mid = 0.5 * (low + high)
        if in_srgb_gamut(oklab_to_unclamped_rgb(oklch_to_oklab({"L": L, "C": mid, "h": h}))):
            low = mid
        else:
            high = mid
    mapped = oklab_to_unclamped_rgb(oklch_to_oklab({"L": L, "C": low, "h": h}))
    return {k: clamp(mapped[k], 0, 1) for k in ("r", "g", "b")} | {"a": alpha}


def oklab_to_rgb(lab, alpha=1):
    return gamut_map_oklch(oklab_to_oklch(lab), alpha)


def mix_oklab(c1, c2, weight, alpha=1):
    t = clamp(weight, 0, 1)
    lab1, lab2 = rgb_to_oklab(c1), rgb_to_oklab(c2)
    return oklab_to_rgb({k: lab1[k] + (lab2[k] - lab1[k]) * t for k in ("L", "a", "b")}, alpha)


def adjust_oklch(base, L=None, dL=None, C=None, scaleC=None, minC=None, maxC=None, h=None, alpha=None):
    lch = rgb_to_oklch(base)
    target_l = L if L is not None else lch["L"] + (dL or 0)
    target_c = C if C is not None else lch["C"] * (scaleC if scaleC is not None else 1)
    if minC is not None:
        target_c = max(minC, target_c)
    if maxC is not None:
        target_c = min(maxC, target_c)
    target_h = h if h is not None else lch["h"]
    return gamut_map_oklch({"L": clamp(target_l, 0, 1), "C": target_c, "h": target_h},
                           base["a"] if alpha is None else alpha)


def relative_luminance(c):
    return (0.2126 * srgb_to_linear(c["r"]) + 0.7152 * srgb_to_linear(c["g"])
            + 0.0722 * srgb_to_linear(c["b"]))


def contrast_ratio(fg, bg):
    l1, l2 = relative_luminance(fg), relative_luminance(bg)
    return (max(l1, l2) + 0.05) / (min(l1, l2) + 0.05)


def ensure_contrast_oklch(fg, bg, min_ratio, is_dark_bg):
    if contrast_ratio(fg, bg) >= min_ratio:
        return fg
    lch = rgb_to_oklch(fg)
    if is_dark_bg:
        low, high = lch["L"], 1
    else:
        low, high = 0, lch["L"]
    for _ in range(20):
        mid = 0.5 * (low + high)
        candidate = gamut_map_oklch({"L": mid, "C": lch["C"], "h": lch["h"]}, fg["a"])
        if contrast_ratio(candidate, bg) >= min_ratio:
            if is_dark_bg:
                high = mid
            else:
                low = mid
        else:
            if is_dark_bg:
                low = mid
            else:
                high = mid
    best_l = high if is_dark_bg else low
    return gamut_map_oklch({"L": best_l, "C": lch["C"], "h": lch["h"]}, fg["a"])


def parse_color(value):
    value = value.strip()
    if value.startswith("#"):
        clean = value[1:]
        if len(clean) in (3, 4):
            clean = "".join(c * 2 for c in clean)
        num = int(clean[:6], 16)
        a = int(clean[6:8], 16) / 255 if len(clean) == 8 else 1
        return {"r": ((num >> 16) & 255) / 255, "g": ((num >> 8) & 255) / 255, "b": (num & 255) / 255, "a": a}
    if value.startswith("rgb"):
        inner = value[value.index("(") + 1:value.index(")")]
        parts = [p.strip() for p in inner.split(",")]
        return {"r": float(parts[0]) / 255, "g": float(parts[1]) / 255, "b": float(parts[2]) / 255,
                "a": float(parts[3]) if len(parts) > 3 else 1}
    raise ValueError(f"Unsupported color format: {value}")


def to_hex(c):
    def hex_byte(v):
        return format(round(clamp(v, 0, 1) * 255), "02x")
    return f"#{hex_byte(c['r'])}{hex_byte(c['g'])}{hex_byte(c['b'])}"


def fmt(n):
    # JS `Number(n.toFixed(4)).toString()`: four decimals, trailing zeros trimmed.
    s = f"{n:.4f}".rstrip("0").rstrip(".")
    return s if s not in ("", "-0") else "0"


def swift_rgba(c):
    lch = rgb_to_oklch(c)
    comment = f"{to_hex(c)} · oklch({fmt(lch['L'])} {fmt(lch['C'])} {round(lch['h'])}deg)"
    if abs(c["a"] - 1) < 0.0001:
        return f"ThemeRGBA(r: {fmt(c['r'])}, g: {fmt(c['g'])}, b: {fmt(c['b'])}) /* {comment} */"
    return f"ThemeRGBA(r: {fmt(c['r'])}, g: {fmt(c['g'])}, b: {fmt(c['b'])}, a: {fmt(c['a'])}) /* {comment} */"


def resolve_variant(seeds, is_dark, indent, skin=None, orb=None):
    canvas = parse_color(seeds["background-base"])
    canvas_weak = parse_color(seeds["background-weak"])
    canvas_lch = rgb_to_oklch(canvas)

    # 1. Code band.
    raw_surface_base = parse_color(seeds["surface-base"])
    raw_raised_base = parse_color(seeds["surface-raised-base"])
    candidate_band = raw_raised_base if abs(rgb_to_oklch(raw_surface_base)["L"] - canvas_lch["L"]) < 0.015 else raw_surface_base
    band_lch = rgb_to_oklch(candidate_band)
    code_band = candidate_band if abs(band_lch["L"] - canvas_lch["L"]) >= 0.032 else adjust_oklch(canvas, dL=0.042 if is_dark else -0.034)

    # 2. User bubble and Increase Contrast surface.
    raw_bubble = parse_color(seeds["surface-weak"])
    bubble_lch = rgb_to_oklch(raw_bubble)
    user_bubble = raw_bubble if abs(bubble_lch["L"] - canvas_lch["L"]) >= 0.055 else adjust_oklch(
        raw_bubble, L=clamp(canvas_lch["L"] + (0.068 if is_dark else -0.058), 0, 1))

    raw_strong_surface = parse_color(seeds["surface-weaker"])
    strong_surface_lch = rgb_to_oklch(raw_strong_surface)
    user_bubble_lch = rgb_to_oklch(user_bubble)
    surface_strong = raw_strong_surface if abs(strong_surface_lch["L"] - user_bubble_lch["L"]) >= 0.028 else adjust_oklch(
        user_bubble, dL=0.042 if is_dark else -0.038)

    # 3. Text hierarchy.
    text = ensure_contrast_oklch(parse_color(seeds["text-base"]), canvas, 7.0, is_dark)
    body_text = ensure_contrast_oklch(mix_oklab(canvas, text, 0.92), canvas, 4.5, is_dark)
    raw_text_strong = parse_color(seeds["text-strong"])
    text_strong_lch = rgb_to_oklch(raw_text_strong)
    text_strong = adjust_oklch(raw_text_strong,
                               L=max(text_strong_lch["L"], 0.965) if is_dark else min(text_strong_lch["L"], 0.14),
                               scaleC=0.85)
    text_weak = ensure_contrast_oklch(parse_color(seeds["text-weak"]), canvas, 4.2, is_dark)
    text_tertiary = mix_oklab(canvas, text_weak, 0.64)

    # 4. Borders.
    border = parse_color(seeds["border-base"])
    border_strong = parse_color(seeds["border-strong-base"])

    # 5. Accent & link.
    raw_primary = parse_color(seeds["primary"])
    raw_link = parse_color(seeds["markdown-link"])
    link = ensure_contrast_oklch(raw_link, canvas, 4.5, is_dark)
    primary_lch = rgb_to_oklch(raw_primary)
    if not is_dark and primary_lch["L"] > 0.78:
        link_lch = rgb_to_oklch(link)
        accent = adjust_oklch(link, L=clamp(link_lch["L"], 0.45, 0.56), minC=0.14, maxC=0.19)
    else:
        accent = ensure_contrast_oklch(raw_primary, canvas, 3.2, is_dark)

    # 6. Syntax tokens.
    syntax_keyword = ensure_contrast_oklch(parse_color(seeds["syntax-keyword"]), code_band, 4.2, is_dark)
    syntax_string = ensure_contrast_oklch(parse_color(seeds["syntax-string"]), code_band, 4.2, is_dark)
    syntax_number = ensure_contrast_oklch(parse_color(seeds["syntax-primitive"]), code_band, 4.2, is_dark)
    syntax_comment = ensure_contrast_oklch(parse_color(seeds["syntax-comment"]), code_band, 3.2, is_dark)
    syntax_type = ensure_contrast_oklch(parse_color(seeds["syntax-type"]), code_band, 4.2, is_dark)

    # 7. Diffs.
    raw_add_text = parse_color(seeds["text-diff-add-base"])
    raw_del_text = parse_color(seeds["text-diff-delete-base"])
    add_lch = rgb_to_oklch(raw_add_text)
    del_lch = rgb_to_oklch(raw_del_text)
    diff_added_text = ensure_contrast_oklch(gamut_map_oklch({
        "L": clamp(add_lch["L"], 0.76, 0.86) if is_dark else clamp(add_lch["L"], 0.34, 0.46),
        "C": clamp(add_lch["C"], 0.11, 0.17), "h": add_lch["h"]}), code_band, 4.5, is_dark)
    diff_removed_text = ensure_contrast_oklch(gamut_map_oklch({
        "L": clamp(del_lch["L"], 0.74, 0.84) if is_dark else clamp(del_lch["L"], 0.36, 0.48),
        "C": clamp(del_lch["C"], 0.12, 0.18), "h": del_lch["h"]}), code_band, 4.5, is_dark)

    band_lch = rgb_to_oklch(code_band)
    diff_added_fill = gamut_map_oklch({
        "L": clamp(band_lch["L"] + 0.045, 0.22, 0.31) if is_dark else clamp(band_lch["L"] - 0.032, 0.89, 0.95),
        "C": 0.048 if is_dark else 0.042, "h": add_lch["h"]})
    diff_removed_fill = gamut_map_oklch({
        "L": clamp(band_lch["L"] + 0.042, 0.22, 0.31) if is_dark else clamp(band_lch["L"] - 0.032, 0.90, 0.955),
        "C": 0.052 if is_dark else 0.042, "h": del_lch["h"]})
    glass_added_fill = gamut_map_oklch({"L": 0.74 if is_dark else 0.52, "C": 0.145, "h": add_lch["h"]}, 0.16)
    glass_removed_fill = gamut_map_oklch({"L": 0.68 if is_dark else 0.50, "C": 0.155, "h": del_lch["h"]}, 0.14)

    # 8. Picker swatch.
    swatch_canvas = adjust_oklch(canvas,
                                 L=clamp(canvas_lch["L"], 0.175, 0.24) if is_dark else clamp(canvas_lch["L"], 0.945, 0.985),
                                 maxC=0.045 if is_dark else 0.025)
    swatch_canvas_lch = rgb_to_oklch(swatch_canvas)
    swatch_ring = adjust_oklch(swatch_canvas,
                               L=swatch_canvas_lch["L"] + 0.22 if is_dark else swatch_canvas_lch["L"] - 0.16,
                               C=min(swatch_canvas_lch["C"] * 1.05, 0.038))
    accent_dot_lch = rgb_to_oklch(accent)
    swatch_accent = gamut_map_oklch({"L": 0.78 if is_dark else 0.52,
                                     "C": clamp(accent_dot_lch["C"], 0.125, 0.165), "h": accent_dot_lch["h"]})

    if skin:
        said = {k: parse_color(v) for k, v in skin.items()}
        canvas, canvas_weak, user_bubble = said["ground"], said["card"], said["raised"]
        text, text_weak, text_tertiary = said["text"], said["second"], said["faint"]
        border, accent, link = said["line"], said["accent"], said["link"]
        border_strong = said["faint"]
        diff_added_text = ensure_contrast_oklch(said["added"], code_band, 4.5, is_dark)
        diff_removed_text = ensure_contrast_oklch(said["removed"], code_band, 4.5, is_dark)
        # A grey accent keeps a grey dot.
        swatch_accent = adjust_oklch(accent, L=0.78 if is_dark else 0.52)

    if orb:
        # Ink and silver are their own dot, not a grey made from them.
        swatch_accent = accent

    fields = [
        ("canvas", canvas), ("canvasWeak", canvas_weak), ("codeBand", code_band),
        ("userBubble", user_bubble), ("surfaceStrong", surface_strong),
        ("text", text), ("bodyText", body_text), ("textStrong", text_strong),
        ("textWeak", text_weak), ("textTertiary", text_tertiary),
        ("border", border), ("borderStrong", border_strong),
        ("accent", accent), ("link", link),
        ("syntaxKeyword", syntax_keyword), ("syntaxString", syntax_string),
        ("syntaxNumber", syntax_number), ("syntaxComment", syntax_comment), ("syntaxType", syntax_type),
        ("diffAddedFill", diff_added_fill), ("diffRemovedFill", diff_removed_fill),
        ("glassDiffAddedFill", glass_added_fill), ("glassDiffRemovedFill", glass_removed_fill),
        ("diffAddedText", diff_added_text), ("diffRemovedText", diff_removed_text),
        ("swatchCanvas", swatch_canvas), ("swatchRing", swatch_ring), ("swatchAccent", swatch_accent),
    ]
    lines = [f"{indent}ThemeVariant("]
    for i, (name, color) in enumerate(fields):
        comma = "," if i < len(fields) - 1 else ""
        lines.append(f"{indent}  {name}: {swift_rgba(color)}{comma}")
    if skin:
        lines[-1] += ","
        lines.append(f"{indent}  states: ThemeStates(")
        states = [("done", "done"), ("waiting", "waiting"), ("stopped", "stopped"), ("note", "note")]
        for i, (name, key) in enumerate(states):
            comma = "," if i < len(states) - 1 else ""
            lines.append(f"{indent}    {name}: {swift_rgba(said[key])}{comma}")
        lines.append(f"{indent}  )")
    if orb:
        lines[-1] += ","
        lines.append(f"{indent}  orb: {swift_rgba(parse_color(orb))}")
    lines.append(f"{indent})")
    return "\n".join(lines)


# The RHOBEAR house look (`tokens.css` in rhobear-design), as generate-themes
# seed keys. Light is the plain ground; night is a neutral near-black.
LIGHT_SEEDS = {
    "background-base": "#ffffff",            # --rb-ground
    "background-weak": "#f5f5f7",            # --rb-ground-2
    "surface-base": "#f5f5f7",               # --rb-card
    "surface-raised-base": "#ffffff",        # --rb-field
    "surface-weak": "#e8e8ed",               # --rb-press
    "surface-weaker": "#e2e2e8",             # one step past --rb-press
    "text-base": "#1d1d1f",                  # --rb-ink
    "text-strong": "#000000",                # crisp extreme (generator clamps L <= 0.14)
    "text-weak": "#6e6e73",                  # --rb-muted
    "border-base": "rgba(0, 0, 0, .08)",     # --rb-line
    "border-strong-base": "rgba(0, 0, 0, .18)",
    "primary": "#1d1d1f",                    # --rb-fill: ink
    "markdown-link": "#1f6fae",              # --rb-blue: a link in a text, something new
    "syntax-keyword": "#8a38c8",             # as on Android
    "syntax-string": "#13703b",              # --rb-green
    "syntax-primitive": "#8b6213",           # --rb-amber
    "syntax-comment": "#86868b",             # --rb-soft
    "syntax-type": "#1f6fae",                # --rb-blue
    "text-diff-add-base": "#13703b",         # --rb-green
    "text-diff-delete-base": "#bd3d3d",      # --rb-red
}

NIGHT_SEEDS = {
    "background-base": "#121212",            # --rb-ground
    "background-weak": "#1d1d1d",            # --rb-ground-2
    "surface-base": "#1d1d1d",               # --rb-card
    "surface-raised-base": "#2b2b2b",        # --rb-press
    "surface-weak": "#2b2b2b",               # --rb-press
    "surface-weaker": "#3a3a3a",             # one step past --rb-press
    "text-base": "#f5f5f7",                  # --rb-ink
    "text-strong": "#ffffff",                # crisp extreme (generator clamps L >= 0.965)
    "text-weak": "#b7b7b7",                  # --rb-muted
    "border-base": "rgba(255, 255, 255, .1)",   # --rb-line
    "border-strong-base": "rgba(255, 255, 255, .2)",
    "primary": "#c6c8cd",                    # --rb-fill: silver, never a white slab
    "markdown-link": "#9ad8ff",              # --rb-blue
    "syntax-keyword": "#d3a6f2",             # as on Android
    "syntax-string": "#8de4ab",              # --rb-green
    "syntax-primitive": "#ffd187",           # --rb-amber
    "syntax-comment": "#8c8c8c",             # --rb-soft
    "syntax-type": "#9ad8ff",                # --rb-blue
    "text-diff-add-base": "#8de4ab",         # --rb-green
    "text-diff-delete-base": "#ff9e9e",      # --rb-red
}


# The same look with violet buttons and chips: a choice in Settings › Appearance.
VIOLET_LIGHT_SEEDS = {
    "background-base": "#ffffff",            # --rb-ground
    "background-weak": "#f5f5f7",            # --rb-ground-2
    "surface-base": "#f5f5f7",               # --rb-card
    "surface-raised-base": "#ffffff",        # --rb-field
    "surface-weak": "#e8e8ed",               # --rb-press
    "surface-weaker": "#e2e2e8",             # one step past --rb-press
    "text-base": "#1d1d1f",                  # --rb-ink
    "text-strong": "#000000",                # crisp extreme (generator clamps L <= 0.14)
    "text-weak": "#6e6e73",                  # --rb-muted
    "border-base": "rgba(0, 0, 0, .08)",     # --rb-line
    "border-strong-base": "rgba(0, 0, 0, .18)",
    "primary": "#5a46c8",                    # --rb-accent
    "markdown-link": "#5a46c8",              # --rb-accent
    "syntax-keyword": "#5a46c8",             # the one accent
    "syntax-string": "#13703b",              # --rb-green
    "syntax-primitive": "#8b6213",           # --rb-amber
    "syntax-comment": "#86868b",             # --rb-soft
    "syntax-type": "#1f6fae",                # --rb-blue
    "text-diff-add-base": "#13703b",         # --rb-green
    "text-diff-delete-base": "#bd3d3d",      # --rb-red
}

VIOLET_NIGHT_SEEDS = {
    "background-base": "#121212",            # --rb-ground
    "background-weak": "#1d1d1d",            # --rb-ground-2
    "surface-base": "#1d1d1d",               # --rb-card
    "surface-raised-base": "#2b2b2b",        # --rb-press
    "surface-weak": "#2b2b2b",               # --rb-press
    "surface-weaker": "#3a3a3a",             # one step past --rb-press
    "text-base": "#f5f5f7",                  # --rb-ink
    "text-strong": "#ffffff",                # crisp extreme (generator clamps L >= 0.965)
    "text-weak": "#b7b7b7",                  # --rb-muted
    "border-base": "rgba(255, 255, 255, .1)",   # --rb-line
    "border-strong-base": "rgba(255, 255, 255, .2)",
    "primary": "#a9a3ff",                    # --rb-accent
    "markdown-link": "#a9a3ff",              # --rb-accent
    "syntax-keyword": "#a9a3ff",             # the one accent
    "syntax-string": "#8de4ab",              # --rb-green
    "syntax-primitive": "#ffd187",           # --rb-amber
    "syntax-comment": "#8c8c8c",             # --rb-soft
    "syntax-type": "#9ad8ff",                # --rb-blue
    "text-diff-add-base": "#8de4ab",         # --rb-green
    "text-diff-delete-base": "#ff9e9e",      # --rb-red
}


def skin_seeds(c):
    return {
        "background-base": c["ground"], "background-weak": c["card"],
        "surface-base": c["card"], "surface-raised-base": c["raised"],
        "surface-weak": c["raised"], "surface-weaker": c["selected"],
        "text-base": c["text"], "text-strong": c["text"], "text-weak": c["second"],
        "border-base": c["line"], "border-strong-base": c["faint"],
        "primary": c["accent"], "markdown-link": c["link"],
        "syntax-keyword": c["link"], "syntax-string": c["done"], "syntax-primitive": c["waiting"],
        "syntax-comment": c["faint"], "syntax-type": c["note"],
        "text-diff-add-base": c["added"], "text-diff-delete-base": c["removed"],
    }


def write_skins():
    with open(SKINS, encoding="utf-8") as f:
        skins = json.load(f)
    blocks = []
    for key in ("graphite", "pink", "clear"):
        skin = skins[key]
        title = "Clear Colors" if key == "clear" else skin["name"]
        light = resolve_variant(skin_seeds(skin["day"]), False, "    ", skin["day"]).lstrip()
        dark = resolve_variant(skin_seeds(skin["night"]), True, "    ", skin["night"]).lstrip()
        blocks.append(f"""  static let {key} = ThemeDefinition(
    id: .{key},
    title: "{title}",
    light: {light},
    dark: {dark}
  )
""")
    source = """// Generated by scripts/generate-openrho-theme.py from shared/skins/skins.json.
// Do not edit by hand; run the script to regenerate.

import Foundation

/// The house skins: Graphite, Pink, and Clear Colors for people who see
/// colours badly. Each brings its own state colours.
nonisolated extension ThemePalette {
""" + "\n".join(blocks) + "}\n"
    with open(SKINS_OUTPUT, "w", encoding="utf-8", newline="\n") as f:
        f.write(source)
    print(f"Wrote {os.path.relpath(SKINS_OUTPUT, REPO_ROOT)}")


def main():
    # The orb keeps its violet: colour comes from it, not from the buttons.
    light = resolve_variant(LIGHT_SEEDS, is_dark=False, indent="    ", orb="#5a46c8").lstrip()
    dark = resolve_variant(NIGHT_SEEDS, is_dark=True, indent="    ", orb="#a9a3ff").lstrip()
    violet_light = resolve_variant(VIOLET_LIGHT_SEEDS, is_dark=False, indent="    ").lstrip()
    violet_dark = resolve_variant(VIOLET_NIGHT_SEEDS, is_dark=True, indent="    ").lstrip()
    source = f"""// Generated by scripts/generate-openrho-theme.py from the RHOBEAR design tokens
// (`tokens.css` in rhobear-design), through the same OKLab/OKLCH pipeline as
// scripts/generate-themes.ts. Do not edit by hand; run the script to regenerate.

import Foundation

nonisolated extension ThemePalette {{
  /// The OpenRho house look: ink buttons on a plain white ground by day,
  /// silver ones on a neutral near-black at night. Colour comes from the orb,
  /// links and what is new.
  static let openrho = ThemeDefinition(
    id: .openrho,
    title: "OpenRho",
    light: {light},
    dark: {dark}
  )

  /// The house look with violet buttons and chips: a choice in Settings › Appearance.
  static let violet = ThemeDefinition(
    id: .violet,
    title: "Violet",
    light: {violet_light},
    dark: {violet_dark}
  )
}}
"""
    with open(OUTPUT, "w", encoding="utf-8", newline="\n") as f:
        f.write(source)
    print(f"Wrote {os.path.relpath(OUTPUT, REPO_ROOT)}")
    write_skins()


if __name__ == "__main__":
    main()
