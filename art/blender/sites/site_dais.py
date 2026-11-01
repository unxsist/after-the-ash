"""The cracked stone dais at the centre of the sacred site.

blender -b --python art/blender/sites/site_dais.py [-- --voxel=0.03 --bake=2048]

A round two-tier platform of fitted flagstones (joints follow the rings of the carved design),
slabs a little tilted and sunk, some cracked through, a few missing. The circular glyph design
(art/inbox/site_textures/site_dais_pattern.png, GPT image) is carved into the top. Outputs like
site_common.build_asset: site_dais.glb, site_dais_n.png, site_dais_mask.png (R crack glow, G AO,
B cavity, A glyphs). Origin at the centre, ground level z = 0 (top of the platform at TOP).
"""
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
from site_common import smax, smin  # noqa: E402

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ARGS = dict(a[2:].split("=", 1) for a in ARGV if a.startswith("--") and "=" in a)
VOXEL = float(ARGS.get("voxel", "0.03"))
BAKE = int(ARGS.get("bake", "2048"))
PATTERN = os.path.join(sc.ROOT, "art", "inbox", "site_textures", "site_dais_pattern.png")

R_TOP = 8.0          # main platform radius
R_STEP = 8.9         # the step ring around it
TOP = 0.55           # platform top above the ground
STEP_TOP = 0.26
BOTTOM = -1.2
PATTERN_R = 7.55     # radius the pattern image's half-width maps to (its outer ring sits at ~7.3 m)
CARVE = 0.028
# flagstone rings: (outer radius, segments, rotation)
RINGS = [(3.12, 4, 0.785), (4.78, 12, 0.13), (7.18, 24, 0.0), (R_TOP + 0.5, 16, 0.2)]
STEP_SEGS = 22

NZ = sc.Noise(31)
_img = {}


def pattern(blur):
    if blur not in _img:
        _img[blur] = sc.load_gray(PATTERN, blur)
    return _img[blur]


def pattern_value(x, y, blur):
    return sc.sample(pattern(blur), 0.5 + x / (2 * PATTERN_R), 0.5 + y / (2 * PATTERN_R))


def hash2(a, b):
    v = np.sin(a * 127.1 + b * 311.7) * 43758.5453
    return v - np.floor(v)


def slab_cells(x, y):
    """Ring index, segment index, and the distance to the nearest joint (m)."""
    r = np.sqrt(x * x + y * y)
    th = np.arctan2(y, x)
    edges = np.array([e[0] for e in RINGS], np.float32)
    ring = np.searchsorted(edges, r).clip(0, len(RINGS) - 1)
    segs = np.array([e[1] for e in RINGS], np.float32)[ring]
    rot = np.array([e[2] for e in RINGS], np.float32)[ring]
    a = (th - rot) / (2 * np.pi) * segs
    seg = np.floor(a)
    frac = a - seg
    seg = np.mod(seg, segs)
    # radial joints between segments (arc distance) and the ring circles
    d_rad = np.minimum(frac, 1 - frac) * (2 * np.pi / segs) * r
    d_ring = np.min(np.abs(r[:, None] - edges[None, :]), axis=1)
    # the step ring has its own segments
    on_step = r > R_TOP
    a2 = th / (2 * np.pi) * STEP_SEGS
    f2 = a2 - np.floor(a2)
    d_step = np.minimum(f2, 1 - f2) * (2 * np.pi / STEP_SEGS) * r
    d_rad = np.where(on_step, d_step, d_rad)
    seg = np.where(on_step, np.floor(a2) + 100, seg)
    ring = np.where(on_step, 9, ring)
    return ring, seg, np.minimum(d_rad, d_ring), r


# big cracks across the platform: polylines in (x, y)
CRACKS = [
    [(-6.8, 2.6), (-4.9, 1.9), (-3.4, 2.4), (-1.6, 1.2), (-0.3, 1.5), (1.0, 0.4)],
    [(2.4, -7.3), (2.0, -5.6), (3.1, -4.2), (2.6, -2.8), (3.4, -1.4)],
    [(5.6, 4.9), (4.6, 3.8), (4.9, 2.6), (3.7, 1.6)],
    [(-3.0, -6.9), (-3.5, -5.2), (-2.4, -4.0)],
]


def crack_dist(x, y):
    best = np.full(len(x), 9.0, np.float32)
    for pts in CRACKS:
        d, _ = sc.polyline2(x, y, pts)
        best = np.minimum(best, d)
    return best


def top_height(p):
    x, y = p[:, 0], p[:, 1]
    ring, seg, joint, r = slab_cells(x, y)
    hsh = hash2(ring + 0.37, seg + 0.11)
    h2 = hash2(seg + 3.1, ring + 7.7)
    h3 = hash2(seg * 1.7 + 0.5, ring * 2.3 + 1.0)
    base = np.where(r > R_TOP, STEP_TOP, TOP)
    # each slab sits a little off: sunk and tilted
    tilt_a = h2 * 2 * np.pi
    tilt = (np.cos(tilt_a) * x + np.sin(tilt_a) * y) * 0.012 * h3
    sink = -0.07 * hsh ** 2 - np.where(hsh > 0.93, 0.12, 0.0)
    h = base + sink + tilt
    # worn: the middle of slabs dished a little, edges rounded
    h -= 0.035 * np.clip(1.0 - joint / 0.09, 0.0, 1.0) ** 2
    jg = np.clip(1.0 - joint / 0.025, 0.0, 1.0)
    h -= 0.06 * jg
    # weathering
    q = np.stack([x, y, np.zeros_like(x)], 1)
    h += 0.012 * NZ.fbm(q * 0.9, 3) + 0.004 * NZ.fbm(q * 4.0, 2) + 0.0015 * NZ.fbm(q * 15.0, 2)
    h -= np.maximum(NZ.perlin(q * 6.0 + 3.0) - 0.4, 0.0) * 0.03
    # carved design
    on_top = r < R_TOP - 0.15
    h -= np.where(on_top, CARVE * pattern_value(x, y, 2), 0.0)
    # cracks
    cd = crack_dist(x, y) + NZ.fbm(q * 5.0, 2) * 0.03
    h -= np.clip(1.0 - cd / 0.05, 0.0, 1.0) * 0.16
    # missing slabs: holes down to the rubble fill
    missing = (hsh > 0.965) & (r > 3.2)
    h = np.where(missing, base - 0.32 + 0.05 * NZ.fbm(q * 3.0, 2), h)
    return h


def sdf(p):
    x, y, z = p[:, 0], p[:, 1], p[:, 2]
    r = np.sqrt(x * x + y * y)
    q = np.stack([x, y, z * 0.5], 1)
    edge = 0.07 * NZ.fbm(q * 1.4 + 5.0, 3)
    d_main = r - (R_TOP + edge)
    d_step = r - (R_STEP + edge * 1.4)
    h = top_height(p)
    upper = z - h
    main = smax(d_main, upper, 0.05)
    step = smax(d_step, z - np.minimum(h, STEP_TOP + 0.02 * NZ.perlin(q * 2.0)), 0.06)
    d = np.minimum(main, step)
    return smax(d, -(z - BOTTOM), 0.05)


def masks(p):
    x, y = p[:, 0], p[:, 1]
    r = np.sqrt(x * x + y * y)
    g = np.where(r < R_TOP - 0.15, pattern_value(x, y, 0), 0.0)
    glyph = np.clip((g - 0.3) / 0.45, 0.0, 1.0)
    q = np.stack([x, y, np.zeros_like(x)], 1)
    cd = crack_dist(x, y) + NZ.fbm(q * 5.0, 2) * 0.03
    crack = np.clip(1.0 - cd / 0.07, 0.0, 1.0)
    return crack, glyph


if __name__ == "__main__":
    sc.reset()
    lo = (-R_STEP - 0.4, -R_STEP - 0.4, BOTTOM - 0.1)
    hi = (R_STEP + 0.4, R_STEP + 0.4, TOP + 0.25)
    sc.build_asset("site_dais", sdf, masks, lo, hi, VOXEL, 8000, BAKE, extrusion=0.05, ray=0.16,
                   ao_steps=(0.04, 0.1, 0.25, 0.6), ao_strength=1.2, uv_angle=70.0, smooth_iters=10,
                   keep_below=BOTTOM + 0.2)
