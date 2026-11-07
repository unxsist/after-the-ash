"""The premium round house (buildings part): a heavy golden thatch skirt of combed straw swaths (hair cards) over a stepped body, a thick lumpy living
turf mound on it, hewn timber per unit, daub panels between the posts, a stone base of individual stones in courses.

`build()` takes the same options as huts.roundhouse() and writes the same anchors. Everything is part by part, each part with its own
random stream, so a stage shows the same posts, stones and bundles as the finished house: stage 0..3 grow into it.
See the working notes Concept: art/inbox/buildings_hut_gamecam/, art/inbox/buildings_hut_turnaround/.

The roof is the asset: at the village camera (37 px per metre) a 7 m roof is 260 px, and it's what the eye reads:
  drip edge, rows of straw swaths       the skirt, gold, with soft course lines; 45 degrees to the camera, so it reads as a wide ring
  sod lip, cushions, wisps, blossom     the mound: big light and dark groups, not noise; blossom only in drifts at the rim
  crossed timbers on a straw topknot    the top of the silhouette
"""
import json
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

import vk  # noqa: E402
from vk import C, Matrix, Vector, lerp, smoothstep  # noqa: E402

DOOR_W = 1.05
DOOR_H = 1.78
DAUB_TOP = 1.5   # cream daub below, the woven wattle band from here up to the eave
WIN_Z = 1.66     # window centre, in the wattle band
STAGES = ("staked", "frame", "walls", "roof")
L_TURF = 1.14    # metres up the slope from the drip edge to the sods: the straw ring's width


# ---------------------------------------------------------------- the plan of the walls (shared with huts.py)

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
    if not gaps:
        return [(0.0, 2 * math.pi)], []
    runs = []
    for i, (g0, g1) in enumerate(gaps):
        n0 = gaps[(i + 1) % len(gaps)][0]
        if i == len(gaps) - 1:
            n0 += 2 * math.pi
        runs.append((g1, n0))
    return runs, gaps


# ---------------------------------------------------------------- the kit: parts, AO

class HutKit(vk.Kit):
    """A vk.Kit that remembers which faces are which part (for the geometry report) and bakes real AO on the way out."""

    def __init__(self, asset_id, ao_samples=48):
        super().__init__(asset_id)
        self.parts = []
        self.ao_samples = ao_samples
        self.shape = {}

    def part(self, name):
        self.parts.append((name, len(self.geo.faces)))

    def sub_geo(self, f0, f1, keep=None):
        src = self.geo
        out = vk.Geo(vk.SURFACES)
        remap = {}
        for f, m in zip(src.faces[f0:f1], src.fmat[f0:f1]):
            if keep is not None and not keep(m):
                continue
            ids = []
            for i in f:
                if i not in remap:
                    remap[i] = len(out.co)
                    out.co.append(src.co[i])
                    out.no.append(src.no[i])
                    out.uv.append(src.uv[i])
                    out.col.append(src.col[i])
                ids.append(remap[i])
            out.faces.append(tuple(ids))
            out.fmat.append(m)
        return out, remap

    def part_objects(self):
        """One Blender object per part, for report.check and the rig. Parts of the same name are merged."""
        spans = {}
        ends = [p[1] for p in self.parts[1:]] + [len(self.geo.faces)]
        for (name, f0), f1 in zip(self.parts, ends):
            spans.setdefault(name, []).append((f0, f1))
        out = []
        for name, ranges in spans.items():
            g = vk.Geo(vk.SURFACES)
            for f0, f1 in ranges:
                sub, _ = self.sub_geo(f0, f1)
                g.extend(sub)
            if not g.faces:
                continue
            ob = vk.vc.to_object(g, name)
            ob["part"] = name
            if name in ("stones", "door", "plot"):
                # (stones have per-face vertices, for their facets: welded here, or the report counts every facet as a loose piece)
                import bmesh
                bm = bmesh.new()
                bm.from_mesh(ob.data)
                bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-5)
                bm.to_mesh(ob.data)
                bm.free()
            out.append(ob)
        return out

    def bake_ao(self):
        """Real ambient occlusion over the opaque surfaces (the roof shades the wall, a course the one below), times the hand-set tints:
        RGB of village surfaces, B of foliage cards stays as it was set by hand (cards don't occlude, and they can't be baked)."""
        if not self.ao_samples:
            return
        from lib import bake
        foliage = {vk.SURFACES.index(n) for n in vk.FOLIAGE}
        sub, remap = self.sub_geo(0, len(self.geo.faces), keep=lambda m: m not in foliage)
        ob = vk.vc.to_object(sub, "_ao")
        ao = bake.vertex_ao(ob, samples=self.ao_samples, name="_aoc", ground=True, floor=0.28, strength=1.15)
        # how much of the AO each surface takes. Walls under a wide eave would go black: the sun's own shadow already draws that line
        weight = {}
        ends = [p[1] for p in self.parts[1:]] + [len(self.geo.faces)]
        for (name, f0), f1 in zip(self.parts, ends):
            pw = AO_PART.get(name)
            for f, m in zip(self.geo.faces[f0:f1], self.geo.fmat[f0:f1]):
                w = pw if pw is not None else AO_WEIGHT.get(vk.SURFACES[m], 1.0)
                for i in f:
                    weight[i] = max(weight.get(i, 0.0), w)
        for src, i in remap.items():
            r, g, b, a = self.geo.col[src]
            k = lerp(1.0, float(ao[i]), weight.get(src, 1.0))
            self.geo.col[src] = (r * k, g * k, b * k, a)
        me = ob.data
        vk.vc.bpy.data.objects.remove(ob)
        vk.vc.bpy.data.meshes.remove(me)

    def export(self):
        self.bake_ao()
        return super().export()


AO_PART = {"thatch": 0.2, "posts": 0.5, "ring_beam": 0.6, "windows": 0.5, "crown": 0.4}
AO_WEIGHT = {"turf": 0.7, "curtain": 0.2, "rope": 0.3, "cloth": 0.35, "ribbon": 0.3, "gourd": 0.3, "daub_panels": 0.62, "daub_painted": 0.62, "daub": 0.62, "trim": 0.6, "carved": 0.6, "wattle": 0.8, "interior": 0.5, "stone": 0.85}


def seeded(seed, tag):
    return random.Random("%s/%s" % (seed, tag))


# ---------------------------------------------------------------- the trim sheet and the card atlas

class Trim:
    """UVs into the hut trim sheet (hut_trim.json, built by art/tools/hut_textures.py): strips tile along u."""

    def __init__(self):
        path = os.path.join(HERE, "hut_trim.json")
        self.d = None
        if os.path.exists(path):
            with open(path) as f:
                self.d = json.load(f)

    FALLBACK = {"thatch": "thatch", "edge": "thatch_rim", "timber": "wood", "wattle": "wattle", "stone": "stone"}

    def slot(self, strip):
        return "hut_trim" if self.has(strip) else self.FALLBACK[strip]

    def has(self, strip):
        return bool(self.d) and strip in self.d["strips"]

    def uv(self, strip, along_m, across):
        """along_m metres along the strip (with the grain for timber, along the eave for thatch), across 0..1 (0 = the strip's bottom row)."""
        if self.has(strip):
            s = self.d["strips"][strip]
            # a little in from the strip's edges, the gutter's bleed isn't image
            return (along_m / s["tile_m"], lerp(s["v0"] + 0.002, s["v1"] - 0.002, across))
        if strip == "timber":
            return (across * 0.5, along_m)
        if strip == "edge":
            return (along_m, across * 0.3)
        return (along_m, across * 1.0)


class Cards:
    """Rectangles in the card atlas (hut_cards.json), by kind. Kinds: tussock, leafy, flowers, fern, ivy, straw."""

    FALLBACK = {"wisp": "roof_grass", "blossom_white": "flowers", "blossom_gold": "flowers", "blossom_pink": "flowers", "blossom_mixed": "flowers", "tussock": "roof_grass", "leafy": "roof_grass", "flowers": "flowers", "yellow": "flowers", "fern": "roof_grass", "ivy": "ivy", "straw": None}

    def __init__(self):
        path = os.path.join(HERE, "hut_cards.json")
        self.d = None
        if os.path.exists(path):
            with open(path) as f:
                self.d = json.load(f)

    def pick(self, kind, rng):
        """(slot, (u0, v0, u1, v1), aspect h / w), or None."""
        if self.d:
            c = rng.choice(self.d[kind])
            return "hut_cards", tuple(c["uv"]), c.get("aspect", 1.0)
        s = self.FALLBACK[kind]
        return (s, (0.0, 0.0, 1.0, 1.0), 1.0) if s else None


def card(g, kit, base, up, side, h, w, slot, rect, nrm=None, rows=1, ao0=0.45, ao1=1.0, bend=0.15, flutter=0.25, phase=None, rng=None, path=None, shade=0.5):
    """One card from an atlas rect, standing on `base` along `up` (or following `path`, a list of points, hanging things). Foliage convention: R bend, G phase (the shader's
    per-card value variation), B AO, A flutter. nrm: the normal it shades with: the turf's, so a tussock lights like the mound it grows on, not like a flat card."""
    u0, v0, u1, v1 = rect
    phase = shade if phase is None else phase
    if path is None:
        path = [base + up * (h * k / rows) for k in range(rows + 1)]
    n = len(path) - 1
    ids = []
    for k, p in enumerate(path):
        f = k / n
        row = []
        for e in (-1, 1):
            q = p + side * (e * w * 0.5)
            nn = nrm or side.cross(up).normalized()
            row.append(g.vert(q, nn, (lerp(u0, u1, e * 0.5 + 0.5), lerp(v0, v1, f)), (bend * f ** 1.4, phase, lerp(ao0, ao1, f ** 0.7), flutter * f)))
        ids.append(row)
    for k in range(n):
        q = (ids[k][0], ids[k][1], ids[k + 1][1], ids[k + 1][0])
        # a card following a path down the roof winds the other way: its face must agree with its normal, or the rig's Cycles look renders it black (the foliage shader doesn't care)
        gn = (g.co[q[1]] - g.co[q[0]]).cross(g.co[q[3]] - g.co[q[0]])
        g.face(q if gn.dot(g.no[q[0]]) >= 0 else q[::-1], kit.m(slot))


# ---------------------------------------------------------------- timber per unit

def hewn(g, kit, trim, p0, p1, r0, r1, rng, sides=6, rings=3, bow=0.012, tint=(1, 1, 1), ao0=1.0, ao1=1.0, cap0=False, cap1=True, slant=0.25, sway=0.0, strip="timber", vary=False, fold_dir=None):
    """A hewn timber or pole from p0 to p1: tapered, bowed a little, adze flats (each side its own depth, so no two are the same), the end cut not square.
    UV: u along the grain with its own offset, v around. Faces out. About sides x rings x 2 tris plus the cap."""
    ax = p1 - p0
    L = ax.length
    t = ax.normalized()
    s0 = vk.vc.any_perp(t)
    s0 = vk.vc.rot_about(s0, t, rng.uniform(0, 6.28))
    if fold_dir is not None:
        s0 = (fold_dir - t * fold_dir.dot(t)).normalized()
    s1 = t.cross(s0)
    bow_dir = (s0 * rng.uniform(-1, 1) + s1 * rng.uniform(-1, 1)).normalized()
    flats = [rng.uniform(0.88, 1.06) for _ in range(sides)]
    flats.append(flats[0])
    u0 = rng.uniform(0, 3.0)
    # vary: its own stretch and direction of the strip, a long streak of weathering per flat, a damp foot: no two timbers show the same grain at the same place
    u_k = rng.uniform(0.74, 1.28) * rng.choice((-1, 1)) if vary else 1.0
    streak = [rng.uniform(0.8, 1.2) for _ in range(sides)] if vary else [1.0] * sides
    streak.append(streak[0])
    circ_k = min(1.0, 2 * math.pi * max(r0, r1))  # the round in strip heights there and back (the strip is 0.5 m)
    v_off = rng.uniform(0.0, 0.04) if circ_k >= 0.5 else rng.uniform(0.0, 0.96 * (1.0 - 2 * circ_k))
    slant_dir = s0 * math.cos(a := rng.uniform(0, 6.28)) + s1 * math.sin(a)
    mat = kit.m(trim.slot(strip))
    v0 = len(g.co)
    f0 = len(g.faces)
    grid = []
    for k in range(rings + 1):
        f = k / rings
        c = p0 + ax * f + bow_dir * (bow * L * math.sin(math.pi * f))
        r = lerp(r0, r1, f) * (1 + 0.04 * math.sin(f * 7.0 + u0))
        ao = lerp(ao0, ao1, f)
        row = []
        for s in range(sides + 1):
            a = 2 * math.pi * s / sides
            d = s0 * math.cos(a) + s1 * math.sin(a)
            q = c + d * (r * flats[s])
            if k == rings:
                q = q + t * (d.dot(slant_dir) * r * slant)
            if k == 0 and cap0:
                q = q - t * (d.dot(slant_dir) * r * slant)
            # v: there and back across the strip, so a post's 1 m round uses the 0.5 m strip at true size and shows no seam. Odd sides have no vertex to fold on: they wrap once, with a seam along the grain
            if sides % 2 == 0:
                across = (1.0 - abs(2.0 * s / sides - 1.0)) * circ_k * 0.96 + v_off
            else:
                across = (s / sides) * min(1.0, 2 * circ_k) * 0.96 + v_off
            foot = lerp(0.72, 1.0, smoothstep(0.0, 0.45, f)) if vary else 1.0
            row.append(g.vert(q, d, trim.uv(strip, f * L * u_k + u0, across), C(tuple(c_ * streak[s] * foot for c_ in tint), ao, sway * f)))
        grid.append(row)
    for k in range(rings):
        for s in range(sides):
            g.face((grid[k][s], grid[k][s + 1], grid[k + 1][s + 1], grid[k + 1][s]), mat)
    vk.smooth_normals(g, v0, f0)
    # close the seam: the first and last column are one edge
    for row in grid:
        n = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = n
        g.no[row[-1]] = n
    # end grain
    for do, row, sign, ao in ((cap1, grid[-1], 1, ao1), (cap0, grid[0], -1, ao0)):
        if not do:
            continue
        e = kit.m("logend")
        ids = [g.vert(g.co[i], t * sign, (g.co[i].x * 1.6, g.co[i].y * 1.6), C((0.82, 0.72, 0.58), ao)) for i in row[:-1]]
        g.face(tuple(ids) if sign > 0 else tuple(reversed(ids)), e)
    return grid


def post_at(g, grid, s, f):
    """A point on a hewn() timber's surface: column s at f (0..1) along it."""
    kf = min(max(f, 0.0), 1.0) * (len(grid) - 1)
    k = min(int(kf), len(grid) - 2)
    return g.co[grid[k][s]].lerp(g.co[grid[k + 1][s]], kf - k)


def rope_band(g, kit, c, axis, r, width, rng, sides=8, ao=0.95, trim=None, hug=None, radius=None, frame=None, tail=None):
    """A lashing: 2-3 round coils side by side, sunk into what they tie at both edges, so nothing sticks out past its silhouette, and a tucked end. 8 sides x 2 tris x (4-6 rows), plus 12 for the end.
    What it wraps: hug=(grid, f, L), a hewn() timber's own vertices at f along its length L: it follows the flats exactly (c, axis and r are then only for the UV). Or radius(a), for square timber in frame=(s0, s1). Or the circle r."""
    t = axis.normalized()
    s0, s1 = frame if frame else (vk.vc.any_perp(t), None)
    if s1 is None:
        s1 = t.cross(s0)
    tilt = rng.uniform(-0.08, 0.08)
    strip = "rope" if trim is not None and trim.has("rope") else "thatch"
    use = trim is not None and trim.has(strip)
    mat = kit.m("hut_trim") if use else kit.m("rope")
    u0 = rng.uniform(0, 3)
    if hug:
        grid, f0, L = hug
        n_post = len(grid[0]) - 1
        sides = 9
        ring0 = [post_at(g, grid, j, f0) for j in range(n_post)]
        cen0 = sum(ring0, Vector((0, 0, 0))) / n_post
        e_ = 0.03 / L
        t = (sum((post_at(g, grid, j, f0 + e_) for j in range(n_post)), Vector((0, 0, 0))) - sum((post_at(g, grid, j, f0 - e_) for j in range(n_post)), Vector((0, 0, 0)))).normalized()
        radial0 = [(q_ - cen0) - t * (q_ - cen0).dot(t) for q_ in ring0]
        env = []
        for s in range(sides):
            x_ = s / sides * n_post
            env.append(max(radial0[int(x_) % n_post].length, radial0[(int(x_) + 1) % n_post].length) + 0.002)
        env = [max(env[s], (env[s - 1] + 2 * env[s] + env[(s + 1) % sides]) / 4) for s in range(sides)]
        R_mean = sum(env) / sides
    n_coils = 1
    OFFS = (-0.5, -0.2, 0.2, 0.5)
    n_rows = 4
    thick = max(0.01, min(0.015, width * 0.14))
    bulge = [rng.uniform(0.86, 1.14) for _ in range(n_coils)]
    ph = rng.uniform(0, 6.28)
    tn = (1.0, 0.98, 0.92) if use else (1.0, 0.92, 0.72)
    rows = []
    v0 = len(g.co)
    f0_face = len(g.faces)
    for k in range(n_rows):
        off = OFFS[k]
        row = []
        for s in range(sides + 1):
            a = 2 * math.pi * s / sides
            sw = 0.1 * math.sin(a * 2 + ph)  # the turns wander a little round the post
            if k in (0, n_rows - 1):
                lift = -0.006
            else:
                lift = thick * bulge[0] * (1 + 0.1 * math.sin(a * 3 + ph + k))
            if hug:
                # the post's surface at this angle, along its polygon; the coils are rounder than its flats
                x_ = (s % sides) / sides * n_post
                j_ = int(x_) % n_post
                rad = radial0[j_].lerp(radial0[(j_ + 1) % n_post], x_ - int(x_))
                d = rad.normalized()
                q = cen0 + d * ((env[s % sides] - 0.004) if k in (0, n_rows - 1) else (lerp(env[s % sides], R_mean, 0.3) + lift)) + t * ((off + sw * 0.08) * width + tilt * R_mean * math.cos(a))
            else:
                d = s0 * math.cos(a) + s1 * math.sin(a)
                R = radius(a) if radius else r
                q = c + d * (R + lift) + t * ((off + sw * 0.12) * width + tilt * r * math.cos(a))
            if strip == "rope" and use:
                uv = trim.uv("rope", u0 + a * max(r, 0.04), 0.05 + (off + 0.5) * min(width / 0.25, 0.9))  # its turns run round the post
            elif use:
                uv = trim.uv("thatch", u0 + k * 0.05, 0.3 + 0.35 * s / sides)
            else:
                uv = (k * 0.06 + c.x, s / sides * 0.25 + c.y)
            shade = 0.72 if k in (0, n_rows - 1) else 1.0
            row.append(g.vert(q, d, uv, C(tn, ao * shade)))
        rows.append(row)
    for k in range(n_rows - 1):
        for s in range(sides):
            g.face((rows[k][s], rows[k][s + 1], rows[k + 1][s + 1], rows[k + 1][s]), mat)
    vk.smooth_normals(g, v0, f0_face)
    for row in rows:
        n = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = n
        g.no[row[-1]] = n
    # the tucked end: comes out from under the top coil, down over the band, and in again
    if tail if tail is not None else (use and strip == "rope" and rng.random() < 0.3):
        s = rng.randrange(sides)
        a_ = g.co[rows[-1][s]]
        b_ = g.co[rows[0][(s + 1) % sides]]
        out = g.no[rows[n_rows // 2][s]]
        pts = [a_ - out * 0.012, a_.lerp(b_, 0.33) + out * thick * 1.02, a_.lerp(b_, 0.67) + out * thick * 1.02, b_ - out * 0.012]
        vk.vc.tube(g, pts, [0.006, 0.0085, 0.0085, 0.006], 4, mat, lambda i, f_: C(tn, ao * 0.96), uv_scale_v=1.0, u_tiles=0.25)
        if use and strip == "rope":
            _tube_to_trim(g, trim, 4, 4, rng, "rope", 0.2)


def rock(g, kit, c, size, rng, tint=(1, 1, 1), ao=1.0, sink=0.3, rot=None, sides=6, jag=(0.8, 1.16), top_r=0.7):
    """A fieldstone, about 30 tris, its own unit: rings of 6 with their own lumps, then two random planes knocked off it, as field stones break. Each face has its own vertices and leans its normal toward the face's own,
    so the planes read as facets and the stone isn't a soft lump. The top catches the light; the base sinks in the ground."""
    lx, ly, lz = size
    a0 = rng.uniform(0, 6.28)
    k = [rng.uniform(*jag) for _ in range(sides)]
    top = [rng.uniform(0.82, 1.1) for _ in range(sides)]
    tilt = (rng.uniform(-0.12, 0.12), rng.uniform(-0.12, 0.12))
    rot = rot if rot is not None else Matrix.Rotation(rng.uniform(-0.25, 0.25), 3, "Z")
    tint = tuple(t * rng.uniform(0.84, 1.1) for t in tint)
    rings = []
    for j, (fz, fr) in enumerate(((-sink, 1.0), (0.42, 1.0), (0.9, top_r))):
        row = []
        for s in range(sides):
            a = a0 + 2 * math.pi * s / sides + (0.18 * 6 / sides * rng.uniform(-1, 1) if j else 0.0)
            d = Vector((math.cos(a) * lx * 0.5, math.sin(a) * ly * 0.5, 0)) * (k[s] * fr)
            z = fz * lz + (top[s] - 1.0) * lz * 0.45 * (1 if j == 2 else 0) + (d.x * tilt[0] + d.y * tilt[1]) * (1 if j else 0)
            row.append(Vector((d.x, d.y, z)))
        rings.append(row)
    centre = Vector((0.04 * lx * math.cos(a0), 0.04 * ly * math.sin(a0), lz * rng.uniform(0.94, 1.02)))
    # knock off two planes
    cut = []
    for _ in range(2):
        a = rng.uniform(0, 6.28)
        pn = Vector((math.cos(a) * rng.uniform(0.5, 0.95), math.sin(a) * rng.uniform(0.5, 0.95), rng.uniform(0.45, 0.9))).normalized()
        pt = Vector((pn.x * lx * 0.3, pn.y * ly * 0.3, lz * rng.uniform(0.55, 0.8) * pn.z))
        cut.append((pn, pn.dot(pt)))
    pts = [q for row in rings[1:] for q in row] + [centre]
    for pn, dd in cut:
        for q in pts:
            e = q.dot(pn) - dd
            if e > 0:
                q -= pn * e
    faces = []
    for j in range(2):
        for s in range(sides):
            s1 = (s + 1) % sides
            faces.append((rings[j][s], rings[j][s1], rings[j + 1][s1], rings[j + 1][s], j))
    for s in range(sides):
        faces.append((rings[2][s], rings[2][(s + 1) % sides], centre, None, 2))
    m = kit.m("fieldstone")
    mid = sum((q for row in rings for q in row), Vector((0, 0, 0))) / (3.0 * sides)
    for f in faces:
        vs = [q for q in f[:4] if q is not None]
        fn = (vs[1] - vs[0]).cross(vs[2] - vs[0])
        if fn.length < 1e-9:
            fn = Vector((0, 0, 1))
        fn.normalize()
        ids = []
        for q in vs:
            nn = fn.lerp((q - mid).normalized(), 0.5).normalized()
            hi = smoothstep(-0.05 * lz, 0.75 * lz, q.z)
            ids.append(g.vert(c + rot @ q, rot @ nn, (0, 0), C(tint, ao * lerp(0.74, 1.0, hi))))
        g.face(tuple(ids), m)


# ---------------------------------------------------------------- the roof's shape

class Roof:
    """The surface under the thatch. Everything on the roof is placed by (theta, l): l is metres along the profile from the drip edge up to the apex.
    The bell comes from the concept: a steep, flaring skirt to about 2/3 of the radius, then the mound. The numbers are for the medium hut; z scales with roof_h."""

    PROFILE = [(0.985, -0.12), (0.95, 0.04), (0.895, 0.22), (0.815, 0.46), (0.73, 0.72), (0.63, 1.03), (0.5, 1.4), (0.34, 1.74), (0.18, 1.97), (0.0, 2.07)]

    def __init__(self, fp, wall_h, roof_h, overhang, seed, doors=()):
        self.fp = fp
        self.doors = doors
        self.A, self.B = fp.a + overhang, fp.b + overhang
        self.z_e = wall_h + 0.05
        self.seed = (seed * 7.13) % 50.0
        rng = seeded(seed, "roof")
        self.crown = Vector((rng.uniform(-0.2, 0.2), rng.uniform(-0.2, 0.2), 0))
        self.ph_sag = rng.uniform(0, 6.28)
        perim = fp.arc(0, 2 * math.pi, 128)
        self.nr = max(10, int(perim / 0.95))  # the rafters
        k = roof_h / 2.2
        R = (self.A + self.B) * 0.5
        pts = [Vector((s * R, (z * k if z > 0 else z), 0)) for s, z in self.PROFILE]
        dense = vk.vc.smooth_polyline(pts, 6) if hasattr(vk.vc, "smooth_polyline") else _catmull(pts, 6)
        tab = []
        length = 0.0
        for i, p in enumerate(dense):
            if i:
                length += (p - dense[i - 1]).length
            tab.append((length, p.x / R, p.y))
        self.tab = tab
        self.L = length
        self.th_rafter0 = 0.0

    def sz(self, l):
        t = self.tab
        if l <= 0:
            d = (t[1][1] - t[0][1]) / (t[1][0] - t[0][0]), (t[1][2] - t[0][2]) / (t[1][0] - t[0][0])
            return t[0][1] + d[0] * l, t[0][2] + d[1] * l
        lo, hi = 0, len(t) - 1
        if l >= t[hi][0]:
            return t[hi][1], t[hi][2]
        while hi - lo > 1:
            m = (lo + hi) // 2
            if t[m][0] <= l:
                lo = m
            else:
                hi = m
        f = (l - t[lo][0]) / (t[hi][0] - t[lo][0])
        return lerp(t[lo][1], t[hi][1], f), lerp(t[lo][2], t[hi][2], f)

    def rafter_th(self, k):
        return 2 * math.pi * (k + 0.5) / self.nr

    def sag(self, th):
        """How far the eave droops between the rafters, and the long lazy waves of an old roof."""
        between = 0.5 - 0.5 * math.cos(self.nr * th - math.pi * 1.0)
        return 0.055 * (1 - between) + 0.09 * vk.fbm((math.cos(th) * 1.2, math.sin(th) * 1.2, 3.0), 1.0, self.seed + 2, 2)

    def eyebrow(self, th):
        """1 over a door, falling to 0 a metre or so to each side: the eave lifts over the doorway, as in the turnaround."""
        e = 0.0
        for thd, w in self.doors:
            d = math.atan2(math.sin(th - thd), math.cos(th - thd))
            sig = (w * 0.5 + 0.85) / self.fp.speed(thd)
            e = max(e, math.exp(-(d / sig) ** 2))
        return e

    def p0(self, th, l):
        s, z = self.sz(l)
        c, sn = math.cos(th), math.sin(th)
        wob = 1.0 + 0.022 * vk.fbm((c * 1.3, sn * 1.3, l * 0.25), 1.0, self.seed, 2)
        k = (1 - min(s, 1.0)) ** 1.5
        drop = self.sag(th) * smoothstep(1.2, 0.0, l) - 0.3 * self.eyebrow(th) * smoothstep(1.4, 0.1, l)
        return Vector((self.A * s * c * wob + self.crown.x * k, self.B * s * sn * wob + self.crown.y * k, self.z_e + z - drop))

    def n(self, th, l):
        e = 0.02
        a = self.p0(th + e, l) - self.p0(th - e, l)
        b = self.p0(th, l + e * 2) - self.p0(th, l - e * 2)
        nn = a.cross(b)
        if nn.length < 1e-9:
            return Vector((0, 0, 1))
        nn.normalize()
        return nn if nn.z >= -0.3 else -nn

    def p(self, th, l, lift=0.0):
        q = self.p0(th, l)
        return q + self.n(th, l) * lift if lift else q

    def speed(self, th, l):
        s, _ = self.sz(l)
        return math.hypot(self.A * math.sin(th), self.B * math.cos(th)) * max(s, 0.05)


def _catmull(points, subdiv):
    out = []
    n = len(points)
    for i in range(n - 1):
        p0, p1, p2, p3 = points[max(i - 1, 0)], points[i], points[i + 1], points[min(i + 2, n - 1)]
        for k in range(subdiv):
            t = k / subdiv
            out.append(0.5 * ((2 * p1) + (p2 - p0) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t * t + (3 * p1 - p0 - 3 * p2 + p3) * t * t * t))
    out.append(points[-1].copy())
    return out


# ---------------------------------------------------------------- thatch

class Straw:
    """Rectangles in the straw swath atlas (hut_straw.json, art/tools/hut_textures.py straw): combed swaths with a dense straight top and ragged tips, fresh and weathered."""

    def __init__(self):
        path = os.path.join(HERE, "hut_straw.json")
        self.d = None
        if os.path.exists(path):
            with open(path) as f:
                self.d = json.load(f)

    def pick(self, rng, old=0.0):
        """(u0, v0, u1, v1), v1 at the swath's top; mirrored half of the time."""
        c = rng.choice(self.d["old" if rng.random() < old else "fresh"])
        u0, v0, u1, v1 = c["uv"]
        return (u1, v0, u0, v1) if rng.random() < 0.5 else (u0, v0, u1, v1)


def swath(g, m, roof, th, l_top, l_tip, w, rect, lifts, shade, ao_top, drift=0.0, droop=0.0, rows=2):
    """One combed swath lying down the roof like a hair card, 2 x rows tris. Its top is tucked under the row above; its ragged tips lie over the row below, lifted, so the sun draws a soft shadow under them.
    The foliage shader's convention for the colour: R bend, G the card's value variation, B AO, A flutter. The normals curve across the card, so it lights like a bundle, not a flat plane."""
    u0, v0, u1, v1 = rect
    s_mid = max(roof.sz((l_top + l_tip) * 0.5)[0], 0.05)
    ids = []
    for k in range(rows + 1):
        f = k / rows
        l = lerp(l_top, l_tip, f)
        t_k = th + drift * f
        c = roof.p(t_k, l, lerp(lifts[0], lifts[1], f))
        c.z -= droop * f * f
        n = roof.n(t_k, max(l, 0.03))
        n = (n + Vector((0, 0, -0.9)) * (droop * f * 4.0)).normalized() if droop else n
        side = roof.fp.t(t_k)
        wk = w * lerp(max(roof.sz(max(l, 0.0))[0], 0.05) / s_mid, 1.0, 0.25)
        dth = wk * 0.5 / max(roof.speed(t_k, max(l, 0.02)), 0.15)
        row = []
        for e in (-1, 1):
            q = roof.p(t_k + e * dth, l, lerp(lifts[0], lifts[1], f))
            q.z -= droop * f * f
            nn = (n + side * (e * 0.42)).normalized()
            row.append(g.vert(q, nn, (lerp(u0, u1, e * 0.5 + 0.5), lerp(v1, v0, f)), (0.25 * f, shade, lerp(ao_top, 1.0, smoothstep(0.22, 0.72, f)), 0.3 * f)))
        ids.append(row)
    for k in range(rows):
        g.face((ids[k][0], ids[k + 1][0], ids[k + 1][1], ids[k][1]), m)


def straw_row(kit, roof, straw, rng, l_tip, l_top, spacing=0.46, width=(0.62, 0.95), old=0.3, lifts=(0.05, 0.16), rag=0.08, ao_top=0.74, droop=0.0, wander=0.06, base=0.5, under=None, patchy=True):
    """A row of swaths round the roof: bundles of different widths, the tip line wandering as an old roof's does, patches of older straw. Their value drifts in big groups round the house, not card by card."""
    g = kit.geo
    m = kit.m("hut_straw")
    sd = rng.uniform(0, 40)
    th = rng.uniform(0, 6.28)
    end = th + 2 * math.pi
    while th < end:
        c_, s_ = math.cos(th), math.sin(th)
        patch = vk.fbm((c_ * 1.6, s_ * 1.6, l_tip), 1.0, sd, 2)
        k_door = 1.0 - 0.42 * smoothstep(0.03, 0.4, roof.eyebrow(th)) * smoothstep(1.2, 0.3, l_tip)
        w = rng.uniform(*width) * k_door
        tip = l_tip + rng.uniform(-rag, rag) * k_door + k_door * wander * vk.fbm((c_ * 2.2, s_ * 2.2, l_tip + 3.0), 1.0, sd + 5, 2)
        top = l_top + rng.uniform(-0.05, 0.05)
        rect = straw.pick(rng, min(1.0, old + 0.5 * max(patch, 0.0)) if patchy else old)
        shade = min(max(base - 0.4 * patch + rng.uniform(-0.05, 0.05), 0.05), 0.95)
        low = under is not None and tip > under(th) - 0.05
        swath(g, m, roof, th, top, tip, w, rect, (0.1, 0.12) if low else lifts, shade, 0.8 if low else ao_top, drift=rng.gauss(0, 0.018), droop=droop)
        th += spacing * k_door * rng.uniform(0.75, 1.25) / max(roof.speed(th, max(tip, 0.0)), 0.25)


def thatch_skin(kit, trim, roof, butts, l_end, seg=None):
    """The roof's body under the swaths: one rolling surface stepped at each course, so the courses cast real shadow lines and the depth bake has something to darken. Dark straw: what shows in the gaps between swaths.
    Its butt line wanders with the same long waves as the swath tips, so nothing here is a perfect ring."""
    g = kit.geo
    seg = seg or max(30, int(roof.nr * 1.4))
    m = kit.m(trim.slot("thatch"))
    v0 = len(g.co)
    f0 = len(g.faces)
    prof = [(0.05, -0.03, 0.62), (-0.03, -0.02, 0.86)]
    for k, b in enumerate(butts):
        if k:
            prof.append((b - 0.04, -0.08, 0.86))
            prof.append((b, -0.03, 0.92))
    prof.append((l_end, -0.05, 0.9))
    sd = roof.seed + 9

    def fn(i, j):
        th = 2 * math.pi * j / seg
        c_, s_ = math.cos(th), math.sin(th)
        l, lift, tone = prof[i]
        l += 0.07 * vk.fbm((c_ * 2.2, s_ * 2.2, float(i // 2)), 1.0, sd, 2)
        lift += 0.025 * vk.fbm((c_ * 4.0, s_ * 4.0, l), 1.0, sd + 3, 2) * (1 if i else 0)
        # (the strip's strands run across it: up the roof, one strip's height per course)
        return roof.p(th, l, lift), (0, 0, 1), trim.uv("thatch", th * 3.3, 0.7 - 0.4 * (i % 2)), C((tone * 0.94, tone * 0.84, tone * 0.66), 0.85)
    idx = vk.grid(g, len(prof) - 1, seg, fn, m)
    vk.smooth_normals(g, v0, f0)
    for row in idx:
        n = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = n
        g.no[row[-1]] = n


def thatch_rows(kit, roof, straw, seed, butts, l_stop, under=None):
    """All the skirt's swaths. Oldest and greyest low down, gold higher up. The drip edge gets two layers, the lower one drooping over the edge: one thick shaggy hem, as in the concept."""
    rng = seeded(seed, "straw")
    straw_row(kit, roof, straw, rng, -0.28, 0.46, spacing=0.34, old=0.5, lifts=(0.1, 0.1), ao_top=0.34, droop=0.08, rag=0.07, wander=0.1, base=0.3, patchy=False)
    straw_row(kit, roof, straw, rng, -0.17, 0.72, spacing=0.42, old=0.42, lifts=(0.15, 0.15), ao_top=0.4, rag=0.08, base=0.34, patchy=False)
    for k, b in enumerate(butts[1:]):
        straw_row(kit, roof, straw, rng, b - 0.11, b + 0.72, spacing=0.37 - 0.03 * k, old=0.32 - 0.1 * k, lifts=(0.1, 0.15), base=0.42 + 0.05 * k, under=under)
    l = butts[-1] + 0.46
    while l < l_stop:
        s_k = roof.sz(l)[0]
        straw_row(kit, roof, straw, rng, l - 0.11, l + 0.72, spacing=max(0.2, 0.56 * s_k / 0.72), width=(max(0.34, 0.62 * s_k / 0.7), max(0.5, 0.95 * s_k / 0.7)), old=0.12, lifts=(0.1, 0.14), rag=0.07, base=0.5, under=under)
        l += 0.46


def skirt_courses(l_turf):
    """(l_butt, l_top) of the skirt's courses, so they stack up to the turf's lip."""
    n = 3
    step = (l_turf + 0.1) / n
    return [(k * step, (k + 1) * step + 0.7) for k in range(n)]


def thatch_core(kit, trim, roof, l0, l1, rows=4, seg=None):
    """The roof's dark inner surface: what shows in the gaps between bundles (and the shadow caster behind them)."""
    g = kit.geo
    seg = seg or max(32, roof.nr * 2)
    m = kit.m(trim.slot("thatch"))
    v0 = len(g.co)
    f0 = len(g.faces)

    def fn(i, j):
        th = 2 * math.pi * j / seg
        l = lerp(l0, l1, i / rows)
        return roof.p(th, l, 0.0), (0, 0, 1), trim.uv("thatch", th * 3.3, 0.5), C((0.66, 0.56, 0.4), 0.75)
    idx = vk.grid(g, rows, seg, fn, m)
    # (grid's winding: i up the roof, j round it: already out)
    vk.smooth_normals(g, v0, f0)
    for row in idx:
        n = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = n
        g.no[row[-1]] = n


# ---------------------------------------------------------------- the turf mound

class Mound:
    """The height field of the sods: big cushions (0.8-1.3 m) with creases between them, smaller ones on top. Returns the height, how high on its cushion a point is, and its cushion's tone."""

    def __init__(self, roof, seed, mound_r):
        rng = seeded(seed, "mound")
        self.big = []
        self.small = []
        self.scatter(self.big, rng, mound_r * 1.08, 1.0, (0.7, 1.1), (0.1, 0.22))
        self.domes = []  # cushions(): (x, y, r, h, theta, l)
        self.seed = seed * 3.1 % 40
        # the sods thin out round the crown, where the topknot sits
        top = roof.p0(0.0, roof.L)
        self.apex = (top.x, top.y)

    @staticmethod
    def scatter(out, rng, R, gap, radii, amps):
        for _ in range(1400):
            a, r = rng.uniform(0, 6.28), R * math.sqrt(rng.random())
            x, y = r * math.cos(a), r * math.sin(a)
            if all((x - q[0]) ** 2 + (y - q[1]) ** 2 > gap * gap for q in out):
                out.append((x, y, rng.uniform(*radii), rng.uniform(*amps), rng.uniform(-1, 1)))

    def field(self, x, y):
        h_b, tone, crown = 0.0, 0.0, 0.0
        for cx, cy, r, amp, t_ in self.big:
            q = ((x - cx) ** 2 + (y - cy) ** 2) / (r * r)
            if q < 1:
                v = amp * math.sqrt(1 - q)
                if v > h_b:
                    h_b, tone, crown = v, t_, math.sqrt(1 - q)
        fine = 0.02 * vk.fbm((x, y, 1.0), 2.6, self.seed, 2)
        calm = smoothstep(0.5, 1.15, math.hypot(x - self.apex[0], y - self.apex[1]))
        return h_b * calm + fine, crown, tone

    def lift(self, roof, edge, seed, th, l):
        """How far the turf skin stands off the roof at (th, l)."""
        e = edge(th)
        v = (l - e) / max(roof.L - 0.14 - e, 0.1)
        q0 = roof.p0(th, l)
        h, _, _ = self.field(q0.x, q0.y)
        T = 0.15 + 0.1 * vk.fbm((math.cos(th) * 2.3, math.sin(th) * 2.3, 7.0), 1.0, seed * 0.7 % 20, 2)
        lf = lerp(-0.02, T + 0.1, smoothstep(0.0, 0.07, v)) + h * smoothstep(0.04, 0.42, v)
        return lf * lerp(0.55, 1.0, smoothstep(1.0, 0.86, v))

    def dome_at(self, x, y):
        """The height of the cushion over a plan position, 0 between them."""
        out = 0.0
        for cx, cy, r, h, _, _ in self.domes:
            q = ((x - cx) ** 2 + (y - cy) ** 2) / (r * r)
            if q < 1:
                out = max(out, h * math.sqrt(1 - q))
        return out


HOLLOW = (0.3, 0.44, 0.24)
CROWN_DRY = (1.14, 1.22, 0.74)
CROWN_GREEN = (0.9, 1.14, 0.74)
SOIL = (0.42, 0.34, 0.24)


def turf_edge(roof, seed, l_turf=1.45):
    """Where the sods end on the thatch: l of the lip by angle, in big tongues, not a circle."""
    sd = seed * 1.7 % 30

    def edge(th):
        c, s = math.cos(th), math.sin(th)
        return l_turf + 0.42 * vk.fbm((c * 1.5, s * 1.5, 0.0), 1.0, sd, 2) + 0.2 * vk.fbm((c * 4.2, s * 4.2, 2.0), 1.0, sd + 4, 2)
    return edge


def stitch(g, a, b, mat):
    """Faces between two closed rings of vertices with different counts (a lower, b higher up the roof, both in increasing angle), by walking round them."""
    na, nb = len(a), len(b)
    ia, ib = 0, 0
    while ia < na or ib < nb:
        fa, fb = (ia + 0.5) / na, (ib + 0.5) / nb
        if ib >= nb or (ia < na and fa <= fb):
            g.face((a[ia % na], a[(ia + 1) % na], b[ib % nb]), mat)
            ia += 1
        else:
            g.face((a[ia % na], b[(ib + 1) % nb], b[ib % nb]), mat)
            ib += 1


def turf(kit, roof, mound, edge, seed, spacing=0.48):
    """The sods as one thick skin: a lip that rolls over the thatch (soil on its edge), then rings up to the crown, the cushions lifted out of them. Rings get fewer vertices as they shrink."""
    g = kit.geo
    m = kit.m("turf" if "turf" in vk.SURFACES else "roof")
    rng = seeded(seed, "turf_uv")
    uoff = (rng.uniform(0, 5), rng.uniform(0, 5))
    # v along the roof: the lip's rows are tight, then even metres
    n_up = max(6, int((roof.L - 0.14 - edge(0.0)) / spacing))
    vs = [0.0, 0.015, 0.04, 0.08, 0.13] + [0.13 + (1 - 0.13) * k / n_up for k in range(1, n_up + 1)]
    rings = []
    v0 = len(g.co)
    f0 = len(g.faces)
    records = {}
    for iv, v in enumerate(vs):
        n_seg = None
        sample_l = lerp(edge(0.0), roof.L - 0.14, v)
        s, _ = roof.sz(sample_l)
        circ = 2 * math.pi * max(roof.A, roof.B) * s
        n_seg = max(10, int(circ / spacing))
        ring = []
        for j in range(n_seg):
            th = 2 * math.pi * j / n_seg
            e = edge(th)
            l = lerp(e, roof.L - 0.14, v)
            p_base = roof.p0(th, l)
            h, crown, tone = mound.field(p_base.x, p_base.y)
            # the lip: from under, out over the thatch, to the sod's full thickness
            T = 0.15 + 0.1 * vk.fbm((math.cos(th) * 2.3, math.sin(th) * 2.3, 7.0), 1.0, seed * 0.7 % 20, 2)
            lip = smoothstep(0.0, 0.07, v)
            lift = lerp(-0.02, T + 0.1, lip) + h * smoothstep(0.04, 0.42, v)
            top_fade = smoothstep(1.0, 0.86, v)
            lift *= lerp(0.55, 1.0, top_fade)
            q = roof.p(th, l, lift)
            arc = (roof.L - l)
            uv = (arc * math.cos(th) + uoff[0], arc * math.sin(th) + uoff[1])
            hk = smoothstep(0.03, 0.3, h)
            dry = smoothstep(-0.2, 0.7, tone + 0.25 * vk.fbm((p_base.x, p_base.y, 5.0), 0.7, seed * 0.13, 2))
            top = tuple(lerp(CROWN_GREEN[c], CROWN_DRY[c], dry) for c in range(3))
            tint = tuple(lerp(HOLLOW[c], top[c], hk) for c in range(3))
            soil = smoothstep(0.06, 0.012, v)
            tint = tuple(lerp(tint[c], SOIL[c], soil) for c in range(3))
            idx = g.vert(q, (0, 0, 1), uv, C(tint, lerp(0.6, 1.0, smoothstep(0.0, 0.3, h))))
            ring.append(idx)
            records[idx] = (th, l, h, crown, tone)
        rings.append(ring)
    for iv in range(len(rings) - 1):
        stitch(g, rings[iv], rings[iv + 1], m)
    # the cap under the crown timbers
    top = rings[-1]
    c = sum((g.co[i] for i in top), Vector((0, 0, 0))) / len(top)
    apex = g.vert(c + Vector((0, 0, 0.04)), (0, 0, 1), (uoff[0], uoff[1]), C(CROWN_GREEN, 0.8))
    for j in range(len(top)):
        g.face((top[j], top[(j + 1) % len(top)], apex), m)
    vk.smooth_normals(g, v0, f0)
    return records


def cushions(kit, roof, mound, edge, seed, count=27):
    """Real cushions on the mound: low moss domes, each its own lumpy 30-40 tri piece, sunk in the turf skin. Where one meets the skin or a neighbour there's a hard crease the coarse skin can't make, the AO bake darkens it,
    and they break the mound's outline. Fills mound.domes: (x, y, r, h, theta, l) in plan, for what grows between them."""
    g = kit.geo
    m = kit.m("turf")
    rng = seeded(seed, "cushions")
    uoff = (rng.uniform(0, 5), rng.uniform(0, 5))
    placed = []
    for try_ in range(900):
        if len(placed) >= count:
            break
        th = (try_ * 2.39996 + rng.uniform(-0.25, 0.25)) % (2 * math.pi)
        v = rng.random() ** 1.25 * 0.84 + 0.04
        e = edge(th)
        l = lerp(e, roof.L - 0.14, v)
        pick = rng.random()
        r = rng.uniform(0.4, 0.56) if pick < 0.3 else (rng.uniform(0.27, 0.38) if pick < 0.8 else rng.uniform(0.17, 0.24))
        q0 = roof.p0(th, l)
        if math.hypot(q0.x - mound.apex[0], q0.y - mound.apex[1]) < 0.62:
            continue
        if any((q0.x - d[0]) ** 2 + (q0.y - d[1]) ** 2 < ((r + d[2]) * 0.7) ** 2 for d in placed):
            continue
        h = r * rng.uniform(0.24, 0.4)
        placed.append((q0.x, q0.y, r, h, th, l))
    for x, y, r, h, th, l in placed:
        speed = max(roof.speed(th, l), 0.25)
        big_one = r > 0.36
        sides = 9 if big_one else 7
        a0 = rng.uniform(0, 6.28)
        stretch = rng.uniform(0.82, 1.2)
        p1_, p2_ = rng.uniform(0, 6.28), rng.uniform(0, 6.28)
        k = [1.0 + 0.17 * math.sin(2 * (a0 + 2 * math.pi * s / sides) + p1_) + 0.1 * math.sin(3 * (a0 + 2 * math.pi * s / sides) + p2_) + rng.uniform(-0.05, 0.05) for s in range(sides)]
        u_d = (rng.uniform(0, 5), rng.uniform(0, 5))
        dry = rng.random() ** 1.3
        top = tuple(lerp(CROWN_GREEN[i], CROWN_DRY[i], dry) * rng.uniform(0.92, 1.06) for i in range(3))
        v0 = len(g.co)
        f0 = len(g.faces)
        rings = []
        profile = ((1.0, -0.22), (0.82, 0.52), (0.46, 0.92)) if big_one else ((1.0, -0.22), (0.66, 0.68))
        last = len(profile) - 1

        def on_roof(dx, dy, fz):
            th2 = th + dx / speed
            l2 = min(max(l + dy, edge(th2) + 0.02), roof.L - 0.14)
            return roof.p(th2, l2, mound.lift(roof, edge, seed, th2, l2) + h * fz)
        for j, (fr, fz) in enumerate(profile):
            row = []
            for s in range(sides):
                a = a0 + 2 * math.pi * s / sides
                dx = math.cos(a) * stretch * r * fr * k[s]
                dy = math.sin(a) / stretch * r * fr * k[s]
                q = on_roof(dx, dy, fz * rng.uniform(0.96, 1.04))
                f_t = j / last
                tint = tuple(lerp(lerp(HOLLOW[i], top[i], 0.35), top[i], smoothstep(0.0, 0.8, f_t)) for i in range(3))
                row.append(g.vert(q, (0, 0, 1), (dx * 1.15 + u_d[0], dy * 1.15 + u_d[1]), C(tint, lerp(0.62, 1.0, f_t))))
            rings.append(row)
        apex = g.vert(on_roof(rng.uniform(-0.05, 0.05) * r, 0.0, 1.0), (0, 0, 1), (u_d[0], u_d[1]), C(top, 1.0))
        for j in range(last):
            for s in range(sides):
                s1 = (s + 1) % sides
                g.face((rings[j][s], rings[j][s1], rings[j + 1][s1], rings[j + 1][s]), m)
        for s in range(sides):
            g.face((rings[last][s], rings[last][(s + 1) % sides], apex), m)
        vk.smooth_normals(g, v0, f0)
    mound.domes = placed


def turf_cards(kit, roof, mound, edge, cards, seed, doors, density=1.0):
    """What grows on the mound, in clusters: soft wisps of fine grass on the crowns of the cushions, nothing in the creases; blossom in three drifts round the rim (mats lying on the sod, a few standing), and ivy that
    runs from the rim over the straw. Calm areas stay calm."""
    g = kit.geo
    rng = seeded(seed, "cards")

    def surf(th, l):
        q0 = roof.p0(th, l)
        h, crown, tone = mound.field(q0.x, q0.y)
        # (the same lift as turf()'s, or what grows near the lip floats)
        lift = max(mound.lift(roof, edge, seed, th, l), 0.16) + mound.dome_at(q0.x, q0.y)
        return roof.p(th, l, lift), roof.n(th, l), h, crown, tone

    def l_of(th, v):
        return lerp(edge(th), roof.L - 0.3, v)

    def plant(kind, th, v, size, flare=0.3, n_cards=3, sink=0.07, shade=None):
        pk = cards.pick(kind, rng)
        if not pk:
            return
        slot, rect, asp = pk
        l = l_of(th, v)
        p, n, h, crown, tone = surf(th, l)
        up0 = (n + Vector((0, 0, 0.6))).normalized()
        s0 = vk.vc.any_perp(up0)
        a0 = rng.uniform(0, 3.14)
        sh = shade if shade is not None else lerp(0.25, 0.8, crown) + rng.uniform(-0.1, 0.1)
        for c_ in range(n_cards):
            a = a0 + c_ * math.pi / n_cards
            side = vk.vc.rot_about(s0, up0, a)
            fwd = up0.cross(side)
            # the cards lean out a little from the clump's centre so it reads as a star from above
            lean = rng.choice((-1, 1)) * flare * rng.uniform(0.5, 1.0)
            up = (up0 + fwd * lean).normalized()
            w_c = size * rng.uniform(0.85, 1.15)
            h_c = w_c * min(asp, 1.2)
            card(g, kit, p - n * sink, up, side, h_c, w_c, slot, rect, nrm=(n * 0.8 + up0 * 0.4).normalized(), ao0=0.4, ao1=1.0, bend=0.12, flutter=0.2, rng=rng, shade=sh)

    def mat(kind, th, v, size, shade):
        """A mat of blossom lying on the sod, facing out and a little up: from the game camera a flower seen from above is a face, not an edge."""
        pk = cards.pick(kind, rng)
        if not pk:
            return
        slot, rect, asp = pk
        l = l_of(th, v)
        p, n, h, crown, tone = surf(th, l)
        side = vk.vc.rot_about(roof.fp.t(th), n, rng.uniform(-0.9, 0.9))
        up_slope = n.cross(side).normalized()
        if up_slope.z < 0:
            up_slope = -up_slope
        up = (up_slope + n * rng.uniform(0.2, 0.42)).normalized()
        card(g, kit, p - up * (size * asp * 0.12) + n * 0.07, up, side, size * min(asp, 1.2), size, slot, rect, nrm=(n + Vector((0, 0, 0.3))).normalized(), ao0=0.72, ao1=1.0, bend=0.06, flutter=0.12, shade=shade)

    def plant_at(kind, p, n, size, flare=0.25, n_cards=2, sink=0.1, shade=0.5, clamp=1.2, ao0=0.28, ao1=1.0):
        """A clump standing at a point, its foot sunk in the sod (and dark), so it grows out of the turf and has no flat bottom."""
        pk = cards.pick(kind, rng)
        if not pk:
            return
        slot, rect, asp = pk
        up0 = (n + Vector((0, 0, 0.7))).normalized()
        s0 = vk.vc.any_perp(up0)
        a0 = rng.uniform(0, 3.14)
        for c_ in range(n_cards):
            out = vk.vc.rot_about(s0, up0, a0 + c_ * 2 * math.pi / n_cards + rng.uniform(-0.25, 0.25))
            side = up0.cross(out).normalized()
            up = (up0 + out * (flare * rng.uniform(0.7, 1.1))).normalized()
            w_c = size * rng.uniform(0.88, 1.12)
            card(g, kit, p - up0 * sink + out * (w_c * 0.16), up, side, w_c * min(asp, clamp), w_c, slot, rect, nrm=(n * 0.8 + up0 * 0.4).normalized(), ao0=ao0, ao1=ao1, bend=0.1, flutter=0.18, shade=shade)

    def at_crease(dome, ang=None):
        """A point at a cushion's foot, in the crease where it meets the sod. Returns (p, n)."""
        ang = rng.uniform(0, 6.28) if ang is None else ang
        x, y, r_, h_, th_, l_ = dome
        k = rng.uniform(0.86, 1.0)
        qx, qy = x + math.cos(ang) * r_ * k, y + math.sin(ang) * r_ * k
        th2 = math.atan2(qy / roof.B, qx / roof.A)
        s2 = math.hypot(qx / roof.A, qy / roof.B)
        lo, hi = 0.0, roof.L
        for _ in range(14):
            m_ = (lo + hi) * 0.5
            if roof.sz(m_)[0] > s2:
                lo = m_
            else:
                hi = m_
        l2 = (lo + hi) * 0.5
        return roof.p(th2, l2, max(mound.lift(roof, edge, seed, th2, l2), 0.16)), roof.n(th2, l2), th2, l2

    grass = "wisp" if cards.d and "wisp" in cards.d else "tussock"
    # grass grows in the creases between the cushions: tufts at a cushion's foot, more on some than on others. Nothing lies flat on a crown
    for dome in mound.domes:
        if rng.random() < 0.3:
            continue
        a_ = rng.uniform(0, 6.28)
        for k in range(rng.randint(1, 3)):
            p, n, _, _ = at_crease(dome, a_ + rng.uniform(-0.7, 0.7))
            size = rng.uniform(0.2, 0.42)
            plant_at(grass, p, n, size, flare=0.55, n_cards=3, sink=0.26 * size, shade=rng.uniform(0.12, 0.42), ao1=0.82)
    # a few shocks on the biggest cushions' shoulders, which break the outline
    big = sorted(mound.domes, key=lambda d: -d[2])[:6]
    for dome in big:
        p, n, _, _ = at_crease(dome)
        size = rng.uniform(0.42, 0.6)
        plant_at(grass, p, n, size, flare=0.6, n_cards=4, sink=0.26 * size, shade=rng.uniform(0.15, 0.45), ao1=0.86)

    # grass along the lip, combed down over the straw like a fringe: there's no line where sod meets thatch
    perim = 2 * math.pi * roof.sz(edge(0.0))[0] * max(roof.A, roof.B)
    for k in range(int(perim / 0.24)):
        if vk.fbm((math.cos(2 * math.pi * k * 0.24 / perim) * 3.0, math.sin(2 * math.pi * k * 0.24 / perim) * 3.0, 1.5), 1.0, seed * 0.37 % 20, 2) < -0.2:
            continue
        th = 2 * math.pi * (k + rng.uniform(-0.45, 0.45)) * 0.24 / perim
        pk = cards.pick(grass, rng)
        if not pk:
            break
        slot, rect, asp = pk
        e = edge(th)
        ln = rng.uniform(0.18, 0.34) if rng.random() < 0.8 else rng.uniform(0.34, 0.48)
        w = rng.uniform(0.1, 0.17)
        rect = (rect[0], lerp(rect[1], rect[3], 0.42), rect[2], rect[3])
        pth = [roof.p(th, e + 0.16, 0.16), roof.p(th, e - ln * 0.3, 0.25), roof.p(th, e - ln, 0.21)]
        card(g, kit, pth[0], Vector((0, 0, 1)), roof.fp.t(th), ln, w, slot, rect, nrm=(roof.n(th, e) + Vector((0, 0, 0.4))).normalized(), ao0=0.36, ao1=0.7, bend=0.05, flutter=0.15, path=pth, shade=rng.uniform(0.2, 0.45))

    # flowers: woven through the rim and the creases, in several sizes, some standing. Three drifts, each with its own colour, thinning out; a mass from far, sprigs from near
    has_sprigs = bool(cards.d) and "low_pink" in cards.d
    a0 = (doors[0][0] + rng.choice((-1, 1)) * rng.uniform(0.35, 0.8)) if doors else rng.uniform(0, 6.28)
    drifts = [(a0 + k * 2 * math.pi / 3 + (rng.uniform(-0.5, 0.5) if k else 0.0), col) for k, col in enumerate(("pink", "white", "mixed"))]

    def rim_spot(dth, spread):
        th = dth + rng.gauss(0, spread)
        v = abs(rng.gauss(0.08, 0.11)) + 0.005
        return th, l_of(th, v)

    def near_domes(dth):
        return [d for d in mound.domes if abs(math.atan2(math.sin(d[4] - dth), math.cos(d[4] - dth))) < 0.65]

    for dth, col in drifts:
        if not has_sprigs:
            kind = "flowers"
            for k in range(12):
                mat(kind, dth + rng.gauss(0, 0.25), abs(rng.gauss(0.09, 0.11)) + 0.01, rng.uniform(0.36, 0.5), rng.uniform(0.45, 0.6))
            continue
        # the heart of the drift, for the far camera: a few bigger bunches in the rim, tilted up to it
        domes_d = near_domes(dth)
        for k, (size_kind, n_k, sz, standing) in enumerate((("blossom", 6, (0.24, 0.36), False), ("cluster", 22, (0.17, 0.3), False), ("low", 14, (0.09, 0.14), False), ("spray", 9, (0.18, 0.28), True), ("tall", 6, (0.09, 0.13), True))):
            kind = size_kind + "_" + col
            for j in range(n_k):
                if domes_d and rng.random() < 0.5:
                    p, n, _, _ = at_crease(rng.choice(domes_d))
                else:
                    th, l = rim_spot(dth, 0.3 if size_kind in ("low", "tall") else 0.22)
                    p, n, _, _, _ = surf(th, l)
                s_ = rng.uniform(*sz)
                if standing:
                    plant_at(kind, p, n, s_, flare=0.2, sink=0.02, shade=rng.uniform(0.45, 0.6), clamp=4.0, ao0=0.55)
                else:
                    pk = cards.pick(kind, rng)
                    slot, rect, asp = pk
                    side = vk.vc.rot_about(vk.vc.any_perp(n), n, rng.uniform(0, 6.28))
                    up = n.cross(side).normalized()
                    if up.z < 0:
                        up = -up
                    up = (up + n * rng.uniform(0.45, 0.95)).normalized()
                    card(g, kit, p - up * (s_ * asp * 0.1) + n * 0.02, up, side, s_ * min(asp, 1.4), s_, slot, rect, nrm=(n + Vector((0, 0, 0.3))).normalized(), ao0=0.6, ao1=1.0, bend=0.06, flutter=0.12, shade=rng.uniform(0.45, 0.6))
        # strays beyond the drift, alone among the cushions
        for j in range(6):
            dome = rng.choice(mound.domes)
            p, n, _, _ = at_crease(dome)
            plant_at(rng.choice(("tall_", "spray_")) + col, p, n, rng.uniform(0.1, 0.16), flare=0.2, sink=0.02, shade=rng.uniform(0.45, 0.6), clamp=4.0, ao0=0.55)

    # ivy: from the rim, down the straw, over the drip edge. In two or three clusters, never in front of a door.
    gaps = [(th - 0.7, th + 0.7) for th, _ in doors]
    clusters = []
    for k in range(40):
        a = rng.uniform(0, 6.28)
        if any(g0 < a < g1 or g0 < a + 6.283 < g1 for g0, g1 in gaps):
            continue
        if all(abs(math.atan2(math.sin(a - q), math.cos(a - q))) > 1.2 for q in clusters):
            clusters.append(a)
        if len(clusters) == 3:
            break
    for cth in clusters:
        for k in range(rng.randint(2, 4)):
            th = cth + rng.uniform(-0.2, 0.2)
            pk = cards.pick("ivy", rng)
            if not pk:
                break
            slot, rect, asp = pk
            w = rng.uniform(0.34, 0.5)
            seg = w * asp  # how long the strand is at this width
            l0 = edge(th) + 0.3
            side = roof.fp.t(th)
            # a strand down the surface, then the next from where it ends, the last one free of the eave
            done = 0.0
            n_st = 1 + int(l0 / max(seg * 0.8, 0.5))
            for st in range(min(n_st, 3)):
                pk2 = pk if st == 0 else cards.pick("ivy", rng)
                slot2, rect2, asp2 = pk2
                pth = []
                for s_ in range(5):
                    f = s_ / 4
                    d = done + f * seg
                    l = l0 - d
                    if l > 0.02:
                        lift = 0.25 + 0.14 * smoothstep(edge(th) - 0.12, edge(th) + 0.1, l) + 0.06 * smoothstep(0.5, 0.0, l)
                        pth.append(roof.p(th + 0.03 * math.sin(d * 2.1 + st), l, lift))
                    else:
                        tip = roof.p(th, 0.02, 0.32)
                        pth.append(tip + Vector((0, 0, l - 0.02)))
                # the sprig's stalk is at its top in the sheet (it hangs): v1 first
                card(g, kit, pth[0], Vector((0, 0, 1)), side, seg, w, slot2, (rect2[0], rect2[3], rect2[2], rect2[1]), nrm=(roof.fp.n(th) + Vector((0, 0, 0.5))).normalized(), ao0=0.9, ao1=0.85, bend=0.03, flutter=0.25, path=pth, shade=rng.uniform(0.35, 0.7))
                done += seg * 0.82


def topknot(kit, straw, rng, apex, n=13):
    """The bound topknot: a small cone of straw tied round the pot, sitting on the mound: its own shape, so the mound's cushions can't bury half of it. Tips lie out over the sods. 8 tris a swath x n."""
    g = kit.geo
    m = kit.m("hut_straw")
    a0 = rng.uniform(0, 6.28)
    for k in range(n):
        a = a0 + 2 * math.pi * (k + rng.uniform(-0.25, 0.25)) / n
        d = Vector((math.cos(a), math.sin(a), 0))
        side = Vector((-d.y, d.x, 0))
        reach = rng.uniform(0.46, 0.66)
        drop = rng.uniform(0.22, 0.3)
        w0, w1 = rng.uniform(0.14, 0.2), rng.uniform(0.36, 0.5)
        u0, v0, u1, v1 = straw.pick(rng, 0.1)
        shade = rng.uniform(0.3, 0.7)
        ids = []
        for j, (f, r_, z_) in enumerate(((0.0, 0.1, 0.04), (0.5, 0.46, -0.13), (1.0, reach, -drop))):
            c = apex + d * r_ + Vector((0, 0, z_))
            w = lerp(w0, w1, f)
            n_ = (d * 0.5 + Vector((0, 0, 1))).normalized()
            row = []
            for e in (-1, 1):
                row.append(g.vert(c + side * (e * w * 0.5), (n_ + side * (e * 0.4)).normalized(), (lerp(u0, u1, e * 0.5 + 0.5), lerp(v1, v0, 0.12 + 0.88 * f)), (0.2 * f, shade, lerp(0.62, 1.0, f), 0.2 * f)))
            ids.append(row)
        for j in range(2):
            g.face((ids[j][0], ids[j + 1][0], ids[j + 1][1], ids[j][1]), m)


def smoke_pot(kit, roof, seed, draw=True):
    """A sooty clay pot on the crown. Returns the chimney's anchor (where the smoke starts)."""
    g = kit.geo
    top = roof.p(0.0, roof.L, 0.0)
    pot_c = Vector((top.x, top.y, top.z + 0.12))

    def soot(t):
        return (lerp(0.8, 0.3, t), lerp(0.74, 0.28, t), lerp(0.66, 0.27, t))
    if draw:  # (the finished roof's topknot covers it: only the roof stage shows the pot)
        vk.lathe(g, [(0.2, -0.3), (0.3, -0.02), (0.27, 0.16), (0.19, 0.27), (0.21, 0.34), (0.17, 0.36), (0.14, 0.2)], 9, kit.m("clay"), lambda i, t, an: C(soot(t), lerp(0.75, 1.0, t)), center=pot_c)
    return pot_c + Vector((0, 0, 0.42))


def crown_timbers(kit, roof, trim, seed, base_lift=0.26):
    """The top of the silhouette: three short timbers lashed in a teepee round a sooty smoke pot. It's what the concept's roofs end in. Returns the chimney's anchor."""
    g = kit.geo
    rng = seeded(seed, "crown")
    top = roof.p(0.0, roof.L, 0.0)
    apex_z = top.z + 0.2
    anchor = smoke_pot(kit, roof, seed, draw=False)
    # the bound topknot: a last short course of straw over the turf's top, tied round the pot
    kit.part("straw")
    topknot(kit, Straw(), seeded(seed, "topknot"), Vector((top.x, top.y, top.z + base_lift + 0.14)))
    kit.part("crown")
    rope_band(g, kit, Vector((top.x, top.y, top.z + base_lift + 0.09)), Vector((0, 0, 1)), 0.3, 0.13, rng, sides=10, ao=0.95, trim=trim)
    a0 = rng.uniform(0, 6.28)
    tip_z = apex_z + 0.62
    meet = Vector((top.x, top.y, apex_z + 0.3))
    for k in range(3):
        a = a0 + k * 2.094 + rng.uniform(-0.2, 0.2)
        d = Vector((math.cos(a), math.sin(a), 0))
        foot = meet + d * rng.uniform(0.72, 0.88) - Vector((0, 0, rng.uniform(0.62, 0.72)))
        out = meet - (foot - meet).normalized() * rng.uniform(0.42, 0.62)
        hewn(g, kit, trim, foot, out, rng.uniform(0.11, 0.13), rng.uniform(0.08, 0.095), rng, sides=7, rings=2, tint=(1.12, 1.05, 0.96), ao0=0.85, ao1=1.0, cap1=True, slant=0.5)
    rope_band(g, kit, meet, Vector((0.1, 0.05, 1)), 0.11, 0.14, rng, trim=trim)
    return anchor


# ---------------------------------------------------------------- sods on the roof stage

def sods(kit, roof, edge, seed, cards, l_turf=1.45):
    """The roof stage: the sods going on, laid from the eave side up: one rolling band on the thatch with the seams between cut sods pressed into it, a soil edge at its foot and along its unfinished top, where sods of different
    lengths stop. Grass already takes on some of them. It's the finished roof's lip, half done, so it grows into the finished mound; the rafters above are still open."""
    g = kit.geo
    rng = seeded(seed, "sods")
    m_t = kit.m("turf")
    grass = "wisp" if cards.d and "wisp" in cards.d else "tussock"
    # the sods round the band: each with its own reach up the roof and tone
    s0, _ = roof.sz(l_turf)
    circ = 2 * math.pi * max(roof.A, roof.B) * s0
    n_sods = max(8, int(circ / 0.68))
    reach = [rng.uniform(0.36, 0.86) for _ in range(n_sods)]
    tones = [(rng.uniform(0.74, 1.1), rng.uniform(0.86, 1.14), 0.68) for _ in range(n_sods)]
    seg = max(32, int(circ / 0.17))
    vs = (0.0, 0.08, 0.2, 0.45, 0.7, 0.9, 1.0)
    uoff = rng.uniform(0, 5)
    rows = []
    v0 = len(g.co)
    f0 = len(g.faces)
    for iv, v in enumerate(vs):
        row = []
        for j in range(seg):
            th = 2 * math.pi * j / seg
            q_ = th / (2 * math.pi) * n_sods
            k = int(q_) % n_sods
            fr = q_ - int(q_)
            seam_u = smoothstep(0.1, 0.0, min(fr, 1 - fr))
            # (the reach blends over the seam's width, so a sod's end has a soft corner)
            r_ = reach[k]
            if fr < 0.14:
                r_ = lerp(reach[(k - 1) % n_sods], r_, 0.5 + fr / 0.28)
            elif fr > 0.86:
                r_ = lerp(r_, reach[(k + 1) % n_sods], (fr - 0.86) / 0.28)
            e = edge(th)
            l = e + v * r_
            # a second row of sods above the first: a shallow crease across the band
            seam_v = smoothstep(0.1, 0.0, abs(v * r_ - 0.42)) if r_ > 0.5 else 0.0
            dome = math.sin(math.pi * min(fr * 1.0, 1.0)) * math.sin(math.pi * v)
            lift = lerp(0.1, 0.2, smoothstep(0.0, 0.12, v)) * (1 - 0.8 * smoothstep(0.86, 1.0, v)) + 0.045 * dome - 0.07 * seam_u - 0.05 * seam_v + 0.03
            tone = tones[k]
            soil = max(smoothstep(0.1, 0.0, v), smoothstep(0.88, 1.0, v), 0.75 * seam_u, 0.6 * seam_v)
            tint = tuple(lerp(tone[c], SOIL[c], soil) for c in range(3))
            arc = roof.L - l
            row.append(g.vert(roof.p(th, l, lift), (0, 0, 1), (arc * math.cos(th) + uoff, arc * math.sin(th)), C(tint, lerp(0.62, 1.0, dome ** 0.5))))
        rows.append(row)
    for i in range(len(vs) - 1):
        for j in range(seg):
            j1 = (j + 1) % seg
            g.face((rows[i][j], rows[i][j1], rows[i + 1][j1], rows[i + 1][j]), m_t)
    vk.smooth_normals(g, v0, f0)
    # the first grass, and a little blossom, on some of the sods
    for k in range(n_sods):
        if rng.random() < 0.55:
            th = 2 * math.pi * (k + rng.uniform(0.25, 0.75)) / n_sods
            l = edge(th) + reach[k] * rng.uniform(0.25, 0.7)
            pk = cards.pick(grass, rng)
            if pk:
                slot, rect, asp = pk
                nn = roof.n(th, l)
                up0 = (nn + Vector((0, 0, 0.6))).normalized()
                for c2 in range(2):
                    side = vk.vc.rot_about(roof.fp.t(th), up0, c2 * 1.57 + rng.uniform(-0.3, 0.3))
                    w = rng.uniform(0.32, 0.5)
                    card(g, kit, roof.p(th, l, 0.19), up0, side, w * min(asp, 1.2), w, slot, rect, nrm=nn, ao0=0.5, shade=rng.uniform(0.35, 0.65))
        if rng.random() < 0.3 and cards.d and "blossom_mixed" in cards.d:
            th = 2 * math.pi * (k + rng.uniform(0.25, 0.75)) / n_sods
            l = edge(th) + reach[k] * rng.uniform(0.25, 0.7)
            slot, rect, asp = cards.pick("blossom_mixed", rng)
            nn = roof.n(th, l)
            t_ = roof.fp.t(th)
            up_s = nn.cross(t_).normalized()
            if up_s.z < 0:
                up_s = -up_s
            up0 = (up_s + nn * 0.6).normalized()
            w = rng.uniform(0.28, 0.4)
            card(g, kit, roof.p(th, l, 0.27) - up0 * (w * asp * 0.15), up0, t_, w * min(asp, 1.2), w, slot, rect, nrm=(nn + Vector((0, 0, 0.3))).normalized(), ao0=0.72, shade=0.5)


# ---------------------------------------------------------------- walls

def wall_angles(fp, runs, gaps):
    """Wall posts (theta) and the panels between them (theta0, theta1, is the panel at a run end)."""
    posts, panels = [], []
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        n = max(1, int(round(L / 1.35)))
        ths = [lerp(t0, t1, (k + 0.5) / n) for k in range(n)]
        posts += ths
        edges = [t0] + ths + [t1]
        for k in range(len(edges) - 1):
            panels.append((edges[k], edges[k + 1]))
    return posts, panels


MOTIF_PANELS = (0, 1, 3, 4, 6)  # hut_panels.json: leaf, spiral, sprig, leaf, spiral
CALM_PANELS = (2, 5, 7)  # fallen patch, handprints, stain


def deal_panels(rng, last):
    """The next round of panel images, popped from the end: a motif, then a calm one, and so on."""
    motifs, calm = list(MOTIF_PANELS), list(CALM_PANELS)
    rng.shuffle(motifs)
    rng.shuffle(calm)
    out = []
    while motifs or calm:
        if motifs:
            out.append(motifs.pop())
        if calm:
            out.append(calm.pop())
    if out[-1] == last and len(out) > 1:
        out[-1], out[-2] = out[-2], out[-1]
    return out


def panel_daub(kit, trim, fp, seed, panels, painted, wall_h, wall_kind, stage, rng_tag="daub"):
    """Daub between the posts: each panel its own hand-laid plaster, pillowed out between the posts and tucked behind them, thicker at the foot, with an uneven top edge.
    Painted walls take one panel image each, at random, so the motifs don't march round the house, and the posts hide the seams."""
    g = kit.geo
    rng = seeded(seed, rng_tag)
    sseed = seed * 2.3 % 60
    has_panels = "daub_panels" in vk.SURFACES and os.path.exists(os.path.join(HERE, "hut_panels.json"))
    cells = None
    if has_panels:
        with open(os.path.join(HERE, "hut_panels.json")) as f:
            cells = json.load(f)["panels"]
    bag = []
    last_cell = None
    for pi, (t0, t1) in enumerate(panels):
        daub_here = wall_kind == "daub"
        if stage == 2:
            # the walls stage: the last few panels round the house are still bare wattle
            daub_here = daub_here and pi < int(len(panels) * 0.68)
        wattle_top = wall_h + 0.1
        if stage == 1:
            # the frame stage: weaving begun at the foot, most of the way round
            if pi >= int(len(panels) * 0.72):
                continue
            wattle_top = 0.55 + rng.uniform(-0.1, 0.3)
        L = fp.arc(t0, t1)
        cols = max(4, int(round(L / 0.42)))
        ths = [lerp(t0, t1, j / cols) for j in range(cols + 1)]
        us = [fp.arc(t0, th, 8) for th in ths]
        top_j = [DAUB_TOP + 0.014 * math.sin(us[j] * 3.4 + pi * 1.7) + 0.012 * math.sin(us[j] * 11.1 + pi * 0.6) for j in range(cols + 1)]
        tint = (1.0, rng.uniform(0.95, 1.0), rng.uniform(0.9, 0.98))
        tone = rng.uniform(0.94, 1.03)
        tint = tuple(t * tone for t in tint)
        if daub_here:
            rows = [-0.4, 0.06, 0.6, 1.1, None]  # None: the uneven top
            nrows = len(rows) - 1
            if has_panels and painted:
                if not bag:
                    bag = deal_panels(rng, last_cell)
                last_cell = bag.pop()
                cell = cells[last_cell]
                mat = kit.m("daub_panels")
            elif painted:
                cell = None
                mat = kit.m("daub_painted")
            else:
                cell = None
                mat = kit.m("daub")
            u_off = rng.uniform(0, 8)

            def fn(i, j, rows=rows, cols=cols, ths=ths, us=us, top_j=top_j, cell=cell, u_off=u_off, L=L, tint=tint):
                z = rows[i] if rows[i] is not None else top_j[j]
                u = j / cols
                pillow = math.sin(math.pi * u) ** 0.6
                d = -0.035 + 0.1 * pillow + 0.028 * vk.fbm((ths[j] * 3.0, z * 1.1, pi * 1.3), 1.2, sseed, 2) + 0.05 * smoothstep(0.55, 0.0, z)
                dirt = smoothstep(0.42, 0.04, z + 0.12 * vk.n3((ths[j] * 4, z, 0), 1.0, sseed))
                if cell:
                    # the cell's left and right edges are behind the posts
                    uv = (lerp(cell[0], cell[2], u), lerp(cell[1], cell[3], max(z + 0.05, 0.0) / 1.85))
                    tt = tint
                else:
                    uv = (us[j] / 2.7 + u_off, (z + 0.4) / 1.85) if painted else (us[j] + u_off, z)
                    tt = tuple(lerp(tint[k], (0.72, 0.62, 0.5)[k], dirt * 0.7) for k in range(3))
                ao = lerp(0.72, 1.0, smoothstep(-0.3, 0.3, z)) * lerp(0.85, 1.0, pillow)
                return fp.p(ths[j], d, z), fp.n(ths[j]), uv, C(tt, ao)
            v0 = len(g.co)
            f0 = len(g.faces)
            vk.grid(g, nrows, cols, fn, mat)
            # the top ledge of the plaster, running back to the wattle
            vk.grid(g, 1, cols, lambda i, j, cols=cols, ths=ths, us=us, top_j=top_j: (
                fp.p(ths[j], (-0.035 + 0.1 * math.sin(math.pi * j / cols) ** 0.6) if i == 0 else -0.04, top_j[j] + 0.012 * i), Vector((0, 0, 1)), (0.87 + 0.08 * j / cols, 0.22 + 0.04 * i) if has_panels else (us[j] * 0.3, 0.1 * i), C(tuple(t_ * 0.5 for t_ in tint), 0.6)), kit.m("daub_panels") if has_panels else kit.m("daub"))
            vk.smooth_normals(g, v0, f0)
            # the rail: a thin pole lashed to the posts, holding the wattle, its plaster laid up behind it. It follows the panel's belly
            if stage >= 2:
                th_m = (t0 + t1) * 0.5
                z_r = DAUB_TOP + rng.uniform(-0.008, 0.01)
                pts = [fp.p(lerp(t0, t1, f_), 0.028 + 0.066 * math.sin(math.pi * f_) ** 0.6, z_r - 0.01 * math.sin(math.pi * f_) + rng.uniform(-0.004, 0.004)) for f_ in (0.0, 0.33, 0.67, 1.0)]
                tone_r = rng.uniform(0.95, 1.3)
                vk.vc.tube(g, pts, [rng.uniform(0.036, 0.046) for _ in pts], 4, kit.m(trim.slot("timber")), lambda i, f_, tone_r=tone_r: C((tone_r, tone_r * 0.94, tone_r * 0.84), 0.82), uv_scale_v=1.0, u_tiles=0.25)
                if trim.has("timber"):
                    _tube_to_trim(g, trim, len(pts), 4, rng, "timber", 0.5)
            w_from = DAUB_TOP - 0.1
        else:
            w_from = -0.4
        # the wattle behind it: the band under the eave, or the whole panel where it isn't daubed yet
        wrows = [w_from, wattle_top]
        band = w_from > 0.5 and trim.has("wattle")
        wm = kit.m(trim.slot("wattle")) if band else kit.m("wattle")
        u_w = rng.uniform(0, 6)
        vk.grid(g, 1, cols, lambda i, j, cols=cols, ths=ths, us=us, wrows=wrows, band=band, u_w=u_w: (
            fp.p(ths[j], -0.05 + 0.012 * math.sin(us[j] * 20.0) + 0.018 * math.sin(math.pi * j / cols), wrows[i]), fp.n(ths[j]),
            trim.uv("wattle", us[j] + u_w, float(i)) if band else (us[j], wrows[i]), C((1.25, 1.2, 1.1) if band else (1, 1, 1), lerp(0.95, 0.8, float(i)))), wm)
        # (a window sits in this band: the interior panel is drawn proud of it)


def wall_inside(kit, fp, runs, wall_h, seed, stage):
    """The dark inside of the wall, the floor, the ceiling, the jambs: what you see through a door."""
    g = kit.geo
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        segs = max(3, int(L / 0.75))
        ths = [lerp(t0, t1, j / segs) for j in range(segs + 1)]
        us = [fp.arc(t0, th, 8) for th in ths]
        vk.grid(g, 1, segs, lambda i, j, ths=ths, us=us, segs=segs: (
            fp.p(ths[segs - j], -0.2, -0.05 + i * (wall_h + 0.1)), -fp.n(ths[segs - j]), (us[segs - j], i * wall_h), C((0.75, 0.68, 0.58) if stage < 9 else (1, 1, 1), lerp(0.6, 1.0, i))), kit.m("wattle" if stage < 9 else "interior"))
        for th, sgn in ((t0, -1), (t1, 1)):
            tn = fp.t(th) * sgn
            ids = []
            for d, z in ((0.05, -0.4), (-0.2, -0.4), (-0.2, wall_h + 0.05), (0.03, wall_h + 0.05)):
                ids.append(g.vert(fp.p(th, d, z), tn, (0.9 + d * 0.1, 0.1 + 0.03 * z), C((0.9, 0.84, 0.72), 0.7 if z > 0 else 0.6)))
            g.face(ids if sgn > 0 else ids[::-1], kit.m("daub_panels"))
    # the floor: rows from the centre outward, round -theta, so it faces up
    vk.grid(g, 1, 20, lambda i, j: (fp.p(2 * math.pi * (20 - j) / 20, -0.2, 0.0) * (i * 1.0) + Vector((0, 0, 0.03)) if i else Vector((0, 0, 0.03)), Vector((0, 0, 1)), (j / 20 * 8.0, i * 3.0), C((0.9, 0.82, 0.7), 0.8) if stage < 9 else C((0.6, 0.5, 0.4), 0.5)), kit.m("earth" if stage < 9 else "interior"))


def ceiling(kit, fp, wall_h):
    g = kit.geo
    z = wall_h + 0.05
    vk.grid(g, 1, 16, lambda i, j: (fp.p(2 * math.pi * (16 - j) / 16, -0.15, z) * (i * 1.0) + Vector((0, 0, z * (1 - i))) if i else Vector((0, 0, z)), Vector((0, 0, -1)), (j / 16, i), C((0.5, 0.42, 0.34), 0.5)), kit.m("interior"))


def posts(kit, trim, fp, post_ths, wall_h, seed):
    g = kit.geo
    rng = seeded(seed, "posts")
    grids = {}
    for th in post_ths:
        base = fp.p(th, 0.1, -0.4)
        lean = fp.n(th) * rng.uniform(-0.03, 0.035) + fp.t(th) * rng.uniform(-0.035, 0.035)
        top = base + Vector((0, 0, wall_h + 0.55)) + lean
        r = rng.uniform(0.15, 0.185)
        # three kinds of old timber: silvered, warm, dark
        kind = rng.choice(((1.75, 1.85, 1.95), (1.4, 1.48, 1.56), (1.42, 1.2, 0.92), (1.0, 0.94, 0.84), (0.62, 0.6, 0.58)))
        tone = rng.uniform(0.9, 1.1)
        tint = tuple(c_ * tone for c_ in kind)
        grid = hewn(g, kit, trim, base, top, r * 1.12, r * 0.92, rng, sides=8, rings=2, tint=tint, ao0=0.8, ao1=0.95, cap1=True, slant=0.35, vary=True, fold_dir=fp.t(th))
        L = (top - base).length
        grids[th] = (grid, L)
        # the rail's lashing, where the daub ends; the odd one lower down; the odd one up under the beam
        bands = [((DAUB_TOP + 0.4) / L + rng.uniform(-0.012, 0.012), rng.uniform(0.09, 0.16))]
        if rng.random() < 0.2:
            bands.append((rng.uniform(0.2, 0.36), rng.uniform(0.07, 0.12)))
        if rng.random() < 0.25:
            bands.append((rng.uniform(0.84, 0.9), rng.uniform(0.1, 0.17)))
        for f_, w_ in bands:
            rope_band(g, kit, base.lerp(top, f_), top - base, r, w_, rng, trim=trim, hug=(grid, f_, L))
    return grids


def ring_beam(kit, trim, fp, wall_h, seed, post_ths, lash=True, grids=None):
    """Not a torus: straight-ish logs from post to post, their ends overlapping and lashed. It sags a little between posts."""
    g = kit.geo
    rng = seeded(seed, "beam")
    ths = sorted(post_ths)
    for k in range(len(ths)):
        a = ths[k]
        b = ths[(k + 1) % len(ths)] + (2 * math.pi if k == len(ths) - 1 else 0)
        ext = 0.14 / fp.speed(a)
        ta, tb = a - ext, b + ext
        z0 = wall_h + 0.12 + rng.uniform(-0.03, 0.03)
        z1 = wall_h + 0.12 + rng.uniform(-0.03, 0.03)
        p0 = fp.p(ta, 0.045, z0)
        p1 = fp.p(tb, 0.045, z1)
        r = rng.uniform(0.1, 0.125)
        mid = fp.p((ta + tb) * 0.5, 0.045, (z0 + z1) * 0.5 - rng.uniform(0.01, 0.03))
        # two straight lengths with a bend, so it follows the curve
        tone = rng.uniform(0.92, 1.3)
        tb = (tone, tone * 0.95, tone * 0.88)
        hewn(g, kit, trim, p0, mid, r * 1.06, r, rng, sides=6, rings=1, bow=0.0, tint=tb, ao0=0.8, ao1=0.8, cap1=False, cap0=True, slant=0.3)
        hewn(g, kit, trim, mid, p1, r, r * 0.92, rng, sides=6, rings=1, bow=0.0, tint=tb, ao0=0.8, ao1=0.8, cap1=True, cap0=False, slant=0.3)
        if lash:
            grid, L = grids[a]
            f_ = (wall_h - 0.02 + 0.4) / L
            rope_band(g, kit, fp.p(a, 0.1, wall_h), Vector((0, 0, 1)), 0.17, rng.uniform(0.12, 0.18), rng, ao=0.9, trim=trim, hug=(grid, f_, L), tail=False)


def base_stones(kit, fp, runs, seed, frac=1.0):
    """The stone base: a tight lower course of big fieldstones half sunk, a broken upper course of smaller ones on it. Stops at the doors."""
    g = kit.geo
    rng = seeded(seed, "stones")
    placed = []
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        # the lower course, walking along with real lengths so they touch
        th = t0 + 0.02
        while True:
            ln = rng.uniform(0.44, 0.74)
            dth = ln * 0.9 / fp.speed(th)
            if th + dth > t1:
                break
            c = th + dth * 0.5
            if rng.random() < frac:
                ht = rng.uniform(0.2, 0.34)
                dep = rng.uniform(0.32, 0.48)
                rot = Matrix.Rotation(c + math.pi / 2 + rng.uniform(-0.14, 0.14), 3, "Z")
                tone = rng.uniform(0.88, 1.06)
                rock(g, kit, fp.p(c, 0.13 + dep * 0.32, -0.02), (ln * 1.24, dep, ht), rng, tint=(tone, tone * 0.97, tone * 0.92), rot=rot)
                placed.append((c, ht, ln))
            th += dth
        if frac < 1.0:
            continue  # the staked plot: only the first stones are down
        # the upper course: on most of it, not all (1-3 stretches)
        th = t0 + 0.05
        stretch = False
        while True:
            ln = rng.uniform(0.3, 0.52)
            dth = ln * 0.96 / fp.speed(th)
            if th + dth > t1:
                break
            if rng.random() < 0.18:
                stretch = not stretch
            c = th + dth * 0.5
            if stretch and rng.random() < frac * 0.3:
                ht = rng.uniform(0.13, 0.2)
                dep = rng.uniform(0.2, 0.3)
                rot = Matrix.Rotation(c + math.pi / 2 + rng.uniform(-0.2, 0.2), 3, "Z")
                tone = rng.uniform(0.9, 1.1)
                rock(g, kit, fp.p(c, 0.14 + dep * 0.25, 0.19), (ln, dep, ht), rng, tint=(tone, tone * 0.97, tone * 0.92), rot=rot, sink=0.5)
            th += dth


def foot_plants(kit, fp, runs, cards, seed):
    """Grass and flowers at the foot of the wall, in 3-4 clumps, not a hem."""
    g = kit.geo
    rng = seeded(seed, "foot")
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        n_clumps = max(2, int(L / 4.5))
        for c_ in range(n_clumps):
            th0 = lerp(t0, t1, (c_ + rng.uniform(0.2, 0.8)) / n_clumps)
            for k in range(rng.randint(4, 7)):
                th = th0 + rng.gauss(0, 0.12)
                d = rng.uniform(0.42, 0.9)
                kind = rng.choice(("wisp", "wisp", "wisp", "blossom_white", "blossom_gold", "fern"))
                pk = cards.pick(kind, rng)
                if not pk:
                    continue
                slot, rect, asp = pk
                w = rng.uniform(0.3, 0.56)
                h = w * min(asp, 1.2)
                base = fp.p(th, d, -0.03)
                a0 = rng.uniform(0, 6.28)
                for c2 in range(3):
                    a = a0 + c2 * 2.094
                    out = Vector((math.cos(a), math.sin(a), 0))
                    side = Vector((0, 0, 1)).cross(out)
                    card(g, kit, base + out * (w * 0.16), (Vector((0, 0, 1)) + out * rng.uniform(0.35, 0.6)).normalized(), side, h, w, slot, rect, nrm=Vector((0.15, 0.1, 1)).normalized(), ao0=0.45, ao1=1.0, bend=0.18, flutter=0.3, shade=rng.uniform(0.35, 0.65))


def eave_under(kit, trim, roof, fp, wall_h, overhang, seed):
    """Soffit and rafter tails: under the skirt it's a dark surface with the rafters poking through at their own spacing."""
    g = kit.geo
    rng = seeded(seed, "eave")
    seg = max(32, roof.nr * 2)
    drip = 0.05

    def fn(i, j):
        th = 2 * math.pi * j / seg
        if i == 0:
            p = roof.p(th, drip, -0.02)
            nn = Vector((0, 0, -1))
        else:
            p = fp.p(th, -0.16, wall_h + 0.2)
            nn = Vector((0, 0, -1))
        return p, nn, trim.uv("thatch", th * 3.3, 0.2 + 0.2 * i), C((0.5, 0.42, 0.3), 0.45)
    idx = vk.grid(g, 1, seg, fn, kit.m(trim.slot("thatch")))
    # (grid winding here runs from the drip inward, round +th: it faces down)
    for k in range(roof.nr):
        th = roof.rafter_th(k) + rng.uniform(-0.012, 0.012)
        a = fp.p(th, -0.12, wall_h + 0.2)
        b = roof.p(th, rng.uniform(0.1, 0.3), -0.16)
        hewn(g, kit, trim, a, b, 0.085, 0.07, rng, sides=5, rings=1, bow=0.0, ao0=0.6, ao1=0.9, cap1=True, slant=0.3)


def rafter_cage(kit, trim, roof, fp, wall_h, seed, ribs=(), l_from=None):
    """The frame stages: bent rafters on the ring beam, up to a crown hoop, with two hoops lashed across them. The dome's own profile, a hand under where the thatch will lie."""
    g = kit.geo
    rng = seeded(seed, "rafters")
    crown_l = roof.L - 0.45
    for k in range(roof.nr):
        th = roof.rafter_th(k)
        if l_from is None:
            pts = [fp.p(th, -0.02, wall_h + 0.15), roof.p(th, 0.55, -0.17)]
        else:
            pts = [roof.p(th, l_from, -0.12)]
        for q in range(1, 8):
            pts.append(roof.p(th, lerp(l_from if l_from is not None else 0.75, crown_l, q / 7) + rng.uniform(-0.01, 0.01), -0.12))
        radii = [lerp(0.078, 0.05, j / (len(pts) - 1)) for j in range(len(pts))]
        tone = rng.uniform(0.86, 1.02)
        vk.vc.tube(g, pts, radii, 5, kit.m(trim.slot("timber")), lambda i, t, tone=tone: C((tone, tone * 0.97, tone * 0.93), 0.9), uv_scale_v=1.0, u_tiles=0.25)
        if trim.has("timber"):
            # (vc.tube's UVs are v along; the sheet wants u along)
            _tube_to_trim(g, trim, len(pts), 5, rng)
        if k % 2 == 0 and l_from is None:
            rope_band(g, kit, pts[0] + Vector((0, 0, 0.02)), (pts[1] - pts[0]).normalized(), 0.08, 0.11, rng, sides=5, trim=trim)
    hoops = ((crown_l, 0.075, 0.0), (lerp(0.8, crown_l, 0.56), 0.04, 0.0))
    if l_from is None:
        hoops = hoops + ((lerp(0.8, crown_l, 0.22), 0.04, 0.0),)
    for l, r, _ in hoops:
        s, _z = roof.sz(l)
        nh = max(12, int(2 * math.pi * max(roof.A, roof.B) * s / 0.45))
        pts = [roof.p(2 * math.pi * k / nh, l, -0.04) for k in range(nh + 1)]
        vk.vc.tube(g, pts, [r] * len(pts), 5, kit.m(trim.slot("timber")), lambda i, t: C((0.98, 0.95, 0.9), 0.9), uv_scale_v=1.0, u_tiles=0.25)
        if trim.has("timber"):
            _tube_to_trim(g, trim, len(pts), 5, rng)
    for x in ribs:
        pts = []
        for k in range(17):
            y = lerp(-roof.B * 0.98, roof.B * 0.98, k / 16)
            s_ = math.sqrt((x / roof.A) ** 2 + (y / roof.B) ** 2)
            if s_ >= 1.0:
                continue
            q = _roof_at_plan(roof, x, y)
            pts.append(q + Vector((0, 0, 0.1)))
        vk.vc.tube(g, pts, [0.07] * len(pts), 6, kit.m(trim.slot("timber")), lambda i, t: C((0.8, 0.75, 0.7), 0.85), uv_scale_v=1.0, u_tiles=0.25)
        if trim.has("timber"):
            _tube_to_trim(g, trim, len(pts), 6, rng)


def _tube_to_trim(g, trim, rings, sides, rng, strip="timber", across=1.0):
    """The last vc.tube's verts: rewrites their UVs into a strip (u along the grain, v around)."""
    n = rings * (sides + 1)
    u0 = rng.uniform(0, 3)
    start = len(g.co) - n
    along = 0.0
    for i in range(rings):
        if i:
            along += (g.co[start + i * (sides + 1)] - g.co[start + (i - 1) * (sides + 1)]).length
        for s in range(sides + 1):
            g.uv[start + i * (sides + 1) + s] = trim.uv(strip, along + u0, s / sides * across)


def _roof_at_plan(roof, x, y):
    """The roof's point above a plan position, for ribs over a long hall."""
    th = math.atan2(y / roof.B, x / roof.A)
    s = math.sqrt((x / roof.A) ** 2 + (y / roof.B) ** 2)
    lo, hi = 0.0, roof.L
    for _ in range(18):
        m = (lo + hi) * 0.5
        if roof.sz(m)[0] > s:
            lo = m
        else:
            hi = m
    return roof.p(th, (lo + hi) * 0.5, 0.0)


# ---------------------------------------------------------------- the house

def curtains(g, kit, trim, center, c_out, tn, w, rng):
    """The door's linen: two drapes hung from the lintel, gathered and tied back to the jambs at hip height, falling free below. Its folds are in the shape: pleats that bunch where it's tied.
    The hem's woven bands are at the bottom of the cloth (v 0). About 60 tris a drape."""
    m = kit.m("curtain")
    half = w * 0.5
    z_tie = rng.uniform(0.82, 0.92)
    zs = [DOOR_H + 0.03, 1.42, 1.1, z_tie, 0.52, 0.02]
    for sgn in (-1, 1):
        ph = rng.uniform(0, 6.28)
        cols = 8
        pleats = rng.uniform(1.9, 2.4)
        grid = []
        v0 = len(g.co)
        f0 = len(g.faces)
        for iz, z in enumerate(zs):
            f_tie = smoothstep(DOOR_H, z_tie, z) if z >= z_tie else smoothstep(0.0, z_tie, z)
            inner = lerp(0.02 if z >= z_tie else half - 0.42, half - 0.2, f_tie)
            outer = half - 0.015
            row = []
            for j in range(cols + 1):
                u = j / cols
                x = lerp(inner, outer, u)
                fold = (0.03 + 0.05 * f_tie) * math.sin(u * pleats * 2 * math.pi + ph + 0.25 * iz)
                q = center + tn * (sgn * x) + c_out * (0.16 + fold + 0.05 * f_tie) + Vector((0, 0, z - 0.012 * math.sin(u * 3 + ph)))
                # the cloth keeps its width in the texture: u is across the bolt, v is up it
                row.append(g.vert(q, c_out, ((u * 0.5 + (0.0 if sgn > 0 else 0.5)), z / 2.0 + 0.004), C((1, 0.98, 0.94), lerp(0.72, 1.0, smoothstep(0.0, 0.5, z)) * (0.8 + 0.2 * (0.5 + 0.5 * math.sin(u * pleats * 2 * math.pi + ph))), sway=0.25 * smoothstep(z_tie, 0.0, z))))
            grid.append(row)
        for i in range(len(zs) - 1):
            for j in range(cols):
                q = (grid[i][j], grid[i][j + 1], grid[i + 1][j + 1], grid[i + 1][j])
                g.face(q if sgn > 0 else q[::-1], m)
        vk.smooth_normals(g, v0, f0)
        # the tie: twine round the gathered cloth
        c = center + tn * (sgn * (half - 0.11)) + c_out * 0.2 + Vector((0, 0, z_tie))
        rope_band(g, kit, c, Vector((0.0, 0.0, 1.0)), 0.125, 0.07, rng, sides=9, trim=trim, tail=False)


def threshold(g, kit, center, c_out, tn, w, th, rng):
    """The doorstep: flat stones side by side, each with its own turn and height."""
    x = -(w + 0.26) * 0.5
    while x < (w + 0.26) * 0.5 - 0.1:
        ln = min(rng.uniform(0.42, 0.62), (w + 0.26) * 0.5 - x)
        rock(g, kit, center + c_out * rng.uniform(0.38, 0.46) + tn * (x + ln * 0.5) + Vector((0, 0, -0.03)), (ln * 1.04, rng.uniform(0.58, 0.72), rng.uniform(0.13, 0.18)), rng,
             rot=Matrix.Rotation(th - math.pi / 2 + rng.uniform(-0.09, 0.09), 3, "Z"), sink=0.6, sides=9, jag=(0.76, 1.18), top_r=0.88)
        x += ln


def window(g, kit, trim, fp, th, zc, w, h, rng):
    """A small window in the wall at angle th: a glowing opening (the interior material), a pole frame with a sill, a lattice of thin sticks."""
    n = fp.n(th)
    t = fp.t(th)
    up = Vector((0, 0, 1))
    c = fp.p(th, 0.075, zc)
    rows, cols = 2, 3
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
    fr = 0.04
    o = n * 0.05
    corners = [c - t * (w * 0.5 + fr) - up * (h * 0.5 + fr), c + t * (w * 0.5 + fr) - up * (h * 0.5 + fr),
               c + t * (w * 0.5 + fr) + up * (h * 0.5 + fr), c - t * (w * 0.5 + fr) + up * (h * 0.5 + fr)]
    for k in range(4):
        a, b = corners[k] + o, corners[(k + 1) % 4] + o
        ext = (b - a).normalized() * 0.07
        hewn(g, kit, trim, a - ext, b + ext, fr * (1.45 if k == 0 else 1.05), fr * (1.35 if k == 0 else 0.95), rng, sides=5, rings=1, bow=0.0, ao0=0.8, ao1=0.8, cap1=True, cap0=True, slant=0.4)
    for f in (-0.17, 0.17):
        hewn(g, kit, trim, c + t * (w * f) - up * (h * 0.5) + n * 0.03, c + t * (w * f) + up * (h * 0.5) + n * 0.03, 0.015, 0.014, rng, sides=3, rings=1, bow=0.0, tint=(1.1, 1.0, 0.86), ao0=0.8, ao1=0.8, cap1=False, slant=0.0)
    hewn(g, kit, trim, c - t * (w * 0.5) + up * (h * 0.08) + n * 0.035, c + t * (w * 0.5) + up * (h * 0.08) + n * 0.035, 0.015, 0.014, rng, sides=3, rings=1, bow=0.0, tint=(1.1, 1.0, 0.86), ao0=0.8, ao1=0.8, cap1=False, slant=0.0)


def build(asset_id, a, b, wall_h, roof_h, overhang, doors, seed, banner_cells=(0,), ribs=(), lanterns_per_door=2, roof_seg=None, windows=(), roof="living", wall="daub",
          painted=True, herbs=3, porch=False, trim_row=0, stage=None, ao_samples=48):
    """Same options as huts.roundhouse (see there). stage: None for the finished house, or 0..3 (STAGES)."""
    kit = HutKit(asset_id, ao_samples)
    g = kit.geo
    S = 9 if stage is None else stage
    rng = random.Random(seed)
    crng = random.Random(seed * 31 + 7 + (stage or 0))
    fp = Footprint(a, b)
    runs, gaps = runs_between_doors(fp, doors)
    perim = fp.arc(0, 2 * math.pi, 256)
    trim = Trim()
    cards = Cards()
    meta = {"radius": round(max(a, b) + overhang, 3), "a": a + overhang, "b": b + overhang, "wall": [a, b], "height": round(wall_h + roof_h, 3), "doors": [], "lights": [], "lanterns": []}
    if stage is not None:
        meta["stage"] = STAGES[stage]
    rf = Roof(fp, wall_h, roof_h, overhang, seed, doors)
    post_ths, panels = wall_angles(fp, runs, gaps)
    z_e = rf.z_e

    # ---- the wall panels and what's inside them
    kit.part("wall")
    if S >= 1:
        panel_daub(kit, trim, fp, seed, panels, painted, wall_h, wall if S != 1 else "wattle", S if S < 3 else 9)
    kit.part("inside")
    if S >= 2:
        wall_inside(kit, fp, runs, wall_h, seed, S)
    if S >= 9:
        ceiling(kit, fp, wall_h)

    # ---- doors: carved posts, a lintel, wattle over the door, a tied-back cloth, a threshold
    kit.part("door")
    for k, (th, w) in enumerate(doors):
        half = (w * 0.5 + 0.02) / fp.speed(th)
        c_out = fp.n(th)
        tn = fp.t(th)
        center = fp.e(th)
        door_pos = center + c_out * 0.9
        if S == 0:
            for sgn in (-1, 1):
                base = fp.p(th + sgn * half, 0.04, -0.3)
                hewn(g, kit, trim, base, base + Vector((0, 0, 1.5)), 0.055, 0.042, crng, sides=5, rings=1, tint=(1.1, 1.0, 0.86), cap1=True)
                vk.ribbon(g, base + Vector((0, 0, 1.12)), Vector((0.1 * sgn, 0, -1)), crng.uniform(0.4, 0.55), 0.09, kit.m("ribbon"), crng, tint=vk.PALETTE[("ochre", "leaf")[sgn > 0]])
            meta["doors"].append({"pos": vk.to_godot(door_pos), "out": vk.to_godot(c_out)})
            continue
        if S >= 2:
            for d, flip in ((-0.05, False), (-0.2, True)):
                pts = [fp.p(th - half, d, DOOR_H + 0.08), fp.p(th + half, d, DOOR_H + 0.08), fp.p(th + half, d, wall_h + 0.1), fp.p(th - half, d, wall_h + 0.1)]
                nn = -c_out if flip else c_out
                if flip or not trim.has("wattle"):
                    ids = [g.vert(p, nn, (p.x + p.y, p.z), C((1, 1, 1), 0.55)) for p in pts]
                    g.face(ids[::-1] if flip else ids, kit.m("wattle" if not flip else "interior"))
                else:
                    ids = [g.vert(p, nn, trim.uv("wattle", (p.x + p.y), (p.z - DOOR_H - 0.08) / 0.6), C((1.2, 1.15, 1.05), 0.7)) for p in pts]
                    g.face(ids, kit.m(trim.slot("wattle")))
        for sgn in (-1, 1):
            base = fp.p(th + sgn * half, 0.04, -0.4)
            top = base + Vector((0, 0, wall_h + 0.6))
            vk.trim_post(g, kit, base, top, 0.17, trim_row, rng, sides=9, plain_foot=0.55, knob=False)
        lin0 = fp.p(th - half, 0.045, DOOR_H + 0.06) - tn * 0.12
        lin1 = fp.p(th + half, 0.045, DOOR_H + 0.06) + tn * 0.12
        lin_c = (lin0 + lin1) * 0.5
        lin_rot = Matrix.Rotation(th - math.pi / 2, 3, "Z")
        L_lin = (lin1 - lin0).length
        v_l = len(g.co)
        vk.box(g, lin_c, (L_lin, 0.2, 0.26), kit.m("trim"), col=C((1, 0.95, 0.88), 0.95), rot=lin_rot)
        row_l = (trim_row + 1) % 4
        for vi in range(v_l, len(g.co)):
            q = lin_rot.transposed() @ (g.co[vi] - lin_c)
            g.uv[vi] = ((q.x + L_lin / 2) / 1.1, 1.0 - (row_l + 1) * 0.25 + 0.01 + 0.23 * (q.z / 0.26 + 0.5))
        if S < 9:
            if S >= 2:
                threshold(g, kit, center, c_out, tn, w, th, crng)
            meta["doors"].append({"pos": vk.to_godot(door_pos), "out": vk.to_godot(c_out)})
            continue
        cell = banner_cells[k % len(banner_cells)]
        side = 1 if rng.random() < 0.5 else -1
        vk.cloth(g, center + c_out * 0.02 + Vector((0, 0, DOOR_H + 0.02)), tn * side, Vector((0, 0, -1)), w * 0.72, DOOR_H - 0.1, kit.m("cloth"), rng, cols=6, rows=7, fold=0.032, gather=0.22, cell=cell)
        curtains(g, kit, trim, center, c_out, tn, w, seeded(seed, "curtain%d" % k))
        threshold(g, kit, center, c_out, tn, w, th, rng)
        for s in range(1):
            rock(g, kit, center + c_out * (1.0 + 0.55 * s) + tn * rng.uniform(-0.2, 0.2), (rng.uniform(0.44, 0.62), rng.uniform(0.36, 0.5), 0.09), rng, sink=0.7, sides=9, jag=(0.68, 1.22), top_r=0.86)
        meta["doors"].append({"pos": vk.to_godot(door_pos), "out": vk.to_godot(c_out)})
        meta["lights"].append({"pos": vk.to_godot(center - c_out * 0.9 + Vector((0, 0, 1.0))), "kind": "hearth"})
        for sgn in ((-1, 1) if lanterns_per_door == 2 else (side * -1,)):
            hp = center + c_out * 0.42 + tn * sgn * (w * 0.5 + 0.42) + Vector((0, 0, wall_h - 0.08))
            glow = vk.gourd_lantern(g, kit, hp, length=rng.uniform(0.22, 0.34), scale=rng.uniform(0.95, 1.1), rng=rng)
            vk.rope(g, hp, hp + Vector((0, 0, 0.22)), 0.012, kit.m("rope"), segs=1, sides=4, col=C((0.7, 0.6, 0.5), 0.7))
            meta["lanterns"].append(vk.to_godot(glow))

    # ---- drying bundles under the eave beside the doors
    if S >= 9:
        kit.part("herbs")
        for th, w in doors:
            for k in range(herbs):
                off = (w * 0.5 + 0.75 + k * rng.uniform(0.32, 0.45)) / fp.speed(th)
                ta = th + off * (1 if k % 2 == 0 else -1)
                hp = fp.p(ta, -0.16, wall_h + 0.2).lerp(rf.p(ta, 0.05, -0.02), 0.5)
                vk.hang_bundle(g, kit, hp, rng, length=rng.uniform(0.36, 0.5), twine=0.3)

    # ---- a porch: a cloth canopy on two carved posts over the doorstep, a woven mat under it
    if porch and doors and S >= 1:
        kit.part("porch")
        th, w = doors[0]
        c_out = fp.n(th)
        tn = fp.t(th)
        center = fp.e(th)
        reach = overhang + 1.55
        half_w = w * 0.5 + 0.95
        posts_p = []
        for sgn in (-1, 1):
            base = center + c_out * reach + tn * (sgn * half_w) + Vector((0, 0, -0.35))
            top = base + Vector((0, 0, 2.25))
            vk.trim_post(g, kit, base, top, 0.1, (trim_row + 2) % 4, rng, sides=7, plain_foot=0.5)
            posts_p.append(top)
        beam0 = posts_p[0] - tn * 0.25 - Vector((0, 0, 0.08))
        beam1 = posts_p[1] + tn * 0.25 - Vector((0, 0, 0.08))
        hewn(g, kit, trim, beam0, beam1, 0.075, 0.07, rng, sides=6, rings=2, tint=(0.9, 0.84, 0.76), cap0=True, cap1=True)
        meta["porch"] = [vk.to_godot(p) for p in posts_p]
        if S >= 9:
            back_l = center + c_out * (overhang * 0.7) - tn * half_w + Vector((0, 0, wall_h + 0.02))
            back_r = center + c_out * (overhang * 0.7) + tn * half_w + Vector((0, 0, wall_h + 0.02))
            front_l = beam0 + tn * 0.2 + Vector((0, 0, 0.06))
            front_r = beam1 - tn * 0.2 + Vector((0, 0, 0.06))
            cols, rows = 6, 5
            for side_sgn in (1, -1):
                ids = []
                for i in range(rows + 1):
                    f = i / rows
                    row = []
                    for j in range(cols + 1):
                        u = j / cols
                        p = back_l.lerp(back_r, u).lerp(front_l.lerp(front_r, u), f)
                        p.z -= math.sin(math.pi * f) * 0.12 * (0.6 + 0.4 * math.sin(math.pi * u)) + 0.012 * side_sgn
                        nn = Vector((0, 0, side_sgn))
                        row.append(g.vert(p, nn, (u * 2 * half_w, f * reach), C((1, 1, 1), 0.95 if side_sgn > 0 else 0.7, sway=0.35 * math.sin(math.pi * f))))
                    ids.append(row)
                for i in range(rows):
                    for j in range(cols):
                        q = (ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j])
                        g.face(q[::-1] if side_sgn > 0 else q, kit.m("canopy"))
            for k in range(5):
                p = front_l.lerp(front_r, (k + 0.5) / 5) - Vector((0, 0, 0.02))
                vk.ribbon(g, p, Vector((0, 0, -1)), rng.uniform(0.25, 0.4), 0.07, kit.m("ribbon"), rng, tint=vk.PALETTE[["ochre", "moss", "cream", "clay", "leaf"][k]])
            mat_c = center + c_out * (reach * 0.62) + Vector((0, 0, 0.02))
            vk.box(g, mat_c, (2 * half_w - 0.5, reach * 0.7, 0.03), kit.m("reed"), col=C((1, 1, 1), 0.92), rot=Matrix.Rotation(th - math.pi / 2, 3, "Z"), uv_scale=1.0)
            glow = vk.gourd_lantern(g, kit, (beam0 + beam1) * 0.5 - Vector((0, 0, 0.06)), length=0.3, rng=rng)
            meta["lanterns"].append(vk.to_godot(glow))

    # ---- small lattice windows between the posts
    kit.part("windows")
    meta["windows"] = []
    wrng = seeded(seed, "windows")
    srt = sorted(post_ths)
    for want in windows:
        best = None
        for k in range(len(srt)):
            a0, a1 = srt[k], srt[(k + 1) % len(srt)] + (2 * math.pi if k == len(srt) - 1 else 0)
            mid = (a0 + a1) * 0.5
            if any(g0 - 0.15 < mid % (2 * math.pi) < g1 + 0.15 for g0, g1 in gaps):
                continue
            d = abs(math.atan2(math.sin(mid - want), math.cos(mid - want)))
            if best is None or d < best[0]:
                best = (d, mid)
        if best is None or S < 2:
            continue
        th = best[1]
        window(g, kit, trim, fp, th, WIN_Z, 0.46, 0.36, wrng)
        meta["windows"].append({"pos": vk.to_godot(fp.p(th, 0.05, WIN_Z)), "out": vk.to_godot(fp.n(th))})

    # ---- timber
    kit.part("posts")
    if S >= 1:
        post_grids = posts(kit, trim, fp, post_ths, wall_h, seed)
    kit.part("ring_beam")
    if S >= 1:
        ring_beam(kit, trim, fp, wall_h, seed, post_ths, lash=S < 3, grids=post_grids)

    # ---- the stone base
    kit.part("stones")
    base_stones(kit, fp, runs, seed, frac=1.0 if S >= 1 else 0.6)

    # ---- the staked plot
    if S == 0:
        kit.part("plot")
        _plot(kit, trim, fp, runs, crng)

    if S >= 9:
        kit.part("foot")
        foot_plants(kit, fp, runs, cards, seed)

    meta["footprint"] = round(max(a, b) + 0.35, 3)
    meta["eave"] = round(z_e, 3)
    kit.meta = meta
    kit.shape = {"a": a, "b": b, "A": rf.A, "B": rf.B, "z_e": z_e}
    if S < 3:
        kit.part("rafters")
        if S >= 1:
            rafter_cage(kit, trim, rf, fp, wall_h, seed, ribs)
        if S == 2:
            kit.part("ladder")
            # the walls stage: a ladder against the ring beam
            th = doors[0][0] + 1.05 if doors else 1.0
            vk.ladder(g, kit, fp.p(th, 0.95, -0.02), fp.p(th, 0.12, wall_h + 0.42), crng)
        return kit

    # ---- the roof: rafter tails and the soffit, the skirt, then the rest
    kit.part("eave")
    eave_under(kit, trim, rf, fp, wall_h, overhang, seed)
    l_turf = L_TURF
    edge = turf_edge(rf, seed, l_turf)
    trng = seeded(seed, "thatch")
    living = roof == "living"
    finished_living = living and S >= 9
    kit.part("thatch")
    butts = [lb for lb, _ in skirt_courses(l_turf)]
    full = roof != "living" and S >= 9
    straw = Straw()
    if full:
        # thatched all the way up: the same rows, on to the crown
        l_end = rf.L - 0.02
        thatch_skin(kit, trim, rf, butts + [butts[-1] + 0.6 * k for k in range(1, int((rf.L - 0.6 - butts[-1]) / 0.6) + 1)], l_end)
        kit.part("straw")
        thatch_rows(kit, rf, straw, seed, butts, rf.L - 0.5)
    else:
        thatch_skin(kit, trim, rf, butts, l_turf + 0.6)
        if S == 3:
            thatch_core(kit, trim, rf, l_turf + 0.5, 0.2, rows=3, seg=max(16, rf.nr))  # (reversed: its inside, seen down through the open rafters)
        kit.part("straw")
        thatch_rows(kit, rf, straw, seed, butts, l_turf + 0.45, under=edge)
    meta["lights"].append({"pos": vk.to_godot(Vector((0, 0, 1.1))), "kind": "inside"})

    if S == 3:
        kit.part("rafters")
        rafter_cage(kit, trim, rf, fp, wall_h, seed, ribs, l_from=l_turf + 0.1)
        kit.part("sods")
        if living:
            sods(kit, rf, edge, seed, cards, l_turf)
        kit.part("crown")
        meta["chimney"] = vk.to_godot(smoke_pot(kit, rf, seed))
        crng2 = seeded(seed, "cradle")
        top = rf.p(0.0, rf.L, 0.0)
        s_c = rf.sz(rf.L - 0.45)[0] * max(rf.A, rf.B)
        for a_ in (0.4, 0.4 + 1.5):
            d_ = Vector((math.cos(a_), math.sin(a_), 0)) * (s_c + 0.14)
            hewn(g, kit, trim, top + d_ - Vector((0, 0, 0.22)), top - d_ - Vector((0, 0, 0.22)), 0.055, 0.05, crng2, sides=5, rings=1, cap0=True, tint=(0.86, 0.76, 0.64))
        return kit
    kit.part("crown")
    chimney = crown_timbers(kit, rf, trim, seed, base_lift=0.36 if living else 0.2)
    meta["chimney"] = vk.to_godot(chimney)
    if not living:
        # a straw roof: a few tufts that took root on the crown
        crng2 = seeded(seed, "roof_tufts")
        for k in range(10):
            th = crng2.uniform(0, 6.28)
            l = rf.L - crng2.uniform(0.25, 1.3)
            pk = cards.pick("tussock", crng2)
            if pk:
                nn = rf.n(th, l)
                up0 = (nn + Vector((0, 0, 0.6))).normalized()
                w = crng2.uniform(0.34, 0.5)
                for c2 in range(2):
                    card(g, kit, rf.p(th, l, 0.12), up0, vk.vc.rot_about(vk.vc.any_perp(up0), up0, c2 * 1.57), w * min(pk[2], 1.2), w, pk[0], pk[1], nrm=nn, ao0=0.5, shade=crng2.uniform(0.35, 0.65))
        return kit

    # ---- the living roof
    kit.part("turf")
    mound_r = rf.sz(l_turf)[0] * max(rf.A, rf.B)
    mound = Mound(rf, seed, mound_r)
    turf(kit, rf, mound, edge, seed)
    cushions(kit, rf, mound, edge, seed)
    kit.part("turf_cards")
    turf_cards(kit, rf, mound, edge, cards, seed, doors)
    for x in ribs:
        pts = []
        for k in range(17):
            y = lerp(-rf.B * 0.98, rf.B * 0.98, k / 16)
            if math.sqrt((x / rf.A) ** 2 + (y / rf.B) ** 2) >= 0.8:
                continue
            q = _roof_at_plan(rf, x, y)
            pts.append(q + Vector((0, 0, 0.36)))
        if len(pts) > 2:
            vk.vc.tube(g, pts, [0.07] * len(pts), 6, kit.m("wood"), lambda i, t: C((0.8, 0.75, 0.7), 0.85), uv_scale_v=1.0, u_tiles=1)
    return kit


def _plot(kit, trim, fp, runs, crng):
    """The staked plot: pegs on the wall line joined by a cord, a centre peg with the cord that drew the circle, a heap of dug earth, a stack of poles, reed bundles, a heap of footing stones, a basket."""
    g = kit.geo
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        n = max(2, int(round(L / 1.05)))
        tops = []
        for k in range(n + 1):
            th = lerp(t0, t1, k / n)
            base = fp.p(th, 0.02, -0.25)
            h = crng.uniform(0.62, 0.78)
            lean = fp.n(th) * crng.uniform(-0.03, 0.04)
            hewn(g, kit, trim, base, base + Vector((0, 0, h)) + lean, 0.042, 0.03, crng, sides=5, rings=1, tint=(1.15, 1.04, 0.88), cap1=True)
            tops.append(base + Vector((0, 0, h - 0.1)) + lean)
        for k in range(len(tops) - 1):
            vk.rope(g, tops[k], tops[k + 1], 0.02, kit.m("rope"), sag=0.04, segs=3, sides=4, col=C((1.0, 0.92, 0.72), 0.95))
    cpeg = Vector((0, 0, -0.25))
    hewn(g, kit, trim, cpeg, cpeg + Vector((0, 0, 0.7)), 0.045, 0.035, crng, sides=5, rings=1, tint=(1.1, 1.0, 0.86))
    th0 = runs[0][0] + 0.6
    vk.rope(g, Vector((0, 0, 0.3)), fp.p(th0, 0.02, 0.32), 0.01, kit.m("rope"), sag=0.12, segs=5, sides=3, col=C((0.95, 0.85, 0.6), 0.9))
    t_mid = 0.5 * (runs[0][0] + runs[0][1])
    # the wall line, dug: a ragged ridge of turned earth along the cord
    for t0, t1 in runs:
        cols = max(8, int(fp.arc(t0, t1) / 0.42))
        sd = crng.uniform(0, 40)

        def trench(i, j, t0=t0, t1=t1, cols=cols, sd=sd):
            th = lerp(t0, t1, j / cols)
            c_, s_ = math.cos(th), math.sin(th)
            w_ = 0.26 + 0.09 * vk.fbm((c_ * 5.0, s_ * 5.0, 1.0), 1.0, sd, 2)
            off = (w_, 0.0, -w_)[i]
            z_ = (-0.02, 0.05 + 0.03 * vk.fbm((c_ * 9.0, s_ * 9.0, 3.0), 1.0, sd + 3, 2), -0.02)[i]
            q = fp.p(th, 0.02 + off + 0.05 * vk.fbm((c_ * 3.0, s_ * 3.0, 5.0), 1.0, sd + 6, 2), z_)
            return q, (0, 0, 1), (q.x * 1.6, q.y * 1.6), C((0.58, 0.47, 0.36), 0.62 if i == 1 else 0.9)
        v_t = len(g.co)
        f_t = len(g.faces)
        vk.grid(g, 2, cols, trench, kit.m("earth"))
        vk.smooth_normals(g, v_t, f_t)
    heap = fp.p(t_mid + 1.0, -0.95, 0.0)
    v_h = len(g.co)
    # (loads tipped side by side: lobes, not one lump)
    for ox, oy, sx, sy, sz in ((0, 0, 0.72, 0.6, 0.5), (0.58, 0.3, 0.52, 0.44, 0.34), (-0.5, 0.26, 0.5, 0.42, 0.3), (0.2, -0.46, 0.46, 0.38, 0.26), (0.98, -0.1, 0.34, 0.3, 0.17)):
        t_ = crng.uniform(0.72, 0.98)
        vk.stone(g, heap + Vector((ox, oy, 0.0)), (sx, sy, sz), crng, kit.m("earth"), subdiv=1, lump=0.34, half=True, flat=0.4, sink=0.04, ao_base=0.42, tint=(t_, t_ * 0.84, t_ * 0.66))
    for k in range(14):
        a_ = crng.uniform(0, 6.28)
        r_ = crng.uniform(0.75, 1.5)
        s_ = crng.uniform(0.07, 0.16)
        vk.stone(g, heap + Vector((0.2 + math.cos(a_) * r_, math.sin(a_) * r_ * 0.8, 0.0)), (s_, s_ * 0.85, s_ * 0.7), crng, kit.m("earth"), subdiv=0, lump=0.3, half=True, flat=0.5, sink=0.02, ao_base=0.5, tint=(0.8, 0.66, 0.5))
    for vi in range(v_h, len(g.co)):
        g.uv[vi] = (g.co[vi].x * 1.6, g.co[vi].y * 1.6 + g.co[vi].z)
    # the spade left in the heap
    sp0 = heap + Vector((0.28, 0.1, 0.18))
    sp1 = sp0 + Vector((0.3, 0.16, 1.05))
    hewn(g, kit, trim, sp0, sp1, 0.024, 0.02, crng, sides=5, rings=1, tint=(1.1, 1.0, 0.86), cap1=True)
    hewn(g, kit, trim, sp1 - Vector((0.1, 0.0, 0.0)), sp1 + Vector((0.1, 0.0, 0.0)), 0.019, 0.019, crng, sides=5, rings=1, tint=(1.1, 1.0, 0.86), cap0=True, cap1=True)
    vk.box(g, sp0 + Vector((-0.03, -0.015, -0.1)), (0.17, 0.03, 0.26), kit.m("logend"), col=C((0.5, 0.42, 0.34), 0.8), rot=Matrix.Rotation(0.4, 3, "Z"))
    sc = fp.p(t_mid - 1.1, -0.8, 0.0)
    along = (fp.p(t_mid - 1.1, 0.0, 0.0) - Vector((0, 0, 0))).normalized()
    across = Vector((-along.y, along.x, 0))
    for off in (-0.55, 0.55):
        p0 = sc + across * off
        hewn(g, kit, trim, p0 - along * 0.42, p0 + along * 0.42, 0.055, 0.05, crng, sides=5, rings=1, tint=(0.78, 0.7, 0.6), cap0=True)
    for row, count in enumerate((5, 4, 2)):
        for k in range(count):
            o = along * ((k - (count - 1) * 0.5) * 0.135 + crng.uniform(-0.01, 0.01))
            p0 = sc + o + Vector((0, 0, 0.052 + row * 0.11))  # (embedded: faceted logs lying on round ones would float)
            d = across * crng.uniform(0.95, 1.2)
            hewn(g, kit, trim, p0 - d, p0 + d, 0.06, 0.054, crng, sides=5, rings=1, tint=(0.98, 0.92, 0.82), cap0=True)
    for off in (-0.5, 0.5):
        rope_band(g, kit, sc + across * off + Vector((0, 0, 0.2)), across, 0.3, 0.07, crng, sides=8, trim=trim)
    rb = fp.p(t_mid + 2.2, -0.75, 0.0)
    ra = (fp.p(t_mid + 2.2, 0.0, 0.0) - Vector((0, 0, 0))).normalized()
    rs = Vector((-ra.y, ra.x, 0))
    for k, (x, z) in enumerate(((-0.17, 0.09), (0.0, 0.09), (0.17, 0.09), (-0.085, 0.235), (0.085, 0.235))):
        p0 = rb + ra * x + Vector((0, 0, z))
        d = rs * crng.uniform(0.75, 0.95)
        vk.straw_roll(g, kit, p0 - d, p0 + d, 0.085, crng)
    pile = fp.p(t_mid - 2.3, -0.7, 0.0)
    for k in range(9):
        a = crng.uniform(0, 2 * math.pi)
        r = crng.uniform(0.0, 0.5)
        sz = crng.uniform(0.26, 0.44)
        rock(g, kit, pile + Vector((math.cos(a) * r, math.sin(a) * r, 0.02 + 0.2 * (0.5 - r))), (sz, sz * 0.8, sz * 0.6), crng, sink=0.3)
    vk.basket(g, kit, fp.p(t_mid + 1.0, -1.75, 0.0), crng, radius=0.24, height=0.3)
