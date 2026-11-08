"""The working buildings on the round house's kit (premium buildings, the rollout's second list): granary, drying shelter, lookout tower, weaver's shed, potter's yard, well, and the yard pieces: canopy, screen, low fences, the
construction sites. Hewn timber on the trim sheet with real lashings, combed straw swaths on straight slopes and cones, stones without facets, a built far mesh for everything over 1k triangles. Same names, sizes and anchors as the
old ones in props.py, props2.py and growth.py, whose BUILDERS point here. Concept: art/inbox/buildings_r_work_buildings/. Recipe: the working notes

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\village\\kit_work.py -- [id ...]
"""
import json
import math
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import vk  # noqa: E402
from vk import C, Matrix, Vector, lerp, smoothstep  # noqa: E402
import kit_hut as kh  # noqa: E402
from kit_hut import Cards, Footprint, Roof, Straw, Trim, hewn, rope_band, seeded, swath  # noqa: E402

PAL = vk.PALETTE


class WorkKit(kh.HutKit):
    """Planks and ladders keep the tiling wood (its grain runs along v): only rope and end grain go on the trim sheet."""
    merge = ("rope", "logend")


def _kit(asset_id, far=False, ao=24):
    return WorkKit(asset_id + ("_far" if far else ""), ao if not far else 8)


# ---------------------------------------------------------------- timber

def post(kit, trim, p0, p1, r, rng, bands=(), lod=0, old=None, tint=None):
    """A hewn post or pole, its own value and strip. bands: (f along it, width) lashings."""
    g = kit.geo
    old = rng.random() < 0.3 if old is None else old
    strip = "timber_old" if old else "timber"
    k_ = rng.uniform(0.9, 1.1)
    kind = tint or (rng.choice(((1.75, 1.56, 1.28), (1.5, 1.34, 1.1))) if old else rng.choice(((1.26, 1.1, 0.9), (1.06, 0.96, 0.84))))
    tn = tuple(c_ * k_ for c_ in kind)
    if lod:
        hewn(g, kit, trim, p0, p1, r * 1.1, r, rng, sides=3, rings=1, bow=0.0, tint=tn, ao0=0.85, ao1=0.95, cap1=False, slant=0.0, strip=strip)
        return None
    if r < 0.06:
        hewn(g, kit, trim, p0, p1, r * 1.08, r, rng, sides=5, rings=1, bow=0.0, tint=tn, ao0=0.85, ao1=0.95, cap1=True, slant=0.3, strip=strip)
        return None
    grid = hewn(g, kit, trim, p0, p1, r * 1.1, r * 0.92, rng, sides=6, rings=2, tint=tn, ao0=0.8, ao1=0.95, cap1=True, slant=0.35, vary=True, strip=strip)
    L = (p1 - p0).length
    for f_, w_ in bands:
        rope_band(g, kit, p0.lerp(p1, f_), p1 - p0, r, w_, rng, trim=trim, hug=(grid, f_, L))
    return grid


def beam(kit, trim, p0, p1, r, rng, lod=0):
    """A pole lying across, its ends cut. 5 sides."""
    k_ = rng.uniform(0.85, 1.15)
    hewn(kit.geo, kit, trim, p0, p1, r, r * 0.92, rng, sides=5 if not lod else 3, rings=1, bow=0.0, tint=(1.15 * k_, 1.03 * k_, 0.88 * k_), ao0=0.85, ao1=0.85, cap0=not lod, cap1=not lod, slant=0.3 if not lod else 0.0)


def wattle_panel(kit, trim, p0, p1, z0, z1, rng, tone=1.4, ao=0.9, cols=3, both=True):
    """A woven panel between two points, both faces, a belly in its plan, on the trim sheet's wattle strip. 2 x cols x 2 tris."""
    g = kit.geo
    m = kit.m(trim.slot("wattle"))
    along = (p1 - p0)
    L = along.length
    out = along.cross(Vector((0, 0, 1))).normalized()
    u_ = rng.uniform(0, 5)
    for sgn in ((1, -1) if both else (1,)):
        def fn(i, j, sgn=sgn):
            f = j / cols
            q = p0.lerp(p1, f) + out * (sgn * 0.012 + 0.02 * math.sin(math.pi * f)) + Vector((0, 0, z1 if i else z0))
            return q, out * sgn, trim.uv("wattle", u_ + f * L * sgn, 0.02 + 0.96 * min((z1 - z0) / 0.72, 1.0) * i), C((tone, tone * 0.96, tone * 0.88), lerp(ao * 0.7, ao, float(i)))
        v0 = len(g.faces)
        vk.grid(g, 1, cols, fn, m)
        if sgn < 0:
            pass
        # (grid winds by its own rule: make every face agree with its normal)
        for fi in range(v0, len(g.faces)):
            f = g.faces[fi]
            a, b, c = g.co[f[0]], g.co[f[1]], g.co[f[2]]
            if (b - a).cross(c - a).dot(g.no[f[0]]) < 0:
                g.faces[fi] = tuple(reversed(f))


def wisps(kit, cards, rng, centre, radius, n, avoid=None):
    """Small dark tufts of fine grass round a building's feet: two cards each, no bright flowers or fern stickers."""
    g = kit.geo
    for k in range(n):
        a = rng.uniform(0, 2 * math.pi)
        r = radius * math.sqrt(rng.uniform(0.6, 1.0))
        p = centre + Vector((math.cos(a) * r, math.sin(a) * r, -0.05))
        if avoid and avoid(p):
            continue
        slot, rect, asp = cards.pick("wisp", rng)
        w = rng.uniform(0.2, 0.36)
        a0 = rng.uniform(0, 6.28)
        for c2 in range(2):
            o = Vector((math.cos(a0 + c2 * math.pi), math.sin(a0 + c2 * math.pi), 0))
            side = Vector((0, 0, 1)).cross(o)
            kh.card(g, kit, p + o * (w * 0.14), (Vector((0, 0, 1)) + o * 0.42).normalized(), side, w * min(asp, 1.2), w, slot, rect, nrm=Vector((0.15, 0.1, 1)).normalized(), ao0=0.36, ao1=0.74, bend=0.18, flutter=0.3, shade=rng.uniform(0.15, 0.35))


# ---------------------------------------------------------------- straw on straight slopes

class Slope:
    """A straight roof panel with the interface of kit_hut.Roof: (th, l) are metres along the eave and up the slope, so kit_hut.swath() lays on it as on a round roof. a, b: the eave; d, c: its top."""

    def __init__(self, a, b, c, d, seed, sag=0.09, bay=0.0, bay_d=0.0):
        if (b - a).cross(d - a).z < 0:
            a, b, c, d = b, a, d, c
        self.a, self.b, self.c, self.d = a, b, c, d
        self.W, self.H = (b - a).length, (d - a).length
        self.L = self.H
        self.seed = (seed * 7.13) % 50.0
        self.eu = (b - a).normalized()
        self.up = (d - a).normalized()
        self.nrm = (b - a).cross(d - a).normalized()
        self.sag_ = sag
        # (w2b) the straw sags between the rafters: bays across the panel, a rafter at each edge, so from above a roof reads as
        # bundles laid over poles, lit and shaded bay by bay, not a board. Normals follow the surface (n()).
        self.bays = max(2, int(round(self.W / bay))) if bay > 0.0 else 0
        self.bay = self.W / self.bays if self.bays else 0.0
        self.bay_d = bay_d if self.bays else 0.0
        self.fp = self

    def dip(self, th, l):
        if not self.bay_d:
            return 0.0
        f = (th / self.bay) % 1.0
        h = min(max(l / self.H, 0.0), 1.0)
        return self.bay_d * math.sin(math.pi * f) ** 1.5 * (0.45 + 0.55 * math.sin(math.pi * h))

    def local(self, q):
        """(th, l) of a point near the panel."""
        r = q - self.a
        return r.dot(self.eu), r.dot(self.up)

    def t(self, th):
        return self.eu

    def sz(self, l):
        return 1.0, l

    def speed(self, th, l):
        return 1.0

    def eyebrow(self, th):
        return 0.0

    def n(self, th, l):
        if not self.bay_d:
            return self.nrm
        e = 0.03
        n_ = (self.p0(th + e, l) - self.p0(th - e, l)).cross(self.p0(th, l + e) - self.p0(th, l - e)).normalized()
        return n_ if n_.dot(self.nrm) > 0.0 else -n_

    def p0(self, th, l):
        f, h = th / self.W, l / self.H
        q0 = self.a.lerp(self.b, f)
        q = q0 + (self.d.lerp(self.c, f) - q0) * h
        cl_h, cl_f = min(max(h, 0.0), 1.0), min(max(f, 0.0), 1.0)
        return q - self.nrm * (self.sag_ * math.sin(math.pi * cl_h) * (0.6 + 0.4 * math.sin(math.pi * cl_f)) + self.dip(th, l))

    def p(self, th, l, lift=0.0):
        return self.p0(th, l) + self.nrm * lift


SLOPE_AO = 0.84


def straw_slope(kit, trim, straw, a, b, c, d, seed, lod=0, old=0.42):
    """A straight straw roof panel in fat courses, as in art/inbox/buildings_r_work_buildings: the body steps out at every course's butt, so the sun draws a line under it, and each course's swaths lie on its own tilted plane, their tips past the butt,
    their tops tucked under the course above. 4 tris a swath; about 8 tris a metre of body. lod: the stepped body with a ragged hem, nothing else."""
    g = kit.geo
    roof = Slope(a, b, c, d, seed, bay=0.72, bay_d=0.08)
    W, H = roof.W, roof.H
    rng = seeded(seed, "slope%d" % int(a.y * 100))
    m = kit.m(trim.slot("thatch"))
    m_body = kit.m("hut_straw")
    ra, rb, rc, rd = kh.far_straw_rect(straw, rng)
    kit.part("thatch")
    n_c = max(2, int(round(H / 0.6)))
    C_ = H / n_c
    STEP = 0.08  # (wave 2, from 0.11: the courses still read as shingle steps from a low eye. 0.17 threw a hard shadow line under every course: the roofs read as shingle bands)
    up = (roof.d - roof.a).normalized()

    class Course:
        """Slope's interface for one course: its plane stands STEP off the roof at its butt, nothing at its top."""
        fp = roof.fp
        L = H

        def __init__(self, k):
            self.k = k

        def sz(self, l):
            return 1.0, l

        def speed(self, th, l):
            return 1.0

        def eyebrow(self, th):
            return 0.0

        def n(self, th, l):
            return (roof.n(th, l) + up * (STEP / C_)).normalized()

        def p(self, th, l, lift=0.0):
            return roof.p0(th, l) + roof.nrm * (lift + STEP * (1.0 - (l - self.k * C_) / C_))

    # the body
    cols = roof.bays * (4 if not lod else 2)  # (w2b: vertices on the rafters and in the bays, so the sag shows)
    prof = []
    for k in range(n_c):
        prof.append((k * C_ - (0.2 if k == 0 else 0.0), STEP - 0.05 + (0.2 * STEP / C_ if k == 0 else 0.0), True))
        prof.append(((k + 1) * C_, -0.05, False))
    rag = [[rng.uniform(-0.07, 0.07) for _ in range(cols + 1)] for _ in range(n_c)]
    v0 = len(g.co)
    f0 = len(g.faces)

    def fn(i, j):
        l, lf, butt = prof[i]
        ck = i // 2
        if butt and lod and ck == 0:
            l += rag[ck][j]
        q = roof.p0(j / cols * W, l) + roof.nrm * (lf + (0.04 if lod else 0.0))
        # (the near cards' own material, the opaque middle of a swath: see kit_hut.far_straw. Wave 2: the near body too, so where the swaths part there's the same straw, not the trim
        # sheet's darker bundles: every gap read as a dark gash across the roof)
        patch = vk.fbm((j / cols * W * 0.8, l * 0.4, 1.0), 1.0, roof.seed + 11, 2)
        return q, (0, 0, 1), (ra if j % 2 == 0 else rc, rb if i % 2 == 0 else rd), (0.0, min(max(0.42 - 0.75 * patch, 0.05), 0.95), 0.92 if butt else (0.56 if lod else 0.72), 0.0)
    vk.grid(g, len(prof) - 1, cols, fn, m_body)
    f_test = g.faces[f0]
    p0_, p1_, p2_ = g.co[f_test[0]], g.co[f_test[1]], g.co[f_test[2]]
    if (p1_ - p0_).cross(p2_ - p0_).dot(roof.nrm) < 0:
        for fi in range(f0, len(g.faces)):
            g.faces[fi] = tuple(reversed(g.faces[fi]))
    for vi in range(v0, len(g.co)):
        g.no[vi] = roof.n(*roof.local(g.co[vi]))
    # the underside, dark, a little under the body
    ids = [g.vert(roof.p(th_, l_, -0.09), -roof.nrm, trim.uv("thatch", th_, 0.3 + 0.2 * (l_ > 0)), C((0.52, 0.44, 0.32), 0.45)) for th_, l_ in ((0.0, 0.0), (W, 0.0), (W, H), (0.0, H))]
    g.face(tuple(reversed(ids)), m)
    # (wave 2) and its top, facing up, hidden under the body: the body is straw cards' material now, which casts no shadow, and a face turned from the sun casts none either
    g.face(tuple(g.vert(g.co[i], roof.nrm, g.uv[i], C((1.0, 0.9, 0.7), 0.8)) for i in ids), m)  # (straw-coloured: where the cards' alpha opens, it shows; dark, it read as holes in the roof)
    if lod:
        return roof
    # (wave 2) the eave's thickness: the butt ends of the first course, a band facing out and down from the body's edge to the underside, on the strip's ragged tips. The concept's eaves are
    # a hand thick; ours were a sheet's edge with a gap under it
    cols_b = max(4, int(W / 0.35))
    out_n = (-up * 0.75 - roof.nrm * 0.65).normalized()
    top_lf = STEP - 0.05 + 0.2 * STEP / C_
    rows_b = []
    for i, (l_, lf_, acr, ao_) in enumerate(((-0.2, top_lf - 0.01, 0.34, 0.85), (-0.24, -0.13, 0.02, 0.6))):
        rows_b.append([g.vert(roof.p0(j / cols_b * W, l_ + (rng.uniform(-0.05, 0.03) if i else 0.0)) + roof.nrm * lf_, out_n, trim.uv("thatch", j / cols_b * W * 1.1, acr), C((1.02, 0.94, 0.8), ao_)) for j in range(cols_b + 1)])
    for j in range(cols_b):
        q = (rows_b[0][j], rows_b[0][j + 1], rows_b[1][j + 1], rows_b[1][j])
        fn_ = (g.co[q[1]] - g.co[q[0]]).cross(g.co[q[3]] - g.co[q[0]])
        g.face(q if fn_.dot(out_n) >= 0 else q[::-1], m)
    # (wave 2) each upper course's butt: a ragged riser of butt ends on the trim, from the course's lifted foot down to the body under it, wandering along the course. It casts the course's shadow
    # (the straw cards and body cast none), so a roof reads as laid courses of bundles from above instead of a smooth board
    for k in range(1, n_c):
        rows_r = []
        wob = [0.09 * math.sin(j * 0.9 + k * 2.3) + rng.uniform(-0.06, 0.06) for j in range(cols_b + 1)]
        for i, (dl, lf_, acr, ao_) in enumerate(((0.0, STEP - 0.05, 0.3, 0.8), (-0.04, -0.06, 0.04, 0.5))):
            rows_r.append([g.vert(roof.p0(j / cols_b * W, k * C_ + dl + wob[j]) + roof.nrm * lf_, out_n, trim.uv("thatch", j / cols_b * W * 1.1 + k, acr), C((1.02, 0.94, 0.8), ao_)) for j in range(cols_b + 1)])
        for j in range(cols_b):
            q = (rows_r[0][j], rows_r[0][j + 1], rows_r[1][j + 1], rows_r[1][j])
            fn_ = (g.co[q[1]] - g.co[q[0]]).cross(g.co[q[3]] - g.co[q[0]])
            g.face(q if fn_.dot(out_n) >= 0 else q[::-1], m)
    # (w2b) bundles, in geometry: a row of fat bound bundle ends along the eave (a thick, ragged, lumpy edge: what reads as
    # straw from above), and a few bundles lying proud on the courses. They cast shadows; the cards don't.
    rb = seeded(seed, "bundles%d" % int(a.y * 100))
    m_t = kit.m(trim.slot("thatch"))

    def bundle(th_c, l0, l1, r_, lift0, lift1, tint):
        pts = [roof.p(th_c, l0, lift0), roof.p(th_c, lerp(l0, l1, 0.45), lerp(lift0, lift1, 0.3) + r_ * 0.25), roof.p(th_c, l1, lift1)]
        vk.vc.tube(g, pts, [r_ * 0.86, r_, r_ * 0.55], 5, m_t, lambda i, t: C(tint, lerp(0.95, 0.7, t)), uv_scale_v=1.0, u_tiles=0.25)
        # the straws run along the bundle: the strip's grain (across it) along the tube, its length around it
        # (_tube_to_trim's way, grain around, drew dark rings: a row of bread rolls)
        s0 = len(g.co) - 3 * 6
        u0 = rb.uniform(0.0, 3.0)
        for i in range(3):
            for s in range(6):
                g.uv[s0 + i * 6 + s] = trim.uv("thatch", u0 + s / 5 * 6.3 * r_, lerp(0.92, 0.2, i / 2))
        # the butt end, capped (an open tube showed its inside)
        cap = tuple(s0 + s for s in range(5))
        fn_ = (g.co[cap[1]] - g.co[cap[0]]).cross(g.co[cap[2]] - g.co[cap[0]])
        g.face(cap if fn_.dot(pts[0] - pts[1]) >= 0 else cap[::-1], m_t)

    th_b = rb.uniform(0.0, 0.08)
    while th_b < W - 0.08:
        w_b = rb.uniform(0.22, 0.32)
        r_b = w_b * 0.5 * rb.uniform(0.82, 0.98)
        tc = min(th_b + w_b * 0.5, W - 0.07)
        # (over the hem's cards, their top ends going under the first course's swaths: under the cards they didn't show from above)
        bundle(tc, -0.3 + rb.uniform(-0.07, 0.05), 0.3 + rb.uniform(-0.12, 0.14), r_b, 0.08 + r_b * rb.uniform(0.45, 0.75), 0.0, (1.0, rb.uniform(0.88, 0.95), rb.uniform(0.66, 0.74)))
        th_b += w_b * rb.uniform(0.7, 0.95)
    # (tried: two or three bundles lying proud on each course. Between the swath cards they read as scattered sausages on a board.)
    kit.part("straw")
    sm = kit.m("hut_straw")
    specs = []
    for k in range(n_c):
        crs = Course(k)
        butt = k * C_
        if k == 0:
            specs.append((crs, butt - 0.3, butt + 0.5, (0.09, 0.09), 0.5, 0.07, 0.5))
            specs.append((crs, butt - 0.4, butt + 0.3, (0.0, 0.02), 0.45, 0.12, 0.65))  # (wave 2: a second, lower layer of loose ends under the hem: a thick ragged eave)
        specs.append((crs, butt - 0.14, butt + C_ + 0.3, (0.05, 0.09), 0.86, 0.0, old))
        specs.append((crs, butt + C_ * 0.42, butt + C_ + 0.26, (0.03, 0.06), 0.92, 0.0, old))
        specs.append((crs, butt + C_ * 0.16, butt + C_ * 0.9, (0.07, 0.1), 0.9, 0.0, old))  # (wave 2: a third row across the middle, where the first two parted)
    for ri, (crs, tip0, top0, lifts, ao_top, droop, old_) in enumerate(specs):
        w = rng.uniform(0.52, 0.82)
        th = w * 0.5 - 0.1 + rng.uniform(-0.03, 0.03)
        last = False
        while True:
            patch = vk.fbm((th * 0.8, tip0 * 0.4, 1.0), 1.0, roof.seed + 11, 2)
            # (the butts wander: a slow swell along the course and a looser hand, so no ruled line runs across the roof)
            tip = tip0 + 0.09 * math.sin(th * 1.9 + crs.k * 2.3 + ri) + rng.uniform(-0.11, 0.11)
            top = min(max(top0 + rng.uniform(-0.07, 0.07), tip + 0.42), H + 0.02)
            shade = min(max(0.42 - 0.75 * patch + rng.uniform(-0.05, 0.05), 0.05), 0.95)
            # (wave 2 tried each swath its own AO value (0.74-1.0) and rounder normals (curve 0.7-1.1) against the flat-board look from above: at dusk both drew a patchwork of card
            # rectangles, so neither is used)
            v_s = len(g.co)
            swath(g, sm, crs, th, top, tip, w, straw.pick(rng, min(1.0, old_ + 0.5 * max(patch, 0.0))), lifts, shade, ao_top, drift=rng.gauss(0, 0.02), droop=droop)
            # (one value for the whole roof, a little darker: facing the sky, a straight slope read paler than the homes' steeper skirts)
            for vi in range(v_s, len(g.co)):
                r_, g_, b_, a_ = g.col[vi]
                g.col[vi] = (r_, g_, b_ * SLOPE_AO, a_)
            if last:
                break
            th += 0.36 * rng.uniform(0.75, 1.25)
            w = rng.uniform(0.52, 0.82)
            if th + w * 0.5 >= W + 0.1:
                th = W + 0.1 - w * 0.5 + rng.uniform(-0.03, 0.03)
                last = True
    # the rakes: straw folded over the panel's two free edges, a thick soft roll with its own loose ends, so the roof isn't a flat sheet from the side
    kit.part("thatch")
    for th_e, out in ((0.0, -1.0), (W, 1.0)):
        pts = [roof.p(th_e, lerp(-0.12, H, k / 6), 0.14 + 0.02 * math.sin(k * 2.1 + th_e)) + roof.eu * (out * rng.uniform(-0.01, 0.03)) for k in range(7)]
        vk.vc.tube(g, pts, [rng.uniform(0.09, 0.12) for _ in pts], 5, kit.m(trim.slot("thatch")), lambda i, t: C((1.0, 0.88, 0.66), 0.92), uv_scale_v=1.0, u_tiles=0.25)
        kh._tube_to_trim(g, trim, 7, 5, rng, "thatch", 0.8)
    kit.part("straw")
    for th_e, out in ((0.0, -1.0), (W, 1.0)):
        l = -0.1
        while l < H - 0.2:
            u0, v0_, u1, v1 = straw.pick(rng, 0.25)
            q0 = roof.p(th_e - out * 0.07, l + rng.uniform(-0.04, 0.04), 0.2)
            q1 = roof.p(th_e + out * 0.05, l + 0.06, 0.24)
            # (wave 2: narrower, closer, each its own reach and droop: at 0.26-0.38 m every 0.3-0.42 m they lined up as a herringbone of big chevrons from the side)
            q2 = q1 + roof.eu * (out * rng.uniform(0.04, 0.16)) - roof.nrm * rng.uniform(0.12, 0.3) + up * rng.uniform(-0.06, 0.06)
            w = rng.uniform(0.16, 0.26)
            shade = rng.uniform(0.35, 0.6)
            ids = []
            for f, q in ((0.0, q0), (0.5, q1), (1.0, q2)):
                nn = (roof.nrm + roof.eu * (out * f * 0.8)).normalized()
                ids.append([g.vert(q + up * (e * w * 0.5), (nn + up * (e * 0.4)).normalized(), (lerp(u0, u1, e * 0.5 + 0.5), lerp(v1, v0_, 0.15 + 0.85 * f)), (0.2 * f, shade, lerp(0.8, 1.0, f), 0.2 * f)) for e in (-1, 1)])
            for k in range(2):
                g.face((ids[k][0], ids[k + 1][0], ids[k + 1][1], ids[k][1]), sm)
            l += rng.uniform(0.16, 0.26)
    return roof


def ridge_roll(kit, trim, p0, p1, rng, r=0.1, lod=0):
    """The ridge: a fat roll of straw on the thatch strip, tied down."""
    g = kit.geo
    n = 9 if not lod else 3
    sides = 6 if not lod else 4
    pts = [p0.lerp(p1, k / (n - 1)) + Vector((0, 0, 0.02 * math.sin(k * 1.7))) for k in range(n)]
    kit.part("thatch")
    tn = tuple(x for x in kh.FAR_STRAW) if lod else (1.04, 0.92, 0.7)
    vk.vc.tube(g, pts, [r * rng.uniform(0.84, 1.1) for _ in pts], sides, kit.m(trim.slot("thatch")), lambda i, t: C(tn, 0.95), uv_scale_v=1.0, u_tiles=0.25)
    kh._tube_to_trim(g, trim, n, sides, rng, "thatch", 0.8)
    if lod:
        return
    kit.part("crown")
    L = (p1 - p0).length
    d = (p1 - p0).normalized()
    f = 0.1
    while f < 0.95:
        rope_band(g, kit, p0.lerp(p1, f), d, r + 0.004, rng.uniform(0.05, 0.08), rng, sides=7, trim=trim, tail=False)
        f += rng.uniform(0.7, 1.05) / L


def ridge_pole(kit, trim, p0, p1, rng, slope_dirs, r=0.06, lod=0):
    """A hewn pole along the ridge, and a pair of crossed timbers at each end, their tops past the ridge. slope_dirs: unit vectors down the two slopes at the ridge. Rope at the crossings and along the pole."""
    g = kit.geo
    kit.part("crown")
    z_up = Vector((0, 0, r * 1.6))
    d = (p1 - p0).normalized()
    hewn(g, kit, trim, p0 - d * 0.1 + z_up, p1 + d * 0.1 + z_up, r, r * 0.9, rng, sides=5 if not lod else 3, rings=2 if not lod else 1, bow=0.01, tint=(1.18, 1.04, 0.86), cap0=not lod, cap1=not lod, slant=0.3 if not lod else 0.0)
    for end in (p0, p1):
        for k, sd in enumerate(slope_dirs):
            foot = end + sd * rng.uniform(0.62, 0.8) - Vector((0, 0, 0.02))
            top = end - sd * rng.uniform(0.3, 0.42) + Vector((0, 0, 0.1)) + d * (0.035 if k else -0.035)
            hewn(g, kit, trim, foot, top, r * 1.05, r * 0.85, rng, sides=5 if not lod else 3, rings=1, bow=0.0, tint=(1.22, 1.06, 0.86), cap0=False, cap1=not lod, slant=0.45 if not lod else 0.0)
        if not lod:
            vk.rope(g, end + z_up - d * 0.09, end + z_up + d * 0.09, r * 1.45, kit.m("rope"), segs=1, sides=6, col=C((0.82, 0.74, 0.58), 0.92))
    if lod:
        return
    L = (p1 - p0).length
    f = 0.16
    while f < 0.92:
        rope_band(g, kit, p0.lerp(p1, f) + z_up, d, r + 0.004, rng.uniform(0.06, 0.09), rng, sides=7, trim=trim, tail=False)
        f += rng.uniform(0.8, 1.15) / L


def panel_cell(i):
    """A cell of the worn panel sheet (hut_panels.json): (u0, v0, u1, v1), v0 at the panel's foot."""
    with open(os.path.join(HERE, "hut_panels.json")) as f:
        return json.load(f)["panels"][i]


def gable(kit, x, y_half, y0, z0, z1, cell=6):
    """A plastered triangle under a gable, the worn paint's spiral in its middle, both faces. 2 tris."""
    g = kit.geo
    m = kit.m("daub_panels")
    kit.part("gable")
    c0, c1, c2, c3 = panel_cell(cell)
    pts = [(Vector((x, y0 - y_half, z0)), 0.0, 0.0), (Vector((x, y0 + y_half, z0)), 1.0, 0.0), (Vector((x, y0, z1)), 0.5, 1.0)]
    for sgn in (1, -1):
        ids = [g.vert(q + Vector((sgn * 0.012, 0, 0)), Vector((sgn, 0, 0)), (lerp(c0, c2, u), lerp(c1, c3, 0.3 + 0.4 * h)), C((1, 0.98, 0.92), 0.72 + 0.2 * h)) for q, u, h in pts]
        g.face(tuple(ids) if sgn > 0 else tuple(reversed(ids)), m)


def kiln_body(kit, kc, prof, lod=0):
    """The kiln's dome in worn plaster with a painted spiral each way round (the panel sheet, mirrored at each quarter so there's no seam), blackened by its smoke from the flue down. 4 wedges."""
    g = kit.geo
    m = kit.m("daub_panels")
    c0, c1, c2, c3 = panel_cell(1)  # (wave 2: the worn spiral again, as the concept, now under real soot; wave 1's calm cell left a plain mud dome)
    wedges = 4
    cols = 5 if not lod else 2
    n = wedges * cols
    rows = len(prof) - 1
    v0 = len(g.co)
    f0 = len(g.faces)

    def fn(i, j):
        a = math.pi / 2 + 2 * math.pi * j / n
        r, z = prof[i]
        r += 0.05 * vk.n3((math.cos(a) * 2.0, math.sin(a) * 2.0, z * 2.0), 1.2, 2.0)
        w_, f_ = (j % n) // cols, (j % cols) / cols
        if j == n:
            w_, f_ = wedges - 1, 1.0
        u = f_ if w_ % 2 == 0 else 1.0 - f_
        t = i / rows
        # (wave 2: it read as a clean tan sack. Soot from the flue down in runs, heavy at the top, and round the mouth (it faces +y), where the fire licks out)
        soot = smoothstep(0.12 + 0.16 * math.sin(a * 3.0 + 1.0), 0.62, t)  # (the visible dome is t < 0.7: the last ring hides under the flue)
        d_m = abs(math.atan2(math.sin(a - math.pi / 2), math.cos(a - math.pi / 2)))
        soot = max(soot, smoothstep(0.75, 0.15, d_m) * smoothstep(0.75, 0.25, t) * 0.8)
        k_ = lerp(1.0, 0.035, soot)  # (the ramp has to start low: the old one only reached the ring hidden under the flue, so the dome looked clean)
        return kc + Vector((math.cos(a) * r, math.sin(a) * r, z)), (0, 0, 1), (lerp(c0, c2, u), lerp(c1, c3, min(max((z + 0.1) / 1.25, 0.0), 1.0))), C((k_, k_ * 0.98, k_ * 0.92), lerp(0.62, 1.0, t))
    idx = vk.grid(g, rows, n, fn, m)
    vk.smooth_normals(g, v0, f0)
    for row in idx:
        nn = (g.no[row[0]] + g.no[row[-1]]).normalized()
        g.no[row[0]] = nn
        g.no[row[-1]] = nn


class ConeRoof(Roof):
    """A straight cone with a little bell at the eave, for small round roofs."""
    PROFILE = [(0.985, -0.1), (0.92, 0.08), (0.78, 0.42), (0.6, 0.86), (0.42, 1.28), (0.24, 1.64), (0.1, 1.9), (0.0, 2.05)]


def cone(kit, trim, straw, z, r, h, overhang, seed, lod=0, rope_l=0.55):
    """A round straw cone on a wall of radius r at height z, with its tied sheaf and one straw rope high up. h: the height of the bell's profile. Returns the roof."""
    fp = Footprint(r, r)
    rf = ConeRoof(fp, z, h, overhang, seed)
    if lod:
        kit.part("eave")
        kh.far_soffit(kit, trim, rf, fp, z)
        kit.part("thatch")
        kh.far_straw(kit, trim, rf, seed, rf.L - 0.02, seg=max(14, int(2 * math.pi * rf.A / 0.55)))
        kit.part("crown")
        kh.far_crown(kit, trim, rf, seed, 0.18, timbers=False)
        return rf
    kit.part("eave")
    kh.eave_under(kit, trim, rf, fp, z, overhang, seed)
    kit.part("thatch")
    kh.thatch_skin(kit, trim, rf, [0.0], rf.L - 0.02, seg=max(18, int(2 * math.pi * rf.A / 0.5)))
    kit.part("straw")
    kh.thatch_rows(kit, rf, straw, seed, [0.0], rf.L - 0.42)
    kh.sheaf_crown(kit, trim, straw, rf, seed)
    kit.part("crown")
    kh.ligger(kit, trim, rf, rf.L - rope_l, seed, r=0.04)
    return rf


# ---------------------------------------------------------------- the buildings

def woven_drum(kit, trim, prof, n, rng, lod=0):
    """A round woven body from a profile of (radius, z): bands of the wattle strip, each its height, the joints under rope."""
    g = kit.geo
    z_all = prof[0][1], prof[-1][1]

    def r_at(z):
        for k in range(len(prof) - 1):
            if z <= prof[k + 1][1]:
                return lerp(prof[k][0], prof[k + 1][0], (z - prof[k][1]) / max(prof[k + 1][1] - prof[k][1], 1e-5))
        return prof[-1][0]
    n_b = max(1, int(math.ceil((z_all[1] - z_all[0]) / 0.72)))
    m = kit.m(trim.slot("wattle"))
    joints = []
    for b in range(n_b):
        z0, z1 = lerp(z_all[0], z_all[1], b / n_b), lerp(z_all[0], z_all[1], (b + 1) / n_b)
        joints.append(z1)
        rows = 2 if not lod else 1
        u_ = rng.uniform(0, 5)
        v0 = len(g.co)
        f0 = len(g.faces)

        def fn(i, j, z0=z0, z1=z1, u_=u_):
            z = lerp(z0, z1, i / rows)
            a = 2 * math.pi * j / n
            R = r_at(z)
            return Vector((math.cos(a) * R, math.sin(a) * R, z)), (0, 0, 1), trim.uv("wattle", u_ + a * 0.95, 0.02 + 0.96 * i / rows), C((1.95, 1.84, 1.52), lerp(0.8, 0.98, smoothstep(z_all[0], z_all[0] + 0.5, z)))  # (wave 2: from 1.62, 1.54, 1.38: dark red; the concept's wicker is pale gold)
        idx = vk.grid(g, rows, n, fn, m)
        vk.smooth_normals(g, v0, f0)
        for row in idx:
            nn = (g.no[row[0]] + g.no[row[-1]]).normalized()
            g.no[row[0]] = nn
            g.no[row[-1]] = nn
    return joints[:-1], r_at


def granary(far=False):
    """A woven grain store with a belly on four hewn stilts with staddle stones, a straw cone with a tied sheaf, a ladder to its hatch."""
    rng = random.Random(101)
    kit = _kit("granary", far)
    g = kit.geo
    trim = Trim()
    straw = Straw()
    for x in (-0.72, 0.72):
        for y in (-0.72, 0.72):
            kit.part("posts")
            post(kit, trim, Vector((x, y, -0.35)), Vector((x, y, 0.98)), 0.115, rng, bands=((0.76, 0.1),) if rng.random() < 0.5 else (), lod=far)
            kit.part("stones")
            vk.lathe(g, [(0.0, 0.96), (0.3, 0.96), (0.34, 1.02), (0.29, 1.07), (0.0, 1.09)], 12 if not far else 6, kit.m("fieldstone"), lambda i, t, a: C((0.92, 0.88, 0.8), lerp(0.6, 1.0, t)), center=Vector((x, y, 0)))
            if not far:
                kh.rock(g, kit, Vector((x, y, 0.0)), (0.44, 0.4, 0.14), rng, sink=0.3, sides=7, jag=(0.9, 1.1))
    kit.part("floor")
    if far:
        vk.plank(g, kit, Vector((0, 0, 1.13)), (2.05, 1.9, 0.08), tint=(0.92, 0.84, 0.74), ao=0.85)
    else:
        for k in range(6):
            y = -0.95 + (k + 0.5) * 1.9 / 6
            vk.plank(g, kit, Vector((rng.uniform(-0.03, 0.03), y, 1.13 + rng.uniform(-0.005, 0.005))), (2.05 + rng.uniform(-0.08, 0.04), 0.3, 0.08), tint=tuple(c_ * rng.uniform(0.88, 1.08) for c_ in (0.92, 0.84, 0.74)), ao=0.85)
    kit.part("wall")
    # (wave 2: a real belly, as the concept's basket: it was a straight drum)
    prof = [(0.8, 1.15), (0.98, 1.38), (1.1, 1.8), (1.07, 2.3), (0.94, 2.72), (0.86, 2.86)]
    joints, r_at = woven_drum(kit, trim, prof, 18 if not far else 10, rng, far)
    if not far:
        kit.part("crown")
        for z in joints + [1.4]:
            rope_band(g, kit, Vector((0, 0, z)), Vector((0, 0, 1)), r_at(z) + 0.004, rng.uniform(0.09, 0.13), rng, sides=16, trim=trim, tail=True)
        kit.part("door")
        # the hatch: three planks of carved wood (the carved slot's relief reads as the concept's carved leaf door), on the belly's curve, battens and a peg
        y_h = r_at(1.85) + 0.02
        for k, x in enumerate((-0.2, 0.0, 0.2)):
            vk.plank(g, kit, Vector((x, y_h - 0.02 * abs(x) * 4, 1.85 + rng.uniform(-0.01, 0.01))), (0.2, 0.07, 0.62), mat="carved", tint=tuple(c_ * rng.uniform(0.92, 1.06) for c_ in (1.0, 0.92, 0.8)), ao=0.85)
        beam(kit, trim, Vector((-0.34, y_h + 0.05, 2.0)), Vector((0.34, y_h + 0.05, 2.02)), 0.022, rng)
        beam(kit, trim, Vector((-0.34, y_h + 0.05, 1.68)), Vector((0.34, y_h + 0.05, 1.66)), 0.022, rng)
    cone(kit, trim, straw, 2.86, 0.9, 1.22, 0.3, 101, far, rope_l=0.42)  # (wave 2: up 0.3 m, so the woven belly shows under it as in the concept)
    if far:
        kit.meta = {"far": True}
        return kit
    kit.part("clutter")
    vk.ladder(g, kit, Vector((0.38, 1.9, 0.0)), Vector((0.38, 1.02, 1.2)), rng, width=0.46)
    for k, p in enumerate([Vector((-1.15, 1.25, 0)), Vector((-1.45, 0.95, 0)), Vector((1.2, -1.15, 0))]):
        vk.sack(g, kit, p, rng, height=rng.uniform(0.45, 0.58), radius=rng.uniform(0.19, 0.24))
    vk.basket(g, kit, Vector((1.3, 1.1, 0)), rng, radius=0.26, height=0.3, filled=("clay", (1.25, 0.95, 0.4)))
    wisps(kit, Cards(), rng, Vector((0, 0, 0)), 1.6, 12)
    kit.meta = {"radius": 1.6, "footprint": 1.5, "height": 4.2}
    return kit


def drying_shelter(far=False):
    """An open-sided straw gable on six hewn poles lashed at their tops; herbs, maize and cloth hang from its rafters."""
    rng = random.Random(111)
    kit = _kit("drying_shelter", far)
    g = kit.geo
    trim = Trim()
    straw = Straw()
    xs = (-1.55, 0.0, 1.55)
    kit.part("posts")
    for x in xs:
        for y in (-1.0, 1.0):
            post(kit, trim, Vector((x + rng.uniform(-0.04, 0.04), y, -0.35)), Vector((x, y, 2.3)), 0.085, rng, bands=((0.93, 0.11),), lod=far)
    for y in (-1.0, 1.0):
        beam(kit, trim, Vector((-1.85, y, 2.25)), Vector((1.85, y, 2.25)), 0.07, rng, far)
    for x in xs:
        for y in (-1.05, 1.05):
            beam(kit, trim, Vector((x, y, 2.3)), Vector((x, 0.0, 2.95)), 0.05, rng, far)
    for sgn in (1, -1):
        straw_slope(kit, trim, straw, Vector((-2.05, sgn * 1.45, 2.08)), Vector((2.05, sgn * 1.45, 2.08)), Vector((2.05, 0.02 * sgn, 3.06)), Vector((-2.05, 0.02 * sgn, 3.06)), 111 + sgn, far)
    ridge_roll(kit, trim, Vector((-2.08, 0, 3.08)), Vector((2.08, 0, 3.08)), rng, 0.15, far)
    ridge_pole(kit, trim, Vector((-2.02, 0, 3.17)), Vector((2.02, 0, 3.17)), rng, (Vector((0, 0.82, -0.57)), Vector((0, -0.82, -0.57))), 0.06, far)
    for x in (-1.82, 1.82):
        gable(kit, x, 0.96, 0.0, 2.25, 2.86)  # (wave 2: below the sagging slope)
    if far:
        kit.meta = {"far": True}
        return kit
    kit.part("clutter")
    for y in (-0.45, 0.45):
        beam(kit, trim, Vector((-1.8, y, 2.15)), Vector((1.8, y, 2.15)), 0.035, rng)
    # (wave 2: the bundles hang in four rows, the outer two from the eave beams, longer, so they show under the eave from the game camera; in the middle they were under the roof, seen by nobody)
    for k in range(30):
        row = k % 4
        y = (-1.3, -0.45, 0.45, 1.3)[row]
        z = 2.06 if row in (0, 3) else 2.12  # (the outer rows tied to the eave's underside, just inside its edge)
        x = -1.65 + (k // 4 + rng.uniform(0.15, 0.85)) * 3.3 / 8
        if k % 7 == 3:
            hp = Vector((x, y, z))
            vk.rope(g, hp, hp - Vector((0, 0, 0.18)), 0.008, kit.m("rope"), segs=1)
            for c in range(4):
                a = c * math.pi / 2 + rng.uniform(-0.3, 0.3)
                d = Vector((math.cos(a), math.sin(a), 0))
                top = hp - Vector((0, 0, 0.18)) + d * 0.03
                vk.cylinder(g, top, top + d * 0.08 - Vector((0, 0, 0.28)), 0.04, 0.025, 6, kit.m("clay"), col=C((1.45, 1.05, 0.35), 0.95), cap1=True)
        else:
            vk.hang_bundle(g, kit, Vector((x, y, z)), rng, cell=[0, 1, 2, 3, 1, 0][k % 6], length=rng.uniform(0.5, 0.78) if row in (0, 3) else rng.uniform(0.42, 0.6))
    for x, cell in ((-0.8, 1), (0.9, 3)):
        vk.cloth(g, Vector((x, 0.0, 2.1)), Vector((1, 0, 0)), Vector((0, 0, -1)), 0.55, 1.1, kit.m("cloth"), rng, cols=3, rows=5, fold=0.03, cell=cell)
    vk.basket(g, kit, Vector((-1.1, 0.4, 0)), rng, radius=0.3, height=0.32, filled=("herbs", (0.75, 0.78, 0.5)))
    vk.basket(g, kit, Vector((0.6, -0.5, 0)), rng, radius=0.26, height=0.42)
    vk.box(g, Vector((0.3, 0.3, 0.01)), (1.3, 0.9, 0.025), kit.m("reed"), col=C((1, 1, 1), 0.9), rot=Matrix.Rotation(0.2, 3, "Z"))
    kit.meta = {"radius": 2.2, "footprint": 2.1, "height": 3.3, "work": [vk.to_godot(Vector((0.3, 1.6, 0)))]}
    return kit


def lookout_tower(far=False):
    """A tall lookout on four splayed hewn legs, braced in two storeys and lashed, a railed woven platform under a straw cone, a ladder up the front: the village's landmark seen from the fields."""
    rng = random.Random(121)
    kit = _kit("lookout_tower", far)
    g = kit.geo
    trim = Trim()
    straw = Straw()
    z_top = 4.7
    legs = []
    kit.part("posts")
    for sx in (-1, 1):
        for sy in (-1, 1):
            foot = Vector((sx * 1.1, sy * 1.1, -0.4))
            top = Vector((sx * 0.68, sy * 0.68, z_top + 1.65))
            L_ = top.z - foot.z
            post(kit, trim, foot, top, 0.13, rng, bands=(((2.5 - foot.z) / L_, 0.13), ((z_top - foot.z) / L_, 0.15)), lod=far)
            legs.append((foot, top))
            if not far:
                kh.rock(g, kit, foot + Vector((0, 0, 0.38)), (0.5, 0.46, 0.16), rng, sink=0.35, sides=7, jag=(0.9, 1.1))

    def leg_at(i, z):
        foot, top = legs[i]
        return foot.lerp(top, (z - foot.z) / (top.z - foot.z))
    sides = [(0, 1), (1, 3), (3, 2), (2, 0)]
    brng = random.Random(122)  # (its own stream: the far mesh's ring beams stay where they were)
    for si, (a, b) in enumerate(sides):
        z_mid = 2.5 + brng.uniform(-0.2, 0.2)
        for st, (z0, z1) in enumerate(((0.5, z_mid), (z_mid, 4.45))):
            if not far:
                # (wave 2: built by hand, not ruled: each brace meets the leg at its own height, a few are single, the odd one is a second, thinner pole)
                j0, j1 = brng.uniform(-0.18, 0.18), brng.uniform(-0.18, 0.18)
                beam(kit, trim, leg_at(a, z0 + j0), leg_at(b, z1 + j1), brng.uniform(0.036, 0.048), rng)
                if not (st == 1 and si in (1, 3)):
                    beam(kit, trim, leg_at(b, z0 - j1 * 0.5), leg_at(a, z1 - j0 * 0.5), brng.uniform(0.032, 0.046), rng)
                for q_, ax in ((leg_at(a, z0 + j0), leg_at(a, z0 + j0 + 1) - leg_at(a, z0 + j0)), (leg_at(b, z1 + j1), leg_at(b, z1 + j1 + 1) - leg_at(b, z1 + j1))):
                    if brng.random() < 0.6:
                        rope_band(g, kit, q_, ax, 0.135, brng.uniform(0.07, 0.11), brng, sides=6, trim=trim, tail=brng.random() < 0.3)
        beam(kit, trim, leg_at(a, z_mid if not far else 2.5), leg_at(b, z_mid if not far else 2.5), 0.05, rng, far)
    kit.part("floor")
    if far:
        vk.plank(g, kit, Vector((0, 0, z_top)), (2.0, 1.9, 0.08), tint=(0.9, 0.82, 0.72), ao=0.85)
    else:
        for k in range(7):
            y = -0.95 + (k + 0.5) * 1.9 / 7
            vk.plank(g, kit, Vector((rng.uniform(-0.03, 0.03), y, z_top)), (2.0 + rng.uniform(-0.08, 0.05), 0.27, 0.08), tint=tuple(c_ * rng.uniform(0.86, 1.08) for c_ in (0.9, 0.82, 0.72)), ao=0.85)
    kit.part("rail")
    for a, b in sides:
        pa, pb = leg_at(a, z_top - 0.12), leg_at(b, z_top - 0.12)
        beam(kit, trim, pa, pb, 0.07, rng, far)
        pa2, pb2 = leg_at(a, z_top), leg_at(b, z_top)
        if not (pa2.y > 0.5 and pb2.y > 0.5):
            wattle_panel(kit, trim, Vector((pa2.x, pa2.y, 0)), Vector((pb2.x, pb2.y, 0)), z_top + 0.08, z_top + 0.8, rng, cols=3 if not far else 1, both=not far)
        beam(kit, trim, leg_at(a, z_top + 0.85), leg_at(b, z_top + 0.85), 0.045, rng, far)
    cone(kit, trim, straw, z_top + 1.62, 0.98, 1.0, 0.68, 121, far, rope_l=0.4)  # (wave 2: a wide low umbrella over the platform, as in the concept; 1.22 high and 0.42 out read as a small steep hat)
    if far:
        kit.meta = {"far": True}
        return kit
    kit.part("clutter")
    glow = kh.hut_lantern(g, kit, Vector((0, 0, z_top + 1.55)), length=0.4, scale=1.15, rng=rng)
    vk.cloth(g, Vector((0, 1.0, z_top - 0.1)), Vector((1, 0, 0)), Vector((0, 0.06, -1)), 0.62, 1.9, kit.m("cloth"), rng, cols=3, rows=8, fold=0.03, cell=0)
    vk.ladder(g, kit, Vector((0.55, 2.05, 0.0)), Vector((0.55, 1.0, z_top + 0.05)), rng, width=0.5)
    wisps(kit, Cards(), rng, Vector((0, 0, 0)), 1.5, 12)
    kit.meta = {"radius": 1.7, "footprint": 1.6, "height": z_top + 3.0, "lanterns": [vk.to_godot(glow)]}
    return kit


def potter_yard(far=False):
    """A potter's corner: a domed clay kiln blackened by its smoke, embers in its mouth, a wheel on a stump, a shelf of drying pots under a straw lean-to, a heap of clay."""
    rng = random.Random(131)
    kit = _kit("potter_yard", far)
    g = kit.geo
    trim = Trim()
    straw = Straw()
    kc = Vector((-0.95, -0.35, 0))
    prof = [(0.98, -0.3), (0.95, 0.15), (0.86, 0.5), (0.62, 0.85), (0.3, 1.05), (0.22, 1.08)]
    kit.part("kiln")
    kiln_body(kit, kc, prof, far)
    # the flue: a fired clay pipe with a rolled lip, sooted to black at its mouth (it was a black stub)
    vk.lathe(g, [(0.24, 0.98), (0.2, 1.3), (0.19, 1.45), (0.24, 1.5), (0.22, 1.55), (0.16, 1.56), (0.14, 1.3)], 10 if not far else 5, kit.m("clay"), lambda i, t, a: C(tuple(lerp(c_, 0.03, smoothstep(0.25, 0.8, t)) for c_ in (0.82, 0.72, 0.62)), lerp(0.8, 1.0, t)), center=kc)
    mouth = kc + Vector((0, 0.9, 0.0))
    vk.lathe(g, [(0.0, 0.32), (0.26, 0.3), (0.32, 0.0)], 10 if not far else 4, kit.m("ember"), lambda i, t, a: C((1, 1, 1), 1.0), center=mouth + Vector((0, -0.05, 0.02)), a0=0.0, a1=math.pi)
    sx0, sx1, sy = -0.4, 1.6, -1.05
    kit.part("posts")
    for x in (sx0, sx1):
        post(kit, trim, Vector((x, sy - 0.2, -0.3)), Vector((x, sy - 0.2, 1.75)), 0.06, rng, lod=far)
        post(kit, trim, Vector((x, sy + 0.35, -0.3)), Vector((x, sy + 0.35, 1.45)), 0.06, rng, lod=far)
    straw_slope(kit, trim, straw, Vector((sx0 - 0.35, sy + 0.75, 1.42)), Vector((sx1 + 0.35, sy + 0.75, 1.42)), Vector((sx1 + 0.35, sy - 0.55, 1.85)), Vector((sx0 - 0.35, sy - 0.55, 1.85)), 131, far)
    ridge_roll(kit, trim, Vector((sx0 - 0.35, sy - 0.55, 1.84)), Vector((sx1 + 0.35, sy - 0.55, 1.84)), rng, 0.1, far)
    kit.part("crown")
    beam(kit, trim, Vector((sx0 - 0.42, sy - 0.55, 1.93)), Vector((sx1 + 0.42, sy - 0.55, 1.93)), 0.045, rng, far)
    if far:
        kit.part("floor")
        for z in (0.42, 0.95):
            vk.plank(g, kit, Vector(((sx0 + sx1) * 0.5, sy + 0.08, z)), (sx1 - sx0 + 0.25, 0.38, 0.05))
        kit.meta = {"far": True}
        return kit
    kit.part("stones")
    for k in range(13):
        a = 2 * math.pi * k / 13 + 0.2 + rng.uniform(-0.05, 0.05)
        if abs(math.atan2(math.sin(a - math.pi / 2), math.cos(a - math.pi / 2))) < 0.42:
            continue
        s_ = rng.uniform(0.3, 0.44)
        kh.rock(g, kit, kc + Vector((math.cos(a) * 0.97, math.sin(a) * 0.97, 0.02)), (s_ * 1.2, s_, s_ * 0.72), rng, tint=(0.84, 0.78, 0.7), sink=0.3, sides=6, jag=(0.9, 1.1), rot=Matrix.Rotation(a + math.pi / 2, 3, "Z"))
    for k in range(7):
        a = math.pi * k / 6
        kh.rock(g, kit, mouth + Vector((math.cos(a) * 0.4, 0.05, math.sin(a) * 0.4 - 0.02)), (0.22, 0.2, 0.15), rng, tint=(0.75, 0.68, 0.6), sink=0.4, sides=6, jag=(0.9, 1.1))
    # (wave 2) where the plaster has fallen away the dome's stones show, in two loose courses on its lower half, the upper ones sooted: the dome read as a smooth clean sack
    srng = random.Random(133)
    spots = [(math.pi / 2 + 1.0, 0.3), (math.pi / 2 - 1.3, 0.18), (math.pi / 2 + 2.6, 0.45)]  # (three patches, not a scatter: decision 6 of the workflow, detail in clusters)
    for k in range(17):
        a_c, z_c = spots[k % 3]
        a = a_c + srng.uniform(-0.2, 0.2)
        z = z_c + srng.uniform(-0.13, 0.13)
        r_ = 0.98 + (z + 0.3) / 0.45 * (0.95 - 0.98) if z < 0.15 else (0.95 + (z - 0.15) / 0.35 * (0.86 - 0.95) if z < 0.5 else 0.86 + (z - 0.5) / 0.35 * (0.62 - 0.86))
        n_ = Vector((math.cos(a), math.sin(a), 0.35 + z * 0.6)).normalized()
        s_ = srng.uniform(0.17, 0.26)
        t_ = lerp(0.82, 0.42, smoothstep(0.2, 0.65, z)) * srng.uniform(0.9, 1.08)
        kh.rock(g, kit, kc + Vector((math.cos(a) * (r_ - 0.03), math.sin(a) * (r_ - 0.03), z)), (s_ * 1.3, s_ * 0.55, s_ * 0.8), srng, tint=(t_, t_ * 0.95, t_ * 0.88), sink=0.0, sides=6, jag=(0.9, 1.1),
                rot=Matrix.Rotation(a + math.pi / 2, 3, "Z") @ Matrix.Rotation(-0.35 - z * 0.5, 3, "X"))
    kit.part("clutter")
    for k in range(4):
        p = kc + Vector((0.95 + 0.05 * k, 0.6 + 0.16 * k, 0.07 + 0.02 * (k % 2)))
        vk.log_piece(g, p - Vector((0.3, 0, 0)), p + Vector((0.3, 0, 0)), 0.065, kit, rng, split=k % 2 == 0, sides=5)
    wc = Vector((0.85, 0.65, 0))
    vk.cylinder(g, wc - Vector((0, 0, 0.2)), wc + Vector((0, 0, 0.42)), 0.2, 0.18, 8, kit.m("wood"), col=C((0.85, 0.76, 0.66), 0.8), cap1=True, cap_mat=kit.m("logend"))
    vk.lathe(g, [(0.0, 0.42), (0.38, 0.42), (0.4, 0.46), (0.36, 0.5), (0.0, 0.5)], 14, kit.m("stone"), lambda i, t, a: C((0.9, 0.88, 0.84), 0.9), center=wc)
    vk.pot(g, kit, wc + Vector((0, 0, 0.5)), "round", 0.24, 2, rng, tint=(1.0, 0.9, 0.85))
    vk.cylinder(g, wc + Vector((-0.55, 0.3, -0.1)), wc + Vector((-0.55, 0.3, 0.3)), 0.17, 0.16, 7, kit.m("wood"), col=C((0.85, 0.76, 0.66), 0.8), cap1=True, cap_mat=kit.m("logend"))
    for z in (0.42, 0.95):
        vk.plank(g, kit, Vector(((sx0 + sx1) * 0.5, sy + 0.08, z)), (sx1 - sx0 + 0.25, 0.38, 0.05))
        n = 6 if z < 0.5 else 7
        for k in range(n):
            x = sx0 + 0.15 + (k + 0.5) * (sx1 - sx0 - 0.3) / n
            shape = ["cup", "round", "jug", "bowl", "storage", "amphora"][(k + int(z * 10)) % 6]
            h = {"cup": 0.14, "round": 0.24, "jug": 0.26, "bowl": 0.12, "storage": 0.25, "amphora": 0.3}[shape]
            vk.pot(g, kit, Vector((x, sy + 0.08 + rng.uniform(-0.05, 0.05), z + 0.025)), shape, h, (k + int(z * 3)) % 4, rng, sides=10, rot=rng.uniform(0, 6.28))
    for k, (p, shape, h) in enumerate([(Vector((0.1, 1.15, 0)), "amphora", 0.7), (Vector((0.55, 1.35, 0)), "round", 0.42), (Vector((-0.25, 1.4, 0)), "storage", 0.5), (Vector((1.55, 0.2, 0)), "jug", 0.45)]):
        vk.pot(g, kit, p, shape, h, k % 4, rng, rot=rng.uniform(0, 6.28), lid=shape == "storage", handle=shape == "jug")
    vk.stone(g, Vector((1.7, -0.25, 0.02)), (0.42, 0.36, 0.18), rng, kit.m("earth"), subdiv=2, lump=0.45, tint=(0.7, 0.6, 0.52), ao_base=0.55, sink=0.08)  # (wave 2: a wet grey-brown heap, lumpier; it read as an orange sausage)
    wisps(kit, Cards(), rng, Vector((0, 0, 0)), 2.2, 10, avoid=lambda p: (p - kc).length < 1.3 or abs(p.y - sy) < 0.6)
    kit.meta = {"radius": 2.1, "footprint": 2.0, "height": 1.9, "chimney": vk.to_godot(kc + Vector((0, 0, 1.5))), "work": [vk.to_godot(wc + Vector((0, 0.6, 0)))]}
    return kit


def weaver_shed(far=False):
    """A straw lean-to on hewn posts over an upright loom with a half-woven striped cloth, baskets of dyed yarn and bolts of finished cloth."""
    rng = random.Random(141)
    kit = _kit("weaver_shed", far)
    g = kit.geo
    trim = Trim()
    straw = Straw()
    kit.part("posts")
    for x in (-1.35, 1.35):
        post(kit, trim, Vector((x, -0.95, -0.35)), Vector((x, -0.95, 2.4)), 0.08, rng, bands=((0.92, 0.1),), lod=far)
        post(kit, trim, Vector((x, 0.95, -0.35)), Vector((x, 0.95, 1.95)), 0.08, rng, bands=((0.9, 0.1),), lod=far)
        beam(kit, trim, Vector((x, -1.05, 2.35)), Vector((x, 1.05, 1.92)), 0.05, rng, far)
    straw_slope(kit, trim, straw, Vector((-1.65, 1.35, 1.88)), Vector((1.65, 1.35, 1.88)), Vector((1.65, -1.25, 2.48)), Vector((-1.65, -1.25, 2.48)), 141, far)
    ridge_roll(kit, trim, Vector((-1.65, -1.25, 2.46)), Vector((1.65, -1.25, 2.46)), rng, 0.115, far)
    kit.part("crown")
    beam(kit, trim, Vector((-1.74, -1.25, 2.56)), Vector((1.74, -1.25, 2.56)), 0.05, rng, far)
    ly = -0.35
    kit.part("loom")
    for x in (-0.7, 0.7):
        post(kit, trim, Vector((x, ly, -0.3)), Vector((x, ly, 1.95)), 0.06, rng, lod=far)
    beam(kit, trim, Vector((-0.85, ly, 1.8)), Vector((0.85, ly, 1.8)), 0.05, rng, far)
    beam(kit, trim, Vector((-0.85, ly + 0.05, 0.45)), Vector((0.85, ly + 0.05, 0.45)), 0.055, rng, far)
    # (wave 2: the cloth on the loom is the tribe's own leaf panel, half woven (the worn emblem page): the striped canopy linen read as a deck chair)
    for side_sgn in (1, -1):
        ids = [g.vert(Vector((x, ly + 0.02 * side_sgn, z)), Vector((0, side_sgn, 0)), ((3 + 0.08 + 0.84 * (x + 0.62) / 1.24) / 4, 0.12 + 0.5 * (z - 0.48) / 0.74), C((1, 1, 1), 0.95)) for x, z in ((-0.62, 0.48), (0.62, 0.48), (0.62, 1.22), (-0.62, 1.22))]
        g.face(ids if side_sgn > 0 else ids[::-1], kit.m("cloth"))
    if far:
        kit.meta = {"far": True}
        return kit
    for k in range(10):
        x = -0.58 + k * 1.16 / 9
        vk.cylinder(g, Vector((x, ly, 1.22)), Vector((x, ly, 1.78)), 0.006, 0.006, 3, kit.m("rope"), col=C((0.95, 0.9, 0.8), 1.0), cap1=False)
    beam(kit, trim, Vector((-0.75, ly + 0.03, 1.25)), Vector((0.75, ly + 0.03, 1.25)), 0.025, rng)
    kit.part("clutter")
    # a finished panel hung out to show, from a pole between the front posts (the concept's banner by the loom)
    beam(kit, trim, Vector((-1.4, 0.98, 1.82)), Vector((-0.2, 0.98, 1.84)), 0.03, rng)
    vk.cloth(g, Vector((-0.95, 1.0, 1.8)), Vector((1, 0, 0)), Vector((0, 0.05, -1)), 0.5, 1.15, kit.m("cloth"), rng, cols=3, rows=5, fold=0.03, cell=0)
    vk.cylinder(g, Vector((0, 0.35, -0.1)), Vector((0, 0.35, 0.42)), 0.17, 0.16, 8, kit.m("wood"), col=C((0.85, 0.76, 0.66), 0.8), cap1=True, cap_mat=kit.m("logend"))
    for k, (p, tint) in enumerate([(Vector((-1.0, 0.5, 0)), PAL["moss"]), (Vector((1.0, 0.45, 0)), PAL["ochre"])]):
        vk.basket(g, kit, p, rng, radius=0.26, height=0.26)
        for b in range(5):
            q = p + Vector((rng.uniform(-0.12, 0.12), rng.uniform(-0.12, 0.12), 0.26 + rng.uniform(0, 0.06)))
            vk.stone(g, q, (0.08, 0.08, 0.075), rng, kit.m("ribbon"), subdiv=1, lump=0.05, tint=[tint, PAL["clay"], PAL["cream"], PAL["leaf"]][b % 4], ao_base=0.8)
    for k, (y, z) in enumerate(((-0.78, 0.1), (-0.56, 0.1), (-0.67, 0.29))):
        vk.cylinder(g, Vector((-1.25, y, z)), Vector((-0.45, y, z)), 0.1, 0.1, 9, kit.m("canopy"), col=C((1, 1, 1), 0.9), cap0=True, cap1=True, cap_mat=kit.m("canopy"))
    vk.box(g, Vector((0.0, 0.0, 0.01)), (1.8, 1.5, 0.025), kit.m("reed"), col=C((1, 1, 1), 0.9))
    wisps(kit, Cards(), rng, Vector((0, 0, 0)), 1.9, 8)
    kit.meta = {"radius": 1.9, "footprint": 1.8, "height": 2.6, "work": [vk.to_godot(Vector((0, 0.55, 0)))]}
    return kit


def well(far=False):
    """A stone basin with a spring's spout from a mossy rock, a little straw gable on two hewn posts, a windlass with rope and bucket."""
    rng = random.Random(71)
    kit = _kit("well", far)
    g = kit.geo
    trim = Trim()
    straw = Straw()
    R, H = 1.05, 0.62
    n_b = 24 if not far else 10
    kit.part("stones")
    vk.lathe(g, [(R + 0.04, -0.3), (R, 0.3), (R - 0.03, H)], n_b, kit.m("stonewall"), lambda i, t, a: C((1, 0.97, 0.92), lerp(0.6, 1.0, t)), uv_u=2 * math.pi * R)
    vk.lathe(g, [(R - 0.03, H), (R - 0.1, H + 0.06), (R - 0.24, H + 0.04)], n_b, kit.m("carved_stone"), lambda i, t, a: C((1, 0.97, 0.92), 0.95), uv_u=2 * math.pi * R)
    vk.lathe(g, [(R - 0.24, H + 0.04), (R - 0.26, 0.2)], n_b, kit.m("stonewall"), lambda i, t, a: C((0.85, 0.85, 0.8), lerp(1.0, 0.45, t)), uv_u=2 * math.pi * R)
    vk.lathe(g, [(R - 0.26, 0.47), (0.0, 0.47)], n_b // 2, kit.m("water"), lambda i, t, a: C((1, 1, 1), 1.0))
    vk.stone(g, Vector((0, -1.5, 0.22)), (0.56, 0.38, 0.86), rng, kit.m("fieldstone"), subdiv=2 if not far else 1, lump=0.3, sink=0.2, rot=Matrix.Rotation(0.2, 3, "Z"), tint=(0.72, 0.7, 0.64))
    kit.part("posts")
    for x in (-1.3, 1.3):
        post(kit, trim, Vector((x, 0.1, -0.35)), Vector((x, 0.1, 2.15)), 0.105, rng, bands=((0.72, 0.12), (0.93, 0.1)), lod=far)
    beam(kit, trim, Vector((-1.55, 0.1, 2.12)), Vector((1.55, 0.1, 2.12)), 0.075, rng, far)
    beam(kit, trim, Vector((-1.38, 0.1, 1.45)), Vector((1.38, 0.1, 1.45)), 0.08, rng, far)
    # (wave 2: the roof 12% narrower and a little shorter: it was too large for the basin)
    for sgn in (1, -1):
        straw_slope(kit, trim, straw, Vector((-1.56, 0.1 + sgn * 1.0, 1.98)), Vector((1.56, 0.1 + sgn * 1.0, 1.98)), Vector((1.56, 0.1 + sgn * 0.02, 2.62)), Vector((-1.56, 0.1 + sgn * 0.02, 2.62)), 71 + sgn, far)
    ridge_roll(kit, trim, Vector((-1.59, 0.1, 2.64)), Vector((1.59, 0.1, 2.64)), rng, 0.13, far)
    ridge_pole(kit, trim, Vector((-1.53, 0.1, 2.72)), Vector((1.53, 0.1, 2.72)), rng, (Vector((0, 0.85, -0.52)), Vector((0, -0.85, -0.52))), 0.055, far)
    for x in (-1.5, 1.5):
        gable(kit, x, 0.74, 0.1, 2.08, 2.46)  # (wave 2: below the sagging slope; its corner poked through the straw as a dark spot)
    if far:
        kit.meta = {"far": True}
        return kit
    kit.part("spout")
    spout0, spout1 = Vector((0, -1.2, 0.98)), Vector((0, -0.55, 0.92))
    hewn(g, kit, trim, spout0, spout1, 0.06, 0.055, rng, sides=6, rings=1, bow=0.0, tint=(1.2, 1.06, 0.88), cap1=True, slant=0.3)
    top = spout1 + Vector((0, 0.03, -0.03))
    pts = [top + Vector((0, 0.06 * math.sin(t * 1.5), -t * 0.45)) for t in (0.0, 0.33, 0.66, 1.0)]
    vk.vc.tube(g, pts, [0.03, 0.028, 0.025, 0.03], 5, kit.m("water"), lambda i, t: C((1.2, 1.2, 1.2), 1.0, 0.0), uv_scale_v=0.3, u_tiles=1)
    kit.part("stones")
    # (wave 2: three courses of flatter laid stones, each its own length and tone: two courses of round ones read as stacked eggs. Tints stay under 1: vertex colours clamp there,
    # so wave 1's 1.0-1.75 gave every stone the same value)
    for course, (z_c, n_c, ht) in enumerate(((0.06, 12, 0.22), (0.3, 14, 0.19), (0.5, 13, 0.16))):
        a = rng.uniform(0, 6.28)
        end = a + 2 * math.pi
        while a < end - 0.05:
            ln = 2 * math.pi * R / n_c * rng.uniform(0.75, 1.3)
            da = ln / (R + 0.03)
            t_ = rng.uniform(0.66, 1.0)
            w_ = rng.uniform(0.94, 1.04)
            kh.rock(g, kit, Vector((math.cos(a + da * 0.5) * (R + 0.03), math.sin(a + da * 0.5) * (R + 0.03), z_c)), (ln * 1.04, rng.uniform(0.22, 0.28), ht * rng.uniform(0.85, 1.15)), rng, sink=0.3, sides=7, jag=(0.94, 1.06), top_r=0.9,
                    rot=Matrix.Rotation(a + da * 0.5 + math.pi / 2, 3, "Z"), tint=(t_ * w_, t_, t_ * 0.9 / w_))
            a += da * 0.98
    kit.part("clutter")
    vk.cylinder(g, Vector((-0.12, 0.1, 1.45)), Vector((0.12, 0.1, 1.45)), 0.14, 0.14, 8, kit.m("rope"), col=C((0.82, 0.72, 0.52), 0.85), cap0=True, cap1=True)
    vk.rope(g, Vector((0.05, 0.1 + 0.13, 1.45)), Vector((0.05, 0.25, 0.95)), 0.012, kit.m("rope"), segs=1)
    vk.lathe(g, [(0.0, 0.0), (0.12, 0.0), (0.15, 0.2), (0.16, 0.24), (0.14, 0.22)], 9, kit.m("wood"), lambda i, t, a: C((0.85, 0.72, 0.58), lerp(0.6, 1.0, t)), center=Vector((0.05, 0.25, 0.7)))
    beam(kit, trim, Vector((1.38, 0.1, 1.45)), Vector((1.7, 0.1, 1.45)), 0.03, rng)
    beam(kit, trim, Vector((1.7, 0.1, 1.47)), Vector((1.7, 0.1, 1.15)), 0.03, rng)
    glow = kh.hut_lantern(g, kit, Vector((-0.9, 0.1, 2.05)), length=0.32, rng=rng)
    wisps(kit, Cards(), rng, Vector((0, 0, 0)), 1.5, 8, avoid=lambda p: p.y > 0.6)
    kit.part("stones")
    for k in range(9):
        a = 2 * math.pi * k / 9 + rng.uniform(-0.12, 0.12)
        p = Vector((math.cos(a) * (R + 0.2), math.sin(a) * (R + 0.2), 0.0))
        if math.sin(a) > 0.6:
            continue
        s = rng.uniform(0.28, 0.44)
        kh.rock(g, kit, p, (s * 1.3, s, s * 0.7), rng, sink=0.3, sides=7, jag=(0.88, 1.12), rot=Matrix.Rotation(a, 3, "Z"))
    kit.meta = {"radius": 1.9, "spout": vk.to_godot(top), "water": vk.to_godot(Vector((0, 1.55, 0))), "surface": vk.to_godot(Vector((0, 0, 0.47))), "lanterns": [vk.to_godot(glow)], "height": 2.8}
    return kit


# ---------------------------------------------------------------- the yard pieces (batched in the game, under 1k triangles: no far meshes, no bake)

def canopy():
    """A striped linen canopy on four hewn poles, guyed to stakes: shade over a yard."""
    rng = random.Random(201)
    kit = WorkKit("canopy", 0)
    g = kit.geo
    trim = Trim()
    W, D = 2.6, 2.2
    corners = [Vector((-W / 2, -D / 2, 2.35)), Vector((W / 2, -D / 2, 2.35)), Vector((W / 2, D / 2, 2.05)), Vector((-W / 2, D / 2, 2.05))]
    for c in corners:
        post(kit, trim, Vector((c.x, c.y, -0.3)), c + Vector((0, 0, 0.1)), 0.055, rng)
        out = Vector((c.x, c.y, 0)).normalized()
        stake = Vector((c.x, c.y, 0)) + out * 0.9
        vk.rope(g, c, stake, 0.008, kit.m("rope"), segs=2, sag=0.03)
        hewn(g, kit, trim, stake - Vector((0, 0, 0.2)), stake + Vector((0, 0, 0.15)) - out * 0.05, 0.028, 0.02, rng, sides=4, rings=1, bow=0.0, cap1=True, slant=0.4, tint=(1.2, 1.06, 0.88))
    # (wave 2: it read as a flat new sheet. The cloth hangs from its four corners, so its weight pulls folds that run diagonally out to them, it bellies deeper, its low edge has a hem that droops
    # between the poles, its colour is dulled by sun on top and dirtier toward the edges)
    cols, rows = 10, 8
    for side_sgn in (1, -1):
        v0 = len(g.co)
        f0 = len(g.faces)
        ids = []
        for i in range(rows + 1):
            f = i / rows
            row = []
            for j in range(cols + 1):
                u = j / cols
                p = corners[0].lerp(corners[1], u).lerp(corners[3].lerp(corners[2], u), f)
                bell = math.sin(math.pi * u) * math.sin(math.pi * f)
                sag = bell * 0.3
                # folds towards the corners: ridges along the diagonals, strongest half-way out
                d1, d2 = u - f, u + f - 1.0
                fold = 0.035 * (math.cos(d1 * 9.0) * (1 - abs(d1)) + math.cos(d2 * 9.0) * (1 - abs(d2))) * (1 - bell) * bell * 4.0
                p = p - Vector((0, 0, sag + fold - 0.012 * side_sgn))
                edge = 1.0 - min(u, 1 - u, f, 1 - f) * 2.0
                k_ = (0.94 - 0.18 * edge ** 3) * (1.0 - 0.18 * max(fold, 0.0) / 0.035)
                row.append(g.vert(p, Vector((0, 0, side_sgn)), (u * W, f * D), C((0.97 * k_, 0.95 * k_, 0.9 * k_), 1.0 if side_sgn > 0 else 0.7, sway=0.4 * bell + 0.1)))
            ids.append(row)
        for i in range(rows):
            for j in range(cols):
                q = (ids[i][j], ids[i][j + 1], ids[i + 1][j + 1], ids[i + 1][j])
                g.face(q if side_sgn > 0 else q[::-1], kit.m("canopy"))
        vk.smooth_normals(g, v0, f0)
    # the valance on the low side, drooping between its corner poles
    for side_ in (0, 1):
        rr = []
        for f_d, v_ in ((0.0, 0.36), (1.0, 0.0)):
            row = []
            for j in range(9):
                u = j / 8
                p = corners[3].lerp(corners[2], u) - Vector((0, 0, math.sin(math.pi * u) * 0.12 + f_d * (0.26 + 0.04 * math.sin(u * 13.0)))) + Vector((0, 0.01 if side_ else 0.0, 0))
                row.append(g.vert(p, Vector((0, 1 if side_ else -1, 0)), (u * W, v_), C((0.9, 0.86, 0.8), 0.85 if side_ else 0.6, sway=0.3 * f_d)))
            rr.append(row)
        for j in range(8):
            q = (rr[0][j], rr[0][j + 1], rr[1][j + 1], rr[1][j])
            fn_ = (g.co[q[1]] - g.co[q[0]]).cross(g.co[q[3]] - g.co[q[0]])
            want = Vector((0, 1 if side_ else -1, 0))
            g.face(q if fn_.dot(want) >= 0 else q[::-1], kit.m("canopy"))
    kit.meta = {"radius": 1.8, "footprint": 1.4, "height": 2.5}
    return kit


def screen():
    """A woven reed windbreak on a hewn pole frame, standing by a door or round a yard, its joints lashed."""
    rng = random.Random(171)
    kit = WorkKit("screen", 0)
    g = kit.geo
    trim = Trim()
    W, H = 1.7, 1.45
    for x in (-W / 2, W / 2):
        hewn(g, kit, trim, Vector((x, 0, -0.3)), Vector((x, 0, H + 0.2)), 0.058, 0.048, rng, sides=5, rings=1, bow=0.0, tint=(1.22, 1.08, 0.9), cap1=True, slant=0.4)
    for z in (0.12, H):
        beam(kit, trim, Vector((-W / 2 - 0.06, 0.02, z)), Vector((W / 2 + 0.06, 0.02, z)), 0.03, rng)
        for x in (-W / 2, W / 2):
            vk.rope(g, Vector((x, 0.0, z - 0.06)), Vector((x, 0.0, z + 0.06)), 0.066, kit.m("rope"), segs=1, sides=6, col=C((0.8, 0.72, 0.56), 0.9))
    cols = 6
    for side_sgn in (1, -1):
        ids = []
        for i in range(2):
            row = []
            for j in range(cols + 1):
                x = -W / 2 + 0.04 + (W - 0.08) * j / cols
                y = 0.06 * math.sin(math.pi * j / cols) + 0.012 * side_sgn
                p = Vector((x, y, 0.14 + (H - 0.18) * i + 0.03 * (i - 0.5) * math.sin(j * 2.3)))
                row.append(g.vert(p, Vector((0, side_sgn, 0)), (x + W / 2, p.z), C((1, 1, 1), lerp(0.7, 1.0, i))))
            ids.append(row)
        for j in range(cols):
            q = (ids[0][j], ids[0][j + 1], ids[1][j + 1], ids[1][j])
            g.face(q[::-1] if side_sgn > 0 else q, kit.m("reed"))
    kit.meta = {"radius": 0.9, "footprint": 0.5, "height": H + 0.3}
    return kit


def fence_low(asset_id="fence_low", gate=False):
    """A knee-high woven yard fence (2 m panels, hewn posts, lashed); the gate panel swings half open."""
    rng = random.Random(251 if not gate else 253)
    kit = WorkKit(asset_id, 0)
    g = kit.geo
    trim = Trim()
    L, H = 2.0, 0.68
    for x in (-L / 2, L / 2):
        h = H + (0.45 if gate else 0.14)
        hewn(g, kit, trim, Vector((x, 0, -0.3)), Vector((x, 0, h)), 0.062, 0.05, rng, sides=5, rings=1, bow=0.0, tint=(1.22, 1.08, 0.9), cap1=True, slant=0.45)
        vk.rope(g, Vector((x, 0, H - 0.08)), Vector((x, 0, H + 0.02)), 0.068, kit.m("rope"), segs=1, sides=6, col=C((0.8, 0.72, 0.56), 0.9))
    if gate:
        beam(kit, trim, Vector((-L / 2 - 0.08, 0, H + 0.38)), Vector((L / 2 + 0.08, 0, H + 0.38)), 0.045, rng)
        hinge = Vector((L / 2 - 0.08, 0, 0.0))
        rot = Matrix.Rotation(-0.55, 3, "Z")  # (wave 2: half open; at 1 rad it stood outside its frame, edge-on)
        end = hinge + rot @ Vector((-(L - 0.18), 0, 0))
        wattle_panel(kit, trim, hinge, end, 0.08, H * 0.85 + 0.08, rng, tone=1.25, cols=2)
        vk.hang_bundle(g, kit, Vector((0, 0.05, H + 0.36)), rng, cell=1, length=0.32)
    else:
        wattle_panel(kit, trim, Vector((-L / 2 + 0.04, 0, 0)), Vector((L / 2 - 0.04, 0, 0)), 0.04, H, rng, tone=1.25, cols=4)
        beam(kit, trim, Vector((-L / 2, 0.01, H + 0.03)), Vector((L / 2, 0.01, H + 0.03)), 0.028, rng)
    kit.meta = {"length": L, "radius": L / 2}
    return kit


def fence_low_gate():
    return fence_low("fence_low_gate", gate=True)


def fence(asset_id="fence", gate=False):
    """The field fence, waist high (2.4 m panels, hewn posts, lashed); the gate panel swings half open under a lintel."""
    rng = random.Random(81 if not gate else 83)
    kit = WorkKit(asset_id, 0)
    g = kit.geo
    trim = Trim()
    L, H = 2.4, 0.95
    for x in (-L / 2, L / 2):
        h = H + (0.55 if gate else 0.2)
        hewn(g, kit, trim, Vector((x, 0, -0.3)), Vector((x, 0, h)), 0.08, 0.062, rng, sides=5, rings=1, bow=0.0, tint=(1.18, 1.05, 0.9), cap1=True, slant=0.45)
        vk.rope(g, Vector((x, 0, H - 0.1)), Vector((x, 0, H + 0.02)), 0.083, kit.m("rope"), segs=1, sides=6, col=C((0.8, 0.72, 0.56), 0.9))
    if gate:
        beam(kit, trim, Vector((-L / 2 - 0.1, 0, H + 0.45)), Vector((L / 2 + 0.1, 0, H + 0.45)), 0.06, rng)
        hinge = Vector((L / 2 - 0.08, 0, 0.0))
        rot = Matrix.Rotation(-0.5, 3, "Z")  # (wave 2: half open)
        end = hinge + rot @ Vector((-(L - 0.2), 0, 0))
        wattle_panel(kit, trim, hinge, end, 0.1, H * 0.9 + 0.1, rng, tone=1.25, cols=2)
    else:
        wattle_panel(kit, trim, Vector((-L / 2 + 0.05, 0, 0)), Vector((L / 2 - 0.05, 0, 0)), 0.05, H, rng, tone=1.25, cols=4)
        beam(kit, trim, Vector((-L / 2, 0.012, H + 0.03)), Vector((L / 2, 0.012, H + 0.03)), 0.034, rng)
    kit.meta = {"length": L, "radius": L / 2}
    return kit


def fence_gate():
    return fence("fence_gate", gate=True)


# ---------------------------------------------------------------- the construction sites (growth.py)

def _stack(kit, trim, rng, rows, z0, L, r0=0.05):
    """A stack of cut poles along Y, on its bearers."""
    z = z0
    for row, n in enumerate(rows):
        for k in range(n):
            x = (k - (n - 1) / 2) * 0.115 + rng.uniform(-0.01, 0.01)
            r = rng.uniform(r0 * 0.9, r0 * 1.16)
            y0 = -L / 2 + rng.uniform(-0.12, 0.12)
            old = rng.random() < 0.25
            hewn(kit.geo, kit, trim, Vector((x, y0, z)), Vector((x + rng.uniform(-0.04, 0.04), y0 + L, z + rng.uniform(-0.02, 0.02))), r, r * 0.9, rng, sides=5, rings=1, bow=0.0, cap0=True, cap1=True, slant=0.25, strip="timber_old" if old else "timber", tint=(1.6, 1.42, 1.16) if old else (1.2, 1.06, 0.88))
        z += 0.098
    return z


def site_poles():
    """A stack of cut poles on two bearers, tied, a few standing against it."""
    rng = random.Random(321)
    kit = WorkKit("site_poles", 0)
    g = kit.geo
    trim = Trim()
    for y in (-1.0, 1.0):
        hewn(g, kit, trim, Vector((-0.65, y, 0.06)), Vector((0.65, y, 0.06)), 0.09, 0.08, rng, sides=5, rings=1, bow=0.0, cap0=True, cap1=True, tint=(0.95, 0.86, 0.74))
    _stack(kit, trim, rng, (6, 5, 3), 0.205, 3.4)
    for y in (-0.7, 0.7):
        rope_band(g, kit, Vector((0, y, 0.31)), Vector((0, 1, 0)), 0.3, 0.08, rng, sides=10, trim=trim, radius=lambda a: 0.37 + 0.08 * math.cos(2 * a), tail=y > 0)
    # (wave 2: they lean on the stack; standing upright by themselves they read as two sticks planted beside it)
    for k in range(3):
        foot = Vector((1.25 + k * 0.08, -1.1 + k * 0.85 + rng.uniform(-0.1, 0.1), -0.02))
        rest = Vector((0.3, foot.y + rng.uniform(0.15, 0.35), 0.56))
        d = (rest - foot).normalized()
        hewn(g, kit, trim, foot, foot + d * rng.uniform(2.1, 2.6), 0.05, 0.042, rng, sides=5, rings=1, bow=0.01, cap1=True, tint=(1.2, 1.06, 0.88))
    kit.meta = {"radius": 1.9, "footprint": 1.0, "work": [vk.to_godot(Vector((0.8, 0, 0)))]}
    return kit


def site_thatch():
    """Combed bundles of straw for the roof, tied, and a stack of turf sods."""
    rng = random.Random(331)
    kit = WorkKit("site_thatch", 0)
    g = kit.geo
    trim = Trim()
    straw = Straw()
    cards = Cards()
    sm = kit.m("hut_straw")
    for row, n in enumerate((4, 3)):
        for k in range(n):
            x = (k - (n - 1) / 2) * 0.3
            z = 0.14 + row * 0.24
            p0 = Vector((x, -0.6 + rng.uniform(-0.08, 0.08), z))
            p1 = p0 + Vector((rng.uniform(-0.05, 0.05), 1.2, 0))
            ids = [p0.lerp(p1, f) for f in (0.0, 0.5, 1.0)]
            vk.vc.tube(g, ids, [0.13, 0.145, 0.13], 6, kit.m(trim.slot("thatch")), lambda i, t: C((1.0, 0.9, 0.68), 0.9), uv_scale_v=1.0, u_tiles=0.25)
            kh._tube_to_trim(g, trim, 3, 6, rng, "thatch", 0.8)
            # the cut ends, loose: a swath's tips past each end of the bundle
            for sgn, end in ((1, p1), (-1, p0)):
                for c2 in range(2):
                    side = Vector((1, 0, 0)) if c2 == 0 else Vector((0, 0, 1))
                    u0, v0, u1, v1 = straw.pick(rng, 0.2)
                    q = [end - Vector((0, sgn * 0.24, 0)), end + Vector((0, sgn * 0.2, -0.01))]
                    nn = Vector((0, 0, 1)) if c2 == 0 else Vector((1, 0, 0))
                    row_ = [[g.vert(p_ + side * (e * 0.16), nn, (lerp(u0, u1, e * 0.5 + 0.5), lerp(v1, v0, 0.45 + 0.55 * f)), (0.0, 0.5, lerp(0.7, 1.0, f), 0.0)) for e in (-1, 1)] for f, p_ in ((0.0, q[0]), (1.0, q[1]))]
                    g.face((row_[0][0], row_[1][0], row_[1][1], row_[0][1]), sm)
            for f in (0.28, 0.72):
                rope_band(g, kit, p0.lerp(p1, f), Vector((0, 1, 0)), 0.15, 0.05, rng, sides=7, trim=trim, tail=False)
    for k in range(5):
        c = Vector((0.95 + (k % 2) * 0.05, -0.3 + (k // 2) * 0.05, 0.06 + (k // 2) * 0.11)) if k < 4 else Vector((0.9, 0.42, 0.06))
        rot = Matrix.Rotation(rng.uniform(-0.2, 0.2), 3, "Z")
        vk.box(g, c, (0.5, 0.42, 0.1), kit.m("turf"), col=C((0.62, 0.6, 0.42), 0.85), rot=rot)  # (wave 2: from 0.96, 0.96, 0.74: lime boxes beside the straw)
        if k in (2, 4):
            q = c + rot @ Vector((rng.uniform(-0.12, 0.12), rng.uniform(-0.1, 0.1), 0.03))
            slot, rect, asp = cards.pick("wisp", rng)
            for c2 in range(2):
                o = Vector((math.cos(c2 * math.pi + k), math.sin(c2 * math.pi + k), 0))
                kh.card(g, kit, q + o * 0.03, (Vector((0, 0, 1)) + o * 0.42).normalized(), Vector((0, 0, 1)).cross(o), 0.2 * min(asp, 1.2), 0.2, slot, rect, nrm=Vector((0, 0, 1)), ao0=0.4, ao1=0.8, shade=0.3)
    kit.meta = {"radius": 1.3, "footprint": 0.9}
    return kit


def site_scaffold():
    """A lashed pole scaffold for the walls and the roof: two trestles, ledger poles, a plank platform, a bundle of withies."""
    rng = random.Random(351)
    kit = WorkKit("site_scaffold", 0)
    g = kit.geo
    trim = Trim()
    W = 2.2
    plat_z = 1.3
    for x in (-W / 2, W / 2):
        feet = [Vector((x, -0.45, -0.2)), Vector((x, 0.45, -0.2))]
        top = Vector((x, 0.0, 2.25))
        for f in feet:
            hewn(g, kit, trim, f, top + (f - Vector((x, 0, -0.2))) * 0.05, 0.05, 0.04, rng, sides=5, rings=1, bow=0.008, cap1=True, slant=0.4, tint=(1.22, 1.08, 0.9))
        beam(kit, trim, Vector((x - 0.05, -0.36, plat_z - 0.08)), Vector((x - 0.05, 0.36, plat_z - 0.08)), 0.035, rng)
        vk.rope(g, top - Vector((0.06, 0, 0.08)), top + Vector((0.06, 0, -0.08)), 0.058, kit.m("rope"), segs=1, sides=6, col=C((0.8, 0.72, 0.56), 0.9))
    for y in (-0.22, 0.22):
        beam(kit, trim, Vector((-W / 2 - 0.3, y, plat_z - 0.02)), Vector((W / 2 + 0.3, y, plat_z - 0.02)), 0.04, rng)
    for k in range(3):
        vk.plank(g, kit, Vector((-0.6 + k * 0.6 + rng.uniform(-0.05, 0.05), 0, plat_z + 0.05)), (0.56, 0.62, 0.05), rot=rng.uniform(-0.04, 0.04), tint=tuple(c_ * rng.uniform(0.86, 1.08) for c_ in (0.9, 0.82, 0.72)))
    beam(kit, trim, Vector((-W / 2, 0.45, -0.1)), Vector((W / 2, 0.38, plat_z - 0.1)), 0.03, rng)
    for k in range(4):
        y = -0.12 + k * 0.07
        hewn(g, kit, trim, Vector((-0.8, y, plat_z + 0.1)), Vector((0.7, y + 0.03, plat_z + 0.1)), 0.013, 0.01, rng, sides=3, rings=1, bow=0.0, cap1=False, slant=0.0, tint=(1.5, 1.42, 1.02))
    kit.meta = {"radius": 1.5, "footprint": 1.2, "height": 2.3}
    return kit


def site_fire():
    """The builders' small cooking fire: a ring of rounded stones, embers, a few logs, a pot on a hewn tripod, lashed."""
    rng = random.Random(341)
    kit = WorkKit("site_fire", 0)
    g = kit.geo
    trim = Trim()
    for k in range(9):
        a = 2 * math.pi * k / 9 + rng.uniform(-0.12, 0.12)
        p = Vector((math.cos(a) * 0.44, math.sin(a) * 0.44, 0.0))
        s_ = rng.uniform(0.22, 0.32)
        kh.rock(g, kit, p, (s_ * 1.25, s_, s_ * 0.8), rng, tint=(0.8, 0.74, 0.68), sink=0.3, sides=6, jag=(0.9, 1.1), rot=Matrix.Rotation(a + math.pi / 2, 3, "Z"))
    vk.lathe(g, [(0.0, 0.07), (0.2, 0.06), (0.36, 0.03), (0.4, -0.04)], 12, kit.m("ember"), lambda i, t, a: C((1, 1, 1), 1.0), rfn=lambda i, a, p: 0.02 * vk.n3(p, 5.0, 2.0) if i < 3 else 0.0)
    for k in range(5):
        a = 2 * math.pi * k / 5 + rng.uniform(-0.2, 0.2)
        foot = Vector((math.cos(a) * 0.3, math.sin(a) * 0.3, 0.04))
        top = Vector((math.cos(a + 0.5) * 0.05, math.sin(a + 0.5) * 0.05, 0.38))
        mid = foot.lerp(top, 0.5)
        vk.cylinder(g, foot, mid, 0.04, 0.038, 5, kit.m("ember"), cap0=True, cap1=False)
        vk.cylinder(g, mid, top, 0.038, 0.03, 5, kit.m("wood"), col=lambda f, an: C((0.45, 0.38, 0.33), lerp(0.6, 1.0, f)), cap1=True, cap_mat=kit.m("ember"))
    apex = Vector((0, 0, 1.15))
    for k in range(3):
        a = 2 * math.pi * k / 3 + 0.5
        hewn(g, kit, trim, Vector((math.cos(a) * 0.62, math.sin(a) * 0.62, -0.1)), apex + Vector((math.cos(a), math.sin(a), 0)) * 0.03, 0.03, 0.022, rng, sides=4, rings=1, bow=0.01, cap1=True, slant=0.3, tint=(1.22, 1.08, 0.9))
    vk.rope(g, apex - Vector((0, 0, 0.1)), apex, 0.042, kit.m("rope"), segs=1, sides=6, col=C((0.8, 0.72, 0.56), 0.9))
    vk.rope(g, apex - Vector((0, 0, 0.05)), Vector((0, 0, 0.72)), 0.008, kit.m("rope"), segs=2)
    vk.lathe(g, [(0.0, 0.0), (0.12, 0.01), (0.17, 0.08), (0.16, 0.17), (0.12, 0.21), (0.13, 0.23), (0.1, 0.2)], 10, kit.m("clay"), lambda i, t, a: C((0.6, 0.45, 0.38), lerp(0.5, 0.9, t)), center=Vector((0, 0, 0.5)))
    hewn(g, kit, trim, Vector((0.55, 0.35, 0.07)), Vector((0.9, 0.0, 0.07)), 0.07, 0.065, rng, sides=5, rings=1, bow=0.0, cap0=True, cap1=True, tint=(1.1, 1.0, 0.86))
    kit.meta = {"radius": 0.8, "footprint": 0.6, "light": vk.to_godot(Vector((0, 0, 0.35))), "flame": vk.to_godot(Vector((0, 0, 0.1)))}
    return kit


def site_stake():
    """A plot peg with a ribbon tag (fields and plots are laid out with them)."""
    rng = random.Random(361)
    kit = WorkKit("site_stake", 0)
    g = kit.geo
    hewn(g, kit, Trim(), Vector((0, 0, -0.25)), Vector((0, 0, 0.55)), 0.03, 0.022, rng, sides=5, rings=1, bow=0.0, cap1=True, slant=0.5, tint=(1.22, 1.08, 0.9))
    vk.ribbon(g, Vector((0, 0.02, 0.48)), Vector((0.1, 0.1, -1)), 0.32, 0.06, kit.m("ribbon"), rng, tint=PAL["ochre"])
    kit.meta = {"radius": 0.12, "height": 0.55}
    return kit


BUILDERS = {"fence": fence, "fence_gate": fence_gate, "site_fire": site_fire, "site_stake": site_stake, "site_scaffold": site_scaffold, "granary": granary, "drying_shelter": drying_shelter, "lookout_tower": lookout_tower, "potter_yard": potter_yard, "weaver_shed": weaver_shed, "well": well, "canopy": canopy, "screen": screen, "fence_low": fence_low, "fence_low_gate": fence_low_gate, "site_poles": site_poles, "site_thatch": site_thatch}
FAR = ("granary", "drying_shelter", "lookout_tower", "potter_yard", "weaver_shed", "well")

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    vk.vc.reset()
    meta = {}
    for i in argv or list(BUILDERS):
        meta[i] = BUILDERS[i]().export()
        if i in FAR:
            meta[i + "_far"] = BUILDERS[i](far=True).export()
    vk.write_meta(meta)
