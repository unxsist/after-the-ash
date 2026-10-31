"""Bloom trees: three broadleaf trees (one in blossom) and two slender conifers.

blender -b --python art/blender/bloom_trees.py [-- id ...]
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(__file__))
from mathutils import Vector  # noqa: E402

import veg_common as vc  # noqa: E402
import veg_tree as vt  # noqa: E402


def trunk_line(rng, top, lean=0.25, base=-0.4, step=0.35, bend=0.25):
    pts = []
    n = int((top - base) / step) + 1
    d = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)).normalized() * lean
    ph = rng.uniform(0, 6.28)
    for i in range(n + 1):
        t = i / n
        z = vc.lerp(base, top, t)
        off = d * (t * t) + Vector((math.sin(t * 3.1 + ph), math.cos(t * 2.3 + ph), 0)) * bend * t
        pts.append(Vector((off.x, off.y, z)))
    return pts


def broadleaf(asset_id, seed, height, crown_base, lobes, base_radius, n_attr, n_cards, card_size,
              leaf_mats, mat_weights=None, step=0.32, influence=2.6, kill=0.55, tropism=0.18,
              flare=0.6, min_radius=0.04, twig_tips=3, wiggle_amp=0.18, ao_floor=0.25,
              clumps=14, crown_normal_mix=0.38, clump_r=None):
    rng = random.Random(seed)
    crown = vt.Crown([vt.Lobe(c, r) for c, r in lobes])
    clump_crown = None
    if clump_r:
        clump_crown = vt.clumped(crown, rng, clumps, clump_r)
        attractors = clump_crown.sample(rng, n_attr, shell=0.3)
    else:
        attractors = crown.sample(rng, n_attr, shell=0.5)
    trunk = trunk_line(rng, crown_base, lean=0.2)
    nodes = vt.grow(trunk, attractors, step, influence, kill,
                    tropism=Vector((0, 0, tropism)))
    vt.wiggle(nodes, wiggle_amp, 0.35, seed=seed, keep=len(trunk))
    order = vt.finish(nodes, base_radius, 0.012)
    reach = max(Vector((n.p.x, n.p.y)).length for n in nodes)
    geo = vc.Geo(["bark"] + leaf_mats)
    vt.build_bark(geo, nodes, 0, height, reach, min_radius, crown, flare=flare, rng=rng)
    wood = geo.tri_count()
    mats = list(range(1, 1 + len(leaf_mats)))
    vt.build_crown(geo, order, crown, mats, n_cards, card_size, height, reach, rng,
                   twig_tips=twig_tips, mat_weights=mat_weights, ao_floor=ao_floor, clumps=clumps,
                   crown_normal_mix=crown_normal_mix, clump_crown=clump_crown)
    print(f"{asset_id}: {len(nodes)} nodes, wood {wood} tris, total {geo.tri_count()} tris")
    ob = vc.to_object(geo, "mesh")
    vc.export(ob, "bloom", asset_id)
    for o in list(vc.bpy.data.objects):
        vc.bpy.data.objects.remove(o)


def bloom_oak():
    # Broad, full, slightly irregular round crown, ~11 m.
    broadleaf(
        "bloom_oak", seed=11, height=11.0, crown_base=3.2,
        lobes=[((0, 0, 7.2), (4.8, 4.6, 3.6)), ((1.8, 1.2, 8.6), (3.0, 3.0, 2.4)),
               ((-2.2, -0.6, 6.6), (2.8, 3.0, 2.4)), ((0.4, -2.3, 7.8), (2.8, 2.6, 2.6))],
        base_radius=0.42, n_attr=1400, n_cards=620, card_size=(1.2, 1.7),
        leaf_mats=["leaves"], clumps=20, clump_r=(1.5, 2.3))


def bloom_beech():
    # Younger, taller oval crown with fresh light leaves, ~8.5 m.
    broadleaf(
        "bloom_beech", seed=23, height=8.6, crown_base=2.2,
        lobes=[((0, 0, 5.5), (3.1, 3.0, 3.2)), ((0.7, 0.5, 7.0), (2.2, 2.1, 1.7)),
               ((-0.9, -0.7, 4.4), (2.5, 2.4, 1.9))],
        base_radius=0.27, n_attr=1100, n_cards=520, card_size=(1.0, 1.4),
        leaf_mats=["leaves"], step=0.28, influence=2.2, kill=0.45, flare=0.45, min_radius=0.035,
        clumps=15, clump_r=(1.1, 1.7))


def bloom_blossom():
    # Low spreading fruit tree in blossom, ~6.5 m: short trunk, wide umbrella crown.
    broadleaf(
        "bloom_blossom", seed=5, height=6.4, crown_base=1.5,
        lobes=[((0, 0, 4.2), (3.4, 3.3, 2.2)), ((1.6, 1.1, 4.9), (2.0, 2.0, 1.6)),
               ((-1.8, -0.5, 3.9), (2.0, 2.2, 1.7)), ((0.2, -1.9, 4.6), (1.9, 1.7, 1.6)),
               ((-0.4, 0.6, 5.6), (1.8, 1.8, 1.2))],
        base_radius=0.24, n_attr=1300, n_cards=880, card_size=(0.6, 0.88),
        leaf_mats=["blossom", "leaves"], mat_weights=[0.66, 0.34], step=0.24, influence=2.0,
        kill=0.42, tropism=0.08, flare=0.5, min_radius=0.028, wiggle_amp=0.3, ao_floor=0.45,
        clumps=16, crown_normal_mix=0.3, clump_r=(0.9, 1.5))


def conifer(asset_id, seed, height, profile, n_cards, card_size, base_radius, branch_every,
            branch_len_scale=1.0, branch_up=0.55, droop=0.25, ao_floor=0.3):
    """Trunk with whorls of short branches; leaf cards along the branches. profile(t) -> crown
    radius at height fraction t."""
    rng = random.Random(seed)
    geo = vc.Geo(["bark", "leaves"])
    # trunk
    n = int(height / 0.5)
    pts, radii = [], []
    for i in range(n + 1):
        t = i / n
        z = vc.lerp(-0.4, height * 0.97, t)
        pts.append(Vector((math.sin(t * 2.0 + seed) * 0.06, math.cos(t * 1.7 + seed) * 0.06, z)))
        radii.append(base_radius * (1 - t) ** 1.1 + 0.015)
    radii[0] *= 1.4
    radii[1] *= 1.15

    def tcol(i, t):
        z = pts[i].z
        return (min(1.0, max(z, 0) / height) ** 1.5, 0.0, vc.lerp(0.25, 0.8, t), 0.0)
    vc.tube(geo, pts, radii, 7, 0, tcol, uv_scale_v=0.7, u_tiles=2, cap_end=True)

    def bend(p):
        return min(1.0, (max(p.z, 0) / height) ** 1.4 * 0.85 + Vector((p.x, p.y)).length * 0.12)

    golden = math.pi * (3 - math.sqrt(5))
    branches = []
    z = 0.9
    k = 0
    while z < height * 0.96:
        t = z / height
        rmax = profile(t)
        if rmax > 0.05:
            ang = k * golden + rng.uniform(-0.3, 0.3)
            d = Vector((math.cos(ang), math.sin(ang), 0))
            length = rmax * branch_len_scale * rng.uniform(0.8, 1.05)
            start = Vector((0, 0, z))
            bp = [start]
            seg = 4
            for s in range(1, seg + 1):
                u = s / seg
                lift = branch_up * u * length - droop * (u * u) * length
                bp.append(start + d * (length * u) + Vector((0, 0, lift)))
            branches.append((bp, length))
            br = [max(0.012, base_radius * 0.25 * (1 - t) + 0.02) * (1 - 0.7 * s / seg) for s in range(seg + 1)]
            if length > 0.6:
                ph = rng.random()
                vc.tube(geo, bp, br, 3, 0, lambda i, tt, bp=bp, ph=ph: (bend(bp[i]), ph, 0.5, 0.0),
                        uv_scale_v=0.7)
        z += branch_every * rng.uniform(0.7, 1.3)
        k += 1
    wood = geo.tri_count()

    def axis_normal(p):
        t = max(p.z, 0) / height
        r = Vector((p.x, p.y, 0))
        rn = r.normalized() if r.length > 1e-4 else Vector((0, 0, 1))
        # cone slope: the normal tilts upward where the crown narrows
        slope = (profile(max(t - 0.02, 0)) - profile(min(t + 0.02, 1))) / (0.04 * height)
        v = rn + Vector((0, 0, slope + 0.15))
        top = vc.smoothstep(0.85, 1.0, t)
        return (v.normalized().lerp(Vector((0, 0, 1)), top)).normalized()

    total_len = sum(l for _, l in branches)
    for bp, length in branches:
        count = max(1, round(n_cards * length / total_len))
        for c in range(count):
            u = rng.uniform(0.25, 1.0) ** 0.7
            seg = len(bp) - 1
            f = u * seg
            i0 = min(int(f), seg - 1)
            p = bp[i0].lerp(bp[i0 + 1], f - i0)
            p += vc.rand_unit(rng) * 0.18
            out = axis_normal(p)
            r_here = Vector((p.x, p.y)).length
            depth = r_here / max(profile(max(p.z, 0) / height), 0.05)
            nrm = (out * 0.7 + vc.rand_unit(rng) * 0.5 + Vector((0, 0, 0.35))).normalized()
            size = rng.uniform(*card_size) * vc.lerp(0.75, 1.0, min(1.0, length))
            phase = rng.random()

            def col(q, edge, phase=phase):
                rq = Vector((q.x, q.y)).length / max(profile(max(q.z, 0) / height), 0.05)
                ao = vc.lerp(ao_floor, 1.0, vc.smoothstep(0.15, 1.0, rq))
                ao *= vc.lerp(0.75, 1.0, min(1.0, max(q.z, 0) / height * 1.5))
                return (min(1.0, bend(q) + 0.06 * edge), phase, ao, edge)

            def nrm_fn(q, cn):
                return (axis_normal(q) * 0.8 + cn * 0.2).normalized()
            vt.card(geo, p, nrm, size, 1, rng, col, bulge=0.15, nrm_fn=nrm_fn)
    print(f"{asset_id}: wood {wood} tris, total {geo.tri_count()} tris")
    ob = vc.to_object(geo, "mesh")
    vc.export(ob, "bloom", asset_id)
    for o in list(vc.bpy.data.objects):
        vc.bpy.data.objects.remove(o)


def bloom_cypress():
    # Italian cypress: a tall dark flame, ~11 m tall and under 2 m wide.
    def profile(t):
        return 0.82 * min(1.0, 0.55 + 0.45 * t / 0.3) * (1 - max(0.0, (t - 0.3) / 0.7) ** 1.6) + 0.07
    conifer("bloom_cypress", seed=3, height=11.0, profile=profile, n_cards=760,
            card_size=(0.75, 1.0), base_radius=0.22, branch_every=0.16, branch_len_scale=0.9,
            branch_up=0.9, droop=0.1)


def bloom_thuja():
    # Slender conical thuja / juniper, ~8 m, sweeping branches that droop at the tips.
    def profile(t):
        return 2.1 * (1 - t) ** 1.05 * min(1.0, (t + 0.08) / 0.2)
    conifer("bloom_thuja", seed=9, height=8.2, profile=profile, n_cards=700,
            card_size=(0.85, 1.15), base_radius=0.2, branch_every=0.2, branch_len_scale=1.0,
            branch_up=0.4, droop=0.35)


BUILDERS = {
    "bloom_oak": bloom_oak,
    "bloom_beech": bloom_beech,
    "bloom_blossom": bloom_blossom,
    "bloom_cypress": bloom_cypress,
    "bloom_thuja": bloom_thuja,
}

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name in argv or BUILDERS:
        vc.reset()  # fresh data per asset, so names (and files) don't depend on build order
        BUILDERS[name]()
