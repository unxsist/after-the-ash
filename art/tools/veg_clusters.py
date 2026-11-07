"""Premium vegetation: GPT-image sources to the game's cluster atlases and leaf-mass swatches, under Blender's Python (the build PC has no system Python).

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\tools\\veg_clusters.py -- oak bush mass

  atlas  art/inbox/vegetation_<x>_clumps2/*.png (2 x 2 clumps on #00FF00) -> game/assets/textures/vegetation/cluster_<x>.png:
         keyed and despilled, each clump re-laid to fill its quadrant, colour bled under the alpha, a distance ramp in the alpha (mips keep the
         shape) and per-mip coverage in coverage.json (veg_godot.py writes it into the materials).
  mass   art/inbox/vegetation_leafmass/*.png -> leafmass_oak.png: delit and healed (asset_textures.py), seam score printed.

Only cleans up generated images and derives maps from them. It paints nothing.
"""
import json
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "blender"))
sys.path.insert(0, HERE)

import lib  # noqa: E402
from lib import export, img  # noqa: E402

VEG = os.path.join(lib.ROOT, "game", "assets", "textures", "vegetation")
INBOX = os.path.join(lib.ROOT, "art", "inbox")
ISO = 0.5
RAMP_PX = 6


def _neighbours(a):
    return [np.roll(a, s, ax) for ax in (0, 1) for s in (-1, 1)]


def _near_distance(mask, n):
    d = np.where(mask, 0.0, float(n + 1))
    for _ in range(n + 1):
        nb = np.min(np.stack(_neighbours(d), 0), 0) + 1.0
        d = np.minimum(d, nb)
    return d


def _resample(tile, w, h):
    sh, sw = tile.shape[:2]
    ys = np.clip((np.arange(h) + 0.5) / h * sh - 0.5, 0, sh - 1)
    xs = np.clip((np.arange(w) + 0.5) / w * sw - 0.5, 0, sw - 1)
    y0, x0 = np.floor(ys).astype(int), np.floor(xs).astype(int)
    y1, x1 = np.minimum(y0 + 1, sh - 1), np.minimum(x0 + 1, sw - 1)
    fy, fx = (ys - y0)[:, None, None], (xs - x0)[None, :, None]
    return (tile[y0][:, x0] * (1 - fx) + tile[y0][:, x1] * fx) * (1 - fy) + (tile[y1][:, x0] * (1 - fx) + tile[y1][:, x1] * fx) * fy


def _mip_chain(a):
    out = [a]
    while out[-1].shape[0] > 1:
        x = out[-1]
        h = x.shape[0] // 2
        out.append(x.reshape(h, 2, h, 2).mean((1, 3)))
    return out


def coverage_scales(alpha, levels=12):
    """Per mip, the alpha multiplier that keeps mip 0's coverage at the cut (Castano; as veg_process.py)."""
    chain = _mip_chain(alpha)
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
    out = [min(0.5 * (bound(a, False) + bound(a, True)), 4.0) for a in chain[:levels]]
    while len(out) < levels:
        out.append(out[-1])
    return [round(min(x / out[0], 4.0), 4) for x in out]


def _bleed(rgb, a):
    w = (a > 0.5).astype(np.float32)
    levels = [(rgb * w[..., None], w)]
    while levels[-1][1].shape[0] > 1:
        c, ww = levels[-1]
        h = c.shape[0] // 2
        levels.append((c.reshape(h, 2, h, 2, 3).sum((1, 3)), ww.reshape(h, 2, h, 2).sum((1, 3))))
    col = levels[-1][0] / np.maximum(levels[-1][1], 1e-6)[..., None]
    for c, ww in reversed(levels[:-1]):
        up = col.repeat(2, 0).repeat(2, 1)
        mine = c / np.maximum(ww, 1e-6)[..., None]
        k = np.clip(ww, 0, 1)[..., None]
        col = mine * k + up * (1 - k)
    return np.where((a > 0.5)[..., None], rgb, col)


def key_green(rgb):
    """Chroma key on #00FF00: distance from the key, with the green spill removed at the edge only."""
    bg = np.array((0.0, 1.0, 0.0), np.float32)
    a = np.clip((np.linalg.norm(rgb - bg, axis=-1) - 0.2) / 0.22, 0.0, 1.0)
    spill = np.clip(rgb[..., 1] - np.maximum(rgb[..., 0], rgb[..., 2]) * 1.35, 0.0, None)
    out = rgb.copy()
    out[..., 1] -= spill * (1.0 - a)
    # greens brighter than any leaf we asked for are key that survived
    hot = (rgb[..., 1] > 0.85) & (rgb[..., 0] < 0.3) & (rgb[..., 2] < 0.3)
    a = np.where(hot, 0.0, a)
    return np.dstack([np.clip(out, 0.0, 1.0), a])


def flatten_groups(col, mask, k, sigma):
    """Takes `k` of the clump-wide light gradient back out of the painted atlas: a lobe's light and shade should come from the lobe, and each card only
    add a hint of its own. Divides by a masked blur of the luminance (leaf-level detail stays)."""
    lum = (col * np.array((0.3, 0.59, 0.11), np.float32)).sum(-1)
    w = mask.astype(np.float32)
    low = img.blur(lum * w, sigma) / np.maximum(img.blur(w, sigma), 1e-3)
    ref = float(lum[mask].mean())
    gain = (ref / np.maximum(low, 1e-3)) ** k
    return np.clip(col * gain[..., None], 0.0, 1.0)


def leaf_detail(size, tile_px, seed=0):
    """Leaves for the painted tufts, from the generated leaf-mass swatch (vegetation_leafmass): its luminance, high-passed, normalized (std 1), tiled at `tile_px` pixels a repeat."""
    src = img.load(first_png("vegetation_leafmass"))[..., :3].astype(np.float32)
    lum = (src * np.array((0.3, 0.59, 0.11), np.float32)).sum(-1)
    hp = lum - img.blur(lum, src.shape[0] * 0.04)
    hp = hp / max(float(hp.std()), 1e-5)
    small = img.resize(np.dstack([hp] * 3), tile_px, tile_px, "box")[..., 0]
    n = size // tile_px + 2
    tiled = np.tile(small, (n, n))
    return tiled[seed % tile_px:seed % tile_px + size, (seed * 3) % tile_px:(seed * 3) % tile_px + size]


def atlas(source, name, size=1024, margin=14, flatten=0.8, detail=None):
    """detail = (tile_px, colour strength, edge pixels): leaves from the swatch in the tufts' colour and in their outline. Close up a tuft is leaves; from afar the mips average them away."""
    rgb = img.load(source)[..., :3].astype(np.float32)
    if rgb.shape[0] != rgb.shape[1]:
        raise SystemExit(f"{source}: not square: {rgb.shape}")
    print(f"{source}: {rgb.shape[1]}x{rgb.shape[0]}")
    rgba = key_green(rgb)
    n = rgba.shape[0]
    q0 = n // 2
    q = size // 2
    out = np.zeros((size, size, 4), np.float32)
    for qy in range(2):
        for qx in range(2):
            tile = rgba[qy * q0:(qy + 1) * q0, qx * q0:(qx + 1) * q0]
            m = tile[..., 3] > 0.5
            rows = np.nonzero(m.sum(1) >= 3)[0]
            cols = np.nonzero(m.sum(0) >= 3)[0]
            y0, y1, x0, x1 = rows.min(), rows.max() + 1, cols.min(), cols.max() + 1
            sc = min((q - 2 * margin) / (y1 - y0), (q - 2 * margin) / (x1 - x0))
            w, h = max(1, round((x1 - x0) * sc)), max(1, round((y1 - y0) * sc))
            kx, ky = (q - w) // 2, (q - h) // 2
            out[qy * q + ky:qy * q + ky + h, qx * q + kx:qx * q + kx + w] = _resample(tile[y0:y1, x0:x1], w, h)
            cover = float(m.mean())
            print(f"  quadrant {qx},{qy}: {x1 - x0}x{y1 - y0} px, coverage {cover:.2f}")
    m = out[..., 3] > 0.55
    eroded = np.min(np.stack(_neighbours(m), 0), 0)
    mask = eroded | (out[..., 3] > 0.97)
    col = _bleed(out[..., :3], mask.astype(np.float32))
    if flatten > 0.0:
        col = flatten_groups(col, mask, flatten, size * 0.05)
        col = _bleed(col, mask.astype(np.float32))
    sd = np.where(mask, _near_distance(~mask, RAMP_PX + 2) - 0.5, -(_near_distance(mask, RAMP_PX + 2) - 0.5))
    if detail:
        leaf = np.clip(leaf_detail(size, detail[0], seed=len(name) * 37), -2.0, 2.0)
        col = np.clip(col * (1.0 + detail[1] * leaf)[..., None], 0.0, 1.0)
        sd = sd + detail[2] * np.minimum(leaf, 0.0)  # (nibbles the outline only: anything that grew it left floating specks round a crown)
    alpha = np.clip(ISO + sd / (2 * RAMP_PX), 0.0, 1.0).astype(np.float32)
    path = os.path.join(VEG, name + ".png")
    img.save(path, np.dstack([col, alpha]))
    cov = coverage_scales(alpha)
    cp = os.path.join(VEG, "coverage.json")
    covs = json.load(open(cp))
    covs[name] = cov
    with open(cp, "w", newline="\n") as f:
        json.dump(covs, f, indent=1, sort_keys=True)
        f.write("\n")
    export.texture_import_settings(path, normal=False)
    print(f"  {path}, coverage {cov[:6]}; mean colour {col[mask].mean(0).round(3).tolist()}")


def mass(source, name, tile_m=4.0):
    import asset_textures as at
    rgb = img.load(source)[..., :3].astype(np.float32)
    print(f"{source}: {rgb.shape[1]}x{rgb.shape[0]}, seam score before {at.seam_score(rgb)}")
    out = at.heal(rgb)
    out = at.delight(out, 0.2, 0.75)
    print(f"  seam score after {at.seam_score(out)}, mean {out.mean((0, 1)).round(3).tolist()}")
    path = os.path.join(VEG, name + ".png")
    img.save(path, out)
    export.texture_import_settings(path, normal=False)
    tile3 = np.concatenate([np.concatenate([out] * 3, 1)] * 3, 0)
    os.makedirs(os.path.join(lib.ROOT, "build", "veg"), exist_ok=True)
    img.save_jpg(os.path.join(lib.ROOT, "build", "veg", name + "_tile3x3.jpg"), tile3[::3, ::3])


def first_png(job):
    d = os.path.join(INBOX, job)
    return os.path.join(d, [f for f in sorted(os.listdir(d)) if f.endswith(".png")][0])


# (vegetation_oak_clumps2: soft painted tufts. The first oak sheet, vegetation_oak_clusters, drew separate veined leaves, which read as speckle on the tree.)
JOBS = {"oak": lambda: atlas(first_png("vegetation_oak_clumps2"), "cluster_oak", flatten=0.5, detail=(420, 0.11, 7.0)),
        "bush": lambda: atlas(first_png("vegetation_bush_clusters"), "cluster_bush", flatten=0.8),  # (the bush keeps its leaves: a shrub is seen closer, and the painted tufts read as moss)
        "mass": lambda: mass(first_png("vegetation_leafmass"), "leafmass_oak")}

for arg in sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []:
    print("==", arg)
    JOBS[arg]()
