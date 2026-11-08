"""Bloom trees: broadleaves (oak, beech, blossom, the giant oak, willow, olive, birch clump) and two
slender conifers. Every tree also gets a far LOD (<id>_far.glb): the trunk and main limbs only, and a
crown of a few large cards with the same materials and vertex colours, drawn beyond ~170 m.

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


def sprays_if(*atlases, **kw):
    """Spray-card crown options when every atlas exists (veg_process.py has made it), else None (the
    tree keeps its older disc-card crown)."""
    for a in atlases:
        vt.atlas_info(a)  # loads atlas.json
    if all(a in vt._ATLAS for a in atlases):
        return dict(atlases=list(atlases), **kw)
    print(f"  (no atlas {atlases}: older crown)")
    return None


def trunk_line(rng, top, lean=0.25, base=-0.4, step=0.35, bend=0.25, origin=(0.0, 0.0), lean_dir=None,
               twist=0.0):
    """A trunk polyline from below the ground to `top`, leaning and gently bending. `twist` (radians
    per metre) winds it around its own axis, for gnarled multi-stem trees."""
    pts = []
    n = int((top - base) / step) + 1
    d = lean_dir if lean_dir is not None else Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)).normalized()
    d = d * lean
    ph = rng.uniform(0, 6.28)
    o = Vector((origin[0], origin[1], 0))
    for i in range(n + 1):
        t = i / n
        z = vc.lerp(base, top, t)
        off = d * (t * t) + Vector((math.sin(t * 3.1 + ph), math.cos(t * 2.3 + ph), 0)) * bend * t
        if twist:
            a = twist * max(z, 0)
            r = o.length
            ang0 = math.atan2(o.y, o.x)
            oo = Vector((math.cos(ang0 + a), math.sin(ang0 + a), 0)) * r * (1 - 0.35 * t)
        else:
            oo = o
        pts.append(Vector((oo.x + off.x, oo.y + off.y, z)))
    return pts


def limb(start, direction, length, rise, curl=0.0, step=0.55, droop=0.0):
    """A scaffold limb from `start`: out along `direction`, rising (and drooping at the end)."""
    d = Vector((direction.x, direction.y, 0)).normalized()
    side = Vector((-d.y, d.x, 0))
    n = max(2, int(length / step))
    pts = []
    for k in range(1, n + 1):
        t = k / n
        p = start + d * (length * t) + Vector((0, 0, rise * math.sin(t * math.pi * 0.5) - droop * t * t))
        p += side * curl * length * t * t
        pts.append(p)
    return pts


class Stem:
    def __init__(self, pts, radius, limbs=(), roots=0, flare=None, share=1.0):
        self.pts = pts
        self.radius = radius
        self.limbs = list(limbs)
        self.roots = roots
        self.flare = flare
        self.share = share


def hanging(geo, nodes, crown, mat, rng, count, width, height, reach, ground=0.9,
            length_frac=(0.45, 0.92), segs=4, ao_floor=0.35, centre_xy=(0.0, 0.0), atlas=None):
    """Willow curtains: vertical strips of hanging branchlets (texture: twigs hang from the top
    edge) that fall from the upper crown toward the ground and sway more toward their tips."""
    cand = [n for n in nodes if n.tips <= 3 and n.parent is not None and crown.depth(n.p) > 0.55
            and crown.normal(n.p).z > -0.25]
    if not cand:
        return
    c = Vector((centre_xy[0], centre_xy[1], 0))
    for _ in range(count):
        n = rng.choice(cand)
        top = n.p.copy()
        out = Vector((top.x - c.x, top.y - c.y, 0))
        out = out.normalized() if out.length > 0.2 else vc.rand_unit(rng) * Vector((1, 1, 0))
        out = (out + Vector((rng.uniform(-0.5, 0.5), rng.uniform(-0.5, 0.5), 0))).normalized()
        L = max(0.8, (top.z - ground) * rng.uniform(*length_frac))
        w = width * rng.uniform(0.75, 1.2)
        side = Vector((-out.y, out.x, 0))
        side = vc.rot_about(side, out, rng.uniform(-0.35, 0.35))
        phase = rng.random()
        w0 = vt.bend_weight(n, height, reach)
        # atlas (M7): a random quadrant of the top-anchored willow atlas, else the whole texture
        u0, u1, vt0, vt1 = 0.0, 1.0, 1.0, 0.0
        if atlas:
            info = vt.atlas_info(atlas)
            q = rng.randrange(4)
            qx, qy = q % 2, q // 2
            u0, u1 = qx * 0.5, qx * 0.5 + 0.5
            vt0, vt1 = 1.0 - qy * 0.5, 0.5 - qy * 0.5
            if rng.random() < 0.5:
                u0, u1 = u1, u0
        rows = []
        for s in range(segs + 1):
            t = s / segs
            p = top + out * (0.22 * L * math.sin(t * math.pi * 0.5)) - Vector((0, 0, L * t))
            nrm = (crown.normal(top) * 0.5 + out * 0.6 + Vector((0, 0, 0.25 - 0.5 * t))).normalized()
            ao = vc.lerp(1.0, ao_floor, t ** 0.7) * vc.lerp(0.7, 1.0, vc.smoothstep(0.4, 1.0, crown.depth(top)))
            col = (min(1.0, w0 + 0.7 * t), phase, ao, t)
            wt = w * (1.0 - 0.3 * t)
            vv = vt0 + (vt1 - vt0) * t
            row = [geo.vert(p - side * wt * 0.5, nrm, (u0, vv), col),
                   geo.vert(p + side * wt * 0.5, nrm, (u1, vv), col)]
            rows.append(row)
        for s in range(segs):
            geo.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), mat)


def tree(asset_id, seed, stems, lobes, n_attr, n_cards, card_size, leaf_mats, height=None,
         mat_weights=None, step=0.32, influence=2.6, kill=0.55, tropism=0.18, min_radius=0.04,
         twig_tips=3, wiggle_amp=0.18, ao_floor=0.25, clumps=14, crown_normal_mix=0.38, clump_r=None,
         flare=0.6, root_reach=(2.2, 3.4), bark_tile=0.6, ridges=0.0, far_cards=None, far_size=2.1,
         far_min_radius=None, hang=None, bark_sides=None, lobes_n=5, bulge=0.12, sprays=None, far_normal_add=0.2, far_droop=0.5):
    """sprays (M7 nature): dict(atlases=[atlas per leaf material], ...build_sprays options) builds the
    crown from spray cards (veg_tree.build_sprays) instead of the older disc cards."""
    rng = random.Random(seed)
    crown = vt.Crown([vt.Lobe(c, r) for c, r in lobes])
    clump_crown = None
    if clump_r:
        clump_crown = vt.clumped(crown, rng, clumps, clump_r)
        attractors = clump_crown.sample(rng, n_attr, shell=0.3)
    else:
        attractors = crown.sample(rng, n_attr, shell=0.5)
    # Each stem colonizes the attractors nearest to its top.
    tops = [s.pts[-1] for s in stems]
    shares = [[] for _ in stems]
    for a in attractors:
        j = min(range(len(stems)), key=lambda i: (a - tops[i]).length / stems[i].share)
        shares[j].append(a)
    skeletons = []
    all_order = []
    for si, s in enumerate(stems):
        init = vt.scaffold(s.pts, s.limbs)
        keep = len(init)
        nodes = vt.grow(None, shares[si], step, influence, kill, tropism=Vector((0, 0, tropism)),
                        init_nodes=init)
        vt.wiggle(nodes, wiggle_amp, 0.35, seed=seed + si, keep=keep)
        order = vt.finish(nodes, s.radius, 0.012)
        skeletons.append((s, nodes, order))
        all_order += order
    height = height or max(n.p.z for n in all_order)
    reach = max(Vector((n.p.x, n.p.y)).length for n in all_order)

    far_atlas = sprays.get("far_atlas") if sprays else None

    def build(far):
        # The far LOD can swap its leaves for painted far-crown masses (one extra slot, "leaves_far").
        g = vc.Geo(["bark"] + (["leaves_far"] if far and far_atlas else leaf_mats))
        r = random.Random(seed * 7 + (1 if far else 0))
        for s, nodes, order in skeletons:
            fl = s.flare if s.flare is not None else flare
            if far:
                mr = far_min_radius or max(min_radius * 3.0, 0.09)
                vt.build_bark(g, nodes, 0, height, reach, mr, crown, bark_tile=bark_tile, flare=fl * 0.6,
                              rng=r, step_scale=2.2, lobes=0 if fl <= 0 else lobes_n,
                              sides_for=lambda rr: 6 if rr > 0.45 else 5 if rr > 0.22 else 4 if rr > 0.1 else 3)
            else:
                vt.build_bark(g, nodes, 0, height, reach, min_radius, crown, bark_tile=bark_tile, flare=fl,
                              rng=r, ridges=ridges, lobes=lobes_n, sides_for=bark_sides)
                if s.roots:
                    vt.build_roots(g, 0, s.radius, s.roots, r, reach=root_reach, bark_tile=bark_tile,
                                   base_z=0.0, centre=Vector((s.pts[0].x, s.pts[0].y, 0)))
        wood = g.tri_count()
        mats = list(range(1, 1 + len(leaf_mats)))
        if sprays:
            sp = dict(sprays)
            atl = sp.pop("atlases")
            far_k = sp.pop("far_k", 6)
            sp.pop("far_atlas", None)
            if far and far_atlas:
                fc = far_cards or max(40, n_cards // 8)
                fs = (card_size[0] * far_size * 1.1, card_size[1] * far_size * 1.1)
                vt.build_sprays(g, all_order, crown, [1], fc, fs, height, reach, r, [far_atlas],
                                twig_tips=twig_tips + 4, ao_floor=ao_floor,
                                crown_normal_mix=min(0.8, crown_normal_mix + 0.25), clump_crown=clump_crown)
            elif far:
                # Far LOD: a sixth of the sprays at about twice the size, on the same clumps, so the
                # crown keeps its masses and silhouette while leaves merge into bigger shapes.
                fc = far_cards or max(40, n_cards // far_k)
                fs = (card_size[0] * far_size, card_size[1] * far_size)
                vt.build_sprays(g, all_order, crown, mats, fc, fs, height, reach, r, atl,
                                twig_tips=twig_tips + 3, mat_weights=mat_weights, ao_floor=ao_floor,
                                crown_normal_mix=min(0.8, crown_normal_mix + far_normal_add), clump_crown=clump_crown,
                                **{**sp, "droop": sp.get("droop", 0.18) * far_droop})
            else:
                vt.build_sprays(g, all_order, crown, mats, n_cards, card_size, height, reach, r, atl,
                                twig_tips=twig_tips, mat_weights=mat_weights, ao_floor=ao_floor,
                                crown_normal_mix=crown_normal_mix, clump_crown=clump_crown, **sp)
        elif far:
            fc = far_cards or max(40, n_cards // 7)
            fs = (card_size[0] * far_size, card_size[1] * far_size)
            vt.build_crown(g, all_order, crown, mats, fc, fs, height, reach, r, twig_tips=twig_tips + 3,
                           mat_weights=mat_weights, ao_floor=ao_floor, clumps=clumps,
                           crown_normal_mix=min(0.8, crown_normal_mix + 0.2), clump_crown=clump_crown,
                           bulge=bulge)
        else:
            vt.build_crown(g, all_order, crown, mats, n_cards, card_size, height, reach, r,
                           twig_tips=twig_tips, mat_weights=mat_weights, ao_floor=ao_floor, clumps=clumps,
                           crown_normal_mix=crown_normal_mix, clump_crown=clump_crown, bulge=bulge)
        if hang:
            hc, hw = hang["count"], hang["width"]
            if far:
                hc, hw = max(16, hc // 5), hw * 1.9
            hanging(g, all_order, crown, hang.get("mat", 1), r, hc, hw, height, reach,
                    ground=hang.get("ground", 0.9), length_frac=hang.get("length", (0.45, 0.92)),
                    segs=2 if far else hang.get("segs", 4), atlas=hang.get("atlas"))
        return g, wood

    for far in (False, True):
        geo, wood = build(far)
        name = asset_id + ("_far" if far else "")
        print(f"{name}: wood {wood} tris, total {geo.tri_count()} tris")
        ob = vc.to_object(geo, "mesh")
        vc.export(ob, "bloom", name)
        for o in list(vc.bpy.data.objects):
            vc.bpy.data.objects.remove(o)


def broadleaf(asset_id, seed, height, crown_base, lobes, base_radius, roots=6, lean=0.2, **kw):
    rng = random.Random(seed + 1000)
    trunk = trunk_line(rng, crown_base, lean=lean)
    tree(asset_id, seed, [Stem(trunk, base_radius, roots=roots)], lobes, height=height, **kw)


def bloom_oak():
    # Broad, full, irregular crown of distinct clumps over a stout trunk that forks low, ~12 m.
    rng = random.Random(311)
    trunk = trunk_line(rng, 3.0, lean=0.25)
    top = trunk[-1]
    limbs = [(len(trunk) - 1, limb(top, Vector((math.cos(a), math.sin(a), 0)), L, rise, curl=0.15))
             for a, L, rise in ((0.4, 2.6, 2.4), (2.5, 2.3, 2.0), (4.4, 2.2, 2.6))]
    tree("bloom_oak", 11, [Stem(trunk, 0.46, limbs=limbs, roots=6)],
         [((0, 0, 7.4), (5.2, 4.8, 3.4)), ((2.2, 1.4, 8.6), (3.0, 3.0, 2.4)),
          ((-2.6, -0.6, 6.6), (2.8, 3.0, 2.3)), ((0.4, -2.6, 7.8), (2.8, 2.6, 2.5)),
          ((-0.8, 2.4, 6.2), (2.4, 2.2, 1.8))],
         n_attr=1500, n_cards=660, card_size=(1.5, 2.1), leaf_mats=["leaves"], height=11.5,
         clumps=24, clump_r=(1.3, 2.2), ridges=0.05, root_reach=(2.4, 3.6),
         sprays=sprays_if("leaf_oak7", up_bias=0.3, facing_up=0.55, droop=0.16, far_atlas="leaf_far7"))


def bloom_beech():
    # Younger, taller oval crown with fresh light leaves, ~9 m, smooth grey trunk.
    broadleaf(
        "bloom_beech", seed=23, height=8.6, crown_base=2.2,
        lobes=[((0, 0, 5.5), (3.1, 3.0, 3.2)), ((0.7, 0.5, 7.0), (2.2, 2.1, 1.7)),
               ((-0.9, -0.7, 4.4), (2.5, 2.4, 1.9))],
        base_radius=0.27, roots=5, n_attr=1100, n_cards=520, card_size=(1.15, 1.65),
        leaf_mats=["leaves"], step=0.28, influence=2.2, kill=0.45, flare=0.45, min_radius=0.035,
        clumps=15, clump_r=(1.1, 1.7), root_reach=(2.0, 3.0),
        sprays=sprays_if("leaf_birch7", up_bias=0.35, facing_up=0.5, droop=0.2, far_atlas="leaf_far7"))


def bloom_blossom():
    # Low spreading fruit tree in blossom, ~6.5 m: short trunk, wide umbrella crown.
    broadleaf(
        "bloom_blossom", seed=5, height=6.4, crown_base=1.5,
        lobes=[((0, 0, 4.2), (3.4, 3.3, 2.2)), ((1.6, 1.1, 4.9), (2.0, 2.0, 1.6)),
               ((-1.8, -0.5, 3.9), (2.0, 2.2, 1.7)), ((0.2, -1.9, 4.6), (1.9, 1.7, 1.6)),
               ((-0.4, 0.6, 5.6), (1.8, 1.8, 1.2))],
        base_radius=0.24, roots=4, n_attr=1300, n_cards=900, card_size=(0.76, 1.08),  # (M8 world: from 880, 0.6 x 0.88: a full crown, no dark branches through it)
        leaf_mats=["blossom", "leaves"], mat_weights=[0.66, 0.34], step=0.24, influence=2.0,
        kill=0.42, tropism=0.08, flare=0.5, min_radius=0.04, wiggle_amp=0.3, ao_floor=0.45,
        clumps=16, crown_normal_mix=0.3, clump_r=(0.9, 1.5), root_reach=(1.8, 2.6),
        far_size=1.55,  # (wave 2b: at 1.7 the far crown stood about a fifth wider than the near one at 180 m, where the near's small sprays thin out at the low mips: the pinker, fuller pop at 170-190 m. Matching the near's normals and droop changed nothing visible; 1.45 went sparse)
        # (vegetation rollout, wave 2: at 2.1 the far crown covered 25% more than the near one from the game camera and was 8% lighter: a pop at the hand-over)
        sprays=sprays_if("leaf_blossom7", "leaf_birch7", up_bias=0.3, facing_up=0.6, droop=0.12))


def bloom_oak_giant():
    # The landmark: an ancient oak, ~19 m tall and ~26 m across. A short, massive, buttressed trunk
    # splits into five great limbs that reach out almost level before turning up; the crown is a
    # broad dome of separate cloud-like clumps with sky between them. Huge surface roots.
    rng = random.Random(77)
    trunk = trunk_line(rng, 4.6, lean=0.35, bend=0.3, step=0.45)
    top = trunk[-1]
    limbs = []
    for k, (a, L, rise, at) in enumerate(((0.3, 8.0, 4.5, -1), (1.6, 7.0, 5.5, -1), (2.9, 8.5, 3.8, -2),
                                         (4.2, 7.5, 5.0, -1), (5.3, 6.5, 6.5, -1))):
        start = trunk[at]
        limbs.append((len(trunk) + at if at < 0 else at,
                      limb(start, Vector((math.cos(a), math.sin(a), 0)), L, rise, curl=rng.uniform(-0.2, 0.2),
                           step=0.7)))
    lobes = [((0, 0, 12.5), (11.5, 11.0, 5.0)), ((5.5, 3.0, 14.0), (5.5, 5.0, 4.0)),
             ((-6.0, 2.5, 12.0), (5.5, 5.5, 3.6)), ((-2.0, -6.0, 12.8), (5.5, 5.0, 4.0)),
             ((4.0, -5.0, 11.5), (5.0, 4.8, 3.4)), ((0.5, 1.5, 16.0), (5.0, 5.0, 3.0))]
    tree("bloom_oak_giant", 79, [Stem(trunk, 1.05, limbs=limbs, roots=8, flare=0.9)], lobes,
         n_attr=3600, n_cards=1800, card_size=(1.7, 2.5), leaf_mats=["leaves"], height=19.0,
         step=0.45, influence=3.4, kill=0.8, tropism=0.12, min_radius=0.085, clumps=46,
         bark_sides=lambda r: 14 if r > 0.6 else 10 if r > 0.3 else 7 if r > 0.16 else 5 if r > 0.1 else 4,
         clump_r=(1.8, 3.0), wiggle_amp=0.35, ridges=0.08, root_reach=(2.6, 4.2), far_cards=300,
         far_size=2.0, lobes_n=7, ao_floor=0.2,
         sprays=sprays_if("leaf_oak7", up_bias=0.25, facing_up=0.6, droop=0.16, far_atlas="leaf_far7"))


def bloom_willow():
    # Weeping willow by the water: a leaning trunk forking into arching limbs, a rounded dome and
    # curtains of hanging branchlets that sway in the wind, ~9 m.
    rng = random.Random(91)
    trunk = trunk_line(rng, 2.4, lean=0.55, bend=0.2)
    top = trunk[-1]
    limbs = [(len(trunk) - 1, limb(top, Vector((math.cos(a), math.sin(a), 0)), L, rise, curl=0.2))
             for a, L, rise in ((0.2, 2.6, 4.2), (2.3, 2.2, 4.6), (4.3, 2.8, 3.8))]
    tree("bloom_willow", 93, [Stem(trunk, 0.36, limbs=limbs, roots=5)],
         [((0, 0, 7.0), (4.6, 4.4, 2.6)), ((1.2, 0.6, 8.2), (2.6, 2.6, 1.6)),
          ((-1.6, -1.0, 6.6), (2.6, 2.6, 1.8))],
         n_attr=1000, n_cards=420, card_size=(1.2, 1.7), leaf_mats=["leaves"], height=9.2, min_radius=0.065,  # (M8 world: no stubs above the crown: the thin wood ends inside it)
         step=0.32, influence=2.4, kill=0.5, tropism=0.25, clumps=14, clump_r=(1.2, 1.9),
         ridges=0.07, root_reach=(2.0, 3.2), wiggle_amp=0.25, bulge=0.3,
         hang={"count": 400, "width": 0.85, "ground": 0.5, "length": (0.35, 0.97), "segs": 4,
               "atlas": "leaf_willow7" if sprays_if("leaf_willow7") else None},
         far_cards=50, sprays=sprays_if("leaf_willow7", hang=True, facing_up=0.2, droop=0.0, fold=0.08))
    # (M7: the dome keeps its cards in the willow texture; hanging() maps quadrants once leaf_willow7 exists)


def bloom_olive():
    # Gnarled hill tree: three twisting stems out of one swollen base, a low, wide, broken crown of
    # silvery leaves, ~6 m tall and ~8 m across.
    rng = random.Random(131)
    stems = []
    for k, (a, top, lean, r) in enumerate(((0.3, 2.2, 0.9, 0.22), (2.4, 2.6, 0.7, 0.2), (4.4, 1.9, 1.0, 0.18))):
        d = Vector((math.cos(a), math.sin(a), 0))
        pts = trunk_line(rng, top, lean=lean, bend=0.35, origin=(d.x * 0.22, d.y * 0.22), lean_dir=d,
                         twist=0.55, step=0.3)
        stems.append(Stem(pts, r, roots=3, flare=0.7))
    tree("bloom_olive", 133, stems,
         [((0.5, 0.4, 4.2), (4.0, 3.6, 1.7)), ((-2.6, -0.8, 3.6), (2.2, 2.4, 1.4)),
          ((1.8, -2.4, 3.9), (2.0, 1.9, 1.3)), ((2.6, 1.9, 4.6), (1.8, 1.8, 1.1))],
         n_attr=900, n_cards=800, card_size=(1.05, 1.5), leaf_mats=["leaves"], height=5.8,
         step=0.26, influence=1.9, kill=0.42, tropism=0.05, min_radius=0.03, clumps=26,
         clump_r=(1.1, 1.7), wiggle_amp=0.45, ridges=0.14, root_reach=(1.6, 2.6), ao_floor=0.42,
         lobes_n=4, far_cards=80, sprays=sprays_if("leaf_olive7", up_bias=0.25, facing_up=0.6, droop=0.1))


def bloom_birch():
    # A clump of three white birches of different heights, airy small crowns high up, ~12 m.
    rng = random.Random(151)
    stems = []
    lobes = []
    for k, (a, top, r, lean) in enumerate(((0.5, 5.5, 0.17, 0.5), (2.6, 4.6, 0.14, 0.7), (4.6, 3.6, 0.12, 0.8))):
        d = Vector((math.cos(a), math.sin(a), 0))
        pts = trunk_line(rng, top, lean=lean, bend=0.15, origin=(d.x * 0.35, d.y * 0.35), lean_dir=d)
        stems.append(Stem(pts, r, roots=3, flare=0.35, share=1.0 + 0.3 * (2 - k)))
        c = pts[-1] + d * 0.6
        h = [12.0, 10.0, 8.2][k]
        lobes.append(((c.x, c.y, (top + h) * 0.5 + 0.4), (1.9 - 0.2 * k, 1.8 - 0.2 * k, (h - top) * 0.55)))
    tree("bloom_birch", 153, stems, lobes, n_attr=900, n_cards=480, card_size=(0.9, 1.3),
         leaf_mats=["leaves"], height=12.0, step=0.28, influence=1.9, kill=0.42, tropism=0.35,
         min_radius=0.025, clumps=20, clump_r=(0.85, 1.3), wiggle_amp=0.2, root_reach=(1.4, 2.2),
         ao_floor=0.45, far_cards=70, flare=0.35, crown_normal_mix=0.55,
         sprays=sprays_if("leaf_birch7", up_bias=0.2, facing_up=0.45, droop=0.3))


def conifer(asset_id, seed, height, profile, n_cards, card_size, base_radius, branch_every,
            branch_len_scale=1.0, branch_up=0.55, droop=0.25, ao_floor=0.3, far=False, atlas=None,
            sweep=0.3, droop_card=0.12):
    """Trunk with whorls of short branches; leaf cards along the branches. profile(t) -> crown
    radius at height fraction t. `far`: the far LOD (few large cards, no branch tubes)."""
    rng = random.Random(seed)
    geo = vc.Geo(["bark", "leaves"])
    info = vt.atlas_info(atlas) if atlas else None
    # trunk
    n = int(height / (1.5 if far else 0.5))
    pts, radii = [], []
    for i in range(n + 1):
        t = i / n
        z = vc.lerp(-0.4, height * 0.97, t)
        pts.append(Vector((math.sin(t * 2.0 + seed) * 0.06, math.cos(t * 1.7 + seed) * 0.06, z)))
        radii.append(base_radius * (1 - t) ** 1.1 + 0.015)
    radii[0] *= 1.4
    radii[1] *= 1.15 if not far else 1.0

    def tcol(i, t):
        z = pts[i].z
        return (min(1.0, max(z, 0) / height) ** 1.5, 0.0, vc.lerp(0.25, 0.8, t), 0.0)
    vc.tube(geo, pts, radii, 4 if far else 7, 0, tcol, uv_scale_v=0.7, u_tiles=2, cap_end=True)
    if not far:
        vt.build_roots(geo, 0, base_radius, 4, rng, reach=(1.6, 2.4), thick=(0.3, 0.42), rise=0.15,
                       bark_tile=0.7)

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
            if length > 0.6 and not far:
                ph = rng.random()
                vc.tube(geo, bp, br, 3, 0, lambda i, tt, bp=bp, ph=ph: (bend(bp[i]), ph, 0.5, 0.0),
                        uv_scale_v=0.7)
        z += branch_every * rng.uniform(0.7, 1.3)
        k += 1
    wood = geo.tri_count()

    def axis_normal(p):
        t = min(max(p.z, 0) / height, 1.0)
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
            nrm = (out * 0.7 + vc.rand_unit(rng) * 0.5 + Vector((0, 0, 0.35))).normalized()
            size = rng.uniform(*card_size) * vc.lerp(0.75, 1.0, min(1.0, length))
            phase = rng.random()

            def col(q, edge, phase=phase):
                rq = Vector((q.x, q.y)).length / max(profile(min(max(q.z, 0) / height, 1.0)), 0.05)
                ao = vc.lerp(ao_floor, 1.0, vc.smoothstep(0.15, 1.0, rq))
                ao *= vc.lerp(0.75, 1.0, min(1.0, max(q.z, 0) / height * 1.5))
                return (min(1.0, bend(q) + 0.06 * edge), phase, ao, edge)

            def nrm_fn(q, cn):
                return (axis_normal(q) * 0.8 + cn * 0.2).normalized()
            if atlas:
                # M7: a scale-leaf spray from the branch, reaching out and up, facing out and up.
                bd = (bp[-1] - bp[0]).normalized()
                d = (bd + out * 0.4 + Vector((0, 0, sweep)) + vc.rand_unit(rng) * 0.35).normalized()
                f = (out * 0.6 + Vector((0, 0, 0.7)) + vc.rand_unit(rng) * 0.25)
                f = (f - d * f.dot(d)).normalized()
                q = rng.randrange(4)
                vt.spray_card(geo, p - d * size * 0.15, d, f, size * 1.15, size * 0.95, 1, q,
                              info["stalk"][q], rng.random() < 0.5, col, nrm_fn, droop=droop_card,
                              fold=0.14)
            else:
                vt.card(geo, p, nrm, size, 1, rng, col, bulge=0.15, nrm_fn=nrm_fn)
    name = asset_id + ("_far" if far else "")
    print(f"{name}: wood {wood} tris, total {geo.tri_count()} tris")
    ob = vc.to_object(geo, "mesh")
    vc.export(ob, "bloom", name)
    for o in list(vc.bpy.data.objects):
        vc.bpy.data.objects.remove(o)


def cypress_profile(t):
    return 0.82 * min(1.0, 0.55 + 0.45 * t / 0.3) * (1 - max(0.0, (t - 0.3) / 0.7) ** 1.6) + 0.07


def thuja_profile(t):
    return 2.1 * (1 - t) ** 1.05 * min(1.0, (t + 0.08) / 0.2)


def bloom_cypress():
    # Italian cypress: a tall dark flame, ~11 m tall and under 2 m wide. (M7: scale-leaf sprays that
    # sweep up along the column.)
    at = "leaf_conifer7" if sprays_if("leaf_conifer7") else None
    conifer("bloom_cypress", seed=3, height=11.0, profile=cypress_profile, n_cards=700,
            card_size=(0.8, 1.1), base_radius=0.22, branch_every=0.16, branch_len_scale=0.9,
            branch_up=0.9, droop=0.1, atlas=at, sweep=1.1, droop_card=0.05)
    conifer("bloom_cypress", seed=3, height=11.0, profile=cypress_profile, n_cards=110,
            card_size=(1.25, 1.7), base_radius=0.22, branch_every=0.5, branch_len_scale=0.8,  # (wave 2: was 1.6 x 2.1: 14% more cover than the near column from the game camera, now level)
            branch_up=0.9, droop=0.1, far=True, atlas=at, sweep=1.1, droop_card=0.03)


def bloom_thuja():
    # Slender conical thuja / juniper, ~8 m, sweeping branches that droop at the tips.
    at = "leaf_conifer7" if sprays_if("leaf_conifer7") else None
    conifer("bloom_thuja", seed=9, height=8.2, profile=thuja_profile, n_cards=640,
            card_size=(0.9, 1.25), base_radius=0.2, branch_every=0.2, branch_len_scale=1.0,
            branch_up=0.4, droop=0.35, atlas=at, sweep=0.15, droop_card=0.2)
    conifer("bloom_thuja", seed=9, height=8.2, profile=thuja_profile, n_cards=100,
            card_size=(1.5, 2.0), base_radius=0.2, branch_every=0.55, branch_len_scale=0.85,  # (wave 2: was 1.8 x 2.4: 11% more cover than the near cone from the game camera, now level)
            branch_up=0.4, droop=0.35, far=True, atlas=at, sweep=0.15, droop_card=0.1)


BUILDERS = {
    # (premium vegetation: bloom_oak comes from bloom_premium.py now. Listed here, a full build would overwrite it with the old mesh.)
    "bloom_beech": bloom_beech,
    "bloom_blossom": bloom_blossom,
    "bloom_cypress": bloom_cypress,
    "bloom_thuja": bloom_thuja,
    "bloom_oak_giant": bloom_oak_giant,
    "bloom_willow": bloom_willow,
    "bloom_olive": bloom_olive,
    "bloom_birch": bloom_birch,
}

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name in argv or BUILDERS:
        vc.reset()  # fresh data per asset, so names (and files) don't depend on build order
        BUILDERS[name]()
