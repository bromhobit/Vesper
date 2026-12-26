#!/usr/bin/env python3
"""
Generate original, non-Telegram Vesper iOS app icons (strictly RGB PNG, no alpha).

Variants:
  - AppIcon.appiconset      (Primary: Twilight Indigo + Warm Dusk Amber Evening Star)
  - VesperDark.appiconset   (Alternate: Obsidian Slate + Cool Silver Evening Star)
  - VesperAMOLED.appiconset (Alternate: True #000000 OLED + Hairline Amber/White Star)
  - VesperMinimal.appiconset(Alternate: Flat Matte Charcoal + Monochrome Star & V)

Also writes `Resources/AlternateIcons/` flat @2x/@3x PNGs for direct
`CFBundleAlternateIcons` registration and `Resources/AlternateIcons.plist`.

Design note: Completely original "evening star" (Vesper) geometric mark —
NO paper plane, NO Telegram colors or motifs.
"""

from __future__ import annotations

import json
import math
import plistlib
from pathlib import Path
from typing import Tuple

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

ROOT = Path(__file__).resolve().parent
ASSETS_DIR = ROOT / "Assets.xcassets"
ALT_DIR = ROOT / "AlternateIcons"

# Supersampled canvas for crisp anti-aliasing.
MASTER_SIZE = 1024
RENDER_SCALE = 2
CANVAS = MASTER_SIZE * RENDER_SCALE

# Standard iOS AppIcon slot definitions (iPhone + iPad + Marketing).
IOS_ICON_SLOTS = [
    ("iphone", "20x20", "2x", 40),
    ("iphone", "20x20", "3x", 60),
    ("iphone", "29x29", "2x", 58),
    ("iphone", "29x29", "3x", 87),
    ("iphone", "40x40", "2x", 80),
    ("iphone", "40x40", "3x", 120),
    ("iphone", "60x60", "2x", 120),
    ("iphone", "60x60", "3x", 180),
    ("ipad", "20x20", "1x", 20),
    ("ipad", "20x20", "2x", 40),
    ("ipad", "29x29", "1x", 29),
    ("ipad", "29x29", "2x", 58),
    ("ipad", "40x40", "1x", 40),
    ("ipad", "40x40", "2x", 80),
    ("ipad", "76x76", "1x", 76),
    ("ipad", "76x76", "2x", 152),
    ("ipad", "83.5x83.5", "2x", 167),
    ("ios-marketing", "1024x1024", "1x", 1024),
]

ALT_ICON_NAMES = ["VesperDark", "VesperAMOLED", "VesperMinimal"]


def lerp_color(c0: Tuple[int, int, int], c1: Tuple[int, int, int], t: np.ndarray) -> np.ndarray:
    t = np.clip(t, 0.0, 1.0)[..., None]
    a = np.array(c0, dtype=np.float32)
    b = np.array(c1, dtype=np.float32)
    return a * (1.0 - t) + b * t


def make_twilight_background(
    size: int,
    top: Tuple[int, int, int],
    mid: Tuple[int, int, int],
    bottom: Tuple[int, int, int],
    glow_color: Tuple[int, int, int] | None,
    glow_strength: float = 0.0,
) -> Image.Image:
    y = np.linspace(0.0, 1.0, size, dtype=np.float32)[:, None]
    x = np.linspace(0.0, 1.0, size, dtype=np.float32)[None, :]

    upper = lerp_color(top, mid, y / 0.62)
    lower = lerp_color(mid, bottom, (y - 0.62) / 0.38)
    rgb = np.where((y < 0.62)[..., None], upper, lower)

    # Subtle radial dusk glow anchored near the lower horizon vertex.
    if glow_color is not None and glow_strength > 0.0:
        dx = x - 0.5
        dy = (y - 0.64) * 1.15
        dist2 = dx * dx + dy * dy
        glow = np.exp(-dist2 / 0.14) * glow_strength
        g = np.array(glow_color, dtype=np.float32)
        rgb = rgb * (1.0 - glow[..., None]) + g * glow[..., None]

    # Gentle upper vignette for optical depth.
    vx = (x - 0.5) * 1.3
    vy = (y - 0.45) * 1.3
    vign = np.clip(1.0 - 0.18 * (vx * vx + vy * vy), 0.78, 1.0)
    rgb = np.clip(rgb * vign[..., None], 0.0, 255.0).astype(np.uint8)
    return Image.fromarray(rgb, mode="RGB")


def astroid_star_points(
    cx: float,
    cy: float,
    outer_r: float,
    inner_r: float,
    steps: int = 160,
    curve_power: float = 2.2,
) -> list[Tuple[float, float]]:
    """Razor-sharp 4-pointed evening star with graceful concave flanks."""
    pts: list[Tuple[float, float]] = []
    # Four cardinal spikes connected by smooth concave quadratic arcs.
    tips = [
        (cx, cy - outer_r),  # top
        (cx + outer_r, cy),  # right
        (cx, cy + outer_r),  # bottom
        (cx - outer_r, cy),  # left
    ]
    # Control points pull inward symmetrically toward center for crisp sparkle waist.
    waist = inner_r * 0.85
    ctrls = [
        (cx + waist, cy - waist),
        (cx + waist, cy + waist),
        (cx - waist, cy + waist),
        (cx - waist, cy - waist),
    ]
    seg = max(8, steps // 4)
    for i in range(4):
        p0 = tips[i]
        p1 = ctrls[i]
        p2 = tips[(i + 1) % 4]
        for j in range(seg):
            t = j / seg
            u = 1.0 - t
            # Slight cubic shaping via power curve preserves razor needle tips.
            x = u * u * p0[0] + 2.0 * u * t * p1[0] + t * t * p2[0]
            y = u * u * p0[1] + 2.0 * u * t * p1[1] + t * t * p2[1]
            # Nudge slightly tighter toward center for diamond elegance if curve_power > 2
            if curve_power > 2.0:
                pinch = 1.0 - 0.14 * (4.0 * u * t) * (curve_power - 2.0)
                x = cx + (x - cx) * pinch
                y = cy + (y - cy) * pinch
            pts.append((x, y))
    return pts


def draw_evening_star_mark(
    base: Image.Image,
    v_color: Tuple[int, int, int],
    v_accent: Tuple[int, int, int],
    star_top: Tuple[int, int, int],
    star_bottom: Tuple[int, int, int],
    ring_color: Tuple[int, int, int] | None = None,
    glow_color: Tuple[int, int, int] | None = None,
    glow_radius: float = 0.0,
    minimal: bool = False,
) -> Image.Image:
    s = base.size[0]
    cx = s * 0.5
    canvas = base.convert("RGBA")

    # Optional subtle celestial orbital arc behind the V crest.
    if ring_color is not None:
        arc_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
        ad = ImageDraw.Draw(arc_layer)
        r = s * 0.375
        bbox = [cx - r, s * 0.505 - r, cx + r, s * 0.505 + r]
        ad.arc(bbox, start=208, end=332, fill=(*ring_color, 95), width=max(2, int(s * 0.007)))
        canvas = Image.alpha_composite(canvas, arc_layer)

    # Sculpted geometric "V" twilight cradle (cleanly distinct from Telegram's plane).
    v_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
    vd = ImageDraw.Draw(v_layer)
    if minimal:
        stroke = int(s * 0.062)
        left_top = (s * 0.255, s * 0.435)
        vertex = (s * 0.500, s * 0.785)
        right_top = (s * 0.745, s * 0.435)
        vd.line([left_top, vertex, right_top], fill=(*v_color, 255), width=stroke, joint="curve")
        cap_r = stroke * 0.5
        for px, py in (left_top, right_top):
            vd.ellipse([px - cap_r, py - cap_r, px + cap_r, py + cap_r], fill=(*v_color, 255))
    else:
        # Left facet of stylized architectural V — clean mitered inner & outer vertices.
        left_poly = [
            (s * 0.205, s * 0.420),
            (s * 0.320, s * 0.420),
            (s * 0.500, s * 0.678),
            (s * 0.500, s * 0.812),
        ]
        # Right facet slightly warmer/brighter for crisp duality.
        right_poly = [
            (s * 0.795, s * 0.420),
            (s * 0.680, s * 0.420),
            (s * 0.500, s * 0.678),
            (s * 0.500, s * 0.812),
        ]
        vd.polygon(left_poly, fill=(*v_color, 248))
        vd.polygon(right_poly, fill=(*v_accent, 255))

    canvas = Image.alpha_composite(canvas, v_layer)

    # Crisp 4-point evening star floating inside the upper cradle of the V.
    star_cy = s * 0.355 if not minimal else s * 0.335
    outer_r = s * (0.195 if not minimal else 0.165)
    inner_r = s * (0.042 if not minimal else 0.034)
    star_pts = astroid_star_points(cx, star_cy, outer_r, inner_r, steps=192, curve_power=2.6)

    # Optional soft atmospheric halo around the star.
    if glow_color is not None and glow_radius > 0.0:
        halo = Image.new("RGBA", (s, s), (0, 0, 0, 0))
        hd = ImageDraw.Draw(halo)
        hd.polygon(star_pts, fill=(*glow_color, 195))
        halo = halo.filter(ImageFilter.GaussianBlur(radius=glow_radius * s))
        canvas = Image.alpha_composite(canvas, halo)

    # Gradient-filled star polygon.
    star_mask = Image.new("L", (s, s), 0)
    md = ImageDraw.Draw(star_mask)
    md.polygon(star_pts, fill=255)

    y_norm = np.linspace(0.0, 1.0, s, dtype=np.float32)[:, None]
    y_span = (y_norm - (star_cy - outer_r) / s) / max(1e-5, (2.0 * outer_r) / s)
    y_span = np.broadcast_to(y_span, (s, s))
    star_rgb = np.clip(lerp_color(star_top, star_bottom, y_span), 0.0, 255.0).astype(np.uint8)
    star_img = Image.fromarray(star_rgb, mode="RGB").convert("RGBA")
    star_img.putalpha(star_mask)
    canvas = Image.alpha_composite(canvas, star_img)

    # Tiny companion sparkle on upper right (subtle non-minimal flourish).
    if not minimal:
        mini_pts = astroid_star_points(s * 0.690, s * 0.232, s * 0.046, s * 0.010, steps=128, curve_power=2.4)
        mini_layer = Image.new("RGBA", (s, s), (0, 0, 0, 0))
        ImageDraw.Draw(mini_layer).polygon(mini_pts, fill=(*star_top, 225))
        canvas = Image.alpha_composite(canvas, mini_layer)

    # Return strictly RGB (no alpha channel permitted on iOS app icons).
    return canvas.convert("RGB")


def render_variant(name: str) -> Image.Image:
    if name == "AppIcon":
        bg = make_twilight_background(
            CANVAS,
            top=(11, 16, 38),       # deep midnight indigo
            mid=(28, 34, 82),       # twilight violet-indigo
            bottom=(64, 51, 88),    # dusk plum horizon
            glow_color=(232, 165, 98),
            glow_strength=0.28,
        )
        full = draw_evening_star_mark(
            bg,
            v_color=(196, 204, 232),
            v_accent=(244, 204, 152),
            star_top=(255, 246, 224),
            star_bottom=(244, 184, 110),
            ring_color=(244, 204, 152),
            glow_color=(246, 194, 120),
            glow_radius=0.045,
            minimal=False,
        )
    elif name == "VesperDark":
        bg = make_twilight_background(
            CANVAS,
            top=(10, 12, 18),
            mid=(21, 26, 38),
            bottom=(34, 42, 60),
            glow_color=(150, 174, 220),
            glow_strength=0.14,
        )
        full = draw_evening_star_mark(
            bg,
            v_color=(130, 148, 182),
            v_accent=(202, 214, 238),
            star_top=(242, 246, 255),
            star_bottom=(174, 194, 236),
            ring_color=(156, 176, 214),
            glow_color=(180, 200, 244),
            glow_radius=0.038,
            minimal=False,
        )
    elif name == "VesperAMOLED":
        bg = Image.new("RGB", (CANVAS, CANVAS), (0, 0, 0))
        full = draw_evening_star_mark(
            bg,
            v_color=(218, 218, 224),
            v_accent=(242, 188, 121),
            star_top=(255, 255, 255),
            star_bottom=(242, 188, 121),
            ring_color=(110, 102, 92),
            glow_color=(242, 188, 121),
            glow_radius=0.032,
            minimal=False,
        )
    elif name == "VesperMinimal":
        bg = Image.new("RGB", (CANVAS, CANVAS), (23, 23, 26))
        full = draw_evening_star_mark(
            bg,
            v_color=(240, 240, 242),
            v_accent=(240, 240, 242),
            star_top=(248, 248, 250),
            star_bottom=(226, 226, 230),
            ring_color=None,
            glow_color=None,
            glow_radius=0.0,
            minimal=True,
        )
    else:
        raise ValueError(f"Unknown variant: {name}")

    return full.resize((MASTER_SIZE, MASTER_SIZE), resample=Image.Resampling.LANCZOS).convert("RGB")


def write_appiconset(variant_name: str, master: Image.Image) -> None:
    out_dir = ASSETS_DIR / f"{variant_name}.appiconset"
    out_dir.mkdir(parents=True, exist_ok=True)

    images_meta = []
    for idiom, size_str, scale_str, px in IOS_ICON_SLOTS:
        filename = f"{variant_name}-{idiom}-{size_str.replace('.', '_')}@{scale_str}.png"
        out_path = out_dir / filename
        resized = master if px == MASTER_SIZE else master.resize((px, px), resample=Image.Resampling.LANCZOS)
        resized = resized.convert("RGB")
        resized.save(out_path, format="PNG", optimize=True)
        images_meta.append(
            {
                "filename": filename,
                "idiom": idiom,
                "scale": scale_str,
                "size": size_str,
            }
        )

    contents = {
        "images": images_meta,
        "info": {"author": "vesper-icon-generator", "version": 1},
    }
    (out_dir / "Contents.json").write_text(json.dumps(contents, indent=2) + "\n", encoding="utf-8")


def write_alternate_flat_icons(masters: dict[str, Image.Image]) -> None:
    ALT_DIR.mkdir(parents=True, exist_ok=True)
    alt_dict = {}
    for name in ALT_ICON_NAMES:
        master = masters[name]
        for scale, px in (("2x", 120), ("3x", 180)):
            out = ALT_DIR / f"{name}@{scale}.png"
            master.resize((px, px), resample=Image.Resampling.LANCZOS).convert("RGB").save(
                out, format="PNG", optimize=True
            )
        alt_dict[name] = {
            "CFBundleIconFiles": [name],
            "UIPrerenderedIcon": True,
        }

    plist_obj = {
        "CFBundleIcons": {
            "CFBundlePrimaryIcon": {
                "CFBundleIconName": "AppIcon",
                "UIPrerenderedIcon": True,
            },
            "CFBundleAlternateIcons": alt_dict,
        }
    }
    with (ROOT / "AlternateIcons.plist").open("wb") as f:
        plistlib.dump(plist_obj, f, sort_keys=True)


def verify_outputs() -> int:
    count = 0
    for variant in ["AppIcon", *ALT_ICON_NAMES]:
        appicon_dir = ASSETS_DIR / f"{variant}.appiconset"
        contents = json.loads((appicon_dir / "Contents.json").read_text(encoding="utf-8"))
        for entry in contents["images"]:
            p = appicon_dir / entry["filename"]
            with Image.open(p) as im:
                assert im.mode == "RGB", f"{p}: expected RGB, got {im.mode}"
                expected_base = float(entry["size"].split("x")[0])
                scale = int(entry["scale"].rstrip("x"))
                expected_px = int(round(expected_base * scale))
                assert im.size == (expected_px, expected_px), (
                    f"{p}: expected {(expected_px, expected_px)}, got {im.size}"
                )
            count += 1

    for name in ALT_ICON_NAMES:
        for scale, px in (("2x", 120), ("3x", 180)):
            p = ALT_DIR / f"{name}@{scale}.png"
            with Image.open(p) as im:
                assert im.mode == "RGB", f"{p}: expected RGB, got {im.mode}"
                assert im.size == (px, px), f"{p}: expected {(px, px)}, got {im.size}"
            count += 1
    return count


def main() -> None:
    ASSETS_DIR.mkdir(parents=True, exist_ok=True)
    root_contents = {"info": {"author": "vesper-icon-generator", "version": 1}}
    (ASSETS_DIR / "Contents.json").write_text(json.dumps(root_contents, indent=2) + "\n", encoding="utf-8")

    masters: dict[str, Image.Image] = {}
    for variant in ["AppIcon", *ALT_ICON_NAMES]:
        master = render_variant(variant)
        masters[variant] = master
        write_appiconset(variant, master)
        print(f"Generated {variant}.appiconset ({len(IOS_ICON_SLOTS)} RGB PNG slots)")

    write_alternate_flat_icons(masters)
    verified = verify_outputs()
    print(f"Verified {verified} RGB PNG icon files (mode=RGB, zero alpha, exact dimensions)")


if __name__ == "__main__":
    main()
