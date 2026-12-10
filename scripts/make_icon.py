#!/usr/bin/env python3
"""Generate the app icon PNGs from assets/app-icon.jpg.b64.

The repository contains no binary files (the push channel is text-only),
so the source artwork is stored base64-encoded and decoded here before
building (CI does this automatically):

    python3 scripts/make_icon.py
"""
import base64
import io
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "assets" / "app-icon.jpg.b64"
OUT_DIR = (ROOT / "CETWordAtlas" / "Assets.xcassets"
           / "AppIcon.appiconset")
# filename -> pixel size, matching AppIcon.appiconset/Contents.json
ICON_SIZES = {
    "icon-40.png": 40, "icon-60.png": 60, "icon-58.png": 58,
    "icon-87.png": 87, "icon-80.png": 80, "icon-120.png": 120,
    "icon-120-2.png": 120, "icon-180.png": 180, "icon-1024.png": 1024,
}


def main() -> None:
    raw = base64.b64decode(SOURCE.read_text())
    img = Image.open(io.BytesIO(raw)).convert("RGB")
    # The artwork has a small white margin around its rounded corners;
    # crop it away so the iOS corner mask shows artwork, not white.
    w, h = img.size
    inset = int(min(w, h) * 0.045)
    img = img.crop((inset, inset, w - inset, h - inset))
    img = img.resize((1024, 1024), Image.LANCZOS)

    OUT_DIR.mkdir(parents=True, exist_ok=True)
    for filename, pixels in ICON_SIZES.items():
        resized = img if pixels == 1024 else img.resize(
            (pixels, pixels), Image.LANCZOS)
        resized.save(OUT_DIR / filename, "PNG")
    print(f"wrote {len(ICON_SIZES)} icon sizes to {OUT_DIR}")


if __name__ == "__main__":
    main()
