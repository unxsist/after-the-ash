# /// script
# dependencies = ["pillow", "numpy"]
# ///
"""Installs the sacred site's GPT-image textures (art/inbox/site_textures/) into
game/assets/textures/sites/.

uv run art/tools/site_textures.py

  site_stone.png        1024 limestone albedo (seamless) + site_stone_n.png (normal from luminance)
  site_echo_wisps.png   1024 grey, seamless: the echo's flowing light
  site_light_shafts.png 1024 grey: four beam sprites (columns)
  site_glyph_sheet.png  1024 grey: 4x4 glyphs (motes that rise off the stones)
  site_flowers.png      1024 RGBA: 2x2 flower / moss cards, colour bled under the alpha
"""
import os

import numpy as np
from PIL import Image

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
SRC = os.path.join(ROOT, "art", "inbox", "site_textures")
DST = os.path.join(ROOT, "game", "assets", "textures", "sites")
SIZE = 1024


def load(name, mode):
    return Image.open(os.path.join(SRC, name)).convert(mode).resize((SIZE, SIZE), Image.LANCZOS)


def save(img, name):
    os.makedirs(DST, exist_ok=True)
    img.save(os.path.join(DST, name))
    print("wrote", name, img.size, img.mode)


def box_blur(a, r):
    """Box blur of a float array over its first two axes (edges clamped)."""
    for axis in (0, 1):
        pad = [(0, 0)] * a.ndim
        pad[axis] = (r + 1, r)
        c = np.cumsum(np.pad(a, pad, mode="edge"), axis=axis)
        hi = np.take(c, np.arange(2 * r + 1, c.shape[axis]), axis=axis)
        lo = np.take(c, np.arange(0, c.shape[axis] - 2 * r - 1), axis=axis)
        a = (hi - lo) / (2 * r + 1)
    return a


def normal_from_height(h, strength):
    """Tangent-space normal map (wrapping, so seamless sources stay seamless)."""
    dx = (np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5
    dy = (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5
    n = np.stack([-dx * strength, dy * strength, np.ones_like(h)], -1)
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return Image.fromarray(((n * 0.5 + 0.5) * 255).astype(np.uint8), "RGB")


def bleed(img):
    """Fills transparent pixels with the colour of the nearest opaque ones (no dark mip fringes)."""
    a = np.asarray(img.getchannel("A"), np.float32) / 255.0
    rgb = np.asarray(img.convert("RGB"), np.float32)
    known = a > 0.5
    col = rgb * known[..., None]
    w = known.astype(np.float32)
    for r in (2, 4, 8, 16, 32, 64):
        cb = box_blur(col, r)
        wb = box_blur(w, r)
        fill = (wb > 1e-4) & ~known
        col[fill] = cb[fill] / wb[fill, None]
        w = np.where(fill, 1.0, w)
        known = known | fill
        col = col * known[..., None]
    out = np.concatenate([np.clip(col, 0, 255), a[..., None] * 255], -1).astype(np.uint8)
    return Image.fromarray(out, "RGBA")


def main():
    stone = load("site_stone.png", "RGB")
    save(stone, "site_stone.png")
    lum = np.asarray(stone.convert("L"), np.float32) / 255.0
    # pores and pits are dark: height follows luminance, smoothed a touch
    hgt = box_blur(lum, 1)
    save(normal_from_height(hgt, 6.0), "site_stone_n.png")
    for name in ("site_echo_wisps.png", "site_light_shafts.png", "site_glyph_sheet.png"):
        save(load(name, "L"), name)
    save(bleed(load("site_flowers.png", "RGBA")), "site_flowers.png")


if __name__ == "__main__":
    main()
