"""Round huts and the long hall of the Bloom village: daub walls with a woven wattle band under the
eaves, carved posts, a ring beam, and a thick domed living roof (moss, grass, flowers, trailing ivy)
over a straw thatch lip. Doors face Blender +Y (Godot -Z, a node's forward).

blender -b --python art/blender/village/huts.py [-- id ...]
"""
import math
import random
import sys
import os

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import vk  # noqa: E402
from vk import C, Vector, lerp, smoothstep  # noqa: E402

DOOR_W = 1.05
DOOR_H = 1.78
DAUB_TOP = 1.42  # cream daub below, the woven wattle band from here up to the eave
WIN_Z = 1.66     # window centre, in the wattle band


class Footprint:
    """An ellipse (a along X, b along Y) with offsets along its outward normal."""

    def __init__(self, a, b):
        self.a, self.b = a, b

    def e(self, th):
        return Vector((self.a * math.cos(th), self.b * math.sin(th), 0))

    def n(self, th):
        return Vector((self.b * math.cos(th), self.a * math.sin(th), 0)).normalized()

    def t(self, th):
        return Vector((-self.a * math.sin(th), self.b * math.cos(th), 0)).normalized()

    def p(self, th, d, z):
        return self.e(th) + self.n(th) * d + Vector((0, 0, z))

    def speed(self, th):
        return math.hypot(self.a * math.sin(th), self.b * math.cos(th))

    def arc(self, t0, t1, steps=64):
        s = 0.0
        for k in range(steps):
            a = lerp(t0, t1, (k + 0.5) / steps)
            s += self.speed(a) * (t1 - t0) / steps
        return s


def runs_between_doors(fp, doors):
    """Wall runs (theta0, theta1) between door gaps; doors = list of (theta, width)."""
    gaps = []
    for th, w in doors:
        half = (w * 0.5 + 0.02) / fp.speed(th)
        gaps.append((th - half, th + half))
    gaps.sort()
    runs = []
    for i, (g0, g1) in enumerate(gaps):
        n0 = gaps[(i + 1) % len(gaps)][0]
        if i == len(gaps) - 1:
            n0 += 2 * math.pi
        runs.append((g1, n0))
    return runs, gaps


def window(g, kit, fp, th, zc, w, h, rng):
    """A small window in the wall at angle th: a glowing opening (the interior material), a pole frame
    with a sill, and a lattice of thin sticks."""
    n = fp.n(th)
    t = fp.t(th)
    up = Vector((0, 0, 1))
    c = fp.p(th, 0.01, zc)
    # the opening: a panel just proud of the wattle, darker at the rim (depth)
    rows, cols = 3, 4
    ids = []
    for i in range(rows + 1):
        row = []
        for j in range(cols + 1):
            u = j / cols - 0.5
            v = i / rows - 0.5
            rim = max(abs(u) * 2, abs(v) * 2)
            p = c + t * (u * w) + up * (v * h) + n * 0.004
            row.append(g.vert(p, n, (u * w + 0.5, v * h + zc), C((1, 1, 1), lerp(1.0, 0.55, rim))))
        ids.append(row)
    for i in range(rows):
        for j in range(cols):
            g.face((ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j]), kit.m("interior"))
    # frame: two jambs, a lintel and a deeper sill
    fr = 0.035
    o = n * 0.045
    corners = [c - t * (w * 0.5 + fr) - up * (h * 0.5 + fr), c + t * (w * 0.5 + fr) - up * (h * 0.5 + fr),
               c + t * (w * 0.5 + fr) + up * (h * 0.5 + fr), c - t * (w * 0.5 + fr) + up * (h * 0.5 + fr)]
    for k in range(4):
        a, b = corners[k] + o, corners[(k + 1) % 4] + o
        ext = (b - a).normalized() * 0.06
        vk.cylinder(g, a - ext, b + ext, fr * (1.4 if k == 0 else 1.0), fr * (1.4 if k == 0 else 1.0), 5,
                    kit.m("wood"), col=C((0.85, 0.78, 0.7), 0.75), cap0=True, cap1=True, frame=n)
    # lattice: two uprights and a cross bar, lashed
    for f in (-0.17, 0.17):
        vk.cylinder(g, c + t * (w * f) - up * (h * 0.5) + n * 0.03, c + t * (w * f) + up * (h * 0.5) + n * 0.03,
                    0.012, 0.012, 4, kit.m("wood"), col=C((0.7, 0.62, 0.52), 0.7), cap1=False, frame=n)
    vk.cylinder(g, c - t * (w * 0.5) + up * (h * 0.08) + n * 0.035, c + t * (w * 0.5) + up * (h * 0.08) + n * 0.035,
                0.012, 0.012, 4, kit.m("wood"), col=C((0.7, 0.62, 0.52), 0.7), cap1=False, frame=n)


def roundhouse(asset_id, a, b, wall_h, roof_h, overhang, doors, seed, banner_cells=(0,),
               ribs=(), lanterns_per_door=2, roof_seg=None, windows=()):
    rng = random.Random(seed)
    kit = vk.Kit(asset_id)
    g = kit.geo
    fp = Footprint(a, b)
    runs, gaps = runs_between_doors(fp, doors)
    perim = fp.arc(0, 2 * math.pi, 256)
    sseed = rng.uniform(0, 100)
    daub_tint = (1.0, rng.uniform(0.95, 1.0), rng.uniform(0.9, 1.0))
    meta = {"radius": round(max(a, b) + overhang, 3), "a": a + overhang, "b": b + overhang,
            "wall": [a, b], "height": round(wall_h + roof_h, 3), "doors": [], "lights": [], "lanterns": []}

    # ---- walls: daub below, a recessed wattle band under the eaves, dark interior inside
    daub_rows = [-0.4, 0.05, 0.45, 0.85, 1.2, DAUB_TOP]
    wat_rows = [DAUB_TOP, (DAUB_TOP + wall_h) * 0.5, wall_h + 0.1]

    def daub_d(th, z):
        lump = 0.03 * vk.fbm((math.cos(th) * a, math.sin(th) * b, z), 0.9, sseed, 3)
        return 0.06 - 0.025 * smoothstep(0.0, DAUB_TOP, z) + lump

    def daub_col(th, z):
        dirt = smoothstep(0.42, 0.05, z + 0.12 * vk.n3((th * 4, z, 0), 1.0, sseed))
        tint = tuple(lerp(daub_tint[k], (0.72, 0.62, 0.5)[k], dirt * 0.7) for k in range(3))
        ao = lerp(0.62, 1.0, smoothstep(-0.3, 0.35, z)) * lerp(1.0, 0.85, smoothstep(DAUB_TOP - 0.3, DAUB_TOP, z))
        return C(tint, ao)

    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        segs = max(3, int(L / 0.32))
        ths = [lerp(t0, t1, j / segs) for j in range(segs + 1)]
        us = [fp.arc(t0, th, 8) for th in ths]
        # daub (outer)
        vk.grid(g, len(daub_rows) - 1, segs, lambda i, j: (
            fp.p(ths[j], daub_d(ths[j], daub_rows[i]), daub_rows[i]), fp.n(ths[j]), (us[j], daub_rows[i]),
            daub_col(ths[j], daub_rows[i])), kit.m("daub"))
        # daub ledge (top of the daub, up to the recessed wattle)
        vk.grid(g, 1, segs, lambda i, j: (
            fp.p(ths[j], daub_d(ths[j], DAUB_TOP) if i == 0 else -0.03, DAUB_TOP + 0.03 * i), Vector((0, 0, 1)),
            (us[j], 0.1 * i), C(daub_tint, 0.85)), kit.m("daub"))
        # wattle band
        vk.grid(g, len(wat_rows) - 1, segs, lambda i, j: (
            fp.p(ths[j], -0.03 + 0.008 * math.sin(ths[j] * 40), wat_rows[i] + (0.03 if i == 0 else 0)), fp.n(ths[j]),
            (us[j], wat_rows[i]), C((1, 1, 1), lerp(0.9, 0.7, i / 2))), kit.m("wattle"))
        # interior (inside of the wall), facing inward
        vk.grid(g, 1, segs, lambda i, j: (
            fp.p(ths[segs - j], -0.2, -0.05 + i * (wall_h + 0.1)), -fp.n(ths[segs - j]),
            (us[segs - j], i * wall_h), C((1, 1, 1), lerp(0.6, 1.0, i))), kit.m("interior"))
        # jambs at the run ends: close the wall thickness
        for th, sgn in ((t0, -1), (t1, 1)):
            tn = fp.t(th) * sgn
            ids = []
            for d, z in ((daub_d(th, 0.0), -0.4), (-0.2, -0.4), (-0.2, wall_h + 0.05), (daub_d(th, 1.3), wall_h + 0.05)):
                ids.append(g.vert(fp.p(th, d, z), tn, (d, z), C(daub_tint, 0.7 if z > 0 else 0.6)))
            g.face(ids if sgn > 0 else ids[::-1], kit.m("daub"))

    # ---- floor inside (dark, catches the hearth glow at night)
    floor_r = [(0.0, 0.03), (1.0, 0.03)]
    vk.grid(g, 1, 24, lambda i, j: (
        fp.p(2 * math.pi * j / 24, -0.2, 0.0) * (i * 1.0) + Vector((0, 0, 0.03)) if i else Vector((0, 0, 0.03)),
        Vector((0, 0, 1)), (j / 24, i), C((0.6, 0.5, 0.4), 0.5)), kit.m("interior"))

    # ---- doors: carved posts, a lintel, wattle over the door, a tied-back cloth, a threshold
    for k, (th, w) in enumerate(doors):
        half = (w * 0.5 + 0.02) / fp.speed(th)
        c_out = fp.n(th)
        tn = fp.t(th)
        center = fp.e(th)
        # wattle above the lintel, outside and inside
        for d, flip in ((-0.03, False), (-0.2, True)):
            pts = [fp.p(th - half, d, DOOR_H + 0.08), fp.p(th + half, d, DOOR_H + 0.08),
                   fp.p(th + half, d, wall_h + 0.1), fp.p(th - half, d, wall_h + 0.1)]
            nn = -c_out if flip else c_out
            ids = [g.vert(p, nn, (p.x + p.y, p.z), C((1, 1, 1), 0.55)) for p in pts]
            g.face(ids[::-1] if flip else ids, kit.m("wattle" if not flip else "interior"))
        for sgn in (-1, 1):
            base = fp.p(th + sgn * half, 0.04, -0.4)
            top = base + Vector((0, 0, wall_h + 0.6))
            vk.cylinder(g, base, top, 0.17, 0.15, 8, kit.m("carved"),
                        col=lambda f, an: C((1, 0.96, 0.9), lerp(0.55, 1.0, smoothstep(0.0, 0.25, f))),
                        cap1=True, rings=3, frame=c_out)
            # a carved knob on top
            vk.lathe(g, [(0.15, 0.0), (0.19, 0.07), (0.15, 0.17), (0.06, 0.24), (0.0, 0.26)], 8, kit.m("carved"),
                     lambda i, t, an: C((1, 0.95, 0.85), 0.9), center=top)
        lin0 = fp.p(th - half, 0.07, DOOR_H + 0.06) - tn * 0.25
        lin1 = fp.p(th + half, 0.07, DOOR_H + 0.06) + tn * 0.25
        vk.log_piece(g, lin0, lin1, 0.075, kit, rng, tint=(0.9, 0.85, 0.8))
        # cloth: hangs from the lintel, tied back to one side
        cell = banner_cells[k % len(banner_cells)]
        side = 1 if rng.random() < 0.5 else -1
        vk.cloth(g, center + c_out * 0.14 + Vector((0, 0, DOOR_H + 0.02)), tn * side, Vector((0, 0, -1)),
                 w + 0.12, DOOR_H - 0.12, kit.m("cloth"), rng, cols=6, rows=8, fold=0.035, gather=0.55,
                 cell=cell)
        # threshold slab and stepping stones
        vk.box(g, center + c_out * 0.42 + Vector((0, 0, -0.04)), (w + 0.2, 0.62, 0.14), kit.m("stone"),
               col=C((0.95, 0.92, 0.86), 0.9), rot=vk.Matrix.Rotation(th - math.pi / 2, 3, "Z"))
        for s in range(2):
            vk.stone(g, center + c_out * (1.05 + 0.55 * s) + tn * rng.uniform(-0.2, 0.2),
                     (0.26, 0.22, 0.07), rng, kit.m("stone"), subdiv=1, lump=0.15, sink=0.02)
        door_pos = center + c_out * 0.9
        meta["doors"].append({"pos": vk.to_godot(door_pos), "out": vk.to_godot(c_out)})
        meta["lights"].append({"pos": vk.to_godot(center - c_out * 0.9 + Vector((0, 0, 1.0))), "kind": "hearth"})
        # gourd lanterns either side of the door, hanging under the eave
        for sgn in ((-1, 1) if lanterns_per_door == 2 else (side * -1,)):
            hp = center + c_out * 0.42 + tn * sgn * (w * 0.5 + 0.42) + Vector((0, 0, wall_h - 0.05))
            glow = vk.gourd_lantern(g, kit, hp, length=rng.uniform(0.22, 0.34), scale=rng.uniform(0.95, 1.1), rng=rng)
            # a short hanger stick into the eave
            vk.rope(g, hp, hp + Vector((0, 0, 0.18)), 0.012, kit.m("wood"), segs=1, sides=4, col=C((0.7, 0.6, 0.5), 0.6))
            meta["lanterns"].append(vk.to_godot(glow))

    # ---- small lattice windows between the posts (the hearth glows through them at night)
    post_ths = []
    for t0, t1 in runs:
        n = max(1, int(round(fp.arc(t0, t1) / 1.35)))
        post_ths += [lerp(t0, t1, (k + 0.5) / n) for k in range(n)]
    post_ths.sort()
    meta["windows"] = []
    for want in windows:
        # the gap between two posts nearest the wanted angle, away from the doors
        best = None
        for k in range(len(post_ths)):
            a0, a1 = post_ths[k], post_ths[(k + 1) % len(post_ths)] + (2 * math.pi if k == len(post_ths) - 1 else 0)
            mid = (a0 + a1) * 0.5
            if any(g0 - 0.15 < mid % (2 * math.pi) < g1 + 0.15 for g0, g1 in gaps):
                continue
            d = abs(math.atan2(math.sin(mid - want), math.cos(mid - want)))
            if best is None or d < best[0]:
                best = (d, mid)
        if best is None:
            continue
        th = best[1]
        window(g, kit, fp, th, WIN_Z, 0.46, 0.36, rng)
        meta["windows"].append({"pos": vk.to_godot(fp.p(th, 0.05, WIN_Z)), "out": vk.to_godot(fp.n(th))})

    # ---- posts around the wall
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        n = max(1, int(round(L / 1.35)))
        for k in range(n):
            f = (k + 0.5) / n
            th = lerp(t0, t1, f)
            base = fp.p(th, 0.07, -0.4)
            lean = fp.n(th) * rng.uniform(-0.02, 0.03) + fp.t(th) * rng.uniform(-0.03, 0.03)
            top = base + Vector((0, 0, wall_h + 0.5)) + lean
            r = rng.uniform(0.12, 0.14)
            tint = (rng.uniform(0.85, 1.0), rng.uniform(0.82, 0.95), rng.uniform(0.75, 0.9))
            vk.cylinder(g, base, top, r * 1.08, r, 7, kit.m("carved"),
                        col=lambda f, an, tint=tint: C(tint, lerp(0.5, 1.0, smoothstep(0.0, 0.3, f)) * lerp(1.0, 0.7, smoothstep(0.75, 1.0, f))),
                        cap1=True, rings=2, frame=fp.n(th))

    # ---- ring beam on the wall top
    pts = []
    N = max(36, int(perim / 0.65))
    for k in range(N + 1):
        th = 2 * math.pi * k / N
        pts.append(fp.p(th, 0.03, wall_h + 0.12))
    vk.vc.tube(g, pts, [0.09] * len(pts), 6, kit.m("wood"), lambda i, t: C((0.85, 0.8, 0.75), 0.55),
               uv_scale_v=1.0, u_tiles=1)

    # ---- base stones
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        n = int(L / 0.75)
        for k in range(n):
            th = lerp(t0, t1, (k + rng.uniform(0.2, 0.8)) / n)
            if rng.random() < 0.35:
                continue
            s = rng.uniform(0.14, 0.27)
            vk.stone(g, fp.p(th, 0.14 + s * 0.4, 0.0), (s * 1.3, s, s * 0.9), rng, kit.m("stone"), subdiv=1,
                     sink=s * 0.2, half=True, flat=0.6, tint=(1.0, 0.95, 0.86))

    # ---- flowers, grass and ferns at the foot of the wall (the village keeps its own garden)
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        for k in range(int(L / 0.55)):
            th = lerp(t0, t1, rng.random())
            d = rng.uniform(0.25, 0.75)
            mat = "flowers" if rng.random() < 0.45 else "grass"
            vk.tuft(g, fp.p(th, d, -0.02), Vector((0, 0, 1)), kit.m(mat), rng, rng.uniform(0.3, 0.5),
                    rng.uniform(0.4, 0.55), cards=2, bend=0.25, ao0=0.5)

    # ---- roof: straw thatch lip and soffit, then the living dome
    A, B = a + overhang, b + overhang
    z_e = wall_h + 0.05
    seg = roof_seg or max(40, int(perim / 0.42))
    p_exp, q_exp = 2.1, 1.55
    rseed = sseed + 7

    # The living dome sits inside the thatch roll, so a golden rim of straw rings it seen from above.
    RA, RB = A - 0.17, B - 0.17

    def dome_xy(th, s):
        # point on the roof at angle th and fraction s (1 = inside the thatch roll, 0 = apex)
        return Vector((RA * math.cos(th) * s, RB * math.sin(th) * s, 0))

    def roof_z(s):
        s = min(max(s, 0.0), 1.0)
        phi = math.acos(s ** (p_exp / 2))
        return z_e + 0.36 + roof_h * math.sin(phi) ** (2 / q_exp)

    def lumps(th, s):
        p = dome_xy(th, s)
        cush = vk.fbm((p.x, p.y, 0), 0.45, rseed, 3)
        return 0.2 * cush + 0.06 * vk.n3((p.x, p.y, 0), 1.8, rseed + 1)

    # thatch: soffit (underside, from the wall top out to the lip) and the outer lip
    def jag(j):
        return 0.06 * math.sin(j * 2.7) + 0.04 * math.sin(j * 5.1 + 1.0)
    thatch_rows = [  # (offset from the wall line, z): soffit, then the fat straw roll round the moss
        (-0.1, wall_h + 0.2), (overhang * 0.55, z_e - 0.1), (overhang - 0.02, z_e - 0.3),
        (overhang + 0.12, z_e - 0.04), (overhang + 0.12, z_e + 0.2), (overhang - 0.06, z_e + 0.37),
    ]

    def thatch_fn(i, j):
        th = 2 * math.pi * j / seg
        d, z = thatch_rows[i]
        if i == 2:
            z += jag(j)
        p = fp.p(th, d, z)
        n_out = fp.n(th)
        n = (Vector((0, 0, -1)) * (1.0 if i < 2 else 0.2) + n_out * (0.2 if i < 2 else 1.0)).normalized()
        if i == 5:
            n = (n_out * 0.4 + Vector((0, 0, 1))).normalized()
        ao = [0.42, 0.55, 0.8, 1.0, 1.0, 0.92][i]
        return p, n, (fp.arc(0, th, 16) if j < seg else perim, i * 0.25), C((1, 0.96, 0.9), ao)
    vk.grid(g, len(thatch_rows) - 1, seg, thatch_fn, kit.m("thatch"))

    # the dome: rows from just above the lip to the apex
    rows = 13
    v0 = len(g.co)
    f0 = len(g.faces)

    def s_of(i):
        return lerp(1.0, 0.0, (i / rows) ** 0.85)

    def roof_fn(i, j):
        th = 2 * math.pi * j / seg
        s = s_of(i)
        if i == 0:
            p = fp.p(th, overhang - 0.19, z_e + 0.33)  # tucked in behind the top of the roll
        else:
            p = dome_xy(th, s)
            p.z = roof_z(s) + lumps(th, s) * smoothstep(0.0, 0.25, 1 - s + 0.1)
        u = A * math.cos(th), B * math.sin(th)
        ao = lerp(0.82, 1.0, smoothstep(1.0, 0.6, s))
        q = dome_xy(th, s)
        patch = vk.fbm((q.x, q.y, 3.0), 0.5, rseed + 9, 2)
        moss = (0.74, 0.86, 0.56)
        meadow = (1.16, 1.06, 0.72)
        k = smoothstep(-0.25, 0.3, patch)
        tint = tuple(lerp(moss[c], meadow[c], k) for c in range(3))
        sun = smoothstep(0.6, 0.0, s) * 0.12  # the crown is a little sun-bleached
        tint = (tint[0] + sun, tint[1] + sun * 0.8, tint[2] + sun * 0.2)
        return p, Vector((0, 0, 1)), (p.x, p.y), C(tint, ao)
    idx = vk.grid(g, rows, seg, roof_fn, kit.m("roof"))
    vk.smooth_normals(g, v0, f0)
    for row in idx:
        nn = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = nn
        g.no[row[-1]] = nn

    def roof_point(th, s):
        p = dome_xy(th, s)
        p.z = roof_z(s) + lumps(th, s) * smoothstep(0.0, 0.25, 1 - s + 0.1)
        # surface normal by finite differences
        e = 0.01
        pa = dome_xy(th + e, s)
        pa.z = roof_z(s) + lumps(th + e, s) * smoothstep(0.0, 0.25, 1 - s + 0.1)
        s2 = max(s - e, 0.0)
        pb = dome_xy(th, s2)
        pb.z = roof_z(s2) + lumps(th, s2) * smoothstep(0.0, 0.25, 1 - s2 + 0.1)
        n = (pa - p).cross(pb - p)
        if n.z < 0:
            n = -n
        return p, n.normalized() if n.length > 1e-9 else Vector((0, 0, 1))

    # ribs (bent poles over the hall)
    for x in ribs:
        pts = []
        for k in range(17):
            y = lerp(-RB * 0.98, RB * 0.98, k / 16)
            s = math.sqrt((x / RA) ** 2 + (y / RB) ** 2)
            if s >= 1.0:
                continue
            pts.append(Vector((x, y, roof_z(s) + 0.1)))
        vk.vc.tube(g, pts, [0.07] * len(pts), 6, kit.m("wood"), lambda i, t: C((0.8, 0.75, 0.7), 0.85),
                   uv_scale_v=1.0, u_tiles=1)

    # chimney pot at the apex (smoke rises from here)
    apex = Vector((0, 0, roof_z(0.0) + lumps(0, 0.0)))
    vk.lathe(g, [(0.24, -0.25), (0.26, 0.05), (0.2, 0.22), (0.15, 0.3), (0.17, 0.36), (0.13, 0.37), (0.12, 0.2)],
             10, kit.m("clay"), lambda i, t, an: C((0.95, 0.85, 0.75), lerp(0.7, 1.0, t)), center=apex)
    meta["chimney"] = vk.to_godot(apex + Vector((0, 0, 0.4)))
    meta["lights"].append({"pos": vk.to_godot(Vector((0, 0, 1.1))), "kind": "inside"})

    # ---- living roof: grass tufts, flower patches, small blossoms on the crown, trailing ivy
    area = math.pi * A * B * 1.25
    n_grass = int(area * 2.6)
    n_flow = int(area * 2.6)
    for k in range(n_grass + n_flow):
        flower = k >= n_grass
        th = rng.uniform(0, 2 * math.pi)
        s = math.sqrt(rng.uniform(0.0, 1.0)) * 0.97
        if flower:
            # flowers gather in patches
            p0, _ = roof_point(th, s)
            if vk.n3((p0.x, p0.y, 0), 0.7, rseed + 4) < -0.05:
                continue
        p, n = roof_point(th, s)
        up = (n * 0.55 + Vector((0, 0, 0.45))).normalized()
        if s > 0.93:
            # a little grass leaning out over the straw roll
            up = (n * 0.6 + fp.n(th) * 0.35).normalized()
        if flower:
            vk.tuft(g, p - n * 0.04, up, kit.m("flowers"), rng, 0.34, 0.42, cards=2, bend=0.15, ao0=0.6)
        else:
            h = lerp(0.42, 0.32, s) * rng.uniform(0.8, 1.25)
            vk.tuft(g, p - n * 0.05, up, kit.m("roof_grass"), rng, h * 1.35, 0.6, cards=2, bend=0.2, ao0=0.55)
    # small cushions of blossom nestled in the moss, gathered in drifts (not big white blobs)
    placed = 0
    for k in range(int(area * 8.0)):
        if placed >= int(area * 2.6) + 6:
            break
        th = rng.uniform(0, 2 * math.pi)
        s = math.sqrt(rng.uniform(0.02, 0.9))
        p, n = roof_point(th, s)
        if vk.n3((p.x, p.y, 1.0), 0.9, rseed + 11) < 0.12:
            continue
        placed += 1
        for c in range(rng.choice((1, 2, 2, 3))):
            q = p + vk.vc.rand_unit(rng) * 0.09
            q = q - n * n.dot(q - p)
            vk.leaf_card(g, q + n * 0.05, (n * 1.6 + vk.vc.rand_unit(rng) * 0.4).normalized(), rng.uniform(0.2, 0.3),
                         kit.m("blossom"), rng, bend=0.05, ao=0.92, flutter=0.3)
    # ivy strands down over the eave (not in front of doors)
    n_ivy = int(perim / 2.2)
    for k in range(n_ivy):
        th = rng.uniform(0, 2 * math.pi)
        if any(g0 - 0.25 < th < g1 + 0.25 or g0 - 0.25 < th + 2 * math.pi < g1 + 0.25 for g0, g1 in gaps):
            continue
        top = fp.p(th, overhang + 0.06, z_e + 0.1)
        length = rng.uniform(0.6, 1.5)
        n_c = int(length / 0.14)
        for c in range(n_c):
            f = c / max(n_c - 1, 1)
            q = top + fp.n(th) * (0.04 + 0.03 * math.sin(c)) + fp.t(th) * (0.06 * math.sin(c * 1.7 + k)) \
                - Vector((0, 0, length * f))
            vk.leaf_card(g, q, (fp.n(th) + vk.vc.rand_unit(rng) * 0.35).normalized(), rng.uniform(0.3, 0.4),
                         kit.m("ivy"), rng, bend=0.15 + 0.3 * f, ao=lerp(0.85, 0.6, f), flutter=0.8,
                         up_hint=Vector((0, 0, 1)))
    meta["footprint"] = round(max(a, b) + 0.35, 3)
    meta["eave"] = round(z_e, 3)  # height of the thatch lip at the eave radius (a, b)
    kit.meta = meta
    return kit


def hut_small():
    return roundhouse("hut_small", 2.35, 2.35, 2.05, 1.85, 0.55, [(math.pi / 2, DOOR_W)], seed=3,
                      banner_cells=(0,), windows=(-0.25, -math.pi / 2 - 0.4))


def hut_medium():
    return roundhouse("hut_medium", 2.95, 2.95, 2.15, 2.2, 0.62, [(math.pi / 2, DOOR_W)], seed=7,
                      banner_cells=(1,), windows=(-0.2, math.pi + 0.2, -math.pi / 2))


def hut_large():
    return roundhouse("hut_large", 3.6, 3.6, 2.25, 2.55, 0.7, [(math.pi / 2, DOOR_W + 0.1)], seed=13,
                      banner_cells=(2,), windows=(-0.15, math.pi + 0.15, -math.pi / 2))


def hall():
    a, b = 6.4, 3.6
    doors = []
    for x in (-2.5, 2.5):
        th = math.acos(x / a)
        doors.append((th, DOOR_W + 0.2))
    return roundhouse("hall", a, b, 2.4, 2.7, 0.8, doors, seed=21, banner_cells=(0, 3), ribs=(-3.6, -1.2, 1.2, 3.6),
                      windows=(0.0, math.pi, math.pi / 2, -0.6, -math.pi + 0.6))


BUILDERS = {"hut_small": hut_small, "hut_medium": hut_medium, "hut_large": hut_large, "hall": hall}

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    ids = argv or list(BUILDERS)
    vk.vc.reset()
    meta = {}
    for i in ids:
        kit = BUILDERS[i]()
        meta[i] = kit.export()
    vk.write_meta(meta)
