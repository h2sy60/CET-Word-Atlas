#!/usr/bin/env python3
"""Generate the 1024x1024 app icon PNG with PIL.

The repository intentionally contains no binary files, so the icon is
generated before building (CI does this automatically):

    python3 scripts/make_icon.py
"""
import math
import random
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont

SIZE = 1024
OUT_DIR = (Path(__file__).resolve().parent.parent
           / "CETWordAtlas" / "Assets.xcassets" / "AppIcon.appiconset")
# filename -> pixel size, matching AppIcon.appiconset/Contents.json
ICON_SIZES = {
    "icon-40.png": 40, "icon-60.png": 60, "icon-58.png": 58,
    "icon-87.png": 87, "icon-80.png": 80, "icon-120.png": 120,
    "icon-120-2.png": 120, "icon-180.png": 180, "icon-1024.png": 1024,
}

FONT_CANDIDATES = [
    "/System/Library/Fonts/Supplemental/Arial Bold.ttf",
    "/System/Library/Fonts/Helvetica.ttc",
    "/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf",
    "/usr/share/fonts/truetype/liberation/LiberationSans-Bold.ttf",
]


def load_font(size: int) -> ImageFont.FreeTypeFont:
    for path in FONT_CANDIDATES:
        if Path(path).exists():
            return ImageFont.truetype(path, size)
    return ImageFont.load_default(size=size)


def main() -> None:
    img = Image.new("RGB", (SIZE, SIZE))
    draw = ImageDraw.Draw(img, "RGBA")

    # Vertical deep-space gradient.
    top = (10, 13, 41)
    bottom = (4, 31, 56)
    for y in range(SIZE):
        t = y / SIZE
        color = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
        draw.line([(0, y), (SIZE, y)], fill=color)

    # Stars.
    rng = random.Random(46)
    for _ in range(220):
        x, y = rng.uniform(0, SIZE), rng.uniform(0, SIZE)
        r = rng.uniform(1.2, 4.2)
        alpha = rng.randint(70, 230)
        draw.ellipse([x - r, y - r, x + r, y + r], fill=(255, 255, 255, alpha))

    # Constellation lines behind the letters.
    points = [(180, 300), (360, 190), (560, 270), (760, 180), (870, 330),
              (700, 470), (470, 430), (260, 520)]
    draw.line(points, fill=(94, 234, 212, 110), width=5, joint="curve")
    for x, y in points:
        draw.ellipse([x - 10, y - 10, x + 10, y + 10], fill=(153, 246, 228, 235))

    # Big star above the text.
    cx, cy, outer, inner = SIZE // 2, 330, 120, 48
    star = []
    for i in range(10):
        radius = outer if i % 2 == 0 else inner
        angle = -math.pi / 2 + i * math.pi / 5
        star.append((cx + radius * math.cos(angle), cy + radius * math.sin(angle)))
    draw.polygon(star, fill=(250, 204, 21, 255))

    # Letters.
    font_big = load_font(300)
    draw.text((SIZE // 2, 640), "CET", font=font_big, anchor="mm",
              fill=(255, 255, 255, 255))
    font_small = load_font(150)
    draw.text((SIZE // 2, 850), "4 · 6", font=font_small, anchor="mm",
              fill=(94, 234, 212, 255))

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for filename, pixels in ICON_SIZES.items():
        resized = img if pixels == SIZE else img.resize(
            (pixels, pixels), Image.LANCZOS)
        resized.save(OUT_DIR / filename, "PNG")
    print(f"wrote {len(ICON_SIZES)} icon sizes to {OUT_DIR}")


if __name__ == "__main__":
    main()
