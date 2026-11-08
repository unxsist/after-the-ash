"""Bloom bushes and ground cover (grass, flowers, ferns).

blender -b --python art/blender/bloom_small.py [-- id ...]
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(__file__))
from mathutils import Vector  # noqa: E402

import veg_common as vc  # noqa: E402
import veg_tree as vt  # noqa: E402


def done(geo, asset_id):
    print(f"{asset_id}: {geo.tri_count()} tris")
    ob = vc.to_object(geo, "mesh")
    vc.export(ob, "bloom", asset_id)
    for o in list(vc.bpy.data.objects):
        vc.bpy.data.objects.remove(o)


def bush(asset_id, seed, lobes, n_cards, card_size, leaf_mats, mat_weights=None, stems=4, atlases=None, fan=0, fan_len=0.55, base_r=0.06, far=None):
    """atlases (M7 nature): one spray atlas per leaf material; the crown is then built from spray cards.
    fan (vegetation rollout, wave 2): that many stems leave the ground in a vase before the crown grows from them (broom); 0 = one stem, as before.
    far (wave 2b): a far LOD of the same shrub, (min wood radius, card count, card scale): the main switches as 3-sided
    tubes, fewer and bigger spray cards; exported as <id>_far."""
    rng = random.Random(seed)
    crown = vt.Crown([vt.Lobe(c, r) for c, r in lobes])
    height = max(l.c.z + l.r.z for l in crown.lobes)
    attractors = crown.sample(rng, 500, shell=0.4)
    # a few stems fanning out from the ground
    trunk = [Vector((0, 0, -0.15)), Vector((0, 0, 0.05))]
    init = None
    if fan:
        limbs = []
        for k in range(fan):
            a = k / fan * math.tau + rng.uniform(-0.35, 0.35)
            d = Vector((math.cos(a) * 0.5, math.sin(a) * 0.5, 1.0)).normalized()
            L = fan_len * rng.uniform(0.8, 1.2)
            foot = Vector((math.cos(a) * 0.1, math.sin(a) * 0.1, 0.0))  # (each switch from its own spot: a clump, not one trunk)
            limbs.append((0, [foot + d * (L * j / 3) for j in range(1, 4)]))
        init = vt.scaffold(trunk, limbs)
    nodes = vt.grow(trunk, attractors, 0.12, 0.9, 0.2, tropism=Vector((0, 0, 0.1)), init_nodes=init)
    vt.wiggle(nodes, 0.05, 1.2, seed=seed, keep=2)
    order = vt.finish(nodes, base_r, 0.008)
    reach = max(Vector((n.p.x, n.p.y)).length for n in nodes)
    geo = vc.Geo(["bark"] + leaf_mats)
    if far:
        n_cards = far[1]
        card_size = (card_size[0] * far[2], card_size[1] * far[2])
        asset_id += "_far"
    vt.build_bark(geo, nodes, 0, height * 1.6, reach * 1.6, far[0] if far else 0.016, crown, bark_tile=0.4, flare=0.2,
                  rng=rng, sides_for=(lambda r: 3) if far else (lambda r: 4 if r > 0.03 else 3), ao_floor=0.3)
    mats = list(range(1, 1 + len(leaf_mats)))
    for a in atlases or []:
        vt.atlas_info(a)
    if atlases and all(a in vt._ATLAS for a in atlases):
        vt.build_sprays(geo, order, crown, mats, n_cards, card_size, height * 1.6, reach * 1.6, rng,
                        atlases, twig_tips=4, mat_weights=mat_weights, ao_floor=0.3, up_bias=0.45,
                        facing_up=0.5, droop=0.15, crown_normal_mix=0.6, max_rise=0.7)
    else:
        vt.build_crown(geo, order, crown, mats, n_cards, card_size, height * 1.6, reach * 1.6, rng,
                       twig_tips=4, clumps=10, mat_weights=mat_weights, bulge=0.15, ao_floor=0.3,
                       shell_bias=0.5)
    done(geo, asset_id)


def bloom_bush_round():
    bush("bloom_bush_round", 31,
         [((0, 0, 0.85), (1.05, 1.0, 0.8)), ((0.35, 0.3, 1.25), (0.6, 0.6, 0.45)),
          ((-0.45, -0.2, 0.7), (0.65, 0.7, 0.55))],
         n_cards=230, card_size=(0.55, 0.8), leaf_mats=["leaves"], atlases=["leaf_bush7"])


def bloom_bush_wide():
    # Low spreading flowering shrub (wild rose / hawthorn feel).
    bush("bloom_bush_wide", 37,
         [((0, 0, 0.6), (1.6, 1.4, 0.55)), ((0.7, 0.4, 0.8), (0.8, 0.8, 0.4)),
          ((-0.8, -0.3, 0.55), (0.8, 0.9, 0.45))],
         n_cards=250, card_size=(0.5, 0.75), leaf_mats=["leaves", "blossom"],
         mat_weights=[0.72, 0.28], atlases=["leaf_bush7", "leaf_blossom7"])


def tuft(geo, rng, n_cards, height, width, tilt, mat, segs=3, normal_up=0.85, spread=0.12,
         ao_floor=0.55):
    """Vertical side-view cards around the centre, leaning outward and bending at the top."""
    base_ang = rng.uniform(0, math.pi)
    for c in range(n_cards):
        ang = base_ang + c * math.pi / n_cards + rng.uniform(-0.25, 0.25)
        d = Vector((math.cos(ang), math.sin(ang), 0))
        side = Vector((-d.y, d.x, 0))
        lean = rng.uniform(-tilt, tilt)
        h = height * rng.uniform(0.8, 1.1)
        w = width * rng.uniform(0.85, 1.1)
        off = Vector((rng.uniform(-spread, spread), rng.uniform(-spread, spread), 0))
        phase = rng.random()
        fn = side.cross(Vector((0, 0, 1)))
        rows = []
        for s in range(segs + 1):
            t = s / segs
            z = h * t
            push = side.cross(Vector((0, 0, 1))) * (math.sin(lean) * z) * (0.6 + 0.4 * t)
            row = []
            for e in (-1, 1):
                p = off + d * 0 + side * (e * w * 0.5 * (1 + 0.15 * t)) + push + Vector((0, 0, z))
                p.z -= 0.08 * (1 - t)
                nrm = (Vector((0, 0, 1)) * normal_up + fn * (1 - normal_up) * (1 if lean >= 0 else -1))
                col = (t ** 1.5, phase, vc.lerp(ao_floor, 1.0, t ** 0.7), t)
                row.append(geo.vert(p, nrm, ((e * 0.5 + 0.5), t), col))  # Blender UV: v=0 is the image bottom
            rows.append(row)
        for s in range(segs):
            geo.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), mat)


def bloom_grass():
    rng = random.Random(41)
    geo = vc.Geo(["leaves"])
    tuft(geo, rng, 5, 0.58, 0.7, 0.35, 0, spread=0.18)
    tuft(geo, rng, 3, 0.4, 0.55, 0.6, 0, segs=2, spread=0.25)
    done(geo, "bloom_grass")


def bloom_flowers():
    rng = random.Random(43)
    geo = vc.Geo(["leaves"])
    tuft(geo, rng, 4, 0.6, 0.65, 0.3, 0)
    tuft(geo, rng, 2, 0.45, 0.5, 0.5, 0, segs=2)
    done(geo, "bloom_flowers")


def bloom_ferns():
    """Arching fronds radiating from a crown; the frond texture is a top-down view, stem along V."""
    rng = random.Random(47)
    geo = vc.Geo(["leaves"])
    n = 9
    for f in range(n):
        ang = f * 2 * math.pi / n + rng.uniform(-0.25, 0.25)
        d = Vector((math.cos(ang), math.sin(ang), 0))
        side = Vector((-d.y, d.x, 0))
        length = rng.uniform(0.75, 1.05)
        width = length * 0.62
        rise = rng.uniform(0.75, 1.0)   # initial steepness
        segs = 6
        phase = rng.random()
        roll = rng.uniform(-0.25, 0.25)
        pts = []
        for s in range(segs + 1):
            t = s / segs
            # arc: up steeply, then over and down
            a = math.radians(vc.lerp(78 * rise + 6, -30, t ** 1.6))
            if s == 0:
                p = Vector((0, 0, 0.02)) + d * 0.04
            else:
                p = pts[-1][0] + (d * math.cos(a) + Vector((0, 0, math.sin(a)))) * (length / segs)
            pts.append((p, a))
        rows = []
        for s, (p, a) in enumerate(pts):
            t = s / segs
            ta = math.radians(vc.lerp(78 * rise + 6, -30, t ** 1.6))
            tangent = d * math.cos(ta) + Vector((0, 0, math.sin(ta)))
            sd = vc.rot_about(side, tangent, roll)
            nrm = tangent.cross(sd).normalized()
            if nrm.z < 0:
                nrm = -nrm
            nrm = (nrm * 0.45 + Vector((0, 0, 1)) * 0.55).normalized()
            w = width * 0.5 * (0.35 + 0.65 * math.sin(math.pi * min(1.0, t * 1.15 + 0.05)))
            row = []
            for e in (-1, 1):
                q = p + sd * (e * w) - Vector((0, 0, 0.04 * abs(e) * t))
                col = (t ** 1.3, phase, vc.lerp(0.35, 1.0, min(1.0, t * 1.6)), t)
                row.append(geo.vert(q, nrm, (e * 0.5 + 0.5, t), col))
            rows.append(row)
        for s in range(segs):
            geo.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), 0)
    done(geo, "bloom_ferns")


def clump(geo, rng, parts, mat):
    """Several tufts side by side: parts = [(offset_x, offset_y, n_cards, height, width, tilt), ...]."""
    for ox, oy, n, h, w, tilt in parts:
        sub = vc.Geo(["leaves"])
        tuft(sub, rng, n, h, w, tilt, 0, spread=0.12)
        for i, co in enumerate(sub.co):
            sub.co[i] = co + Vector((ox, oy, 0))
        geo.extend(sub, {0: mat})


def bloom_reeds():
    # Reeds and cattails at the water's edge: a few tufts of tall cards, ~1.8 m.
    rng = random.Random(53)
    geo = vc.Geo(["leaves"])
    clump(geo, rng, [(0.0, 0.0, 6, 1.8, 1.25, 0.15), (0.55, 0.35, 4, 1.45, 1.0, 0.2),
                     (-0.45, 0.4, 4, 1.25, 0.9, 0.25), (0.1, -0.55, 3, 1.05, 0.85, 0.3)], 0)
    done(geo, "bloom_reeds")


def bloom_tallgrass():
    # Tall seeding grass: one generous tuft and two smaller ones, ~1 m.
    rng = random.Random(59)
    geo = vc.Geo(["leaves"])
    clump(geo, rng, [(0.0, 0.0, 5, 1.0, 1.0, 0.35), (0.4, 0.3, 3, 0.8, 0.8, 0.45),
                     (-0.35, -0.25, 3, 0.7, 0.75, 0.5)], 0)
    done(geo, "bloom_tallgrass")


def bloom_wildflowers():
    # A drift of colourful wildflowers, ~0.7 m.
    rng = random.Random(61)
    geo = vc.Geo(["leaves"])
    clump(geo, rng, [(0.0, 0.0, 2, 0.72, 0.85, 0.3), (0.45, 0.25, 2, 0.6, 0.7, 0.35),  # (rollout: fewer cards, the new atlas's heads are big; 13 cards read as confetti)
                     (-0.4, 0.3, 2, 0.55, 0.65, 0.4), (0.05, -0.45, 2, 0.62, 0.7, 0.35)], 0)
    done(geo, "bloom_wildflowers")


def bloom_broom(far=None):
    # Golden flowering broom: a loose rounded shrub of thin switches, ~1.7 m.
    # A loose vase of upright switches, open in the middle, flowering toward the tips.
    bush("bloom_broom", 67,
         [((0.45, 0.1, 1.25), (0.5, 0.45, 0.6)), ((-0.3, 0.4, 1.15), (0.45, 0.5, 0.55)),
          ((-0.2, -0.45, 1.3), (0.5, 0.45, 0.6)), ((0.1, 0.0, 1.75), (0.55, 0.55, 0.3))],
         n_cards=170, card_size=(0.45, 0.7), leaf_mats=["leaves"], atlases=["broom7"],
         fan=7, fan_len=0.7, base_r=0.065, far=far)  # (wave 2: seven switches from the ground; one stem made it a small tree)


def bloom_broom_far():
    # Wave 2b (decision 8): the broom showed its 1593 triangles to 117 m. Scatter hands over to this at 55 m.
    bloom_broom(far=(0.03, 70, 1.3))


def bloom_moss():
    """Moss cushions: a few lumpy, overlapping low domes (rock.gdshader with full moss)."""
    rng = random.Random(71)
    geo = vc.Geo(["moss"])
    for k, (cx, cy, r, h) in enumerate(((0.0, 0.0, 0.42, 0.24), (0.38, 0.2, 0.28, 0.17),
                                         (-0.3, 0.28, 0.25, 0.15), (0.1, -0.36, 0.22, 0.13))):
        rows, segs = 5, 12
        ring_ids = []
        off = Vector((k * 3.1, k * 1.7, 0.0))
        for i in range(rows + 1):
            t = i / rows  # 0 = top, 1 = rim (below ground)
            ring = []
            for j in range(segs):
                a = math.tau * j / segs
                d = Vector((math.cos(a), math.sin(a), 0))
                bump = 1.0 + 0.18 * vc.noise.noise(d * 2.0 + off + Vector((0, 0, t * 2)))
                rr = r * math.sin(t * math.pi * 0.5) * 1.1 * bump
                z = h * math.cos(t * math.pi * 0.5) * (1.0 + 0.1 * vc.noise.noise(d * 3 + off)) - 0.05 * t
                p = Vector((cx, cy, 0)) + d * rr + Vector((0, 0, z))
                nrm = Vector((d.x * math.sin(t * 1.57) / r, d.y * math.sin(t * 1.57) / r,
                              math.cos(t * 1.57) / h))
                ao = vc.lerp(1.0, 0.45, t ** 1.5)
                ring.append(geo.vert(p, nrm, (p.x, p.y), (0.0, 0.0, ao, 0.5)))
                if i == 0:
                    break
            ring_ids.append(ring)
        top = ring_ids[0][0]
        for j in range(segs):
            geo.face((top, ring_ids[1][j], ring_ids[1][(j + 1) % segs]))
        for i in range(1, rows):
            for j in range(segs):
                j2 = (j + 1) % segs
                geo.face((ring_ids[i][j], ring_ids[i + 1][j], ring_ids[i + 1][j2], ring_ids[i][j2]))
    done(geo, "bloom_moss")


def grass_blades(asset_id, seed, n_blades, segs, height=(0.32, 0.62), hw0=(0.018, 0.028), radius=0.16):
    """M7 nature: the near grass field's clump (src/planet/grass_field.gd), real blade geometry, no alpha.
    Each blade is a tapered strip with its painted colour from one column of grass_blades7.png (16
    columns; UV.u stays inside the painted blade, UV.v runs up it). The grass shader lights blades with
    the ground's normal, so the mesh normal carries something else: each vertex's sideways direction
    from its blade's axis, and COLOR.a its half width (m x 10). With both, the shader widens distant
    blades to at least about a pixel instead of letting them alias into shimmer.
    COLOR: R = bend weight (0 at the root, 1 at the tip), G = phase per blade, B = AO, A = half width."""
    rng = random.Random(seed)
    geo = vc.Geo(["grass"])
    for b in range(n_blades):
        ang = rng.uniform(0, math.tau)
        r = radius * math.sqrt(rng.random())
        root = Vector((math.cos(ang) * r, math.sin(ang) * r, -0.03))
        out = Vector((math.cos(ang), math.sin(ang), 0)) if r > 0.02 else vc.rand_unit(rng) * Vector((1, 1, 0))
        out.normalize()
        lean = rng.uniform(0.15, 0.55)  # how far the tip leans out (fraction of the height)
        h = rng.uniform(*height)
        w = rng.uniform(*hw0)
        side = Vector((-out.y, out.x, 0))
        side = vc.rot_about(side, Vector((0, 0, 1)), rng.uniform(-0.6, 0.6))
        col = rng.randrange(16)
        phase = rng.random()
        rows = []
        for k in range(segs + 1):
            t = k / segs
            p = root + Vector((0, 0, h * t)) + out * (lean * h * t * t)
            hw = w * (1.0 - 0.88 * t ** 1.3)
            row = []
            for e in (-1, 1):
                q = p + side * (e * hw)
                u = (col + 0.5 + e * 0.27 * (hw / w)) / 16.0
                c = (t ** 1.5, phase, vc.lerp(0.45, 1.0, t ** 0.6), hw * 10.0)
                row.append(geo.vert(q, side * e, (u, t * 0.86), c))
            rows.append(row)
        for k in range(segs):
            geo.face((rows[k][0], rows[k][1], rows[k + 1][1], rows[k + 1][0]), 0)
    done(geo, asset_id)


def bloom_grass_blades():
    grass_blades("bloom_grass_blades", 81, 11, 3)


def bloom_grass_blades_far():
    # The outer rings: fewer, wider single-segment blades (each ring's spacing doubles).
    grass_blades("bloom_grass_blades_far", 83, 7, 1, hw0=(0.03, 0.045), radius=0.22)


BUILDERS = {
    "bloom_grass_blades": bloom_grass_blades,
    "bloom_grass_blades_far": bloom_grass_blades_far,
    "bloom_reeds": bloom_reeds,
    "bloom_tallgrass": bloom_tallgrass,
    "bloom_wildflowers": bloom_wildflowers,
    "bloom_broom": bloom_broom,
    "bloom_broom_far": bloom_broom_far,
    "bloom_moss": bloom_moss,
    # (premium vegetation: bloom_bush_round comes from bloom_premium.py now. Listed here, a full build would overwrite it with the old mesh.)
    "bloom_bush_wide": bloom_bush_wide,
    "bloom_grass": bloom_grass,
    "bloom_flowers": bloom_flowers,
    "bloom_ferns": bloom_ferns,
}

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name in argv or BUILDERS:
        vc.reset()  # fresh data per asset, so names (and files) don't depend on build order
        BUILDERS[name]()
