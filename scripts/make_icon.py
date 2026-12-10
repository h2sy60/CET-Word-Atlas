#!/usr/bin/env python3
"""Generate the app icon PNGs from assets/app-icon.jpg.b64.

The repository contains no binary files (the push channel is text-only),
so the source artwork is stored base64-encoded and decoded here before
building (CI does this automatically):

    python3 scripts/make_icon.py

Uses PIL when available, otherwise falls back to macOS `sips` so CI
needs no pip install (the runner's Python is externally managed).
"""
import base64
import io
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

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
# The artwork has a small white margin around its rounded corners;
# crop it away so the iOS corner mask shows artwork, not white.
CROP_FRACTION = 0.91


def make_with_pil(raw: bytes) -> bool:
    try:
        from PIL import Image
    except ImportError:
        return False
    img = Image.open(io.BytesIO(raw)).convert("RGB")
    w, h = img.size
    side = int(min(w, h) * CROP_FRACTION)
    left = (w - side) // 2
    top = (h - side) // 2
    img = img.crop((left, top, left + side, top + side))
    img = img.resize((1024, 1024), Image.LANCZOS)
    for filename, pixels in ICON_SIZES.items():
        resized = img if pixels == 1024 else img.resize(
            (pixels, pixels), Image.LANCZOS)
        resized.save(OUT_DIR / filename, "PNG")
    return True


def make_with_sips(raw: bytes) -> bool:
    if shutil.which("sips") is None:
        return False
    with tempfile.TemporaryDirectory() as tmp:
        src = Path(tmp) / "icon.jpg"
        src.write_bytes(raw)
        # Source is square; read its size, then center-crop the margin.
        out = subprocess.run(
            ["sips", "-g", "pixelWidth", str(src)],
            capture_output=True, text=True, check=True).stdout
        width = int(out.split("pixelWidth:")[1].split()[0])
        side = int(width * CROP_FRACTION)
        cropped = Path(tmp) / "cropped.jpg"
        subprocess.run(
            ["sips", "-c", str(side), str(side), str(src),
             "--out", str(cropped)],
            capture_output=True, check=True)
        for filename, pixels in ICON_SIZES.items():
            subprocess.run(
                ["sips", "-z", str(pixels), str(pixels),
                 "-s", "format", "png", str(cropped),
                 "--out", str(OUT_DIR / filename)],
                capture_output=True, check=True)
    return True


def main() -> None:
    raw = base64.b64decode(SOURCE.read_text())
    OUT_DIR.mkdir(parents=True, exist_ok=True)
    if make_with_pil(raw) or make_with_sips(raw):
        print(f"wrote {len(ICON_SIZES)} icon sizes to {OUT_DIR}")
    else:
        sys.exit("need PIL or macOS sips to generate the app icon")


if __name__ == "__main__":
    main()
