"""Bloom village kit, second pass: work buildings (granary on stilts, drying shelter, lookout tower,
potter's yard, weaver's shed) and the clutter that makes a lived-in village (painted pots, ladders,
woven screens and mats, tools, canopies, log planters, troughs, carved posts, stone path edging, low
yard fences) plus meadow clumps for the village's own wild garden. Fronts face Blender +Y (Godot -Z).

blender -b --python art/blender/village/props2.py [-- id ...]
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vk  # noqa: E402
from vk import C, Matrix, Vector, lerp, smoothstep  # noqa: E402

PAL = vk.PALETTE
RIBBON_TINTS = [PAL["cream"], PAL["ochre"], PAL["moss"], PAL["clay"], PAL["leaf"], PAL["gold"]]


def slab(g, kit, corners, thick, mat, ao_top=1.0, ao_under=0.45, tint=(1, 0.96, 0.88), uv_axes=None,
         top_mat=None, rng=None, tufts=0, ridge_open=True):
    """A thick quad (roof panel): corners counter-clockwise seen from above; UVs in metres along the
    first edge (u) and the second (v, down the slope for roofs). `top_mat="roof"`: a living top (moss
    and grass, planar UVs like the huts' domes) over straw edges, with `tufts` grass tufts on it."""
    if (corners[1] - corners[0]).cross(corners[3] - corners[0]).z < 0:
        corners = [corners[1], corners[0], corners[3], corners[2]]  # counter-clockwise from above
    a, b, c, d = corners
    n = (b - a).cross(d - a).normalized()
    eu = (b - a).normalized()
    ev = (d - a).normalized()

    def uv(p):
        return ((p - a).dot(eu), (p - a).dot(ev))
    if top_mat == "roof":
        moss = (0.8, 0.9, 0.62)
        top = [g.vert(p, n, (p.x, p.y), C(moss, ao_top)) for p in corners]
        g.face(top, kit.m("roof"))
        for k in range(tufts):
            f, h = rng.random(), rng.random()
            p = a.lerp(b, f).lerp(d.lerp(c, f), h) + n * 0.02
            vk.tuft(g, p, (n + Vector((0, 0, 0.6))).normalized(), kit.m("roof_grass" if k % 4 else "flowers"), rng,
                    rng.uniform(0.28, 0.42), 0.45, cards=2, bend=0.2, ao0=0.6)
    else:
        top = [g.vert(p, n, uv(p), C(tint, ao_top)) for p in corners]
        g.face(top, kit.m(mat))
    bot = [g.vert(p - n * thick, -n, uv(p), C(tint, ao_under)) for p in corners]
    g.face(bot[::-1], kit.m(mat))
    if mat == "thatch" and rng is not None:
        # fat straw rolls along the eave and the sides (not along a ridge, where two panels meet)
        ctr = (a + b + c + d) * 0.25
        ridge = max(range(4), key=lambda k: corners[k].z + corners[(k + 1) % 4].z)
        for k in range(4):
            if k == ridge and ridge_open:
                continue
            p, q = corners[k], corners[(k + 1) % 4]
            mid = (p + q) * 0.5
            e = (q - p).normalized()
            out = mid - ctr
            out = (out - e * out.dot(e) - n * out.dot(n)).normalized()
            off = out * thick * 0.25 - n * thick * 0.45
            vk.straw_roll(g, kit, p + off, q + off, thick * 0.8, rng)
    for k in range(4):
        p, q = corners[k], corners[(k + 1) % 4]
        side = (q - p).cross(n).normalized()
        ids = [g.vert(p, side, ((p - a).dot(eu) + (p - a).dot(ev), 0.0), C(tint, 0.8)),
               g.vert(q, side, ((q - a).dot(eu) + (q - a).dot(ev), 0.0), C(tint, 0.8)),
               g.vert(q - n * thick, side, ((q - a).dot(eu) + (q - a).dot(ev), thick), C(tint, 0.6)),
               g.vert(p - n * thick, side, ((p - a).dot(eu) + (p - a).dot(ev), thick), C(tint, 0.6))]
        g.face(ids[::-1], kit.m("thatch_rim" if mat == "thatch" else mat))


def pole(g, kit, p0, p1, r, tint=(0.9, 0.82, 0.72), ao=0.85, sides=6, mat="wood"):
    vk.cylinder(g, p0, p1, r * 1.05, r, sides, kit.m(mat), col=C(tint, ao), cap1=True, cap_mat=kit.m("logend"),
                cap_col=C((1.0, 0.88, 0.7)))


def lash(g, kit, p, axis, r=0.05):
    a = axis.normalized()
    vk.rope(g, p - a * 0.05, p + a * 0.05, r, kit.m("rope"), segs=1, sides=5, col=C((0.8, 0.7, 0.5), 0.85))


def ground_tufts(g, kit, rng, center, radius, n, flowers=0.4, avoid=None):
    for k in range(n):
        a = rng.uniform(0, 2 * math.pi)
        r = radius * math.sqrt(rng.uniform(0.6, 1.0))
        p = center + Vector((math.cos(a) * r, math.sin(a) * r, 0))
        if avoid and avoid(p):
            continue
        vk.tuft(g, p, Vector((0, 0, 1)), kit.m("flowers" if rng.random() < flowers else "grass"), rng,
                rng.uniform(0.32, 0.48), 0.45, cards=2)


# ---------------------------------------------------------------- work buildings

def granary():
    """A woven grain store on four carved stilts with flat stone caps (to keep the mice out), a
    conical straw roof with a grassy knot, a ladder up to its hatch."""
    rng = random.Random(101)
    kit = vk.Kit("granary")
    g = kit.geo
    for x in (-0.72, 0.72):
        for y in (-0.72, 0.72):
            vk.trim_post(g, kit, Vector((x, y, -0.35)), Vector((x, y, 0.98)), 0.11, 2, rng, sides=7,
                         plain_foot=0.4, knob=False)
            vk.lathe(g, [(0.0, 0.98), (0.3, 0.98), (0.33, 1.03), (0.28, 1.07), (0.0, 1.08)], 10, kit.m("stone"),
                     lambda i, t, a: C((0.95, 0.92, 0.86), lerp(0.6, 1.0, t)),
                     center=Vector((x, y, 0)))
            vk.stone(g, Vector((x, y, 0.0)), (0.22, 0.2, 0.12), rng, kit.m("stone"), subdiv=1, sink=0.05, half=True)
    # the floor: split planks
    for k in range(6):
        y = -0.95 + (k + 0.5) * 1.9 / 6
        vk.plank(g, kit, Vector((0, y, 1.13)), (2.05, 0.3, 0.08), tint=(0.92, 0.84, 0.74), ao=0.85)
    # the woven body with a belly, bound by two ropes
    prof = [(0.9, 1.15), (0.98, 1.45), (1.02, 1.95), (0.96, 2.45), (0.9, 2.62)]
    vk.lathe(g, prof, 22, kit.m("wattle"), lambda i, t, a: C((1, 0.97, 0.9), lerp(0.55, 1.0, t)),
             center=Vector((0, 0, 0)))
    for z, r in ((1.55, 1.0), (2.25, 0.995)):
        pts = [Vector((math.cos(2 * math.pi * k / 24) * (r + 0.02), math.sin(2 * math.pi * k / 24) * (r + 0.02), z))
               for k in range(25)]
        vk.vc.tube(g, pts, [0.025] * len(pts), 4, kit.m("rope"), lambda i, t: C((0.82, 0.72, 0.52), 0.9),
                   uv_scale_v=0.2, u_tiles=1)
    # the hatch: a small plank door on the front, lashed
    vk.box(g, Vector((0, 0.99, 1.85)), (0.62, 0.08, 0.6), kit.m("wood"), col=C((0.85, 0.76, 0.64), 0.8))
    vk.box(g, Vector((0, 1.03, 1.85)), (0.56, 0.02, 0.08), kit.m("trim"), col=C((1, 0.95, 0.9), 0.95))
    vk.cone_roof(g, kit, Vector((0, 0, 2.55)), 1.38, 1.55, rng, sides=22, lip=0.1)
    vk.ladder(g, kit, Vector((0.38, 1.9, 0.0)), Vector((0.38, 1.02, 1.2)), rng, width=0.46)
    for k, p in enumerate([Vector((-1.15, 1.25, 0)), Vector((-1.45, 0.95, 0)), Vector((1.2, -1.15, 0))]):
        vk.sack(g, kit, p, rng, height=rng.uniform(0.45, 0.58), radius=rng.uniform(0.19, 0.24))
    vk.basket(g, kit, Vector((1.3, 1.1, 0)), rng, radius=0.26, height=0.3, filled=("clay", (1.25, 0.95, 0.4)))
    ground_tufts(g, kit, rng, Vector((0, 0, 0)), 1.6, 16, flowers=0.3)
    kit.meta = {"radius": 1.6, "footprint": 1.5, "height": 4.2}
    return kit


def drying_shelter():
    """An open-sided straw roof on six poles; herbs, maize and cloth hang from its rafters."""
    rng = random.Random(111)
    kit = vk.Kit("drying_shelter")
    g = kit.geo
    xs = (-1.55, 0.0, 1.55)
    for x in xs:
        for y in (-1.0, 1.0):
            pole(g, kit, Vector((x + rng.uniform(-0.04, 0.04), y, -0.35)), Vector((x, y, 2.3)), 0.075)
    # wall plates and the ridge
    for y, z in ((-1.0, 2.25), (1.0, 2.25)):
        vk.log_piece(g, Vector((-1.85, y, z)), Vector((1.85, y, z)), 0.065, kit, rng, tint=(0.88, 0.8, 0.7))
    for x in xs:
        pole(g, kit, Vector((x, -1.05, 2.3)), Vector((x, 0.0, 2.95)), 0.05)
        pole(g, kit, Vector((x, 1.05, 2.3)), Vector((x, 0.0, 2.95)), 0.05)
        lash(g, kit, Vector((x, 1.0, 2.27)), Vector((0, 0, 1)), 0.07)
        lash(g, kit, Vector((x, -1.0, 2.27)), Vector((0, 0, 1)), 0.07)
    # the roof: two thick straw panels
    for sgn in (1, -1):
        eave_y = sgn * 1.45
        ridge = Vector((0, 0, 3.02))
        # (M8 world: real thatch courses, see vk.thatch_roof)
        vk.thatch_roof(g, kit, rng, Vector((-2.05, eave_y, 2.08)), Vector((2.05, eave_y, 2.08)),
                       Vector((2.05, 0.02 * sgn, 3.06)), Vector((-2.05, 0.02 * sgn, 3.06)), courses=6, thick=0.095, tufts=3)
    vk.straw_roll(g, kit, Vector((-2.08, 0, 3.15)), Vector((2.08, 0, 3.15)), 0.12, rng)
    for k in range(5):
        vk.tuft(g, Vector((rng.uniform(-1.9, 1.9), rng.uniform(-0.1, 0.1), 3.22)), Vector((0, 0, 1)),
                kit.m("roof_grass"), rng, 0.26, 0.36, cards=2)
    # rafters to hang things from
    for y in (-0.45, 0.45):
        vk.log_piece(g, Vector((-1.8, y, 2.15)), Vector((1.8, y, 2.15)), 0.035, kit, rng, tint=(0.85, 0.78, 0.68))
    for k in range(18):
        x = -1.65 + (k // 2 + rng.uniform(0.2, 0.8)) * 3.3 / 9
        y = -0.45 if k % 2 else 0.45
        if k % 5 == 3:
            # a bunch of maize cobs
            hp = Vector((x, y, 2.12))
            vk.rope(g, hp, hp - Vector((0, 0, 0.18)), 0.008, kit.m("rope"), segs=1)
            for c in range(4):
                a = c * math.pi / 2 + rng.uniform(-0.3, 0.3)
                d = Vector((math.cos(a), math.sin(a), 0))
                top = hp - Vector((0, 0, 0.18)) + d * 0.03
                vk.cylinder(g, top, top + d * 0.08 - Vector((0, 0, 0.28)), 0.04, 0.025, 6, kit.m("clay"),
                            col=C((1.45, 1.05, 0.35), 0.95), cap1=True)
        else:
            vk.hang_bundle(g, kit, Vector((x, y, 2.12)), rng, cell=[0, 1, 2, 3, 1, 0][k % 6], length=rng.uniform(0.42, 0.6))
    for x, cell in ((-0.8, 1), (0.9, 3)):
        vk.cloth(g, Vector((x, 0.0, 2.1)), Vector((1, 0, 0)), Vector((0, 0, -1)), 0.55, 1.1, kit.m("cloth"), rng,
                 cols=3, rows=5, fold=0.03, cell=cell)
    vk.basket(g, kit, Vector((-1.1, 0.4, 0)), rng, radius=0.3, height=0.32, filled=("herbs", (0.75, 0.78, 0.5)))
    vk.basket(g, kit, Vector((0.6, -0.5, 0)), rng, radius=0.26, height=0.42)
    vk.box(g, Vector((0.3, 0.3, 0.01)), (1.3, 0.9, 0.025), kit.m("reed"), col=C((1, 1, 1), 0.9),
           rot=Matrix.Rotation(0.2, 3, "Z"))
    kit.meta = {"radius": 2.2, "footprint": 2.1, "height": 3.3, "work": [vk.to_godot(Vector((0.3, 1.6, 0)))]}
    return kit


def lookout_tower():
    """A tall lookout on four splayed legs with a railed platform under a little straw roof, a ladder up
    the front, ribbons and a lantern: the village's landmark seen from the fields."""
    rng = random.Random(121)
    kit = vk.Kit("lookout_tower")
    g = kit.geo
    z_top = 4.7
    legs = []
    for sx in (-1, 1):
        for sy in (-1, 1):
            foot = Vector((sx * 1.1, sy * 1.1, -0.4))
            top = Vector((sx * 0.68, sy * 0.68, z_top + 1.65))
            vk.trim_post(g, kit, foot, top, 0.12, (0 if sy > 0 else 1), rng, sides=7, plain_foot=0.8, knob=False)
            legs.append((foot, top))
            vk.stone(g, foot + Vector((0, 0, 0.35)), (0.28, 0.25, 0.14), rng, kit.m("stone"), subdiv=1, sink=0.08,
                     half=True)

    def leg_at(i, z):
        foot, top = legs[i]
        return foot.lerp(top, (z - foot.z) / (top.z - foot.z))
    # cross bracing on every side, in two storeys
    sides = [(0, 1), (1, 3), (3, 2), (2, 0)]
    for a, b in sides:
        for z0, z1 in ((0.5, 2.5), (2.5, 4.45)):
            pole(g, kit, leg_at(a, z0), leg_at(b, z1), 0.045, tint=(0.82, 0.74, 0.64))
            pole(g, kit, leg_at(b, z0), leg_at(a, z1), 0.045, tint=(0.82, 0.74, 0.64))
        pole(g, kit, leg_at(a, 2.5), leg_at(b, 2.5), 0.05)
    # the platform
    for k in range(7):
        y = -0.95 + (k + 0.5) * 1.9 / 7
        vk.plank(g, kit, Vector((0, y, z_top)), (2.0, 0.27, 0.08), tint=(0.9, 0.82, 0.72), ao=0.85)
    for a, b in sides:
        pa, pb = leg_at(a, z_top - 0.12), leg_at(b, z_top - 0.12)
        vk.log_piece(g, pa, pb, 0.07, kit, rng, tint=(0.88, 0.8, 0.7))
    # railing: woven panels on three sides, the ladder side open
    for a, b in sides:
        pa, pb = leg_at(a, z_top), leg_at(b, z_top)
        if pa.y > 0.5 and pb.y > 0.5:
            vk.log_piece(g, leg_at(a, z_top + 0.85), leg_at(b, z_top + 0.85), 0.04, kit, rng)
            continue
        cols = 5
        for side_sgn in (1, -1):
            out = Vector(((pa.x + pb.x) * 0.5, (pa.y + pb.y) * 0.5, 0)).normalized()
            ids = []
            for i in range(2):
                row = []
                for j in range(cols + 1):
                    p = pa.lerp(pb, j / cols) + Vector((0, 0, 0.08 + 0.72 * i)) + out * (0.02 * side_sgn)
                    row.append(g.vert(p, out * side_sgn, ((pa - p).length, 0.72 * i), C((1, 0.96, 0.9), lerp(0.6, 1.0, i))))
                ids.append(row)
            for j in range(cols):
                q = (ids[0][j], ids[0][j + 1], ids[1][j + 1], ids[1][j])
                g.face(q if side_sgn > 0 else q[::-1], kit.m("wattle"))
        vk.log_piece(g, leg_at(a, z_top + 0.85), leg_at(b, z_top + 0.85), 0.045, kit, rng)
    # the roof on the legs' tops
    vk.cone_roof(g, kit, Vector((0, 0, z_top + 1.62)), 1.45, 1.35, rng, sides=20, lip=0.1)
    glow = vk.gourd_lantern(g, kit, Vector((0, 0, z_top + 1.55)), length=0.4, scale=1.15, rng=rng)
    for k in range(6):
        a = 2 * math.pi * (k + 0.5) / 6
        p = Vector((math.cos(a) * 1.3, math.sin(a) * 1.3, z_top + 1.5))
        vk.ribbon(g, p, Vector((0, 0, -1)), rng.uniform(0.9, 1.5), 0.09, kit.m("ribbon"), rng,
                  tint=RIBBON_TINTS[k % len(RIBBON_TINTS)])
    # a long banner down the front
    vk.cloth(g, Vector((0, 1.0, z_top - 0.1)), Vector((1, 0, 0)), Vector((0, 0.06, -1)), 0.62, 1.9, kit.m("cloth"),
             rng, cols=3, rows=8, fold=0.03, cell=0)
    vk.ladder(g, kit, Vector((0.55, 2.05, 0.0)), Vector((0.55, 1.0, z_top + 0.05)), rng, width=0.5)
    ground_tufts(g, kit, rng, Vector((0, 0, 0)), 1.5, 18, flowers=0.35)
    kit.meta = {"radius": 1.7, "footprint": 1.6, "height": z_top + 3.0, "lanterns": [vk.to_godot(glow)]}
    return kit


def potter_yard():
    """A potter's corner: a domed clay kiln with a smoking flue and embers in its mouth, a wheel on a
    stump, a shelf of drying painted pots under a straw lean-to, a heap of clay."""
    rng = random.Random(131)
    kit = vk.Kit("potter_yard")
    g = kit.geo
    kc = Vector((-0.95, -0.35, 0))
    prof = [(0.98, -0.3), (0.95, 0.15), (0.86, 0.5), (0.62, 0.85), (0.3, 1.05), (0.22, 1.08)]
    # (fired clay plastered with daub, smoke-darkened toward the flue)
    vk.lathe(g, prof, 18, kit.m("daub"), lambda i, t, a: C((1.0, lerp(0.9, 0.72, t), lerp(0.8, 0.62, t)),
                                                           lerp(0.55, 1.0, t) * lerp(1.0, 0.7, smoothstep(0.6, 1.0, t))),
             center=kc, rfn=lambda i, a, p: 0.03 * vk.n3(p, 3.0, 2.0))
    # the flue
    vk.lathe(g, [(0.22, 1.0), (0.2, 1.35), (0.24, 1.4), (0.17, 1.42), (0.15, 1.2)], 10, kit.m("daub"),
             lambda i, t, a: C((0.7, 0.6, 0.52), 0.65), center=kc)
    # the stoking mouth: a dark arch with embers, ringed by stones
    mouth = kc + Vector((0, 0.9, 0.0))
    vk.lathe(g, [(0.0, 0.32), (0.26, 0.3), (0.32, 0.0)], 10, kit.m("ember"), lambda i, t, a: C((1, 1, 1), 1.0),
             center=mouth + Vector((0, -0.05, 0.02)), a0=0.0, a1=math.pi)
    for k in range(7):
        a = math.pi * k / 6
        vk.stone(g, mouth + Vector((math.cos(a) * 0.4, 0.05, math.sin(a) * 0.4)), (0.11, 0.1, 0.09), rng,
                 kit.m("stone"), subdiv=1, lump=0.15, tint=(0.75, 0.68, 0.6))
    # firewood by the kiln
    for k in range(4):
        p = kc + Vector((0.95 + 0.05 * k, 0.6 + 0.16 * k, 0.07 + 0.02 * (k % 2)))
        vk.log_piece(g, p - Vector((0.3, 0, 0)), p + Vector((0.3, 0, 0)), 0.065, kit, rng, split=k % 2 == 0, sides=5)
    # the wheel
    wc = Vector((0.85, 0.65, 0))
    vk.cylinder(g, wc - Vector((0, 0, 0.2)), wc + Vector((0, 0, 0.42)), 0.2, 0.18, 8, kit.m("wood"),
                col=C((0.85, 0.76, 0.66), 0.8), cap1=True, cap_mat=kit.m("logend"))
    vk.lathe(g, [(0.0, 0.42), (0.38, 0.42), (0.4, 0.46), (0.36, 0.5), (0.0, 0.5)], 14, kit.m("stone"),
             lambda i, t, a: C((0.9, 0.88, 0.84), 0.9), center=wc)
    vk.pot(g, kit, wc + Vector((0, 0, 0.5)), "round", 0.24, 2, rng, tint=(1.0, 0.9, 0.85))
    vk.cylinder(g, wc + Vector((-0.55, 0.3, -0.1)), wc + Vector((-0.55, 0.3, 0.3)), 0.17, 0.16, 7, kit.m("wood"),
                col=C((0.85, 0.76, 0.66), 0.8), cap1=True, cap_mat=kit.m("logend"))
    # the shelf of drying pots under a lean-to
    sx0, sx1, sy = -0.4, 1.6, -1.05
    for x in (sx0, sx1):
        pole(g, kit, Vector((x, sy - 0.2, -0.3)), Vector((x, sy - 0.2, 1.75)), 0.05)
        pole(g, kit, Vector((x, sy + 0.35, -0.3)), Vector((x, sy + 0.35, 1.45)), 0.05)
    for z in (0.42, 0.95):
        vk.plank(g, kit, Vector(((sx0 + sx1) * 0.5, sy + 0.08, z)), (sx1 - sx0 + 0.25, 0.38, 0.05))
        n = 6 if z < 0.5 else 7
        for k in range(n):
            x = sx0 + 0.15 + (k + 0.5) * (sx1 - sx0 - 0.3) / n
            shape = ["cup", "round", "jug", "bowl", "storage", "amphora"][(k + int(z * 10)) % 6]
            h = {"cup": 0.14, "round": 0.24, "jug": 0.26, "bowl": 0.12, "storage": 0.25, "amphora": 0.3}[shape]
            vk.pot(g, kit, Vector((x, sy + 0.08 + rng.uniform(-0.05, 0.05), z + 0.025)), shape, h, (k + int(z * 3)) % 4,
                   rng, sides=10, rot=rng.uniform(0, 6.28))
    vk.thatch_roof(g, kit, rng, Vector((sx0 - 0.35, sy + 0.75, 1.42)), Vector((sx1 + 0.35, sy + 0.75, 1.42)),
                   Vector((sx1 + 0.35, sy - 0.55, 1.85)), Vector((sx0 - 0.35, sy - 0.55, 1.85)), courses=4, thick=0.085, tufts=2)
    vk.straw_roll(g, kit, Vector((sx0 - 0.35, sy - 0.55, 1.92)), Vector((sx1 + 0.35, sy - 0.55, 1.92)), 0.09, rng)
    # finished pots and a heap of clay
    for k, (p, shape, h) in enumerate([(Vector((0.1, 1.15, 0)), "amphora", 0.7), (Vector((0.55, 1.35, 0)), "round", 0.42),
                                       (Vector((-0.25, 1.4, 0)), "storage", 0.5), (Vector((1.55, 0.2, 0)), "jug", 0.45)]):
        vk.pot(g, kit, p, shape, h, k % 4, rng, rot=rng.uniform(0, 6.28), lid=shape == "storage",
               handle=shape == "jug")
    vk.stone(g, Vector((1.7, -0.25, 0.05)), (0.38, 0.32, 0.22), rng, kit.m("clay"), subdiv=2, lump=0.3,
             tint=(0.8, 0.52, 0.38), ao_base=0.6, sink=0.05)
    ground_tufts(g, kit, rng, Vector((0, 0, 0)), 2.2, 14, flowers=0.3,
                 avoid=lambda p: (p - kc).length < 1.3 or abs(p.y - sy) < 0.6)
    kit.meta = {"radius": 2.1, "footprint": 2.0, "height": 1.9, "chimney": vk.to_godot(kc + Vector((0, 0, 1.5))),
                "work": [vk.to_godot(wc + Vector((0, 0.6, 0)))]}
    return kit


def weaver_shed():
    """A straw lean-to over an upright loom with a half-woven striped cloth, baskets of dyed yarn and
    bolts of finished cloth."""
    rng = random.Random(141)
    kit = vk.Kit("weaver_shed")
    g = kit.geo
    for x in (-1.35, 1.35):
        pole(g, kit, Vector((x, -0.95, -0.35)), Vector((x, -0.95, 2.4)), 0.07)
        pole(g, kit, Vector((x, 0.95, -0.35)), Vector((x, 0.95, 1.95)), 0.07)
        vk.log_piece(g, Vector((x, -1.05, 2.35)), Vector((x, 1.05, 1.92)), 0.05, kit, rng)
    vk.thatch_roof(g, kit, rng, Vector((-1.65, 1.35, 1.88)), Vector((1.65, 1.35, 1.88)), Vector((1.65, -1.25, 2.48)),
                   Vector((-1.65, -1.25, 2.48)), courses=6, thick=0.09, tufts=3)
    vk.straw_roll(g, kit, Vector((-1.65, -1.25, 2.56)), Vector((1.65, -1.25, 2.56)), 0.1, rng)
    # the loom: uprights, beams, the cloth growing up from the bottom beam, warp threads above it
    ly = -0.35
    for x in (-0.7, 0.7):
        vk.trim_post(g, kit, Vector((x, ly, -0.3)), Vector((x, ly, 1.95)), 0.06, 1, rng, sides=6, plain_foot=0.3)
    vk.log_piece(g, Vector((-0.85, ly, 1.8)), Vector((0.85, ly, 1.8)), 0.05, kit, rng)
    vk.log_piece(g, Vector((-0.85, ly + 0.05, 0.45)), Vector((0.85, ly + 0.05, 0.45)), 0.055, kit, rng)
    for side_sgn in (1, -1):  # (back to back: the canopy material is one-sided)
        ids = [g.vert(Vector((x, ly + 0.02 * side_sgn, z)), Vector((0, side_sgn, 0)), ((x + 0.65) * 0.9, z * 0.9),
                      C((1, 1, 1), 0.95)) for x, z in ((-0.62, 0.48), (0.62, 0.48), (0.62, 1.22), (-0.62, 1.22))]
        g.face(ids if side_sgn > 0 else ids[::-1], kit.m("canopy"))
    for k in range(10):
        x = -0.58 + k * 1.16 / 9
        vk.cylinder(g, Vector((x, ly, 1.22)), Vector((x, ly, 1.78)), 0.006, 0.006, 3, kit.m("rope"),
                    col=C((0.95, 0.9, 0.8), 1.0), cap1=False)
    vk.log_piece(g, Vector((-0.75, ly + 0.03, 1.25)), Vector((0.75, ly + 0.03, 1.25)), 0.025, kit, rng)
    # a stool for the weaver, yarn baskets, bolts of cloth
    vk.cylinder(g, Vector((0, 0.35, -0.1)), Vector((0, 0.35, 0.42)), 0.17, 0.16, 8, kit.m("wood"),
                col=C((0.85, 0.76, 0.66), 0.8), cap1=True, cap_mat=kit.m("logend"))
    for k, (p, tint) in enumerate([(Vector((-1.0, 0.5, 0)), PAL["moss"]), (Vector((1.0, 0.45, 0)), PAL["ochre"])]):
        vk.basket(g, kit, p, rng, radius=0.26, height=0.26)
        for b in range(5):
            q = p + Vector((rng.uniform(-0.12, 0.12), rng.uniform(-0.12, 0.12), 0.26 + rng.uniform(0, 0.06)))
            vk.stone(g, q, (0.08, 0.08, 0.075), rng, kit.m("ribbon"), subdiv=1, lump=0.05,
                     tint=[tint, PAL["clay"], PAL["cream"], PAL["leaf"]][b % 4], ao_base=0.8)
    for k, (y, z) in enumerate(((-0.78, 0.1), (-0.56, 0.1), (-0.67, 0.29))):
        vk.cylinder(g, Vector((-1.25, y, z)), Vector((-0.45, y, z)), 0.1, 0.1, 9, kit.m("canopy"),
                    col=C((1, 1, 1), 0.9), cap0=True, cap1=True, cap_mat=kit.m("canopy"))
    vk.box(g, Vector((0.0, 0.0, 0.01)), (1.8, 1.5, 0.025), kit.m("reed"), col=C((1, 1, 1), 0.9))
    ground_tufts(g, kit, rng, Vector((0, 0, 0)), 1.9, 12, flowers=0.4)
    kit.meta = {"radius": 1.9, "footprint": 1.8, "height": 2.6, "work": [vk.to_godot(Vector((0, 0.55, 0)))]}
    return kit


# ---------------------------------------------------------------- clutter

def pots(asset_id, items, seed):
    rng = random.Random(seed)
    kit = vk.Kit(asset_id)
    g = kit.geo
    r = 0.0
    for shape, h, row, x, y, extra in items:
        vk.pot(g, kit, Vector((x, y, -0.02)), shape, h, row, rng, rot=rng.uniform(0, 6.28), lid=extra == "lid",
               handle=extra == "handle", tint=(rng.uniform(0.95, 1.05), rng.uniform(0.93, 1.0), rng.uniform(0.9, 1.0)))
        if extra == "fruit":
            for f in range(5):
                q = Vector((x + rng.uniform(-0.06, 0.06), y + rng.uniform(-0.06, 0.06), h * 0.75))
                vk.stone(g, q, (0.05, 0.05, 0.045), rng, kit.m("clay"), subdiv=1, lump=0.05,
                         tint=rng.choice([(1.4, 0.75, 0.3), (1.2, 0.3, 0.2), (1.3, 1.0, 0.35)]), ao_base=0.8)
        r = max(r, math.hypot(x, y) + h * 0.45)
    kit.meta = {"radius": round(r, 3)}
    return kit


def pots_a():
    return pots("pots_a", [("amphora", 0.78, 0, 0.0, 0.0, None), ("round", 0.44, 2, 0.38, 0.18, None),
                           ("cup", 0.13, 1, 0.22, 0.42, None)], 151)


def pots_b():
    return pots("pots_b", [("storage", 0.62, 3, 0.0, 0.0, "lid"), ("jug", 0.44, 1, -0.4, 0.15, "handle"),
                           ("bowl", 0.2, 0, 0.25, 0.38, "fruit")], 152)


def pots_c():
    return pots("pots_c", [("round", 0.56, 1, 0.0, 0.0, None), ("amphora", 0.42, 3, 0.4, -0.12, None),
                           ("cup", 0.12, 2, -0.3, 0.3, None), ("cup", 0.11, 0, -0.12, 0.42, None)], 153)


def pot_tall():
    return pots("pot_tall", [("amphora", 1.0, 2, 0.0, 0.0, None)], 154)


def ladder_lean():
    """A ladder leaning back against a wall or a roof (the wall is behind it, Blender -Y)."""
    rng = random.Random(161)
    kit = vk.Kit("ladder")
    vk.ladder(kit.geo, kit, Vector((0, 0.95, -0.05)), Vector((0, 0.0, 2.6)), rng)
    kit.meta = {"radius": 0.5, "footprint": 0.4, "height": 2.7}
    return kit


def screen():
    """A woven reed windbreak on a pole frame, standing by a door or round a yard."""
    rng = random.Random(171)
    kit = vk.Kit("screen")
    g = kit.geo
    W, H = 1.7, 1.45
    for x in (-W / 2, W / 2):
        vk.trim_post(g, kit, Vector((x, 0, -0.3)), Vector((x, 0, H + 0.2)), 0.05, 3, rng, sides=6, plain_foot=0.4)
    for z in (0.12, H):
        vk.log_piece(g, Vector((-W / 2, 0, z)), Vector((W / 2, 0, z)), 0.03, kit, rng)
    cols = 6
    for side_sgn in (1, -1):
        ids = []
        for i in range(2):
            row = []
            for j in range(cols + 1):
                x = -W / 2 + 0.04 + (W - 0.08) * j / cols
                y = 0.06 * math.sin(math.pi * j / cols) + 0.012 * side_sgn
                p = Vector((x, y, 0.14 + (H - 0.18) * i))
                row.append(g.vert(p, Vector((0, side_sgn, 0)), (x + W / 2, p.z), C((1, 1, 1), lerp(0.7, 1.0, i))))
            ids.append(row)
        for j in range(cols):
            q = (ids[0][j], ids[0][j + 1], ids[1][j + 1], ids[1][j])
            g.face(q[::-1] if side_sgn > 0 else q, kit.m("reed"))
    vk.ribbon(g, Vector((W / 2, 0.06, H + 0.1)), Vector((0, 0.1, -1)), 0.7, 0.07, kit.m("ribbon"), rng, tint=PAL["ochre"])
    kit.meta = {"radius": 0.9, "footprint": 0.5, "height": H + 0.3}
    return kit


def mats():
    """A woven mat on the ground with another rolled up beside it."""
    rng = random.Random(181)
    kit = vk.Kit("mats")
    g = kit.geo
    vk.box(g, Vector((0, 0, 0.012)), (1.5, 1.0, 0.024), kit.m("reed"), col=C((1, 1, 1), 0.95),
           rot=Matrix.Rotation(0.05, 3, "Z"))
    vk.cylinder(g, Vector((-0.6, -0.78, 0.1)), Vector((0.55, -0.72, 0.1)), 0.1, 0.1, 10, kit.m("reed"),
                col=C((1, 1, 1), 0.9), cap0=True, cap1=True, cap_mat=kit.m("reed"))
    for x in (-0.35, 0.3):
        vk.rope(g, Vector((x, -0.78 + 0.03 * x, 0.1)) + Vector((0, -0.105, 0)),
                Vector((x, -0.78 + 0.03 * x, 0.1)) + Vector((0, 0.105, 0)), 0.11, kit.m("rope"), segs=1, sides=6)
    kit.meta = {"radius": 0.95, "footprint": 0.9}
    return kit


def tools():
    """Tools leaning on a wall (the wall is behind, Blender -Y): a hoe, a wooden rake, a twig broom, a
    digging stick."""
    rng = random.Random(191)
    kit = vk.Kit("tools")
    g = kit.geo
    tops = [Vector((-0.45, -0.12, 1.45)), Vector((-0.12, -0.12, 1.55)), Vector((0.2, -0.12, 1.35)),
            Vector((0.48, -0.12, 1.4))]
    feet = [Vector((-0.55, 0.42, 0.0)), Vector((-0.2, 0.45, 0.02)), Vector((0.28, 0.4, 0.0)), Vector((0.62, 0.38, 0.0))]
    for k, (f, t) in enumerate(zip(feet, tops)):
        ax = (t - f).normalized()
        if k == 0:  # hoe: a stone blade lashed at the foot
            pole(g, kit, f + ax * 0.1, t, 0.022, tint=(0.95, 0.85, 0.7))
            vk.box(g, f + ax * 0.12 + Vector((0, 0.08, 0)), (0.18, 0.2, 0.03), kit.m("stone"),
                   col=C((0.7, 0.68, 0.66), 0.9), rot=Matrix.Rotation(0.4, 3, "X"))
            lash(g, kit, f + ax * 0.15, ax, 0.035)
        elif k == 1:  # rake: a crossbar with pegs at the foot
            pole(g, kit, f + ax * 0.08, t, 0.022, tint=(0.95, 0.85, 0.7))
            c = f + ax * 0.08
            vk.cylinder(g, c - Vector((0.22, 0, 0)), c + Vector((0.22, 0, 0)), 0.025, 0.025, 5, kit.m("wood"),
                        col=C((0.85, 0.76, 0.66), 0.85), cap0=True, cap1=True)
            for p in range(6):
                q = c + Vector((-0.19 + p * 0.076, 0, 0))
                vk.cylinder(g, q, q + Vector((0, 0.08, -0.08)), 0.01, 0.008, 3, kit.m("wood"),
                            col=C((0.85, 0.76, 0.66), 0.8), cap1=False)
        elif k == 2:  # broom: a bundle of twigs bound at the foot
            pole(g, kit, f + ax * 0.45, t, 0.022, tint=(0.95, 0.85, 0.7))
            vk.cylinder(g, f, f + ax * 0.5, 0.12, 0.04, 8, kit.m("thatch"), col=C((1, 0.95, 0.85), 0.9), cap0=True,
                        cap1=False)
            lash(g, kit, f + ax * 0.42, ax, 0.05)
        else:  # digging stick with a carved grip
            pole(g, kit, f, t, 0.025, tint=(0.9, 0.8, 0.66))
            vk.cylinder(g, t - ax * 0.25, t, 0.034, 0.03, 6, kit.m("trim"), col=C((1, 0.95, 0.9), 0.95), cap1=True)
    kit.meta = {"radius": 0.7, "footprint": 0.5, "height": 1.6}
    return kit


def canopy():
    """A striped linen canopy on four poles, guyed to stakes: shade over a yard."""
    rng = random.Random(201)
    kit = vk.Kit("canopy")
    g = kit.geo
    W, D = 2.6, 2.2
    corners = [Vector((-W / 2, -D / 2, 2.35)), Vector((W / 2, -D / 2, 2.35)), Vector((W / 2, D / 2, 2.05)),
               Vector((-W / 2, D / 2, 2.05))]
    for c in corners:
        pole(g, kit, Vector((c.x, c.y, -0.3)), c + Vector((0, 0, 0.1)), 0.05)
        out = Vector((c.x, c.y, 0)).normalized()
        stake = Vector((c.x, c.y, 0)) + out * 0.9
        vk.rope(g, c, stake, 0.008, kit.m("rope"), segs=2, sag=0.03)
        vk.cylinder(g, stake - Vector((0, 0, 0.2)), stake + Vector((0, 0, 0.15)), 0.025, 0.02, 4, kit.m("wood"),
                    col=C((0.85, 0.76, 0.66), 0.8))
    cols, rows = 7, 6
    # two back-to-back layers (the canopy material is opaque and one-sided)
    for side_sgn in (1, -1):
        ids = []
        for i in range(rows + 1):
            f = i / rows
            row = []
            for j in range(cols + 1):
                u = j / cols
                p = corners[0].lerp(corners[1], u).lerp(corners[3].lerp(corners[2], u), f)
                sag = math.sin(math.pi * u) * math.sin(math.pi * f) * 0.22
                p = p - Vector((0, 0, sag - 0.012 * side_sgn))
                row.append(g.vert(p, Vector((0, 0, side_sgn)), (u * W, f * D),
                                  C((1, 1, 1), 1.0 if side_sgn > 0 else 0.75, sway=0.4 * math.sin(math.pi * u) * math.sin(math.pi * f) + 0.1)))
            ids.append(row)
        for i in range(rows):
            for j in range(cols):
                q = (ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j])
                g.face(q if side_sgn > 0 else q[::-1], kit.m("canopy"))
    for k in range(6):
        p = corners[3].lerp(corners[2], (k + 0.5) / 6) - Vector((0, 0, 0.02))
        vk.ribbon(g, p, Vector((0, 0, -1)), rng.uniform(0.2, 0.32), 0.07, kit.m("ribbon"), rng,
                  tint=RIBBON_TINTS[k % len(RIBBON_TINTS)])
    kit.meta = {"radius": 1.8, "footprint": 1.4, "height": 2.5}
    return kit


def planter_log():
    """A hollowed log on its side, spilling flowers and herbs."""
    rng = random.Random(211)
    kit = vk.Kit("planter_log")
    g = kit.geo
    p0, p1 = Vector((-0.6, 0, 0.17)), Vector((0.6, 0, 0.19))
    vk.cylinder(g, p0, p1, 0.24, 0.22, 9, kit.m("wood"), col=C((0.8, 0.72, 0.62), 0.8), cap0=True, cap1=True,
                cap_mat=kit.m("logend"), cap_col=C((0.95, 0.82, 0.62)))
    vk.box(g, Vector((0, 0, 0.37)), (1.05, 0.3, 0.04), kit.m("earth"), col=C((0.6, 0.48, 0.38), 0.7))
    for k in range(9):
        p = Vector((rng.uniform(-0.45, 0.45), rng.uniform(-0.08, 0.08), 0.36))
        up = Vector((rng.uniform(-0.3, 0.3), rng.uniform(-0.3, 0.3), 1)).normalized()
        vk.tuft(g, p, up, kit.m("flowers" if k % 3 else "herbs"), rng, rng.uniform(0.3, 0.42), 0.4, cards=2, bend=0.2)
    for k in range(4):
        x = rng.uniform(-0.5, 0.5)
        vk.leaf_card(g, Vector((x, 0.22 * (1 if k % 2 else -1), 0.3)), Vector((0, (1 if k % 2 else -1), 0.3)).normalized(),
                     0.26, kit.m("ivy"), rng, bend=0.2, ao=0.85, flutter=0.6, up_hint=Vector((0, 0, 1)))
    kit.meta = {"radius": 0.7, "footprint": 0.65}
    return kit


def trough():
    """A water trough hollowed from a split log, on two stones."""
    rng = random.Random(221)
    kit = vk.Kit("trough")
    g = kit.geo
    for x in (-0.5, 0.5):
        vk.stone(g, Vector((x, 0, 0.05)), (0.2, 0.24, 0.14), rng, kit.m("stone"), subdiv=1, sink=0.04, half=True)
    p0, p1 = Vector((-0.75, 0, 0.36)), Vector((0.75, 0, 0.36))
    vk.cylinder(g, p0, p1, 0.24, 0.24, 10, kit.m("wood"), col=C((0.82, 0.74, 0.64), 0.8), cap0=True, cap1=True,
                cap_mat=kit.m("logend"), cap_col=C((0.95, 0.82, 0.62)))
    vk.box(g, Vector((0, 0, 0.52)), (1.38, 0.32, 0.02), kit.m("water"), col=C((1, 1, 1), 1.0))
    kit.meta = {"radius": 0.85, "footprint": 0.8}
    return kit


def carved_post():
    """A free-standing carved post with ribbons and a leaf finial (yard gates, lane corners)."""
    rng = random.Random(231)
    kit = vk.Kit("carved_post")
    g = kit.geo
    vk.trim_post(g, kit, Vector((0, 0, -0.35)), Vector((0, 0, 2.3)), 0.1, 0, rng, sides=8, plain_foot=0.55, knob=False)
    for k in range(3):
        a = 2 * math.pi * k / 3 + 0.3
        d = Vector((math.cos(a), math.sin(a), 0))
        base = Vector((0, 0, 2.28)) + d * 0.04
        tip = base + d * 0.22 + Vector((0, 0, 0.42))
        side = Vector((-d.y, d.x, 0))
        pts = [base - side * 0.04, base + side * 0.04, base.lerp(tip, 0.5) + side * 0.09, tip, base.lerp(tip, 0.5) - side * 0.09]
        for sgn in (1, -1):
            nrm = (d * 0.7 + Vector((0, 0, 0.3))).normalized() * sgn
            ids = [g.vert(p + nrm * 0.008, nrm, (p.x * 2 + p.y, p.z * 2), C((0.85, 0.95, 0.7), 0.9)) for p in pts]
            if sgn > 0:
                g.face([ids[0], ids[1], ids[2], ids[3]], kit.m("carved"))
                g.face([ids[0], ids[3], ids[4]], kit.m("carved"))
            else:
                g.face([ids[3], ids[2], ids[1], ids[0]], kit.m("carved"))
                g.face([ids[4], ids[3], ids[0]], kit.m("carved"))
    for k in range(3):
        a = 2 * math.pi * k / 3
        vk.ribbon(g, Vector((math.cos(a) * 0.11, math.sin(a) * 0.11, 2.05)), Vector((0, 0, -1)),
                  rng.uniform(0.6, 1.0), 0.08, kit.m("ribbon"), rng, tint=RIBBON_TINTS[(k * 2) % 6])
    for a in range(5):
        s = rng.uniform(0.1, 0.15)
        ang = 2 * math.pi * a / 5
        vk.stone(g, Vector((math.cos(ang) * 0.22, math.sin(ang) * 0.22, 0)), (s * 1.2, s, s * 0.7), rng, kit.m("stone"),
                 subdiv=1, sink=s * 0.3, half=True)
    kit.meta = {"radius": 0.35, "footprint": 0.3, "height": 2.8}
    return kit


def path_edge(asset_id="path_edge", seed=241):
    """Flat fieldstones half sunk along a path's edge: one 1.3 m run along local X."""
    rng = random.Random(seed)
    kit = vk.Kit(asset_id)
    g = kit.geo
    x = -0.62
    while x < 0.6:
        s = rng.uniform(0.16, 0.24)
        vk.stone(g, Vector((x + s, rng.uniform(-0.04, 0.04), 0.0)), (s * 1.1, s * 0.85, s * 0.32), rng,
                 kit.m("stone"), subdiv=1, lump=0.14, flat=0.5, sink=s * 0.12, half=True, tint=(1.0, 0.97, 0.9),
                 rot=Matrix.Rotation(rng.uniform(-0.3, 0.3), 3, "Z"))
        x += s * 2.0 + rng.uniform(0.02, 0.08)
    kit.meta = {"radius": 0.7, "footprint": 0.3, "length": 1.3}
    return kit


def path_edge_b():
    return path_edge("path_edge_b", 242)


def fence_low(asset_id="fence_low", gate=False):
    """A knee-high woven yard fence (2 m panels, carved posts); the gate panel swings half open."""
    rng = random.Random(251 if not gate else 253)
    kit = vk.Kit(asset_id)
    g = kit.geo
    L, H = 2.0, 0.68
    for x in (-L / 2, L / 2):
        h = H + (0.45 if gate else 0.14)
        vk.trim_post(g, kit, Vector((x, 0, -0.3)), Vector((x, 0, h)), 0.055, 2, rng, sides=6, plain_foot=0.35, knob=True)
    if gate:
        vk.log_piece(g, Vector((-L / 2 - 0.08, 0, H + 0.38)), Vector((L / 2 + 0.08, 0, H + 0.38)), 0.045, kit, rng)
        hinge = Vector((L / 2 - 0.08, 0, 0.08))
        rot = Matrix.Rotation(-1.0, 3, "Z")
        w = L - 0.18
        for side_sgn in (1, -1):
            pts = [Vector((0, 0, 0)), Vector((-w, 0, 0)), Vector((-w, 0, H * 0.85)), Vector((0, 0, H * 0.85))]
            pts = [hinge + rot @ (p + Vector((0, side_sgn * 0.02, 0))) for p in pts]
            nrm = rot @ Vector((0, side_sgn, 0))
            ids = [g.vert(p, nrm, ((p - hinge).length, p.z), C((1, 0.95, 0.9), lerp(0.7, 1.0, p.z))) for p in pts]
            g.face(ids if side_sgn > 0 else ids[::-1], kit.m("wattle"))
        vk.hang_bundle(g, kit, Vector((0, 0.05, H + 0.36)), rng, cell=1, length=0.32)
    else:
        cols = 5
        for side_sgn in (1, -1):
            def fn(i, j, side_sgn=side_sgn):
                x = lerp(-L / 2 + 0.04, L / 2 - 0.04, j / cols)
                z = lerp(0.04, H, i)
                y = side_sgn * 0.03 + 0.02 * math.sin(j * 2.2)
                return (Vector((x, y, z)), Vector((0, side_sgn, 0)), (x * side_sgn, z), C((1, 0.96, 0.9), lerp(0.6, 1.0, i)))
            vk.grid(g, 1, cols, fn, kit.m("wattle"))
            if side_sgn < 0:
                for k in range(cols):
                    f = g.faces[-cols + k]
                    g.faces[-cols + k] = f[::-1]
        pts = [Vector((x, 0.015 * math.sin(x * 3), H + 0.03)) for x in (-L / 2, -L / 4, 0, L / 4, L / 2)]
        vk.vc.tube(g, pts, [0.03] * 5, 4, kit.m("wood"), lambda i, t: C((0.85, 0.75, 0.65), 0.9), uv_scale_v=1.0)
    kit.meta = {"length": L, "radius": L / 2}
    return kit


def fence_low_gate():
    return fence_low("fence_low_gate", gate=True)


def plaza_post():
    """A tall carved post at the plaza's rim: a painted banner on a cross-arm, a gourd lantern at the
    arm's end, ribbons; strings of small lanterns run from its top to the next post."""
    rng = random.Random(271)
    kit = vk.Kit("plaza_post")
    g = kit.geo
    vk.trim_post(g, kit, Vector((0, 0, -0.4)), Vector((0, 0, 2.95)), 0.12, 0, rng, sides=8, plain_foot=0.7, knob=True)
    arm0, arm1 = Vector((-0.15, 0.02, 2.6)), Vector((0.75, 0.02, 2.6))
    vk.log_piece(g, arm0, arm1, 0.045, kit, rng, tint=(0.9, 0.84, 0.74))
    lash(g, kit, Vector((0, 0.02, 2.6)), Vector((0, 0, 1)), 0.13)
    vk.cloth(g, Vector((0.33, 0.07, 2.56)), Vector((1, 0, 0)), Vector((0, 0, -1)), 0.5, 1.35, kit.m("cloth"), rng,
             cols=3, rows=7, fold=0.03, cell=0)
    glow = vk.gourd_lantern(g, kit, arm1 - Vector((0.03, 0, 0.04)), length=0.22, rng=rng)
    for k in range(3):
        a = 2 * math.pi * k / 3 + 1.0
        vk.ribbon(g, Vector((math.cos(a) * 0.13, math.sin(a) * 0.13, 2.8)), Vector((0, 0, -1)), rng.uniform(0.7, 1.1),
                  0.08, kit.m("ribbon"), rng, tint=RIBBON_TINTS[(k * 2 + 1) % 6])
    for a in range(6):
        s_ = rng.uniform(0.12, 0.17)
        ang = 2 * math.pi * a / 6
        vk.stone(g, Vector((math.cos(ang) * 0.26, math.sin(ang) * 0.26, 0)), (s_ * 1.2, s_, s_ * 0.7), rng,
                 kit.m("stone"), subdiv=1, sink=s_ * 0.3, half=True)
    kit.meta = {"radius": 0.45, "footprint": 0.35, "height": 3.2, "lanterns": [vk.to_godot(glow)],
                "hook": vk.to_godot(Vector((0, 0, 2.9)))}
    return kit


def gourd_small():
    """A small gourd lantern on a short cord: strung on lines across the plaza (origin = hang point)."""
    rng = random.Random(281)
    kit = vk.Kit("gourd_small")
    glow = vk.gourd_lantern(kit.geo, kit, Vector((0, 0, 0)), length=0.12, scale=0.62, rng=rng)
    kit.meta = {"radius": 0.1, "glow": vk.to_godot(glow)}
    return kit


# ---------------------------------------------------------------- the meadow

def meadow(asset_id, cell, height, width, cards, seed, bend=0.4):
    rng = random.Random(seed)
    kit = vk.Kit(asset_id)
    vk.atlas_clump(kit.geo, kit, Vector((0, 0, 0)), cell, rng, height, width, cards=cards, bend=bend)
    kit.meta = {"radius": width * 0.5, "height": height}
    return kit


def meadow_grass():
    return meadow("meadow_grass", 0, 0.95, 0.85, 3, 261, bend=0.5)


def meadow_daisy():
    return meadow("meadow_daisy", 1, 0.62, 0.62, 3, 262)


def meadow_buttercup():
    return meadow("meadow_buttercup", 2, 0.58, 0.62, 3, 263)


def meadow_lupin():
    return meadow("meadow_lupin", 3, 0.9, 0.62, 2, 264)


BUILDERS = {
    "granary": granary, "drying_shelter": drying_shelter, "lookout_tower": lookout_tower,
    "potter_yard": potter_yard, "weaver_shed": weaver_shed,
    "pots_a": pots_a, "pots_b": pots_b, "pots_c": pots_c, "pot_tall": pot_tall,
    "ladder": ladder_lean, "screen": screen, "mats": mats, "tools": tools, "canopy": canopy,
    "planter_log": planter_log, "trough": trough, "carved_post": carved_post,
    "path_edge": path_edge, "path_edge_b": path_edge_b, "fence_low": fence_low, "fence_low_gate": fence_low_gate,
    "meadow_grass": meadow_grass, "meadow_daisy": meadow_daisy, "meadow_buttercup": meadow_buttercup,
    "meadow_lupin": meadow_lupin, "plaza_post": plaza_post, "gourd_small": gourd_small,
}

# premium buildings: these now come from kit_work.py (the functions above are the old models)
import kit_work  # noqa: E402
for _id in ("granary", "drying_shelter", "lookout_tower", "potter_yard", "weaver_shed", "canopy", "screen", "fence_low", "fence_low_gate"):
    BUILDERS[_id] = kit_work.BUILDERS[_id]

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    # premium props: these now come from pa_pottery.py, pa_carved.py, pa_totem.py, pa_wood.py and pa_gate_totems.py; a full rebuild must not overwrite them (name one explicitly to get the old model)
    ids = argv or [k for k in BUILDERS if k not in {"pots_a", "pots_b", "pots_c", "pot_tall", "plaza_post", "carved_post", "gourd_small", "planter_log"}]
    vk.vc.reset()
    meta = {}
    for i in ids:
        kit = BUILDERS[i]()
        meta[i] = kit.export()
    vk.write_meta(meta)
