# /// script
# dependencies = ["pillow", "numpy"]
# ///
"""Turns the raw GPT-image outputs in art/inbox/veg_*/ into game textures in
game/assets/textures/vegetation/.

  cutouts (leaf clusters, grass, ferns): resize, key out a flat background if the image has no
      alpha, and bleed edge colours into the transparent area so mipmaps don't get dark fringes.
  tiles (bark, rock, moss, crystal, ash): resize, hide the wrap-around seam with a feathered patch,
      and derive a tangent-space normal map (OpenGL / Godot convention) from luminance.

uv run art/tools/veg_process.py [name ...]     (no names = everything that exists in the inbox)
"""
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[2]
INBOX = ROOT / "art" / "inbox"
OUT = ROOT / "game" / "assets" / "textures" / "vegetation"
SIZE = 1024

# name: (job folder, chroma background used in the image)
CUTOUTS = {
    "leaf_broad_a": ("veg_leaves", (255, 0, 255)),
    "leaf_broad_b": ("veg_leaves", (255, 0, 255)),
    "leaf_blossom": ("veg_leaves", (0, 0, 255)),
    "leaf_conifer": ("veg_leaves", (255, 0, 255)),
    "leaf_bush": ("veg_leaves", (255, 0, 255)),
    "grass_clump": ("veg_ground", (255, 0, 255)),
    "flowers_clump": ("veg_ground", (255, 0, 255)),
    "fern_frond": ("veg_ground", (255, 0, 255)),
    # v2 (2026-11-01)
    "leaf_willow": ("veg_cards2", (255, 0, 255)),
    "leaf_olive": ("veg_cards2", (255, 0, 255)),
    "blossom_broom": ("veg_cards2", (255, 0, 255)),
    "reeds_clump": ("veg_cards2", (255, 0, 255)),
    "tallgrass_clump": ("veg_cards2", (255, 0, 255)),
    "wildflowers_patch": ("veg_cards2", (255, 0, 255)),
}
# name: (job folder, normal strength or None for no normal map)
TILES = {
    "bark_broadleaf": ("veg_bark", 5.0),
    "bark_conifer": ("veg_bark", 5.0),
    "bark_petrified": ("veg_bark", 4.0),
    "rock_surface": ("veg_stone", 3.0),
    "moss_surface": ("veg_stone", 3.0),
    "crystal_surface": ("veg_stone", 1.2),
    "ash_dust": ("veg_stone", 2.0),
    # v2 (2026-11-01)
    "bark_oak_old": ("veg_tiles2", 5.5),
    "bark_birch": ("veg_tiles2", 3.0),
    "bark_charred": ("veg_tiles2", 5.0),
    "bark_olive": ("veg_tiles2", 5.5),
    "rock_coastal": ("veg_tiles2", 3.5),
    "rock_lichen": ("veg_tiles2", 2.5),
}


def load(path: Path) -> np.ndarray:
    img = Image.open(path).convert("RGBA")
    if img.size != (SIZE, SIZE):
        img = img.resize((SIZE, SIZE), Image.LANCZOS)
    return np.asarray(img, dtype=np.float32) / 255.0


def save(arr: np.ndarray, path: Path) -> None:
    arr = np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(arr, "RGBA" if arr.shape[2] == 4 else "RGB").save(path, optimize=True)


def chroma_key(rgba: np.ndarray, bg) -> np.ndarray:
    """Alpha from the distance to the flat background colour, plus despill."""
    bg = np.array(bg, dtype=np.float32) / 255.0
    rgb = rgba[..., :3]
    d = np.linalg.norm(rgb - bg, axis=-1)
    a = np.clip((d - 0.18) / 0.22, 0, 1)
    if bg[0] > 0.5 and bg[2] > 0.5:  # magenta: pull excess red+blue down to green
        spill = np.clip(np.minimum(rgb[..., 0], rgb[..., 2]) - rgb[..., 1], 0, None)
        rgb = rgb - spill[..., None] * np.array([1, 0, 1]) * (1 - a[..., None] * 0.5)
    else:  # blue
        spill = np.clip(rgb[..., 2] - np.maximum(rgb[..., 0], rgb[..., 1]), 0, None)
        rgb = rgb - spill[..., None] * np.array([0, 0, 1])
    return np.dstack([np.clip(rgb, 0, 1), a])


def bleed(rgba: np.ndarray) -> np.ndarray:
    """Push-pull fill: transparent pixels get the colour of the nearest solid ones."""
    rgb, a = rgba[..., :3], rgba[..., 3]
    w = (a > 0.5).astype(np.float32)
    levels = [(rgb * w[..., None], w)]
    while levels[-1][1].shape[0] > 1:
        c, ww = levels[-1]
        h = c.shape[0] // 2
        c = c.reshape(h, 2, h, 2, 3).sum((1, 3))
        ww = ww.reshape(h, 2, h, 2).sum((1, 3))
        levels.append((c, ww))
    col = levels[-1][0] / np.maximum(levels[-1][1], 1e-6)[..., None]
    for c, ww in reversed(levels[:-1]):
        up = col.repeat(2, 0).repeat(2, 1)
        mine = c / np.maximum(ww, 1e-6)[..., None]
        k = np.clip(ww, 0, 1)[..., None]
        col = mine * k + up * (1 - k)
    out = np.where((a > 0.5)[..., None], rgb, col)
    return np.dstack([out, a])


def blur(x: np.ndarray, sigma: float) -> np.ndarray:
    """Wrap-around gaussian blur (FFT), x is HxW."""
    n = x.shape[0]
    f = np.fft.fftfreq(n)
    g = np.exp(-2 * (np.pi * sigma * f) ** 2)
    return np.real(np.fft.ifft2(np.fft.fft2(x) * g[:, None] * g[None, :]))


def seam_fix(rgb: np.ndarray, band: int = 56) -> np.ndarray:
    """Covers the wrap seams with feathered strips copied from the (continuous) interior."""
    n = rgb.shape[0]
    rgb = np.roll(rgb, (n // 2, n // 2), (0, 1))  # seams now cross the centre
    t = np.linspace(-1, 1, 2 * band)
    feather = np.clip((1 - np.abs(t)) * 2.2, 0, 1)
    feather = feather * feather * (3 - 2 * feather)
    c = n // 2
    for axis in (1, 0):
        best, best_err = None, 1e9
        for off in range(band * 2, n - band * 2, 23):
            if abs(off - c) < band * 3:
                continue
            src = np.take(rgb, range(off - band, off + band), axis=axis)
            dst = np.take(rgb, range(c - band, c + band), axis=axis)
            # error where the patch fades in/out
            edge = (1 - feather) * feather
            shape = [1, 1, 1]
            shape[axis] = 2 * band
            err = (np.abs(src - dst).mean(-1 if axis == 1 else -1) * edge.reshape(shape[:2])).mean()
            if err < best_err:
                best, best_err = off, err
        src = np.take(rgb, range(best - band, best + band), axis=axis)
        shape = [1, 1, 1]
        shape[axis] = 2 * band
        f = feather.reshape(shape)
        sl = [slice(None)] * 3
        sl[axis] = slice(c - band, c + band)
        rgb[tuple(sl)] = rgb[tuple(sl)] * (1 - f) + src * f
    return np.roll(rgb, (-(n // 2), -(n // 2)), (0, 1))


def normal_map(rgb: np.ndarray, strength: float) -> np.ndarray:
    lum = rgb @ np.array([0.299, 0.587, 0.114], dtype=np.float32)
    lum = lum - blur(lum, 48)  # remove large-scale lighting / colour changes
    nx = np.zeros_like(lum)
    ny = np.zeros_like(lum)
    for sigma, weight in ((0.8, 0.5), (2.5, 0.35), (7.0, 0.25)):
        h = blur(lum, sigma)
        nx += -(np.roll(h, -1, 1) - np.roll(h, 1, 1)) * 0.5 * weight * sigma
        ny += (np.roll(h, -1, 0) - np.roll(h, 1, 0)) * 0.5 * weight * sigma
    n = np.dstack([nx * strength * 4, ny * strength * 4, np.ones_like(lum)])
    n /= np.linalg.norm(n, axis=-1, keepdims=True)
    return n * 0.5 + 0.5


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    want = set(sys.argv[1:])
    for name, (job, bg) in CUTOUTS.items():
        src = INBOX / job / f"{name}.png"
        if not src.exists() or (want and name not in want):
            continue
        rgba = load(src)
        if rgba[..., 3].min() > 0.99:
            rgba = chroma_key(rgba, bg)
        rgba = bleed(rgba)
        save(rgba, OUT / f"{name}.png")
        print(f"{name}: coverage {(rgba[..., 3] > 0.5).mean():.2f}")
    for name, (job, strength) in TILES.items():
        src = INBOX / job / f"{name}.png"
        if not src.exists() or (want and name not in want):
            continue
        rgb = seam_fix(load(src)[..., :3].copy())
        save(rgb, OUT / f"{name}.png")
        if strength:
            save(normal_map(rgb, strength), OUT / f"{name}_n.png")
        print(f"{name}: tile + normal")


if __name__ == "__main__":
    main()
