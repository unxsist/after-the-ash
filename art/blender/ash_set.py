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
                 influence=2.4, kill=0.6, trunk_top=None, crack=True, roots=0, bark_tile=0.7,
                 ridges=0.06, far=False):
    """A dead tree. `far`: its far LOD (thick limbs only, coarse tubes, no crystals or roots)."""
    if not far:
        stilled_tree(asset_id, seed, height, crown_base, lobes, base_radius, n_attr, min_radius, snap,
                     wiggle_amp, crystals, lean, tropism, step, influence, kill, trunk_top, crack, roots,
                     bark_tile, ridges, far=True)
        vc.reset()
    out_id = asset_id + "_far" if far else asset_id
    if far:
        min_radius = max(min_radius * 2.2, 0.08)
        crystals = 0  # one surface (bark): half the draws for the most numerous trees on the planet
        roots = 0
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
    # (M8 world: a faster taper and finer twigs than exponent 2.1, tips 0.02: up close the limbs were blunt sausages.)
    vt.finish(nodes, base_radius, 0.012, exponent=1.85)
    if not far:
        min_radius = min_radius * 0.62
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
        step_len = max(0.35, min(1.0, r0 * 7)) * (2.2 if far else 1.0)
        rp, rr = vc.resample(pts, radii, step_len)
        rf = None
        if ch[0] is root:
            for i, p in enumerate(rp):
                rr[i] *= 1.0 + 0.4 * math.exp(-max(p.z, 0) / 0.45)
            rf = vc.buttress(5, 0.9, 0.7, seed=seed, ridges=ridges)
        sides = 10 if r0 > 0.2 else 6 if r0 > 0.09 else 5 if r0 > 0.05 else 4
        if far:
            sides = 6 if r0 > 0.2 else 4 if r0 > 0.1 else 3
        u_tiles = max(1, round(2 * math.pi * r0 / 0.7))

        def col(i, t, rp=rp):
            p = rp[i]
            ao = vc.lerp(0.45, 1.0, min(1.0, max(p.z, 0) / 1.2))
            return (0.0, 0.0, ao, 0.0)
        vc.tube(geo, rp, rr, sides, 0, col, uv_scale_v=bark_tile, u_tiles=u_tiles, radius_fn=rf)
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
    if roots:
        vt.build_roots(geo, 0, base_radius, roots, rng, reach=(2.0, 3.2), bark_tile=bark_tile, ao=0.55)
    if not crack or far:
        print(f"{out_id}: wood {wood} tris")
        done(geo, "ash", out_id)
        return
    # a crack in the trunk
    trunk_pts = [x.p for x in nodes[:len(trunk)]]
    zc = 0.25 * crown_base + 0.6
    tp = min(trunk_pts, key=lambda q: abs(q.z - zc))
    out = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)).normalized()
    crystal_cluster(geo, tp + out * base_radius * 0.75, (out + Vector((0, 0, 0.5))).normalized(), rng,
                    1, 5, (0.25, 0.7), 0.16, 0.5, base_r=base_radius * 0.4, ao_base=0.45)
    print(f"{out_id}: wood {wood} tris")
    done(geo, "ash", out_id)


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


# ------------------------------------------------------------------ dead flora (v2)

def jagged_end(geo, ring, centre, tang, rng, depth, mat=0, col=(0.0, 0.0, 0.6, 0.0), sink=0.3):
    """Breaks a tube end: splintered rim and a sunken centre."""
    for vi in ring[:-1]:
        geo.co[vi] = geo.co[vi] + tang * rng.uniform(-0.5, 1.0) * depth
    geo.co[ring[-1]] = geo.co[ring[0]].copy()
    c = geo.vert(centre - tang * depth * sink, tang, (0.5, 0.5), col)
    for k in range(len(ring) - 1):
        geo.face((ring[k], ring[k + 1], c), mat)


def ash_stump_charred():
    # A burnt stump: a thick, fire-hollowed trunk end snapped at chest height, splayed roots.
    rng = random.Random(141)
    geo = vc.Geo(["bark"])
    pts, radii = [], []
    n = 6
    top = 1.15
    for i in range(n + 1):
        t = i / n
        pts.append(Vector((0.08 * t * t, 0.05 * t, vc.lerp(-0.4, top, t))))
        radii.append(0.42 * (1 - 0.18 * t) * (1 + 0.45 * math.exp(-max(pts[-1].z, 0) / 0.35)))

    def col(i, t):
        return (0.0, 0.0, vc.lerp(0.45, 0.95, min(1.0, max(pts[i].z, 0) / 0.9)), 0.0)
    vc.tube(geo, pts, radii, 14, 0, col, uv_scale_v=0.6, u_tiles=4,
            radius_fn=vc.buttress(6, 0.8, 0.45, seed=1.3, ridges=0.07))
    ring = geo.last_ring
    # one side burnt lower than the other, then a charred hollow
    for k, vi in enumerate(ring[:-1]):
        a = k / (len(ring) - 1) * math.tau
        geo.co[vi] = geo.co[vi] + Vector((0, 0, -0.45 * max(0.0, math.cos(a - 0.8)) + rng.uniform(-0.12, 0.2)))
    geo.co[ring[-1]] = geo.co[ring[0]].copy()
    inner = []
    for k, vi in enumerate(ring):
        q = geo.co[vi]
        c = Vector((pts[-1].x, pts[-1].y, q.z))
        p = c + (q - c) * 0.72 - Vector((0, 0, 0.08))
        inner.append(geo.vert(p, -(q - c), (k / (len(ring) - 1) * 4, 0.0), (0.0, 0.0, 0.35, 0.0)))
    for k in range(len(ring) - 1):
        geo.face((ring[k], ring[k + 1], inner[k + 1], inner[k]), 0)
    hollow = geo.vert(Vector((pts[-1].x, pts[-1].y, top - 0.55)), (0, 0, 1), (0.5, 0.5), (0.0, 0.0, 0.2, 0.0))
    for k in range(len(inner) - 1):
        geo.face((inner[k], inner[k + 1], hollow), 0)
    vt.build_roots(geo, 0, 0.42, 6, rng, reach=(2.2, 3.4), thick=(0.32, 0.45), rise=0.2, bark_tile=0.6,
                   ao=0.6)
    done(geo, "ash", "ash_stump_charred")


def ash_snag_bleached():
    # A tall dead tree bleached silver by sun and ash wind: twisted, most limbs snapped short.
    stilled_tree("ash_snag_bleached", 157, height=7.5, crown_base=3.4,
                 lobes=[((0.4, 0, 5.6), (2.6, 2.4, 2.4)), ((-0.4, 0.3, 6.9), (1.4, 1.4, 1.0))],
                 base_radius=0.3, n_attr=260, min_radius=0.035, snap=0.6, wiggle_amp=0.4,
                 crystals=0, lean=0.35, tropism=0.35, crack=False, roots=5, bark_tile=0.8, ridges=0.12)


def ash_shrub_dead():
    # A dead twiggy shrub: bare, wiry stems, no leaves, ~1.3 m.
    rng = random.Random(163)
    crown = vt.Crown([vt.Lobe((0, 0, 0.75), (0.9, 0.85, 0.65)), vt.Lobe((0.3, 0.2, 1.05), (0.5, 0.5, 0.35))])
    attractors = crown.sample(rng, 260, shell=0.6)
    trunk = [Vector((0, 0, -0.15)), Vector((0, 0, 0.04))]
    nodes = vt.grow(trunk, attractors, 0.13, 0.8, 0.2, tropism=Vector((0, 0, 0.15)))
    vt.wiggle(nodes, 0.06, 1.4, seed=7, keep=2)
    vt.finish(nodes, 0.07, 0.014, exponent=2.0)
    geo = vc.Geo(["bark"])
    vt.build_bark(geo, nodes, 0, 2.0, 1.5, 0.013, crown, bark_tile=0.3, flare=0.0, rng=rng,
                  sides_for=lambda r: 4 if r > 0.025 else 3, ao_floor=0.5)
    # Bark colours: no sway (the vertex R channel is the bend weight).
    for i, c in enumerate(geo.col):
        geo.col[i] = (0.0, c[1], c[2], c[3])
    done(geo, "ash", "ash_shrub_dead")


def ash_log_fallen():
    # A fallen, charred trunk lying half-sunk in the ash, its root end torn, a snapped limb.
    rng = random.Random(171)
    geo = vc.Geo(["bark"])
    pts, radii = [], []
    n = 12
    L = 5.2
    for i in range(n + 1):
        t = i / n
        x = vc.lerp(-L * 0.45, L * 0.55, t)
        pts.append(Vector((x, 0.18 * math.sin(t * 2.6), 0.1 + 0.06 * math.sin(t * 4.0))))
        radii.append(0.38 * (1 - 0.35 * t) * (1 + 0.3 * math.exp(-t / 0.08)))

    def col(i, t):
        return (0.0, 0.0, 0.85, 0.0)
    vc.tube(geo, pts, radii, 10, 0, col, uv_scale_v=0.6, u_tiles=3,
            frame0=Vector((0, 0, 1)), radius_fn=lambda i, a, p: 1.0 + 0.06 * math.sin(a * 7 + p.x * 1.3))
    end = geo.last_ring
    jagged_end(geo, end, pts[-1], (pts[-1] - pts[-2]).normalized(), rng, radii[-1] * 1.4)
    # root end: splayed stubs of torn roots
    for k in range(5):
        a = k / 5 * math.tau + rng.uniform(-0.3, 0.3)
        d = Vector((-0.6, math.cos(a), math.sin(a))).normalized()
        sp = [pts[0] + d * (0.15 + 0.35 * j) for j in range(4)]
        sr = [0.13, 0.1, 0.07, 0.04]
        vc.tube(geo, sp, sr, 5, 0, col, uv_scale_v=0.6, u_tiles=1, cap_end=True)
    # a snapped limb stub
    d = Vector((0.4, 0.3, 0.85)).normalized()
    base = pts[7]
    sp = [base + d * (0.25 * j) for j in range(5)]
    vc.tube(geo, sp, [0.14, 0.12, 0.11, 0.1, 0.09], 6, 0, col, uv_scale_v=0.6, u_tiles=1)
    jagged_end(geo, geo.last_ring, sp[-1], d, rng, 0.15)
    # sink it: everything shifts down so the underside is buried
    for i, co in enumerate(geo.co):
        geo.co[i] = co - Vector((0, 0, 0.16))
    done(geo, "ash", "ash_log_fallen")


def ash_crystal_geode():
    # A boulder split open by the crystals inside it: a rough ash-crusted shell (rock shader) around a
    # cavity full of blades pointing inward and up.
    rng = random.Random(181)
    geo = vc.Geo(["crystal", "ash"])
    R, rows, segs = 1.25, 9, 20
    cut = 0.5  # the shell is cut by a tilted plane; the cavity opens upward, a little to +x
    plane_n = Vector((0.3, 0.0, 0.95)).normalized()
    outer, inner = [], []
    for i in range(rows + 1):
        th = math.pi * i / rows  # 0 = top
        o_row, i_row = [], []
        for j in range(segs):
            a = math.tau * j / segs
            d = Vector((math.sin(th) * math.cos(a), math.sin(th) * math.sin(a), math.cos(th)))
            bump = 1.0 + 0.12 * vc.noise.noise(d * 2.2 + Vector((3, 1, 2))) + 0.05 * vc.noise.noise(d * 6.0)
            po = d * R * bump
            depth = po.dot(plane_n) - cut
            if depth > 0:  # flatten onto the cut plane (with a ragged rim)
                po -= plane_n * depth * (0.85 + 0.15 * vc.noise.noise(d * 5.0))
            po.z = po.z * 0.82 + 0.35
            o_row.append(po)
            i_row.append(d * R * 0.72 * bump * Vector((1, 1, 0.82)) + Vector((0, 0, 0.35)))
        outer.append(o_row)
        inner.append(i_row)
    ids = []
    for i in range(rows + 1):
        row = []
        for j in range(segs):
            p = outer[i][j]
            n = (p - Vector((0, 0, 0.35))).normalized()
            ao = vc.lerp(0.55, 1.0, vc.smoothstep(-0.2, 0.8, n.z))
            row.append(geo.vert(p, n, (p.x, p.y), (0.0, 0.0, ao, 0.6)))
        ids.append(row)
    for i in range(rows):
        for j in range(segs):
            j2 = (j + 1) % segs
            geo.face((ids[i][j], ids[i + 1][j], ids[i + 1][j2], ids[i][j2]), 1)
    # the cavity: a dark inner floor where the cut opened it
    for k in range(30):
        a = rng.uniform(0, math.tau)
        rr = R * 0.7 * math.sqrt(rng.uniform(0.0, 1.0))
        base = Vector((rr * math.cos(a), rr * math.sin(a), 0.0)) + plane_n * 0.5
        base.z = max(base.z, 0.45)
        axis = (plane_n * 1.2 + vc.rand_unit(rng) * 0.5 + Vector((base.x, base.y, 0)) * 0.5).normalized()
        L = rng.uniform(0.5, 1.7) * (1.2 - 0.5 * rr / R)
        crystal(geo, base, axis, L, L * rng.uniform(0.14, 0.22), 0, rng, ao_base=0.3)
    shards(geo, rng, 0, 6, 1.9, (0.15, 0.4), z=0.15)
    done(geo, "ash", "ash_crystal_geode")


def ash_crystal_toppled():
    # A great spire that fell: three broken lengths lying in a furrow of ash, shards strewn around.
    rng = random.Random(191)
    geo = vc.Geo(["crystal", "ash"])
    mound(geo, 2.2, 0.35, 1, rng, rings=5, segs=16, seed=4.0)
    first = len(geo.co)
    mound(geo, 1.4, 0.28, 1, rng, rings=4, segs=12, seed=5.0)
    for i, co in enumerate(geo.co):
        geo.co[i] = Vector((co.x * 1.6 + (1.6 if i >= first else 0.0), co.y * 0.8, co.z))
    segs = [(Vector((-2.2, -0.1, 0.2)), Vector((1.0, 0.08, 0.32)), 2.2, 0.5),
            (Vector((0.25, 0.1, 0.12)), Vector((1.0, -0.12, 0.08)), 1.6, 0.44),
            (Vector((2.0, -0.25, 0.1)), Vector((1.0, 0.25, -0.05)), 1.4, 0.38)]
    for base, axis, L, r in segs:
        crystal(geo, base, axis, L, r, 0, rng, flat_ratio=0.75, tip_len=0.2 if L < 1.5 else 0.05)
    crystal_cluster(geo, Vector((-2.4, 0.0, 0.25)), Vector((0.2, 0.0, 1.0)), rng, 0, 4, (0.4, 1.0), 0.16,
                    0.5, base_r=0.35)
    shards(geo, rng, 0, 14, 2.6, (0.18, 0.5), z=0.2)
    done(geo, "ash", "ash_crystal_toppled")


def ash_crystal_crown():
    # A ring of blades leaning outward around a sunken crater, like a crown left in the ash.
    rng = random.Random(197)
    geo = vc.Geo(["crystal", "ash"])
    mound(geo, 2.3, 0.6, 1, rng, rings=6, segs=20, seed=6.0)
    # sink the centre into a crater
    for i, co in enumerate(geo.co):
        r = Vector((co.x, co.y)).length
        geo.co[i] = Vector((co.x, co.y, co.z - 0.75 * math.exp(-(r / 0.9) ** 2)))
    n = 13
    for k in range(n):
        a = k / n * math.tau + rng.uniform(-0.15, 0.15)
        d = Vector((math.cos(a), math.sin(a), 0))
        base = d * rng.uniform(0.75, 0.95) + Vector((0, 0, 0.3))
        lean = rng.uniform(0.35, 0.7)
        L = rng.uniform(1.3, 2.7)
        crystal(geo, base, (Vector((0, 0, 1)) + d * lean).normalized(), L, L * rng.uniform(0.13, 0.18), 0, rng)
    for k in range(7):
        a = rng.uniform(0, math.tau)
        d = Vector((math.cos(a), math.sin(a), 0))
        crystal(geo, d * rng.uniform(1.2, 1.6) + Vector((0, 0, 0.2)),
                (Vector((0, 0, 1)) + d * rng.uniform(0.6, 1.2)).normalized(), rng.uniform(0.5, 1.0), 0.1, 0, rng)
    shards(geo, rng, 0, 10, 2.4, (0.15, 0.4), z=0.3)
    done(geo, "ash", "ash_crystal_crown")


BUILDERS = {
    "ash_stump_charred": ash_stump_charred,
    "ash_snag_bleached": ash_snag_bleached,
    "ash_shrub_dead": ash_shrub_dead,
    "ash_log_fallen": ash_log_fallen,
    "ash_crystal_geode": ash_crystal_geode,
    "ash_crystal_toppled": ash_crystal_toppled,
    "ash_crystal_crown": ash_crystal_crown,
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
