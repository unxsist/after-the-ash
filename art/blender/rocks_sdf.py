"""Rocks v2: sculpted coastal, hill and forest rocks, plus scree and pebble patches.

blender -b --python art/blender/rocks_sdf.py [-- id ... --voxel=0.05 --bake=1024]

The big rocks are signed distance fields (numpy) meshed with OpenVDB into a dense high-poly mesh,
decimated to the game mesh and baked high to low (tangent normals, <id>_n.png) with Cycles, using the
sculpt helpers of art/blender/sites/site_common.py. Vertex colours follow the rock convention
(art/blender/README.md): B = ambient occlusion (from the field), A = convexity for edge wear. The
scree and pebble patches are many small low-poly stones in one mesh (no bake; rock.gdshader's triplanar
detail is enough at their size).

Conventions: 1 unit = 1 m, Z-up, origin at the base centre, the ground at z = 0 (rocks reach below).
"""
import math
import os
import random
import sys

HERE = os.path.dirname(__file__)
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "sites"))
import bmesh  # noqa: E402
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import site_common as sc  # noqa: E402
import veg_common as vc  # noqa: E402
from site_common import box, ellipsoid, length, smax, smin  # noqa: E402

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ARGS = dict(a[2:].split("=", 1) for a in ARGV if a.startswith("--") and "=" in a)
IDS = [a for a in ARGV if not a.startswith("--")]
VOXEL = float(ARGS.get("voxel", "0"))  # 0 = per-rock default
BAKE = int(ARGS.get("bake", "1024"))
OUT = os.path.join(vc.MODELS, "rocks")


def hash1(x):
    return np.modf(np.sin(x * 12.9898 + 4.1414) * 43758.5453)[0] % 1.0


def strata(z, h, nz, P, wobble=0.35):
    """Bedding: layer index and position inside the layer (0..1) of wavy sedimentary beds."""
    zz = z / h + wobble * nz.fbm(P * 0.18, 2)
    layer = np.floor(zz)
    return layer, zz - layer


def bevel(f, w=0.14):
    """1 at a bedding joint, 0 inside the layer."""
    return np.clip(1.0 - np.minimum(f, 1.0 - f) / w, 0.0, 1.0) ** 2


def cracks(nz, P, freq, width=0.08):
    """Thin crack lines (0..1) from the zero crossings of noise."""
    return np.clip(1.0 - np.abs(nz.fbm(P * freq, 3)) / width, 0.0, 1.0) ** 2


# ---------------------------------------------------------------- shapes

def sea_stack_sdf(seed=11):
    """A sea stack (M8 world: re-sculpted; the old smooth rounded column had an unfortunate silhouette, on the horizon of
    every village view). A broken block of bedded rock: a main tower with a jagged, slanted top, a lower shoulder to
    one side and a detached fin on the other, all cut by the same level beds and vertical joints into blocks and
    ledges, standing on a wave-cut apron of fallen slabs."""
    nz = sc.Noise(seed)

    def f(P):
        x, y, z = P[:, 0], P[:, 1], P[:, 2]
        # bold level beds of uneven thickness; they set back and forth (ledges), and the rock narrows upward in steps
        zw = z + 0.6 * np.sin(z * 0.55 + 1.3) + 0.35 * nz.fbm(P * 0.1, 2)
        layer, fr = strata(zw, 1.5, nz, P, wobble=0.1)
        r1, r2 = hash1(layer), hash1(layer + 37.0)
        step = 1.0 + 0.05 * (r1 - 0.5)
        q = np.stack([x / step + 0.14 * (r2 - 0.5), y / step - 0.1 * (r1 - 0.5), z], 1)
        # masses: (centre x, y, half x at the base, half x at the top, half y base, half y top, height)
        d = None
        for cx, cy, ax0, ax1, ay0, ay1, H in ((-0.3, 0.1, 2.5, 1.35, 2.0, 1.15, 10.0), (2.3, -0.5, 1.7, 0.75, 1.5, 0.7, 6.2),
                                              (-3.1, 0.7, 1.05, 0.4, 0.9, 0.35, 4.2)):
            t = np.clip(z / H, 0.0, 1.0)
            hx = ax0 + (ax1 - ax0) * t
            hy = ay0 + (ay1 - ay0) * t
            b = np.maximum(np.abs(q[:, 0] - cx) - hx, np.abs(q[:, 1] - cy) - hy)
            # a slanted, jagged top on each mass
            b = smax(b, (z - H) + 0.55 * (q[:, 0] - cx) + 0.2 * (q[:, 1] - cy) + 0.9 * nz.fbm(P * 0.4 + cx, 3), 0.25)
            d = b if d is None else smin(d, b, 0.35)
        # a big diagonal fracture takes a corner off the tower; the waves have cut a notch around the foot
        d = smax(d, -(np.abs(x * 0.8 - y * 0.6 + 0.9 - 0.12 * z) - 0.12) - 0.2 + np.clip(4.0 - z, 0.0, 4.0) * 0.5, 0.15)
        d += 0.28 * np.exp(-((z - 0.7) / 0.6) ** 2)
        # the fallen slabs of the apron
        apron = box(P, (0.2, 0.0, -0.8), (4.2, 3.2, 1.25), 0.4) + 0.5 * nz.fbm(P * 0.45 + 9.0, 3)
        d = smin(d, apron, 0.25)
        # ledges at the bedding joints, vertical joints into blocks, weathering and grain
        # (Weak: strong regular joints and ledges read as a masonry tower from the village camera.)
        d += 0.06 * bevel(fr, 0.1) * (r1 > 0.45)
        jx = np.abs(np.sin((x + 1.1 * nz.perlin(P * 0.22)) * 0.85 + r1 * 6.0))
        jy = np.abs(np.sin((y + 1.1 * nz.perlin(P * 0.22 + 5.0)) * 0.95 + r2 * 6.0))
        d += 0.05 * np.clip(1.0 - np.minimum(jx, jy) * 6.0, 0.0, 1.0)
        d += 0.26 * nz.fbm(P * 0.42, 4) + 0.05 * nz.fbm(P * 1.8, 3)
        d += 0.04 * cracks(nz, P + 7.0, 0.8)
        return d
    return f, (-5.4, -4.4, -2.6), (5.4, 4.4, 11.4)


def ledge_sdf(seed=21):
    """Rock shelves jutting out of a slope (front = -Y): three beds of uneven thickness, each reaching
    out a different way, their fronts split into blocks by vertical joints and worn round. Deep, so
    the back disappears into the hillside."""
    nz = sc.Noise(seed)

    def f(P):
        x, y, z = P[:, 0], P[:, 1], P[:, 2]
        d = None
        for k, (z0, th, front, half_w, xo) in enumerate(((-0.3, 0.8, -1.6, 2.6, 0.0), (0.45, 0.55, -2.4, 2.1, 0.5),
                                                          (0.95, 0.7, -1.9, 1.6, -0.6))):
            yc = (front + 3.5) * 0.5
            # the front wanders in and out along x; joints notch it into blocks
            wander = 0.6 * nz.fbm(np.stack([x * 0.4, 0 * x + k * 3.0, 0 * x], 1), 2)
            joint = np.clip(1.0 - np.abs(np.sin((x + 0.7 * k) * 1.35 + 0.4 * nz.perlin(P * 0.5))) * 7.0, 0, 1)
            Q = np.stack([x, y + wander + 0.35 * joint * np.clip(-y / 2.0, 0, 1), z], 1)
            b = box(Q, (xo, yc, z0 + th * 0.5), (half_w, (3.5 - front) * 0.5, th * 0.5), 0.32)
            b += 0.12 * nz.fbm(P * np.array([0.5, 0.5, 1.2], np.float32) + k * 5.0, 3)
            d = b if d is None else smin(d, b, 0.3)
        # one broader, rounded mass behind and below ties the shelves to the hill
        d = smin(d, ellipsoid(P, (0.0, 1.6, 0.0), (3.0, 2.2, 1.2)), 0.5)
        d += 0.16 * nz.fbm(P * 0.35, 3) + 0.04 * nz.fbm(P * 2.2, 3) + 0.04 * cracks(nz, P, 0.7)
        # cut away underneath so it doesn't need to sit flat
        return smax(d, -(z + 0.7), 0.1)
    return f, (-3.4, -3.6, -1.0), (3.6, 3.9, 2.2)


def sea_boulder_sdf(seed=31):
    """A smooth, sea-rounded boulder with honeycomb pits on its weather side."""
    nz = sc.Noise(seed)

    def f(P):
        d = ellipsoid(P, (0.0, 0.0, 0.45), (1.25, 1.0, 0.85))
        d = smin(d, ellipsoid(P, (0.55, 0.3, 0.3), (0.8, 0.7, 0.6)), 0.35)
        # (M8 world: facets and a few fractures. Worm-like pits over the whole stone read as a brain lying on the beach.)
        d += 0.14 * nz.fbm(P * 0.7, 3) + 0.03 * nz.fbm(P * 3.0, 2)
        d = smax(d, (P @ np.array([0.62, 0.3, 0.72], np.float32)) - 0.98, 0.1)
        d = smax(d, (P @ np.array([-0.7, 0.45, 0.55], np.float32)) - 0.82, 0.1)
        d = smax(d, (P @ np.array([0.1, -0.85, 0.5], np.float32)) - 0.8, 0.1)
        d += 0.05 * cracks(nz, P + 3.0, 0.75)
        # tafoni: a few weathering pits on the weather side only, in a patch
        cell = np.abs(nz.perlin(P * 3.2)) + 0.6 * np.abs(nz.perlin(P * 6.1 + 2.0))
        side = np.clip((P[:, 0] + P[:, 2] * 0.5 - 0.55) / 0.5, 0.0, 1.0)
        d += 0.03 * np.clip(0.3 - cell, 0.0, 1.0) / 0.3 * side
        return d
    return f, (-1.6, -1.4, -0.6), (1.9, 1.5, 1.45)


def outcrop_sdf(seed=41):
    """Tilted bedrock fins breaking through the ground: four parallel slabs dipping ~60 degrees."""
    nz = sc.Noise(seed)
    rot = sc.rot_matrix((1.0, 0.0, 0.0), -28.0)

    def f(P):
        Q = P @ rot.T
        d = None
        for k, (y0, th, top, x0, half) in enumerate(((-1.3, 0.55, 2.6, 0.2, 2.6), (-0.6, 0.5, 3.4, -0.3, 2.9),
                                                       (0.1, 0.6, 2.9, 0.4, 2.4), (0.85, 0.45, 2.0, -0.5, 2.0))):
            b = box(Q, (x0, y0, top * 0.5 - 0.6), (half, th * 0.5, top * 0.5 + 0.6), 0.2)
            # eroded, rounded tops of different heights
            b = smax(b, Q[:, 2] - top + 0.5 * nz.fbm(Q * 0.5 + k * 3.0, 3) + 0.4 * np.abs(Q[:, 0] - x0) / half, 0.4)
            d = b if d is None else smin(d, b, 0.15)
        d += 0.12 * nz.fbm(P * 0.6, 4) + 0.035 * nz.fbm(P * 2.4, 3)
        d += 0.06 * cracks(nz, P, 0.8)
        return d
    return f, (-3.6, -3.0, -1.0), (3.6, 3.2, 4.0)


def boulder_moss_sdf(seed=51):
    """An old forest boulder: soft, rounded, half-sunk, a cleft through it."""
    nz = sc.Noise(seed)

    def f(P):
        d = ellipsoid(P, (0.0, 0.0, 0.35), (1.35, 1.15, 0.95))
        d = smin(d, ellipsoid(P, (-0.7, 0.4, 0.15), (0.8, 0.7, 0.65)), 0.4)
        d += 0.14 * nz.fbm(P * 0.7, 3) + 0.03 * nz.fbm(P * 2.5, 2)
        # the cleft
        d = smax(d, -(np.abs(P[:, 0] * 0.9 + P[:, 1] * 0.4 - 0.25) - 0.05 + 0.15 * (P[:, 2] - 1.0)), 0.12)
        return d
    return f, (-2.0, -1.5, -0.7), (1.6, 1.6, 1.4)


def fractured_sdf(seed, radii, centre_z, cuts, depth, soft=0.08, noise_amp=0.06, crack_amp=0.035,
                  flat_top=None, layers=None):
    """A weathered stone: an ellipsoid split by random fracture planes (faceted faces with worn,
    rounded edges), with fractal weathering and a few cracks. flat_top: (z, softness) shears it flat;
    layers: (thickness, depth) adds faint bedding."""
    nz = sc.Noise(seed)
    rng = np.random.RandomState(seed)
    r = np.asarray(radii, np.float32)
    planes = []
    for _ in range(cuts):
        n = rng.normal(size=3)
        n[2] *= 0.7
        n /= np.linalg.norm(n)
        if n[2] < -0.5:
            n[2] = -n[2]  # no cuts from below: it sits on the ground
        planes.append((n.astype(np.float32), rng.uniform(*depth)))
    size = float(r.max())

    def f(P):
        Q = P - np.array([0.0, 0.0, centre_z], np.float32)
        # a little large-scale warp first, so the facets aren't perfectly flat
        Q = Q + 0.08 * size * np.stack([nz.perlin(P * 0.6 / size + k * 3.3) for k in range(3)], 1)
        d = ellipsoid(Q, (0.0, 0.0, 0.0), r)
        for n, k in planes:
            d = smax(d, (Q @ n) - k * float((np.abs(n) * r).sum() / np.abs(n).sum()), soft * size)
        if flat_top is not None:
            d = smax(d, Q[:, 2] - flat_top[0], flat_top[1] * size)
        if layers is not None:
            layer, fr = strata(P[:, 2], layers[0], nz, P, wobble=0.2)
            horiz = np.clip(1.0 - np.abs(Q[:, 2]) / (r[2] + 1e-3), 0.0, 1.0)
            d += layers[1] * bevel(fr, 0.1) * horiz
        d += noise_amp * size * nz.fbm(P * 1.1 / size, 4) + 0.012 * size * nz.fbm(P * 5.0 / size, 2)
        d += crack_amp * size * cracks(nz, P / size, 1.3)
        return d
    lo = (-r[0] * 1.3, -r[1] * 1.3, centre_z - r[2] * 1.3)
    hi = (r[0] * 1.3, r[1] * 1.3, centre_z + r[2] * 1.3)
    return f, lo, hi


SHAPES = {
    # The first rock set, re-sculpted (same ids and sizes; rocks.py now only builds the retired cliff).
    # (M8 world: more, deeper and crisper fracture planes: they read as smooth grey balls from the player's cameras.)
    "rock_boulder_round": (lambda: fractured_sdf(201, (2.2, 1.85, 1.75), 1.15, 12, (0.42, 0.72), soft=0.03, noise_amp=0.045,
                                                 crack_amp=0.05), 0.04, 2600, 0.08, 0.2),
    "rock_boulder_flat": (lambda: fractured_sdf(211, (2.5, 2.0, 1.15), 0.5, 10, (0.45, 0.75), soft=0.03, noise_amp=0.045,
                                                crack_amp=0.05, flat_top=(0.75, 0.2), layers=(0.45, 0.03)), 0.035, 2600, 0.07, 0.18),
    "rock_medium_a": (lambda: fractured_sdf(223, (0.72, 0.6, 0.48), 0.18, 10, (0.4, 0.7), soft=0.035), 0.012, 1000,
                      0.025, 0.06),
    "rock_medium_b": (lambda: fractured_sdf(227, (0.5, 0.45, 0.7), 0.3, 10, (0.4, 0.7), soft=0.035), 0.012, 1000,
                      0.025, 0.06),
    # id: (sdf factory, voxel, triangles, bake extrusion, ray)
    "rock_sea_stack": (sea_stack_sdf, 0.06, 3200, 0.12, 0.3),
    "rock_ledge": (ledge_sdf, 0.04, 2600, 0.08, 0.2),
    "rock_sea_boulder": (sea_boulder_sdf, 0.025, 1800, 0.05, 0.12),
    "rock_outcrop": (outcrop_sdf, 0.04, 3000, 0.08, 0.2),
    "rock_boulder_moss": (boulder_moss_sdf, 0.03, 2000, 0.06, 0.15),
}


def build_sculpt(asset_id):
    factory, voxel, tris, extrusion, ray = SHAPES[asset_id]
    sdf, lo, hi = factory()
    verts, quads = sc.sdf_to_mesh(sdf, lo, hi, VOXEL or voxel)
    high = sc.mesh_object("high", verts, quads)
    low = sc.decimate_copy(high, "mesh", tris)
    sc.triangulate(low)
    sc.smart_uv(low, angle=66.0, margin=0.006, smooth_iters=20)
    low.data.materials.clear()
    low.data.materials.append(vc.make_material("rock"))
    baked = sc.bake_set(low, high, BAKE, extrusion, ray, ao=False)
    sc.save_png(os.path.join(OUT, asset_id + "_n.png"), baked["normal"], mode="RGB")
    v = sc.vert_array(low)
    n = sc.vert_normals(low)
    ao = sc.sdf_ao(sdf, v, n, steps=(0.08, 0.2, 0.45, 0.9, 1.6), strength=1.15)
    ao *= np.clip(0.55 + v[:, 2] / 0.7, 0.0, 1.0) ** 0.6  # darker where it meets the ground
    e = 0.12
    lap = np.zeros(len(v), np.float32)
    for k in range(3):
        o = np.zeros(3, np.float32)
        o[k] = e
        lap += sdf(v + o) + sdf(v - o)
    conv = np.clip(0.5 + lap / 6.0 / e * 3.0, 0.0, 1.0)
    zero = np.zeros_like(ao)
    col = sc.set_point_colors(low, "Color", np.stack([zero, zero, np.clip(ao, 0.15, 1.0), conv], 1))
    low.data.color_attributes.active_color = col
    bpy.data.objects.remove(high)
    print(f"{asset_id}: {sc.tri_count(low)} tris, dims {[round(d, 2) for d in low.dimensions]}")
    vc.export(low, "rocks", asset_id)


# ---------------------------------------------------------------- patches of small stones

def stone(geo, rng, centre, size, angular, ground_z=0.0):
    """One small stone: a jittered low-poly ellipsoid (angular = sharper, flatter facets)."""
    rows, segs = (3, 5) if size < 0.1 else (3, 6) if size < 0.2 else (4, 7)
    sx, sy, sz = size * rng.uniform(0.9, 1.3), size * rng.uniform(0.7, 1.0), size * rng.uniform(0.4, 0.7)
    yaw = rng.uniform(0, math.tau)
    cy, syaw = math.cos(yaw), math.sin(yaw)
    ids = []
    for i in range(rows + 1):
        th = math.pi * i / rows
        row = []
        for j in range(segs if 0 < i < rows else 1):
            a = math.tau * (j + 0.5 * (i % 2)) / segs
            d = Vector((math.sin(th) * math.cos(a), math.sin(th) * math.sin(a), math.cos(th)))
            j_ = 1.0 + rng.uniform(-0.18, 0.18) * (1.6 if angular else 0.6)
            p = Vector((d.x * sx * j_, d.y * sy * j_, d.z * sz * j_))
            if angular:
                p.z = max(p.z, -sz * 0.35)
            p = Vector((p.x * cy - p.y * syaw, p.x * syaw + p.y * cy, p.z)) + centre
            nrm = Vector((d.x / sx, d.y / sy, d.z / sz))
            ao = vc.lerp(0.35, 1.0, vc.smoothstep(ground_z - 0.02, ground_z + sz * 1.2, p.z))
            row.append(geo.vert(p, nrm, (p.x, p.y), (0.0, 0.0, ao, 0.75 if angular else 0.55)))
        ids.append(row)
    top, bot = ids[0][0], ids[-1][0]
    n = segs
    for j in range(n):
        geo.face((top, ids[1][j], ids[1][(j + 1) % n]))
    for i in range(1, rows - 1):
        for j in range(n):
            j2 = (j + 1) % n
            geo.face((ids[i][j], ids[i + 1][j], ids[i + 1][j2], ids[i][j2]))
    for j in range(n):
        geo.face((ids[rows - 1][(j + 1) % n], ids[rows - 1][j], bot))


def patch(asset_id, seed, count, half, sizes, angular):
    rng = random.Random(seed)
    geo = vc.Geo(["rock"])
    placed = []
    tries = 0
    while len(placed) < count and tries < count * 40:
        tries += 1
        x, y = rng.uniform(-half[0], half[0]), rng.uniform(-half[1], half[1])
        edge = (x / half[0]) ** 2 + (y / half[1]) ** 2
        if edge > 1.0 or rng.random() < edge ** 1.5:
            continue  # sparser toward the rim
        s = rng.uniform(*sizes) * (1.0 - 0.45 * edge) * (1.0 if rng.random() > 0.12 else 1.7)
        if any((Vector((x, y)) - Vector((px, py))).length < (s + ps) * 0.8 for px, py, ps in placed):
            continue
        placed.append((x, y, s))
        stone(geo, rng, Vector((x, y, s * rng.uniform(0.05, 0.25))), s, angular)
    print(f"{asset_id}: {len(placed)} stones, {geo.tri_count()} tris")
    ob = vc.to_object(geo, "mesh", flat=angular)
    vc.export(ob, "rocks", asset_id)


def rock_scree():
    patch("rock_scree", 61, 60, (2.4, 1.8), (0.1, 0.3), True)


def rock_pebbles():
    patch("rock_pebbles", 71, 55, (1.8, 1.4), (0.06, 0.15), False)


BUILDERS = {k: (lambda k=k: build_sculpt(k)) for k in SHAPES}
BUILDERS["rock_scree"] = rock_scree
BUILDERS["rock_pebbles"] = rock_pebbles

if __name__ == "__main__":
    for name in IDS or BUILDERS:
        vc.reset()
        BUILDERS[name]()
