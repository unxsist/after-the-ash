"""The colossal head of the fallen god, sunk into a crag of its own stone, its face turned up to the sky.

blender -b --python art/blender/sites/site_head.py [-- --voxel=0.06 --tris=42000 --bake=2048]
blender -b --python art/blender/sites/site_head.py -- --preview=build/x/head --voxel=0.12   (sculpt check)

Milestone 8 rebuild. The face is lofted from real proportions instead of blended ellipsoids: a table of
width, front and back against height gives the head's cross-sections (the eyes at half height, the nose
ending a third of the way down the lower half, a long oval jaw), and the features are sculpted on top: full
closed lids with the long curve of a sleeping eye, a straight nose, calm lips with lifted corners, long
pierced earlobes with glyphs, plaited hair sweeping back from a circlet carved with the glyph script
(art/inbox/site_textures/site_glyph_sheet.png, GPT image). Old markings
(art/inbox/sacred_02_face_marks/site_face_marks.png, GPT image) are carved over the brow and the cheeks and
light up with the god. Weathering: rain-worn pits and fine crazing under a few long cracks.

Meshed at a few centimetres, decimated into the game mesh and baked:
  site_head_n.png     tangent-space normal map
  site_head_mask.png  R = crack glow, G = ambient occlusion, B = cavity, A = glyphs (circlet, markings, lids,
                      the jewel, the earlobes)
  site_head_mask2.png R = hair, G = rain streaks down the face (where water ran), B = skin (the smooth carved face)
plus site_head.json: crystal anchors (position, normal, size, kind) along the cracks and the crown, in Godot
coordinates (Y up, the face looking toward +Z).
"""
import json
import math
import os
import sys

sys.path.insert(0, os.path.dirname(__file__))
import bpy  # noqa: E402
import numpy as np  # noqa: E402

import site_common as sc  # noqa: E402
from site_common import capsule, ellipsoid, smax, smin, sphere  # noqa: E402

ARGS = dict(a[2:].split("=", 1) for a in sys.argv[sys.argv.index("--") + 1:] if a.startswith("--") and "=" in a) \
    if "--" in sys.argv else {}
SCALE = 12.0          # metres per normalized unit (the head is 2 units from chin to crown)
TILT = 40.0           # lying back (degrees): the face looks up over the dais
ROLL = 9.0            # rolled a little onto its right cheek
CLIP = -7.0           # the mesh ends this far below the site's ground (the crag swallows the rest)
VOXEL = float(ARGS.get("voxel", "0.06"))
TRIS = int(ARGS.get("tris", "42000"))
BAKE = int(ARGS.get("bake", "2048"))
PREVIEW = ARGS.get("preview", "")

NZ = sc.Noise(11)
SHEET = os.path.join(sc.ROOT, "art", "inbox", "site_textures", "site_glyph_sheet.png")
MARKS = os.path.join(sc.ROOT, "art", "inbox", "sacred_02_face_marks", "site_face_marks.png")
_img = {}


def image(path, blur=0):
    key = (path, blur)
    if key not in _img:
        _img[key] = sc.load_gray(path, blur) if os.path.exists(path) else None
    return _img[key]


# ---------------------------------------------------------------- the loft

def table(rows):
    """Smooth lookup over height from sparse (z, value) rows (a blurred dense table)."""
    rows = sorted(rows)
    zs = np.linspace(-1.1, 1.1, 441, dtype=np.float32)
    v = np.interp(zs, [r[0] for r in rows], [r[1] for r in rows]).astype(np.float32)
    k = np.array([1, 4, 9, 14, 16, 14, 9, 4, 1], np.float32)
    k /= k.sum()
    pad = len(k) // 2
    v = np.convolve(np.pad(v, pad, mode="edge"), k, mode="valid")
    return zs, v


WIDTH = table([(1.02, 0.05), (0.97, 0.26), (0.86, 0.47), (0.70, 0.61), (0.50, 0.675), (0.30, 0.69), (0.10, 0.68),
               (0.0, 0.665), (-0.10, 0.645), (-0.25, 0.605), (-0.40, 0.555), (-0.55, 0.49), (-0.70, 0.40),
               (-0.82, 0.31), (-0.92, 0.215), (-0.99, 0.11), (-1.03, 0.04)])
FRONT = table([(1.02, -0.05), (0.96, 0.20), (0.86, 0.40), (0.72, 0.56), (0.56, 0.665), (0.40, 0.72), (0.26, 0.745),
               (0.14, 0.745), (0.04, 0.70), (-0.10, 0.685), (-0.30, 0.695), (-0.42, 0.715), (-0.50, 0.74),
               (-0.60, 0.745), (-0.72, 0.715), (-0.80, 0.69), (-0.90, 0.705), (-0.97, 0.67), (-1.03, 0.53)])
BACK = table([(1.02, -0.10), (0.96, -0.36), (0.86, -0.62), (0.70, -0.80), (0.50, -0.93), (0.30, -0.97), (0.10, -0.93),
              (-0.10, -0.80), (-0.30, -0.60), (-0.50, -0.32), (-0.70, -0.02), (-0.90, 0.20), (-1.03, 0.36)])


def lookup(t, z):
    return np.interp(z, t[0], t[1]).astype(np.float32)


def loft(q):
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    w = np.maximum(lookup(WIDTH, z), 0.02)
    ff = lookup(FRONT, z)
    fb = lookup(BACK, z)
    c = (ff + fb) * 0.5
    dd = np.maximum((ff - fb) * 0.5, 0.02)
    u = np.abs(x) / w
    v = np.abs(f - c) / dd
    p = 2.2
    r = (u ** p + v ** p) ** (1.0 / p)
    d = (r - 1.0) * np.minimum(w, dd)
    d = np.where(z > 1.02, np.maximum(d, z - 1.02), d)
    return np.where(z < -1.03, np.maximum(d, -1.03 - z), d)


def nose(q):
    """A straight, narrow bridge flowing out of the brow, with sloping side planes, a rounded tip, wings and
    nostrils."""
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    ax = np.abs(x)
    z_root, z_tip = 0.075, -0.355
    t = np.clip((z_root - z) / (z_root - z_tip), 0.0, 1.0)
    f_d = 0.712 + 0.238 * t ** 1.08                       # the bridge line
    w_top = 0.021 + 0.014 * t                             # half-width of the bridge
    w_base = 0.055 + 0.040 * t                            # half-width 0.2 behind it
    h = 0.2
    nf = w_base - w_top
    side = ((ax - w_top) * h + (f - f_d) * nf) / np.sqrt(h * h + nf * nf)
    d = smax(side, f - f_d, 0.028)
    under = (-0.402 + 0.26 * (f - 0.85)) - z              # the underside, rising to the tip
    d = smax(d, under, 0.022)
    d = smax(d, z - (z_root + 0.09), 0.08)
    d = smax(d, (f_d - 0.3) - f, 0.05)                    # the wedge ends inside the face
    d = smin(d, ellipsoid(q, (0, 0.912, -0.350), (0.041, 0.048, 0.044)), 0.035)     # tip
    qa = np.stack([ax, f, z], 1)
    d = smin(d, ellipsoid(qa, (0.066, 0.815, -0.378), (0.036, 0.055, 0.034)), 0.03)  # wings
    d = smax(d, -ellipsoid(qa, (0.036, 0.862, -0.412), (0.017, 0.04, 0.011)), 0.012)  # nostrils
    return d


def ear(qa):
    """A long-lobed ear: the helix, its hollow, a pierced lobe drawn down to the jaw."""
    d = ellipsoid(qa, (0.725, -0.10, -0.05), (0.052, 0.135, 0.215))
    d = smax(d, -ellipsoid(qa, (0.778, -0.085, -0.03), (0.04, 0.082, 0.14)), 0.02)    # the hollow
    d = smin(d, ellipsoid(qa, (0.715, -0.075, -0.40), (0.04, 0.078, 0.205)), 0.05)    # the long lobe, a flat drop
    d = smax(d, -ellipsoid(qa, (0.735, -0.07, -0.44), (0.09, 0.022, 0.07)), 0.012)    # the slit of the piercing
    return d


def hair_edge(z):
    """Where the hair ends toward the face (local f, by height), at the sides of the head."""
    return np.interp(z, [-1.0, -0.6, -0.3, 0.0, 0.4, 0.62], [-0.62, -0.44, -0.24, 0.02, 0.30, 0.42]).astype(np.float32)


def base_head(q):
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    ax = np.abs(x)
    qa = np.stack([ax, f, z], 1)
    d = loft(q)
    # jaw angles, chin, the neck
    d = smin(d, ellipsoid(qa, (0.47, 0.06, -0.50), (0.085, 0.17, 0.13)), 0.13)
    d = smin(d, ellipsoid(q, (0, 0.62, -0.885), (0.14, 0.105, 0.102)), 0.08)
    d = smin(d, ellipsoid(q, (0, 0.24, -0.85), (0.33, 0.40, 0.21)), 0.11)        # the floor of the jaw
    d = smin(d, capsule(q, (0, -0.14, -0.38), (0, -0.30, -2.7), 0.43, 0.58), 0.12)
    # hair: full over the crown and behind the ears, falling to the nape
    d = smin(d, ellipsoid(q, (0, -0.16, 0.20), (0.725, 0.90, 0.875)), 0.05)
    d = smin(d, ellipsoid(qa, (0.50, -0.46, -0.32), (0.25, 0.50, 0.72)), 0.09)
    # brow ridge, a long arch that flows into the nose
    d = smin(d, capsule(qa, (0.02, 0.725, 0.155), (0.24, 0.712, 0.17), 0.043), 0.075)
    d = smin(d, capsule(qa, (0.24, 0.712, 0.17), (0.50, 0.53, 0.115), 0.043, 0.03), 0.075)
    # cheekbones, and the plane falling away under them
    d = smin(d, ellipsoid(qa, (0.355, 0.435, -0.165), (0.17, 0.165, 0.10)), 0.13)
    d = smax(d, -ellipsoid(qa, (0.45, 0.70, -0.46), (0.13, 0.13, 0.15)), 0.12)
    # temples
    d = smax(d, -ellipsoid(qa, (0.62, 0.42, 0.14), (0.08, 0.13, 0.11)), 0.10)
    # eye sockets, soft, and the full closed lids over the eyeballs
    d = smax(d, -ellipsoid(qa, (0.285, 0.862, 0.022), (0.205, 0.163, 0.092)), 0.085)
    d = smin(d, ellipsoid(qa, (0.285, 0.525, -0.002), (0.178, 0.17, 0.112)), 0.05)
    d = smin(d, nose(q), 0.035)
    # the mouth: a forward muzzle, cupid's bow, full lips, the hollow under the lower lip
    d = smin(d, ellipsoid(q, (0, 0.60, -0.60), (0.252, 0.15, 0.195)), 0.08)
    d = smin(d, ellipsoid(q, (0, 0.735, -0.575), (0.166, 0.072, 0.040)), 0.022)
    d = smin(d, ellipsoid(qa, (0.042, 0.757, -0.564), (0.05, 0.052, 0.027)), 0.012)
    d = smin(d, ellipsoid(q, (0, 0.735, -0.668), (0.128, 0.068, 0.052)), 0.024)
    d = smax(d, -ellipsoid(qa, (0.178, 0.75, -0.612), (0.024, 0.05, 0.026)), 0.018)   # mouth corners
    d = smax(d, -ellipsoid(q, (0, 0.815, -0.765), (0.105, 0.05, 0.028)), 0.03)        # under the lip
    d = smin(d, ear(qa), 0.035)
    return d


# ---------------------------------------------------------------- carved and weathered detail

def groove(d, dist, width, depth):
    """A V-shaped groove (dist = distance to its centre line) cut into the surface d."""
    r = dist - width * np.clip(1.0 + d / depth, 0.0, 1.0)
    region = np.maximum(r, -(d + depth))
    return smax(d, -region, 0.004)


def band_z(f):
    """Centre height of the circlet around the head (local units)."""
    return 0.515 + 0.085 * f


BAND_HALF = 0.082
GLYPH_STEP = 0.235  # radians between the circlet's glyphs

# Long cracks. Each: projection axis (the groove is cut along it), 2D points in the other two local axes, surface
# width at the start and the end, depth, the side of the head it may cut.
#   axis "f": points are (x, z); "z": (x, f); "x": (f, z).
CRACKS = [
    ("f", [(0.23, 0.98), (0.30, 0.74), (0.385, 0.50), (0.455, 0.27), (0.50, 0.08), (0.475, -0.12), (0.525, -0.36),
           (0.44, -0.62), (0.40, -0.86)], 0.022, 0.009, 0.06, ("f", 0.1)),
    ("f", [(0.485, -0.02), (0.40, -0.17), (0.33, -0.23), (0.29, -0.35)], 0.012, 0.005, 0.035, ("f", 0.15)),
    ("f", [(-0.30, 0.64), (-0.335, 0.49), (-0.285, 0.39), (-0.33, 0.27)], 0.010, 0.004, 0.03, ("f", 0.3)),
    ("f", [(-0.40, -0.72), (-0.31, -0.80), (-0.20, -0.86), (-0.15, -0.98)], 0.013, 0.006, 0.035, ("f", 0.0)),
    ("z", [(-0.55, 0.0), (-0.34, 0.12), (-0.12, 0.05), (0.04, -0.22), (0.02, -0.60)], 0.024, 0.012, 0.06, ("z", 0.5)),
]


def worley_crazing(p, scale):
    """Distance to the cell walls of a jittered grid (0 on a wall): the craquelure of very old stone."""
    p = p * scale
    cell = np.floor(p).astype(np.int64)
    best1 = np.full(len(p), 9.0, np.float32)
    best2 = np.full(len(p), 9.0, np.float32)
    perm = NZ.perm
    for dz in (-1, 0, 1):
        for dy in (-1, 0, 1):
            for dx in (-1, 0, 1):
                c = cell + np.array([dx, dy, dz])
                h = perm[(perm[(perm[c[:, 0] & 255] + c[:, 1]) & 255] + c[:, 2]) & 255]
                jit = np.stack([perm[(h + 1) & 255], perm[(h + 37) & 255], perm[(h + 91) & 255]], 1) / 255.0
                r = c + jit.astype(np.float32) - p
                dist = np.sqrt((r * r).sum(1))
                closer = dist < best1
                best2 = np.where(closer, best1, np.minimum(best2, dist))
                best1 = np.where(closer, dist, best1)
    return (best2 - best1) / scale


def details(q, d):
    """Band, carvings, hair, weathering and cracks on the points near the surface. Returns d and the masks."""
    x, f, z = q[:, 0], q[:, 1], q[:, 2]
    ax = np.abs(x)
    phi = np.arctan2(x, f)
    rho = np.sqrt(x * x + f * f)
    dz = z - band_z(f)
    on_band = np.abs(dz) - BAND_HALF
    # hair: above the circlet, and behind the line that runs in front of the ears down to the nape
    edge = hair_edge(z)
    behind = np.clip((edge - f) / 0.03, 0.0, 1.0) * np.clip((ax - 0.12) / 0.1, 0.0, 1.0)
    behind = np.maximum(behind, np.clip((-0.42 - f) / 0.05, 0.0, 1.0))
    hair = np.maximum(np.clip((dz - BAND_HALF) / 0.012, 0.0, 1.0), behind * (dz < 0))
    # plaited locks sweeping from the crown: thick ropes with a woven chevron, fine strands within
    azim = np.arctan2(x, f + 0.12)
    meander = 0.5 * np.sin(z * 2.6 + azim * 1.7) * np.clip(0.9 - z, 0.0, 1.0)
    wander = 0.16 * NZ.perlin(np.stack([azim * 2.0, z * 1.3, azim * 0.0 + 3.0], 1))
    u = (azim + meander * 0.22 + wander) * 17.0 / math.pi
    frac = u - np.floor(u)
    across = np.abs(frac - 0.5) * 2.0                     # 0 at a lock's middle, 1 between locks
    # every third lock is a plait: a slanted weave along it; the others are combed strands
    which = np.floor(u) % 3 == 0
    weave = np.abs(((z * 8.5 + (frac - 0.5) * 1.1 * np.where(frac > 0.5, 1.0, -1.0)) % 1.0) - 0.5) * 2.0
    strands = 0.5 + 0.5 * np.cos(u * 6.283 * 5.0)
    fade = np.clip((rho - 0.05) / 0.22, 0.0, 1.0)         # the locks gather at the crown
    relief = 0.034 * (1.0 - across ** 2.4) - 0.012
    relief = relief + np.where(which, 0.009 * (weave - 0.5) * (1.0 - across ** 3.0), 0.0035 * strands)
    d = d - hair * (0.014 + relief * fade)
    # the circlet: a raised band hugging the head, a glyph in every cell, fine borders
    band = np.maximum(d - 0.034, on_band)
    d = smin(d, band, 0.006)
    in_band = (on_band < 0.0) & (np.abs(phi) < 2.75)
    cell = np.round(phi / GLYPH_STEP)
    du = (phi - cell * GLYPH_STEP) * rho
    borders = np.abs(np.abs(dz) - 0.067)
    glyph_dist = np.where(in_band, borders, 1.0)
    glyph = np.clip(1.0 - glyph_dist / 0.008, 0.0, 1.0)
    sheet = image(SHEET, 1)
    if sheet is not None:
        idx = cell.astype(np.int64) & 15
        cx = (idx % 4).astype(np.float32)
        cy = (idx // 4).astype(np.float32)
        size = 0.112 / 0.75                                # one glyph's cell in local units (its margin is black)
        gu = np.clip(du / size + 0.5, 0.0, 1.0)
        gv = np.clip(dz / size + 0.5, 0.0, 1.0)
        val = sc.sample(sheet, (cx + gu) * 0.25, (3.0 - cy + gv) * 0.25)
        val = np.where(in_band, val, 0.0)
        d = np.where(val > 0.05, d + (val - 0.05) * 0.016, d)
        glyph = np.maximum(glyph, np.clip((val - 0.25) / 0.3, 0.0, 1.0))
    d = np.where(in_band, groove(d, glyph_dist, 0.006, 0.014), d)
    # the forehead jewel socket (a crystal sits in it)
    jewel_c = np.array([0.0, 0.725, band_z(0.725)], np.float32)
    dj = sphere(q, jewel_c, 0.056)
    d = smax(d, -dj, 0.01)
    glyph = np.maximum(glyph, np.clip(1.0 - (dj + 0.01) / 0.02, 0.0, 1.0))
    # the old markings over the face (a mirrored mask, so it is perfectly symmetric)
    marks = image(MARKS, 1)
    face = f > 0.28
    if marks is not None:
        mu = np.clip(ax / 0.70, 0.0, 1.0) * 0.5
        mv = np.clip((z + 1.0) / 1.56, 0.0, 1.0)
        v_r = sc.sample(marks, 0.5 + mu, mv)
        v_l = sc.sample(marks, 0.5 - mu, mv)
        val = np.where(face & (hair < 0.5) & (on_band > 0.0), np.maximum(v_r, v_l), 0.0)
        d = np.where(val > 0.1, d + (val - 0.1) * 0.010, d)
        glyph = np.maximum(glyph, np.clip((val - 0.3) / 0.3, 0.0, 1.0))
    # eyes: the long lower curve of a sleeping eye, the lash line lifting at the outer corner
    ex = ax - 0.285
    in_eye = (np.abs(ex) < 0.158) & (f > 0.45)
    lid_z = -0.048 + 1.05 * ex * ex + 0.075 * ex
    lid = np.where(in_eye, np.abs(z - lid_z), 1.0)
    d = groove(d, lid, 0.0075, 0.024)
    glyph = np.maximum(glyph, np.clip(1.0 - lid / 0.008, 0.0, 1.0) * in_eye)
    crease = np.where((np.abs(ex) < 0.13) & (f > 0.45), np.abs(z - (0.066 - 1.5 * ex * ex + 0.04 * ex)), 1.0)
    d = groove(d, crease, 0.009, 0.004)
    # a slender carved brow
    brow, _ = sc.polyline2(ax, z, [(0.10, 0.165), (0.20, 0.195), (0.32, 0.20), (0.44, 0.165), (0.525, 0.10)])
    d = np.where(f > 0.42, groove(d, brow, 0.009, 0.006), d)
    # mouth line, the corners lifting a little; the philtrum; nasolabial folds, faint
    mouth = np.where((ax < 0.178) & (f > 0.55), np.abs(z - (-0.622 + 0.50 * x * x - 0.007 * np.exp(-x * x / 0.0018))), 1.0)
    d = groove(d, mouth, 0.008, 0.028)
    phil = np.where((z < -0.435) & (z > -0.555) & (f > 0.7), ax, 1.0)
    d = groove(d, phil, 0.017, 0.006)
    nl, _ = sc.polyline2(ax, z, [(0.122, -0.33), (0.175, -0.45), (0.24, -0.58)])
    d = np.where(f > 0.5, groove(d, nl, 0.024, 0.005), d)
    # glyphs drawn down the long earlobes
    lobe = (ax > 0.64) & (z < -0.26) & (z > -0.60) & (f > -0.20) & (f < 0.06)
    lobe_d = np.abs(np.sqrt((f + 0.075) ** 2 + ((z + 0.52) % 0.11 - 0.055) ** 2) - 0.024)
    lobe_d = np.where(lobe & (np.abs(z + 0.44) > 0.09), lobe_d, 1.0)
    d = groove(d, lobe_d, 0.005, 0.009)
    glyph = np.maximum(glyph, np.clip(1.0 - lobe_d / 0.008, 0.0, 1.0))
    # weathering: broad undulation, erosion, pits, a craquelure on the bare stone
    skin = (1.0 - hair) * (on_band > 0.0)
    d = d + 0.0065 * NZ.perlin(q * 2.6) + 0.0034 * NZ.fbm(q * 7.0, 3) + 0.0012 * NZ.fbm(q * 24.0, 2)
    pits = np.maximum(NZ.perlin(q * 31.0 + 5.0) - 0.42, 0.0)
    d = d + pits * 0.010
    # the craquelure comes in patches, finer than the features: old stone, not dried mud
    patch = np.clip(NZ.perlin(q * 3.1 + 21.0) * 2.2 + 0.2, 0.0, 1.0)
    craze = worley_crazing(q + 0.02 * NZ.perlin(q * 9.0)[:, None], 9.0)
    d = d + np.clip(1.0 - craze / 0.0035, 0.0, 1.0) * 0.0032 * skin * patch
    # long cracks
    crack = np.zeros(len(q), np.float32)
    jag = NZ.fbm(q * 19.0 + 3.0, 2) * 0.0065
    for axis, pts, w0, w1, depth, side in CRACKS:
        if axis == "f":
            a, b = x, z
        elif axis == "z":
            a, b = x, f
        else:
            a, b = f, z
        dist, s = sc.polyline2(a, b, pts)
        dist = dist + jag
        sax, sv = side
        coord = {"f": f, "z": z, "x": x, "-x": -x}[sax]
        limit = sv if sax != "-x" else -sv
        # a crack thins out to nothing before the side of the head it may not reach
        taper = np.clip((coord - limit) / 0.14, 0.0, 1.0)
        w = (w0 + (w1 - w0) * s) * taper + 1e-4
        ok = taper > 0.0
        dist = np.where(ok, dist, 1.0)
        d = groove(d, dist, w, depth * np.maximum(taper, 0.05))
        crack = np.maximum(crack, np.clip(1.0 - dist / (w * 1.35), 0.0, 1.0) * ok)
    # rain streaks: water ran down the face from the brow and the nose (the face is lying back, so along -z locally)
    streak = np.maximum(NZ.perlin(np.stack([x * 15.0, x * 0.0, z * 1.2], 1)) * 1.6 + 0.2, 0.0)
    return d, crack, glyph, hair, np.clip(streak, 0.0, 1.0), skin


# ---------------------------------------------------------------- pose

R_TILT = sc.rot_matrix((1, 0, 0), TILT)       # local (x, f, z): rotates the face up
R_ROLL = sc.rot_matrix((0, 1, 0), -ROLL)      # about the face axis
R = R_TILT @ R_ROLL
OFFSET = np.zeros(3, np.float32)


def to_local(p_site):
    """Site frame (x, f, z) metres -> head local (normalized)."""
    return ((p_site - OFFSET) @ R) / SCALE


def to_site(q):
    return (q * SCALE) @ R.T + OFFSET


def head_sdf_site(p, with_masks=False):
    """Signed distance (m) in the site frame (x, f, z with f = the face's horizontal direction)."""
    q = to_local(p).astype(np.float32)
    d = base_head(q)
    near = np.abs(d) < 0.075
    crack = np.zeros(len(q), np.float32)
    glyph = np.zeros(len(q), np.float32)
    hair = np.zeros(len(q), np.float32)
    streak = np.zeros(len(q), np.float32)
    skin = np.zeros(len(q), np.float32)
    if near.any():
        dn, cn, gn, hn, sn, kn = details(q[near], d[near])
        d[near] = dn
        crack[near] = cn
        glyph[near] = gn
        hair[near] = hn
        streak[near] = sn
        skin[near] = kn
    dist = d * SCALE
    dist = np.maximum(dist, -(p[:, 2] - CLIP))
    if with_masks:
        return dist, crack, glyph, hair, streak, skin
    return dist


def surface_along(origin_local, direction_local, t_max=2.0):
    """First surface hit (local units) marching from origin along direction, by bisection."""
    o = np.asarray(origin_local, np.float32)
    dvec = np.asarray(direction_local, np.float32)
    dvec = dvec / np.linalg.norm(dvec)
    ts = np.linspace(0.0, t_max, 400, dtype=np.float32)
    pts = o[None, :] + ts[:, None] * dvec[None, :]
    vals = head_sdf_site(to_site(pts))
    inside = np.nonzero(vals < 0.0)[0]
    if len(inside) == 0:
        return None
    i = inside[0]
    if i == 0:
        return None
    a, b = ts[i - 1], ts[i]
    for _ in range(20):
        m = (a + b) * 0.5
        if head_sdf_site(to_site((o + m * dvec)[None, :]))[0] < 0.0:
            b = m
        else:
            a = m
    return o + a * dvec


def gradient_site(p, e=0.03):
    p = np.asarray(p, np.float32)
    offs = np.eye(3, dtype=np.float32) * e
    pts = np.concatenate([p[None, :] + offs, p[None, :] - offs])
    v = head_sdf_site(pts)
    g = v[:3] - v[3:]
    return g / max(np.linalg.norm(g), 1e-6)


def crystal_anchors():
    """Crystal positions along the cracks and in a crown behind the circlet (site frame, metres)."""
    rng = np.random.RandomState(5)
    anchors = []

    def add(local_hit, size, kind):
        if local_hit is None:
            return
        p = to_site(local_hit[None, :])[0]
        if p[2] < 0.2:
            return
        n = gradient_site(p)
        anchors.append({"pos": p, "normal": n, "size": size, "kind": kind})

    for ci, (axis, pts, w0, w1, depth, side) in enumerate(CRACKS):
        pts = np.asarray(pts, np.float32)
        seg = np.sqrt((np.diff(pts, axis=0) ** 2).sum(1))
        total = seg.sum()
        count = max(2, int(total / 0.17))
        for k in range(count):
            s = (k + rng.uniform(0.2, 0.8)) / count
            target = s * total
            acc = 0.0
            for i, ln in enumerate(seg):
                if acc + ln >= target:
                    t = (target - acc) / ln
                    uv = pts[i] + (pts[i + 1] - pts[i]) * t
                    break
                acc += ln
            if axis == "f":
                o = np.array([uv[0], 1.6, uv[1]], np.float32)
                dvec = (0, -1, 0)
            elif axis == "z":
                o = np.array([uv[0], uv[1], 1.6], np.float32)
                dvec = (0, 0, -1)
            else:
                o = np.array([-1.6, uv[0], uv[1]], np.float32)
                dvec = (1, 0, 0)
            hit = surface_along(o, dvec, 3.2)
            if hit is None:
                continue
            hit = hit + np.asarray(dvec, np.float32) * 0.03  # seat it inside the crack
            w = w0 + (w1 - w0) * s
            add(hit, float(w * SCALE * rng.uniform(2.4, 4.2)), "crack")
    # the crown: crystals growing out of the hair behind the circlet, tallest over the brow
    for i in range(26):
        phi = -2.3 + 4.6 * (i + rng.uniform(0.2, 0.8)) / 26
        el = rng.uniform(0.42, 0.72)
        dirv = np.array([math.sin(phi) * math.cos(el), math.cos(phi) * math.cos(el) - 0.15, math.sin(el)], np.float32)
        hit = surface_along(np.array([0, -0.12, 0.25], np.float32) + dirv * 1.6, -dirv, 1.6)
        add(hit, float(rng.uniform(0.8, 1.7) * (1.0 + 0.55 * math.cos(phi))), "crown")
    # the forehead jewel
    add(np.array([0.0, 0.725, band_z(0.725)], np.float32), 1.4, "jewel")
    return anchors


def site_to_blender(p):
    """Site (x, f, z) -> Blender (x, y = -f, z): the face looks toward Blender -Y."""
    p = np.asarray(p, np.float32)
    return np.stack([p[..., 0], -p[..., 1], p[..., 2]], -1)


def seat():
    global OFFSET
    # Seat the head: the chin just clear of the ground.
    chin = to_site(np.array([[0.0, 0.62, -0.98]], np.float32))[0]
    OFFSET = np.array([0.0, 0.0, 0.6 - chin[2]], np.float32)


def bounds():
    corners = np.array([[x, f, z] for x in (-0.86, 0.86) for f in (-1.12, 1.08) for z in (-1.15, 1.12)], np.float32)
    cs = to_site(corners)
    lo = cs.min(0) - 0.4
    hi = cs.max(0) + 0.4
    lo[2] = CLIP - 0.3
    return lo, hi


def main():
    sc.reset()
    seat()
    lo, hi = bounds()
    verts, quads = sc.sdf_to_mesh(head_sdf_site, lo, hi, VOXEL)
    high = sc.mesh_object("high", site_to_blender(verts), quads[:, ::-1])
    if PREVIEW:
        sc.preview_views(high, PREVIEW, [
            ("front", (0.0, -42.0, 36.0), (0.0, 1.0, 5.0), 40.0),
            ("three", (28.0, -38.0, 20.0), (0.0, 0.0, 5.0), 38.0),
            ("side", (52.0, -6.0, 8.0), (0.0, 0.0, 5.0), 36.0),
            ("dais", (-6.0, -42.0, 3.0), (0.0, 0.0, 6.0), 42.0),
            ("top", (12.0, -22.0, 52.0), (0.0, 1.0, 4.0), 42.0),
            ("close", (-9.0, -30.0, 25.0), (0.0, -9.0, 8.0), 24.0),
        ])
        return
    _, crack, glyph, hair, streak, skin = head_sdf_site(verts, with_masks=True)
    # cavity: how much the surface is enclosed at ~0.4 m (Laplacian of the distance field)
    e = 0.4
    lap = np.zeros(len(verts), np.float32)
    for k in range(3):
        o = np.zeros(3, np.float32)
        o[k] = e
        lap += head_sdf_site(verts + o) + head_sdf_site(verts - o)
    cav = np.clip(lap / 6.0 / e * 2.5, 0.0, 1.0)  # >0 in hollows
    # site -> Blender mirrors Y, which flips the winding back
    nrm = sc.vert_normals(high)
    nrm_site = np.stack([nrm[:, 0], -nrm[:, 1], nrm[:, 2]], 1)
    ao = sc.sdf_ao(head_sdf_site, verts, nrm_site, strength=1.6)
    # the ground occludes too
    ao *= np.clip(0.55 + verts[:, 2] / 4.0, 0.0, 1.0) ** 0.5
    one = np.ones_like(crack)
    sc.set_point_colors(high, "mask_a", np.stack([crack, ao, cav, one], 1))
    sc.set_point_colors(high, "mask_b", np.stack([glyph, glyph, glyph, one], 1))
    sc.set_point_colors(high, "mask_c", np.stack([hair, streak, skin, one], 1))
    print(f"high: {sc.tri_count(high)} tris")
    low = sc.decimate_copy(high, "mesh", TRIS)
    # drop the buried underside
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(low.data)
    bm.normal_update()
    dead = [fc for fc in bm.faces if fc.calc_center_median().z < CLIP + 0.25 and fc.normal.z < -0.7]
    bmesh.ops.delete(bm, geom=dead, context="FACES")
    bm.to_mesh(low.data)
    bm.free()
    sc.triangulate(low)
    low.data.materials.append(bpy.data.materials.new("site_stone"))
    sc.smart_uv(low, 66.0, 0.003, smooth_iters=40)
    print(f"low: {sc.tri_count(low)} tris")
    baked = sc.bake_set(low, high, BAKE, extrusion=0.12, ray=0.45, emit_attr=["mask_a", "mask_b", "mask_c"], ao=False)
    os.makedirs(sc.MODELS, exist_ok=True)
    sc.save_png(os.path.join(sc.MODELS, "site_head_n.png"), baked["normal"], "RGB")
    a, b, c = baked["mask_a"], baked["mask_b"], baked["mask_c"]
    sc.save_png(os.path.join(sc.MODELS, "site_head_mask.png"), np.stack([a[..., 0], a[..., 1], a[..., 2], b[..., 0]], -1), "RGBA")
    sc.save_png(os.path.join(sc.MODELS, "site_head_mask2.png"), np.stack([c[..., 0], c[..., 1], c[..., 2], np.ones_like(c[..., 0])], -1), "RGB")
    # crystals
    anchors = crystal_anchors()
    out = [{"pos": sc.to_godot(site_to_blender(a["pos"])), "normal": sc.to_godot(site_to_blender(a["normal"])),
            "size": round(a["size"], 3), "kind": a["kind"]} for a in anchors]
    top = float(verts[:, 2].max())
    info = {"height": round(top, 2), "scale": SCALE, "tilt": TILT, "roll": ROLL, "crystals": out,
            "jewel": out[-1]["pos"] if out and out[-1]["kind"] == "jewel" else None}
    with open(os.path.join(sc.MODELS, "site_head.json"), "w") as fh:
        json.dump(info, fh, indent=1)
    print(f"head: top {top:.1f} m, {len(out)} crystal anchors")
    bpy.data.objects.remove(high)
    low.data.materials.clear()
    low.data.materials.append(bpy.data.materials.new("site_stone"))
    sc.export_glb(low, "site_head")


if __name__ == "__main__":
    main()
