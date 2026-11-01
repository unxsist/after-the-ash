"""Villager meshes: bodies, clothes, hair and props built from lofted rings (plain numpy, no bpy).

Every vertex carries an atlas UV (atlas_layout.json), up to four bone weights (vrig.NAMES), a tint
slot (see MAT_*) and a carried-load id. Cloth pieces (skirts, mantles) also keep their ring grid so the
baker can push them out of the legs and arms and drape them on the ground.

Blender coordinates: Z up, the character faces -Y, its left is +X, origin between the feet.
"""
import json
import math
import os

import numpy as np

from vrig import IDX, Skeleton, norm

HERE = os.path.dirname(os.path.abspath(__file__))
ATLAS = json.load(open(os.path.join(HERE, "atlas_layout.json")))
ASIZE = ATLAS["size"]

# Tint slots (UV2.y = slot + 8 * load), read by the crowd shader.
MAT_SKIN, MAT_HAIR, MAT_A, MAT_B, MAT_C, MAT_NATURAL, MAT_FLOWER = 0, 1, 2, 3, 4, 5, 6
LOAD_NONE, LOAD_BASKET, LOAD_JAR, LOAD_WOOD = 0, 1, 2, 3

TAU = 2 * math.pi

# ------------------------------------------------------------------------------------- variants
# Proportions (m). leg = hip joint height, torso = pelvis to shoulder line, head = chin to crown.
BASE = dict(leg=0.90, pelvis_up=0.045, torso=0.46, neck=0.065, head=0.245, head_w=0.168, head_d=0.198,
            shoulder_w=0.185, hip_w=0.09, upper_arm=0.28, forearm=0.255, hand=0.16, ankle_h=0.075,
            foot=0.215, arm_out=9.0, braid_len=0.36, arm_r=0.043, thigh_r=0.074, chest_w=0.16,
            chest_d=0.105, waist_w=0.135, hip_r=0.165, bust=0.0)

VARIANTS = {
    "woman": dict(BASE, leg=0.87, torso=0.43, neck=0.068, head=0.24, head_w=0.16, head_d=0.19,
                  shoulder_w=0.17, hip_w=0.092, upper_arm=0.265, forearm=0.24, hand=0.15, arm_r=0.036,
                  thigh_r=0.07, chest_w=0.145, chest_d=0.1, waist_w=0.118, hip_r=0.172, bust=0.018,
                  foot=0.2, braid_len=0.42),
    "man": dict(BASE),
    "elder_woman": dict(BASE, leg=0.83, torso=0.41, neck=0.05, head=0.235, head_w=0.158, head_d=0.188,
                        shoulder_w=0.165, hip_w=0.092, upper_arm=0.255, forearm=0.235, hand=0.145,
                        arm_r=0.035, thigh_r=0.068, chest_w=0.15, chest_d=0.11, waist_w=0.135,
                        hip_r=0.17, bust=0.008, foot=0.195),
    "elder_man": dict(BASE, leg=0.88, torso=0.44, neck=0.055, head=0.245, shoulder_w=0.18,
                      upper_arm=0.275, forearm=0.25, arm_r=0.04, thigh_r=0.07, chest_w=0.155,
                      chest_d=0.11, waist_w=0.14, foot=0.21),
    "girl": dict(BASE, leg=0.55, pelvis_up=0.03, torso=0.31, neck=0.04, head=0.215, head_w=0.15,
                 head_d=0.175, shoulder_w=0.125, hip_w=0.062, upper_arm=0.18, forearm=0.165, hand=0.105,
                 ankle_h=0.055, foot=0.15, arm_r=0.029, thigh_r=0.05, chest_w=0.105, chest_d=0.08,
                 waist_w=0.098, hip_r=0.115, braid_len=0.24),
    "boy": dict(BASE, leg=0.59, pelvis_up=0.03, torso=0.33, neck=0.042, head=0.22, head_w=0.152,
                head_d=0.178, shoulder_w=0.135, hip_w=0.066, upper_arm=0.19, forearm=0.175, hand=0.11,
                ankle_h=0.057, foot=0.16, arm_r=0.031, thigh_r=0.053, chest_w=0.115, chest_d=0.083,
                waist_w=0.105, hip_r=0.118),
}


# Stylisation: bigger heads and hands, sturdier limbs read better from 15-150 m.
for _name, _P in VARIANTS.items():
    _k = 1.08 if _name in ("girl", "boy") else 1.13
    for _key in ("head", "head_w", "head_d"):
        _P[_key] *= _k
    _P["arm_r"] *= 1.15
    _P["thigh_r"] *= 1.08
    _P["hand"] *= 1.12


def rect(name):
    return ATLAS["rects"][name]


def uv_in(r, fu, fv):
    if isinstance(r, str):
        r = rect(r)
    x, y, w, h = r
    fu = min(max(fu, 0.0), 1.0)
    fv = min(max(fv, 0.0), 1.0)
    # half a texel inset so bilinear filtering never reads the neighbouring rect
    u = (x + 0.5 + fu * (w - 1.0)) / ASIZE
    v = (y + 0.5 + fv * (h - 1.0)) / ASIZE
    return (u, 1.0 - v)


def sub_rect(name, cell, cells=2):
    x, y, w, h = rect(name)
    cw, ch = w / cells, h / cells
    return [x + cell[0] * cw, y + cell[1] * ch, cw, ch]


# ------------------------------------------------------------------------------------- mesh

class VMesh:
    def __init__(self):
        self.co, self.uv, self.w, self.mat, self.load, self.grp = [], [], [], [], [], []
        self.faces = []
        self.cloth = []  # dicts: grid (rings x cols vertex ids), colliders, hang
        self.parts = {}  # name -> (first vertex, end)
        self._grp = 0

    def new_group(self):
        self._grp += 1
        return self._grp

    def vert(self, co, uv, w, mat, grp, load=0):
        self.co.append(np.asarray(co, float))
        self.uv.append(uv)
        tot = sum(x for _, x in w)
        self.w.append([(IDX[b] if isinstance(b, str) else b, x / tot) for b, x in w if x > 1e-4])
        self.mat.append(mat)
        self.load.append(load)
        self.grp.append(grp)
        return len(self.co) - 1

    def tri_count(self):
        return sum(len(f) - 2 for f in self.faces)


def zblend(z, stops):
    """Weights blending linearly between (z, bone) stops (ascending z)."""
    if z <= stops[0][0]:
        return [(stops[0][1], 1.0)]
    for (z0, b0), (z1, b1) in zip(stops, stops[1:]):
        if z <= z1:
            t = (z - z0) / max(z1 - z0, 1e-6)
            t = t * t * (3 - 2 * t)
            return [(b0, 1 - t), (b1, t)]
    return [(stops[-1][1], 1.0)]


def merge(*ws):
    out = {}
    for wlist, k in ws:
        for b, x in wlist:
            out[b] = out.get(b, 0.0) + x * k
    return list(out.items())


def loft(m, rings, segs, r, mat, wfn, grp=None, vs=None, u_range=(0.0, 1.0), closed=True,
         cap_start=None, cap_end=None, outward=None, load=0, uvfn=None):
    """Quads between rings of points. rings: callables theta -> point. Returns the vertex grid.

    vs: v per ring inside the rect (0 = top). cap_start/cap_end: (center point, uv) fans.
    outward: callable(point, ring index) -> outward vector used to orient the faces (default: from
    the ring's centroid). uvfn(i, j, theta, p) -> uv overrides the rect mapping.
    """
    grp = grp if grp is not None else m.new_group()
    n = len(rings)
    vs = vs if vs is not None else [i / max(n - 1, 1) for i in range(n)]
    cols = segs + 1
    grid = np.zeros((n, cols), int)
    pts = []
    for i, ring in enumerate(rings):
        row = []
        for j in range(cols):
            fu = j / segs
            th = TAU * (u_range[0] + (u_range[1] - u_range[0]) * fu)
            p = np.asarray(ring(th), float)
            row.append(p)
            uv = uvfn(i, j, th, p) if uvfn else uv_in(r, fu, vs[i])
            grid[i, j] = m.vert(p, uv, wfn(i, th, p), mat, grp, load)
        pts.append(row)
    faces = []
    for i in range(n - 1):
        for j in range(segs):
            faces.append((grid[i, j], grid[i, j + 1], grid[i + 1, j + 1], grid[i + 1, j]))
    # orientation from a middle quad
    mi = max(0, (n - 1) // 2 - (0 if n > 2 else 0))
    mi = min(mi, n - 2)
    flip_votes = 0
    for j in range(0, segs, max(1, segs // 4)):
        a, b, c = (m.co[x] for x in (grid[mi, j], grid[mi, j + 1], grid[mi + 1, j + 1]))
        nrm = np.cross(b - a, c - a)
        cen = np.mean([pts[mi][k] for k in range(segs)], axis=0)
        out = outward(a, mi) if outward else a - cen
        flip_votes += 1 if np.dot(nrm, out) < 0 else -1
    flip = flip_votes > 0
    if flip:
        faces = [tuple(reversed(f)) for f in faces]
    m.faces += faces

    def cap(row, spec, at_start):
        cpt, cuv = spec
        cw = wfn(row, 0.0, np.asarray(cpt, float))
        c = m.vert(cpt, cuv, cw, mat, grp, load)
        fs = []
        for j in range(segs):
            a, b = grid[row, j], grid[row, j + 1]
            fs.append((c, b, a) if at_start else (c, a, b))
        if flip:
            fs = [tuple(reversed(f)) for f in fs]
        m.faces.extend(fs)

    if cap_start:
        cap(0, cap_start, True)
    if cap_end:
        cap(n - 1, cap_end, False)
    return grid


def hring(c, rx, ry, shape=None, front=0.0):
    """Horizontal ring around center c: theta 0 = back (+Y), pi/2 = left (+X), pi = front (-Y).
    shape(theta) scales the radius; front pushes the front half forward (busts, bellies)."""
    c = np.asarray(c, float)

    def f(th):
        k = shape(th) if shape else 1.0
        x = math.sin(th) * rx * k
        y = math.cos(th) * ry * k
        if front and y < 0:
            y -= front * (-math.cos(th)) ** 2
        return c + np.array([x, y, 0.0])
    return f


def tube_ring(c, d, r, ref=(0, 1, 0), squash=1.0):
    """Ring perpendicular to direction d around c (theta 0 toward `ref`)."""
    c = np.asarray(c, float)
    d = norm(d)
    e1 = np.asarray(ref, float) - np.dot(ref, d) * d
    e1 = norm(e1) if np.linalg.norm(e1) > 1e-6 else norm(np.cross(d, [1, 0, 0]))
    e2 = np.cross(d, e1)

    def f(th):
        return c + e1 * (r * math.cos(th)) + e2 * (r * squash * math.sin(th))
    return f


def limb_weights(a_bone, b_bone, t_joint, blend=0.12):
    def w(t):
        k = min(max((t - (t_joint - blend)) / (2 * blend), 0.0), 1.0)
        k = k * k * (3 - 2 * k)
        return [(a_bone, 1 - k), (b_bone, k)]
    return w


# ------------------------------------------------------------------------------------- body parts

class Builder:
    def __init__(self, variant):
        self.variant = variant
        self.P = VARIANTS[variant]
        self.sk = Skeleton(self.P)
        self.m = VMesh()

    def j(self, name):
        return self.sk.r(name)

    # ---- head, face, hair
    def head_geom(self):
        P = self.P
        hp = self.j("head")
        a, b, c = P["head_w"] / 2, P["head_d"] / 2, P["head"] / 2
        center = hp + np.array([0.0, -0.012, c * 0.62])
        return center, a, b, c

    def head(self):
        m, P = self.m, self.P
        center, a, b, c = self.head_geom()
        segs, nrings = 14, 10
        face_rect = rect("face_" + self.variant)
        z_hair = c * 0.62  # hairline (relative to the center) where the face texture starts
        z_chin = -c * 1.0

        def shape_pt(phi, th):
            z = math.sin(phi) * c
            ring = math.cos(phi)
            x = math.sin(th) * a * ring
            y = math.cos(th) * b * ring
            # jaw tapers, chin comes forward a touch
            if z < 0:
                k = (-z / c)
                x *= 1 - 0.32 * k ** 1.6
                y *= 1 - 0.18 * k ** 1.6 if y > 0 else 1 - 0.06 * k
            if y < 0:  # flatter face
                y *= 0.9
            else:  # rounder back of the skull
                y *= 1.06 if z > -0.2 * c else 1.0
            # nose ridge and brow
            dth = (th - math.pi)
            nose = math.exp(-(dth / 0.22) ** 2) * math.exp(-((z + 0.12 * c) / (0.22 * c)) ** 2)
            y -= nose * 0.022 * (P["head"] / 0.245)
            # eye sockets
            eye = math.exp(-((abs(dth) - 0.45) / 0.2) ** 2) * math.exp(-((z - 0.1 * c) / (0.13 * c)) ** 2)
            y += eye * 0.006
            return center + np.array([x, y, z])

        phis = [-math.pi / 2 + math.pi * (i + 1) / (nrings + 1) for i in range(nrings)]
        rings = [(lambda th, ph=ph: shape_pt(ph, th)) for ph in phis]

        def uvfn(i, j, th, p):
            rel = p - center
            fu = 0.5 + rel[0] / (2 * a) * 0.98
            fv = (z_hair - rel[2]) / (z_hair - z_chin)
            if rel[1] > b * 0.25:
                fu = 0.03 if rel[0] > 0 else 0.97
                fv = min(max(fv, 0.15), 0.6)
            return uv_in(face_rect, fu, fv)

        hw = [("head", 1.0)]
        grid = loft(m, rings, segs, face_rect, MAT_SKIN, lambda i, th, p: hw, uvfn=uvfn,
                    cap_start=(center + np.array([0, -b * 0.05, -c * 0.98]), uv_in(face_rect, 0.5, 1.0)),
                    cap_end=(center + np.array([0, 0, c]), uv_in(face_rect, 0.5, 0.0)),
                    outward=lambda p, i: p - center)
        # ears: small flattened bumps
        for sx in (1, -1):
            ec = center + np.array([sx * a * 0.97, 0.01, -0.05 * c])
            ear = [tube_ring(ec + np.array([sx * 0.004 * k, 0, 0]), (sx, 0, 0), r, ref=(0, 0, 1), squash=0.6)
                   for k, r in ((0, 0.022), (2.2, 0.018))]
            loft(m, ear, 5, face_rect, MAT_SKIN, lambda i, th, p: hw,
                 uvfn=lambda i, j, th, p: uv_in(face_rect, 0.02 if sx > 0 else 0.98, 0.45),
                 cap_end=(ec + np.array([sx * 0.012, 0, 0]), uv_in(face_rect, 0.02 if sx > 0 else 0.98, 0.45)),
                 outward=lambda p, i, ec=ec: p - ec)
        return grid

    def hair_cap(self, hair_rect, front=0.58, side=0.1, back=-0.55, thick=1.07, top_puff=0.012, segs=14):
        """A dome of hair over the skull from a hairline (heights relative to the head's half
        height: front of the forehead, above the ears, the nape) up to the crown."""
        m = self.m
        center, a, b, c = self.head_geom()
        aa, bb, cc = a * thick, b * thick, c * thick + top_puff

        def z_line(th):
            # th: 0 back, pi front
            f = 0.5 - 0.5 * math.cos(th)  # 0 back .. 1 front
            s = abs(math.sin(th))
            z_fb = back + (front - back) * f ** 1.5
            return (z_fb * (1 - s * 0.6) + side * s * 0.6) * c

        def pt(t, th):
            z0 = z_line(th)
            z = z0 + (cc - z0) * (1 - (1 - t) ** 1.6) * 0.999
            k = math.sqrt(max(0.0, 1 - (z / cc) ** 2))
            x = math.sin(th) * aa * k
            y = math.cos(th) * bb * k * (0.92 if math.cos(th) < 0 else 1.06)
            return center + np.array([x, y, z])

        ts = [0.0, 0.2, 0.45, 0.7, 0.9]
        rings = [(lambda th, t=t: pt(t, th)) for t in ts]
        vs = [1.0 - t * 0.9 for t in ts]
        hw = [("head", 1.0)]
        return loft(m, rings, segs, hair_rect, MAT_HAIR, lambda i, th, p: hw, vs=vs,
                    cap_end=(center + np.array([0, 0.005, cc]), uv_in(hair_rect, 0.5, 0.0)),
                    outward=lambda p, i: p - center)

    def locks(self, hair_rect, length=0.11, z0=0.25, n=1, spread=0.0):
        """Loose locks of hair falling at the temples, in front of the ears."""
        center, a, b, c = self.head_geom()
        for sx in (1, -1):
            for k in range(n):
                top = center + np.array([sx * a * (1.0 + 0.02 * k), -b * (0.42 - spread * k), c * z0])
                pts = [top, top + np.array([sx * 0.012, -0.004, -length * 0.5]), top + np.array([sx * 0.006, 0.006, -length])]
                prop_tube(self.m, "head", np.zeros(3), pts, [0.018, 0.014, 0.004], hair_rect, MAT_HAIR, segs=4,
                          cap=False, ref=(0, 1, 0))

    def bun(self, pos, r, hair_rect, bone="head", segs=8, rings=5):
        m = self.m
        pos = np.asarray(pos, float)
        rs = []
        for i in range(rings):
            ph = -math.pi / 2 + math.pi * (i + 1) / (rings + 1)
            rs.append(tube_ring(pos + np.array([0, 0, math.sin(ph) * r]), (0, 0, 1), r * math.cos(ph)))
        loft(m, rs, segs, hair_rect, MAT_HAIR, lambda i, th, p: [(bone, 1.0)],
             cap_start=(pos - np.array([0, 0, r]), uv_in(hair_rect, 0.5, 1.0)),
             cap_end=(pos + np.array([0, 0, r]), uv_in(hair_rect, 0.5, 0.0)),
             outward=lambda p, i: p - pos)

    def braid(self, length_scale=1.0, r0=0.034):
        m = self.m
        b1, b2, b3 = self.j("braid1"), self.j("braid2"), self.j("braid3")
        tip = b3 + (b3 - b2) * 0.9
        pts = [b1 + np.array([0, -0.01, 0.02]), b1, (b1 + b2) / 2, b2, (b2 + b3) / 2, b3, (b3 + tip) / 2, tip]
        n = 13
        rings, wl = [], []
        for i in range(n):
            t = i / (n - 1)
            f = t * (len(pts) - 1)
            k = min(int(f), len(pts) - 2)
            p = pts[k] + (pts[k + 1] - pts[k]) * (f - k)
            d = pts[k + 1] - pts[k]
            bulge = 1.0 + 0.16 * math.cos(i * math.pi)  # braided lobes
            r = r0 * (1.0 - 0.45 * t) * bulge
            if i == n - 2:
                r = r0 * 0.6  # tie
            if i == n - 1:
                r = r0 * 0.75  # tassel end
            rings.append(tube_ring(p, d, r, ref=(0, 1, 0)))
            seg = f / (len(pts) - 1) * 3.0  # 0..3 along braid bones
            if seg < 0.35:
                wl.append([("head", 1.0)])
            elif seg < 1.0:
                wl.append([("head", 1 - (seg - 0.35) / 0.65), ("braid1", (seg - 0.35) / 0.65)])
            elif seg < 2.0:
                wl.append([("braid1", 2.0 - seg), ("braid2", seg - 1.0)])
            else:
                wl.append([("braid2", max(0.0, 3.0 - seg)), ("braid3", min(1.0, seg - 2.0))])
        loft(m, rings, 6, "braid", MAT_HAIR, lambda i, th, p: wl[i],
             cap_end=(tip + (tip - b3) * 0.15, uv_in("braid", 0.5, 1.0)))
        return pts

    def flower(self, pos, normal, size, bone_w, kind="blossom_pink", spin=0.0):
        """Five-petal blossom: a raised center and petal tips (UV-mapped onto an atlas blossom)."""
        m = self.m
        n = norm(normal)
        e1 = norm(np.cross(n, [0, 0, 1]) if abs(n[2]) < 0.9 else np.cross(n, [1, 0, 0]))
        e2 = np.cross(n, e1)
        r = sub_rect("ornament", ATLAS["ornament_cells"][kind])
        g = m.new_group()
        c = m.vert(pos + n * size * 0.25, uv_in(r, 0.5, 0.5), bone_w, MAT_FLOWER, g)
        ring = []
        for k in range(10):
            ang = spin + k * TAU / 10
            rad = size * (1.0 if k % 2 == 0 else 0.55)
            p = pos + (e1 * math.cos(ang) + e2 * math.sin(ang)) * rad
            fu = 0.5 + 0.48 * math.cos(ang) * (rad / size)
            fv = 0.5 - 0.48 * math.sin(ang) * (rad / size)
            ring.append(m.vert(p, uv_in(r, fu, fv), bone_w, MAT_FLOWER, g))
        for k in range(10):
            m.faces.append((c, ring[k], ring[(k + 1) % 10]))
        # back side (seen from behind the head): its own vertices, so normals don't cancel
        g2 = m.new_group()
        c2 = m.vert(pos - n * size * 0.05, uv_in(r, 0.5, 0.5), bone_w, MAT_FLOWER, g2)
        ring2 = [m.vert(m.co[v] - n * 0.002, m.uv[v], bone_w, MAT_FLOWER, g2) for v in ring]
        for k in range(10):
            m.faces.append((c2, ring2[(k + 1) % 10], ring2[k]))

    def leaf_card(self, pos, d, side, length, width, bone_w):
        m = self.m
        r = sub_rect("ornament", ATLAS["ornament_cells"]["leaf"])
        d = norm(d)
        s = norm(side)
        g = m.new_group()
        nrm = norm(np.cross(d, s))
        for side_k, gg in ((1, g), (-1, m.new_group())):
            off = nrm * 0.001 * side_k
            a = m.vert(pos + off, uv_in(r, 0.5, 1.0), bone_w, MAT_FLOWER, gg)
            b = m.vert(pos + d * length * 0.5 + s * width + off, uv_in(r, 0.05, 0.5), bone_w, MAT_FLOWER, gg)
            c = m.vert(pos + d * length + off, uv_in(r, 0.5, 0.0), bone_w, MAT_FLOWER, gg)
            e = m.vert(pos + d * length * 0.5 - s * width + off, uv_in(r, 0.95, 0.5), bone_w, MAT_FLOWER, gg)
            m.faces += [(a, b, c), (a, c, e)] if side_k > 0 else [(a, c, b), (a, e, c)]

    def neck(self):
        P = self.P
        n0, h0 = self.j("neck"), self.j("head")
        r = P["head_w"] * 0.27
        rings = [tube_ring(n0 + np.array([0, 0, -0.03]), (0, 0, 1), r * 1.2),
                 tube_ring(n0 + np.array([0, 0, 0.02]), (0, 0, 1), r),
                 tube_ring(h0 + np.array([0, 0.0, 0.02]), (0, 0, 1), r * 0.95)]
        z0, z1 = n0[2], h0[2]
        loft(self.m, rings, 8, "skin", MAT_SKIN,
             lambda i, th, p: zblend(p[2], [(z0 - 0.02, "chest"), (z0 + 0.02, "neck"), (z1 + 0.01, "head")]))

    # ---- torso and clothes
    def torso_stops(self):
        j = self.j
        return [(j("pelvis")[2] - 0.05, "pelvis"), (j("spine")[2], "spine"), (j("chest")[2] + 0.02, "chest"),
                (j("neck")[2] + 0.02, "neck")]

    def torso(self, r="cloth_top", mat=MAT_B, bottom=None, grow=0.0, segs=12, open_front=False,
              shoulder_cover=True):
        """Torso shell from the crotch (or `bottom`) to the neck. grow = extra radius (layers)."""
        P, j = self.P, self.j
        pel, sp, ch, nk = j("pelvis")[2], j("spine")[2], j("chest")[2], j("neck")[2]
        sh_z = nk - 0.01
        hw = P["hip_r"]
        levels = [
            (pel - 0.075, hw * 0.78, P["chest_d"] * 0.8, 0.0),
            (pel, hw, P["chest_d"] * 0.98, 0.0),
            (sp, P["waist_w"], P["chest_d"] * 0.86, 0.0),
            (ch - 0.02, P["chest_w"], P["chest_d"], P["bust"]),
            (sh_z - 0.075, P["chest_w"] * 1.04, P["chest_d"] * 0.95, P["bust"] * 0.4),
            (sh_z - 0.025, P["shoulder_w"] * (0.98 if shoulder_cover else 0.85), P["chest_d"] * 0.78, 0.0),
            (sh_z + 0.012, P["head_w"] * 0.42, P["head_w"] * 0.34, 0.0),
        ]
        if bottom is not None:
            levels = [lv for lv in levels if lv[0] >= bottom - 1e-6]
            if levels[0][0] > bottom + 1e-6:
                levels.insert(0, (bottom, levels[0][1], levels[0][2], 0.0))
        rings, vs = [], []
        ztop, zbot = levels[-1][0], levels[0][0]
        for z, rxx, ryy, bust in levels:
            def shp(th, z=z):
                # shoulders: square the top rings (wider sideways, slope down)
                return 1.0
            rings.append(hring((0, 0.004, z), rxx + grow, ryy + grow, shp, front=bust))
            vs.append(0.06 + 0.78 * (ztop - z) / (ztop - zbot))
        stops = self.torso_stops()

        def wfn(i, th, p):
            w = zblend(p[2], stops)
            # shoulder line follows the clavicles
            if p[2] > sh_z - 0.09:
                k = min(1.0, (p[2] - (sh_z - 0.09)) / 0.06) * min(1.0, abs(p[0]) / (P["shoulder_w"] * 0.8))
                side = "clav_L" if p[0] > 0 else "clav_R"
                w = merge((w, 1 - k * 0.7), ([(side, 1.0)], k * 0.7))
            return w
        u_range = (0.0, 1.0)
        if open_front:
            u_range = (-0.42, 0.42)  # theta 0 = back: an open front
        grid = loft(self.m, rings, segs, r, mat, wfn, vs=vs, u_range=u_range,
                    cap_start=None if bottom is not None else ((0, 0.004, zbot - 0.012), uv_in(r, 0.5, 0.9)),
                    outward=lambda p, i: p - np.array([0, 0.004, p[2]]))
        return grid

    def skirt(self, z_top, z_hem, r_top, r_hem, r="cloth_skirt", mat=MAT_A, segs=16, n=8,
              thigh_follow=0.35, front_push=0.0, inner=True, sides=1.0):
        """A flared skirt / robe from z_top down to z_hem. The baker pushes it out of the legs."""
        P, j = self.P, self.j
        pel = j("pelvis")
        rings, vs = [], []
        dz = z_top - z_hem
        for i in range(n):
            t = i / (n - 1)
            z = z_top - dz * t
            rr = r_top + (r_hem - r_top) * (t ** 0.8)
            ry = rr * (0.8 + 0.12 * t)
            # soft folds that deepen toward the hem
            fold = lambda th, t=t: 1.0 + 0.045 * t ** 1.3 * math.sin(7 * th + 0.6) + 0.02 * t * math.sin(13 * th + 2.0)
            rings.append(hring((0, 0.01, z), rr * sides, ry, shape=fold, front=front_push * t))
            vs.append(0.02 + 0.96 * t)
        if inner:
            # a rolled hem: back up on the inside, so low views never look into a paper-thin tube
            rings.append(hring((0, 0.01, z_hem + 0.012), (r_hem - 0.012) * sides, (r_hem - 0.012) * 0.92 * 0.9))
            vs.append(0.99)
            rings.append(hring((0, 0.01, z_hem + 0.11), (r_hem - 0.04) * sides, (r_hem - 0.04) * 0.8))
            vs.append(0.9)
        hip_z = j("thigh_L")[2]

        def wfn(i, th, p):
            depth = min(1.0, max(0.0, (hip_z - p[2]) / max(hip_z - z_hem, 0.1)))
            side = math.sin(th)  # +1 left, -1 right
            k = thigh_follow * depth * abs(side) ** 0.7
            w = [("pelvis", 1.0 - k)]
            if p[2] > j("spine")[2] - 0.02:
                w = zblend(p[2], [(pel[2], "pelvis"), (j("spine")[2] + 0.04, "spine")])
            if k > 0:
                w = merge((w, 1.0), ([("thigh_L" if side > 0 else "thigh_R", 1.0)], k / (1.0 - k + 1e-6)))
            return w
        grid = loft(self.m, rings, segs, r, mat, wfn, vs=vs,
                    outward=lambda p, i: p - np.array([0, 0.01, p[2]]))
        self.m.cloth.append(dict(grid=grid[:n], kind="skirt", inner=grid[n:] if inner else None,
                                 z_top=z_top, hang=True))
        return grid

    def mantle(self, z_bottom, r="shawl", mat=MAT_B, segs=12, spread=1.0, open_front=0.0, front_drop=0.0,
               back_drop=0.0, side_lift=0.05):
        """A shawl / stole over the shoulders: snug at the collar, rounding over the shoulders and upper
        arms. open_front (radians) leaves a V opening at the front with two panels hanging down;
        front_drop / back_drop lengthen the front panels and the back. Double sided."""
        P, j = self.P, self.j
        nk = j("neck")[2]
        sh_z = nk - 0.01
        cover = (P["shoulder_w"] + P["arm_r"] * 1.15 + 0.014) * spread
        dep = P["chest_d"] * 1.16 + P["bust"] * 0.8
        levels = [
            # (z, half width, half depth, share of the hem shaping)
            (sh_z + 0.04, P["head_w"] * 0.46, P["head_w"] * 0.4, 0.0),
            (sh_z + 0.02, P["shoulder_w"] * 0.58, P["chest_d"] * 0.88, 0.0),
            (sh_z - 0.008, P["shoulder_w"] * 0.84, P["chest_d"] * 1.0, 0.1),
            (sh_z - 0.045, cover * 0.94, dep * 0.96, 0.25),
            (sh_z - 0.095, cover, dep, 0.4),
        ]
        n_extra = 2
        last = levels[-1]
        for k in range(1, n_extra + 1):
            t = k / n_extra
            levels.append((last[0] + (z_bottom - last[0]) * t, cover * (1.0 + 0.06 * t), dep * (1.0 + 0.08 * t),
                           0.4 + 0.6 * t))
        ztop, zb = levels[0][0], levels[-1][0]
        u_range = (0.0, 1.0)
        if open_front > 0:
            g = open_front / TAU
            u_range = (0.5 + g, 1.5 - g)

        def ring(z, rxx, ryy, dk, inset=0.0):
            def f(th):
                side = abs(math.sin(th))
                front = max(0.0, -math.cos(th))
                back = max(0.0, math.cos(th))
                zz = z + dk * (side_lift * side ** 1.5 - front_drop * front ** 0.7 - back_drop * back ** 2)
                # the open edges of the front panels hang straight down
                fold = 1.0 + 0.04 * dk * math.sin(9 * th + 1.3)
                x = math.sin(th) * (rxx * fold - inset)
                y = math.cos(th) * (ryy * fold - inset)
                return np.array([x, 0.008 + y, zz])
            return f
        rings = [ring(*lv) for lv in levels]
        inner = [ring(*lv, inset=0.007) for lv in levels]
        vs = [0.03 + 0.95 * (ztop - lv[0]) / (ztop - zb) for lv in levels]

        def wfn(i, th, p):
            w = zblend(p[2], [(j("spine")[2], "spine"), (j("chest")[2], "chest"), (nk + 0.02, "neck")])
            side = math.sin(th)
            k = 0.5 * max(0.0, abs(side) - 0.4) / 0.6 * min(1.0, max(0.0, (sh_z - p[2]) / 0.08))
            if k > 0:
                w = merge((w, 1 - k), ([("clav_L" if side > 0 else "clav_R", 1.0)], k))
            return w
        axis = lambda p, i: p - np.array([0, 0.008, p[2]])
        grid = loft(self.m, rings, segs, r, mat, wfn, vs=vs, u_range=u_range, outward=axis)
        grid_in = loft(self.m, inner, segs, r, mat, wfn, vs=vs, u_range=u_range,
                       outward=lambda p, i: -axis(p, i))
        self.m.cloth.append(dict(grid=grid, kind="mantle", inner=None, z_top=ztop, hang=False))
        self.m.cloth.append(dict(grid=grid_in, kind="mantle", inner=None, z_top=ztop, hang=False))
        return grid

    def sash(self, z, width=0.06, grow=0.012, r="sash", mat=MAT_C, tails=True, segs=12, knot_side=1):
        P, j = self.P, self.j
        rr = self.waist_radius(z) + grow
        ry = rr * 0.8
        rings = [hring((0, 0.008, z + width / 2), rr, ry), hring((0, 0.008, z + width * 0.1), rr + 0.006, ry + 0.006),
                 hring((0, 0.008, z - width / 2), rr + 0.004, ry + 0.004)]
        stops = self.torso_stops()
        loft(self.m, rings, segs, r, mat, lambda i, th, p: zblend(p[2], stops), vs=[0.05, 0.5, 0.95])
        if tails:
            # two hanging ends at the front, beside the knot
            for k, (dx, ln) in enumerate(((0.035, 0.28), (0.075, 0.22))):
                x = knot_side * (rr * 0.55 + dx * 0.4)
                top = np.array([x, -ry * 0.98 - 0.01, z - width * 0.2])
                bot = top + np.array([knot_side * 0.03 * k, -0.03, -ln * (P["leg"] / 0.9)])
                w0 = 0.022
                for face_side in (1, -1):
                    g = self.m.new_group()
                    vids = []
                    for t in np.linspace(0, 1, 4):
                        p = top + (bot - top) * t + np.array([0, 0.002 * face_side, 0])
                        wt = [("pelvis", 1 - 0.5 * t), ("thigh_L" if knot_side > 0 else "thigh_R", 0.5 * t)]
                        for sgn in (-1, 1):
                            q = p + np.array([sgn * w0, 0, 0])
                            vids.append(self.m.vert(q, uv_in(r, 0.25 + 0.5 * (sgn > 0), 0.1 + 0.8 * t), wt, mat, g))
                    for t in range(3):
                        a, b, c, d = vids[t * 2], vids[t * 2 + 1], vids[t * 2 + 3], vids[t * 2 + 2]
                        self.m.faces.append((a, b, c, d) if face_side < 0 else (d, c, b, a))
            # knot
            kc = np.array([knot_side * rr * 0.55, -ry - 0.012, z])
            self.bun(kc, 0.022, r, bone="spine", segs=6, rings=3)

    def waist_radius(self, z):
        P, j = self.P, self.j
        pel, sp = j("pelvis")[2], j("spine")[2]
        t = min(max((z - pel) / (sp - pel), 0.0), 1.0)
        return P["hip_r"] + (P["waist_w"] - P["hip_r"]) * t

    # ---- limbs
    def arm(self, side, sleeve=None, sleeve_to=0.0, bare=True, segs=7):
        """Skin arm (shoulder to wrist) and hand. sleeve: (rect, mat, cuff t in 0..2 along
        upper arm 0..1 and forearm 1..2, flare)."""
        P, j, m = self.P, self.j, self.m
        s = side
        sh, el, wr = j("arm_" + s), j("fore_" + s), j("hand_" + s)
        r0 = P["arm_r"]
        up_w = limb_weights("arm_" + s, "fore_" + s, 1.0, 0.18)
        clav = "clav_" + s

        def path(t):
            if t <= 1.0:
                return sh + (el - sh) * t, el - sh
            return el + (wr - el) * (t - 1.0), wr - el

        def radius(t):
            if t < 0.15:
                return r0 * (1.15 - 0.15 * t / 0.15)
            if t <= 1.0:
                return r0 * (1.0 - 0.12 * (t - 0.15) / 0.85)
            return r0 * (0.88 - 0.22 * (t - 1.0))

        def wts(t):
            if t < 0.12:
                return merge((up_w(t), 1 - (0.12 - t) / 0.12 * 0.4), ([(clav, 1.0)], (0.12 - t) / 0.12 * 0.4))
            if t > 1.92:
                k = (t - 1.92) / 0.08
                return [("fore_" + s, 1 - k * 0.5), ("hand_" + s, k * 0.5)]
            return up_w(t)
        if bare:
            ts = [0.0, 0.3, 0.75, 1.0, 1.25, 1.65, 2.0]
            t0 = 0.0
            if sleeve and sleeve[2] < 2.0:
                ts = [t for t in ts if t >= sleeve[2] - 0.1]
                t0 = ts[0]
            rings = [tube_ring(path(t)[0], path(t)[1], radius(t), ref=(0, 1, 0)) for t in ts]
            vs = [0.1 + 0.8 * (t - t0) / max(2.0 - t0, 0.1) for t in ts]
            loft(m, rings, segs, "skin", MAT_SKIN, lambda i, th, p: wts(ts[i]), vs=vs,
                 cap_start=(path(t0)[0] + norm(path(t0)[1]) * -0.01, uv_in("skin", 0.5, 0.1)) if t0 == 0 else None)
        if sleeve:
            srect, smat, cuff, flare = sleeve
            ts = [0.0, 0.35, 0.7, 1.0, 1.3, 1.65, 2.0]
            ts = [t for t in ts if t < cuff - 0.05] + [cuff]
            rings = [tube_ring(path(t)[0], path(t)[1], radius(t) * (1.32 + flare * (t / max(cuff, 0.1)) ** 2) + 0.006,
                               ref=(0, 1, 0)) for t in ts]
            vs = [0.05 + 0.85 * t / cuff for t in ts]
            # a turned-back cuff
            ct, cd = path(cuff)
            rings.append(tube_ring(ct + norm(cd) * -0.012, cd, radius(cuff) * (1.1 + flare), ref=(0, 1, 0)))
            vs.append(0.99)
            ts2 = ts + [cuff]
            loft(m, rings, segs, srect, smat, lambda i, th, p: wts(ts2[i]), vs=vs,
                 cap_start=(sh + np.array([0, 0, 0.01]), uv_in(srect, 0.5, 0.05)))
        self.hand(s)

    def hand(self, s, segs=6):
        P, j, m = self.P, self.j, self.m
        wr = j("hand_" + s)
        fo = j("fore_" + s)
        d = norm(wr - fo)
        sx = 1 if s == "L" else -1
        L = P["hand"]
        r = P["arm_r"] * 0.7
        # palm faces inward (toward the body), the thumb forward
        side = norm(np.cross(d, [0, -1, 0])) * sx
        prof = [(0.0, 0.85, 0.6), (0.2, 1.0, 0.55), (0.5, 1.12, 0.48), (0.8, 0.95, 0.42), (1.0, 0.55, 0.3)]
        rings = []
        for t, wk, dk in prof:
            c = wr + d * (L * t)
            rings.append(lambda th, c=c, wk=wk, dk=dk: c + np.array([0, -1.0, 0]) * (r * wk * 1.15 * math.cos(th))
                         + side * (r * dk * 1.3 * math.sin(th)))
        hw = [("hand_" + s, 1.0)]
        loft(m, rings, segs, "skin", MAT_SKIN, lambda i, th, p: hw, vs=[0.2, 0.35, 0.5, 0.7, 0.9],
             cap_end=(wr + d * (L * 1.04), uv_in("skin", 0.5, 0.95)),
             cap_start=(wr - d * 0.005, uv_in("skin", 0.5, 0.2)))
        # thumb
        tb = wr + d * (L * 0.25) + np.array([0, -1.0, 0]) * r * 0.9
        td = norm(d * 0.7 + np.array([0, -0.6, 0]))
        rings = [tube_ring(tb, td, r * 0.42), tube_ring(tb + td * L * 0.38, td, r * 0.3)]
        loft(m, rings, 5, "skin", MAT_SKIN, lambda i, th, p: hw, cap_end=(tb + td * L * 0.48, uv_in("skin", 0.5, 0.9)))

    def leg(self, side, top_t=0.0, bottom_t=1.0, r="skin", mat=MAT_SKIN, grow=0.0, segs=7, cuff=False,
            flare=0.0):
        """A leg tube from the hip (t=0) over the knee (t=0.5) to the ankle (t=1)."""
        P, j, m = self.P, self.j, self.m
        s = side
        hip, kn, an = j("thigh_" + s), j("shin_" + s), j("foot_" + s)
        r0 = P["thigh_r"]

        def path(t):
            if t <= 0.5:
                return hip + (kn - hip) * (t / 0.5), kn - hip
            return kn + (an - kn) * ((t - 0.5) / 0.5), an - kn

        def radius(t):
            if t <= 0.5:
                return r0 * (1.0 - 0.38 * t / 0.5)
            u = (t - 0.5) / 0.5
            calf = math.exp(-((u - 0.3) / 0.25) ** 2) * 0.12
            return r0 * (0.62 - 0.22 * u + calf)

        def wts(t):
            w = limb_weights("thigh_" + s, "shin_" + s, 0.5, 0.07)(t)
            if t < 0.08:
                w = merge((w, 0.6 + 5 * t), ([("pelvis", 1.0)], 0.4 - 5 * t))
            if t > 0.95:
                w = merge((w, 1.0), ([("foot_" + s, 1.0)], (t - 0.95) * 6))
            return w
        allts = [0.0, 0.18, 0.36, 0.5, 0.62, 0.8, 0.94, 1.0]
        ts = [t for t in allts if top_t - 1e-6 <= t <= bottom_t + 1e-6]
        if ts[0] > top_t + 1e-6:
            ts.insert(0, top_t)
        if ts[-1] < bottom_t - 1e-6:
            ts.append(bottom_t)
        rings = [tube_ring(path(t)[0], path(t)[1], radius(t) + grow + flare * ((t - top_t) / max(bottom_t - top_t, 0.1)) ** 2,
                           ref=(0, -1, 0)) for t in ts]
        vs = [0.05 + 0.85 * (t - ts[0]) / max(ts[-1] - ts[0], 0.05) for t in ts]
        if cuff:
            ct, cd = path(bottom_t)
            rings.append(tube_ring(ct - norm(cd) * 0.012, cd, radius(bottom_t) + grow * 0.3, ref=(0, -1, 0)))
            vs.append(0.98)
            ts = ts + [bottom_t]
        loft(m, rings, segs, r, mat, lambda i, th, p: wts(ts[i]), vs=vs)

    def foot(self, s, sandal=False):
        P, j, m = self.P, self.j, self.m
        an = j("foot_" + s)
        L = P["foot"]
        hz = P["ankle_h"]
        sx = 1 if s == "L" else -1
        # profile along -Y (front): heel behind the ankle, toes in front
        prof = [(0.055, 0.5, 0.62), (0.03, 0.85, 0.95), (-0.03, 1.0, 0.85), (-0.1, 1.05, 0.55), (-0.15, 0.95, 0.38),
                (-0.175, 0.7, 0.28)]
        k = L / 0.215
        rings = []
        for yy, wk, hk in prof:
            y = an[1] + yy * k
            c = np.array([an[0] + sx * 0.008 * (-yy / 0.15), y, hz * hk * 0.55])
            hw_ = 0.042 * k * wk
            hh = hz * hk * 0.6

            def f(th, c=c, hw_=hw_, hh=hh):
                z = math.cos(th) * hh
                return c + np.array([math.sin(th) * hw_, 0, max(z, -hh * 0.92 + 0.0)])
            rings.append(f)
        fw = [("foot_" + s, 1.0)]
        loft(m, rings, 6, "skin", MAT_SKIN, lambda i, th, p: fw, vs=[0.1, 0.3, 0.45, 0.65, 0.8, 0.95],
             cap_start=(np.array([an[0], an[1] + 0.06 * k, hz * 0.35]), uv_in("skin", 0.5, 0.05)),
             cap_end=(np.array([an[0] + sx * 0.01, an[1] - 0.18 * k, hz * 0.18]), uv_in("skin", 0.5, 0.95)),
             outward=lambda p, i: np.array([p[0] - an[0], 0, p[2] - hz * 0.3]))

    def necklace(self, z_off=-0.02, r_scale=1.0, beads=True, pendant=True):
        P, j, m = self.P, self.j, self.m
        nk = j("neck")
        c = nk + np.array([0, -0.01, z_off])
        rx, ry = P["head_w"] * 0.62 * r_scale, P["head_w"] * 0.55 * r_scale
        n = 16
        tr = 0.011
        wr = sub_rect("ornament", ATLAS["ornament_cells"]["bead"])
        rings = []
        pts = []
        for i in range(n + 1):
            th = TAU * i / n
            # hangs lower at the front
            drop = 0.05 * max(0.0, -math.cos(th)) ** 2
            pts.append(c + np.array([math.sin(th) * rx, math.cos(th) * ry, -drop - 0.012 * max(0, -math.cos(th))]))
        g = m.new_group()
        grid = []
        for i in range(n + 1):
            p = pts[i]
            d = pts[(i + 1) % n] - pts[(i - 1) % n]
            f = tube_ring(p, d, tr * (1.25 if i % 2 == 0 else 0.8), ref=(0, 0, 1))
            row = []
            for k in range(5):
                th = TAU * k / 4
                row.append(m.vert(f(th), uv_in(wr, k / 4, 0.5 + 0.3 * math.cos(th)), [("chest", 1.0)], MAT_NATURAL, g))
            grid.append(row)
        for i in range(n):
            for k in range(4):
                a, b, cc, d = grid[i][k], grid[i][k + 1], grid[i + 1][k + 1], grid[i + 1][k]
                m.faces.append((a, d, cc, b))
        if pendant:
            pc = pts[n // 2] + np.array([0, -0.012, -0.03])
            pr = sub_rect("ornament", ATLAS["ornament_cells"]["bead"])
            rings = [tube_ring(pc + np.array([0, 0.004, 0]), (0, -1, 0), 0.026, ref=(0, 0, 1)),
                     tube_ring(pc - np.array([0, 0.006, 0]), (0, -1, 0), 0.022, ref=(0, 0, 1))]
            loft(m, rings, 8, pr, MAT_NATURAL, lambda i, th, p: [("chest", 1.0)],
                 uvfn=lambda i, jj, th, p: uv_in(pr, 0.5 + 0.45 * math.cos(th), 0.5 + 0.45 * math.sin(th)),
                 cap_end=(pc - np.array([0, 0.008, 0]), uv_in(pr, 0.5, 0.5)))


# ------------------------------------------------------------------------------------- props
# Each prop is modelled in its own frame (see vanims for how clips hold them) and skinned rigidly to
# a prop bone; at rest it is placed at the bone's rest head.

def prop_tube(m, bone, origin, pts, radii, r, mat, segs=6, load=0, cap=True, ref=(1, 0, 0), u_tiles=1.0):
    origin = np.asarray(origin, float)
    rings = []
    for i, (p, rr) in enumerate(zip(pts, radii)):
        d = (pts[min(i + 1, len(pts) - 1)] - pts[max(i - 1, 0)])
        rings.append(tube_ring(origin + p, d, rr, ref=ref))
    vs = [i / (len(pts) - 1) for i in range(len(pts))]
    return loft(m, rings, segs, r, mat, lambda i, th, p: [(bone, 1.0)], vs=vs, load=load,
                cap_start=(origin + pts[0], uv_in(r, 0.5, 0.0)) if cap else None,
                cap_end=(origin + pts[-1], uv_in(r, 0.5, 1.0)) if cap else None)


def build_axe(b):
    """Stone axe. Frame: grip (right hand, near the haft's end) at the origin, haft along +Z, the
    blade at the top pointing -Y."""
    m = b.m
    o = b.j("axe")
    L = 0.62
    pts = [np.array([0, 0, z]) for z in (-0.06, 0.1, 0.35, L)]
    prop_tube(m, "axe", o, pts, [0.016, 0.014, 0.014, 0.018], "wood", MAT_NATURAL, segs=6)
    # blade: a flattened wedge
    hc = np.array([0, -0.02, L - 0.05])
    rings = []
    for yy, wk, hk in ((0.035, 0.5, 0.6), (-0.02, 1.0, 1.0), (-0.09, 0.9, 1.35), (-0.115, 0.15, 1.5)):
        c = o + hc + np.array([0, yy, 0])
        rings.append(lambda th, c=c, wk=wk, hk=hk: c + np.array([0.022 * wk * math.sin(th), 0, 0.045 * hk * math.cos(th)]))
    loft(m, rings, 6, "stone", MAT_NATURAL, lambda i, th, p: [("axe", 1.0)],
         outward=lambda p, i: p - (o + hc + np.array([0, p[1] - (o + hc)[1], 0])))
    # binding
    prop_tube(m, "axe", o, [np.array([0, 0, L - 0.11]), np.array([0, 0, L - 0.02])], [0.024, 0.024], "wicker",
              MAT_NATURAL, segs=6, cap=False)


def build_hoe(b):
    """Wooden hoe. Frame: right-hand grip at the origin, haft along +Z (1.05 m), blade at the top end
    bent back toward the body (+Y... it points down along -Z when the haft is held forward)."""
    m = b.m
    o = b.j("hoe")
    L = 1.0
    pts = [np.array([0, 0, z]) for z in (-0.12, 0.2, 0.6, L)]
    prop_tube(m, "hoe", o, pts, [0.016, 0.015, 0.015, 0.017], "wood", MAT_NATURAL, segs=6)
    # blade: a flat stone/wood blade hanging from the top, angled toward the haft's base
    top = o + np.array([0, 0, L])
    d = norm(np.array([0, -0.35, -1.0]))
    rings = []
    for t, wk in ((0.0, 0.5), (0.4, 1.0), (1.0, 1.15)):
        c = top + np.array([0, -0.03, 0]) + d * (0.2 * t) + np.array([0, -0.0, 0])
        rings.append(lambda th, c=c, wk=wk: c + np.array([0.06 * wk * math.sin(th), 0.008 * math.cos(th), 0]))
    loft(m, rings, 6, "stone", MAT_NATURAL, lambda i, th, p: [("hoe", 1.0)])


def build_staff(b, height=1.05, crook=True):
    """Walking stick. Frame: the ground tip at the origin, shaft along +Z."""
    m = b.m
    o = b.j("staff")
    pts = [np.array([0.0, 0.0, 0.0]), np.array([0.005, 0, height * 0.35]), np.array([-0.008, 0, height * 0.7]),
           np.array([0.0, 0, height])]
    rr = [0.012, 0.014, 0.015, 0.018]
    if crook:
        pts += [np.array([0.0, -0.03, height + 0.05]), np.array([0.0, -0.075, height + 0.045])]
        rr += [0.019, 0.016]
    prop_tube(m, "staff", o, pts, rr, "bark", MAT_NATURAL, segs=6, ref=(0, 1, 0))


def build_loads(b):
    """Carried loads, all on the `load` bone (origin = where the load rests: head top or shoulder).
    The shader shows the one an instance carries (UV2.y load id)."""
    m = b.m
    o = b.j("load")
    # basket: woven tub with greens heaped on top
    prof = [(0.0, 0.1), (0.02, 0.13), (0.11, 0.155), (0.14, 0.16)]
    rings = [tube_ring(o + np.array([0, 0, z]), (0, 0, 1), r) for z, r in prof]
    loft(m, rings, 8, "wicker", MAT_NATURAL, lambda i, th, p: [("load", 1.0)], load=LOAD_BASKET,
         vs=[0.95, 0.85, 0.2, 0.05], cap_start=(o + np.array([0, 0, 0.0]), uv_in("wicker", 0.5, 0.95)))
    gr = [tube_ring(o + np.array([0, 0, z]), (0, 0, 1), r) for z, r in ((0.13, 0.152), (0.17, 0.13), (0.21, 0.08))]
    loft(m, gr, 8, "greens", MAT_NATURAL, lambda i, th, p: [("load", 1.0)], load=LOAD_BASKET,
         cap_end=(o + np.array([0, 0, 0.235]), uv_in("greens", 0.5, 0.5)))
    # water jar: a lathe profile
    prof = [(0.0, 0.05), (0.03, 0.1), (0.1, 0.135), (0.18, 0.12), (0.25, 0.065), (0.28, 0.05), (0.3, 0.06), (0.31, 0.055)]
    rings = [tube_ring(o + np.array([0, 0, z]), (0, 0, 1), r) for z, r in prof]
    loft(m, rings, 8, "clay", MAT_NATURAL, lambda i, th, p: [("load", 1.0)], load=LOAD_JAR,
         vs=[0.98, 0.85, 0.62, 0.42, 0.22, 0.12, 0.05, 0.02],
         cap_start=(o + np.array([0, 0, 0.0]), uv_in("clay", 0.5, 1.0)),
         cap_end=(o + np.array([0, 0, 0.29]), uv_in("clay", 0.5, 0.0)))
    # bundle of firewood: logs along X, tied twice
    logs = [(-0.05, 0.035), (0.05, 0.035), (0.0, 0.1), (-0.1, 0.1), (0.1, 0.1), (0.05, 0.16), (-0.05, 0.16)]
    for k, (yy, zz) in enumerate(logs):
        ln = 0.62 + 0.08 * ((k * 37) % 5) / 5
        off = 0.03 * (((k * 53) % 7) / 7 - 0.5)
        pts = [np.array([-ln / 2 + off, yy, zz]), np.array([ln / 2 + off, yy, zz])]
        prop_tube(m, "load", o, pts, [0.03, 0.028], "bark", MAT_NATURAL, segs=5, load=LOAD_WOOD, ref=(0, 0, 1))
    for xx in (-0.17, 0.17):
        rings = [tube_ring(o + np.array([xx + dx, 0.0, 0.1]), (1, 0, 0), 0.15, ref=(0, 0, 1), squash=0.75)
                 for dx in (-0.012, 0.012)]
        loft(m, rings, 6, "wicker", MAT_NATURAL, lambda i, th, p: [("load", 1.0)], load=LOAD_WOOD)


# ------------------------------------------------------------------------------------- outfits

def build(variant):
    b = Builder(variant)
    P, j, m = b.P, b.j, b.m
    head_top = b.head_geom()
    center, ha, hb, hc = head_top
    b.head()
    b.neck()
    pel, sp = j("pelvis")[2], j("spine")[2]
    knee_z = j("shin_L")[2]
    ank = P["ankle_h"]

    if variant == "woman":
        b.hair_cap("hair_dark", front=0.6, side=0.05, back=-0.5)
        b.braid()
        b.locks("hair_dark", length=0.13)
        b.torso("cloth_top", MAT_B, bottom=pel - 0.02, shoulder_cover=False)
        b.skirt(sp + 0.01, knee_z - 0.2, P["waist_w"] + 0.015, P["hip_r"] + 0.11, mat=MAT_A)
        b.sash(sp - 0.015, width=0.07, knot_side=1)
        b.mantle(j("chest")[2] - 0.02, r="shawl", mat=MAT_C, open_front=0.55, front_drop=0.16, back_drop=0.05)
        for s in "LR":
            b.arm(s)
            b.leg(s, top_t=0.45)
            b.foot(s)
        b.necklace(pendant=True)
        bp = b.braid_pts if hasattr(b, "braid_pts") else None
        b1, b2 = j("braid1"), j("braid2")
        for k, t in enumerate((0.15, 0.55, 0.95)):
            p = b1 + (b2 - b1) * t + np.array([0.028 * (1 if k % 2 else -1), 0.02, 0])
            w = [("head", 1 - t), ("braid1", t)] if t < 1 else [("braid1", 1.0)]
            b.flower(p, np.array([0.5 * (1 if k % 2 else -1), 1.0, 0.1]), 0.022, w, spin=k)
        b.flower(center + np.array([ha * 0.82, -hb * 0.35, hc * 0.48]), np.array([1, -0.4, 0.4]), 0.028,
                 [("head", 1.0)], spin=0.3)
        b.flower(center + np.array([ha * 0.9, -hb * 0.05, hc * 0.36]), np.array([1, 0.1, 0.3]), 0.021,
                 [("head", 1.0)], kind="blossom_white", spin=0.9)
    elif variant == "man":
        b.hair_cap("hair_dark", front=0.66, side=0.18, back=-0.4)
        b.bun(center + np.array([0, hb * 0.45, hc * 0.9]), 0.045, "hair_dark", segs=7, rings=4)
        b.torso("cloth_top", MAT_B, bottom=pel - 0.02)
        b.torso("cloth_skirt", MAT_A, bottom=sp - 0.04, grow=0.016, open_front=True, segs=10)  # vest
        b.skirt(sp + 0.01, knee_z + 0.07, P["waist_w"] + 0.012, P["hip_r"] + 0.05, r="cloth_top", mat=MAT_B,
                segs=12, n=4, thigh_follow=0.6)
        b.sash(sp - 0.01, width=0.065, knot_side=-1)
        for s in "LR":
            b.arm(s, sleeve=("sleeve", MAT_B, 1.35, 0.15))
            b.leg(s, top_t=0.2, bottom_t=0.8, r="trouser", mat=MAT_C, grow=0.022, cuff=True, flare=0.012)
            b.leg(s, top_t=0.78, bottom_t=1.0)
            b.foot(s)
        b.necklace(pendant=True, r_scale=1.05)
    elif variant == "elder_woman":
        b.hair_cap("hair_grey", front=0.6, side=0.12, back=-0.35)
        b.bun(center + np.array([0, hb * 0.78, hc * 0.35]), 0.05, "hair_grey", segs=7, rings=4)
        b.locks("hair_grey", length=0.07, z0=0.3)
        b.torso("cloth_top", MAT_B, bottom=pel - 0.02)
        b.skirt(sp + 0.01, ank + 0.04, P["waist_w"] + 0.02, P["hip_r"] + 0.12, mat=MAT_A, n=9)
        b.mantle(sp + 0.06, r="shawl", mat=MAT_C, spread=1.04, open_front=0.5, front_drop=0.12, back_drop=0.08)
        for s in "LR":
            b.arm(s, sleeve=("sleeve", MAT_B, 1.55, 0.25), bare=True)
            b.leg(s, top_t=0.7)
            b.foot(s)
        b.necklace(pendant=False, r_scale=1.0)
        b.flower(center + np.array([ha * 0.3, hb * 0.95, hc * 0.5]), np.array([0.4, 1, 0.3]), 0.026,
                 [("head", 1.0)], spin=0.4)
        build_staff(b, height=P["leg"] * 1.18)
    elif variant == "elder_man":
        b.hair_cap("hair_grey", front=0.5, side=0.12, back=-0.4)
        b.bun(center + np.array([0, hb * 0.3, hc * 1.0]), 0.04, "hair_grey", segs=7, rings=4)
        # beard: a soft wedge under the chin
        rings = []
        for t, (zz, wk, fk) in enumerate(((-0.25, 0.95, 0.0), (-0.62, 0.85, 0.015), (-0.98, 0.62, 0.03),
                                          (-1.3, 0.36, 0.04), (-1.55, 0.12, 0.045))):
            c0 = center + np.array([0, -hb * 0.55 - fk, hc * zz])

            def f(th, c0=c0, wk=wk):
                # half ring around the front of the jaw (theta from pi/2 left over the front to 3pi/2)
                return c0 + np.array([math.sin(th) * ha * 0.85 * wk, math.cos(th) * hb * 0.45 * wk, 0])
            rings.append(f)
        loft(m, rings, 8, "hair_grey", MAT_HAIR, lambda i, th, p: [("head", 1.0)], u_range=(0.25, 0.75),
             vs=[0.0, 0.3, 0.55, 0.8, 1.0], outward=lambda p, i: p - (center + np.array([0, 0, p[2] - center[2]])))
        b.torso("cloth_top", MAT_B, bottom=pel - 0.02)
        b.skirt(sp + 0.01, ank + 0.03, P["waist_w"] + 0.02, P["hip_r"] + 0.09, r="cloth_skirt", mat=MAT_A, n=9)
        b.sash(sp - 0.01, width=0.06, knot_side=1)
        b.mantle(j("pelvis")[2] - 0.12, r="shawl", mat=MAT_C, spread=1.06, open_front=0.62, front_drop=0.18, back_drop=0.02)
        for s in "LR":
            b.arm(s, sleeve=("sleeve", MAT_A, 1.8, 0.35), bare=True)
            b.leg(s, top_t=0.75)
            b.foot(s)
        b.necklace(pendant=True, r_scale=1.05, z_off=-0.035)
    elif variant == "girl":
        b.hair_cap("hair_dark", front=0.62, side=0.05, back=-0.5)
        b.braid(r0=0.028)
        b.locks("hair_dark", length=0.09)
        b.torso("cloth_top", MAT_A, bottom=pel - 0.02)
        b.skirt(sp + 0.005, knee_z - 0.04, P["waist_w"] + 0.012, P["hip_r"] + 0.09, mat=MAT_A, segs=12, n=5,
                thigh_follow=0.5)
        b.sash(sp - 0.005, width=0.04, knot_side=1, tails=False, grow=0.008)
        for s in "LR":
            b.arm(s, sleeve=("sleeve", MAT_A, 0.45, 0.2))
            b.leg(s, top_t=0.4)
            b.foot(s)
        # flower crown
        for k in range(7):
            th = math.pi + (k - 3) * 0.42
            p = center + np.array([math.sin(th) * ha * 1.02, math.cos(th) * hb * 0.98, hc * 0.55])
            nrm = np.array([math.sin(th), math.cos(th), 0.6])
            b.flower(p, nrm, 0.024, [("head", 1.0)], kind="blossom_pink" if k % 2 == 0 else "blossom_white", spin=k)
        for k in range(4):
            th = math.pi + (k - 1.5) * 0.85
            p = center + np.array([math.sin(th) * ha * 1.03, math.cos(th) * hb * 1.0, hc * 0.5])
            b.leaf_card(p, np.array([math.cos(th), -math.sin(th), 0.0]), np.array([0, 0, 1.0]), 0.05, 0.016, [("head", 1.0)])
    elif variant == "boy":
        b.hair_cap("hair_dark", front=0.62, side=0.15, back=-0.38, thick=1.1, top_puff=0.02)
        # tufts
        for k in range(9):
            th = (k * 2.39996) % TAU
            el = 0.35 + 0.5 * ((k * 0.618) % 1.0)
            dirv = np.array([math.sin(th) * math.cos(el), math.cos(th) * math.cos(el), math.sin(el)])
            base = center + dirv * np.array([ha, hb, hc]) * 1.02
            tip = base + norm(dirv + np.array([0, 0.3, 0.2])) * 0.045
            prop_tube(m, "head", np.zeros(3), [base, tip], [0.02, 0.003], "hair_dark", MAT_HAIR, segs=4, cap=False)
        b.torso("cloth_top", MAT_A, bottom=pel - 0.02)
        b.skirt(sp + 0.005, knee_z + 0.07, P["waist_w"] + 0.012, P["hip_r"] + 0.045, r="cloth_top", mat=MAT_A,
                segs=12, n=4, thigh_follow=0.7)
        b.sash(sp - 0.008, width=0.045, knot_side=-1, grow=0.01)
        for s in "LR":
            b.arm(s, sleeve=("sleeve", MAT_A, 0.5, 0.15))
            b.leg(s, top_t=0.25, bottom_t=0.52, r="trouser", mat=MAT_C, grow=0.016, cuff=True)
            b.leg(s, top_t=0.5)
            b.foot(s)
        b.necklace(pendant=True, r_scale=0.9)

    # props: children get smaller tools and loads (scaled about each prop's anchor)
    k = prop_scale(P)
    for fn in (build_axe, build_hoe, build_loads):
        start = len(m.co)
        fn(b)
        if k < 1.0:
            for i in range(start, len(m.co)):
                bone = m.w[i][0][0]
                anchor = b.sk.rest[bone]
                m.co[i] = anchor + (m.co[i] - anchor) * k
    return b


def prop_scale(P):
    return min(1.0, max(0.72, P["leg"] / 0.9))
