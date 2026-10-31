"""Ash (the blight): petrified "stilled" trees and selenite-like ash crystals.

blender -b --python art/blender/ash_set.py [-- id ...]

Stilled trees are dead trees turned to grey stone: no leaves, snapped branch ends, and small crystal
growths in the breaks. They don't sway (bend weight 0). Crystals are faceted blades growing out of a
low ash mound; vertex alpha runs 0 at a crystal's root to 1 at its tip (the shader uses it for the
inner glow).
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(__file__))
from mathutils import Matrix, Vector, noise  # noqa: E402

import veg_common as vc  # noqa: E402
import veg_tree as vt  # noqa: E402


def done(geo, cat, asset_id, flat=False):
    print(f"{asset_id}: {geo.tri_count()} tris")
    ob = vc.to_object(geo, "mesh", flat=flat)
    vc.export(ob, cat, asset_id)
    for o in list(vc.bpy.data.objects):
        vc.bpy.data.objects.remove(o)


# ------------------------------------------------------------------ crystals

def flat_face(geo, pts, mat, cols, uvs):
    n = (pts[1] - pts[0]).cross(pts[2] - pts[0])
    if len(pts) > 3:
        n = n + (pts[2] - pts[0]).cross(pts[3] - pts[0])
    ids = [geo.vert(p, n, uv, c) for p, uv, c in zip(pts, uvs, cols)]
    geo.face(ids, mat)


def crystal(geo, base, axis, length, radius, mat, rng, ao_base=0.35, flat_ratio=0.6, sides=6,
            tip_len=0.28, glow_phase=None):
    """A bladed hexagonal prism with a slanted chisel tip, flat shaded, rooted below `base`."""
    axis = axis.normalized()
    x = vc.any_perp(axis)
    x = vc.rot_about(x, axis, rng.uniform(0, math.tau))
    y = axis.cross(x)
    ph = rng.random() if glow_phase is None else glow_phase
    root = base - axis * radius * 1.2
    body = length * (1 - tip_len)
    taper = rng.uniform(0.8, 0.95)
    ring0, ring1 = [], []
    for s in range(sides):
        a = math.tau * (s + 0.5) / sides
        d = x * math.cos(a) * radius + y * math.sin(a) * radius * flat_ratio
        ring0.append(root + d)
        ring1.append(root + axis * body + d * taper)
    # chisel tip: apex offset toward one side, so the facets are uneven
    apex = root + axis * length + x * radius * rng.uniform(-0.35, 0.35) + y * radius * rng.uniform(-0.2, 0.2)

    def col(t):
        return (0.0, ph, vc.lerp(ao_base, 1.0, min(1.0, t * 1.4)), t)
    lv = length / 1.5  # V tiling: ~1.5 m per texture repeat
    for s in range(sides):
        s2 = (s + 1) % sides
        u0, u1 = s / sides, (s + 1) / sides
        flat_face(geo, [ring0[s], ring0[s2], ring1[s2], ring1[s]], mat,
                  [col(0), col(0), col(1 - tip_len), col(1 - tip_len)],
                  [(u0, 0), (u1, 0), (u1, lv * (1 - tip_len)), (u0, lv * (1 - tip_len))])
        flat_face(geo, [ring1[s], ring1[s2], apex], mat, [col(1 - tip_len), col(1 - tip_len), col(1)],
                  [(u0, lv * (1 - tip_len)), (u1, lv * (1 - tip_len)), ((u0 + u1) / 2, lv)])


def mound(geo, radius, height, mat, rng, rings=5, segs=18, seed=0.0):
    """A low ash mound (smooth shaded) the crystals grow out of."""
    centre = geo.vert((0, 0, height), (0, 0, 1), (0.5, 0.5), (0, 0, 0.75, 0))
    prev = None
    rows = []
    for r in range(1, rings + 1):
        t = r / rings
        row = []
        for s in range(segs):
            a = math.tau * s / segs
            rr = radius * t * (1 + 0.18 * noise.noise(Vector((math.cos(a) * 2, math.sin(a) * 2, seed))))
            z = height * (1 - t * t) ** 1.5 * (1 + 0.35 * noise.noise(Vector((math.cos(a) * 1.5, math.sin(a) * 1.5, seed + 5 + t)))) - 0.18 * t ** 3
            p = Vector((math.cos(a) * rr, math.sin(a) * rr, z))
            slope = height * 3.0 * t * (1 - t * t) ** 0.5 / radius
            nrm = Vector((math.cos(a) * slope, math.sin(a) * slope, 1))
            row.append(geo.vert(p, nrm, (p.x / 3, p.y / 3), (0, 0, vc.lerp(0.7, 1.0, t), 0)))
        rows.append(row)
    for s in range(segs):
        geo.face((centre, rows[0][s], rows[0][(s + 1) % segs]), mat)
    for r in range(rings - 1):
        for s in range(segs):
            s2 = (s + 1) % segs
            geo.face((rows[r][s], rows[r + 1][s], rows[r + 1][s2], rows[r][s2]), mat)


def shards(geo, rng, mat, count, radius, length_range, z=0.05):
    """Small fallen / half-buried crystals around the base."""
    for _ in range(count):
        a = rng.uniform(0, math.tau)
        r = radius * math.sqrt(rng.uniform(0.15, 1.0))
        d = Vector((math.cos(a), math.sin(a), 0))
        base = d * r + Vector((0, 0, z * (1 - r / radius)))
        axis = (d * rng.uniform(0.6, 1.4) + Vector((rng.uniform(-0.5, 0.5), rng.uniform(-0.5, 0.5), rng.uniform(0.15, 0.9)))).normalized()
        L = rng.uniform(*length_range)
        crystal(geo, base, axis, L, L * rng.uniform(0.16, 0.24), mat, rng, ao_base=0.5)


def crystal_cluster(geo, centre, up, rng, mat, count, length_range, radius_ratio, spread,
                    base_r=0.3, ao_base=0.35):
    """Crystals sprouting from within base_r of `centre`, fanning around `up`."""
    side = vc.any_perp(up)
    other = up.cross(side)
    for i in range(count):
        dir_ = (up + vc.rand_unit(rng) * spread).normalized()
        off = (side * rng.uniform(-1, 1) + other * rng.uniform(-1, 1)) * base_r * 0.6
        length = rng.uniform(*length_range)
        crystal(geo, centre + off, dir_, length, length * radius_ratio * rng.uniform(0.8, 1.2), mat,
                rng, ao_base=ao_base)


def ash_crystal_spire():
    rng = random.Random(61)
    geo = vc.Geo(["crystal", "ash"])
    mound(geo, 2.4, 0.55, 1, rng, seed=1.0)
    crystal(geo, Vector((0, 0, 0.3)), Vector((0.08, 0.04, 1)), 4.7, 0.62, 0, rng, flat_ratio=0.72)
    crystal(geo, Vector((0.35, -0.2, 0.3)), Vector((0.35, -0.15, 1)), 3.2, 0.42, 0, rng)
    crystal(geo, Vector((-0.3, 0.25, 0.3)), Vector((-0.4, 0.3, 1)), 2.6, 0.36, 0, rng)
    for i in range(12):
        a = i * 2.4 + rng.uniform(-0.3, 0.3)
        d = Vector((math.cos(a), math.sin(a), 0))
        lean = rng.uniform(0.3, 0.95)
        length = rng.uniform(0.6, 2.0) * (1.2 - lean * 0.5)
        crystal(geo, d * rng.uniform(0.35, 0.9) + Vector((0, 0, 0.3)),
                (Vector((0, 0, 1)) + d * lean).normalized(), length,
                length * rng.uniform(0.13, 0.2), 0, rng)
    shards(geo, rng, 0, 14, 2.1, (0.2, 0.55), z=0.4)
    done(geo, "ash", "ash_crystal_spire")


def ash_crystal_cluster():
    rng = random.Random(67)
    geo = vc.Geo(["crystal", "ash"])
    mound(geo, 2.6, 0.55, 1, rng, seed=2.0)
    for i in range(22):
        a = rng.uniform(0, math.tau)
        d = Vector((math.cos(a), math.sin(a), 0))
        lean = rng.uniform(0.1, 1.0)
        length = rng.uniform(0.7, 2.8) * (1.15 - lean * 0.45)
        crystal(geo, d * rng.uniform(0.0, 0.9) + Vector((0, 0, 0.35)),
                (Vector((0, 0, 1)) + d * lean).normalized(), length,
                length * rng.uniform(0.13, 0.19), 0, rng)
    shards(geo, rng, 0, 16, 2.3, (0.2, 0.6), z=0.4)
    done(geo, "ash", "ash_crystal_cluster")


def ash_crystal_small():
    rng = random.Random(71)
    geo = vc.Geo(["crystal", "ash"])
    mound(geo, 1.1, 0.25, 1, rng, rings=4, segs=12, seed=3.0)
    for i in range(10):
        a = rng.uniform(0, math.tau)
        d = Vector((math.cos(a), math.sin(a), 0))
        lean = rng.uniform(0.15, 0.95)
        length = rng.uniform(0.3, 1.1) * (1.2 - lean * 0.5)
        crystal(geo, d * rng.uniform(0.0, 0.35) + Vector((0, 0, 0.15)),
                (Vector((0, 0, 1)) + d * lean).normalized(), length,
                length * rng.uniform(0.15, 0.22), 0, rng)
    shards(geo, rng, 0, 7, 0.95, (0.12, 0.3), z=0.18)
    done(geo, "ash", "ash_crystal_small")


# ------------------------------------------------------------------ stilled trees

def stilled_tree(asset_id, seed, height, crown_base, lobes, base_radius, n_attr, min_radius,
                 snap=0.45, wiggle_amp=0.35, crystals=6, lean=0.3, tropism=0.25, step=0.35,
                 influence=2.4, kill=0.6, trunk_top=None):
    rng = random.Random(seed)
    crown = vt.Crown([vt.Lobe(c, r) for c, r in lobes])
    attractors = crown.sample(rng, n_attr, shell=0.3)
    trunk = []
    top = trunk_top or crown_base
    n = int((top + 0.4) / 0.35) + 1
    d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)).normalized() * lean
    for i in range(n + 1):
        t = i / n
        trunk.append(Vector((d.x * t * t + 0.15 * math.sin(t * 5 + seed), d.y * t * t, vc.lerp(-0.4, top, t))))
    nodes = vt.grow(trunk, attractors, step, influence, kill, tropism=Vector((0, 0, tropism)))
    vt.wiggle(nodes, wiggle_amp, 0.5, seed=seed, keep=2)
    vt.finish(nodes, base_radius, 0.02, exponent=2.1)
    root = nodes[0]
    geo = vc.Geo(["bark", "crystal"])
    breaks = []
    removed = set()
    for ch in vt.chains(root, min_radius):
        if id(ch[0]) in removed:
            removed.update(id(x) for x in ch)
            continue
        pts = [x.p for x in ch]
        radii = [x.r for x in ch]
        if ch[0] is not root:
            radii[0] = radii[1]
            # snap some branches part-way
            if rng.random() < snap and len(pts) > 3:
                k = rng.randint(max(2, len(pts) // 3), len(pts) - 1)
                removed.update(id(x) for x in ch[k + 1:])
                pts, radii = pts[:k + 1], radii[:k + 1]
        r0 = radii[0]
        step_len = max(0.35, min(1.0, r0 * 7))
        rp, rr = vc.resample(pts, radii, step_len)
        rf = None
        if ch[0] is root:
            for i, p in enumerate(rp):
                rr[i] *= 1.0 + 0.4 * math.exp(-max(p.z, 0) / 0.45)
            rf = vc.buttress(5, 0.9, 0.7, seed=seed, ridges=0.06)
        sides = 10 if r0 > 0.2 else 6 if r0 > 0.09 else 5 if r0 > 0.05 else 4
        u_tiles = max(1, round(2 * math.pi * r0 / 0.7))

        def col(i, t, rp=rp):
            p = rp[i]
            ao = vc.lerp(0.45, 1.0, min(1.0, max(p.z, 0) / 1.2))
            return (0.0, 0.0, ao, 0.0)
        vc.tube(geo, rp, rr, sides, 0, col, uv_scale_v=0.7, u_tiles=u_tiles, radius_fn=rf)
        ring = geo.last_ring
        end_r = rr[-1]
        tang = (rp[-1] - rp[-2]).normalized()
        if end_r > 0.035:
            # jagged break: splinters around the rim, a sunken centre
            for vi in ring:
                geo.co[vi] = geo.co[vi] + tang * rng.uniform(-0.6, 0.9) * end_r
            c = geo.vert(rp[-1] - tang * end_r * 0.2, tang, (0.5, 0.5), col(len(rp) - 1, 1))
            for s in range(len(ring) - 1):
                geo.face((ring[s], ring[s + 1], c), 0)
            breaks.append((rp[-1], tang, end_r))
        else:
            tip = geo.vert(rp[-1] + tang * end_r * 2, tang, (0.5, 0.5), col(len(rp) - 1, 1))
            for s in range(len(ring) - 1):
                geo.face((ring[s], ring[s + 1], tip), 0)
    wood = geo.tri_count()
    # crystals growing out of the largest breaks and a crack low on the trunk
    breaks.sort(key=lambda b: -b[2])
    sites = breaks[:crystals]
    for p, tang, r in sites:
        crystal_cluster(geo, p - tang * r * 0.3, (tang + Vector((0, 0, 0.6))).normalized(), rng, 1,
                        rng.randint(3, 5), (r * 2.5, r * 6.0), 0.16, 0.6, base_r=r, ao_base=0.5)
    # a crack in the trunk
    trunk_pts = [x.p for x in nodes[:len(trunk)]]
    zc = 0.25 * crown_base + 0.6
    tp = min(trunk_pts, key=lambda q: abs(q.z - zc))
    out = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)).normalized()
    crystal_cluster(geo, tp + out * base_radius * 0.75, (out + Vector((0, 0, 0.5))).normalized(), rng,
                    1, 5, (0.25, 0.7), 0.16, 0.5, base_r=base_radius * 0.4, ao_base=0.45)
    print(f"{asset_id}: wood {wood} tris")
    done(geo, "ash", asset_id)


def ash_stilled_tall():
    # A tall dead tree, arms raised, most branch tips snapped off.
    stilled_tree("ash_stilled_tall", 101, height=8.0, crown_base=3.0,
                 lobes=[((0, 0, 5.8), (3.4, 3.2, 2.8)), ((0.8, 0.4, 7.2), (1.8, 1.8, 1.2))],
                 base_radius=0.36, n_attr=320, min_radius=0.05, snap=0.45, wiggle_amp=0.3,
                 crystals=5, lean=0.25)


def ash_stilled_gnarled():
    # A low, twisted, leaning tree with long spreading arms (dead olive / juniper).
    stilled_tree("ash_stilled_gnarled", 113, height=5.5, crown_base=1.6,
                 lobes=[((1.2, 0.4, 3.6), (3.6, 2.6, 1.9)), ((-1.6, -0.5, 3.0), (2.0, 2.0, 1.2))],
                 base_radius=0.4, n_attr=200, min_radius=0.06, snap=0.4, wiggle_amp=0.55,
                 crystals=5, lean=0.9, tropism=0.05, step=0.3, influence=2.0)


def ash_stilled_snag():
    # A thick snapped trunk: a broken top, two stubs, crystals bursting from the break.
    rng = random.Random(127)
    geo = vc.Geo(["bark", "crystal"])
    pts, radii = [], []
    n = 9
    for i in range(n + 1):
        t = i / n
        pts.append(Vector((0.35 * t * t + 0.1 * math.sin(t * 3.0), 0.12 * t, vc.lerp(-0.4, 3.4, t))))
        radii.append(0.55 * (1 - 0.3 * t) * (1 + 0.35 * math.exp(-max(pts[-1].z, 0) / 0.5)))

    def col(i, t):
        return (0.0, 0.0, vc.lerp(0.45, 1.0, min(1.0, max(pts[i].z, 0) / 1.2)), 0.0)
    vc.tube(geo, pts, radii, 12, 0, col, uv_scale_v=0.7, u_tiles=5,
            radius_fn=vc.buttress(5, 1.1, 0.6, seed=2.0, ridges=0.08))
    ring = geo.last_ring
    for k, vi in enumerate(ring[:-1]):
        a = k / (len(ring) - 1) * math.tau
        jag = 0.9 * max(0.0, math.sin(a * 1.0 + 0.6)) + rng.uniform(-0.15, 0.35)
        geo.co[vi] = geo.co[vi] + Vector((0, 0, jag))
    geo.co[ring[-1]] = geo.co[ring[0]].copy()
    c = geo.vert(pts[-1] - Vector((0, 0, 0.25)), (0, 0, 1), (0.5, 0.5), col(n, 1))
    for s in range(len(ring) - 1):
        geo.face((ring[s], ring[s + 1], c), 0)
    # two snapped stubs
    for z, a, L in ((1.9, 0.6, 1.3), (2.7, 3.4, 0.9)):
        d = Vector((math.cos(a), math.sin(a), 0.7)).normalized()
        sp = [Vector((0, 0, z)) + d * (L * k / 3) for k in range(4)]
        sr = [0.16, 0.13, 0.11, 0.1]
        vc.tube(geo, sp, sr, 6, 0, lambda i, t: (0.0, 0.0, 0.9, 0.0), uv_scale_v=0.7, u_tiles=1)
        r2 = geo.last_ring
        for vi in r2:
            geo.co[vi] = geo.co[vi] + d * rng.uniform(-0.1, 0.15)
        cc = geo.vert(sp[-1], d, (0.5, 0.5), (0, 0, 0.8, 0))
        for s in range(len(r2) - 1):
            geo.face((r2[s], r2[s + 1], cc), 0)
        crystal_cluster(geo, sp[-1], d, rng, 1, 3, (0.25, 0.6), 0.16, 0.5, base_r=0.1, ao_base=0.5)
    crystal_cluster(geo, pts[-1] - Vector((0, 0, 0.1)), Vector((0.1, 0, 1)), rng, 1, 9, (0.6, 1.9),
                    0.15, 0.55, base_r=0.35, ao_base=0.45)
    done(geo, "ash", "ash_stilled_snag")


BUILDERS = {
    "ash_stilled_tall": ash_stilled_tall,
    "ash_stilled_gnarled": ash_stilled_gnarled,
    "ash_stilled_snag": ash_stilled_snag,
    "ash_crystal_spire": ash_crystal_spire,
    "ash_crystal_cluster": ash_crystal_cluster,
    "ash_crystal_small": ash_crystal_small,
}

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name in argv or BUILDERS:
        vc.reset()  # fresh data per asset, so names (and files) don't depend on build order
        BUILDERS[name]()
