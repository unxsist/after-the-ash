"""The ring of standing stones, their broken pieces and the rubble around the sacred site.

blender -b --python art/blender/sites/site_stones.py [-- id ... --voxel=0.016 --bake=1024]

Each stone is a signed distance field: a tapered, rounded slab (or menhir, or pillar) with fracture
facets, weathering and a few cracks. Its front (-Y, toward the dais) carries a column of the god's story, carved 3 cm
deep (art/inbox/sacred_12_story_columns/site_story_columns.png, GPT image): the gardener, the blooming, the fall, the
spark. They kindle in that order around the ring (SacredSite.RING). Its back keeps a column of the glyph script
(art/inbox/site_textures/site_glyph_columns.png). Same outputs as the head (site_common.build_asset): <id>.glb,
<id>_n.png, <id>_mask.png (R crack glow, G AO, B cavity, A glyphs). Origins at the base centre, the
ground at z = 0 (stones reach 1 m below it).
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import bpy  # noqa: E402
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
from site_common import ellipsoid, smax, smin  # noqa: E402

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ARGS = dict(a[2:].split("=", 1) for a in ARGV if a.startswith("--") and "=" in a)
IDS = [a for a in ARGV if not a.startswith("--")]
VOXEL = float(ARGS.get("voxel", "0.016"))
BAKE = int(ARGS.get("bake", "1024"))
GLYPHS = os.path.join(sc.ROOT, "art", "inbox", "site_textures", "site_glyph_columns.png")
STORY = os.path.join(sc.ROOT, "art", "inbox", "sacred_12_story_columns", "site_story_columns.png")
BURY = 1.0
CARVE = 0.032

_glyph_img = {}


def glyph_columns(blur, path=GLYPHS):
    if (path, blur) not in _glyph_img:
        _glyph_img[(path, blur)] = sc.load_gray(path, blur)
    return _glyph_img[(path, blur)]


STONES = {
    # half-widths w0 (base) .. w1 (top), half-thickness t0 .. t1, height H, corner radius r
    # (col: the column of the story on the front; back: of the glyph script)
    "site_stone_a": dict(kind="slab", H=6.6, w0=0.80, w1=0.56, t0=0.42, t1=0.33, r=0.10, slant=0.55,
                         col=0, back=2, seed=1, band=(0.55, 5.6)),
    "site_stone_b": dict(kind="menhir", H=5.3, w0=0.84, w1=0.70, t0=0.50, t1=0.42, r=0.30, bulge=0.12,
                         col=2, back=3, seed=2, band=(0.5, 4.5)),
    "site_stone_c": dict(kind="pillar", H=7.6, w0=0.64, w1=0.42, t0=0.40, t1=0.31, r=0.08, col=1, back=0,
                         seed=3, band=(0.9, 5.1)),
    # d and e are one slab broken in two: d stands, e lies beside it
    "site_stone_d": dict(kind="broken", H=6.4, w0=0.80, w1=0.60, t0=0.44, t1=0.36, r=0.10, slant=0.3,
                         col=3, back=1, seed=4, band=(0.55, 5.5), break_z=2.9),
    "site_stone_e": dict(kind="fragment", H=6.4, w0=0.80, w1=0.60, t0=0.44, t1=0.36, r=0.10, slant=0.3,
                         col=3, back=1, seed=4, band=(0.55, 5.5), break_z=2.9),
}


def stone_sdf_local(p, s, nz):
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    H = s["H"]
    t = np.clip(z / H, 0.0, 1.0)
    hw = s["w0"] + (s["w1"] - s["w0"]) * t
    ht = s["t0"] + (s["t1"] - s["t0"]) * t
    if s.get("bulge"):
        b = 1.0 + s["bulge"] * np.sin(np.pi * np.clip(z / H, 0, 1))
        hw = hw * b
        ht = ht * b
    # gentle warp so the faces aren't planar
    warp = nz.perlin(p * 0.3 + s["seed"]) * 0.13 + nz.perlin(p * 0.9 + 4.0) * 0.04
    lean = nz.perlin(np.stack([z * 0.15, z * 0.0 + s["seed"], z * 0.0], 1)) * 0.15
    x = x + lean
    y = y + nz.perlin(p * 0.33 + 7.0 + s["seed"]) * 0.07
    r = s["r"] + 0.06 * (0.5 + 0.5 * nz.perlin(p * 0.8 + 11.0))
    qx = np.abs(x + warp) - hw + r
    qy = np.abs(y) - ht + r
    d = np.sqrt(np.maximum(qx, 0) ** 2 + np.maximum(qy, 0) ** 2) + np.minimum(np.maximum(qx, qy), 0) - r
    kind = s["kind"]
    if kind in ("slab", "broken", "fragment"):
        top = H - s["slant"] * (x / s["w0"]) * 0.5 - 0.1 * (y / s["t0"]) + 0.16 * nz.fbm(p * 1.3 + 2.0, 3)
        d = smax(d, z - top, 0.1)
    elif kind == "menhir":
        d = smax(d, ellipsoid(p, (0, 0, H * 0.45), (s["w1"] * 1.5, s["t1"] * 1.5, H * 0.55)), 0.25)
    elif kind == "pillar":
        d = smax(d, z - (H - 0.9 * np.abs(x + 0.15) / s["w1"] - 0.15 * y / s["t1"]
                         + 0.14 * nz.fbm(p * 1.3 + 2.0, 3)), 0.08)
    d = smax(d, -(z + BURY), 0.05)
    # fracture facets on the corners and edges
    rng = np.random.RandomState(s["seed"] * 7 + 1)
    for _ in range(5):
        a = rng.uniform(0, 2 * np.pi)
        n = np.array([math.cos(a), math.sin(a) * 0.6, rng.uniform(-0.2, 0.5)], np.float32)
        n /= np.linalg.norm(n)
        zc = rng.uniform(0.5, H - 0.5)
        reach = (abs(n[0]) * (s["w0"] + s["w1"]) * 0.5 + abs(n[1]) * (s["t0"] + s["t1"]) * 0.5) * rng.uniform(0.82, 0.95)
        plane = (p - np.array([0, 0, zc], np.float32)) @ n - reach + 0.05 * nz.fbm(p * 2.5 + a, 3)
        # only near zc: a chip, not a cut along the whole stone
        d = smax(d, np.minimum(plane, rng.uniform(0.5, 1.4) - np.abs(z - zc)), 0.06)
    return d


def break_plane(p, s, nz):
    """> 0 above the break of stone d/e (a jagged diagonal fracture)."""
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    return z - (s["break_z"] + 0.45 * x / s["w0"] + 0.12 * y / s["t0"]) + 0.09 * nz.fbm(p * 2.2 + 3.0, 3)


def weather(p, d, s, nz):
    near = np.abs(d) < 0.15
    if near.any():
        q = p[near]
        # the glyph panel was dressed smooth; the rest is rough, eroded limestone
        dressed = np.zeros(len(q), np.float32)
        for side in (1, -1):
            u, v, ok = band_uv(q, s, side)
            edge = np.minimum(np.minimum(u, 1 - u) / 0.12, np.minimum(v, 1 - v) * 8.0)
            dressed = np.maximum(dressed, np.where(ok, np.clip(edge, 0, 1), 0))
        rough = 1.0 - 0.65 * dressed
        w = (0.035 * nz.fbm(q * 1.4 + s["seed"], 3) + 0.012 * nz.ridged(q * 4.0, 2) * 0.6
             + 0.0035 * nz.fbm(q * 16.0, 2)) * rough + 0.016 * dressed
        pits = np.maximum(nz.perlin(q * 9.0 + 2.0) - 0.38, 0.0) * 0.045 * rough
        d = d.copy()
        d[near] += w + pits
    return d


def band_uv(p, s, side):
    """Glyph-band coordinates on the front (side = 1, -Y) or back (side = -1) face, or None."""
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    z0, z1 = s["band"]
    cell_w = (z1 - z0) / 4.0
    u = 0.5 + (x * side) / cell_w
    v = (z - z0) / (z1 - z0)
    ok = (y * side < 0) & (u > 0) & (u < 1) & (v > 0) & (v < 1)
    return u, v, ok


def glyph_value(p, s, blur):
    out = np.zeros(len(p), np.float32)
    for side, col, path in ((1, s["col"], STORY), (-1, s["back"], GLYPHS)):
        img = glyph_columns(blur, path)
        u, v, ok = band_uv(p, s, side)
        g = sc.sample(img, (col + u) / 4.0, v)
        out = np.maximum(out, np.where(ok, g, 0.0))
    return out


def cracks(p, s, nz):
    """Distance to a couple of hairline cracks on the faces (projected along Y)."""
    rng = np.random.RandomState(s["seed"] * 13 + 5)
    x, z = p[:, 0], p[:, 2]
    best = np.full(len(p), 1.0, np.float32)
    for _ in range(2):
        z0 = rng.uniform(0.6, s["H"] * 0.8)
        pts = [(-1.0, z0)]
        for k in range(4):
            pts.append((-1.0 + (k + 1) * 0.5, z0 + rng.uniform(-0.45, 0.45)))
        dist, _ = sc.polyline2(x, z, pts)
        best = np.minimum(best, dist + nz.fbm(p * 9.0, 2) * 0.012)
    return best


def make_sdf(s):
    nz = sc.Noise(100 + s["seed"])

    def sdf(p):
        d = stone_sdf_local(p, s, nz)
        if s["kind"] == "broken":
            d = smax(d, break_plane(p, s, nz), 0.01)
        d = weather(p, d, s, nz)
        near = np.abs(d) < 0.08
        if near.any():
            q = p[near]
            dn = d[near]
            dn = dn + CARVE * glyph_value(q, s, 2)
            cd = cracks(q, s, nz)
            dn = smax(dn, -(np.maximum(cd - 0.012 * np.clip(1 + dn / 0.05, 0, 1), -(dn + 0.05))), 0.003)
            d = d.copy()
            d[near] = dn
        return d

    def masks(p):
        g = glyph_value(p, s, 0)
        glyph = np.clip((g - 0.25) / 0.5, 0.0, 1.0)
        cd = cracks(p, s, nz)
        crack = np.clip(1.0 - cd / 0.02, 0.0, 1.0)
        return crack, glyph

    return sdf, masks


def fragment_sdf(s):
    """Stone e: the top of stone d above its break, lying on its back (glyphs to the sky)."""
    base_sdf, base_masks = make_sdf(dict(s, kind="slab"))
    nz = sc.Noise(100 + s["seed"])
    # pose: rotate about X by -88 degrees (front face up), drop onto the ground
    R = sc.rot_matrix((1, 0, 0), -86.0)
    mid = (s["break_z"] + s["H"]) * 0.5

    def to_stone(p):
        return (p - OFFSET[0]) @ R + np.array([0, 0, 0], np.float32)

    def sdf(p):
        q = to_stone(p)
        d = base_sdf(q)
        d = smax(d, -break_plane(q, s, nz), 0.01)
        return smax(d, -(p[:, 2] + 0.6), 0.05)

    def masks(p):
        return base_masks(to_stone(p))

    return sdf, masks, R


OFFSET = [np.zeros(3, np.float32)]


def build(asset_id):
    s = STONES[asset_id]
    sc.reset()
    if s["kind"] == "fragment":
        sdf, masks, R = fragment_sdf(s)
        # the piece spans z in [break_z, H] in stone space; after rotation that runs along -Y
        mid = (s["break_z"] + s["H"]) * 0.5
        c = np.array([0, 0, mid], np.float32) @ R.T
        OFFSET[0] = -c + np.array([0, 0, s["t0"] * 0.55], np.float32)
        half = (s["H"] - s["break_z"]) * 0.5 + 0.6
        lo = (-s["w0"] - 0.4, -half, -0.7)
        hi = (s["w0"] + 0.4, half, s["t0"] * 2 + 0.3)
        sc.build_asset(asset_id, sdf, masks, lo, hi, VOXEL, 2400, BAKE, extrusion=0.03, ray=0.09,
                       ground_ao=(0.75, 1.5), keep_below=-0.45)
        return
    sdf, masks = make_sdf(s)
    w = max(s["w0"], s["w1"]) * (1.0 + s.get("bulge", 0)) + 0.3
    t = max(s["t0"], s["t1"]) * (1.0 + s.get("bulge", 0)) + 0.3
    lo = (-w, -t, -BURY - 0.1)
    hi = (w, t, s["H"] + 0.4)
    sc.build_asset(asset_id, sdf, masks, lo, hi, VOXEL, 2900, BAKE, extrusion=0.03, ray=0.09,
                   ground_ao=(0.7, 2.0), keep_below=-BURY + 0.15)


if __name__ == "__main__":
    # (site_stone_a is built by site_stone_chisel.py now; its entry above stays for the glyph bands. Name it to build the old one.)
    for name in IDS or [n for n in STONES if n != "site_stone_a"]:
        build(name)
