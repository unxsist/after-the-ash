# /// script
# dependencies = ["pillow", "numpy", "scipy"]
# ///
"""Turns the raw GPT-image outputs in art/inbox/veg_*/ into game textures in
game/assets/textures/vegetation/.

  cutouts (leaf clusters, grass, ferns): resize, key out a flat background if the image has no
      alpha, and bleed edge colours into the transparent area so mipmaps don't get dark fringes.
  tiles (bark, rock, moss, crystal, ash): resize, hide the wrap-around seam with a feathered patch,
      and derive a tangent-space normal map (OpenGL / Godot convention) from luminance.

  atlases (M7 nature: 2 x 2 spray atlases): each quadrant's spray is cut out with a crisp mask, scaled
      so its stalk sits at the quadrant's bottom centre (willow: top centre) and it fills the quadrant.
  every cutout: the alpha becomes a soft, distance-like ramp across the silhouette (crisp cuts when
      magnified, stable shapes in the mips), and coverage.json gets per-mip alpha multipliers that keep
      mip 0's coverage at the shader's cut (foliage.gdshader alpha_mip_scale, written by veg_godot.py).

uv run art/tools/veg_process.py [name ...]     (no names = everything that exists in the inbox)
"""
import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image
from scipy import ndimage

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
# M7 nature (2026-11-03): 2 x 2 atlases of sprays. name: (job folder, anchor) where anchor is where the
# stalk enters each quadrant ("bottom", "top" for hanging willow, "centre" for far-crown masses).
ATLASES = {
    "leaf_oak7": ("nature7_leaves", "bottom"),
    "leaf_birch7": ("nature7_leaves", "bottom"),
    "leaf_bush7": ("nature7_leaves", "bottom"),
    "leaf_conifer7": ("nature7_more", "bottom"),
    "leaf_olive7": ("nature7_more", "bottom"),
    "leaf_blossom7": ("nature7_more", "bottom"),
    "leaf_far7": ("nature7_more", "centre"),
    "leaf_willow7": ("nature7_more", "top"),
    "broom7": ("nature7_grass", "bottom"),
}
# Single-image cutouts from the M7 jobs (grass blade atlas: 16 columns, used as colour along blades).
CUTOUTS.update({
    "grass_blades7": ("nature7_leaves", (255, 0, 255)),
    "wildflowers7": ("nature7_ground", (255, 0, 255)),
    "tallgrass7": ("nature7_ground", (255, 0, 255)),
    "flowers7": ("nature7_ground", (255, 0, 255)),
    "fern7": ("nature7_ground", (255, 0, 255)),
    "reeds7": ("nature7_ground", (255, 0, 255)),
    "grass7": ("nature7_grass", (255, 0, 255)),
})
# The cut the foliage shader centres its edge on (alpha_cut + alpha_edge) and the ramp's half width (px).
ISO = 0.5
RAMP_PX = 5.0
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
    # M7 nature
    "bark_broadleaf7": ("nature7_leaves", 4.5),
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


def crisp_mask(rgba: np.ndarray) -> np.ndarray:
    """A clean binary silhouette: GPT's soft halos and glows dropped (alpha above 0.55, a 1 px trim)."""
    m = rgba[..., 3] > 0.55
    return ndimage.binary_erosion(m, iterations=1) | (rgba[..., 3] > 0.97)


def ramp_alpha(mask: np.ndarray, px: float = RAMP_PX) -> np.ndarray:
    """Alpha from the signed distance to the silhouette: ISO on the edge, rising inside, falling outside
    over `px` pixels. Box-filtered mips of a distance ramp keep the shape at the cut (unlike a hard mask,
    whose mips smear into grey), and magnified it still cuts crisply."""
    inside = ndimage.distance_transform_edt(mask)
    outside = ndimage.distance_transform_edt(~mask)
    sd = np.where(mask, inside - 0.5, -(outside - 0.5))
    return np.clip(ISO + sd / (2 * px), 0.0, 1.0).astype(np.float32)


def mip_chain(a: np.ndarray) -> list:
    """Box-filtered mips like Godot's importer makes (2 x 2 averages)."""
    out = [a]
    while out[-1].shape[0] > 1:
        x = out[-1]
        h = x.shape[0] // 2
        out.append(x.reshape(h, 2, h, 2).mean((1, 3)))
    return out


def coverage_scales(alpha: np.ndarray, levels: int = 12) -> list:
    """Per mip: the alpha multiplier that gives the same coverage at ISO as mip 0. Coverage is a step
    function of the multiplier (sharply so at mip 0), so this takes the middle of the range of
    multipliers that keep it: the lowest that reaches mip 0's coverage and the highest that stays at it."""
    chain = mip_chain(alpha)
    c0 = (chain[0] >= ISO).mean()

    def bound(a, upper):
        lo, hi = 0.25, 6.0
        for _ in range(30):
            mid = (lo + hi) * 0.5
            c = (a * mid >= ISO).mean()
            if c < c0 or (upper and c <= c0):
                lo = mid
            else:
                hi = mid
        return lo if upper else hi
    out = []
    for a in chain[:levels]:
        out.append(min(0.5 * (bound(a, False) + bound(a, True)), 4.0))
    while len(out) < levels:
        out.append(out[-1])
    # relative to mip 0 (whose own range straddles 1)
    return [round(min(x / out[0], 4.0), 4) for x in out]


def normalize_quadrants(rgba: np.ndarray, anchor: str, margin: int = 10):
    """Re-lays each quadrant's spray so it fills the quadrant (keeping its proportions), resting on the
    quadrant's bottom edge (willow: hanging from the top; far masses: centred). Returns the atlas and,
    per quadrant (row-major, top-left first), where its stalk enters: [u, v] within the quadrant, v
    measured from the image top (0..1), which the Blender scripts use as each card's attachment point."""
    n = rgba.shape[0]
    q = n // 2
    out = np.zeros_like(rgba)
    anchors = []
    for qy in range(2):
        for qx in range(2):
            tile = rgba[qy * q:(qy + 1) * q, qx * q:(qx + 1) * q]
            m = tile[..., 3] > 0.5
            lab, cnt = ndimage.label(m)
            if cnt == 0:
                anchors.append([0.5, 1.0 if anchor == "bottom" else 0.0 if anchor == "top" else 0.5])
                continue
            # the biggest piece and anything close to it (stray specks elsewhere are dropped)
            sizes = ndimage.sum(m, lab, range(1, cnt + 1))
            keep = np.zeros_like(m)
            big = int(np.argmax(sizes)) + 1
            near = ndimage.binary_dilation(lab == big, iterations=12)
            for i in range(1, cnt + 1):
                if i == big or (near & (lab == i)).any():
                    keep |= lab == i
            ys, xs = np.nonzero(keep)
            y0, y1, x0, x1 = ys.min(), ys.max() + 1, xs.min(), xs.max() + 1
            if anchor == "centre":
                bx = (x0 + x1) * 0.5
            else:
                row = y1 - 1 if anchor == "bottom" else y0
                band = keep[row - 6:row + 1] if anchor == "bottom" else keep[row:row + 7]
                bx = np.nonzero(band.any(0))[0].mean()
            avail = q - 2 * margin
            sc = min(avail / (y1 - y0), avail / (x1 - x0))
            src = Image.fromarray(np.clip(tile * 255 + 0.5, 0, 255).astype(np.uint8), "RGBA")
            src = src.crop((x0, y0, x1, y1))
            w, h = max(1, round((x1 - x0) * sc)), max(1, round((y1 - y0) * sc))
            src = src.resize((w, h), Image.LANCZOS)
            arr = np.asarray(src, dtype=np.float32) / 255.0
            kx = (q - w) // 2
            ky = q - margin - h if anchor == "bottom" else margin if anchor == "top" else (q - h) // 2
            out[qy * q + ky:qy * q + ky + h, qx * q + kx:qx * q + kx + w] = arr
            u = (kx + (bx - x0) * sc) / q
            v = (ky + h) / q if anchor == "bottom" else ky / q if anchor == "top" else 0.5
            anchors.append([round(float(u), 4), round(float(v), 4)])
    return out, anchors


def finish_cutout(rgba: np.ndarray) -> np.ndarray:
    mask = crisp_mask(rgba)
    rgba = rgba.copy()
    rgba[..., 3] = mask.astype(np.float32)
    rgba = bleed(rgba)
    rgba[..., 3] = ramp_alpha(mask)
    return rgba


def save_coverage(cov: dict) -> None:
    path = OUT / "coverage.json"
    old = json.loads(path.read_text()) if path.exists() else {}
    old.update(cov)
    path.write_text(json.dumps(old, indent=1, sort_keys=True) + "\n")


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    want = set(sys.argv[1:])
    cov = {}
    atlas = {}
    for name, (job, bg) in CUTOUTS.items():
        src = INBOX / job / f"{name}.png"
        if not src.exists() or (want and name not in want):
            continue
        rgba = load(src)
        if rgba[..., 3].min() > 0.99:
            rgba = chroma_key(rgba, bg)
        rgba = finish_cutout(rgba)
        save(rgba, OUT / f"{name}.png")
        cov[name] = coverage_scales(rgba[..., 3])
        print(f"{name}: coverage {(rgba[..., 3] >= ISO).mean():.2f}, mip scales {cov[name][:8]}")
    for name, (job, anchor) in ATLASES.items():
        src = INBOX / job / f"{name}.png"
        if not src.exists() or (want and name not in want):
            continue
        rgba = load(src)
        if rgba[..., 3].min() > 0.99:
            rgba = chroma_key(rgba, (0, 0, 255) if "blossom" in name else (255, 0, 255))
        rgba, anchors = normalize_quadrants(rgba, anchor)
        rgba = finish_cutout(rgba)
        save(rgba, OUT / f"{name}.png")
        atlas[name] = {"grid": 2, "anchor": anchor, "stalk": anchors}
        cov[name] = coverage_scales(rgba[..., 3])
        print(f"{name}: atlas, coverage {(rgba[..., 3] >= ISO).mean():.2f}, mip scales {cov[name][:8]}")
    save_coverage(cov)
    if atlas:
        path = OUT / "atlas.json"
        old = json.loads(path.read_text()) if path.exists() else {}
        old.update(atlas)
        path.write_text(json.dumps(old, indent=1, sort_keys=True) + "\n")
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
