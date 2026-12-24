#!/usr/bin/env python3
"""Build the transparent PORTIX master icon and macOS AppIcon set."""

from __future__ import annotations

import colorsys
import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter


ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "icon" / "极简终端蓝牙图标.png"
MASTER = ROOT / "icon" / "PORTIX-icon-1024.png"
ICONSET = ROOT / "PORTIX" / "Resources" / "Assets.xcassets" / "AppIcon.appiconset"

CANVAS = 1024
TILE_SIZE = 824
TILE_X = 100
TILE_Y = 78
TILE_RADIUS = 184
THEME_GREEN = (163, 230, 53)  # PortixColors.accent / #A3E635
BLUE_BADGE_CENTER = (950, 585)
BLUE_BADGE_RADIUS = 150


def rounded_mask(size: int, radius: int, inset: int = 0) -> Image.Image:
    scale = 4
    mask = Image.new("L", (size * scale, size * scale), 0)
    draw = ImageDraw.Draw(mask)
    padding = inset * scale
    draw.rounded_rectangle(
        (padding, padding, size * scale - 1 - padding, size * scale - 1 - padding),
        radius=radius * scale,
        fill=255,
    )
    return mask.resize((size, size), Image.Resampling.LANCZOS)


def shadow_layer(mask: Image.Image, blur: float, offset_y: int, opacity: float) -> Image.Image:
    canvas_mask = Image.new("L", (CANVAS, CANVAS), 0)
    canvas_mask.paste(mask, (TILE_X, TILE_Y + offset_y))
    canvas_mask = canvas_mask.filter(ImageFilter.GaussianBlur(blur))
    canvas_mask = canvas_mask.point(lambda value: round(value * opacity))
    layer = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    layer.putalpha(canvas_mask)
    return layer


def recolor_blue_bluetooth_badge(image: Image.Image) -> Image.Image:
    """Map the blue badge gradient to PORTIX lime while retaining its shading."""
    result = image.convert("RGB")
    pixels = result.load()

    source_blue = (23, 92, 242)
    source_h, source_s, source_v = colorsys.rgb_to_hsv(
        *(channel / 255 for channel in source_blue)
    )
    target_h, target_s, target_v = colorsys.rgb_to_hsv(
        *(channel / 255 for channel in THEME_GREEN)
    )
    saturation_scale = target_s / source_s
    value_scale = target_v / source_v

    cx, cy = BLUE_BADGE_CENTER
    radius_squared = BLUE_BADGE_RADIUS * BLUE_BADGE_RADIUS
    for y in range(cy - BLUE_BADGE_RADIUS, cy + BLUE_BADGE_RADIUS + 1):
        for x in range(cx - BLUE_BADGE_RADIUS, cx + BLUE_BADGE_RADIUS + 1):
            if (x - cx) ** 2 + (y - cy) ** 2 > radius_squared:
                continue

            red, green, blue = pixels[x, y]
            hue, saturation, value = colorsys.rgb_to_hsv(
                red / 255,
                green / 255,
                blue / 255,
            )
            if not (
                0.52 <= hue <= 0.72
                and saturation >= 0.025
                and value >= 0.25
                and blue > red + 2
                and blue > green
            ):
                continue

            recolored = colorsys.hsv_to_rgb(
                target_h,
                min(1.0, saturation * saturation_scale),
                min(1.0, value * value_scale),
            )
            pixels[x, y] = tuple(round(channel * 255) for channel in recolored)

    return result


def main() -> None:
    source = recolor_blue_bluetooth_badge(Image.open(SOURCE))
    source.save(SOURCE, format="PNG", optimize=True)

    # Crop the supplied rounded-square tile itself, excluding the surrounding
    # off-white backdrop. The crop is supersampled to the final macOS icon tile.
    tile_crop = source.crop((440, 151, 1095, 800)).convert("RGBA")
    tile = tile_crop.resize((TILE_SIZE, TILE_SIZE), Image.Resampling.LANCZOS)
    tile.putalpha(rounded_mask(TILE_SIZE, TILE_RADIUS))

    shadow_mask = rounded_mask(TILE_SIZE, TILE_RADIUS)
    canvas = Image.new("RGBA", (CANVAS, CANVAS), (0, 0, 0, 0))
    canvas = Image.alpha_composite(
        canvas,
        shadow_layer(shadow_mask, blur=22, offset_y=18, opacity=0.18),
    )
    canvas = Image.alpha_composite(
        canvas,
        shadow_layer(shadow_mask, blur=5, offset_y=4, opacity=0.10),
    )
    canvas.alpha_composite(tile, (TILE_X, TILE_Y))

    MASTER.parent.mkdir(parents=True, exist_ok=True)
    canvas.save(MASTER, format="PNG", optimize=True)

    ICONSET.mkdir(parents=True, exist_ok=True)
    variants = [
        ("icon_16x16.png", 16, "1x", "16x16"),
        ("icon_16x16@2x.png", 32, "2x", "16x16"),
        ("icon_32x32.png", 32, "1x", "32x32"),
        ("icon_32x32@2x.png", 64, "2x", "32x32"),
        ("icon_128x128.png", 128, "1x", "128x128"),
        ("icon_128x128@2x.png", 256, "2x", "128x128"),
        ("icon_256x256.png", 256, "1x", "256x256"),
        ("icon_256x256@2x.png", 512, "2x", "256x256"),
        ("icon_512x512.png", 512, "1x", "512x512"),
        ("icon_512x512@2x.png", 1024, "2x", "512x512"),
    ]

    images = []
    for filename, pixels, scale, point_size in variants:
        resized = canvas.resize((pixels, pixels), Image.Resampling.LANCZOS)
        resized.save(ICONSET / filename, format="PNG", optimize=True)
        images.append(
            {
                "filename": filename,
                "idiom": "mac",
                "scale": scale,
                "size": point_size,
            }
        )

    contents = {
        "images": images,
        "info": {"author": "xcode", "version": 1},
    }
    (ICONSET / "Contents.json").write_text(
        json.dumps(contents, indent=2) + "\n",
        encoding="utf-8",
    )

    print(f"master: {MASTER}")
    print(f"iconset: {ICONSET}")


if __name__ == "__main__":
    main()
