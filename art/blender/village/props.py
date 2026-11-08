"""Bloom village props: the fire ring and its benches, the shrine around the sacred tree, totems,
drying rack, woodpile and chopping block, the spring basin, willow fences and gate, crops and
clutter. Fronts face Blender +Y (Godot -Z).

blender -b --python art/blender/village/props.py [-- id ...]
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vk  # noqa: E402
import kit_hut  # noqa: E402  (premium buildings)
from vk import C, Matrix, Vector, lerp, smoothstep  # noqa: E402

import veg_tree as vt  # noqa: E402  (vk put art/blender on the path)

PAL = vk.PALETTE
RIBBON_TINTS = [PAL["cream"], PAL["ochre"], PAL["moss"], PAL["clay"], PAL["leaf"], PAL["gold"]]


def ring_points(n, r, z=0.0, jitter=0.0, rng=None, a0=0.0):
    out = []
    for k in range(n):
        a = a0 + 2 * math.pi * k / n + (rng.uniform(-jitter, jitter) if rng else 0)
        out.append((a, Vector((math.cos(a) * r, math.sin(a) * r, z))))
    return out


# ---------------------------------------------------------------- the fire

def fire_ring():
    rng = random.Random(5)
    kit = vk.Kit("fire_ring")
    g = kit.geo
    # M8 world: a hearth people built and use. Split fieldstones of many sizes, sooted on the inside, an uneven ring
    # (it was 13 equal smooth blobs); pale ash inside it; a stack of charred logs with embers only low down (every log
    # glowing along half its length read as orange stripes); a tidy stack of spare wood.
    for a, p in ring_points(17, 1.02, 0.0, 0.1, rng):
        s = rng.choice((0.15, 0.19, 0.24, 0.3)) * rng.uniform(0.92, 1.1)
        soot = rng.uniform(0.62, 0.86)
        vk.stone(g, p, (s * rng.uniform(1.0, 1.4), s * rng.uniform(0.8, 1.05), s * rng.uniform(0.62, 0.95)), rng, kit.m("stone"),
                 subdiv=2, lump=0.3, sink=s * 0.2, tint=(soot, soot * 0.96, soot * 0.9), half=True,
                 rot=Matrix.Rotation(a + rng.uniform(-0.5, 0.5), 3, "Z"))
    # pale ash out to the stones, charcoal and embers in the middle
    vk.lathe(g, [(0.96, -0.05), (0.8, 0.03), (0.56, 0.065), (0.42, 0.07)], 18, kit.m("daub"),
             lambda i, t, a: C((0.36, 0.4, 0.5), lerp(0.75, 0.5, t)), rfn=lambda i, a, p: 0.03 * vk.n3(p, 3.0, 2.0))
    vk.lathe(g, [(0.46, 0.06), (0.3, 0.09), (0.0, 0.1)], 14, kit.m("ember"),
             lambda i, t, a: C((1, 1, 1), 1.0), rfn=lambda i, a, p: 0.03 * vk.n3(p, 4.0, 1.0) if i < 2 else 0.0)
    # the log stack: thick logs laid log-cabin low down, thinner ones leaning in over them
    for z, a0 in ((0.14, 0.4), (0.27, 2.0)):
        for sgn in (1, -1):
            d = Vector((math.cos(a0), math.sin(a0), 0))
            o = Vector((-d.y, d.x, 0)) * 0.3 * sgn
            r = rng.uniform(0.07, 0.09)
            p0, p1 = o - d * rng.uniform(0.42, 0.56), o + d * rng.uniform(0.42, 0.56)
            vk.cylinder(g, p0 + Vector((0, 0, z)), p1 + Vector((0, 0, z)), r, r * 0.9, 6, kit.m("wood"),
                        col=lambda f, an: C((0.26, 0.21, 0.18), lerp(0.55, 0.85, 0.5 + 0.5 * math.sin(an))), cap0=True, cap1=True,
                        cap_mat=kit.m("ember"))
    n = 6
    for k in range(n):
        a = 2 * math.pi * k / n + rng.uniform(-0.25, 0.25)
        foot = Vector((math.cos(a) * rng.uniform(0.34, 0.5), math.sin(a) * rng.uniform(0.34, 0.5), 0.1))
        top = Vector((math.cos(a + 0.5) * 0.1, math.sin(a + 0.5) * 0.1, rng.uniform(0.62, 0.92)))
        mid = foot.lerp(top, 0.2)
        r = rng.uniform(0.042, 0.066)
        vk.cylinder(g, foot, mid, r, r * 0.95, 5, kit.m("ember"), cap0=True, cap1=False)
        vk.cylinder(g, mid, top, r * 0.95, r * 0.72, 5, kit.m("wood"),
                    col=lambda f, an: C((0.2, 0.17, 0.15), lerp(0.5, 0.9, f)), cap1=True, cap_mat=kit.m("logend"),
                    cap_col=C((0.3, 0.25, 0.22)))
    # spare wood, stacked by the ring: three logs below, two above, one on top
    a = 2.75
    side = Vector((-math.sin(a), math.cos(a), 0))
    c0 = Vector((math.cos(a) * 1.5, math.sin(a) * 1.5, 0.0))
    for row, count in enumerate((3, 2, 1)):
        for k in range(count):
            o = Vector((math.cos(a), math.sin(a), 0)) * (k - (count - 1) * 0.5) * 0.16
            p0 = c0 + o + Vector((0, 0, 0.075 + row * 0.13))
            d = side * rng.uniform(0.42, 0.48)
            vk.log_piece(g, p0 - d, p0 + d, 0.075, kit, rng, tint=(0.95, 0.88, 0.8), end_tint=(0.95, 0.85, 0.7), split=row == 2)
    kit.meta = {"radius": 1.6, "light": vk.to_godot(Vector((0, 0, 0.75))), "flame": vk.to_godot(Vector((0, 0, 0.12)))}
    return kit


def bench():
    rng = random.Random(9)
    kit = vk.Kit("bench")
    g = kit.geo
    L = 2.1
    for x in (-0.72, 0.72):
        vk.cylinder(g, Vector((x, 0, -0.2)), Vector((x, 0, 0.3)), 0.15, 0.14, 7, kit.m("wood"),
                    col=C((0.9, 0.84, 0.78), 0.8), cap1=True, cap_mat=kit.m("logend"),
                    cap_col=C((0.95, 0.85, 0.7)))
    vk.log_piece(g, Vector((-L / 2, 0, 0.42)), Vector((L / 2, 0, 0.42)), 0.2, kit, rng, split=True,
                 tint=(0.92, 0.86, 0.8), end_tint=(1.0, 0.9, 0.75), sides=8)
    # a folded woven blanket
    vk.cloth(g, Vector((0.35, -0.2, 0.47)), Vector((1, 0, 0)), Vector((0, 1, -0.05)), 0.55, 0.4, kit.m("cloth"),
             rng, cols=2, rows=2, fold=0.01, cell=1)
    vk.cloth(g, Vector((0.35, 0.2, 0.47)), Vector((1, 0, 0)), Vector((0, 0.15, -1)), 0.55, 0.32, kit.m("cloth"),
             rng, cols=2, rows=2, fold=0.015, cell=1)
    kit.meta = {"radius": 1.2, "seats": [vk.to_godot(Vector((x, -0.35, 0.0))) for x in (-0.6, 0.0, 0.6)]}
    return kit


# ---------------------------------------------------------------- the shrine and its tree

def shrine(far=False):
    """far (premium buildings, decision 8): the same dais and tree for beyond 80 m, 15.2k tris to about 4k: coarser rings, fewer and bigger crown cards, no ribbons, lanterns, offerings or flowers."""
    rng = random.Random(31)
    kit = vk.Kit("shrine_far" if far else "shrine")
    g = kit.geo
    tiers = [(3.1, 0.0, 0.42), (2.25, 0.42, 0.8)]
    for r, z0, z1 in tiers:
        seg = 40 if not far else 18

        def side(i, j, r=r, z0=z0, z1=z1):
            a = 2 * math.pi * j / seg
            rr = r * (1 + 0.012 * math.sin(a * 5))
            z = z0 - 0.35 if i == 0 else z1
            return (Vector((math.cos(a) * rr, math.sin(a) * rr, z)), Vector((math.cos(a), math.sin(a), 0)),
                    (2 * math.pi * r * j / seg, z), C((1, 0.97, 0.92), lerp(0.55, 1.0, i)))
        vk.grid(g, 1, seg, side, kit.m("carved_stone"))
        # rim and paved top
        vk.lathe(g, [(r + 0.02, z1 - 0.02), (r - 0.06, z1 + 0.05), (r - 0.25, z1 + 0.05)], seg, kit.m("stone"),
                 lambda i, t, a: C((0.95, 0.92, 0.86), 0.95))
        # the paved top: one round carved floor (shrine_floor) mapped flat over the whole dais, so the
        # lower tier's ring shows its outer leaf band and the upper top its spiral
        # (wave 2: weathered, decision 3. It read as a clean ivory disc with painted-on motifs: now rings enough to carry grime in the vertex colour, soil and moss creeping in from the rim
        # in patches, a darker trodden ring where people kneel, damp under the tree)
        sd = 7.3 + z1

        def floor_col(i, t, a, r=r, sd=sd):
            p = (math.cos(a) * r * (1 - t) * 0.9, math.sin(a) * r * (1 - t) * 0.9, sd)
            n = vk.fbm(p, 0.9, 11.0, 3)
            rim = smoothstep(0.35, 0.0, t)
            grime = min(1.0, rim * smoothstep(-0.25, 0.35, n) * 1.1 + 0.25 * smoothstep(0.1, 0.5, n))
            kneel = 0.14 * smoothstep(0.25, 0.5, t) * smoothstep(0.75, 0.5, t)
            k_ = 0.86 - 0.62 * grime - kneel * 1.6 - 0.2 * smoothstep(0.7, 1.0, t)  # (strong: vertex colour darkens less in the game than its number says)
            moss = rim * smoothstep(0.05, 0.45, n)
            col = (lerp(0.94, 0.62, moss) * k_, lerp(0.9, 0.7, moss) * k_, lerp(0.82, 0.42, moss) * k_)
            return C(col, lerp(1.0, 0.86, t))
        idx = vk.lathe(g, [(r - 0.25 - (r - 0.25) * f, z1 + 0.05) for f in (0.0, 0.12, 0.3, 0.55, 0.8, 1.0)] if not far else [(r - 0.25, z1 + 0.05), (0.0, z1 + 0.05)],
                       seg if not far else seg * 2, kit.m("shrine_floor"), floor_col, uv_u=None)
        for row in idx:
            for vi in row:
                co = g.co[vi]
                g.uv[vi] = (co.x / 6.3 + 0.5, co.y / 6.3 + 0.5)
    # steps at the front (+Y)
    for k, (w, y, z) in enumerate([(1.6, 3.35, 0.14), (1.3, 2.55, 0.56)]):
        # premium buildings: worn slabs side by side, not one box
        x_ = -w * 0.5
        while x_ < w * 0.5 - 0.1:
            ln_ = min(rng.uniform(0.62, 0.95), w * 0.5 - x_)
            kit_hut.rock(g, kit, Vector((x_ + ln_ * 0.5, y + rng.uniform(-0.06, 0.06), z - 0.2)), (ln_ * 1.22, 0.84, 0.26), rng, sink=0.6, sides=10 if not far else 7, jag=(0.9, 1.08), top_r=0.97, tint=(0.94, 0.9, 0.82), rot=vk.Matrix.Rotation(rng.uniform(-0.06, 0.06), 3, "Z"))
            x_ += ln_ * 0.86  # (wave 2: they overlap, a laid step, not a row of loaves)
    # the sacred tree: an old, low, wide broadleaf with a thick trunk, in blossom
    trng = random.Random(77)
    lobes = [((0, 0, 6.2), (4.6, 4.4, 2.8)), ((2.2, 1.0, 7.0), (2.6, 2.6, 2.0)),
             ((-2.4, -0.4, 5.8), (2.6, 2.8, 2.0)), ((0.2, -2.4, 6.6), (2.4, 2.2, 2.0)),
             ((-0.5, 2.0, 7.4), (2.2, 2.2, 1.8))]
    crown = vt.Crown([vt.Lobe(c, r) for c, r in lobes])
    clump = vt.clumped(crown, trng, 20, (1.3, 2.0))
    attr = clump.sample(trng, 1300, shell=0.3)
    base_z = 0.85
    trunk = []
    for i in range(10):
        t = i / 9
        trunk.append(Vector((0.25 * math.sin(t * 2.5), 0.2 * math.sin(t * 1.7 + 1), base_z - 0.4 + t * 3.0)))
    nodes = vt.grow(trunk, attr, 0.3, 2.5, 0.5, tropism=Vector((0, 0, 0.12)))
    vt.wiggle(nodes, 0.25, 0.35, seed=77, keep=len(trunk))
    order = vt.finish(nodes, 0.62, 0.012)
    height = 9.0
    reach = max(Vector((n.p.x, n.p.y)).length for n in nodes)
    vt.build_bark(g, nodes, kit.m("bark"), height, reach, 0.045 if not far else 0.09, crown, flare=1.1, rng=trng, sides_for=(lambda r_: 4 if r_ < 0.12 else 6) if far else None)
    # (M8 world: from 760 cards, 55% leaves: the village's heart should read as a tree in blossom, not dark leaves with pink specks.)
    vt.build_crown(g, order, crown, [kit.m("leaves"), kit.m("blossom")], 880 if not far else 300, (0.9, 1.35) if not far else (1.55, 2.3), height, reach, trng,
                   mat_weights=[0.26, 0.74], clumps=20, clump_crown=clump, ao_floor=0.38)
    if far:
        kit.meta = {"radius": 3.3, "canopy": round(reach + 1.0, 2), "height": height, "top": 0.85, "far": True}
        return kit
    # roots spilling over the dais
    for k in range(7):
        a = 2 * math.pi * k / 7 + trng.uniform(-0.2, 0.2)
        d = Vector((math.cos(a), math.sin(a), 0))
        pts = [Vector((0, 0, base_z + 0.3)) + d * 0.35, d * 1.2 + Vector((0, 0, base_z + 0.12)),
               d * 2.0 + Vector((0, 0, base_z + 0.02)), d * 2.3 + Vector((0, 0, 0.6)), d * 2.6 + Vector((0, 0, 0.42))]
        radii = [0.2, 0.12, 0.08, 0.06, 0.03]
        if k % 2:
            pts = pts[:3]
            radii = radii[:3]
        rp, rr = vk.vc.resample(pts, radii, 0.3)
        vk.vc.tube(g, rp, rr, 5, kit.m("bark"), lambda i, t: (0.0, 0.3, lerp(0.5, 0.9, t), 0.0),
                   uv_scale_v=0.6, u_tiles=1, cap_end=True)
    # ribbons and lanterns hang from mid-sized branches under the crown
    hang = [n for n in nodes if 0.035 < n.r < 0.14 and 3.6 < n.p.z < 6.5 and Vector((n.p.x, n.p.y)).length > 1.3]
    trng.shuffle(hang)
    lanterns = []
    used = []
    for n in hang:
        if any((n.p - u).length < 0.7 for u in used):
            continue
        used.append(n.p)
        if len(used) > 34:
            break
        if len(lanterns) < 6 and len(used) % 5 == 0:
            lanterns.append(vk.to_godot(vk.gourd_lantern(g, kit, n.p - Vector((0, 0, n.r)), length=trng.uniform(0.4, 0.9),
                                                         scale=1.1, rng=trng)))
            continue
        tint = trng.choice(RIBBON_TINTS)
        # (wave 2: shorter and narrower: at 0.9-2.1 m they hung through the dais as long flat plastic strips from the game camera)
        vk.ribbon(g, n.p - Vector((0, 0, n.r)), Vector((0, 0, -1)), trng.uniform(0.45, 1.05), trng.uniform(0.05, 0.08),
                  kit.m("ribbon"), trng, tint=tint, segs=5)
    # offerings on the upper tier: bowls of fruit, jars, flowers, small lamps
    top_z = 0.85
    lamps = []
    for k in range(9):
        a = 2 * math.pi * (k + 0.3) / 9 + rng.uniform(-0.1, 0.1)
        r = rng.uniform(1.55, 1.95)
        p = Vector((math.cos(a) * r, math.sin(a) * r, top_z))
        kind = k % 3
        if kind == 0:
            vk.lathe(g, [(0.0, 0.0), (0.12, 0.0), (0.2, 0.06), (0.22, 0.1), (0.19, 0.09)], 10, kit.m("clay"),
                     lambda i, t, an: C((0.95, 0.75, 0.6), 0.9), center=p)
            for f in range(4):
                q = p + Vector((rng.uniform(-0.08, 0.08), rng.uniform(-0.08, 0.08), 0.1))
                vk.stone(g, q, (0.055, 0.055, 0.05), rng, kit.m("clay"), subdiv=1, lump=0.05,
                         tint=rng.choice([(1.4, 0.75, 0.3), (1.2, 0.3, 0.2), (1.3, 1.0, 0.35)]), ao_base=0.8)
        elif kind == 1:
            vk.jar(g, kit, p, rng, height=rng.uniform(0.3, 0.42), tint=(1.0, 0.85, 0.75), shape=1)
        else:
            # a small oil lamp: a clay dish with a glowing gourd-shell flame bulb
            vk.lathe(g, [(0.0, 0.0), (0.1, 0.0), (0.12, 0.05), (0.1, 0.05)], 8, kit.m("clay"),
                     lambda i, t, an: C((0.95, 0.8, 0.7), 0.85), center=p)
            vk.lathe(g, [(0.0, 0.04), (0.03, 0.07), (0.02, 0.12), (0.0, 0.15)], 6, kit.m("gourd"),
                     lambda i, t, an: C((1.2, 1.0, 0.7), 1.0), center=p)
            lamps.append(vk.to_godot(p + Vector((0, 0, 0.12))))
        vk.tuft(g, p + Vector((0.25, 0.1, 0)), Vector((0, 0, 1)), kit.m("flowers"), rng, 0.3, 0.35, cards=2)
    # flowers around the foot of the dais
    for k in range(36):
        a = rng.uniform(0, 2 * math.pi)
        p = Vector((math.cos(a) * 3.25, math.sin(a) * 3.25, 0.0))
        if abs(math.atan2(p.y, p.x) - math.pi / 2) < 0.35:
            continue
        vk.tuft(g, p, Vector((0, 0, 1)), kit.m("flowers" if k % 3 else "grass"), rng, 0.4, 0.45, cards=2)
    pray = []
    for k in range(10):
        a = math.pi / 2 + (k - 4.5) * 0.3
        pray.append({"pos": vk.to_godot(Vector((math.cos(a) * 3.9, math.sin(a) * 3.9, 0))),
                     "out": vk.to_godot(Vector((math.cos(a), math.sin(a), 0)))})
    kit.meta = {"radius": 3.3, "canopy": round(reach + 1.0, 2), "height": height, "lanterns": lanterns, "lamps": lamps,
                "pray": pray, "top": top_z}
    return kit


# ---------------------------------------------------------------- totems

def totem_round():
    rng = random.Random(41)
    kit = vk.Kit("totem_round")
    g = kit.geo
    r = 0.27
    z0, z1 = 0.55, 3.75
    # carved pole (the painted totem wraps around once)
    seg = 12
    vk.grid(g, 4, seg, lambda i, j: (
        Vector((math.cos(2 * math.pi * j / seg + math.pi / 2) * r * (1 - 0.04 * i / 4),
                math.sin(2 * math.pi * j / seg + math.pi / 2) * r * (1 - 0.04 * i / 4), lerp(z0, z1, i / 4))),
        Vector((math.cos(2 * math.pi * j / seg + math.pi / 2), math.sin(2 * math.pi * j / seg + math.pi / 2), 0)),
        (1.0 - j / seg + 0.5, i / 4), C((1, 1, 1), lerp(0.7, 1.0, i / 4))), kit.m("totem"))
    # plain foot and a collar
    vk.cylinder(g, Vector((0, 0, -0.4)), Vector((0, 0, z0)), r * 1.06, r, 12, kit.m("wood"),
                col=C((0.8, 0.72, 0.62), 0.7), cap1=False)
    vk.cylinder(g, Vector((0, 0, z1 - 0.02)), Vector((0, 0, z1 + 0.12)), r * 1.08, r * 1.04, 12, kit.m("carved"),
                col=C((0.95, 0.85, 0.7), 0.9), cap1=True)
    # a crown of carved leaf blades
    for k in range(9):
        a = 2 * math.pi * k / 9
        d = Vector((math.cos(a), math.sin(a), 0))
        base = Vector((0, 0, z1 + 0.1)) + d * 0.15
        tip = base + d * 0.38 + Vector((0, 0, 0.75 + 0.15 * math.cos(a * 2)))
        side = Vector((-d.y, d.x, 0))
        w = 0.17
        pts = [base - side * w * 0.4, base + side * w * 0.4, base.lerp(tip, 0.5) + side * w, tip,
               base.lerp(tip, 0.5) - side * w]
        nrm = d.cross(side).normalized() * -1
        nrm = (d * 0.7 + Vector((0, 0, 0.3))).normalized()
        ids = [g.vert(p, nrm, (p.x * 2 + p.y, p.z * 2), C((0.95, 0.85, 0.65), 0.9)) for p in pts]
        g.face([ids[0], ids[1], ids[2], ids[3]], kit.m("carved"))
        g.face([ids[0], ids[3], ids[4]], kit.m("carved"))
        ids2 = [g.vert(p - d * 0.025, -nrm, (p.x * 2 + p.y, p.z * 2), C((0.8, 0.7, 0.55), 0.7)) for p in pts]
        g.face([ids2[3], ids2[2], ids2[1], ids2[0]], kit.m("carved"))
        g.face([ids2[4], ids2[3], ids2[0]], kit.m("carved"))
    # stone footing
    for a, p in ring_points(7, 0.45, 0.0, 0.1, rng):
        s = rng.uniform(0.16, 0.24)
        vk.stone(g, p, (s * 1.2, s, s * 0.8), rng, kit.m("stone"), subdiv=1, sink=s * 0.3, half=True)
    # ribbons tied below the crown
    for k in range(4):
        a = 2 * math.pi * k / 4 + 0.4
        top = Vector((math.cos(a) * (r + 0.03), math.sin(a) * (r + 0.03), z1 - 0.05))
        vk.ribbon(g, top, Vector((math.cos(a) * 0.15, math.sin(a) * 0.15, -1)), rng.uniform(1.0, 1.6), 0.09,
                  kit.m("ribbon"), rng, tint=RIBBON_TINTS[k % len(RIBBON_TINTS)])
    kit.meta = {"radius": 0.7, "height": z1 + 0.9}
    return kit


def totem_plank():
    rng = random.Random(43)
    kit = vk.Kit("totem_plank")
    g = kit.geo
    w, d, h0, h1 = 0.56, 0.3, 0.5, 3.6
    # front and back faces carry the painted carving; the sides are plain carved wood
    for sgn in (1, -1):
        y = sgn * d / 2
        pts = [Vector((-w / 2 * sgn, y, h0)), Vector((w / 2 * sgn, y, h0)), Vector((w / 2 * sgn, y, h1)), Vector((-w / 2 * sgn, y, h1))]
        uvs = [(0.18, 0.0), (0.68, 0.0), (0.68, 1.0), (0.18, 1.0)]
        ids = [g.vert(p, Vector((0, sgn, 0)), uv, C((1, 1, 1), 0.95)) for p, uv in zip(pts, uvs)]
        g.face(ids, kit.m("totem"))
    for sgn in (1, -1):
        x = sgn * w / 2
        pts = [Vector((x, d / 2 * sgn, h0)), Vector((x, -d / 2 * sgn, h0)), Vector((x, -d / 2 * sgn, h1)), Vector((x, d / 2 * sgn, h1))]
        ids = [g.vert(p, Vector((sgn, 0, 0)), (p.y * 2.5, p.z * 2.5), C((0.9, 0.85, 0.8), 0.85)) for p in pts]
        g.face(ids, kit.m("carved"))
    vk.box(g, Vector((0, 0, (h0 - 0.4) / 2)), (w * 0.95, d * 0.95, h0 + 0.4), kit.m("wood"), col=C((0.8, 0.72, 0.62), 0.7))
    # a carved sun-spiral disc on top with two leaves
    top = Vector((0, 0, h1))
    disc = []
    for k in range(17):
        a = 2 * math.pi * k / 16
        disc.append((a, top + Vector((math.cos(a) * 0.42, 0, 0.42 + math.sin(a) * 0.42))))
    for sgn in (1, -1):
        c = g.vert(top + Vector((0, sgn * 0.09, 0.42)), Vector((0, sgn, 0)), (0.5, 0.5), C((1, 0.9, 0.75), 1.0))
        ring = [g.vert(p + Vector((0, sgn * 0.07, 0)), Vector((0, sgn, 0)).lerp(Vector((math.cos(a), 0, math.sin(a))), 0.3),
                       (0.5 + 0.5 * math.cos(a), 0.5 + 0.5 * math.sin(a)), C((1, 0.9, 0.75), 0.9)) for a, p in disc]
        for k in range(16):
            g.face((ring[k], ring[k + 1], c) if sgn < 0 else (ring[k + 1], ring[k], c), kit.m("carved_stone" if False else "carved"))
    # rim of the disc
    vk.grid(g, 1, 16, lambda i, j: (disc[j][1] + Vector((0, (i * 2 - 1) * 0.07, 0)),
                                    Vector((math.cos(disc[j][0]), 0, math.sin(disc[j][0]))), (j / 16 * 2.6, i * 0.14),
                                    C((0.9, 0.8, 0.65), 0.8)), kit.m("carved"))
    for sgn in (1, -1):
        base = top + Vector((sgn * 0.3, 0, 0.1))
        tip = base + Vector((sgn * 0.5, 0, 0.35))
        side = Vector((0, 1, 0)).cross((tip - base).normalized())
        pts = [base, base.lerp(tip, 0.5) + side * 0.14, tip, base.lerp(tip, 0.5) - side * 0.14]
        for face_sgn in (1, -1):
            ids = [g.vert(p + Vector((0, face_sgn * 0.02, 0)), Vector((0, face_sgn, 0)), (p.x * 2, p.z * 2), C((0.85, 0.95, 0.7), 0.9)) for p in pts]
            g.face(ids if face_sgn > 0 else ids[::-1], kit.m("carved"))
    for a, p in ring_points(6, 0.45, 0.0, 0.15, rng):
        s = rng.uniform(0.15, 0.24)
        vk.stone(g, p, (s * 1.2, s, s * 0.8), rng, kit.m("stone"), subdiv=1, sink=s * 0.3, half=True)
    for k, x in enumerate((-0.22, 0.22)):
        vk.ribbon(g, Vector((x, d / 2 + 0.02, h1 - 0.1)), Vector((0, 0.1, -1)), rng.uniform(1.1, 1.5), 0.09,
                  kit.m("ribbon"), rng, tint=RIBBON_TINTS[k + 1])
    kit.meta = {"radius": 0.65, "height": h1 + 0.9}
    return kit


# ---------------------------------------------------------------- work places

def drying_rack():
    rng = random.Random(51)
    kit = vk.Kit("drying_rack")
    g = kit.geo
    L = 2.8
    for x in (-L / 2, L / 2):
        top = Vector((x, 0, 1.95))
        for s in (-1, 1):
            foot = Vector((x + rng.uniform(-0.05, 0.05), s * 0.6, -0.15))
            vk.cylinder(g, foot, top + Vector((0, -s * 0.12, 0.12)), 0.045, 0.035, 5, kit.m("wood"),
                        col=C((0.9, 0.82, 0.72), 0.85), cap1=True, cap_mat=kit.m("logend"))
        vk.rope(g, top + Vector((0, -0.08, -0.05)), top + Vector((0, 0.08, -0.05)), 0.03, kit.m("rope"), segs=1, sides=4)
    bar0, bar1 = Vector((-L / 2 - 0.2, 0, 1.97)), Vector((L / 2 + 0.2, 0, 1.97))
    vk.cylinder(g, bar0, bar1, 0.04, 0.04, 5, kit.m("wood"), col=C((0.9, 0.82, 0.72), 0.9), cap0=True)
    # drying bundles: lavender, sage, garlic and chili (the herb atlas)
    for k in range(9):
        x = lerp(-L / 2 + 0.2, L / 2 - 0.2, k / 8)
        if 0.05 < x < 1.15:
            continue  # the cloth hangs here
        vk.hang_bundle(g, kit, Vector((x, 0, 1.93)), rng, cell=k % 4, length=rng.uniform(0.5, 0.68), twine=0.1)
    vk.cloth(g, Vector((0.6, 0.03, 1.95)), Vector((1, 0, 0)), Vector((0, 0, -1)), 1.0, 1.35, kit.m("cloth"), rng,
             cols=5, rows=7, fold=0.04, cell=2)
    vk.basket(g, kit, Vector((-0.6, 0.55, 0)), rng, filled=("herbs", (0.7, 0.75, 0.5)))
    kit.meta = {"radius": 1.8}
    return kit


def woodpile():
    rng = random.Random(61)
    kit = vk.Kit("woodpile")
    g = kit.geo
    L = 2.4
    depth = 0.85
    for x in (-L / 2, L / 2):
        for y in (-0.42, 0.42):
            vk.cylinder(g, Vector((x, y, -0.3)), Vector((x, y, 1.25)), 0.06, 0.05, 6, kit.m("wood"),
                        col=C((0.85, 0.78, 0.7), 0.8), cap1=True, cap_mat=kit.m("logend"))
    # stacked logs, ends toward +Y (the front)
    z = 0.1
    for row in range(5):
        r = 0.1
        n = int((L - 0.15) / (2 * r))
        for k in range(n):
            x = -L / 2 + 0.12 + r + k * 2 * r + (r if row % 2 else 0)
            if x > L / 2 - 0.12 - r * 0.5:
                continue
            rr = r * rng.uniform(0.82, 1.0)
            p0 = Vector((x, -depth / 2 - rng.uniform(0, 0.06), z + rr))
            p1 = Vector((x, depth / 2 + rng.uniform(0, 0.08), z + rr))
            vk.log_piece(g, p0, p1, rr, kit, rng, tint=(0.9, 0.82, 0.74), end_tint=(1.0, 0.86, 0.66), sides=6)
        z += 2 * r * 0.88
    # a little lean-to roof of thatch over the pile
    for sgn in (1,):
        pass
    roof_pts = [Vector((-L / 2 - 0.2, -0.65, 1.2)), Vector((L / 2 + 0.2, -0.65, 1.2)),
                Vector((L / 2 + 0.2, 0.7, 1.42)), Vector((-L / 2 - 0.2, 0.7, 1.42))]
    nrm = (roof_pts[1] - roof_pts[0]).cross(roof_pts[3] - roof_pts[0]).normalized()
    ids = [g.vert(p, nrm, (p.x, p.y), C((1, 0.95, 0.88), 0.95)) for p in roof_pts]
    g.face(ids, kit.m("thatch"))
    ids = [g.vert(p - Vector((0, 0, 0.06)), -nrm, (p.x, p.y), C((1, 0.95, 0.88), 0.45)) for p in roof_pts]
    g.face(ids[::-1], kit.m("thatch"))
    for k in range(10):
        p = Vector((rng.uniform(-L / 2, L / 2), rng.uniform(-0.55, 0.6), 1.33))
        vk.tuft(g, p, Vector((0, 0, 1)), kit.m("grass"), rng, 0.3, 0.4, cards=2)
    kit.meta = {"radius": 1.6, "work": [vk.to_godot(Vector((0, 1.3, 0)))]}
    return kit


def chopping_block():
    rng = random.Random(63)
    kit = vk.Kit("chopping_block")
    g = kit.geo
    vk.cylinder(g, Vector((0, 0, -0.2)), Vector((0, 0, 0.5)), 0.34, 0.31, 9, kit.m("wood"),
                col=C((0.85, 0.78, 0.7), 0.85), cap1=True, cap_mat=kit.m("logend"), cap_col=C((1.0, 0.86, 0.68)))
    # the axe, stuck in the block
    head = Vector((0.05, 0.0, 0.53))
    vk.box(g, head, (0.05, 0.22, 0.14), kit.m("stone"), col=C((0.55, 0.55, 0.58), 0.9),
           rot=Matrix.Rotation(0.3, 3, "X"))
    vk.cylinder(g, head + Vector((0, -0.05, 0.02)), head + Vector((0.0, -0.62, 0.4)), 0.022, 0.02, 5, kit.m("wood"),
                col=C((1.0, 0.85, 0.65), 1.0), cap1=True)
    for k in range(6):
        a = rng.uniform(0, 6.28)
        p = Vector((math.cos(a) * rng.uniform(0.45, 0.8), math.sin(a) * rng.uniform(0.45, 0.8), 0.06))
        d = Vector((math.cos(a + 1.3), math.sin(a + 1.3), 0)) * 0.22
        vk.log_piece(g, p - d, p + d, 0.07, kit, rng, split=True, sides=4, tint=(0.9, 0.82, 0.72), end_tint=(1, 0.88, 0.7))
    kit.meta = {"radius": 0.9, "work": [vk.to_godot(Vector((0, -0.8, 0)))]}
    return kit


def well():
    rng = random.Random(71)
    kit = vk.Kit("well")
    g = kit.geo
    R, H = 1.05, 0.62
    # stone basin wall (outside, top rim, inside)
    vk.lathe(g, [(R + 0.04, -0.3), (R, 0.3), (R - 0.03, H)], 28, kit.m("stonewall"),
             lambda i, t, a: C((1, 0.97, 0.92), lerp(0.6, 1.0, t)), uv_u=2 * math.pi * R)
    vk.lathe(g, [(R - 0.03, H), (R - 0.1, H + 0.06), (R - 0.24, H + 0.04)], 28, kit.m("carved_stone"),
             lambda i, t, a: C((1, 0.97, 0.92), 0.95), uv_u=2 * math.pi * R)
    vk.lathe(g, [(R - 0.24, H + 0.04), (R - 0.26, 0.2)], 28, kit.m("stonewall"),
             lambda i, t, a: C((0.85, 0.85, 0.8), lerp(1.0, 0.45, t)), uv_u=2 * math.pi * R)
    vk.lathe(g, [(R - 0.26, 0.47), (0.0, 0.47)], 20, kit.m("water"), lambda i, t, a: C((1, 1, 1), 1.0))
    # a mossy standing rock behind with a carved wooden spout
    vk.stone(g, Vector((0, -1.35, 0.3)), (0.75, 0.5, 1.05), rng, kit.m("stone"), subdiv=2, lump=0.18, sink=0.2,
             rot=Matrix.Rotation(0.2, 3, "Z"))
    spout0, spout1 = Vector((0, -1.0, 1.0)), Vector((0, -0.55, 0.92))
    vk.cylinder(g, spout0, spout1, 0.06, 0.055, 6, kit.m("carved"), col=C((0.9, 0.8, 0.65), 0.9), cap1=True,
                cap_mat=kit.m("logend"))
    # a thin falling stream of water from the spout into the basin
    top = spout1 + Vector((0, 0.03, -0.03))
    pts = [top + Vector((0, 0.06 * math.sin(t * 1.5), -t * 0.45)) for t in (0.0, 0.33, 0.66, 1.0)]
    vk.vc.tube(g, pts, [0.03, 0.028, 0.025, 0.03], 5, kit.m("water"), lambda i, t: C((1.2, 1.2, 1.2), 1.0, 0.0),
               uv_scale_v=0.3, u_tiles=1)
    # a little straw roof on two carved posts over the basin, a windlass with a rope and a bucket
    for x in (-1.3, 1.3):
        vk.trim_post(g, kit, Vector((x, 0.1, -0.35)), Vector((x, 0.1, 2.15)), 0.1, 0 if x < 0 else 1, rng,
                     sides=8, plain_foot=0.6, knob=False)
    vk.log_piece(g, Vector((-1.55, 0.1, 2.12)), Vector((1.55, 0.1, 2.12)), 0.075, kit, rng, tint=(0.9, 0.84, 0.76))
    for sgn in (1, -1):
        # (M8 world: real thatch courses instead of a flat moss quad in a rope frame, see vk.thatch_roof)
        vk.thatch_roof(g, kit, rng, Vector((-1.75, 0.1 + sgn * 1.1, 1.95)), Vector((1.75, 0.1 + sgn * 1.1, 1.95)),
                       Vector((1.75, 0.1 + sgn * 0.02, 2.62)), Vector((-1.75, 0.1 + sgn * 0.02, 2.62)), courses=4, thick=0.085,
                       tufts=2)
    vk.straw_roll(g, kit, Vector((-1.78, 0.1, 2.72)), Vector((1.78, 0.1, 2.72)), 0.1, rng)
    for k in range(4):
        vk.tuft(g, Vector((rng.uniform(-1.6, 1.6), 0.1 + rng.uniform(-0.08, 0.08), 2.78)), Vector((0, 0, 1)),
                kit.m("roof_grass"), rng, 0.24, 0.34, cards=2)
    vk.log_piece(g, Vector((-1.38, 0.1, 1.45)), Vector((1.38, 0.1, 1.45)), 0.09, kit, rng, tint=(0.88, 0.8, 0.7))
    vk.cylinder(g, Vector((-0.12, 0.1, 1.45)), Vector((0.12, 0.1, 1.45)), 0.14, 0.14, 8, kit.m("rope"),
                col=C((0.82, 0.72, 0.52), 0.85), cap0=True, cap1=True)
    vk.rope(g, Vector((0.05, 0.1 + 0.13, 1.45)), Vector((0.05, 0.25, 0.95)), 0.012, kit.m("rope"), segs=1)
    vk.lathe(g, [(0.0, 0.0), (0.12, 0.0), (0.15, 0.2), (0.16, 0.24), (0.14, 0.22)], 9, kit.m("wood"),
             lambda i, t, a: C((0.85, 0.72, 0.58), lerp(0.6, 1.0, t)), center=Vector((0.05, 0.25, 0.7)))
    vk.cylinder(g, Vector((1.38, 0.1, 1.45)), Vector((1.7, 0.1, 1.45)), 0.03, 0.03, 5, kit.m("wood"),
                col=C((0.85, 0.76, 0.66), 0.8), cap1=True)
    vk.cylinder(g, Vector((1.7, 0.1, 1.45)), Vector((1.7, 0.1, 1.15)), 0.03, 0.03, 5, kit.m("trim"),
                col=C((1, 0.95, 0.9), 0.9), cap1=True)
    glow = vk.gourd_lantern(g, kit, Vector((-0.9, 0.1, 2.05)), length=0.32, rng=rng)
    for k in range(10):
        a = rng.uniform(math.pi * 1.1, math.pi * 1.9)
        p = Vector((math.cos(a) * 1.3, math.sin(a) * 1.3, 0))
        vk.tuft(g, p, Vector((0, 0, 1)), kit.m("grass" if k % 3 else "flowers"), rng, 0.45, 0.5, cards=2)
    for a, p in ring_points(9, R + 0.2, 0.0, 0.12, rng):
        if math.sin(a) > 0.6:
            continue
        s = rng.uniform(0.14, 0.22)
        vk.stone(g, p, (s * 1.3, s, s * 0.7), rng, kit.m("stone"), subdiv=1, sink=s * 0.3, half=True)
    kit.meta = {"radius": 1.9, "spout": vk.to_godot(top), "water": vk.to_godot(Vector((0, 1.55, 0))),
                "surface": vk.to_godot(Vector((0, 0, 0.47))), "lanterns": [vk.to_godot(glow)], "height": 2.8}
    return kit


def fence(asset_id="fence", gate=False):
    rng = random.Random(81 if not gate else 83)
    kit = vk.Kit(asset_id)
    g = kit.geo
    L = 2.4
    H = 0.95
    posts = (-L / 2, L / 2)
    for x in posts:
        h = H + (0.55 if gate else 0.2)
        vk.cylinder(g, Vector((x, 0, -0.3)), Vector((x, 0, h)), 0.075, 0.065, 6, kit.m("carved"),
                    col=C((0.9, 0.84, 0.75), 0.85), cap1=True, cap_mat=kit.m("logend"))
        vk.lathe(g, [(0.07, 0.0), (0.09, 0.05), (0.05, 0.12), (0.0, 0.14)], 6, kit.m("carved"),
                 lambda i, t, a: C((0.9, 0.8, 0.65), 0.9), center=Vector((x, 0, h)))
    if gate:
        vk.log_piece(g, Vector((-L / 2 - 0.1, 0, H + 0.45)), Vector((L / 2 + 0.1, 0, H + 0.45)), 0.06, kit, rng)
        # gate panel, swung half open
        hinge = Vector((L / 2 - 0.08, 0, 0.1))
        rot = Matrix.Rotation(-0.9, 3, "Z")
        w = L - 0.2
        for side_sgn in (1, -1):
            pts = [Vector((0, 0, 0)), Vector((-w, 0, 0)), Vector((-w, 0, H * 0.9)), Vector((0, 0, H * 0.9))]
            pts = [hinge + rot @ (p + Vector((0, side_sgn * 0.025, 0))) for p in pts]
            nrm = rot @ Vector((0, side_sgn, 0))
            ids = [g.vert(p, nrm, ((p - hinge).length, p.z), C((1, 0.95, 0.9), lerp(0.7, 1.0, p.z))) for p in pts]
            g.face(ids if side_sgn > 0 else ids[::-1], kit.m("wattle"))
        vk.ribbon(g, Vector((-L / 2, 0.08, H + 0.4)), Vector((0, 0.05, -1)), 1.0, 0.08, kit.m("ribbon"), rng,
                  tint=PAL["ochre"])
        vk.ribbon(g, Vector((L / 2, 0.08, H + 0.4)), Vector((0, 0.05, -1)), 0.9, 0.08, kit.m("ribbon"), rng,
                  tint=PAL["moss"])
    else:
        cols = 6
        for side_sgn in (1, -1):
            def fn(i, j, side_sgn=side_sgn):
                x = lerp(-L / 2 + 0.05, L / 2 - 0.05, j / cols)
                z = lerp(0.05, H, i)
                y = side_sgn * 0.035 + 0.025 * math.sin(j * 2.2)
                return (Vector((x, y, z)), Vector((0, side_sgn, 0)), (x * side_sgn, z),
                        C((1, 0.96, 0.9), lerp(0.6, 1.0, i)))
            idx = vk.grid(g, 1, cols, fn, kit.m("wattle"))
            if side_sgn < 0:
                # flip winding for the back side
                for k in range(cols):
                    f = g.faces[-cols + k]
                    g.faces[-cols + k] = f[::-1]
        # top rod
        pts = [Vector((x, 0.02 * math.sin(x * 3), H + 0.03)) for x in (-L / 2, -L / 4, 0, L / 4, L / 2)]
        vk.vc.tube(g, pts, [0.035] * 5, 4, kit.m("wood"), lambda i, t: C((0.85, 0.75, 0.65), 0.9), uv_scale_v=1.0)
    kit.meta = {"length": L, "radius": L / 2}
    return kit


def fence_gate():
    return fence("fence_gate", gate=True)


# ---------------------------------------------------------------- crops

def crop(asset_id, cell, height, width, cards=3, seed=0):
    rng = random.Random(seed)
    kit = vk.Kit(asset_id)
    g = kit.geo
    u0 = (cell % 2) * 0.5
    v0 = 0.5 if cell < 2 else 0.0  # Blender UV: v = 0 at the image bottom
    a0 = rng.uniform(0, math.pi)
    for c in range(cards):
        a = a0 + c * math.pi / cards + rng.uniform(-0.2, 0.2)
        side = Vector((math.cos(a), math.sin(a), 0))
        h = height * rng.uniform(0.85, 1.1)
        w = width * rng.uniform(0.85, 1.1)
        phase = rng.random()
        rows = []
        for s in range(3):
            f = s / 2
            row = []
            for e in (-1, 1):
                p = side * (e * w * 0.5) + Vector((0, 0, h * f - 0.04))
                n = (Vector((0, 0, 1)) * 0.75 + side.cross(Vector((0, 0, 1))) * 0.25).normalized()
                uv = (u0 + (e * 0.5 + 0.5) * 0.5, v0 + 0.02 + f * 0.46)
                row.append(g.vert(p, n, uv, (0.4 * f ** 1.5, phase, lerp(0.55, 1.0, f), f)))
            rows.append(row)
        for s in range(2):
            g.face((rows[s][0], rows[s][1], rows[s + 1][1], rows[s + 1][0]), kit.m("crop"))
    kit.meta = {"radius": width * 0.5, "height": height}
    return kit


def crop_grain():
    return crop("crop_grain", 0, 1.0, 0.9, seed=1)


def crop_bean():
    return crop("crop_bean", 1, 0.85, 0.85, seed=2)


def crop_squash():
    return crop("crop_squash", 2, 0.6, 0.95, seed=3)


def crop_chard():
    return crop("crop_chard", 3, 0.7, 0.75, seed=4)


# ---------------------------------------------------------------- clutter

def clutter_basket():
    rng = random.Random(91)
    kit = vk.Kit("basket")
    vk.basket(kit.geo, kit, Vector((0, 0, 0)), rng, radius=0.3, height=0.32, filled=("flowers", (1, 1, 1)))
    kit.meta = {"radius": 0.35}
    return kit


def clutter_basket_tall():
    rng = random.Random(92)
    kit = vk.Kit("basket_tall")
    vk.basket(kit.geo, kit, Vector((0, 0, 0)), rng, radius=0.24, height=0.55)
    kit.meta = {"radius": 0.3}
    return kit


def clutter_jar():
    rng = random.Random(93)
    kit = vk.Kit("jar")
    vk.jar(kit.geo, kit, Vector((0, 0, -0.03)), rng, height=0.7, tint=(1.0, 0.92, 0.85), shape=0)
    kit.meta = {"radius": 0.3}
    return kit


def clutter_jar_small():
    rng = random.Random(94)
    kit = vk.Kit("jar_small")
    vk.jar(kit.geo, kit, Vector((0, 0, -0.02)), rng, height=0.45, tint=(0.95, 0.8, 0.7), shape=1)
    kit.meta = {"radius": 0.22}
    return kit


def clutter_stool():
    rng = random.Random(95)
    kit = vk.Kit("stool")
    g = kit.geo
    vk.cylinder(g, Vector((0, 0, 0.38)), Vector((0, 0, 0.46)), 0.2, 0.2, 10, kit.m("wood"), col=C((0.95, 0.85, 0.75), 0.9),
                cap1=True, cap_mat=kit.m("logend"), cap0=True, cap_col=C((1, 0.88, 0.7)))
    for k in range(3):
        a = 2 * math.pi * k / 3
        d = Vector((math.cos(a), math.sin(a), 0))
        vk.cylinder(g, d * 0.18 + Vector((0, 0, -0.05)), d * 0.1 + Vector((0, 0, 0.4)), 0.03, 0.028, 5, kit.m("wood"),
                    col=C((0.85, 0.75, 0.65), 0.8), cap1=False)
    kit.meta = {"radius": 0.25}
    return kit


def clutter_lantern_post():
    rng = random.Random(96)
    kit = vk.Kit("lantern_post")
    g = kit.geo
    # (M8 world: a carved trim post, a knob on top and a braced arm with a lashing, not a stick with a stick on it)
    vk.trim_post(g, kit, Vector((0, 0, -0.35)), Vector((0, 0, 2.1)), 0.075, 2, rng, sides=7, plain_foot=0.55, knob=True)
    arm0, arm1 = Vector((0, -0.06, 1.92)), Vector((0, 0.6, 2.02))
    vk.cylinder(g, arm0, arm1, 0.035, 0.03, 5, kit.m("wood"), col=C((0.9, 0.8, 0.7), 0.9), cap0=True, cap1=True,
                cap_mat=kit.m("logend"))
    vk.cylinder(g, Vector((0, 0.03, 1.5)), Vector((0, 0.34, 1.98)), 0.022, 0.02, 5, kit.m("wood"), col=C((0.86, 0.76, 0.66), 0.85),
                cap1=False)
    vk.cylinder(g, Vector((0, 0, 1.86)), Vector((0, 0, 1.98)), 0.088, 0.088, 7, kit.m("rope"),
                col=C((0.82, 0.72, 0.52), 0.9), cap0=True, cap1=True)
    glow = vk.gourd_lantern(g, kit, arm1 - Vector((0, 0.03, 0.03)), length=0.25, scale=1.0, rng=rng)
    for a, p in ring_points(5, 0.22, 0.0, 0.2, rng):
        s = rng.uniform(0.1, 0.15)
        vk.stone(g, p, (s * 1.2, s, s * 0.7), rng, kit.m("stone"), subdiv=1, sink=s * 0.3, half=True)
    kit.meta = {"radius": 0.4, "lanterns": [vk.to_godot(glow)]}
    return kit


def clutter_planter():
    """A wide clay pot spilling over with flowers and herbs (doorsteps, the plaza rim)."""
    rng = random.Random(97)
    kit = vk.Kit("planter")
    g = kit.geo
    prof = [(0.0, 0.0), (0.16, 0.0), (0.22, 0.05), (0.27, 0.2), (0.3, 0.3), (0.32, 0.33), (0.29, 0.335),
            (0.27, 0.3)]
    vk.lathe(g, prof, 12, kit.m("clay"), lambda i, t, a: C((0.95, 0.72, 0.6), lerp(0.6, 1.0, smoothstep(0.0, 0.5, t))),
             center=Vector((0, 0, -0.02)), uv_u=1.0)
    vk.lathe(g, [(0.28, 0.28), (0.0, 0.31)], 10, kit.m("earth"), lambda i, t, a: C((0.6, 0.48, 0.38), 0.7))
    for k in range(9):
        a = rng.uniform(0, 6.28)
        r = rng.uniform(0.0, 0.2)
        p = Vector((math.cos(a) * r, math.sin(a) * r, 0.28))
        up = (Vector((math.cos(a) * r * 2.2, math.sin(a) * r * 2.2, 1.0))).normalized()
        mat = "flowers" if k % 3 else "herbs"
        vk.tuft(g, p, up, kit.m(mat), rng, rng.uniform(0.32, 0.45), rng.uniform(0.36, 0.48), cards=2, bend=0.2, ao0=0.6)
    for k in range(4):
        a = rng.uniform(0, 6.28)
        p = Vector((math.cos(a) * 0.24, math.sin(a) * 0.24, 0.3))
        vk.leaf_card(g, p, (Vector((math.cos(a), math.sin(a), 0.5))).normalized(), 0.28, kit.m("ivy"), rng,
                     bend=0.2, ao=0.85, flutter=0.6, up_hint=Vector((0, 0, 1)))
    kit.meta = {"radius": 0.38}
    return kit


def clutter_firewood():
    """Split firewood stacked against a wall (its back is Blender -Y), with a little kindling basket."""
    rng = random.Random(98)
    kit = vk.Kit("firewood")
    g = kit.geo
    L = 0.9
    z = 0.0
    for row in range(4):
        n = 5 - (row // 2)
        for k in range(n):
            x = -L / 2 + (k + 0.5) * L / n + rng.uniform(-0.02, 0.02) + (0.04 if row % 2 else 0.0)
            r = rng.uniform(0.07, 0.085)
            p0 = Vector((x, -0.2 - rng.uniform(0, 0.04), z + r))
            p1 = Vector((x, 0.18 + rng.uniform(0, 0.05), z + r))
            vk.log_piece(g, p0, p1, r, kit, rng, split=rng.random() < 0.5, sides=5, tint=(0.88, 0.8, 0.72),
                         end_tint=(1.0, 0.86, 0.66))
        z += 0.14
    vk.basket(g, kit, Vector((L / 2 + 0.25, 0.1, 0)), rng, radius=0.17, height=0.22)
    kit.meta = {"radius": 0.6}
    return kit


BUILDERS = {
    "fire_ring": fire_ring, "bench": bench, "shrine": shrine, "totem_round": totem_round,
    "totem_plank": totem_plank, "drying_rack": drying_rack, "woodpile": woodpile,
    "chopping_block": chopping_block, "well": well, "fence": fence, "fence_gate": fence_gate,
    "crop_grain": crop_grain, "crop_bean": crop_bean, "crop_squash": crop_squash, "crop_chard": crop_chard,
    "basket": clutter_basket, "basket_tall": clutter_basket_tall, "jar": clutter_jar, "jar_small": clutter_jar_small,
    "stool": clutter_stool, "lantern_post": clutter_lantern_post, "planter": clutter_planter,
    "firewood": clutter_firewood,
}

# premium buildings: the well now comes from kit_work.py (the function above is the old model)
import kit_work  # noqa: E402
BUILDERS["shrine_far"] = lambda: shrine(far=True)  # premium buildings: the shrine's far mesh (decision 8)
BUILDERS["well"] = kit_work.well
BUILDERS["fence"] = kit_work.fence
BUILDERS["fence_gate"] = kit_work.fence_gate

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    # premium props: these now come from pa_pottery.py, pa_carved.py, pa_totem.py, pa_wood.py and pa_gate_totems.py; a full rebuild must not overwrite them (name one explicitly to get the old model)
    ids = argv or [k for k in BUILDERS if k not in {"basket", "jar", "lantern_post", "fire_ring", "bench", "totem_round", "totem_plank", "basket_tall", "jar_small", "stool", "planter", "chopping_block", "firewood"}]
    vk.vc.reset()
    meta = {}
    for i in ids:
        kit = BUILDERS[i]()
        meta[i] = kit.export()
    vk.write_meta(meta)
