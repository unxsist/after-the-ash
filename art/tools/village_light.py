# /// script
# dependencies = ["pillow", "numpy"]
# ///
"""Turns the GPT-image light cookies in art/inbox/village_light/ into decal textures in
game/assets/textures/village/ (VillageLife projects them on the ground as firelight pools):

  village_light_cookies.png (2x2 sheet) -> village_cookie_fire / _door / _lantern / _window.png
  village_light_glow.png                -> village_cookie_glow.png

Each cookie becomes greyscale at 512x512 with the border forced to black (a soft rim fade), so the
decal never shows the edge of its box.

uv run art/tools/village_light.py
"""
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "art" / "inbox" / "village_light"
OUT = ROOT / "game" / "assets" / "textures" / "village"
SIZE = 512
CELLS = {(0, 0): "fire", (1, 0): "door", (0, 1): "lantern", (1, 1): "window"}


def finish(img: Image.Image, name: str) -> None:
    g = np.asarray(img.convert("L").resize((SIZE, SIZE), Image.LANCZOS), dtype=np.float32) / 255.0
    # Lift the black floor (JPEG-ish noise in the dark) and fade to zero over the outer 6%.
    g = np.clip((g - 0.012) / 0.988, 0.0, 1.0)
    y, x = np.mgrid[0:SIZE, 0:SIZE].astype(np.float32)
    edge = np.minimum(np.minimum(x, SIZE - 1 - x), np.minimum(y, SIZE - 1 - y)) / (SIZE * 0.06)
    g *= np.clip(edge, 0.0, 1.0) ** 1.5
    out = (np.clip(g, 0.0, 1.0) * 255.0 + 0.5).astype(np.uint8)
    path = OUT / f"village_cookie_{name}.png"
    Image.fromarray(out, "L").convert("RGB").save(path)
    print(f"{path.relative_to(ROOT)}: peak {out.max()}, mean {out.mean():.1f}")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    sheet = Image.open(SRC / "village_light_cookies.png")
    w, h = sheet.size
    for (cx, cy), name in CELLS.items():
        cell = sheet.crop((cx * w // 2, cy * h // 2, (cx + 1) * w // 2, (cy + 1) * h // 2))
        finish(cell, name)
    finish(Image.open(SRC / "village_light_glow.png"), "glow")


if __name__ == "__main__":
    main()
