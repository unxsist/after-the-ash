"""The premium round house (buildings part): a heavy golden thatch skirt of combed straw swaths (hair cards) over a stepped body, a thick lumpy living
turf mound on it, hewn timber per unit, daub panels between the posts, a stone base of individual stones in courses.

`build()` takes the same options as huts.roundhouse() and writes the same anchors. Everything is part by part, each part with its own
random stream, so a stage shows the same posts, stones and bundles as the finished house: stage 0..3 grow into it.
See the working notes Concept: art/inbox/buildings_hut_gamecam/, art/inbox/buildings_hut_turnaround/.

The roof is the asset: at the village camera (37 px per metre) a 7 m roof is 260 px, and it's what the eye reads:
  drip edge, rows of straw swaths       the skirt, gold, with soft course lines; 45 degrees to the camera, so it reads as a wide ring
  sod lip, fringe strips, cushions      the mound: big calm light and dark groups, not noise
  flower masses                         in long drifts at the rim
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
    merge = ("wood", "rope", "logend")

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

    def merge_slots(self):
        """wood, rope and logend go on the trim sheet: a surface less each, a draw call per pass per house. Their UVs fold into a strip."""
        trim = Trim()
        if not trim.has("timber"):
            return
        into = {"wood": ("timber", 0.5, 0.5), "rope": ("rope", 0.5, 0.07), "logend": ("timber_old", 0.4, 0.12)}
        idx = {vk.SURFACES.index(k): v for k, v in into.items() if k in self.merge}
        to = vk.SURFACES.index("hut_trim")
        done = set()
        for fi, m in enumerate(self.geo.fmat):
            if m not in idx:
                continue
            strip, k_u, k_v = idx[m]
            for i in self.geo.faces[fi]:
                if i not in done:
                    done.add(i)
                    u, v = self.geo.uv[i]
                    fold = abs((v * 0.5) % 1.0 * 2.0 - 1.0)
                    self.geo.uv[i] = trim.uv(strip, u * k_u, 0.03 + fold * k_v)
            self.geo.fmat[fi] = to
        # (wave 2) the door's emblem cloth moves onto the curtain's page: village_curtain is the linen on its left half and the worn emblems (buildings_r2_emblem_worn) on its right,
        # so a home draws one cloth surface, and its emblem is old, faded and frayed instead of the shared banner atlas's new print
        if "curtain" in vk.SURFACES and "cloth" in vk.SURFACES:
            cu, cl = vk.SURFACES.index("curtain"), vk.SURFACES.index("cloth")
            done = set()
            for fi, m in enumerate(self.geo.fmat):
                if m not in (cu, cl):
                    continue
                for i in self.geo.faces[fi]:
                    if i not in done:
                        done.add(i)
                        u, v = self.geo.uv[i]
                        self.geo.uv[i] = ((0.005 if m == cu else 0.505) + min(max(u, 0.0), 1.0) * 0.49, v)
                self.geo.fmat[fi] = cu

    def export(self):
        self.bake_ao()
        self.merge_slots()
        return super().export()


AO_PART = {"mound_stones": 0.2, "ribs": 0.25, "thatch": 0.2, "posts": 0.5, "ring_beam": 0.6, "windows": 0.5, "crown": 0.4}
AO_WEIGHT = {"hut_trim": 0.55, "turf": 0.34, "curtain": 0.2, "rope": 0.3, "cloth": 0.35, "ribbon": 0.3, "gourd": 0.3, "daub_panels": 0.62, "daub_painted": 0.62, "daub": 0.62, "trim": 0.6, "carved": 0.6, "wattle": 0.8, "interior": 0.5, "stone": 0.85}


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

    FALLBACK = {"thatch": "thatch", "edge": "thatch_rim", "timber": "wood", "timber_old": "wood", "wattle": "wattle", "stone": "stone"}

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
        if strip in ("timber", "timber_old"):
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


def rope_band(g, kit, c, axis, r, width, rng, sides=8, ao=0.95, trim=None, hug=None, radius=None, frame=None, tail=None, front=None):
    """A lashing with real turns: n round coils side by side, each its own crest and valley in the geometry, sitting a little loose (each its own wander and tilt), sunk into what they tie at both edges, then often a tied-off knot with
    two loose ends. The rope strip's fibres run along each coil. What it wraps: hug=(grid, f, L), a hewn() timber's own vertices at f along its length L: it follows the flats exactly (c, axis and r are then only for the UV). Or radius(a),
    for square timber in frame=(s0, s1). Or the circle r. front: skip the back of the wrap, buried in the wall behind a post. About 4 tris x sides x turns; the knot 40-60."""
    t = axis.normalized()
    s0, s1 = frame if frame else (vk.vc.any_perp(t), None)
    if s1 is None:
        s1 = t.cross(s0)
    tilt = rng.uniform(-0.1, 0.1)
    strip = "rope" if trim is not None and trim.has("rope") else "thatch"
    use = trim is not None and trim.has(strip)
    mat = kit.m("hut_trim") if use else kit.m("rope")
    u0 = rng.uniform(0, 3)
    if hug:
        grid, f0, L = hug
        n_post = len(grid[0]) - 1
        sides = n_post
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
    # the turns: a rope about 3 cm thick, 2-5 of them, the odd lashing with thinner cord
    d_rope = rng.uniform(0.027, 0.036) if width > 0.07 else 0.02
    n_turns = max(2, min(3, int(round(width / d_rope))))  # (3 at most: a fourth coil cost 25% of every lashing's triangles and doesn't read at 5 m)
    pitch = width / n_turns
    rows_at = []  # (offset along the axis, which turn)
    for i in range(n_turns):
        rows_at.append(((i - n_turns * 0.5) * pitch, i))
        rows_at.append(((i + 0.5 - n_turns * 0.5) * pitch, i))
    rows_at.append((n_turns * 0.5 * pitch, n_turns - 1))
    wander = [(rng.uniform(0, 6.28), rng.uniform(0.1, 0.32), rng.uniform(0.82, 1.12), rng.uniform(0.86, 1.08)) for _ in range(n_turns)]
    thick = min(0.019, pitch * 0.5)
    v_s = rng.randrange(0, 8)
    base = rng.uniform(0.72, 1.06)  # (old rope and new rope)
    tn = (base, base * 0.97, base * 0.88) if use else (1.0, 0.92, 0.72)
    rows = []
    v0 = len(g.co)
    f0_face = len(g.faces)
    centre = cen0 if hug else c
    for k, (off, turn) in enumerate(rows_at):
        is_crest = k % 2 == 1
        ph, wob, bulge, tone = wander[turn]
        row = []
        for s in range(sides + 1):
            a = 2 * math.pi * s / sides
            sw = wob * math.sin(a + ph) * pitch
            outer = k in (0, len(rows_at) - 1)
            lift = -0.004 if outer else (thick * bulge * (1 + 0.15 * math.sin(a * 2 + ph)) if is_crest else 0.007)
            if hug:
                # the post's surface at this angle, along its polygon; the coils are rounder than its flats
                x_ = (s % sides) / sides * n_post
                j_ = int(x_) % n_post
                rad = radial0[j_].lerp(radial0[(j_ + 1) % n_post], x_ - int(x_))
                d = rad.normalized()
                q = cen0 + d * (lerp(env[s % sides], R_mean, 0.1) + lift) + t * (off + sw + tilt * R_mean * math.cos(a))
            else:
                d = s0 * math.cos(a) + s1 * math.sin(a)
                R = radius(a) if radius else r
                q = c + d * (R + lift) + t * (off + sw + tilt * r * math.cos(a))
            if strip == "rope" and use:
                uv = trim.uv("rope", u0 + a * max(r, 0.04), (v_s + k * 0.5) / 13.0)  # one strand of the strip per turn, its fibres running round the post
            elif use:
                uv = trim.uv("thatch", u0 + k * 0.05, 0.3 + 0.35 * s / sides)
            else:
                uv = (k * 0.06 + c.x, s / sides * 0.25 + c.y)
            shade = 1.0 if is_crest else 0.6
            row.append(g.vert(q, d, uv, C(tuple(x * tone for x in tn), ao * shade)))
        rows.append(row)
    skip = set()
    if front is not None:
        skip = {s for s in range(sides) if ((g.co[rows[1][s]] + g.co[rows[1][s + 1]]) * 0.5 - centre).normalized().dot(front) < -0.12}
    for k in range(len(rows) - 1):
        for s in range(sides):
            if s not in skip:
                g.face((rows[k][s], rows[k][s + 1], rows[k + 1][s + 1], rows[k + 1][s]), mat)
    vk.smooth_normals(g, v0, f0_face)
    for row in rows:
        n = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = n
        g.no[row[-1]] = n
    # the knot, tied off where the hands were: somewhere else on every post. A lump over the coils, two ends hanging out of it, different lengths
    tied = tail if tail is not None else (use and strip == "rope" and rng.random() < 0.26)  # (0.42 cost 300 tris a house in knots nobody sees past the door)
    if tied:
        for _try in range(8):
            s = rng.randrange(sides)
            if s not in skip:
                break
        mid = rows[len(rows) // 2 | 1][s]
        at = g.co[mid].copy()
        out = g.no[mid].copy()
        along = (g.co[rows[-1][s]] - g.co[rows[0][s]]).normalized()
        cross = along.cross(out).normalized()
        skew = rng.uniform(-0.5, 0.5)
        k_d = (cross + along * skew).normalized()
        k_l = rng.uniform(0.022, 0.036)
        pts = [at - k_d * (k_l * 1.5) - out * 0.008, at - k_d * (k_l * 0.5) + out * thick * 0.7, at + k_d * (k_l * 0.5) + out * thick * 0.7, at + k_d * (k_l * 1.5) - out * 0.008]
        col = lambda i, f_: C(tuple(x * 0.94 for x in tn), ao * 0.9)  # noqa: E731
        vk.vc.tube(g, pts, [0.009, 0.0165, 0.0165, 0.009], 3, mat, col, uv_scale_v=1.0, u_tiles=0.25)
        if use and strip == "rope":
            _tube_to_trim(g, trim, 4, 3, rng, "rope", 0.07)
        for e_sgn in (-1, 1):
            if rng.random() < 0.18:
                continue
            ln = rng.uniform(0.05, 0.16)
            start = at + k_d * (e_sgn * k_l * 0.7) + out * thick * 0.6
            dr = (Vector((0, 0, -1)) + k_d * (e_sgn * rng.uniform(0.15, 0.6)) + out * rng.uniform(0.1, 0.5)).normalized()
            pts = [start, start + dr * (ln * 0.5) + out * 0.006, start + dr * ln + Vector((0, 0, -0.004))]
            vk.vc.tube(g, pts, [0.0085, 0.0075, 0.005], 3, mat, col, uv_scale_v=1.0, u_tiles=0.25)
            if use and strip == "rope":
                _tube_to_trim(g, trim, 3, 3, rng, "rope", 0.07)


def rock(g, kit, c, size, rng, tint=(1, 1, 1), ao=1.0, sink=0.3, rot=None, sides=6, jag=(0.8, 1.16), top_r=0.7, cull=None):
    """A fieldstone: a weathered, rounded lump (decision 4: no facets), about 30 tris with 6 sides, 60 with 9. One smooth skin with soft shoulders; its own lumps and a slanted top keep it from being an egg. The top catches
    the light; the base sinks in the ground. cull: a direction (into a wall): side faces facing it are left out (nobody sees the back of a stone laid against a wall; wave 2's budget)."""
    lx, ly, lz = size
    a0 = rng.uniform(0, 6.28)
    k = [rng.uniform(*jag) for _ in range(sides)]
    top = [rng.uniform(0.86, 1.08) for _ in range(sides)]
    tilt = (rng.uniform(-0.16, 0.16), rng.uniform(-0.16, 0.16))
    rot = rot if rot is not None else Matrix.Rotation(rng.uniform(-0.25, 0.25), 3, "Z")
    tn_k = rng.uniform(0.8, 1.1)
    warm = rng.uniform(0.96, 1.04)
    tint = (tint[0] * tn_k * warm, tint[1] * tn_k, tint[2] * tn_k / warm)
    prof = ((-sink, 1.0), (0.32, 1.04), (0.74, lerp(top_r, 1.0, 0.25))) if sides < 8 else ((-sink, 1.0), (0.3, 1.03), (0.72, lerp(top_r, 1.0, 0.4)), (0.96, top_r * 0.62))
    v0 = len(g.co)
    f0 = len(g.faces)
    m = kit.m("fieldstone")
    rings = []
    last = len(prof) - 1
    for j, (fz, fr) in enumerate(prof):
        row = []
        for s in range(sides):
            a = a0 + 2 * math.pi * s / sides + (0.12 * 6 / sides * rng.uniform(-1, 1) if j else 0.0)
            d = Vector((math.cos(a) * lx * 0.5, math.sin(a) * ly * 0.5, 0)) * (k[s] * fr)
            z = fz * lz * (lerp(1.0, top[s], j / last) if j else 1.0) + (d.x * tilt[0] + d.y * tilt[1]) * (1 if j else 0)
            q = Vector((d.x, d.y, z))
            hi = smoothstep(-0.05 * lz, 0.7 * lz, q.z)
            row.append(g.vert(c + rot @ q, (0, 0, 1), (0, 0), C(tint, ao * lerp(0.66, 1.0, hi))))
        rings.append(row)
    centre = g.vert(c + rot @ Vector((0.05 * lx * math.cos(a0), 0.05 * ly * math.sin(a0), lz * rng.uniform(0.98, 1.06))), (0, 0, 1), (0, 0), C(tint, ao))
    for j in range(last):
        for s in range(sides):
            s1 = (s + 1) % sides
            q = (rings[j][s], rings[j][s1], rings[j + 1][s1], rings[j + 1][s])
            if cull is not None and j < last - 1:
                fn_ = (g.co[q[1]] - g.co[q[0]]).cross(g.co[q[3]] - g.co[q[0]])
                if fn_.length > 1e-9 and fn_.normalized().dot(cull) > 0.5:
                    continue
            g.face(q, m)
    for s in range(sides):
        g.face((rings[last][s], rings[last][(s + 1) % sides], centre), m)
    vk.smooth_normals(g, v0, f0)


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


def swath(g, m, roof, th, l_top, l_tip, w, rect, lifts, shade, ao_top, drift=0.0, droop=0.0, rows=2, curve=0.42):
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
            nn = (n + side * (e * curve)).normalized()
            row.append(g.vert(q, nn, (lerp(u0, u1, e * 0.5 + 0.5), lerp(v1, v0, f)), (0.25 * f, shade, lerp(ao_top, 1.0, smoothstep(0.22, 0.72, f)), 0.3 * f)))
        ids.append(row)
    for k in range(rows):
        g.face((ids[k][0], ids[k + 1][0], ids[k + 1][1], ids[k][1]), m)


def straw_row(kit, roof, straw, rng, l_tip, l_top, spacing=0.46, width=(0.62, 0.95), old=0.3, lifts=(0.05, 0.16), rag=0.08, ao_top=0.74, droop=0.0, wander=0.06, base=0.5, under=None, patchy=True, stagger=0.0):
    """A row of swaths round the roof: bundles of different widths, the tip line wandering as an old roof's does, patches of older straw. Their value drifts in big groups round the house, not card by card.
    stagger: every other swath this much higher, so a row has no line (rag and stagger together are most of a row's height: from the door the roof is a field of bundles, not courses)."""
    g = kit.geo
    m = kit.m("hut_straw")
    sd = rng.uniform(0, 40)
    th = rng.uniform(0, 6.28)
    end = th + 2 * math.pi
    alt = 0
    while th < end:
        c_, s_ = math.cos(th), math.sin(th)
        # (the patches are one field over the roof, in l as well: rows must not differ in value)
        patch = vk.fbm((c_ * 1.6, s_ * 1.6, l_tip * 0.35), 1.0, roof.seed + 11, 2)
        k_door = 1.0 - 0.42 * smoothstep(0.03, 0.4, roof.eyebrow(th)) * smoothstep(1.2, 0.3, l_tip)
        w = rng.uniform(*width) * k_door
        alt += 1
        tip = l_tip + rng.uniform(-rag, rag) * k_door + k_door * wander * vk.fbm((c_ * 2.2, s_ * 2.2, l_tip + 3.0), 1.0, sd + 5, 2) + (stagger if alt % 2 else 0.0)
        top = max(l_top + rng.uniform(-0.09, 0.09) + (stagger if alt % 2 else 0.0), tip + 0.5)
        rect = straw.pick(rng, min(1.0, old + 0.5 * max(patch, 0.0)) if patchy else old)
        shade = min(max(base - 0.4 * patch + rng.uniform(-0.05, 0.05), 0.05), 0.95)
        low = under is not None and tip > under(th) - 0.05
        off_c = rng.uniform(-0.012, 0.014)
        swath(g, m, roof, th, top, tip, w, rect, (0.1 + off_c, 0.12 + off_c) if low else (lifts[0] + off_c, lifts[1] + off_c), shade, 0.86 if low else ao_top, drift=rng.gauss(0, 0.03), droop=droop)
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
    n_up = max(2, int((l_end - butts[-1]) / 0.55))
    for k in range(1, n_up):
        prof.append((lerp(butts[-1], l_end, k / n_up), -0.05, 0.9))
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
    """All the skirt's swaths. The drip edge gets two layers, the lower one drooping over the edge: one thick shaggy hem, as in the concept. Above it the swaths lie staggered, with a large scatter and only a faint dark at the top of each,
    so there are no courses to see from the door (decision 3: straw has no visible banding)."""
    rng = seeded(seed, "straw")
    straw_row(kit, roof, straw, rng, -0.28, 0.46, spacing=0.34, old=0.5, lifts=(0.1, 0.1), ao_top=0.34, droop=0.08, rag=0.07, wander=0.1, base=0.42, patchy=False)
    straw_row(kit, roof, straw, rng, -0.17, 0.72, spacing=0.42, old=0.42, lifts=(0.13, 0.15), ao_top=0.84, rag=0.12, base=0.44, patchy=False)
    step = 0.38
    l = 0.16
    k = 0
    while l < l_stop:
        s_k = roof.sz(l)[0]
        straw_row(kit, roof, straw, rng, l, l + 0.84, spacing=max(0.2, 0.43 * s_k / 0.8),  # (0.4 before wave 2's budget)
                  width=(max(0.34, 0.62 * s_k / 0.8), max(0.5, 0.95 * s_k / 0.8)), old=max(0.12, 0.3 - 0.06 * k), lifts=(0.1, 0.15), rag=0.13, ao_top=0.88, wander=0.14, base=0.46, under=under, stagger=step * 0.5)
        l += step
        k += 1
    m_ = kit.m("hut_straw")
    for thd, w_d in getattr(roof, "doors", ()):
        reach = w_d * 0.5 + 0.65
        for tips, lifts_, droop_, step_ in (((-0.38, -0.3), (0.09, 0.09), 0.08, 0.15), ((-0.24, -0.16), (0.12, 0.13), 0.0, 0.19)):
            n_d = max(5, int(2 * reach / step_))
            for j in range(n_d):
                f_ = (j + rng.uniform(0.3, 0.7)) / n_d
                edge_k = smoothstep(1.0, 0.8, abs(2 * f_ - 1))  # (they thin out into the ordinary hem at both ends)
                th = thd + lerp(-reach, reach, f_) / max(roof.speed(thd, 0.0), 0.25)
                swath(kit.geo, m_, roof, th, rng.uniform(0.42, 0.56), lerp(-0.1, rng.uniform(*tips), edge_k), rng.uniform(0.34, 0.46), straw.pick(rng, 0.45), lifts_, rng.uniform(0.34, 0.5), 0.72, drift=rng.gauss(0, 0.012), droop=droop_)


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


HOLLOW = (0.8, 0.8, 0.62)
CROWN_DRY = (1.06, 1.02, 0.8)
CROWN_GREEN = (0.98, 1.0, 0.8)
SOIL = (0.42, 0.34, 0.24)


def turf_edge(roof, seed, l_turf=1.45):
    """Where the sods end on the thatch: l of the lip by angle, in big tongues, not a circle."""
    sd = seed * 1.7 % 30

    def edge(th):
        c, s = math.cos(th), math.sin(th)
        return l_turf + 0.42 * vk.fbm((c * 1.5, s * 1.5, 0.0), 1.0, sd, 2) + 0.2 * vk.fbm((c * 4.2, s * 4.2, 2.0), 1.0, sd + 4, 2) + 0.05 * vk.fbm((c * 11.0, s * 11.0, 4.0), 1.0, sd + 7, 1)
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


def turf(kit, roof, mound, edge, seed, spacing=0.42, lod=0):
    """The sods as one thick skin: a lip that rolls over the thatch (soil on its edge), then rings up to the crown, the cushions lifted out of them. Rings get fewer vertices as they shrink."""
    g = kit.geo
    m = kit.m("turf" if "turf" in vk.SURFACES else "roof")
    rng = seeded(seed, "turf_uv")
    uoff = (rng.uniform(0, 5), rng.uniform(0, 5))
    # v along the roof: the lip's rows are tight, then even metres
    n_up = max(6 if not lod else 3, int((roof.L - 0.14 - edge(0.0)) / spacing))
    vs = ([0.0, 0.015, 0.04, 0.08, 0.13] if not lod else [0.0, 0.08]) + [(0.13 if not lod else 0.08) + (1 - (0.13 if not lod else 0.08)) * k / n_up for k in range(1, n_up + 1)]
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
            if lod:
                lift += mound.dome_at(p_base.x, p_base.y) * 0.8
            q = roof.p(th, l, lift)
            arc = (roof.L - l)
            uv = (arc * math.cos(th) + uoff[0], arc * math.sin(th) + uoff[1])
            hk = smoothstep(0.03, 0.3, h)
            dry = smoothstep(-0.2, 0.7, tone + 0.25 * vk.fbm((p_base.x, p_base.y, 5.0), 0.7, seed * 0.13, 2))
            top = tuple(lerp(CROWN_GREEN[c], CROWN_DRY[c], dry) for c in range(3))
            tint = tuple(lerp(HOLLOW[c], top[c], hk) for c in range(3))
            soil = smoothstep(0.06, 0.012, v)
            tint = tuple(lerp(tint[c], (0.92, 0.82, 0.56)[c] if lod else SOIL[c], soil) for c in range(3))
            if lod:
                tint = tuple(tint[c] * FAR_TURF[c] for c in range(3))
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
    for idx_, rec_ in records.items():
        g.no[idx_] = g.no[idx_].lerp(roof.n(rec_[0], max(rec_[1], 0.05)), 0.45).normalized()
    return records


def cushions(kit, roof, mound, edge, seed, count=None, draw=True):
    """Real cushions on the mound: low moss domes, each its own lumpy 30-40 tri piece, sunk in the turf skin. Where one meets the skin or a neighbour there's a hard crease the coarse skin can't make, the AO bake darkens it,
    and they break the mound's outline. Fills mound.domes: (x, y, r, h, theta, l) in plan, for what grows between them."""
    g = kit.geo
    m = kit.m("turf")
    rng = seeded(seed, "cushions")
    uoff = (rng.uniform(0, 5), rng.uniform(0, 5))
    rng_uv = seeded(seed, "turf_uv")
    uoff_s = (rng_uv.uniform(0, 5), rng_uv.uniform(0, 5))
    placed = []
    # (few and broad: 27 small domes read as broccoli from above, decision 2. It scales with the mound's area)
    k_area = math.sqrt(roof.A * roof.B) / 3.49
    count = count or max(7, int(13.5 * k_area))  # (15 before wave 2's budget)
    k_r = max(0.85, k_area ** 0.5)
    for try_ in range(900):
        if len(placed) >= count:
            break
        th = (try_ * 2.39996 + rng.uniform(-0.25, 0.25)) % (2 * math.pi)
        v = rng.random() ** 1.25 * 0.84 + 0.04
        e = edge(th)
        l = lerp(e, roof.L - 0.14, v)
        pick = rng.random()
        r = k_r * (rng.uniform(0.58, 0.82) if pick < 0.35 else (rng.uniform(0.38, 0.52) if pick < 0.8 else rng.uniform(0.22, 0.3)))
        q0 = roof.p0(th, l)
        if math.hypot(q0.x - mound.apex[0], q0.y - mound.apex[1]) < 0.62 + r * 0.95:
            continue
        if any((q0.x - d[0]) ** 2 + (q0.y - d[1]) ** 2 < ((r + d[2]) * 0.7) ** 2 for d in placed):
            continue
        h = r * rng.uniform(0.09, 0.17)
        placed.append((q0.x, q0.y, r, h, th, l))
    mound.domes = placed
    if not draw:
        return
    for x, y, r, h, th, l in placed:
        speed = max(roof.speed(th, l), 0.25)
        big_one = r > 0.36
        sides = 8 if big_one else 6  # (9 and 7 before wave 2's budget)
        a0 = rng.uniform(0, 6.28)
        stretch = rng.uniform(0.82, 1.2)
        p1_, p2_ = rng.uniform(0, 6.28), rng.uniform(0, 6.28)
        k = [1.0 + 0.17 * math.sin(2 * (a0 + 2 * math.pi * s / sides) + p1_) + 0.1 * math.sin(3 * (a0 + 2 * math.pi * s / sides) + p2_) + rng.uniform(-0.05, 0.05) for s in range(sides)]
        u_d = (rng.uniform(0, 5), rng.uniform(0, 5))
        dry = rng.random() ** 1.3
        k_tone = rng.uniform(0.97, 1.03)
        top = tuple(lerp(CROWN_GREEN[i], CROWN_DRY[i], dry) * k_tone for i in range(3))
        v0 = len(g.co)
        f0 = len(g.faces)
        rings = []
        profile = ((1.0, -0.22), (0.82, 0.52), (0.46, 0.92)) if big_one else ((1.0, -0.22), (0.66, 0.68))
        last = len(profile) - 1

        def on_roof(dx, dy, fz):
            th2 = th + dx / speed
            l2 = min(max(l + dy, edge(th2) + 0.02), roof.L - 0.14)
            return roof.p(th2, l2, mound.lift(roof, edge, seed, th2, l2) + h * fz)

        def skin_uv(dx, dy):
            th2 = th + dx / speed
            l2 = min(max(l + dy, edge(th2) + 0.02), roof.L - 0.14)
            arc = roof.L - l2
            return (arc * math.cos(th2) + uoff_s[0], arc * math.sin(th2) + uoff_s[1])
        for j, (fr, fz) in enumerate(profile):
            row = []
            for s in range(sides):
                a = a0 + 2 * math.pi * s / sides
                dx = math.cos(a) * stretch * r * fr * k[s]
                dy = math.sin(a) / stretch * r * fr * k[s]
                q = on_roof(dx, dy, fz * rng.uniform(0.96, 1.04))
                f_t = j / last
                tint = tuple(lerp(HOLLOW[i], top[i], smoothstep(0.0, 1.0, f_t)) for i in range(3))
                row.append(g.vert(q, (0, 0, 1), skin_uv(dx, dy), C(tint, lerp(0.8, 1.0, f_t))))
            rings.append(row)
        apex = g.vert(on_roof(rng.uniform(-0.05, 0.05) * r, 0.0, 1.0), (0, 0, 1), skin_uv(0.0, 0.0), C(top, 1.0))
        for j in range(last):
            for s in range(sides):
                s1 = (s + 1) % sides
                g.face((rings[j][s], rings[j][s1], rings[j + 1][s1], rings[j + 1][s]), m)
        for s in range(sides):
            g.face((rings[last][s], rings[last][(s + 1) % sides], apex), m)
        vk.smooth_normals(g, v0, f0)
        n_r = roof.n(th, l)
        for vi in range(v0, len(g.co)):
            g.no[vi] = g.no[vi].lerp(n_r, 0.62).normalized()


def flower_drifts(seed, doors, roof=None):
    """Where the drifts of flowers lie round the rim, each its own colour; the first beside the door. Four, each one continuous mass (thin scatters read as flakes at 40 m), rose and rose-and-cream (the white read as a sheet of paper from above).
    Returns (theta, colour, v): v is how far up the mound the drift's heart lies (0 the rim). Wave 2: a long roof (the hall) gets more, smaller drifts, every other one up on the mound's shoulder, as its concept
    has flowers along the top; four drifts on its rim left a plain mound."""
    rng = seeded(seed, "drifts")
    a0 = (doors[0][0] + rng.choice((-1, 1)) * rng.uniform(0.35, 0.8)) if doors else rng.uniform(0, 6.28)
    k_p = 1.0 if roof is None else 0.5 * (roof.A + roof.B) / 3.49
    n = max(4, int(round(4 * k_p)))
    cols = ["pink", "mixed"]
    out = []
    for k in range(n):
        v = 0.0 if (n == 4 or k % 2 == 0) else rng.uniform(0.3, 0.5)
        out.append((a0 + k * 2 * math.pi / n + (rng.uniform(-0.4, 0.4) * 4 / n if k else 0.0), cols[k % 2], v))
    return out


def ivy_clusters(seed, doors):
    """Where the ivy runs down the straw: two or three places, never over a door."""
    rng = seeded(seed, "ivy")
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
    return clusters


def lip_fringe(kit, roof, mound, edge, cards, seed, layers=(0, 1), cols=3):
    """Where the sods hang over the straw: long overlapping strips of matted turf and drooping grass (buildings_r_lip_fringe), 2.4 m in the sheet, following the wandering lip. The strip's dense top lies on the lip and hides it, its locks hang over the straw.
    Two layers, so nothing in it counts out a rhythm. About 12 tris a strip (cols 3; was 4 before wave 2's budget).
    Each layer and each strip has its own random stream, so the far mesh's one coarse layer (layers=(0,), cols=2) hangs where the near one's does: its soft, broken lower edge is the cards' own."""
    g = kit.geo
    perim = 2 * math.pi * max(roof.A, roof.B) * roof.sz(edge(0.0))[0]
    for layer, (w_rng, hang, lift_k, ao_tip, spacing) in enumerate((((1.25, 1.9), 1.0, 1.0, 0.8, 0.82), ((0.7, 1.25), 0.62, 1.08, 0.92, 1.0))):
        if layer not in layers:
            continue
        rng = seeded(seed, "fringe%d" % layer)
        th = rng.uniform(0, 6.28)
        dth = 0.3
        end = th + 2 * math.pi
        while th < end:
            pk = cards.pick("fringe", rng)
            slot, rect, asp = pk
            u0, v0, u1, v1 = rect
            if rng.random() < 0.5:
                u0, u1 = u1, u0
            w = rng.uniform(*w_rng)
            stretch_ = vk.fbm((math.cos(th) * 2.6, math.sin(th) * 2.6, 3.0 + layer), 1.0, seed * 0.77 % 30, 2)
            if stretch_ < -0.28:
                # a gap: the sod's own dark edge shows here
                th += dth * rng.uniform(0.25, 0.6)
                continue
            h = lerp(0.28, 0.6, rng.random() ** 1.4) * hang * lerp(0.6, 1.2, smoothstep(-0.3, 0.45, stretch_))
            up_off = rng.uniform(-0.06, 0.1)
            lift_c = rng.uniform(-0.022, 0.026)
            sp = max(roof.speed(th, edge(th)), 0.4)
            dth = w / sp
            shade = rng.uniform(0.3, 0.7)
            sr = random.Random(rng.random())  # (the strip's own jitter: the main stream doesn't depend on cols)
            ids = []
            for f, row_k in ((0.0, 0), (0.42, 1), (1.0, 2)):
                row = []
                for i in range(cols + 1):
                    t_ = th + dth * (i / cols - 0.5)
                    e = edge(t_)
                    if row_k == 0:
                        # (its top under the turf skin: no straight edge lying on the mound)
                        l = e + 0.24 + up_off + sr.uniform(-0.09, 0.09)
                        q = roof.p(t_, l, mound.lift(roof, edge, seed, t_, l) + sr.uniform(-0.09, -0.02))
                    elif row_k == 1:
                        l = e - h * 0.04 + up_off * 0.5 + sr.uniform(-0.05, 0.05)
                        q = roof.p(t_, l, 0.27 * lift_k + lift_c + sr.uniform(-0.035, 0.03))
                    else:
                        l = e - h * 0.74
                        q = roof.p(t_, l, 0.19 * lift_k + lift_c + 0.03 * math.sin(i * 2.1 + th))
                    nn = (roof.n(t_, max(l, 0.05)) + Vector((0, 0, 0.35))).normalized()
                    row.append(g.vert(q, nn, (lerp(u0, u1, i / cols), lerp(v1, v0, f)), (0.05 * f, shade, lerp(0.72, ao_tip, smoothstep(0.0, 0.7, f)), 0.12 * f)))
                ids.append(row)
            for r_ in range(2):
                for i in range(cols):
                    q = (ids[r_][i], ids[r_][i + 1], ids[r_ + 1][i + 1], ids[r_ + 1][i])
                    gn = (g.co[q[1]] - g.co[q[0]]).cross(g.co[q[3]] - g.co[q[0]])
                    g.face(q if gn.dot(g.no[q[0]]) >= 0 else q[::-1], kit.m(slot))
            th += dth * spacing * rng.uniform(0.62, 1.0)


def lip_rope(kit, trim, roof, edge, seed, below=0.3, r=0.034):
    """The sods' binding: a pale twisted straw rope round the skirt, following the lip's tongues a hand below the fringe, pinned at its dips. 4 sides, about 200 tris."""
    g = kit.geo
    rng = seeded(seed, "lip_rope")
    perim = 2 * math.pi * max(roof.A, roof.B) * roof.sz(edge(0.0))[0]
    n = max(18, int(perim / 0.56))  # (0.26 m cost 500 tris a roof; the lip's tongues are a metre long)
    pts = []
    for k in range(n):
        th = 2 * math.pi * k / n
        pts.append(roof.p(th, max(edge(th) - below, 0.3) + rng.uniform(-0.02, 0.02), 0.175 + 0.008 * math.sin(k * 2.3)))
    pts.append(pts[0].copy())
    # (3 sides, wave 2: its back lies on the cards, and smooth normals round a 3.4 cm rope at any game distance)
    vk.vc.tube(g, pts, [r * rng.uniform(0.9, 1.1) for _ in pts], 3, kit.m("hut_trim"), lambda i, t: C((1.0, 0.88, 0.62), 0.9), uv_scale_v=1.0, u_tiles=0.25)
    _tube_to_trim(g, trim, len(pts), 3, rng, "rope", 0.07)


def mound_stones(kit, roof, mound, edge, seed):
    """A few mossy stones showing through the sod, in the creases: what breaks a bald mound's value, as in the concept. About 30 tris each."""
    g = kit.geo
    rng = seeded(seed, "mound_stones")
    k_area = math.sqrt(roof.A * roof.B) / 3.49
    n = max(2, int(round(3.4 * k_area)))  # (4 before wave 2's budget)
    for k in range(n * 3):
        if n <= 0:
            break
        th = rng.uniform(0, 6.28)
        l = lerp(edge(th), roof.L - 0.4, rng.uniform(0.12, 0.72))
        q0 = roof.p0(th, l)
        if mound.dome_at(q0.x, q0.y) > 0.04 or math.hypot(q0.x - mound.apex[0], q0.y - mound.apex[1]) < 0.7:
            continue
        # (smaller, darker and mossier: at 0.34-0.62 m and a pale tint they read as dropped dinner plates up close)
        s_ = rng.uniform(0.2, 0.36)
        c_ = roof.p(th, l, mound.lift(roof, edge, seed, th, l) - 0.05)
        t_ = rng.uniform(0.5, 0.64)
        rock(g, kit, c_, (s_ * rng.uniform(1.1, 1.45), s_, s_ * rng.uniform(0.34, 0.44)), rng, tint=(t_ * 0.95, t_, t_ * 0.78), ao=0.9, sink=0.5, sides=6, jag=(0.84, 1.14))
        n -= 1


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
    # grass grows in the creases between the cushions: a few tufts at a cushion's foot, on some. Nothing lies flat on a crown. (A bowl of cards seen from above is a hollow polygon: two or three, nearly upright)
    for dome in mound.domes:
        if rng.random() < 0.5 or dome[5] < edge(dome[4]) + 0.35:
            continue
        a_ = rng.uniform(0, 6.28)
        for k in range(rng.randint(1, 2)):
            p, n, th2, l2 = at_crease(dome, a_ + rng.uniform(-0.7, 0.7))
            if l2 < edge(th2) + 0.25:
                continue
            size = rng.uniform(0.15, 0.28)
            plant_at(grass, p, n, size, flare=0.22, n_cards=2, sink=0.26 * size, shade=rng.uniform(0.12, 0.36), ao1=0.78)
    # a few shocks on the biggest cushions' shoulders, which break the outline
    big = sorted(mound.domes, key=lambda d: -d[2])[:3]
    for dome in big:
        p, n, th2, l2 = at_crease(dome)
        if l2 < edge(th2) + 0.25:
            continue
        size = rng.uniform(0.3, 0.44)
        plant_at(grass, p, n, size, flare=0.25, n_cards=3, sink=0.26 * size, shade=rng.uniform(0.15, 0.4), ao1=0.8)

    # the lip's fringe: long strips of matted grass, no separate tips (hair cards in a row read as darts)
    if cards.d and "fringe" in cards.d:
        lip_fringe(kit, roof, mound, edge, cards, seed)

    # flowers: woven through the rim and the creases, in several sizes, some standing. Three drifts, each with its own colour, thinning out; a mass from far, sprigs from near
    has_sprigs = bool(cards.d) and "low_pink" in cards.d
    drifts = flower_drifts(seed, doors, roof)
    k_drifts = 4.0 / len(drifts)  # (more drifts on a long roof, each smaller: the same flowers, spread)

    def rim_spot(dth, spread, v_d=0.0):
        th = dth + rng.gauss(0, spread)
        v = abs(rng.gauss(0.08, 0.11)) + 0.005 + v_d
        return th, l_of(th, v)

    def near_domes(dth):
        return [d for d in mound.domes if abs(math.atan2(math.sin(d[4] - dth), math.cos(d[4] - dth))) < 0.65]

    for dth, col, v_d in drifts:
        if not has_sprigs:
            kind = "flowers"
            for k in range(12):
                mat(kind, dth + rng.gauss(0, 0.25), abs(rng.gauss(0.09, 0.11)) + 0.01, rng.uniform(0.36, 0.5), rng.uniform(0.45, 0.6))
            continue
        # the heart of the drift, for the far camera: generous masses of blossom lying in the rim, tilted up to it (buildings_r_flower_masses). They read as a soft blob of colour at 40 m
        domes_d = near_domes(dth)
        if "mass_" + col in (cards.d or {}):
            k_size = max(roof.A, roof.B) / 3.49
            n_mass = int(round(rng.uniform(13, 17) * k_size * k_drifts * (0.6 if col == "white" else 1.0)))
            spread = rng.uniform(0.16, 0.22) / max(k_size, 0.8) * (1.0 if v_d == 0.0 else 0.75)
            for j in range(n_mass):
                # a long thick drift lying along the rim, a little up the mound; the odd one sits apart
                th = dth + rng.gauss(0, spread if j < n_mass - 3 else spread * 2.2)
                v_ = abs(rng.gauss(0.07, 0.07)) + 0.015 + (rng.uniform(0.04, 0.14) if j % 3 == 0 else 0.0) + v_d * rng.uniform(0.85, 1.15)
                p, n, _, _, _ = surf(th, l_of(th, v_))
                s_ = rng.uniform(0.62, 0.95) if j < 6 else rng.uniform(0.34, 0.6)
                slot, rect, asp = cards.pick("mass_" + col, rng)
                # three cards: lying, at 45 degrees, and a smaller one across them, so a mass has depth from the door at 8 m (two read as flat sheets).
                # (w2b) The lying card arches over the sod, both ends sunk (a cushion under the mass), and the 45-degree card bows back with its foot
                # sunk 4 cm, so neither shows a straight edge from the door. Tried: only arches (two crossed): they squeezed the painted blossom
                # into streaks and the drifts read as scattered petals, worse than the flat cards.
                trio = ((rng.uniform(0.3, 0.5), 1.0, rng.uniform(-0.5, 0.5)), (rng.uniform(0.75, 1.05), 0.72, rng.uniform(-0.9, 0.9)), (rng.uniform(0.55, 0.8), 0.58, rng.uniform(1.25, 1.85)))
                for ci, (tilt_, k_s, a_) in enumerate(trio if j < 6 else trio[:2]):  # (wave 2's budget: the small masses at a drift's edge keep two cards)
                    # (its width runs round the roof, more or less)
                    tang = Vector((-p.y, p.x, 0)).normalized() if (p.x ** 2 + p.y ** 2) > 1e-6 else vk.vc.any_perp(n)
                    side = vk.vc.rot_about(tang, n, a_)
                    up_s = n.cross(side).normalized()
                    if up_s.z < 0:
                        up_s = -up_s
                    up = (up_s + n * tilt_).normalized()
                    w_ = s_ * k_s
                    L_ = w_ * min(asp, 1.2)
                    nrm_ = (n + Vector((0, 0, 0.3))).normalized()
                    sh_ = rng.uniform(0.42, 0.6)
                    if ci == 0:
                        path = [p - up_s * (L_ * 0.5) - n * 0.04, p + up_s * (L_ * rng.uniform(-0.06, 0.06)) + n * (L_ * rng.uniform(0.1, 0.15)), p + up_s * (L_ * 0.5) - n * 0.03]  # (0.18-0.26: seen at a graze its sides smeared the blossom into streaks)
                        card(g, kit, None, None, side, None, w_, slot, rect, nrm=nrm_, ao0=0.62, ao1=1.0, bend=0.05, flutter=0.1, shade=sh_, path=path)
                    elif ci == 1 and j < 6:  # (the small masses at the edge keep a flat one: the budget)
                        b0 = p - up * (L_ * 0.16) - n * 0.04
                        back = (n - up * up.dot(n)).normalized() if abs(up.dot(n)) < 0.98 else n
                        path = [b0, b0 + up * (L_ * 0.5) + back * (L_ * 0.07), b0 + up * L_ - back * (L_ * 0.02)]
                        card(g, kit, None, None, side, None, w_, slot, rect, nrm=nrm_, ao0=0.62, ao1=1.0, bend=0.05, flutter=0.1, shade=sh_, path=path)
                    else:
                        card(g, kit, p - up * (L_ * 0.16) + n * 0.03, up, side, L_, w_, slot, rect, nrm=nrm_, ao0=0.62, ao1=1.0, bend=0.05, flutter=0.1, shade=sh_)
        # (sprays lie now: standing at the rim, their stalks vanished against the sky and the flowers floated)
        for k, (size_kind, n_k, sz, standing) in enumerate((("cluster", 6, (0.17, 0.3), False), ("low", 4, (0.09, 0.14), False), ("spray", 5, (0.16, 0.24), False), ("tall", 3, (0.08, 0.12), True))):
            kind = size_kind + "_" + col
            for j in range(n_k):
                if domes_d and rng.random() < 0.5:
                    p, n, _, _ = at_crease(rng.choice(domes_d))
                else:
                    th, l = rim_spot(dth, 0.3 if size_kind in ("low", "tall") else 0.22, v_d)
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
        for j in range(2):
            dome = rng.choice(mound.domes)
            p, n, _, _ = at_crease(dome)
            plant_at(rng.choice(("tall_", "spray_")) + col, p, n, rng.uniform(0.08, 0.13), flare=0.2, sink=0.05, shade=rng.uniform(0.45, 0.6), clamp=4.0, ao0=0.55)

    # the rim between the drifts: runs of leaves lying over the lip and a few small yellow flowers, in clusters, as the concept's rim is woven all round
    perim_r = 2 * math.pi * max(roof.A, roof.B) * roof.sz(edge(0.0))[0]
    n_r = int(perim_r / 0.36)
    sd_r = seed * 0.53 % 30
    for k in range(n_r):
        th = 2 * math.pi * (k + rng.uniform(-0.45, 0.45)) / n_r
        if vk.fbm((math.cos(th) * 3.4, math.sin(th) * 3.4, 6.0), 1.0, sd_r, 2) < -0.04:
            continue
        e = edge(th)
        if rng.random() < 0.26 and has_sprigs:
            p, n, _, _, _ = surf(th, e + rng.uniform(0.08, 0.3))
            slot, rect, asp = cards.pick(rng.choice(("low_gold", "cluster_gold")), rng)
            s_ = rng.uniform(0.12, 0.2)
            side = vk.vc.rot_about(roof.fp.t(th), n, rng.uniform(-0.8, 0.8))
            up = n.cross(side).normalized()
            if up.z < 0:
                up = -up
            up = (up + n * rng.uniform(0.5, 0.9)).normalized()
            card(g, kit, p - up * (s_ * asp * 0.1) + n * 0.02, up, side, s_ * min(asp, 1.4), s_, slot, rect, nrm=(n + Vector((0, 0, 0.3))).normalized(), ao0=0.6, ao1=1.0, bend=0.06, flutter=0.12, shade=rng.uniform(0.45, 0.6))
            continue
        pk = cards.pick("ivy", rng)
        if not pk:
            break
        slot, rect, asp = pk
        w = rng.uniform(0.24, 0.38)
        ln = rng.uniform(0.34, 0.6)
        va = rng.uniform(0.1, 0.6)
        vb = va + min(0.38, ln / max(w * asp, 0.1))
        v_a, v_b = lerp(rect[1], rect[3], va), lerp(rect[1], rect[3], vb)
        dth = rng.uniform(-0.05, 0.05)
        pth = [roof.p(th, e + 0.16, mound.lift(roof, edge, seed, th, e + 0.16) + 0.03), roof.p(th + dth * 0.5, e - ln * 0.22, 0.3), roof.p(th + dth, e - ln * 0.74, 0.24)]
        card(g, kit, pth[0], Vector((0, 0, 1)), roof.fp.t(th), ln, w, slot, (rect[0], v_b, rect[2], v_a), nrm=(roof.n(th, e) + Vector((0, 0, 0.4))).normalized(), ao0=0.72, ao1=0.86, bend=0.03, flutter=0.16, path=pth, shade=rng.uniform(0.3, 0.6))

    # ivy: from the rim, down the straw, over the drip edge. In two or three clusters, never in front of a door.
    for cth in ivy_clusters(seed, doors):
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
                if l0 - done < -0.05:
                    break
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
                        pth.append(tip + Vector((0, 0, max(l, -0.42 - 0.04 * s_) - 0.02)))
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

    def soot(t, an):
        # (wave 2: it read as a dark sack. Fired clay below, soot only round the neck and lip and in a few runs down from it; the lip's rolled edge catches the light, its inside is black)
        run = 0.5 + 0.5 * math.sin(an * 3.0 + seed)
        s_ = smoothstep(0.3 - 0.22 * run, 0.72, t) if t < 0.86 else (1.0 if t > 0.93 else 0.7)
        # (the clay slot is red: a greyer fired clay under the soot, near black at the neck and lip)
        return (lerp(0.8, 0.04, s_), lerp(0.74, 0.037, s_), lerp(0.66, 0.035, s_))
    if draw:  # (the finished roof's topknot covers it: only the roof stage shows the pot)
        prof = [(0.21, -0.32), (0.3, -0.06), (0.285, 0.1), (0.2, 0.24), (0.17, 0.28), (0.215, 0.31), (0.205, 0.355), (0.16, 0.36), (0.145, 0.18)]
        vk.lathe(g, prof, 12, kit.m("clay"), lambda i, t, an: C(soot(t, an), lerp(0.8, 1.0, min(t * 1.4, 1.0)) * (0.5 if t > 0.93 else 1.0)), center=pot_c)
    return pot_c + Vector((0, 0, 0.42))


def crown_timbers(kit, roof, trim, seed, base_lift=0.26, at=None):
    """The top of the silhouette: three short timbers lashed in a teepee round a sooty smoke pot. It's what the concept's roofs end in. Returns the chimney's anchor."""
    g = kit.geo
    rng = seeded(seed, "crown%s" % (at if at is not None else ""))
    top = roof.p(0.0, roof.L, 0.0) if at is None else at
    apex_z = top.z + 0.2
    anchor = smoke_pot(kit, roof, seed, draw=False) if at is None else Vector((top.x, top.y, top.z + 0.54))
    # the bound topknot: a last short course of straw over the turf's top, tied round the pot
    kit.part("straw")
    topknot(kit, Straw(), seeded(seed, "topknot%s" % (at if at is not None else "")), Vector((top.x, top.y, top.z + base_lift + 0.14)))
    kit.part("crown")
    rope_band(g, kit, Vector((top.x, top.y, top.z + base_lift + 0.09)), Vector((0, 0, 1)), 0.3, 0.13, rng, sides=8, ao=0.95, trim=trim, tail=False)
    a0 = rng.uniform(0, 6.28)
    tip_z = apex_z + 0.62
    meet = Vector((top.x, top.y, apex_z + 0.3))
    for k in range(3):
        a = a0 + k * 2.094 + rng.uniform(-0.2, 0.2)
        d = Vector((math.cos(a), math.sin(a), 0))
        foot = meet + d * rng.uniform(0.72, 0.88) - Vector((0, 0, rng.uniform(0.62, 0.72)))
        out = meet - (foot - meet).normalized() * rng.uniform(0.42, 0.62)
        hewn(g, kit, trim, foot, out, rng.uniform(0.11, 0.13), rng.uniform(0.08, 0.095), rng, sides=6, rings=2, tint=(1.12, 1.05, 0.96), ao0=0.85, ao1=1.0, cap1=True, slant=0.5)
    rope_band(g, kit, meet, Vector((0.1, 0.05, 1)), 0.11, 0.14, rng, trim=trim, tail=True)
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
    tones = [tuple(c_ * k_ for c_ in (0.9, 0.84, 0.62)) for k_ in (rng.uniform(0.8, 1.0) for _ in range(n_sods))]  # (wave 2: from 1.0, 0.98, 0.76: the roof stage's band read lime beside the finished olive mounds; cut sods dry a little)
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

    class _Band:
        @staticmethod
        def lift(roof_, edge_, seed_, th_, l_):
            return 0.2
    if cards.d and "fringe" in cards.d:
        lip_fringe(kit, roof, _Band, edge, cards, seed)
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
        if rng.random() < 0.3 and cards.d and "mass_mixed" in cards.d:
            th = 2 * math.pi * (k + rng.uniform(0.25, 0.75)) / n_sods
            l = edge(th) + reach[k] * rng.uniform(0.25, 0.7)
            slot, rect, asp = cards.pick("mass_mixed", rng)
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


def panel_daub(kit, trim, fp, seed, panels, painted, wall_h, wall_kind, stage, rng_tag="daub", lod=0):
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
        cols = max(4, int(round(L / 0.5))) if not lod else 2
        ths = [lerp(t0, t1, j / cols) for j in range(cols + 1)]
        us = [fp.arc(t0, th, 8) for th in ths]
        top_j = [DAUB_TOP + 0.014 * math.sin(us[j] * 3.4 + pi * 1.7) + 0.012 * math.sin(us[j] * 11.1 + pi * 0.6) for j in range(cols + 1)]
        tint = (1.0, rng.uniform(0.95, 1.0), rng.uniform(0.9, 0.98))
        tone = rng.uniform(0.94, 1.03)
        tint = tuple(t * tone for t in tint)
        if daub_here:
            rows = [-0.4, 0.12, None] if not lod else [-0.4, 0.7, None]  # (0.8 went in wave 2's budget: the foot's thickening and dirt run on to the top)  # None: the uneven top (0.6 and 1.1 became 0.8: the pillow's curve is across, not up)
            nrows = len(rows) - 1
            if has_panels:
                if not bag:
                    bag = deal_panels(rng, last_cell) if painted else list(CALM_PANELS) * 2
                    if not painted:
                        rng.shuffle(bag)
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
            if not lod:
                vk.grid(g, 1, cols, lambda i, j, cols=cols, ths=ths, us=us, top_j=top_j: (
                fp.p(ths[j], (-0.035 + 0.1 * math.sin(math.pi * j / cols) ** 0.6) if i == 0 else -0.04, top_j[j] + 0.012 * i), Vector((0, 0, 1)), (0.87 + 0.08 * j / cols, 0.22 + 0.04 * i) if has_panels else (us[j] * 0.3, 0.1 * i), C(tuple(t_ * 0.5 for t_ in tint), 0.6)), kit.m("daub_panels") if has_panels else kit.m("daub"))
            vk.smooth_normals(g, v0, f0)
            # the rail: a thin pole lashed to the posts, holding the wattle, its plaster laid up behind it. It follows the panel's belly
            if stage >= 2 and not lod:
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
        # the wattle behind it: the band under the eave, or the whole panel where it isn't daubed yet, in rows of the strip's own height
        u_w = rng.uniform(0, 6)
        if trim.has("wattle"):
            spans = [(w_from, wattle_top)] if w_from > 0.5 else [(w_from + k * 0.72, min(w_from + (k + 1) * 0.72, wattle_top)) for k in range(int(math.ceil((wattle_top - w_from) / 0.72)))]
            tone_w = rng.uniform(0.95, 1.18) * (1.0 if w_from > 0.5 else 2.05)
            for z0_, z1_ in spans:
                u_r = u_w + z0_ * 2.7
                vk.grid(g, 1, cols, lambda i, j, cols=cols, ths=ths, us=us, z0_=z0_, z1_=z1_, u_r=u_r, tone_w=tone_w, full=w_from > 0.5: (
                    fp.p(ths[j], -0.05 + 0.012 * math.sin(us[j] * 20.0) + 0.018 * math.sin(math.pi * j / cols), z1_ if i else z0_), fp.n(ths[j]),
                    trim.uv("wattle", us[j] + u_r, float(i) if full else (z1_ - z0_) * i / 0.72), C((1.25 * tone_w, (1.2 if full else 1.26) * tone_w, (1.1 if full else 1.24) * tone_w), lerp(0.95, 0.8, float(i)) if full else lerp(0.72, 0.95, smoothstep(-0.3, 0.8, z1_ if i else z0_)))), kit.m(trim.slot("wattle")))
        else:
            vk.grid(g, 1, cols, lambda i, j, cols=cols, ths=ths, us=us, w_from=w_from, wattle_top=wattle_top: (
                fp.p(ths[j], -0.05 + 0.012 * math.sin(us[j] * 20.0) + 0.018 * math.sin(math.pi * j / cols), wattle_top if i else w_from), fp.n(ths[j]), (us[j], wattle_top if i else w_from), C((1, 1, 1), lerp(0.95, 0.8, float(i)))), kit.m("wattle"))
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


def posts(kit, trim, fp, post_ths, wall_h, seed, lod=0):
    g = kit.geo
    grids = {}
    for pi_, th in enumerate(post_ths):
        rng = seeded(seed, "post%d" % pi_)  # (its own stream, so the far mesh's posts are the same posts)
        base = fp.p(th, 0.1, -0.4)
        lean = fp.n(th) * rng.uniform(-0.03, 0.035) + fp.t(th) * rng.uniform(-0.035, 0.035)
        top = base + Vector((0, 0, wall_h + 0.55)) + lean
        r = rng.uniform(0.15, 0.185)
        # old timber: silver-grey sun-bleached (its own strip), warm, dark
        old = rng.random() < 0.38 and trim.has("timber_old")
        kind = rng.choice(((1.75, 1.56, 1.28), (1.5, 1.34, 1.1), (1.24, 1.1, 0.9))) if old else rng.choice(((1.18, 1.06, 0.92), (1.02, 0.95, 0.86), (0.84, 0.79, 0.73)))
        tone = rng.uniform(0.9, 1.1)
        tint = tuple(c_ * tone for c_ in kind)
        strip = "timber_old" if old else "timber"
        if lod:
            hewn(g, kit, trim, base, top, r * 1.12, r * 0.92, rng, sides=4, rings=1, bow=0.0, tint=tint, ao0=0.8, ao1=0.95, cap1=False, slant=0.0, strip=strip, fold_dir=fp.t(th))
            continue
        # (6 sides, not 8: the wall's posts are half buried in the daub and under the eave, and their lashings take as many sides; the door's posts, seen close, keep 8)
        grid = hewn(g, kit, trim, base, top, r * 1.12, r * 0.92, rng, sides=6, rings=2, tint=tint, ao0=0.8, ao1=0.95, cap1=True, slant=0.35, vary=True, fold_dir=fp.t(th), strip=strip)
        L = (top - base).length
        grids[th] = (grid, L)
        # the rail's lashing, where the daub ends; the odd one lower down; the odd one up under the beam
        bands = [((DAUB_TOP + 0.4) / L + rng.uniform(-0.014, 0.014), rng.uniform(0.08, 0.17))]
        if rng.random() < 0.13:  # (0.2 and 0.25 before wave 2's budget)
            bands.append((rng.uniform(0.2, 0.36), rng.uniform(0.07, 0.12)))
        if rng.random() < 0.16:
            bands.append((rng.uniform(0.84, 0.9), rng.uniform(0.1, 0.17)))
        for f_, w_ in bands:
            rope_band(g, kit, base.lerp(top, f_), top - base, r, w_, rng, trim=trim, hug=(grid, f_, L), front=fp.n(th))
    return grids


def ring_beam(kit, trim, fp, wall_h, seed, post_ths, lash=True, grids=None, lod=0):
    """Not a torus: straight-ish logs from post to post, their ends overlapping and lashed. It sags a little between posts."""
    g = kit.geo
    rng = seeded(seed, "beam")
    ths = sorted(post_ths)
    if lod:
        for k in range(len(ths)):
            a, b = ths[k], ths[(k + 1) % len(ths)] + (2 * math.pi if k == len(ths) - 1 else 0)
            hewn(g, kit, trim, fp.p(a, 0.045, wall_h + 0.12), fp.p(b, 0.045, wall_h + 0.12), 0.11, 0.11, rng, sides=3, rings=1, bow=0.0, ao0=0.8, ao1=0.8, cap1=False, slant=0.0)
        return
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
        st_ = "timber_old" if rng.random() < 0.3 and trim.has("timber_old") else "timber"
        hewn(g, kit, trim, p0, mid, r * 1.06, r, rng, sides=5, rings=1, bow=0.0, tint=tb, ao0=0.8, ao1=0.8, cap1=False, cap0=True, slant=0.3, strip=st_)
        hewn(g, kit, trim, mid, p1, r, r * 0.92, rng, sides=5, rings=1, bow=0.0, tint=tb, ao0=0.8, ao1=0.8, cap1=True, cap0=False, slant=0.3, strip=st_)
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
            ln = rng.uniform(0.5, 0.82)  # (0.44-0.74 before wave 2's budget)
            dth = ln * 0.9 / fp.speed(th)
            if th + dth > t1:
                break
            c = th + dth * 0.5
            if rng.random() < frac:
                ht = rng.uniform(0.2, 0.34)
                dep = rng.uniform(0.32, 0.48)
                rot = Matrix.Rotation(c + math.pi / 2 + rng.uniform(-0.14, 0.14), 3, "Z")
                tone = rng.uniform(0.88, 1.06)
                rock(g, kit, fp.p(c, 0.13 + dep * 0.32, -0.02), (ln * 1.24, dep, ht), rng, tint=(tone, tone * 0.97, tone * 0.92), rot=rot, cull=-fp.n(c))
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
                rock(g, kit, fp.p(c, 0.14 + dep * 0.25, 0.19), (ln, dep, ht), rng, tint=(tone, tone * 0.97, tone * 0.92), rot=rot, sink=0.5, cull=-fp.n(c), sides=5)
            th += dth


def foot_plants(kit, fp, runs, cards, seed):
    """A flower mass here and there at the foot of the wall, not a hem. No grass: the terrace has its own, and single tussocks read as stickers from the game camera."""
    g = kit.geo
    rng = seeded(seed, "foot")
    if not (cards.d and "mass_mixed" in cards.d):
        return
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        for c_ in range(max(1, int(L / 6.0))):
            th = lerp(t0, t1, (c_ + rng.uniform(0.2, 0.8)) / max(1, int(L / 6.0)))
            slot, rect, asp = cards.pick(rng.choice(("mass_mixed", "mass_pink")), rng)
            w = rng.uniform(0.3, 0.46)
            base = fp.p(th, rng.uniform(0.55, 0.85), -0.05)
            a0 = rng.uniform(0, 6.28)
            for c2 in range(2):
                a = a0 + c2 * math.pi
                out = Vector((math.cos(a), math.sin(a), 0))
                card(g, kit, base + out * (w * 0.14), (Vector((0, 0, 1)) + out * rng.uniform(0.35, 0.6)).normalized(), Vector((0, 0, 1)).cross(out), w * min(asp, 1.2), w, slot, rect, nrm=Vector((0.15, 0.1, 1)).normalized(), ao0=0.4, ao1=0.9, bend=0.18, flutter=0.3, shade=rng.uniform(0.2, 0.42))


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
        hewn(g, kit, trim, a, b, 0.085, 0.07, rng, sides=4, rings=1, bow=0.0, ao0=0.6, ao1=0.9, cap1=True, slant=0.3)  # (4 sides, wave 2: only seen from below)


def rafter_cage(kit, trim, roof, fp, wall_h, seed, ribs=(), l_from=None, lod=0):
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
        n_q = 8 if not lod else 4
        for q in range(1, n_q):
            pts.append(roof.p(th, lerp(l_from if l_from is not None else 0.75, crown_l, q / (n_q - 1)) + rng.uniform(-0.01, 0.01), -0.12))
        radii = [lerp(0.078, 0.05, j / (len(pts) - 1)) * (1.15 if lod else 1.0) for j in range(len(pts))]
        tone = rng.uniform(0.86, 1.02)
        s_t = 5 if not lod else 3
        vk.vc.tube(g, pts, radii, s_t, kit.m(trim.slot("timber")), lambda i, t, tone=tone: C((tone, tone * 0.97, tone * 0.93), 0.9), uv_scale_v=1.0, u_tiles=0.25)
        if trim.has("timber"):
            # (vc.tube's UVs are v along; the sheet wants u along)
            _tube_to_trim(g, trim, len(pts), s_t, rng)
        if k % 2 == 0 and l_from is None and not lod:
            rope_band(g, kit, pts[0] + Vector((0, 0, 0.02)), (pts[1] - pts[0]).normalized(), 0.08, 0.11, rng, sides=5, trim=trim)
    hoops = ((crown_l, 0.075, 0.0), (lerp(0.8, crown_l, 0.56), 0.04, 0.0))
    if l_from is None:
        hoops = hoops + ((lerp(0.8, crown_l, 0.22), 0.04, 0.0),)
    for l, r, _ in hoops:
        s, _z = roof.sz(l)
        nh = max(12 if not lod else 8, int(2 * math.pi * max(roof.A, roof.B) * s / (0.45 if not lod else 0.9)))
        pts = [roof.p(2 * math.pi * k / nh, l, -0.04) for k in range(nh + 1)]
        s_t = 5 if not lod else 3
        vk.vc.tube(g, pts, [r] * len(pts), s_t, kit.m(trim.slot("timber")), lambda i, t: C((0.98, 0.95, 0.9), 0.9), uv_scale_v=1.0, u_tiles=0.25)
        if trim.has("timber"):
            _tube_to_trim(g, trim, len(pts), s_t, rng)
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


def ribs_over(kit, trim, roof, xs, seed, lift_at, lod=0):
    """The long buildings' ribs: bent poles lying over the roof from eave to eave along Y at each x, a little proud, their ends tied down at the eave. lift_at(theta, l) is how far the surface stands off the roof there.
    About 100 tris a rib, and the lashings."""
    g = kit.geo
    rng = seeded(seed, "ribs")
    for x in xs:
        x_ = x + rng.uniform(-0.06, 0.06)
        ymax = roof.B * math.sqrt(max(1.0 - (x_ / roof.A) ** 2, 0.04)) * 0.985
        n_pts = 11 if not lod else 7
        pts = []
        for k in range(n_pts):
            y = lerp(-ymax, ymax, k / (n_pts - 1))
            th = math.atan2(y / roof.B, x_ / roof.A)
            s_ = min(math.hypot(x_ / roof.A, y / roof.B), 0.97)
            lo, hi = 0.0, roof.L
            for _ in range(14):
                m_ = (lo + hi) * 0.5
                if roof.sz(m_)[0] > s_:
                    lo = m_
                else:
                    hi = m_
            l = (lo + hi) * 0.5
            q = roof.p(th, l, lift_at(th, l) + 0.065)
            pts.append(q)
        # (wave 2: 40% thicker. At 6-8 cm they read as cracks in the mound from the game camera; the concept's ribs are stout bent poles)
        radii = [lerp(0.12, 0.088, abs(2 * k / (n_pts - 1) - 1) ** 0.5 * -1 + 1) * rng.uniform(0.94, 1.06) for k in range(n_pts)]
        sides = 6 if not lod else 3
        tone = rng.uniform(0.86, 1.08)
        strip = "timber"  # (silver ribs read as slate from above)
        tn_r = (1.72, 1.56, 1.26)
        vk.vc.tube(g, pts, radii, sides, kit.m(trim.slot(strip)), lambda i, t, tone=tone, tn_r=tn_r: C(tuple(x * tone for x in tn_r), 0.92), uv_scale_v=1.0, u_tiles=0.25)
        if trim.has(strip):
            _tube_to_trim(g, trim, len(pts), sides, rng, strip)
        if lod:
            continue
        # the lashings: at each foot and across the top, some with a tie running down into the straw
        for k in sorted({1, n_pts - 2, n_pts // 2}):  # (the fourth, random lashing went: 90 tris a rib on the hall, not missed from the game camera)
            ax = (pts[k + 1] - pts[k - 1]).normalized()
            rope_band(g, kit, pts[k], ax, radii[k] + 0.004, rng.uniform(0.09, 0.15), rng, sides=7, trim=trim, tail=rng.random() < 0.35)


def ribs_radial(kit, trim, roof, n, seed, lift=0.15, lod=0):
    """A straw roof's ribs, as in art/inbox/buildings_r_hall_store: pale peeled poles from a ring at the crown down to the eave, each tied at both ends. About 60 tris a rib, and the lashings."""
    g = kit.geo
    rng = seeded(seed, "ribs_radial")
    th0 = rng.uniform(0, 6.28)
    l_top = roof.L - 0.72
    strip = "timber"
    for k in range(n):
        th = th0 + 2 * math.pi * (k + rng.uniform(-0.12, 0.12)) / n
        n_pts = 8 if not lod else 4
        pts = [roof.p(th + 0.03 * math.sin(j * 1.3 + k), lerp(0.03, l_top, j / (n_pts - 1)), lift + 0.03) for j in range(n_pts)]
        radii = [lerp(0.066, 0.046, j / (n_pts - 1)) * rng.uniform(0.95, 1.05) * (1.35 if lod else 1.0) for j in range(n_pts)]  # (far: 3 sides and no lashings read as thin lines at the switch)
        sides = 5 if not lod else 3
        tone = rng.uniform(0.92, 1.08)
        vk.vc.tube(g, pts, radii, sides, kit.m(trim.slot(strip)), lambda i, t, tone=tone: C((1.95 * tone, 1.8 * tone, 1.5 * tone), 0.94), uv_scale_v=1.0, u_tiles=0.25)
        if trim.has(strip):
            _tube_to_trim(g, trim, n_pts, sides, rng, strip)
        if lod:
            continue
        for j in (0, n_pts - 1):
            q = 1 if j == 0 else n_pts - 2
            ax = (pts[q + 1] - pts[q - 1]).normalized()
            rope_band(g, kit, pts[q], ax, radii[q] + 0.004, rng.uniform(0.08, 0.13), rng, sides=6, trim=trim, tail=rng.random() < 0.4)


def ligger(kit, trim, roof, l, seed, lift=0.15, r=0.05):
    """A twisted straw rope round a thatched roof, pale against the straw, pegged down here and there. 5 sides."""
    g = kit.geo
    rng = seeded(seed, "ligger%d" % int(l * 100))
    nh = max(14, int(2 * math.pi * max(roof.A, roof.B) * roof.sz(l)[0] / 0.34))
    ph = rng.uniform(0, 6.28)
    pts = [roof.p(2 * math.pi * k / nh, l + 0.05 * math.sin(k * 0.7 + ph) + rng.uniform(-0.02, 0.02), lift + 0.015 * math.sin(k * 2.3)) for k in range(nh + 1)]
    pts[-1] = pts[0].copy()
    vk.vc.tube(g, pts, [r * rng.uniform(0.92, 1.08) for _ in pts], 5, kit.m("hut_trim"), lambda i, t: C((0.98, 0.9, 0.72), 0.92), uv_scale_v=1.0, u_tiles=0.25)
    _tube_to_trim(g, trim, len(pts), 5, rng, "rope", 0.07)


def sheaf_crown(kit, trim, straw, roof, seed, lift=0.16):
    """The storehouse's crown: the last straw gathered up into a tied sheaf, flaring above its band, no timbers. Returns the chimney's anchor."""
    g = kit.geo
    top = roof.p(0.0, roof.L, 0.0)
    rng = seeded(seed, "sheaf")
    m = kit.m("hut_straw")
    c = Vector((top.x, top.y, top.z + lift))
    kit.part("straw")
    topknot(kit, straw, seeded(seed, "topknot"), c + Vector((0, 0, 0.06)), n=11)
    # the sheaf: bundles standing up from the band, leaning out at their tops
    a0 = rng.uniform(0, 6.28)
    for k in range(9):
        a = a0 + 2 * math.pi * (k + rng.uniform(-0.2, 0.2)) / 9
        d = Vector((math.cos(a), math.sin(a), 0))
        side = Vector((-d.y, d.x, 0))
        h_ = rng.uniform(0.42, 0.58)
        u0, v0, u1, v1 = straw.pick(rng, 0.1)
        shade = rng.uniform(0.34, 0.66)
        ids = []
        for j, (f, r_, z_, w_) in enumerate(((0.0, 0.05, -0.05, 0.14), (0.45, 0.075, h_ * 0.42, 0.16), (1.0, rng.uniform(0.2, 0.3), h_, 0.3))):
            q = c + d * r_ + Vector((0, 0, z_ + 0.1))
            n_ = (d + Vector((0, 0, 0.4))).normalized()
            row = []
            for e in (-1, 1):
                row.append(g.vert(q + side * (e * w_ * 0.5), (n_ + side * (e * 0.4)).normalized(), (lerp(u0, u1, e * 0.5 + 0.5), lerp(v0, v1, f)), (0.2 * f, shade, lerp(0.6, 1.0, f), 0.2 * f)))
            ids.append(row)
        for j in range(2):
            q_ = (ids[j][0], ids[j][1], ids[j + 1][1], ids[j + 1][0])
            gn = (g.co[q_[1]] - g.co[q_[0]]).cross(g.co[q_[3]] - g.co[q_[0]])
            g.face(q_ if gn.dot(g.no[q_[0]]) >= 0 else q_[::-1], m)
    kit.part("crown")
    rope_band(g, kit, c + Vector((0, 0, 0.1)), Vector((0, 0, 1)), 0.115, 0.14, rng, sides=9, trim=trim, tail=True)
    return smoke_pot(kit, roof, seed, draw=False)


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

# the props part's teardrop gourd (pa_wood.gourd_small_parts' profile), on the kit's gourd slot: a dried, paler gourd, not the old orange one
TEARDROP = [(0.0, 0.0), (0.066, 0.028), (0.112, 0.09), (0.128, 0.16), (0.104, 0.25), (0.066, 0.32), (0.046, 0.377), (0.052, 0.41), (0.014, 0.44), (0.0, 0.442)]


def hut_lantern(g, kit, hang_point, length=0.3, scale=1.0, rng=None):
    """A hanging teardrop gourd lantern under the eave: a cord, a woven collar, the gourd. About 110 tris (the old round gourd 190). Returns the glow centre."""
    rng = rng or random.Random(1)
    s = 0.86 * scale
    prof = [(r * s, z * s) for r, z in TEARDROP]
    h = prof[-1][1]
    top = hang_point - Vector((0, 0, length))
    base = top - Vector((0, 0, h))
    k_ = rng.uniform(0.92, 1.05)
    tint = (1.22 * k_, 1.12 * k_, 0.92 * k_)  # (a pale dried gourd: the slot's own tint is orange-brown)
    vk.lathe(g, prof, 6, kit.m("gourd"), lambda i, t, a: C(tint, lerp(0.7, 1.0, t), sway=0.6), center=base, uv_u=1.0)
    vk.lathe(g, [(0.042 * s, h * 0.84), (0.06 * s, h * 0.9), (0.03 * s, h * 0.99)], 5, kit.m("rope"), lambda i, t, a: C((0.8, 0.7, 0.5), 0.85, sway=0.5), center=base)
    vk.rope(g, hang_point, top + Vector((0, 0, 0.01)), 0.008, kit.m("rope"), segs=2, sides=3, col=C((0.8, 0.7, 0.5), 0.9, sway=0.3))
    return base + Vector((0, 0, h * 0.4))


def curtains(g, kit, trim, center, c_out, tn, w, rng):
    """The door's linen: two drapes hung from the lintel, gathered and tied back to the jambs at hip height, falling free below. Its folds are in the shape: pleats that bunch where it's tied.
    The hem's woven bands are at the bottom of the cloth (v 0). About 60 tris a drape."""
    m = kit.m("curtain")
    half = w * 0.5
    z_tie = rng.uniform(0.82, 0.92)
    zs = [DOOR_H + 0.03, 1.42, 1.1, z_tie, 0.52, 0.02]
    for sgn in (-1, 1):
        ph = rng.uniform(0, 6.28)
        cols = 6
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
        rope_band(g, kit, c, Vector((0.0, 0.0, 1.0)), 0.125, 0.07, rng, sides=6, trim=trim, tail=False)


def cross_lash(g, kit, trim, grid, f0, f1, L, out, rng):
    """A lashing at a joint: a band above and below, and an X of the same rope over the post's outer face, between them. About 200 tris."""
    n_post = len(grid[0]) - 1
    w = rng.uniform(0.07, 0.09)
    for f_ in (f0, f1):
        rope_band(g, kit, Vector((0, 0, 0)), g.co[grid[-1][0]] - g.co[grid[0][0]], 0.17, w, rng, trim=trim, hug=(grid, f_, L), front=out, tail=False)
    mid = (g.co[grid[0][0]] + g.co[grid[0][n_post // 2]]) * 0.5
    c = max(range(n_post), key=lambda j: (g.co[grid[0][j]] - mid).normalized().dot(out))
    col = lambda i, f_: C((0.92, 0.88, 0.76), 0.9)  # noqa: E731
    for a_, b_ in ((c - 2, c + 2), (c + 2, c - 2)):
        p0 = post_at(g, grid, a_ % n_post, f0)
        p1 = post_at(g, grid, b_ % n_post, f1)
        pts = [p0 + out * 0.012, p0.lerp(p1, 0.35) + out * 0.03, p0.lerp(p1, 0.65) + out * 0.03, p1 + out * 0.012]
        vk.vc.tube(g, pts, [0.016, 0.018, 0.018, 0.016], 4, kit.m("hut_trim"), col, uv_scale_v=1.0, u_tiles=0.25)
        _tube_to_trim(g, trim, 4, 4, rng, "rope", 0.07)


def swag(g, kit, center, c_out, tn, w, rng):
    """The linen swag over the door, hung from post to post and sagging, plain cloth with soft pleats following the sag, over the curtains' tops. About 80 tris."""
    m = kit.m("curtain")
    half = w * 0.5 + 0.06
    cols = 12
    sag = rng.uniform(0.12, 0.17)
    depth = rng.uniform(0.2, 0.26)
    ph = rng.uniform(0, 6.28)
    u_c = rng.uniform(0.44, 0.56)
    n_folds = rng.choice((3, 4))
    rows = 2 * n_folds  # (a row on every ridge and every crease: 3 rows read as one flat triangle, and 7 rows sampled the folds half-way)
    v0 = len(g.co)
    f0 = len(g.faces)
    grid = []
    for i in range(rows + 1):
        f_i = i / rows
        row = []
        for j in range(cols + 1):
            u = j / cols
            bell = max(1.0 - ((u - u_c) / (u_c if u < u_c else 1.0 - u_c)) ** 2, 0.0)
            # (wave 2: gathered, not a sheet. The cloth is bunched at each post (all rows meet there) and falls in a few deep folds that follow the sag; each fold a round ridge and a sharp dark crease,
            # the creases converging on the gathers)
            x = lerp(-half, half, u) * lerp(1.0, 0.96, f_i)
            z = DOOR_H + 0.05 - f_i * (sag + depth) * bell ** 0.85 - 0.02 * f_i
            ph_f = f_i * n_folds * math.pi + 0.5 * math.sin(u * 3.1 + ph)
            ridge = abs(math.sin(ph_f))  # 0 in a crease, 1 on a ridge
            fold = (0.02 + 0.075 * f_i ** 0.6) * bell ** 0.6 * ridge ** 0.6
            q = center + tn * x + c_out * (0.23 + fold + 0.07 * bell) + Vector((0, 0, z))
            shade_ = lerp(0.5, 1.0, ridge ** 0.7) * lerp(0.86, 1.0, bell)
            row.append(g.vert(q, c_out, (0.06 + 0.88 * u, 0.42 + 0.3 * (1.0 - f_i)), C((0.97, 0.94, 0.88), shade_, sway=0.1 * f_i * bell)))
        grid.append(row)
    for i in range(rows):
        for j in range(cols):
            q_ = (grid[i][j], grid[i][j + 1], grid[i + 1][j + 1], grid[i + 1][j])
            gn = (g.co[q_[1]] - g.co[q_[0]]).cross(g.co[q_[3]] - g.co[q_[0]])
            g.face(q_ if gn.dot(c_out) >= 0 else q_[::-1], m)
    vk.smooth_normals(g, v0, f0)
    # the tails: where it's gathered at each post the spare cloth falls in a narrow pleated cascade, tied with twine. It's what makes a swag read as gathered from the game camera
    trim = Trim()
    for sgn in (-1, 1):
        top_c = center + tn * (sgn * (half - 0.02)) + c_out * 0.27 + Vector((0, 0, DOOR_H + 0.05))
        ln = rng.uniform(0.42, 0.58)
        wd = rng.uniform(0.15, 0.2)
        v1 = len(g.co)
        f1 = len(g.faces)
        ids = []
        for i in range(5):
            f_i = i / 4
            row = []
            for j in range(3):
                e_ = j - 1
                zig = (0.035 if j == 1 else -0.01) * (0.4 + 0.6 * f_i)  # (a pleat down the middle)
                p_ = top_c + tn * (sgn * (e_ * wd * 0.5 * lerp(0.55, 1.0, f_i) - 0.03 * f_i)) + c_out * (zig + 0.02 * f_i) - Vector((0, 0, ln * f_i + (0.06 * (1 - e_ * sgn) * f_i)))
                row.append(g.vert(p_, c_out, (0.48 + 0.08 * e_, 0.72 - 0.36 * f_i), C((0.97, 0.94, 0.88), lerp(0.88, 0.62, abs(e_)) * lerp(0.92, 1.0, f_i), sway=0.25 * f_i)))
            ids.append(row)
        for i in range(4):
            for j in range(2):
                q_ = (ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j])
                gn = (g.co[q_[1]] - g.co[q_[0]]).cross(g.co[q_[3]] - g.co[q_[0]])
                g.face(q_ if gn.dot(c_out) >= 0 else q_[::-1], m)
        vk.smooth_normals(g, v1, f1)
        rope_band(g, kit, top_c - Vector((0, 0, 0.05)), Vector((0, 0, 1)), wd * 0.32, 0.05, rng, sides=5, trim=trim, tail=False)
    q0, q1 = center + c_out * 0.25 + tn * (-half - 0.08) + Vector((0, 0, DOOR_H + 0.055)), center + c_out * 0.25 + tn * (half + 0.08) + Vector((0, 0, DOOR_H + 0.055))
    hewn(g, kit, trim, q0, q1, 0.03, 0.026, rng, sides=5, rings=1, bow=0.006, tint=(1.1, 0.98, 0.84), cap0=True, cap1=True, slant=0.2)


def threshold(g, kit, center, c_out, tn, w, th, rng):
    """The doorstep: two or three big worn flat stones, a slab each with soft shoulders, sunk in the earth, their own turn and height; the door's traffic has dished the middle."""
    x = -(w + 0.2) * 0.5
    end = (w + 0.2) * 0.5
    while x < end - 0.12:
        ln = min(rng.uniform(0.5, 0.86), end - x)
        rock(g, kit, center + c_out * rng.uniform(0.42, 0.5) + tn * (x + ln * 0.5) + Vector((0, 0, -0.03)), (ln * 1.1, rng.uniform(0.62, 0.8), rng.uniform(0.11, 0.15)), rng,
             rot=Matrix.Rotation(th - math.pi / 2 + rng.uniform(-0.1, 0.1), 3, "Z"), sink=0.7, sides=10, jag=(0.93, 1.05), top_r=0.92, tint=(0.94, 0.9, 0.82))
        x += ln * 1.02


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
        hewn(g, kit, trim, a - ext, b + ext, fr * (1.45 if k == 0 else 1.05), fr * (1.35 if k == 0 else 0.95), rng, sides=4, rings=1, bow=0.0, ao0=0.8, ao1=0.8, cap1=True, cap0=True, slant=0.4)
    for f in (-0.17, 0.17):
        hewn(g, kit, trim, c + t * (w * f) - up * (h * 0.5) + n * 0.03, c + t * (w * f) + up * (h * 0.5) + n * 0.03, 0.015, 0.014, rng, sides=3, rings=1, bow=0.0, tint=(1.1, 1.0, 0.86), ao0=0.8, ao1=0.8, cap1=False, slant=0.0)
    hewn(g, kit, trim, c - t * (w * 0.5) + up * (h * 0.08) + n * 0.035, c + t * (w * 0.5) + up * (h * 0.08) + n * 0.035, 0.015, 0.014, rng, sides=3, rings=1, bow=0.0, tint=(1.1, 1.0, 0.86), ao0=0.8, ao1=0.8, cap1=False, slant=0.0)


def build(asset_id, a, b, wall_h, roof_h, overhang, doors, seed, banner_cells=(0,), ribs=(), lanterns_per_door=2, roof_seg=None, windows=(), roof="living", wall="daub",
          painted=True, herbs=3, porch=False, trim_row=0, stage=None, ao_samples=48, l_turf=None):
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
            rp = seeded(seed, "doorpost%d%d" % (k, sgn))
            kind_d = rp.choice(((1.2, 1.08, 0.93), (1.06, 0.98, 0.88)))
            grid_d = hewn(g, kit, trim, base, top, 0.215, 0.17, rp, sides=8, rings=2, tint=kind_d, ao0=0.8, ao1=0.95, cap1=True, slant=0.35, vary=True, fold_dir=tn)
            L_d = (top - base).length
            cross_lash(g, kit, trim, grid_d, (DOOR_H - 0.08 + 0.4) / L_d, (DOOR_H + 0.26 + 0.4) / L_d, L_d, c_out, rp)
            f_h = (rp.uniform(0.62, 0.8) + 0.4) / L_d
            rope_band(g, kit, base.lerp(top, f_h), top - base, 0.2, rp.uniform(0.1, 0.16), rp, trim=trim, hug=(grid_d, f_h, L_d), front=c_out)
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
        swag(g, kit, center, c_out, tn, w, seeded(seed, "swag%d" % k))
        threshold(g, kit, center, c_out, tn, w, th, rng)
        for s in range(1):
            rock(g, kit, center + c_out * (1.0 + 0.55 * s) + tn * rng.uniform(-0.2, 0.2), (rng.uniform(0.44, 0.62), rng.uniform(0.36, 0.5), 0.09), rng, sink=0.7, sides=10, jag=(0.82, 1.14), top_r=0.86)
        meta["doors"].append({"pos": vk.to_godot(door_pos), "out": vk.to_godot(c_out)})
        meta["lights"].append({"pos": vk.to_godot(center - c_out * 0.9 + Vector((0, 0, 1.0))), "kind": "hearth"})
        for sgn in ((-1, 1) if lanterns_per_door == 2 else (side * -1,)):
            hp = center + c_out * 0.42 + tn * sgn * (w * 0.5 + 0.42) + Vector((0, 0, wall_h - 0.08))
            glow = hut_lantern(g, kit, hp, length=rng.uniform(0.2, 0.3), scale=rng.uniform(0.95, 1.1), rng=rng)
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
            grid_p = hewn(g, kit, trim, base, top, 0.125, 0.1, rng, sides=7, rings=2, tint=(1.24, 1.08, 0.88), ao0=0.8, ao1=0.95, cap1=True, slant=0.35, vary=True)
            L_p = (top - base).length
            rope_band(g, kit, base.lerp(top, 0.9), top - base, 0.1, rng.uniform(0.1, 0.15), rng, trim=trim, hug=(grid_p, 0.9, L_p), tail=True)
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
                        p.z -= math.sin(math.pi * f) * 0.2 * (0.55 + 0.45 * math.sin(math.pi * u)) + 0.012 * side_sgn
                        nn = Vector((0, 0, side_sgn))
                        row.append(g.vert(p, nn, (u * 2 * half_w, f * reach), C((1, 1, 1), 0.95 if side_sgn > 0 else 0.7, sway=0.35 * math.sin(math.pi * f))))
                    ids.append(row)
                for i in range(rows):
                    for j in range(cols):
                        q = (ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j])
                        g.face(q[::-1] if side_sgn > 0 else q, kit.m("canopy"))
            # the valance: the door's linen, its woven hem at the bottom, gathered a little
            n_v = 12
            v_d = (beam1 - beam0).normalized()
            out_v = c_out * 0.07
            for side_ in (0, 1):
                row0, row1, row2 = [], [], []
                for j in range(n_v + 1):
                    f = j / n_v
                    q = beam0.lerp(beam1, f) + Vector((0, 0, 0.05))
                    fold = 0.022 * math.sin(f * 37.0 + rng.uniform(-0.2, 0.2))
                    drop = rng.uniform(0.28, 0.34)
                    row0.append(g.vert(q + out_v, c_out, (0.04 + f * 0.9, 0.3), C((1, 0.98, 0.94), 0.9, sway=0.02)))
                    row1.append(g.vert(q + out_v + c_out * fold - Vector((0, 0, drop * 0.55)), c_out, (0.04 + f * 0.9, 0.14), C((1, 0.98, 0.94), 0.82, sway=0.15)))
                    row2.append(g.vert(q + out_v + c_out * fold * 1.3 - Vector((0, 0, drop)), c_out, (0.04 + f * 0.9, 0.006), C((1, 0.98, 0.94), 0.78, sway=0.3)))
                for j in range(n_v):
                    for ra, rb in ((row0, row1), (row1, row2)):
                        q_ = (ra[j], rb[j], rb[j + 1], ra[j + 1])
                        g.face(q_ if side_ == 0 else q_[::-1], kit.m("curtain"))
                if side_ == 0:
                    out_v = c_out * 0.052
            # the awning's back edge, tied up to the eave with cords
            for u_ in (0.04, 0.5, 0.96):
                a_ = back_l.lerp(back_r, u_)
                b_ = a_ + Vector((0, 0, 0.42)) - c_out * 0.3
                vk.vc.tube(g, [a_, a_.lerp(b_, 0.5) + c_out * 0.02, b_], [0.012, 0.012, 0.012], 3, kit.m("hut_trim"), lambda i, t: C((0.9, 0.86, 0.74), 0.8), uv_scale_v=1.0, u_tiles=0.25)
                _tube_to_trim(g, trim, 3, 3, rng, "rope", 0.07)
            mat_c = center + c_out * (reach * 0.62) + Vector((0, 0, 0.02))
            hx_, hy_ = half_w - 0.25, reach * 0.35
            jit = [[(rng.uniform(-0.05, 0.05), rng.uniform(-0.06, 0.06)) for _ in range(5)] for _ in range(3)]
            v_m = len(g.co)
            f_m = len(g.faces)
            vk.grid(g, 2, 4, lambda i, j, jit=jit: (mat_c + tn * ((j / 2 - 1) * hx_ + jit[i][j][0]) + c_out * ((1 - i) * hy_ + jit[i][j][1]) + Vector((0, 0, 0.008 + 0.012 * (0 < i < 2) * (0 < j < 4))), (0, 0, 1), (j / 2 * hx_, i * hy_), C((1, 1, 1), 0.9 if 0 < i < 2 else 0.74)), kit.m("reed"))
            vk.smooth_normals(g, v_m, f_m)
            glow = hut_lantern(g, kit, (beam0 + beam1) * 0.5 - Vector((0, 0, 0.06)), length=0.3, rng=rng)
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
    kit.shape = {"a": a, "b": b, "A": rf.A, "B": rf.B, "z_e": z_e, "roof": rf if S >= 3 else None}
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
    l_turf = l_turf or L_TURF * 0.5 * (rf.A + rf.B) / 3.49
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
        thatch_skin(kit, trim, rf, [0.0], l_end)
        kit.part("straw")
        thatch_rows(kit, rf, straw, seed, butts, rf.L - 0.5)
    else:
        thatch_skin(kit, trim, rf, [0.0], l_turf + 0.6)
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
    if not living:
        chimney = sheaf_crown(kit, trim, straw, rf, seed)
        meta["chimney"] = vk.to_godot(chimney)
        kit.part("crown")
        ligger(kit, trim, rf, rf.L - 0.72, seed)
        if ribs:
            kit.part("ribs")
            ribs_radial(kit, trim, rf, 6, seed)
        return kit

    # ---- the living roof
    kit.part("turf")
    mound_r = rf.sz(l_turf)[0] * max(rf.A, rf.B)
    mound = Mound(rf, seed, mound_r)
    turf(kit, rf, mound, edge, seed, spacing=0.48)  # (0.42 before wave 2's budget: the cushions carry the mound's relief)
    cushions(kit, rf, mound, edge, seed)
    kit.part("crown")
    spots = crown_spots(rf, mound, edge, seed)
    if spots:
        chimneys = [crown_timbers(kit, rf, trim, seed, base_lift=0.12, at=q_) for q_ in spots]
        meta["chimneys"] = [vk.to_godot(c_) for c_ in chimneys]
        chimney = chimneys[0]
    else:
        chimney = crown_timbers(kit, rf, trim, seed, base_lift=0.17)
    meta["chimney"] = vk.to_godot(chimney)
    kit.part("mound_stones")
    mound_stones(kit, rf, mound, edge, seed)
    lip_rope(kit, trim, rf, edge, seed)
    kit.part("turf")
    kit.part("turf_cards")
    turf_cards(kit, rf, mound, edge, cards, seed, doors)
    if ribs:
        kit.part("ribs")

        def rib_lift(th, l):
            q0 = rf.p0(th, l)
            return max(mound.lift(rf, edge, seed, th, l), 0.15) + (mound.dome_at(q0.x, q0.y) if l > edge(th) else 0.0)
        ribs_over(kit, trim, rf, ribs, seed, rib_lift)
    return kit


# ---------------------------------------------------------------- where two roofs meet

ROOF_PARTS = {"mound_stones", "ribs", "thatch", "straw", "turf", "turf_cards", "sods", "crown"}


def plan_z(roof, x, y):
    """The height of a roof's surface over a plan position (its own coordinates), None outside its eave."""
    s = math.hypot(x / roof.A, y / roof.B)
    if s > 0.985:
        return None
    th = math.atan2(y / roof.B, x / roof.A)
    lo, hi = 0.0, roof.L
    for _ in range(12):
        m = (lo + hi) * 0.5
        if roof.sz(m)[0] > s:
            lo = m
        else:
            hi = m
    return roof.z_e + roof.sz((lo + hi) * 0.5)[1]


class Junction:
    """Two or more roofs growing into each other, as in art/inbox/buildings_r_double_roofs. Each roof keeps only what stands above the other (under()), both roofs are lifted a little by a smooth maximum of the two surfaces so the crease is a soft
    valley, not a cut (lift()), and swept straw lies down the valley line on both sides (valleys()), hiding where they meet."""

    def __init__(self, roofs):
        self.roofs = roofs  # (Roof or None, R, offset), in the house's coordinates

    def z(self, k, q):
        roof, R, off = self.roofs[k]
        if roof is None:
            return None
        p = R.transposed() @ (q - off)
        return plan_z(roof, p.x, p.y)

    def under(self, k, c, margin=0.03):
        """Is this point (from another roof) below roof k?"""
        z = self.z(k, c)
        return z is not None and c.z < z - margin

    def lift(self, me, q, k_blend=1.5):
        """How much a vertex of roof `me` rises at q: a smooth maximum against the others' surfaces, with radius k_blend."""
        a = self.z(me, q)
        if a is None:
            return 0.0
        out = 0.0
        for k in range(len(self.roofs)):
            if k == me:
                continue
            b = self.z(k, q)
            if b is None:
                continue
            gap = abs(a - b)
            if gap < k_blend:
                out = max(out, (k_blend - gap) ** 2 / (4 * k_blend))
        return out

    def valley_line(self, a, b, steps=26):
        """The plan line where roofs a and b are the same height, from the saddle both ways down to the eaves: two lists of points, saddle first. Found by walking across the line between the centres."""
        ra, Ra, oa = self.roofs[a]
        rb, Rb, ob = self.roofs[b]
        c_a = oa.copy()
        c_b = ob.copy()
        ax = (c_b - c_a)
        ax.z = 0
        dist = ax.length
        ax.normalize()
        side = Vector((-ax.y, ax.x, 0))
        lines = []
        reach = max(ra.A, ra.B, rb.A, rb.B) + 0.2

        def crossing(t):
            # along the axis, from A's centre to B's centre: the last point where A is the higher
            prev = None
            for i in range(64):
                x = dist * i / 63
                q = c_a + ax * x + side * t
                za, zb = self.z(a, q), self.z(b, q)
                if za is None or zb is None:
                    prev = None if za is None or zb is None else prev
                    continue
                if prev is not None and (prev[0] - prev[1]) * (za - zb) <= 0:
                    f = abs(prev[0] - prev[1]) / max(abs(prev[0] - prev[1]) + abs(za - zb), 1e-6)
                    return c_a + ax * (dist * (i - 1 + f) / 63) + side * t, lerp(prev[0], za, f)
                prev = (za, zb)
            return None
        for sgn in (1, -1):
            pts = []
            for k in range(steps):
                t = sgn * reach * k / (steps - 1)
                hit = crossing(t)
                if hit is None:
                    if pts:
                        break
                    continue
                pts.append(Vector((hit[0].x, hit[0].y, hit[1])))
            lines.append(pts)
        return lines, ax, side

    def valleys(self, out, parts):
        """Swept straw down each valley: swaths lying along the line, their tips fanning to one side and the other, on both faces, thick at the eave. Doesn't touch the turf above the lip: the mounds' own cushions grow over the saddle. 4 tris a swath."""
        g = out.geo
        straw = Straw()
        if straw.d is None or not g.faces:
            return
        for a in range(len(self.roofs)):
            for b in range(a + 1, len(self.roofs)):
                if self.roofs[a][0] is None or self.roofs[b][0] is None:
                    continue
                lines, ax, side = self.valley_line(a, b)
                rng = seeded(int(self.roofs[a][0].seed * 100), "valley%d" % b)
                m = out.m("hut_straw")
                for sgn, pts in zip((1, -1), lines):
                    if len(pts) < 3:
                        continue
                    # along the line, by length
                    seg = [0.0]
                    for i in range(1, len(pts)):
                        seg.append(seg[-1] + (pts[i] - pts[i - 1]).length)
                    total = seg[-1]

                    def at(d):
                        d = min(max(d, 0.0), total)
                        for i in range(1, len(pts)):
                            if seg[i] >= d:
                                f = (d - seg[i - 1]) / max(seg[i] - seg[i - 1], 1e-6)
                                return pts[i - 1].lerp(pts[i], f)
                        return pts[-1]
                    d = 0.15
                    while d < total + 0.1:
                        for lean in (-1, 1):
                            k_low = d / max(total, 0.1)
                            ln = rng.uniform(0.8, 1.15)
                            w = rng.uniform(0.5, 0.78)
                            top = at(d - ln * 0.25)
                            tip_c = at(d + ln * 0.75)
                            down = (tip_c - top)
                            if down.length < 0.05:
                                continue
                            down.normalize()
                            across = down.cross(Vector((0, 0, 1)))
                            if across.length < 1e-3:
                                continue
                            across.normalize()
                            # the two faces climb away from the line, each lean on its own face; a swath lies a little across the valley
                            fan = lean * rng.uniform(0.18, 0.42)
                            dir_ = (down + across * fan).normalized()
                            mid_off = across * (lean * rng.uniform(0.08, 0.34))
                            top_q = top + mid_off + Vector((0, 0, rng.uniform(0.15, 0.19)))
                            tip_q = top_q + dir_ * ln - Vector((0, 0, 0.02))
                            shade = rng.uniform(0.34, 0.62)
                            u0, v0, u1, v1 = straw.pick(rng, 0.2)
                            ids = []
                            for f, q in ((0.0, top_q), (0.5, top_q.lerp(tip_q, 0.5)), (1.0, tip_q)):
                                # the valley's section: the swath's edges climb the two faces, so it dips along its middle
                                n = (Vector((0, 0, 1)) - dir_ * dir_.z).normalized()
                                row = []
                                for e in (-1, 1):
                                    p = q + across * (e * w * 0.5) + Vector((0, 0, 0.1 * abs(e)))
                                    nn = (n + across * (e * 0.3)).normalized()
                                    row.append(g.vert(p, nn, (lerp(u0, u1, e * 0.5 + 0.5), lerp(v1, v0, f)), (0.25 * f, shade, lerp(0.8, 1.0, smoothstep(0.22, 0.72, f)), 0.3 * f)))
                                ids.append(row)
                            for k in range(2):
                                q_ = (ids[k][0], ids[k + 1][0], ids[k + 1][1], ids[k][1])
                                gn = (g.co[q_[1]] - g.co[q_[0]]).cross(g.co[q_[3]] - g.co[q_[0]])
                                g.face(q_ if gn.dot(g.no[q_[0]]) >= 0 else q_[::-1], m)
                        d += 0.34


# ---------------------------------------------------------------- the far mesh

FAR_STRAW = (1.05, 0.94, 0.65)  # hut_trim's thatch strip against what the near mesh's swaths average to (only what stays on the trim sheet: far ridge rolls)
FAR_TURF = (1.03, 1.0, 0.91)   # the far mound against the near one, its cushions and cards, measured at the switch (tools/buildings_pilot/pair.ps1)
FAR_LIP = (0.54, 0.56, 0.3)     # the fringe's mean colour (0.36 drew a hard black ring round the far mound once the band showed)


def far_straw_rect(straw, rng):
    """The middle of a fresh swath in the straw atlas: fully opaque, and the same pixels, the same shader and the same value as the near mesh's cards. Mirrored from row to row and column to column, so no seams."""
    u0, v0, u1, v1 = rng.choice(straw.d["fresh"])["uv"]
    return (lerp(u0, u1, 0.3), lerp(v0, v1, 0.45), lerp(u0, u1, 0.7), lerp(v0, v1, 0.75))


def far_straw(kit, trim, roof, seed, l_end, seg=None, hem=True, lip=False, k_tone=1.0):
    """The solid straw of the far mesh: the skirt or the whole roof as one surface, its hem ragged in the vertices, its value in the same big patches as the near mesh's swaths. The hem's thick shadow line stays."""
    g = kit.geo
    m = kit.m("hut_straw")
    seg = seg or max(24, int(2 * math.pi * max(roof.A, roof.B) / 0.62))
    rng = seeded(seed, "far_straw")
    ra, rb, rc, rd = far_straw_rect(Straw(), rng)
    n_up = max(2, int((l_end - 0.3) / 0.55))
    prof = [(-0.3, 0.02, 0.5), (-0.16, 0.13, 0.86), (0.1, 0.15, 1.0)] + [(lerp(0.3, l_end, k / n_up), 0.12, 1.0) for k in range(n_up + 1)]
    v0 = len(g.co)
    f0 = len(g.faces)
    rag = [rng.uniform(-0.07, 0.07) for _ in range(seg)]

    def fn(i, j):
        jj = j % seg
        th = 2 * math.pi * j / seg
        c_, s_ = math.cos(th), math.sin(th)
        l, lift, tone = prof[i]
        if i == 0:
            l += rag[jj]
        patch = vk.fbm((c_ * 1.6, s_ * 1.6, l * 0.35), 1.0, roof.seed + 11, 2)
        shade = min(max(0.46 - 0.55 * patch, 0.05), 0.95)
        # the near skirt is shaded under its fringe and rope: the top rows darker (measured 10% at the lip)
        under_lip = smoothstep(l_end - 0.9, l_end - 0.1, l) if lip else 0.0
        return roof.p(th, l, lift), (0, 0, 1), (ra if j % 2 == 0 else rc, rb if i % 2 == 0 else rd), (0.0, shade, min(tone * 0.8 * k_tone, 1.0) * lerp(1.0, 0.85, under_lip), 0.0)
    idx = vk.grid(g, len(prof) - 1, seg, fn, m)
    vk.smooth_normals(g, v0, f0)
    for row in idx:
        n = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = n
        g.no[row[-1]] = n


def far_soffit(kit, trim, roof, fp, wall_h):
    """The dark under the eave, when a low camera looks in."""
    g = kit.geo
    seg = max(16, roof.nr)
    vk.grid(g, 1, seg, lambda i, j: (roof.p(2 * math.pi * j / seg, 0.0, 0.0) if i == 0 else fp.p(2 * math.pi * j / seg, -0.16, wall_h + 0.2), Vector((0, 0, -1)), trim.uv("thatch", j * 0.5, 0.2 + 0.2 * i), C((0.5, 0.42, 0.3), 0.42)), kit.m(trim.slot("thatch")))


def far_stones(kit, fp, runs, seed, frac=1.0):
    """The stone base as one lumpy band: the lumps have about the stones' length, and each stands out in value."""
    g = kit.geo
    rng = seeded(seed, "far_stones")
    m = kit.m("fieldstone")
    for t0, t1 in runs:
        L = fp.arc(t0, t1)
        n = max(2, int(L / 0.62))
        tops = [rng.uniform(0.17, 0.34) for _ in range(n)]
        tones = [rng.uniform(0.72, 1.08) for _ in range(n)]
        cols = n * 2
        v0 = len(g.co)
        f0 = len(g.faces)

        def fn(i, j, t0=t0, t1=t1, n=n, cols=cols, tops=tops, tones=tones):
            th = lerp(t0, t1, j / cols)
            k = min(j // 2, n - 1)
            joint = j % 2 == 0
            z_top = tops[k] * (0.55 if joint else 1.0)
            d, z = ((0.52, -0.06), (0.46, z_top * 0.7), (0.14, z_top))[i]
            t_ = tones[k] * (0.72 if joint else 1.15)
            return fp.p(th, d, z), (0, 0, 1), (0, 0), C((t_, t_ * 0.97, t_ * 0.9), lerp(0.66, 1.0, i / 2))
        vk.grid(g, 2, cols, fn, m)
        vk.smooth_normals(g, v0, f0)


def far_door(kit, trim, fp, th, w, wall_h, S):
    """A door from far: two posts, a lintel, a dark opening that glows at night, the drapes."""
    g = kit.geo
    half = (w * 0.5 + 0.02) / fp.speed(th)
    c_out = fp.n(th)
    tn = fp.t(th)
    center = fp.e(th)
    rng = seeded(int(th * 100), "far_door")
    for sgn in (-1, 1):
        base = fp.p(th + sgn * half, 0.04, -0.4)
        hewn(g, kit, trim, base, base + Vector((0, 0, wall_h + 0.6)), 0.17, 0.15, rng, sides=4, rings=1, bow=0.0, cap1=False, slant=0.0, tint=(1.1, 1.0, 0.86))
    hewn(g, kit, trim, fp.p(th - half, 0.08, DOOR_H + 0.06) - tn * 0.12, fp.p(th + half, 0.08, DOOR_H + 0.06) + tn * 0.12, 0.13, 0.13, rng, sides=4, rings=1, bow=0.0, cap1=False, slant=0.0, tint=(1.1, 1.0, 0.86))
    if S < 2:
        return
    pts = [fp.p(th - half, -0.02, -0.02), fp.p(th + half, -0.02, -0.02), fp.p(th + half, -0.02, wall_h + 0.1), fp.p(th - half, -0.02, wall_h + 0.1)]
    g.face(tuple(g.vert(p, c_out, (0.5 + 0.2 * i, 0.5), C((1, 1, 1), 0.55)) for i, p in enumerate(pts)), kit.m("interior"))
    if S < 9:
        return
    m = kit.m("daub_panels")
    half_w = w * 0.5
    for sgn in (-1, 1):
        q = [center + c_out * 0.14 + tn * (sgn * x) + Vector((0, 0, z)) for x, z in ((half_w, 0.02), (half_w - 0.42, 0.02), (half_w - 0.04, DOOR_H), (half_w, DOOR_H))]
        ids = tuple(g.vert(p, c_out, (0.82, 0.24 + 0.1 * (i >= 2)), C((1.5, 1.46, 1.38), 0.9)) for i, p in enumerate(q))
        g.face(ids if sgn < 0 else ids[::-1], m)


def far_lip(kit, roof, mound, edge, seed):
    """The near mesh's lip fringe from far: a ragged band of dark turf hanging over the straw, wandering as the strips do, its lower edge in the vertices. So the mound keeps its size at the switch."""
    g = kit.geo
    m = kit.m("turf")
    seg = max(20, int(2 * math.pi * max(roof.A, roof.B) * roof.sz(edge(0.0))[0] / 0.42))
    rng = seeded(seed, "far_lip")
    sd = seed * 0.77 % 30
    hang = [rng.uniform(0.1, 0.42) * lerp(0.6, 1.25, smoothstep(-0.3, 0.45, vk.fbm((math.cos(2 * math.pi * j / seg) * 2.6, math.sin(2 * math.pi * j / seg) * 2.6, 3.0), 1.0, sd, 2))) for j in range(seg)]
    v0 = len(g.co)
    f0 = len(g.faces)

    def fn(i, j):
        # rows run up the roof, as vk.grid's winding wants (run downwards, the band faced into the roof, was culled, and the far mound lost its fringe)
        i = 2 - i
        jj = j % seg
        th = 2 * math.pi * j / seg
        e = edge(th)
        # (wave 2: the band stops short of the fringe's tips, so the far card layer's locks give the lower edge: the band's own was crisp and scalloped)
        l, lift = ((e + 0.14, mound.lift(roof, edge, seed, th, e + 0.14) - 0.02), (e - hang[jj] * 0.3, 0.25), (e - hang[jj] * 0.62, 0.2))[i]
        k_ = (1.0, 1.0, 0.86)[i] * (0.82 + 0.36 * rng.random())
        return roof.p(th, l, lift), (0, 0, 1), (th * 1.2, i * 0.2), C((FAR_LIP[0] * k_, FAR_LIP[1] * k_, FAR_LIP[2] * k_), 0.9)
    idx = vk.grid(g, 2, seg, fn, m)
    vk.smooth_normals(g, v0, f0)
    for row in idx:
        n = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = n
        g.no[row[-1]] = n


def far_flowers(kit, roof, mound, edge, cards, seed, doors):
    """The drifts as a few big mass cards, where the near mesh's drifts lie; the ivy's strands, one each."""
    if not (cards.d and "mass_pink" in cards.d):
        return
    g = kit.geo
    rng = seeded(seed, "far_flowers")

    def surf(th, l):
        q0 = roof.p0(th, l)
        return roof.p(th, l, max(mound.lift(roof, edge, seed, th, l), 0.16) + mound.dome_at(q0.x, q0.y)), roof.n(th, l)
    drifts = flower_drifts(seed, doors, roof)
    for dth, col, v_d in drifts:
        for j in range(int(round(8 * max(4.0 / len(drifts) * max(roof.A, roof.B) / 3.49, 1.0)))):
            th = dth + rng.gauss(0, 0.17)
            l = lerp(edge(th), roof.L - 0.3, abs(rng.gauss(0.06, 0.07)) + 0.015 + v_d)
            p, n = surf(th, l)
            s_ = rng.uniform(0.7, 1.05)
            slot, rect, asp = cards.pick("mass_" + col, rng)
            side = vk.vc.rot_about(roof.fp.t(th), n, rng.uniform(-0.4, 0.4))
            up_s = n.cross(side).normalized()
            if up_s.z < 0:
                up_s = -up_s
            up = (up_s + n * 0.42).normalized()
            card(g, kit, p - up * (s_ * asp * 0.14) + n * 0.03, up, side, s_ * min(asp, 1.2), s_, slot, rect, nrm=(n + Vector((0, 0, 0.3))).normalized(), ao0=0.7, ao1=1.0, bend=0.02, flutter=0.0, shade=0.5)
    for cth in ivy_clusters(seed, doors):
        pk = cards.pick("ivy", rng)
        if not pk:
            continue
        slot, rect, asp = pk
        l0 = edge(cth) + 0.2
        pth = [roof.p(cth, l0 * (1 - f), 0.25) for f in (0.0, 0.5, 1.0)]
        card(g, kit, pth[0], Vector((0, 0, 1)), roof.fp.t(cth), l0, 0.5, slot, (rect[0], rect[3], rect[2], rect[1]), nrm=(roof.fp.n(cth) + Vector((0, 0, 0.5))).normalized(), ao0=0.9, ao1=0.85, bend=0.0, flutter=0.0, path=pth, shade=0.5)


def far_crown(kit, trim, roof, seed, base_lift, timbers=True, at=None):
    """The topknot and the three timbers, as simple as they can be."""
    g = kit.geo
    rng = seeded(seed, "crown")
    top = roof.p(0.0, roof.L, 0.0) if at is None else at
    apex_z = top.z + 0.2
    c = Vector((top.x, top.y, top.z + base_lift + 0.14))
    m = kit.m("hut_straw")
    sides = 10
    ra, rb, rc, rd = far_straw_rect(Straw(), rng)

    def fn(i, j):
        a = 2 * math.pi * j / sides
        r_, z_ = ((0.62, -0.28), (0.36, -0.11), (0.08, 0.05))[i]
        return c + Vector((math.cos(a) * r_, math.sin(a) * r_, z_)), (0, 0, 1), (ra if j % 2 == 0 else rc, rb if i % 2 == 0 else rd), (0.0, 0.5, 0.86, 0.0)
    v0 = len(g.co)
    f0 = len(g.faces)
    vk.grid(g, 2, sides, fn, m)
    vk.smooth_normals(g, v0, f0)
    if not timbers:
        return
    a0 = rng.uniform(0, 6.28)
    meet = Vector((top.x, top.y, apex_z + 0.3))
    for k in range(3):
        a = a0 + k * 2.094 + rng.uniform(-0.2, 0.2)
        d = Vector((math.cos(a), math.sin(a), 0))
        foot = meet + d * rng.uniform(0.72, 0.88) - Vector((0, 0, rng.uniform(0.62, 0.72)))
        out = meet - (foot - meet).normalized() * rng.uniform(0.42, 0.62)
        hewn(g, kit, trim, foot, out, 0.12, 0.09, rng, sides=3, rings=1, bow=0.0, tint=(1.12, 1.05, 0.96), ao0=0.85, ao1=1.0, cap1=False, slant=0.0)


def earth_heap(kit, c, rng, lobes, lod=0):
    """Tipped loads of dug earth as one body: a height field over the plan, lumps at two scales, darker in its creases and at its foot, drier on top. About 500 tris (far: 60)."""
    g = kit.geo
    rings, seg = (9, 28) if not lod else (3, 10)
    sd = rng.uniform(0, 40)

    def h_at(x, y):
        best = 0.0
        for ox, oy, sx, sy, sz in lobes:
            q = ((x - ox) / sx) ** 2 + ((y - oy) / sy) ** 2
            if q < 1.0:
                best = max(best, sz * (1.0 - q) ** 0.62)
        return best

    def rim(a):
        r_ = 0.2
        for k in range(40):
            r2 = 0.1 + k * 0.06
            if h_at(math.cos(a) * r2, math.sin(a) * r2) > 0.01:
                r_ = r2
        return r_ + 0.06

    rims = [rim(2 * math.pi * j / seg) + 0.07 * vk.fbm((math.cos(2 * math.pi * j / seg) * 3.0, math.sin(2 * math.pi * j / seg) * 3.0, 1.0), 1.0, sd, 2) for j in range(seg)]
    v0 = len(g.co)
    f0 = len(g.faces)

    def fn(i, j):
        jj = j % seg
        a = 2 * math.pi * j / seg
        f = 1.0 - i / rings
        x, y = math.cos(a) * rims[jj] * f, math.sin(a) * rims[jj] * f
        base = h_at(x, y)
        big = vk.fbm((x * 1.6, y * 1.6, 2.0), 1.0, sd + 3, 2)
        fine = vk.fbm((x * 5.5, y * 5.5, 4.0), 1.0, sd + 7, 2)
        fade = smoothstep(0.0, 0.14, base)
        z = base + fade * (0.17 * big + 0.075 * fine) - 0.03
        crease = smoothstep(-0.05, -0.45, big)
        t_ = lerp(1.0, 1.42, smoothstep(-0.1, 0.5, fine + big))
        tint = (t_ * 0.98, t_ * 0.86, t_ * 0.7)
        return c + Vector((x, y, z)), (0, 0, 1), (c.x * 1.6 + x * 1.6, c.y * 1.6 + y * 1.6 + z), C(tint, lerp(0.5, 1.0, smoothstep(0.0, 0.26, base)) * lerp(1.0, 0.7, crease))
    idx = vk.grid(g, rings, seg, fn, kit.m("earth"))
    vk.smooth_normals(g, v0, f0)
    for row in idx:
        n = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = n
        g.no[row[-1]] = n


def far_plot(kit, trim, fp, runs, crng):
    """The staked plot from far: the dug wall line, the heap, the stacks, nothing thinner than a pole."""
    g = kit.geo
    for t0, t1 in runs:
        cols = max(6, int(fp.arc(t0, t1) / 0.8))
        sd = crng.uniform(0, 40)
        v_t = len(g.co)
        f_t = len(g.faces)

        def trench(i, j, t0=t0, t1=t1, cols=cols, sd=sd):
            th = lerp(t0, t1, j / cols)
            c_, s_ = math.cos(th), math.sin(th)
            w_ = 0.26 + 0.09 * vk.fbm((c_ * 5.0, s_ * 5.0, 1.0), 1.0, sd, 2)
            q = fp.p(th, 0.02 + (w_, 0.0, -w_)[i], (-0.02, 0.05, -0.02)[i])
            return q, (0, 0, 1), (q.x * 1.6, q.y * 1.6), C((0.92, 0.8, 0.64), 0.72 if i == 1 else 0.96)
        vk.grid(g, 2, cols, trench, kit.m("earth"))
        vk.smooth_normals(g, v_t, f_t)
    t_mid = 0.5 * (runs[0][0] + runs[0][1])
    heap = fp.p(t_mid + 1.0, -0.95, 0.0)
    earth_heap(kit, heap, crng, ((0, 0, 0.82, 0.68, 0.56), (0.62, 0.3, 0.6, 0.5, 0.38), (-0.54, 0.26, 0.56, 0.48, 0.34)), lod=1)
    sc = fp.p(t_mid - 1.1, -0.8, 0.0)
    along = (fp.p(t_mid - 1.1, 0.0, 0.0) - Vector((0, 0, 0))).normalized()
    across = Vector((-along.y, along.x, 0))
    for k in range(4):
        o = along * ((k - 1.5) * 0.17)
        d = across * 1.05
        hewn(g, kit, trim, sc + o + Vector((0, 0, 0.1)) - d, sc + o + Vector((0, 0, 0.1)) + d, 0.075, 0.07, crng, sides=3, rings=1, bow=0.0, cap1=False, slant=0.0, tint=(0.98, 0.92, 0.82))


def build_far(asset_id, a, b, wall_h, roof_h, overhang, doors, seed, banner_cells=(0,), ribs=(), lanterns_per_door=2, roof_seg=None, windows=(), roof="living", wall="daub",
              painted=True, herbs=3, porch=False, trim_row=0, stage=None, ao_samples=16, l_turf=None):
    """The far version of build(), for the game's cameras beyond about 80 m (16 px per metre): the same plan, posts, panels, roof shape and flower drifts, with a solid roof and no cards but a few for the flowers.
    It's built, not decimated: a decimator can't turn hair cards into a roof. About 1-1.5k tris, 6-7 surfaces against 15."""
    kit = HutKit(asset_id, ao_samples)
    g = kit.geo
    S = 9 if stage is None else stage
    fp = Footprint(a, b)
    runs, gaps = runs_between_doors(fp, doors)
    trim = Trim()
    cards = Cards()
    rf = Roof(fp, wall_h, roof_h, overhang, seed, doors)
    post_ths, panels = wall_angles(fp, runs, gaps)
    crng = random.Random(seed * 31 + 7 + (stage or 0))
    kit.meta = {"radius": round(max(a, b) + overhang, 3), "a": a + overhang, "b": b + overhang, "wall": [a, b], "height": round(wall_h + roof_h, 3), "doors": [], "lights": [], "lanterns": [], "footprint": round(max(a, b) + 0.35, 3), "eave": round(rf.z_e, 3), "far": True}
    kit.shape = {"a": a, "b": b, "A": rf.A, "B": rf.B, "z_e": rf.z_e, "roof": rf if S >= 3 else None}
    kit.part("wall")
    if S >= 1:
        panel_daub(kit, trim, fp, seed, panels, painted, wall_h, wall if S != 1 else "wattle", S if S < 3 else 9, lod=1)
    kit.part("door")
    for th, w in doors:
        far_door(kit, trim, fp, th, w, wall_h, S) if S >= 1 else None
    if porch and doors and S >= 1:
        kit.part("porch")
        th, w = doors[0]
        c_out = fp.n(th)
        tn = fp.t(th)
        center = fp.e(th)
        reach = overhang + 1.55
        half_w = w * 0.5 + 0.95
        rng_p = seeded(seed, "far_porch")
        tops = []
        for sgn in (-1, 1):
            base = center + c_out * reach + tn * (sgn * half_w) + Vector((0, 0, -0.35))
            top = base + Vector((0, 0, 2.25))
            hewn(g, kit, trim, base, top, 0.1, 0.09, rng_p, sides=3, rings=1, bow=0.0, cap1=False, slant=0.0, tint=(1.1, 1.0, 0.86))
            tops.append(top)
        if S >= 9:
            back_l = center + c_out * (overhang * 0.7) - tn * half_w + Vector((0, 0, wall_h + 0.02))
            back_r = center + c_out * (overhang * 0.7) + tn * half_w + Vector((0, 0, wall_h + 0.02))
            q = [back_r, back_l, tops[0] - Vector((0, 0, 0.1)), tops[1] - Vector((0, 0, 0.1))]
            g.face(tuple(g.vert(p, Vector((0, 0, 1)), uv, C((1, 1, 1), 0.95)) for p, uv in zip(q, ((2 * half_w, 0), (0, 0), (0, reach), (2 * half_w, reach)))), kit.m("canopy"))
            g.face(tuple(g.vert(p, Vector((0, 0, -1)), uv, C((1, 1, 1), 0.65)) for p, uv in zip(q[::-1], ((2 * half_w, reach), (0, reach), (0, 0), (2 * half_w, 0)))), kit.m("canopy"))
    kit.part("windows")
    if S >= 2:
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
            if best is None:
                continue
            th = best[1]
            n, t, c = fp.n(th), fp.t(th), fp.p(th, 0.08, WIN_Z)
            q = [c - t * 0.26 - Vector((0, 0, 0.21)), c + t * 0.26 - Vector((0, 0, 0.21)), c + t * 0.26 + Vector((0, 0, 0.21)), c - t * 0.26 + Vector((0, 0, 0.21))]
            g.face(tuple(g.vert(p, n, (0.5 + 0.2 * i, 0.5), C((1, 1, 1), 0.8)) for i, p in enumerate(q)), kit.m("interior"))
    kit.part("posts")
    if S >= 1:
        posts(kit, trim, fp, post_ths, wall_h, seed, lod=1)
    if 1 <= S <= 2:
        kit.part("ring_beam")
        ring_beam(kit, trim, fp, wall_h, seed, post_ths, lod=1)
    kit.part("stones")
    far_stones(kit, fp, runs, seed)
    if S == 0:
        kit.part("plot")
        far_plot(kit, trim, fp, runs, crng)
    if S < 3:
        kit.part("rafters")
        if S >= 1:
            rafter_cage(kit, trim, rf, fp, wall_h, seed, ribs, lod=1)
        return kit
    kit.part("eave")
    far_soffit(kit, trim, rf, fp, wall_h)
    l_turf = l_turf or L_TURF * 0.5 * (rf.A + rf.B) / 3.49
    edge = turf_edge(rf, seed, l_turf)
    living = roof == "living"
    kit.part("thatch")
    if roof != "living" and S >= 9:
        far_straw(kit, trim, rf, seed, rf.L - 0.02, k_tone=1.06)  # (wave 2: a whole straw roof's many overlapping rows read paler than one surface; the storehouse popped darker and oranger)
        if ribs:
            kit.part("ribs")
            ribs_radial(kit, trim, rf, 6, seed, lod=1)
    else:
        far_straw(kit, trim, rf, seed, l_turf + 0.45, lip=True)
    if S == 3:
        kit.part("rafters")
        rafter_cage(kit, trim, rf, fp, wall_h, seed, ribs, l_from=l_turf + 0.1, lod=1)
        if living:
            kit.part("sods")
            m_t = kit.m("turf")
            seg = 20
            sd = seeded(seed, "far_sods")
            reach = [sd.uniform(0.36, 0.86) for _ in range(seg)]
            vk.grid(g, 1, seg, lambda i, j: (rf.p(2 * math.pi * j / seg, edge(2 * math.pi * j / seg) + (reach[j % seg] if i else 0.0), 0.16 if i else 0.2), (0, 0, 1), (j * 0.4, i * 0.6), C((0.96, 1.0, 0.68), 0.9)), m_t)
        return kit
    if not living:
        kit.part("crown")
        far_crown(kit, trim, rf, seed, 0.2, timbers=False)
        return kit
    mound_r = rf.sz(l_turf)[0] * max(rf.A, rf.B)
    mound = Mound(rf, seed, mound_r)
    cushions(kit, rf, mound, edge, seed, draw=False)
    kit.part("crown")
    spots = crown_spots(rf, mound, edge, seed)
    for q_ in spots or [None]:
        far_crown(kit, trim, rf, seed, 0.12 if q_ is not None else 0.17, at=q_)
    kit.part("turf")
    turf(kit, rf, mound, edge, seed, spacing=0.72, lod=1)
    far_lip(kit, rf, mound, edge, seed)
    kit.part("turf_cards")
    far_flowers(kit, rf, mound, edge, cards, seed, doors)
    if cards.d and "fringe" in cards.d:
        lip_fringe(kit, rf, mound, edge, cards, seed, layers=(0,), cols=2)  # (the near mesh's first layer, coarse: a soft, broken lower edge at the switch)
    if ribs:
        kit.part("ribs")

        def rib_lift(th, l):
            q0 = rf.p0(th, l)
            return max(mound.lift(rf, edge, seed, th, l), 0.15) + (mound.dome_at(q0.x, q0.y) if l > edge(th) else 0.0)
        ribs_over(kit, trim, rf, ribs, seed, rib_lift, lod=1)
    return kit


def crown_spots(roof, mound, edge, seed):
    """A long roof has two crowns, along its long axis, on the mound's top (none for a round one)."""
    if roof.A < roof.B * 1.5:
        return []
    out = []
    for x in (-0.3 * roof.A, 0.3 * roof.A):
        th = math.atan2(0.0, x / roof.A)
        s_ = abs(x) / roof.A
        lo, hi = 0.0, roof.L
        for _ in range(14):
            m_ = (lo + hi) * 0.5
            if roof.sz(m_)[0] > s_:
                lo = m_
            else:
                hi = m_
        l = (lo + hi) * 0.5
        out.append(roof.p(th, l, max(mound.lift(roof, edge, seed, th, l), 0.15)))
    return out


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
            return q, (0, 0, 1), (q.x * 1.6, q.y * 1.6), C((0.92, 0.8, 0.64), 0.72 if i == 1 else 0.96)
        v_t = len(g.co)
        f_t = len(g.faces)
        vk.grid(g, 2, cols, trench, kit.m("earth"))
        vk.smooth_normals(g, v_t, f_t)
    heap = fp.p(t_mid + 1.0, -0.95, 0.0)
    v_h = len(g.co)
    earth_heap(kit, heap, crng, ((0, 0, 0.82, 0.68, 0.56), (0.62, 0.3, 0.6, 0.5, 0.38), (-0.54, 0.26, 0.56, 0.48, 0.34), (0.2, -0.5, 0.52, 0.42, 0.28), (1.04, -0.1, 0.38, 0.32, 0.17)))
    for k in range(14):
        a_ = crng.uniform(0, 6.28)
        r_ = crng.uniform(0.75, 1.5)
        s_ = crng.uniform(0.07, 0.16)
        vk.stone(g, heap + Vector((0.2 + math.cos(a_) * r_, math.sin(a_) * r_ * 0.8, 0.0)), (s_, s_ * 0.85, s_ * 0.7), crng, kit.m("earth"), subdiv=0, lump=0.3, half=True, flat=0.5, sink=0.02, ao_base=0.5, tint=(0.8, 0.66, 0.5))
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
