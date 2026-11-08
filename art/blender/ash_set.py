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
    MOUND[1] = 0.0
    if FAR[0]:
        asset_id += "_far"
    print(f"{asset_id}: {geo.tri_count()} tris")
    ob = vc.to_object(geo, "mesh", flat=flat)
    vc.export(ob, cat, asset_id)
    for o in list(vc.bpy.data.objects):
        vc.bpy.data.objects.remove(o)


# ------------------------------------------------------------------ crystals

# Stone wave 2b: far meshes (decision 8: cluster and geode are over 1k triangles). With FAR[0] set the same builder runs with
# the same randoms, but crystals shorter than FAR[1] are left out and the rest are one straight section.
FAR = [False, 0.6]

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
    low = length < 1.25   # (the growth step only on the big ones, where it shows; the crust and shards (under 0.3 m) have five sides: there are thousands of them)
    if length < 0.3:
        sides = min(sides, 5)
    broken = rng.random() < 0.22
    if broken:
        tip_len = tip_len * 0.3   # (stone wave 2: a snapped crystal ends in a low slanted break, not a point)
    body = length * (1 - tip_len)
    taper = rng.uniform(0.8, 0.95)
    # (stone wave 2: a regular hexagon in one straight run read as clip-art. The faces have uneven widths, and a growth step part way up kinks the run a little, so each face is two planes.)
    angles = [math.tau * (s + 0.5) / sides + rng.uniform(-0.17, 0.17) for s in range(sides)]
    radii = [rng.uniform(0.86, 1.14) for _ in range(sides)]
    kink = rng.uniform(0.35, 0.65) if not low else 0.5
    bend = (x * rng.uniform(-1, 1) + y * rng.uniform(-1, 1)) * radius * (0.12 if not low else 0.0)
    swell = rng.uniform(1.0, 1.07) if not low else 1.0
    ring0, ringm, ring1 = [], [], []
    for s in range(sides):
        a = angles[s]
        d = (x * math.cos(a) * radius + y * math.sin(a) * radius * flat_ratio) * radii[s]
        ring0.append(root + d)
        ringm.append(root + axis * body * kink + bend + d * (1.0 + (taper - 1.0) * kink) * swell)
        ring1.append(root + axis * body + d * taper)
    # chisel tip: apex offset toward one side, so the facets are uneven
    apex = root + axis * length + x * radius * rng.uniform(-0.35, 0.35) + y * radius * rng.uniform(-0.2, 0.2)
    if broken:
        apex = root + axis * length + x * radius * rng.choice([-0.75, 0.75]) + y * radius * rng.uniform(-0.3, 0.3)

    def col(t, c=0.5):
        # R: stone wave 2b, the across-face coordinate (0.1 at one edge, 0.9 at the other; 0 = none, the stilled trees' old crystals),
        # so crystal.gdshader can draw bevelled, chipped edges that catch the light without extra triangles.
        return (0.1 + 0.8 * c, ph, vc.lerp(ao_base, 1.0, min(1.0, t * 1.4)), t)
    if FAR[0]:
        if length < FAR[1]:
            return
        low = True
    lv = length / 1.5  # V tiling: ~1.5 m per texture repeat
    tm = (1 - tip_len) * kink
    for s in range(sides):
        s2 = (s + 1) % sides
        u0, u1 = s / sides, (s + 1) / sides
        if low:
            flat_face(geo, [ring0[s], ring0[s2], ring1[s2], ring1[s]], mat,
                      [col(0, 0), col(0, 1), col(1 - tip_len, 1), col(1 - tip_len, 0)],
                      [(u0, 0), (u1, 0), (u1, lv * (1 - tip_len)), (u0, lv * (1 - tip_len))])
        else:
            flat_face(geo, [ring0[s], ring0[s2], ringm[s2], ringm[s]], mat,
                      [col(0, 0), col(0, 1), col(tm, 1), col(tm, 0)],
                      [(u0, 0), (u1, 0), (u1, lv * tm), (u0, lv * tm)])
            flat_face(geo, [ringm[s], ringm[s2], ring1[s2], ring1[s]], mat,
                      [col(tm, 0), col(tm, 1), col(1 - tip_len, 1), col(1 - tip_len, 0)],
                      [(u0, lv * tm), (u1, lv * tm), (u1, lv * (1 - tip_len)), (u0, lv * (1 - tip_len))])
        flat_face(geo, [ring1[s], ring1[s2], apex], mat, [col(1 - tip_len, 0), col(1 - tip_len, 1), col(1)],
                  [(u0, lv * (1 - tip_len)), (u1, lv * (1 - tip_len)), ((u0 + u1) / 2, lv)])


def skirt_drop(t, radius):
    """Stone wave 2: how far the mound's surface dives below its old profile at t (0 centre, 1 rim)."""
    k = min(max((t - 0.5) / 0.5, 0.0), 1.0)
    return (0.25 + 0.3 * radius) * (k * k * (3 - 2 * k)) ** 2


MOUND = [1.0, 0.0]   # the last mound's radius and height: shards sit on its surface


def mound_z(r):
    radius, height = MOUND
    t = min(r / radius, 1.0)
    return max(height * (1 - t * t) ** 1.5 - 0.18 * t ** 3 - skirt_drop(t, radius), 0.0)   # (beyond where the mound meets the ground, the ground)


def mound(geo, radius, height, mat, rng, rings=6, segs=16, seed=0.0):
    """A low ash mound (smooth shaded) the crystals grow out of."""
    MOUND[0], MOUND[1] = radius, height
    if FAR[0]:
        rings, segs = max(3, rings - 2), max(8, segs * 5 // 8)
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
            # stone wave 2: a skirt that dives into the ground over the outer half. Crystals stand upright, so on a slope the old rim (18 cm down) stood out of the hill as a pale flat plate.
            z -= skirt_drop(t, radius)
            p = Vector((math.cos(a) * rr, math.sin(a) * rr, z))
            slope = height * 3.0 * t * (1 - t * t) ** 0.5 / radius + (skirt_drop(min(t + 0.05, 1.0), radius) - skirt_drop(max(t - 0.05, 0.0), radius)) / (0.1 * radius)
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
        base = d * r + Vector((0, 0, mound_z(r) - 0.04 if MOUND[1] > 0 else z * (1 - r / radius)))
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
    mound(geo, 1.7, 0.5, 1, rng, seed=1.0)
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
    crust(geo, rng, 0, 12, 1.1, 0.36)
    shards(geo, rng, 0, 8, 2.1, (0.2, 0.55), z=0.4)
    lumps(geo, rng, 12, 1.2)
    done(geo, "ash", "ash_crystal_spire")


def lumps(geo, rng, count, radius, size=(0.1, 0.3), mat=1):
    """Stone wave 2b: broken lumps of ash crust round the roots (the concept's base is rubble, not a smooth mound): jittered
    octahedra, 8 triangles each, half sunk into the mound, in the mound's material."""
    if FAR[0]:
        return
    for _ in range(count):
        a = rng.uniform(0, math.tau)
        r = radius * math.sqrt(rng.uniform(0.05, 1.0))
        s = rng.uniform(*size)
        c = Vector((math.cos(a) * r, math.sin(a) * r, mound_z(r) + s * 0.05 if MOUND[1] > 0 else 0.0))
        yaw = rng.uniform(0, math.tau)
        ax = [Vector((math.cos(yaw), math.sin(yaw), 0)), Vector((-math.sin(yaw), math.cos(yaw), 0)), Vector((0, 0, 1))]
        ext = [s * rng.uniform(0.7, 1.3), s * rng.uniform(0.5, 1.0), s * rng.uniform(0.3, 0.6)]
        pts = {}
        for i in range(3):
            for sg in (1, -1):
                pts[(i, sg)] = c + ax[i] * ext[i] * sg * rng.uniform(0.75, 1.0) + vc.rand_unit(rng) * s * 0.15
        ao = 0.6 + 0.3 * min(1.0, r / radius)
        for sx in (1, -1):
            for sy in (1, -1):
                for sz in (1, -1):
                    tri = [pts[(0, sx)], pts[(1, sy)], pts[(2, sz)]]
                    if sx * sy * sz < 0:
                        tri = [tri[0], tri[2], tri[1]]
                    flat_face(geo, tri, mat, [(0.0, 0.0, ao, 0.0)] * 3, [(p.x / 3, p.y / 3) for p in tri])


def crust(geo, rng, mat, count, radius, z, length_range=(0.06, 0.2)):
    """Stone wave 2: a crust of small crystals round the roots (stone_r_crystals), so the big ones grow out of a bed of their own kind rather than out of a smooth mound."""
    for _ in range(count):
        a = rng.uniform(0, math.tau)
        r = radius * math.sqrt(rng.uniform(0.0, 1.0))
        d = Vector((math.cos(a), math.sin(a), 0))
        L = rng.uniform(*length_range)
        crystal(geo, d * r + Vector((0, 0, z * (1 - (r / radius) ** 2))), (Vector((0, 0, 1)) + d * rng.uniform(0.2, 0.9)).normalized(), L, L * rng.uniform(0.18, 0.26), mat, rng, ao_base=0.45)


def grove(geo, rng, mat, sizes, spread, z, lean0=(0.15, 0.4)):
    """Stone wave 2: a cluster grows along one common direction with a hierarchy (a few big crystals in the middle, mid ones round them, small ones outside), not a symmetric fan of
    equal blades in every direction (clip-art). sizes: [(count, (min length, max length), radius from the centre, width ratio)]."""
    a0 = rng.uniform(0, math.tau)
    d0 = Vector((math.cos(a0), math.sin(a0), 0))
    common = (Vector((0, 0, 1)) + d0 * rng.uniform(*lean0)).normalized()
    for count, (l0, l1), r_out, wr in sizes:
        for _ in range(count):
            a = rng.uniform(0, math.tau)
            d = Vector((math.cos(a), math.sin(a), 0))
            r = r_out * math.sqrt(rng.uniform(0.0, 1.0))
            axis = (common + d * (0.15 + 0.6 * r / max(spread, 0.01)) + vc.rand_unit(rng) * 0.1).normalized()
            length = rng.uniform(l0, l1)
            crystal(geo, d * r + Vector((0, 0, z)), axis, length, length * wr * rng.uniform(0.85, 1.15), mat, rng)


def ash_crystal_cluster():
    rng = random.Random(67)
    geo = vc.Geo(["crystal", "ash"])
    mound(geo, 1.8, 0.5, 1, rng, seed=2.0)   # (wave 2: 2.6 m read as a pale disc on the cracked ash)
    grove(geo, rng, 0, [(3, (1.9, 2.8), 0.35, 0.16), (7, (0.9, 1.7), 0.75, 0.16), (10, (0.35, 0.85), 1.05, 0.18)], 1.05, 0.35)
    crust(geo, rng, 0, 10, 1.2, 0.36)
    shards(geo, rng, 0, 8, 2.3, (0.2, 0.6), z=0.4)
    lumps(geo, rng, 12, 1.3)
    done(geo, "ash", "ash_crystal_cluster")


def ash_crystal_small():
    rng = random.Random(71)
    geo = vc.Geo(["crystal", "ash"])
    mound(geo, 0.85, 0.22, 1, rng, rings=5, segs=12, seed=3.0)
    grove(geo, rng, 0, [(2, (0.75, 1.1), 0.12, 0.18), (4, (0.4, 0.7), 0.3, 0.19), (5, (0.15, 0.35), 0.45, 0.2)], 0.45, 0.15)
    crust(geo, rng, 0, 8, 0.55, 0.17, (0.05, 0.13))
    shards(geo, rng, 0, 4, 0.95, (0.12, 0.3), z=0.18)
    lumps(geo, rng, 5, 0.6, (0.05, 0.13))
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


# ------------------------------------------------------------------ burnt dead trees (vegetation rollout, wave 2)
# The ash land's trees were thin grey stick figures with pale crystal tips (space colonization grew a fuzz of fine twigs). These are
# designed instead: a thick trunk with a root flare sunk into the ash, a fork into a few strong limbs that taper and split two or three
# times, most ends snapped (a snapped end keeps the thickness of the wood it lost, so it reads as broken, not as a twig), a few fine
# twigs only near some ends. Charred bark (bark_charred: charcoal with ash in the cracks; the shader lays ash on top of the limbs).
# One surface, no crystals: the crystals live in their own kinds. Far mesh: the same tree, thick wood only, three- and four-sided.

class _Open:
    """build_wood's crown: none (every piece of wood sees the sky)."""

    def depth(self, p):
        return 1.0


def _dead_scaffold(rng, P):
    """Nodes of a designed dead tree. P: trunk (height of the fork, lean), limbs [(azimuth, elevation, length)], ratio, depth, snap per
    depth, spread, wander, droop. Returns (nodes, snapped ends, hanging pieces)."""
    nodes = []
    snapped = set()
    weight = {}
    up = Vector((0, 0, 1))
    lean = Vector((math.cos(P["lean_az"]), math.sin(P["lean_az"]), 0)) * P["lean"]
    prev = None
    n_tr = max(3, int((P["fork"] + 0.4) / 0.4))
    for i in range(n_tr + 1):
        t = i / n_tr
        p = Vector((0, 0, vc.lerp(-0.45, P["fork"], t))) + lean * (t * t) * P["fork"] \
            + Vector((0.08 * math.sin(t * 4.1 + P["seed"]), 0.08 * math.cos(t * 3.3 + P["seed"]), 0))
        n = vt.Node(p, prev)
        if prev:
            prev.children.append(n)
        nodes.append(n)
        prev = n
    top = prev
    hanging = []

    def limb(parent, d, length, depth):
        seg = 0.32 if depth <= 1 else 0.26
        k = max(2, int(round(length / seg)))
        cur = parent
        snap_at = None
        if rng.random() < P["snap"][min(depth, len(P["snap"]) - 1)]:
            snap_at = rng.randint(max(1, k // 2), k)
        for i in range(k):
            d = (d + up * P["trop"] * (0.6 + 0.4 * depth) * 0.12 + vc.rand_unit(rng) * P["wander"] - up * P["droop"] * depth * 0.05).normalized()
            n = vt.Node(cur.p + d * (length / k), cur)
            cur.children.append(n)
            nodes.append(n)
            cur = n
            if snap_at is not None and i + 1 == snap_at:
                # broken here: the end keeps the girth of what was lost
                snapped.add(id(cur))
                weight[id(cur)] = 2.0 ** (P["depth"] - depth) * rng.uniform(0.35, 0.7)
                if depth <= 1 and rng.random() < P.get("hang", 0.0):
                    hanging.append((cur, d, length * rng.uniform(0.45, 0.6)))
                return
            # a side branch off the middle of a limb
            if depth >= 1 and depth < P["depth"] and 0 < i < k - 1 and rng.random() < P["side"]:
                sd = (d + vc.rand_unit(rng) * 0.9 + up * 0.25).normalized()
                limb(cur, sd, length * rng.uniform(0.35, 0.55), depth + 2)
        if depth >= P["depth"]:
            weight[id(cur)] = 1.0
            return
        kids = 2 if rng.random() < P["two"] else 3
        base_az = rng.uniform(0, math.tau)
        for j in range(kids):
            side = vc.any_perp(d)
            side = vc.rot_about(side, d, base_az + j * math.tau / kids + rng.uniform(-0.4, 0.4))
            # one child leads on (nearly straight, longer), the others leave it: a fork, not a candelabra
            sp = P["spread"] * (0.35 if j == 0 else 1.0)
            nd = (d * (1.0 - sp) + side * sp + up * P["trop"] * 0.3).normalized()
            limb(cur, nd, length * P["ratio"] * (1.0 if j == 0 else rng.uniform(0.7, 0.95)), depth + 1)

    trunk = list(nodes)
    for lb in P["limbs"]:
        az, el, length = lb[:3]
        d = Vector((math.cos(az) * math.cos(el), math.sin(az) * math.cos(el), math.sin(el)))
        # (a 4th value: the height on the trunk the limb leaves from; default the fork)
        at = min(trunk, key=lambda n: abs(n.p.z - lb[3])) if len(lb) > 3 else top
        limb(at, d, length, 1)
    # pipe-model radii from the end weights (a broken end weighs what it carried)
    order = []
    stack = [nodes[0]]
    while stack:
        n = stack.pop()
        order.append(n)
        stack.extend(n.children)
    e = P["exponent"]
    for n in reversed(order):
        if not n.children:
            n.r = weight.get(id(n), 1.0) ** (1.0 / e)
        else:
            n.r = sum(c.r ** e for c in n.children) ** (1.0 / e)
    s = P["base_r"] / nodes[0].r
    for n in order:
        n.r = max(n.r * s, P["tip_r"])
    return order, snapped, hanging


def _break_end(geo, ring, centre, tang, rng, r, splinter=0.0, col=(0.0, 0.5, 0.55, 0.0), fibres=False):
    """A snapped end: a splintered rim (one long splinter if `splinter`), a sunken heart."""
    n = len(ring) - 1
    big = rng.randrange(n)
    for k, vi in enumerate(ring[:-1]):
        lift = rng.uniform(-0.4, 1.3) * r
        if splinter:
            lift += splinter * r * max(0.0, math.cos((k - big) / n * math.tau)) ** 3
        geo.co[vi] = geo.co[vi] + tang * lift
    geo.co[ring[-1]] = geo.co[ring[0]].copy()
    c = geo.vert(centre - tang * r * 0.35, tang, (0.5, 0.5), col)
    for k in range(n):
        geo.face((ring[k], ring[k + 1], c), 0)
    if fibres:
        _fibres(geo, ring, centre, tang, rng, r, big if splinter else -1, (col[0], col[1], 0.95, col[3]))  # (lit: torn wood catches the light; at the break's AO they read as black thorns)


def _fibres(geo, ring, centre, tang, rng, r, big, col):
    """Wave 2b: torn wood. Long thin slivers (3-sided spikes) standing out of the break, longest beside the splinter, a few bent
    outward, so the end reads as fibres torn apart rather than a cut rim."""
    n = len(ring) - 1
    side = vc.any_perp(tang)
    count = 2 if r < 0.05 else 3 if r < 0.1 else 4 if r < 0.2 else 6
    for f in range(count):
        k = rng.randrange(n) if big < 0 or rng.random() < 0.5 else (big + rng.choice((-1, 0, 0, 1))) % n
        rim = geo.co[ring[k]]
        base = rim.lerp(centre, rng.uniform(0.08, 0.7))
        out = (base - centre)
        out = out - tang * out.dot(tang)
        out = out.normalized() if out.length > 1e-6 else side
        near_big = big >= 0 and min((k - big) % n, (big - k) % n) <= 1
        length = r * (rng.uniform(1.6, 3.6) if near_big else rng.uniform(0.6, 2.0))
        d = (tang + out * rng.uniform(0.05, 0.45) + vc.any_perp(out) * rng.uniform(-0.15, 0.15)).normalized()
        w = r * rng.uniform(0.1, 0.22)
        u0 = rng.random()
        a = out.cross(d).normalized()
        b = d.cross(a).normalized()
        bv = []
        for j in range(3):
            ang = j / 3 * math.tau + rng.random()
            off = a * math.cos(ang) * w + b * math.sin(ang) * w * 0.45  # flat slivers, not round pins
            bv.append(geo.vert(base + off - d * w, off + out * w, (u0 + j * 0.05, 0.0), col))
        # (bark UVs running along the sliver: the grain streaks it; one texel for all of it read as black thorns)
        tip = geo.vert(base + d * length + out * length * rng.uniform(0.0, 0.12), out, (u0 + 0.05, length / 0.7), col)
        for j in range(3):
            geo.face((bv[j], bv[(j + 1) % 3], tip), 0)


def _bark_relief(base_fn, seed, strength, cracks):
    """Wave 2b: radius_fn wrapper. Bumps and burls that break the silhouette (3D noise over the angle and the length), and a few
    long cracks (narrow grooves that wander along the limb)."""
    sd = Vector((seed * 1.7, seed * 0.3, 5.0))

    def f(i, a, p):
        r = base_fn(i, a, p) if base_fn else 1.0
        ca, sa = math.cos(a), math.sin(a)
        q = p * 2.4 + Vector((ca, sa, 0.0)) * 0.9 + sd
        r *= 1.0 + strength * 0.55 * noise.noise(q)
        burl = noise.noise(p * 0.85 + Vector((ca, sa, 0.0)) * 0.55 + sd * 1.3)
        r *= 1.0 + strength * 2.6 * max(0.0, burl - 0.28)
        if cracks:
            g = math.sin(a * cracks + 2.2 * noise.noise(p * 0.7 + sd))
            r *= 1.0 - strength * 0.9 * max(0.0, g - 0.8) / 0.2
        return r
    return f


def dead_tree(asset_id, seed, P, far=False, far_mesh=True):
    if not far and far_mesh:
        dead_tree(asset_id, seed, P, far=True)
        vc.reset()
    rng = random.Random(seed)
    nodes, snapped, hanging = _dead_scaffold(rng, P)
    height = max(n.p.z for n in nodes)
    reach = max(Vector((n.p.x, n.p.y)).length for n in nodes)
    rng = random.Random(seed * 7 + (1 if far else 0))
    geo = vc.Geo(["bark"])
    min_r = P["far_min_r"] if far else P["min_r"]
    root = nodes[0]
    tile = P.get("bark_tile", 0.7)
    for ch in vt.chains(root, min_r):
        pts = [n.p.copy() for n in ch]
        radii = [n.r for n in ch]
        is_trunk = ch[0] is root
        parent_r = ch[0].r
        if not is_trunk:
            radii[0] = radii[1]
        r0 = radii[0]
        for _ in range(2):
            if len(pts) > 3:
                pts = [pts[0]] + [(pts[i - 1] + pts[i] * 2.0 + pts[i + 1]) * 0.25 for i in range(1, len(pts) - 1)] + [pts[-1]]
        if far:
            step = 1.9 if r0 > 0.15 else 3.0
        else:
            # (wave 2b: thin wood in longer steps and fewer sides, to pay for the relief and the fibres on the big wood)
            step = max(0.4, min(0.75, r0 * 2.6)) if r0 > 0.12 else max(0.6, min(1.3, r0 * 11))
        rp, rr = vc.resample(pts, radii, step)
        if is_trunk:
            for i, p in enumerate(rp):
                rr[i] *= 1.0 + P["flare"] * 0.6 * math.exp(-max(p.z, 0) / 0.55)
        else:
            sacc = 0.0
            for i in range(len(rp)):
                if i:
                    sacc += (rp[i] - rp[i - 1]).length
                rr[i] *= 1.0 + 0.45 * math.exp(-sacc / (parent_r * 1.6 + 0.05))
        if P.get("knots", 0.0) > 0.0:
            # knots and swellings along the wood: an even taper reads as a tube up close (smooth noise, no rng: the tree stays the same).
            # Wave 2b: the far mesh takes the same swellings (its outline matches at the hand-over), and the taper is uneven: a slow
            # pinch-and-swell along each limb, so it necks in and bulges out instead of thinning evenly.
            sacc = 0.0
            for i, p in enumerate(rp):
                if i:
                    sacc += (rp[i] - rp[i - 1]).length
                rr[i] *= 1.0 + P["knots"] * noise.noise(p * 1.9 + Vector((seed * 0.13, 3.7, 1.1)))
                if not is_trunk:
                    rr[i] *= 1.0 + P.get("taper_noise", 0.0) * noise.noise(Vector((sacc * 0.55, r0 * 13.0 + seed, 7.3)))
        end = ch[-1]
        broken = id(end) in snapped
        if not broken and not end.children:
            # a natural tip tapers to a point
            for i in range(len(rr)):
                rr[i] *= vc.lerp(1.0, 0.35, vc.smoothstep(0.55, 1.0, i / max(len(rr) - 1, 1)))
        if far:
            sides = 5 if r0 > 0.35 else 4 if r0 > 0.16 else 3  # (wave 2b: far_min_r 0.08, was 0.1: at the hand-over the far tall tree lost its whole left-hand crown)
        else:
            # (wave 2b: more sides on the big wood, so the bark relief shows at the silhouette)
            sides = 10 if r0 > 0.3 else 8 if r0 > 0.15 else 6 if r0 > 0.08 else 4 if r0 > 0.045 else 3
        phase = rng.random()

        def col(i, t, rp=rp, phase=phase):
            p = rp[i]
            ao = vc.lerp(0.5, 1.0, min(1.0, max(p.z, 0) / 1.3))
            return (0.0, phase, ao, 0.0)
        rf = None
        if is_trunk:
            rf = vc.buttress(P.get("lobes", 5), P["flare"] * 1.2, 0.6, seed=seed * 0.37, ridges=0.0 if far else P.get("ridges", 0.07))
        elif r0 > 0.12 and not far:
            rf = vc.buttress(1, 0.0, 1.0, seed=rng.random() * 6, ridges=P.get("ridges", 0.07) * 0.7)
        if not far and r0 > 0.06 and P.get("relief", 0.0) > 0.0:
            rf = _bark_relief(rf, seed + r0 * 17.0, P["relief"], 5 if r0 > 0.15 else 3)
        vc.tube(geo, rp, rr, sides, 0, col, uv_scale_v=tile, u_tiles=max(1, round(2 * math.pi * r0 / tile)), radius_fn=rf)
        ring = geo.last_ring
        tang = (rp[-1] - rp[-2]).normalized()
        if broken and rr[-1] > 0.03:
            if far and rr[-1] < 0.2:
                pass  # (wave 2b: an open end on thin far wood can't be seen past 170 m; the triangles go to the thinner limbs instead)
            elif far:
                c = geo.vert(rp[-1], tang, (0.5, 0.5), col(len(rp) - 1, 1))
                for s in range(len(ring) - 1):
                    geo.face((ring[s], ring[s + 1], c), 0)
            else:
                _break_end(geo, ring, rp[-1], tang, rng, rr[-1], splinter=rng.uniform(1.5, 3.2) if rr[-1] > 0.06 else 0.8, fibres=P.get("fibres", False))
        else:
            tip = geo.vert(rp[-1] + tang * rr[-1] * 1.5, tang, (0.5, 0.5), col(len(rp) - 1, 1))
            for s in range(len(ring) - 1):
                geo.face((ring[s], ring[s + 1], tip), 0)
    # broken limbs hanging from their break, held by a strip of wood
    for n, d, length in hanging:
        side = Vector((d.x, d.y, 0)).normalized() if Vector((d.x, d.y, 0)).length > 1e-3 else Vector((1, 0, 0))
        hd = (side * 0.7 - Vector((0, 0, 1))).normalized()
        a = n.p - d * n.r * 0.5
        length = min(length, max(0.5, (a.z - 0.9) / max(-hd.z, 0.1)))  # it hangs; it doesn't prop the limb up like a leg
        pts = [a + hd * (length * k / 4) for k in range(5)]
        radii = [n.r * 0.9 * vc.lerp(1.0, 0.55, k / 4) for k in range(5)]
        vc.tube(geo, pts, radii, 3 if far else 7, 0, lambda i, t: (0.0, 0.3, 0.8, 0.0), uv_scale_v=tile, u_tiles=1)
        ring = geo.last_ring
        if far:
            c = geo.vert(pts[-1], hd, (0.5, 0.5), (0.0, 0.3, 0.8, 0.0))
            for s in range(len(ring) - 1):
                geo.face((ring[s], ring[s + 1], c), 0)
        else:
            _break_end(geo, ring, pts[-1], hd, rng, radii[-1], splinter=1.2, fibres=P.get("fibres", False))
    if P.get("roots") and not far:
        vt.build_roots(geo, 0, P["base_r"], P["roots"], rng, reach=P.get("root_reach", (2.0, 3.2)), thick=(0.32, 0.46), rise=0.18,
                       sink=0.5, bark_tile=tile, ao=0.55, sides=5)
    out_id = asset_id + "_far" if far else asset_id
    print(f"{out_id}: height {height:.2f} reach {reach:.2f}, {geo.tri_count()} tris")
    done(geo, "ash", out_id)


# Shared numbers: the pipe exponent (lower = limbs stay thick further out), the snap chance per depth, the twig cut.
DEAD = dict(exponent=1.8, tip_r=0.014, min_r=0.022, far_min_r=0.08, trop=0.35, droop=0.0, wander=0.16, spread=0.55, ratio=0.66,
            two=0.6, side=0.2, flare=0.75, ridges=0.07, lean=0.06, lean_az=0.0, roots=5, seed=0.0, hang=0.0, knots=0.22,
            relief=0.22, taper_noise=0.28, fibres=True)  # (wave 2b: bark relief at the silhouette, uneven taper, torn fibres at the breaks)


def ash_stilled_tall():
    # A tall burnt tree, arms raised: a thick trunk leading up to 3.2 m with two limbs leaving it lower, each splitting twice more; most
    # ends snapped.
    dead_tree("ash_stilled_tall", 101, {**DEAD, "fork": 3.0, "base_r": 0.56, "depth": 5, "snap": [0, 0.08, 0.25, 0.35, 0.4, 0.3],
                                         "limbs": [(0.6, 1.05, 2.3), (2.6, 0.8, 2.0, 2.3), (4.4, 0.9, 1.9, 2.7)],
                                         "ratio": 0.64, "lean": 0.05, "lean_az": 0.8, "seed": 1.0})


def ash_stilled_gnarled():
    # A low, twisted, leaning tree with long spreading arms (a dead olive or juniper), one big limb broken and hanging.
    dead_tree("ash_stilled_gnarled", 113, {**DEAD, "fork": 2.3, "base_r": 0.58, "depth": 5, "snap": [0, 0.3, 0.3, 0.35, 0.35, 0.3],
                                            "limbs": [(0.2, 0.4, 3.0), (3.0, 0.45, 2.3, 1.6), (1.5, 0.95, 2.0)], "trop": 0.3,  # (wave 2b: trunk lifted, on a slope it read as a log)
                                            "ratio": 0.64, "wander": 0.3, "spread": 0.5, "lean": 0.22, "lean_az": 0.3, "seed": 2.0, "hang": 0.8})


def ash_snag_bleached():
    # A tall dead tree bleached silver by sun and ash wind: twisted, most limbs snapped short.
    dead_tree("ash_snag_bleached", 157, {**DEAD, "fork": 3.6, "base_r": 0.44, "depth": 4, "snap": [0, 0.3, 0.55, 0.55, 0.4],
                                          "limbs": [(1.0, 1.1, 2.0), (3.3, 0.75, 1.9, 2.7), (5.2, 0.9, 1.9, 3.2)], "wander": 0.22,
                                          "lean": 0.08, "lean_az": 2.0, "seed": 3.0, "bark_tile": 0.8, "ridges": 0.12})


def ash_stilled_snag():
    # A thick snapped trunk: its top broken off in a long jagged splinter, two snapped stubs, roots in the ash.
    rng = random.Random(127)
    geo = vc.Geo(["bark"])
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
    # the top: broken off in one long splinter on one side, a lower jagged rim, a sunken heart
    ring = geo.last_ring
    for k, vi in enumerate(ring[:-1]):
        a = k / (len(ring) - 1) * math.tau
        jag = 1.15 * max(0.0, math.cos(a - 0.6)) ** 4 + 0.35 * max(0.0, math.cos(a - 2.9)) ** 6 + rng.uniform(-0.12, 0.22)
        geo.co[vi] = geo.co[vi] + Vector((0, 0, jag))
    geo.co[ring[-1]] = geo.co[ring[0]].copy()
    c = geo.vert(pts[-1] - Vector((0, 0, 0.3)), (0, 0, 1), (0.5, 0.5), col(n, 1))
    for s in range(len(ring) - 1):
        geo.face((ring[s], ring[s + 1], c), 0)
    # two snapped stubs
    for z, a, L, r in ((1.9, 0.9, 1.0, 0.17), (2.75, 3.6, 0.7, 0.13)):
        d = Vector((math.cos(a), math.sin(a), 0.75)).normalized()
        sp = [Vector((0, 0, z)) + d * (L * k / 3) for k in range(4)]
        sr = [r * 1.25, r, r * 0.92, r * 0.86]
        vc.tube(geo, sp, sr, 7, 0, lambda i, t: (0.0, 0.0, 0.9, 0.0), uv_scale_v=0.7, u_tiles=1)
        _break_end(geo, geo.last_ring, sp[-1], d, rng, sr[-1], splinter=1.6)
    vt.build_roots(geo, 0, 0.55, 4, rng, reach=(1.6, 2.1), thick=(0.32, 0.42), rise=0.15, sink=0.5, bark_tile=0.7, ao=0.55)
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


def ash_shrub_dead():
    # A dead twiggy shrub: bare, wiry stems, no leaves, ~1.3 m. (Wave 2 tried it on the dead trees' designed scaffold: a sparse bundle of
    # sticks that lost to this one's fine, natural branching. Kept; only its bark is charred now.)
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
        # (wave 2: a real trunk, 0.5 m thick at the root end, not a thin beam)
        radii.append(0.5 * (1 - 0.38 * t) * (1 + 0.35 * math.exp(-t / 0.08)))

    def col(i, t):
        return (0.0, 0.0, 0.85, 0.0)
    vc.tube(geo, pts, radii, 12, 0, col, uv_scale_v=0.7, u_tiles=4,
            frame0=Vector((0, 0, 1)), radius_fn=lambda i, a, p: (1.0 + 0.07 * math.sin(a * 5 + p.x * 1.3)) * (1.0 + 0.5 * math.exp(-(p.x + L * 0.45) / 0.35) * max(0.0, math.cos(a * 3)) ** 2))
    end = geo.last_ring
    _break_end(geo, end, pts[-1], (pts[-1] - pts[-2]).normalized(), rng, radii[-1], splinter=2.5)
    # root end: thick torn roots splayed in a plate
    for k in range(6):
        a = k / 6 * math.tau + rng.uniform(-0.3, 0.3)
        d = Vector((-0.45, math.cos(a), math.sin(a))).normalized()
        sp = [pts[0] + d * (0.2 + 0.4 * j) + Vector((0, 0, -0.05 * j * j)) for j in range(4)]
        r0 = rng.uniform(0.13, 0.2)
        sr = [r0, r0 * 0.8, r0 * 0.6, r0 * 0.45]
        vc.tube(geo, sp, sr, 6, 0, col, uv_scale_v=0.7, u_tiles=1)
        _break_end(geo, geo.last_ring, sp[-1], (sp[-1] - sp[-2]).normalized(), rng, sr[-1], splinter=1.5)
    # snapped limbs: one pointing up, one lying along the ash
    for i0, d, ln, r in ((7, Vector((0.4, 0.3, 0.85)), 1.1, 0.16), (4, Vector((0.6, -0.8, 0.12)), 1.3, 0.14)):
        d = d.normalized()
        base = pts[i0]
        sp = [base + d * (ln * j / 4) for j in range(5)]
        vc.tube(geo, sp, [r * 1.3, r, r * 0.92, r * 0.85, r * 0.8], 7, 0, col, uv_scale_v=0.7, u_tiles=1)
        _break_end(geo, geo.last_ring, sp[-1], d, rng, r * 0.8, splinter=2.0)
    # sink it: everything shifts down so the underside is buried
    for i, co in enumerate(geo.co):
        geo.co[i] = co - Vector((0, 0, 0.2))
    done(geo, "ash", "ash_log_fallen")


def ash_crystal_geode():
    # A boulder split open by the crystals inside it: a rough ash-crusted shell (rock shader) around a
    # cavity full of blades pointing inward and up.
    rng = random.Random(181)
    geo = vc.Geo(["crystal", "ash"])
    R, rows, segs = 1.25, 9, 20
    if FAR[0]:
        rows, segs = 6, 12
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
    MOUND[1] = 0.0   # (stretched mounds: the shards keep their old rule)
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


FAR_KINDS = {"ash_crystal_cluster": 0.6, "ash_crystal_geode": 1.0}   # stone wave 2b: over 1k triangles; the shortest crystal the far mesh keeps (m)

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
    names = [a for a in argv if not a.startswith("--")] or list(BUILDERS)
    for name in names:
        vc.reset()  # fresh data per asset, so names (and files) don't depend on build order
        BUILDERS[name]()
        if name in FAR_KINDS:
            vc.reset()
            FAR[0], FAR[1] = True, FAR_KINDS[name]
            BUILDERS[name]()
            FAR[0] = False
