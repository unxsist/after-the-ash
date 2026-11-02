"""Villager meshes: bodies, clothes, hair and props built from lofted rings (plain numpy, no bpy).

Every vertex carries an atlas UV (atlas_layout.json), up to four bone weights (vrig.NAMES), a tint
slot (see MAT_*), a carried-load id and an optional-part id (1-3: garments an instance may leave off,
see Crowd). Cloth pieces (skirts, mantles, aprons) also keep their ring grid so the baker can push them
out of the legs and arms and drape them on the ground.

Blender coordinates: Z up, the character faces -Y, its left is +X, origin between the feet.
"""
import json
import math
import os
from contextlib import contextmanager

import numpy as np

from vrig import IDX, Skeleton, norm

HERE = os.path.dirname(os.path.abspath(__file__))
ATLAS = json.load(open(os.path.join(HERE, "atlas_layout.json")))
ASIZE = ATLAS["size"]

# Tint slots (UV2.y = slot + 8 * load + 32 * part + AO), read by the crowd shader. A, B, C, D are the
# instance's four cloth dyes.
MAT_SKIN, MAT_HAIR, MAT_A, MAT_B, MAT_C, MAT_NATURAL, MAT_FLOWER, MAT_D = 0, 1, 2, 3, 4, 5, 6, 7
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
    "keeper": dict(BASE, leg=0.86, torso=0.43, neck=0.058, head=0.24, head_w=0.16, head_d=0.19,
                   shoulder_w=0.168, hip_w=0.09, upper_arm=0.265, forearm=0.245, hand=0.15, arm_r=0.034,
                   thigh_r=0.068, chest_w=0.148, chest_d=0.104, waist_w=0.13, hip_r=0.168, bust=0.01,
                   foot=0.198, braid_len=0.4),
    "gatherer": dict(BASE, leg=0.93, torso=0.45, neck=0.07, head=0.24, head_w=0.163, head_d=0.194,
                     shoulder_w=0.182, hip_w=0.088, upper_arm=0.285, forearm=0.258, arm_r=0.04, thigh_r=0.068,
                     chest_w=0.152, chest_d=0.1, waist_w=0.125, hip_r=0.152, foot=0.215, braid_len=0.3),
    "mother": dict(BASE, leg=0.86, torso=0.43, neck=0.066, head=0.238, head_w=0.16, head_d=0.19,
                   shoulder_w=0.17, hip_w=0.094, upper_arm=0.262, forearm=0.238, hand=0.15, arm_r=0.037,
                   thigh_r=0.072, chest_w=0.15, chest_d=0.105, waist_w=0.128, hip_r=0.178, bust=0.022,
                   foot=0.2, braid_len=0.3),
    "toddler": dict(BASE, leg=0.31, pelvis_up=0.02, torso=0.215, neck=0.022, head=0.18, head_w=0.142,
                    head_d=0.158, shoulder_w=0.09, hip_w=0.048, upper_arm=0.115, forearm=0.1, hand=0.075,
                    ankle_h=0.038, foot=0.105, arm_r=0.024, thigh_r=0.043, chest_w=0.09, chest_d=0.074,
                    waist_w=0.094, hip_r=0.092, braid_len=0.12),
}


# Stylisation: bigger heads and hands, sturdier limbs read better from 15-150 m.
for _name, _P in VARIANTS.items():
    _k = 1.1 if _name in ("girl", "boy") else (1.04 if _name == "toddler" else 1.17)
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


def sub_rect(name, cell, cells=4):
    x, y, w, h = rect(name)
    cw, ch = w / cells, h / cells
    return [x + cell[0] * cw, y + cell[1] * ch, cw, ch]


# ------------------------------------------------------------------------------------- mesh

class VMesh:
    def __init__(self):
        self.co, self.uv, self.w, self.mat, self.load, self.grp = [], [], [], [], [], []
        self.faces = []
        self.cloth = []  # dicts: grid (rings x cols vertex ids), colliders, hang
        self.part = []  # optional part id per vertex (0 = always shown)
        self.cur_part = 0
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
        self.part.append(self.cur_part)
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
        self.part_tris = {}
        self.layers = []  # body/clothes cross sections: arrays of (z, half width, half depth, centre y)

    def j(self, name):
        return self.sk.r(name)

    @contextmanager
    def part(self, name):
        """Counts the triangles built inside (for the report)."""
        f0 = len(self.m.faces)
        yield
        self.part_tris[name] = self.part_tris.get(name, 0) + sum(len(f) - 2 for f in self.m.faces[f0:])

    @contextmanager
    def optional(self, k):
        """Vertices built inside belong to optional part k (1-3): an instance may leave the garment off."""
        prev = self.m.cur_part
        self.m.cur_part = k
        yield
        self.m.cur_part = prev

    def layer(self, levels):
        lv = sorted(levels, key=lambda x: x[0])
        self.layers.append(np.array(lv, float))

    def front_y(self, z, x=0.0, back=False):
        """The outermost body/clothes surface in front of (or behind) the axis at height z and offset x."""
        best = None
        for L in self.layers:
            if z < L[0, 0] - 1e-4 or z > L[-1, 0] + 1e-4:
                continue
            rx = np.interp(z, L[:, 0], L[:, 1])
            ry = np.interp(z, L[:, 0], L[:, 2])
            cy = np.interp(z, L[:, 0], L[:, 3])
            k = math.sqrt(max(0.08, 1.0 - (x / max(rx, 1e-3)) ** 2))
            y = cy + ry * k if back else cy - ry * k
            if best is None or (y > best if back else y < best):
                best = y
        if best is None:
            best = self.P["chest_d"] if back else -self.P["chest_d"]
        return best

    def width_at(self, z):
        best = 0.0
        for L in self.layers:
            if L[0, 0] - 1e-4 <= z <= L[-1, 0] + 1e-4:
                best = max(best, float(np.interp(z, L[:, 0], L[:, 1])))
        return best or self.P["chest_w"]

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
            # nose ridge, brow and cheekbones (exaggerated a little so faces read from far away)
            dth = (th - math.pi)
            hs = P["head"] / 0.245
            nose = math.exp(-(dth / 0.2) ** 2) * math.exp(-((z + 0.14 * c) / (0.2 * c)) ** 2)
            y -= nose * 0.028 * hs
            brow = math.exp(-(dth / 0.62) ** 2) * math.exp(-((z - 0.3 * c) / (0.09 * c)) ** 2)
            y -= brow * 0.011 * hs
            cheek = math.exp(-((abs(dth) - 0.62) / 0.22) ** 2) * math.exp(-((z + 0.12 * c) / (0.16 * c)) ** 2)
            y -= cheek * 0.006 * hs
            # eye sockets
            eye = math.exp(-((abs(dth) - 0.42) / 0.18) ** 2) * math.exp(-((z - 0.1 * c) / (0.12 * c)) ** 2)
            y += eye * 0.007 * hs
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

    def bun(self, pos, r, hair_rect, bone="head", segs=8, rings=5, mat=MAT_HAIR):
        m = self.m
        pos = np.asarray(pos, float)
        rs = []
        for i in range(rings):
            ph = -math.pi / 2 + math.pi * (i + 1) / (rings + 1)
            rs.append(tube_ring(pos + np.array([0, 0, math.sin(ph) * r]), (0, 0, 1), r * math.cos(ph)))
        loft(m, rs, segs, hair_rect, mat, lambda i, th, p: [(bone, 1.0)],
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

    def leaf_card(self, pos, d, side, length, width, bone_w, kind="leaf"):
        m = self.m
        r = sub_rect("ornament", ATLAS["ornament_cells"][kind])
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
        self.layer([(z, rxx + grow, ryy + grow + bust * 0.6, 0.004) for z, rxx, ryy, bust in levels])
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
        rings, vs, prof = [], [], []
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
            prof.append((z, rr * sides * 1.03, ry * 1.03 + front_push * t * 0.5, 0.01))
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
        self.layer(prof)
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
                            vids.append(self.m.vert(q, uv_in("sash_end", 0.25 + 0.5 * (sgn > 0), 0.08 + 0.9 * t), wt, mat, g))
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

    # ---- headwear, hair styles, adornments
    def headwrap(self, style="scarf", r="headwrap", mat=MAT_D, tails=2, tail_len=0.16):
        """Cloth over the head. band: a rolled band round the brow; scarf: covers the hair down to the
        nape, knotted behind; turban: wrapped high and round. Knot and hanging tails ride the braid bones
        (the baker swings them)."""
        m = self.m
        center, a, b, c = self.head_geom()
        if style == "band":
            # a tilted band: high at the forehead, lower behind the ears
            rings = []
            for k, (dz, grow) in enumerate(((0.07, 1.075), (0.0, 1.11), (-0.065, 1.08))):
                def ring(th, dz=dz, grow=grow):
                    f = 0.5 - 0.5 * math.cos(th)  # 0 back .. 1 front
                    z = (0.56 * f - 0.02 * (1 - f) + dz) * c
                    zz = max(-0.95, min(0.95, z / c))
                    kk = math.sqrt(max(0.0, 1 - zz * zz)) * grow
                    return center + np.array([math.sin(th) * a * kk, math.cos(th) * b * kk * (0.92 if math.cos(th) < 0 else 1.04), z])
                rings.append(ring)
            loft(m, rings, 14, r, mat, lambda i, th, p: [("head", 1.0)], vs=[0.2, 0.5, 0.8],
                 outward=lambda p, i: p - center)
            knot = center + np.array([0.0, b * 1.02, -0.06 * c])
        else:
            turban = style == "turban"
            aa, bb, cc = a * (1.16 if turban else 1.15), b * (1.14 if turban else 1.14), c * (1.18 if turban else 1.1) + 0.014
            front, back = (0.5, -0.25) if turban else (0.62, -0.62)

            def z_line(th):
                f = 0.5 - 0.5 * math.cos(th)
                return (back + (front - back) * f ** 1.4) * c

            def pt(t, th):
                z0 = z_line(th)
                z = z0 + (cc * (0.98 if turban else 0.96) - z0) * (1 - (1 - t) ** 1.7)
                k = math.sqrt(max(0.0, 1 - (z / cc) ** 2))
                fold = 1.0 + (0.05 * math.sin(3 * th + 6 * t) if turban else 0.025 * math.sin(5 * th + 1.0) * (1 - t))
                x = math.sin(th) * aa * k * fold
                y = math.cos(th) * bb * k * fold * (0.94 if math.cos(th) < 0 else 1.05)
                return center + np.array([x, y, z + (0.02 * c * math.cos(th) if turban else 0.0)])
            ts = [0.0, 0.25, 0.5, 0.75, 0.92]
            rings = [(lambda th, t=t: pt(t, th)) for t in ts]
            loft(m, rings, 14, r, mat, lambda i, th, p: [("head", 1.0)], vs=[0.95, 0.7, 0.45, 0.2, 0.05],
                 cap_end=(center + np.array([0, 0.01 if not turban else -0.01, cc * 0.98]), uv_in(r, 0.5, 0.0)),
                 outward=lambda p, i: p - center)
            knot = center + np.array([0.0, bb * 0.98, (-0.5 if not turban else 0.1) * c])
        self.bun(knot, 0.024 * (self.P["head"] / 0.27), r, bone="head", segs=6, rings=3, mat=mat)
        # tails hang from the knot and swing on the braid chain
        b1, b2, b3 = self.j("braid1"), self.j("braid2"), self.j("braid3")
        for k in range(tails):
            sx = (k - (tails - 1) / 2) * 0.05
            top = knot + np.array([sx * 0.5, 0.01, -0.01])
            ln = tail_len * (1.0 - 0.18 * k) * (self.P["head"] / 0.27)
            self.strip([top, top + np.array([sx * 0.4, 0.012, -ln * 0.5]), top + np.array([sx, 0.02, -ln])],
                       0.022 * (self.P["head"] / 0.27), r, mat, chain=True)

    def strip(self, pts, width, r, mat, chain=False, weights=None, double=True, side_dir=None, uv_v=(0.1, 0.95),
              uv_u=(0.2, 0.8)):
        """A double-sided ribbon through pts (tails, fringes). chain=True weights it along head -> braid1
        -> braid2 -> braid3 by its drop below the knot."""
        m = self.m
        pts = [np.asarray(q, float) for q in pts]
        n = len(pts)
        top_z = pts[0][2]
        b1z = self.j("braid1")[2]
        for face_side in ((1, -1) if double else (1,)):
            g = m.new_group()
            vids = []
            for i, q in enumerate(pts):
                d = pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]
                sd = side_dir if side_dir is not None else norm(np.cross(d, [0, 1.0, 0]))
                if chain:
                    drop = (top_z - q[2]) / max(self.P["braid_len"], 0.1) * 3.0
                    if drop < 0.3:
                        wt = [("head", 1.0)]
                    elif drop < 1.0:
                        wt = [("head", 1 - (drop - 0.3) / 0.7), ("braid1", (drop - 0.3) / 0.7)]
                    elif drop < 2.0:
                        wt = [("braid1", 2.0 - drop), ("braid2", drop - 1.0)]
                    else:
                        wt = [("braid2", max(0.0, 3.0 - drop)), ("braid3", min(1.0, drop - 2.0))]
                else:
                    wt = weights(i, q) if weights else [("head", 1.0)]
                nrm = norm(np.cross(d, sd))
                off = nrm * 0.0015 * face_side
                v = uv_v[0] + (uv_v[1] - uv_v[0]) * i / (n - 1)
                for sgn in (-1, 1):
                    u = uv_u[0] if sgn < 0 else uv_u[1]
                    vids.append(m.vert(q + sd * width * 0.5 * sgn + off, uv_in(r, u, v), wt, mat, g))
            for i in range(n - 1):
                a_, b_, c_, d_ = vids[i * 2], vids[i * 2 + 1], vids[i * 2 + 3], vids[i * 2 + 2]
                m.faces.append((a_, b_, c_, d_) if face_side > 0 else (d_, c_, b_, a_))

    def leaf_crown(self, n=11, length=0.11, flowers=5, z=0.5, tilt=0.18):
        """A crown of upright leaves round the head (shrine keepers) with white blossoms at its foot."""
        center, a, b, c = self.head_geom()
        hw = [("head", 1.0)]
        kinds = ("leaf", "willow", "fern")
        for k in range(n):
            th = TAU * k / n
            base = center + np.array([math.sin(th) * a * 1.04, math.cos(th) * b * 1.03, z * c])
            outv = np.array([math.sin(th), math.cos(th), 0.0])
            ln = length * (1.0 + 0.3 * math.cos(th - math.pi) ** 2)  # tallest at the front
            d = norm(np.array([0, 0, 1.0]) + outv * tilt)
            self.leaf_card(base - d * 0.01, d, np.cross(outv, [0, 0, 1.0]), ln, 0.022 * (1.1 if k % 3 == 2 else 1.0),
                           hw, kind=kinds[k % 3])
        # the twig ring the leaves are bound to
        pts = []
        for k in range(13):
            th = TAU * k / 12
            pts.append(center + np.array([math.sin(th) * a * 1.07, math.cos(th) * b * 1.06, z * c - 0.004]))
        prop_tube(self.m, "head", np.zeros(3), pts, [0.009] * len(pts), "wood", MAT_NATURAL, segs=3, cap=False,
                  ref=(0, 0, 1))
        for k in range(flowers):
            th = math.pi + (k - (flowers - 1) / 2) * 0.55
            q = center + np.array([math.sin(th) * a * 1.1, math.cos(th) * b * 1.08, z * c + 0.005])
            self.flower(q, np.array([math.sin(th), math.cos(th), 0.5]), 0.024, hw,
                        kind="blossom_white" if k % 2 == 0 else "daisy", spin=k * 0.7)

    def flower_crown(self, n=7, size=0.03, z=0.55, spread=0.42):
        center, a, b, c = self.head_geom()
        for k in range(n):
            th = math.pi + (k - (n - 1) / 2) * spread
            p = center + np.array([math.sin(th) * a * 1.03, math.cos(th) * b * 0.99, c * z])
            nrm = np.array([math.sin(th), math.cos(th), 0.6])
            kind = ("blossom_pink", "blossom_white", "marigold", "blossom_pink", "daisy")[k % 5]
            self.flower(p, nrm, size, [("head", 1.0)], kind=kind, spin=k)
        for k in range(4):
            th = math.pi + (k - 1.5) * spread * 2.0
            p = center + np.array([math.sin(th) * a * 1.04, math.cos(th) * b * 1.0, c * (z - 0.05)])
            self.leaf_card(p, np.array([math.cos(th), -math.sin(th), 0.0]), np.array([0, 0, 1.0]), 0.055, 0.017,
                           [("head", 1.0)])

    def long_hair(self, hair_rect, z_end, spread=1.0):
        """Loose hair falling down the back from the crown (double sided)."""
        P, j = self.P, self.j
        center, a, b, c = self.head_geom()
        nk = j("neck")[2]
        levels = [
            (center[2] + c * 0.35, a * 1.1, b * 1.1, 0.0),
            (center[2] - c * 0.2, a * 1.12, b * 1.12, 0.0),
            (nk + 0.01, P["head_w"] * 0.62 * spread, b * 0.95, 0.03),
            (nk - 0.07, P["shoulder_w"] * 0.62 * spread, P["chest_d"] * 1.05, 0.04),
            (z_end, P["shoulder_w"] * 0.55 * spread, P["chest_d"] * 1.0, 0.05),
        ]

        def ring(z, rx_, ry_, back, inset=0.0):
            def f(th):
                return np.array([math.sin(th) * (rx_ - inset), back + math.cos(th) * (ry_ - inset) + 0.008, z])
            return f
        rings = [ring(*lv) for lv in levels]
        inner = [ring(*lv, inset=0.008) for lv in levels]
        vs = [0.02, 0.25, 0.5, 0.75, 0.98]

        def wfn(i, th, p):
            return zblend(p[2], [(j("chest")[2], "chest"), (nk + 0.01, "neck"), (center[2] - c * 0.25, "head")])
        axis = lambda p, i: p - np.array([0, 0.03, p[2]])
        loft(self.m, rings, 8, hair_rect, MAT_HAIR, wfn, vs=vs, u_range=(-0.27, 0.27), outward=axis)
        loft(self.m, inner, 8, hair_rect, MAT_HAIR, wfn, vs=vs, u_range=(-0.27, 0.27), outward=lambda p, i: -axis(p, i))

    def beads(self, z_off=-0.02, r_scale=1.0, drop=0.05, bead=0.012, n=14, pendant=None, shift=0, bone="chest"):
        """A strand of chunky beads (colours from the atlas bead strip) hanging lower at the front."""
        P, j, m = self.P, self.j, self.m
        nk = j("neck")
        c = nk + np.array([0, -0.012, z_off])
        rx, ry = P["head_w"] * 0.62 * r_scale, P["head_w"] * 0.55 * r_scale
        pts = []
        for i in range(n):
            th = TAU * i / n
            dr = drop * max(0.0, -math.cos(th)) ** 2
            pts.append(c + np.array([math.sin(th) * rx, math.cos(th) * ry, -dr - 0.25 * drop * max(0, -math.cos(th))]))
        # keep the strand outside the clothes
        for i, q in enumerate(pts):
            fy = self.front_y(q[2], q[0])
            if q[1] < 0 and q[1] > fy - bead:
                pts[i] = q + np.array([0, (fy - bead) - q[1], 0])
        strip_r = rect("beads")
        g = m.new_group()
        grid = []
        for i in range(n + 1):
            q = pts[i % n]
            d = pts[(i + 1) % n] - pts[(i - 1) % n]
            big = i % 2 == 0
            f = tube_ring(q, d, bead * (1.3 if big else 0.75), ref=(0, 0, 1))
            row = []
            cell = ((i // 2 + shift) % 8) / 8.0
            for k in range(4):
                th = TAU * k / 3
                fu = cell + (0.5 / 8.0) + (0.38 / 8.0) * math.cos(th) * (1.0 if big else 0.4)
                row.append(m.vert(f(th), uv_in(strip_r, fu, 0.5 + 0.38 * math.sin(th)), [(bone, 1.0)], MAT_NATURAL, g))
            grid.append(row)
        for i in range(n):
            for k in range(3):
                a_, b_, cc, d_ = grid[i][k], grid[i][k + 1], grid[i + 1][k + 1], grid[i + 1][k]
                m.faces.append((a_, d_, cc, b_))
        if pendant:
            q = pts[n // 2] + np.array([0, -0.006, -0.026])
            fy = self.front_y(q[2], q[0])
            q[1] = min(q[1], fy - 0.006)
            self.disc(q, np.array([0, -1.0, 0.15]), 0.024 * (P["head"] / 0.27), pendant, [(bone, 1.0)])

    def disc(self, pos, normal, r, kind, bone_w, segs=8):
        """A two-sided round ornament (pendant, shell) facing `normal`."""
        m = self.m
        n = norm(normal)
        e1 = norm(np.cross(n, [0, 0, 1]) if abs(n[2]) < 0.9 else np.cross(n, [1, 0, 0]))
        e2 = np.cross(n, e1)
        rr = sub_rect("ornament", ATLAS["ornament_cells"][kind])
        for side in (1, -1):
            g = m.new_group()
            cv = m.vert(pos + n * 0.004 * side, uv_in(rr, 0.5, 0.5), bone_w, MAT_NATURAL, g)
            ring = []
            for k in range(segs):
                ang = TAU * k / segs
                q = pos + (e1 * math.cos(ang) + e2 * math.sin(ang)) * r
                ring.append(m.vert(q, uv_in(rr, 0.5 + 0.46 * math.cos(ang), 0.5 - 0.46 * math.sin(ang)), bone_w,
                                   MAT_NATURAL, g))
            for k in range(segs):
                tri = (cv, ring[k], ring[(k + 1) % segs])
                m.faces.append(tri if side > 0 else tuple(reversed(tri)))

    def body_loop(self, z_fn, width, r, mat, grow=0.012, segs=16, u_tiles=4.0):
        """A band round the torso following z_fn(theta) (straps, slings): two rings on the outermost layer."""
        P, j = self.P, self.j
        stops = self.torso_stops()
        sh_z = j("neck")[2] - 0.01

        def ring(dz):
            def f(th):
                z = z_fn(th) + dz
                rx_ = self.width_at(z) + grow
                front = -self.front_y(z, 0.0)
                back = self.front_y(z, 0.0, back=True)
                ry_ = (front if math.cos(th) < 0 else back) + grow
                return np.array([math.sin(th) * rx_, math.cos(th) * ry_ + 0.004, z])
            return f

        def wfn(i, th, p):
            w = zblend(p[2], stops)
            if p[2] > sh_z - 0.09:
                k = min(1.0, (p[2] - (sh_z - 0.09)) / 0.06) * min(1.0, abs(p[0]) / (P["shoulder_w"] * 0.8))
                w = merge((w, 1 - k * 0.7), ([("clav_L" if p[0] > 0 else "clav_R", 1.0)], k * 0.7))
            return w
        loft(self.m, [ring(width / 2), ring(-width / 2)], segs, r, mat, wfn, vs=[0.1, 0.9],
             uvfn=lambda i, jj, th, p: uv_in(r, (jj / segs * u_tiles) % 1.0 if jj < segs else 0.999, 0.1 + 0.8 * i),
             outward=lambda p, i: p - np.array([0, 0.004, p[2]]))

    def satchel(self, side="R"):
        """A woven bag on the hip, its strap across the chest to the other shoulder."""
        P, j = self.P, self.j
        sx = 1 if side == "L" else -1
        pel = j("pelvis")[2]
        sh_z = j("neck")[2] - 0.01
        z_hi, z_lo = sh_z + 0.03, pel + 0.07
        zm, amp = (z_hi + z_lo) / 2, (z_hi - z_lo) / 2
        # high over the opposite shoulder (theta pi/2 = left), low at this hip
        self.body_loop(lambda th: zm - sx * amp * math.sin(th), 0.032, "leather", MAT_NATURAL, grow=0.014)
        x0 = sx * (self.width_at(pel) + 0.045)
        c0 = np.array([x0, 0.02, pel - 0.03])
        hw_, hd_ = 0.035, 0.09
        rings = []
        for dz, k in ((-0.11, 0.85), (-0.05, 1.0), (0.04, 1.0), (0.07, 0.8)):
            def f(th, dz=dz, k=k):
                return c0 + np.array([math.sin(th) * hw_ * k, math.cos(th) * hd_ * k, dz])
            rings.append(f)
        wt = [("pelvis", 0.55), ("thigh_" + side, 0.45)]
        loft(self.m, rings, 8, "raffia", MAT_NATURAL, lambda i, th, p: wt, vs=[0.95, 0.6, 0.15, 0.02],
             cap_start=(c0 + np.array([0, 0, -0.115]), uv_in("raffia", 0.5, 0.98)),
             cap_end=(c0 + np.array([0, 0, 0.075]), uv_in("raffia", 0.5, 0.02)), outward=lambda p, i: p - (c0 + np.array([0, 0, p[2] - c0[2]])))

    def baby(self):
        """A sleeping baby in a sling on the mother's chest: the wrapped bundle, its head and a hand, and
        the sling over her right shoulder."""
        P, j, m, sk = self.P, self.j, self.m, self.sk
        a = sk.baby_anchor()
        pel = j("pelvis")[2]
        sh_z = j("neck")[2] - 0.01
        stops = self.torso_stops()
        wb = lambda p: zblend(p[2], stops)
        axis = norm(np.array([0.42, -0.08, 1.0]))
        side = norm(np.cross(axis, [0, -1.0, 0]))
        L, R0 = 0.3, 0.078
        rings = []
        prof = [(-0.5, 0.45), (-0.38, 0.85), (-0.15, 1.0), (0.12, 0.95), (0.32, 0.72), (0.42, 0.35)]
        for t, k in prof:
            cpt = a + axis * (L * t)

            def f(th, cpt=cpt, k=k):
                return cpt + side * (R0 * k * math.sin(th)) + np.array([0, -1.0, 0]) * (R0 * 0.8 * k * math.cos(th)) + \
                    np.array([0, 1.0, 0]) * R0 * 0.25 * k
            rings.append(f)
        loft(m, rings, 8, "sling", MAT_D, lambda i, th, p: wb(p), vs=[0.95, 0.75, 0.5, 0.3, 0.15, 0.05],
             cap_start=(a + axis * (-L * 0.53), uv_in("sling", 0.5, 0.99)),
             outward=lambda p, i: p - (a + axis * np.dot(p - a, axis) + np.array([0, 0.02, 0])))
        # head peeking out at the top, face turned out and up a little
        hc = a + axis * (L * 0.46) + np.array([0, -0.02, 0.0])
        hr = 0.056
        face = rect("face_baby")
        hrings = []
        for i in range(6):
            ph = -math.pi / 2 + math.pi * (i + 1) / 7
            hrings.append(tube_ring(hc + np.array([0, 0, math.sin(ph) * hr]), (0, 0, 1), hr * math.cos(ph), ref=(0, 1, 0)))
        loft(m, hrings, 8, face, MAT_SKIN, lambda i, th, p: [("chest", 1.0)],
             uvfn=lambda i, jj, th, p: uv_in(face, 0.5 + (p[0] - hc[0]) / (2 * hr) * 0.95,
                                             0.5 - (p[2] - hc[2]) / (2 * hr) * 0.95) if p[1] < hc[1] else uv_in(face, 0.04, 0.5),
             cap_start=(hc - np.array([0, 0, hr]), uv_in(face, 0.5, 0.97)),
             cap_end=(hc + np.array([0, 0, hr]), uv_in(face, 0.5, 0.03)),
             outward=lambda p, i: p - hc)
        # a tiny hand on the sling's edge
        hp = a + axis * (L * 0.22) + side * R0 * 0.75 + np.array([0, -R0 * 0.55, 0])
        self.bun(hp, 0.017, "skin", bone="chest", segs=5, rings=3, mat=MAT_SKIN)
        # the sling over her right shoulder, low at her left hip
        z_hi, z_lo = sh_z + 0.035, pel + 0.12
        zm, amp = (z_hi + z_lo) / 2, (z_hi - z_lo) / 2
        self.body_loop(lambda th: zm - amp * math.sin(th), 0.06, "sling", MAT_D, grow=0.016)

    def apron(self, z_top, z_hem, half_angle=0.62, r="apron", mat=MAT_D, rows=5, cols=6, grow=0.012):
        """A panel hanging in front from the waist over the skirt (pushed out of the legs by the baker)."""
        P, j = self.P, self.j
        hip_z = j("thigh_L")[2]
        pel = j("pelvis")[2]
        grid = np.zeros((rows, cols + 1), int)
        g = self.m.new_group()
        for i in range(rows):
            t = i / (rows - 1)
            z = z_top - (z_top - z_hem) * t
            for k in range(cols + 1):
                u = k / cols
                th = math.pi + (u - 0.5) * 2 * half_angle * (1.0 + 0.12 * t)
                x0 = math.sin(th)
                rx_ = self.width_at(z) + grow
                y = self.front_y(z, x0 * rx_ * 0.9) - grow
                q = np.array([x0 * rx_ * 0.95, y * (0.98 + 0.04 * abs(math.cos(th))), z])
                q[1] += 0.004 * math.sin(7 * u + 2.0) * t
                depth = min(1.0, max(0.0, (hip_z - z) / max(hip_z - z_hem, 0.1)))
                kk = 0.45 * depth * abs(x0) ** 0.5
                w = [("pelvis", 1.0 - kk)]
                if z > j("spine")[2] - 0.02:
                    w = zblend(z, [(pel, "pelvis"), (j("spine")[2] + 0.04, "spine")])
                if kk > 0:
                    w = merge((w, 1.0), ([("thigh_L" if x0 > 0 else "thigh_R", 1.0)], kk / (1.0 - kk + 1e-6)))
                grid[i, k] = self.m.vert(q, uv_in(r, u, 0.03 + 0.94 * t), w, mat, g)
        for i in range(rows - 1):
            for k in range(cols):
                self.m.faces.append((grid[i, k], grid[i + 1, k], grid[i + 1, k + 1], grid[i, k + 1]))
        self.m.cloth.append(dict(grid=grid, kind="skirt", inner=None, z_top=z_top, hang=True, pad=0.02))

    def stole(self, z_end, width=0.075, r="stole", mat=MAT_C):
        """Two embroidered strips from the nape over the shoulders, hanging down the front."""
        P, j = self.P, self.j
        nk = j("neck")[2]
        sh_z = nk - 0.01
        hip_z = j("thigh_L")[2]
        pel = j("pelvis")[2]
        stops = self.torso_stops()
        for s, sx in (("L", 1), ("R", -1)):
            path = [np.array([sx * 0.035, self.front_y(sh_z, 0.0, back=True) * 0.85, sh_z + 0.02]),
                    np.array([sx * P["head_w"] * 0.5, 0.0, sh_z + 0.032]),
                    np.array([sx * P["head_w"] * 0.5, self.front_y(sh_z - 0.03, sx * 0.07) - 0.006, sh_z - 0.03])]
            zs = np.linspace(sh_z - 0.09, z_end, 8)
            for z in zs:
                x = sx * (P["head_w"] * 0.48 + 0.01 * (sh_z - z))
                path.append(np.array([x, self.front_y(z, x) - 0.01, z]))
            n = len(path)
            g = self.m.new_group()
            grid = np.zeros((n, 3), int)
            for i, q in enumerate(path):
                d = path[min(i + 1, n - 1)] - path[max(i - 1, 0)]
                outn = norm(np.array([q[0] * 0.3, q[1], 0.0]) if i > 1 else np.array([0.0, 0.0, 1.0]))
                acr = norm(np.cross(d, outn))
                if i <= 1:
                    acr = np.array([0, 1.0, 0]) if i == 0 else norm(np.array([0, 1.0, 0.3]))
                if q[2] > hip_z:
                    w = zblend(q[2], stops)
                    if q[2] > sh_z - 0.09:
                        k = min(1.0, (q[2] - (sh_z - 0.09)) / 0.06)
                        w = merge((w, 1 - k * 0.5), ([("clav_" + s, 1.0)], k * 0.5))
                else:
                    depth = min(1.0, (hip_z - q[2]) / max(hip_z - z_end, 0.1))
                    w = [("pelvis", 1.0 - 0.4 * depth), ("thigh_" + s, 0.4 * depth)]
                for kk, u in enumerate((-0.5, 0.0, 0.5)):
                    bulge = (0.004 if kk == 1 else 0.0)
                    p_ = q + acr * width * u - norm(np.array([0, 1.0, 0])) * bulge * (1 if i > 1 else 0)
                    grid[i, kk] = self.m.vert(p_, uv_in(r, 0.1 + 0.8 * (u + 0.5), 0.02 + 0.96 * i / (n - 1)), w, mat, g)
            for i in range(n - 1):
                for kk in range(2):
                    f = (grid[i, kk], grid[i + 1, kk], grid[i + 1, kk + 1], grid[i, kk + 1])
                    # face outward (away from the body)
                    a_, b_, c_ = (self.m.co[x] for x in f[:3])
                    nrm = np.cross(b_ - a_, c_ - a_)
                    out = a_ - np.array([0, 0.0, a_[2]]) if i > 1 else np.array([0, 0, 1.0])
                    self.m.faces.append(f if np.dot(nrm, out) > 0 else tuple(reversed(f)))
            below = [i for i, q in enumerate(path) if q[2] < hip_z]
            if below:
                self.m.cloth.append(dict(grid=grid[below[0]:], kind="skirt", inner=None, z_top=hip_z, hang=True, pad=0.022))

    def armband(self, side, t, width=0.022, r="leather", mat=MAT_NATURAL, sleeve=None):
        """A band round the arm at t (0 shoulder, 1 elbow, 2 wrist)."""
        P, j = self.P, self.j
        sh, el, wr = j("arm_" + side), j("fore_" + side), j("hand_" + side)
        r0 = P["arm_r"]
        if t <= 1.0:
            c, d = sh + (el - sh) * t, el - sh
            rad = r0 * (1.0 - 0.12 * max(0.0, t - 0.15) / 0.85)
        else:
            c, d = el + (wr - el) * (t - 1.0), wr - el
            rad = r0 * (0.88 - 0.22 * (t - 1.0))
        if t < 0.15:
            rad = r0 * (1.15 - 0.15 * t / 0.15)
        if sleeve and t < sleeve[2]:
            rad = rad * (1.32 + sleeve[3] * (t / max(sleeve[2], 0.1)) ** 2) + 0.006
        rad += 0.005
        up_w = limb_weights("arm_" + side, "fore_" + side, 1.0, 0.18)(t)
        dn = norm(d)
        rings = [tube_ring(c - dn * width / 2, d, rad, ref=(0, 1, 0)), tube_ring(c, d, rad * 1.04 + 0.002, ref=(0, 1, 0)),
                 tube_ring(c + dn * width / 2, d, rad, ref=(0, 1, 0))]
        loft(self.m, rings, 6, r, mat, lambda i, th, p: up_w, vs=[0.2, 0.5, 0.8])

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
        """Palm, four two-segment fingers and a thumb on the finger bones (vrig.HAND_POSES curl them)."""
        P, j, m, sk = self.P, self.j, self.m, self.sk
        wr = j("hand_" + s)
        d, f, n = sk.hand_d[s], sk.hand_f[s], sk.hand_n[s]
        L = P["hand"]
        pw = sk.palm_w
        th = pw * 0.36  # palm thickness
        hb = "hand_" + s
        fb = "fore_" + s

        def palm_ring(c, wk, tk, sk_=0.0):
            # theta 0 = back of the hand (-n), pi/2 = thumb side (+f); the back is domed, the palm flatter
            def ring(t):
                ct, st = math.cos(t), math.sin(t)
                back = -n * th * tk * 0.5 * ct * (1.15 if ct > 0 else 0.85)
                return c + back + f * (pw * wk * 0.5 * st) + f * pw * sk_
            return ring
        wr_r = P["arm_r"] * 0.62
        rings = [palm_ring(wr - d * 0.004, wr_r * 2 / pw, wr_r * 2 / th * 0.8),
                 palm_ring(wr + d * L * 0.22, 0.9, 1.0, 0.03),
                 palm_ring(wr + d * L * 0.45, 1.0, 0.85, 0.0)]
        ws = [[(fb, 0.45), (hb, 0.55)], [(hb, 1.0)], [(hb, 1.0)]]
        loft(m, rings, segs, "skin", MAT_SKIN, lambda i, t, p: ws[i], vs=[0.2, 0.5, 0.8],
             cap_start=(wr - d * 0.01, uv_in("skin", 0.5, 0.2)),
             cap_end=(wr + d * L * 0.47, uv_in("skin", 0.5, 0.85)),
             outward=lambda p, i: p - (wr + d * np.dot(p - wr, d)))
        ref = norm(n + f)
        for name, rad in (("index", 0.118), ("mid", 0.122), ("ring", 0.112), ("pinky", 0.098), ("thumb", 0.15)):
            b1, b2 = f"{name}1_{s}", f"{name}2_{s}"
            p1, p2 = j(b1), j(b2)
            l1, l2 = sk.finger_len[(name, s)]
            fd = sk.thumb_d[s] if name == "thumb" else d
            r = pw * rad
            base = p1 - fd * (0.012 if name != "thumb" else 0.0)
            tip = p2 + fd * l2 * 0.78
            rings = [tube_ring(base, fd, r * (1.05 if name != "thumb" else 1.25), ref=ref),
                     tube_ring(p2, fd, r * 0.92, ref=ref),
                     tube_ring(tip, fd, r * 0.8, ref=ref)]
            w1 = [(hb, 0.5), (b1, 0.5)] if name != "thumb" else [(hb, 0.65), (b1, 0.35)]
            ws_f = [w1, [(b1, 0.5), (b2, 0.5)], [(b2, 1.0)]]
            loft(m, rings, 4, "skin", MAT_SKIN, lambda i, t, p, ws_f=ws_f: ws_f[i], vs=[0.4, 0.65, 0.9],
                 cap_end=(p2 + fd * l2 * 1.0, uv_in("skin", 0.5, 0.95)))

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
            hw_ = 0.038 * k * wk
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


def build_keeper_staff(b, height):
    """The shrine keeper's staff: a straight shaft crowned with a carved spiral disc and two leaves."""
    m = b.m
    o = b.j("staff")
    pts = [np.array([0.0, 0.0, 0.0]), np.array([0.004, 0, height * 0.5]), np.array([0.0, 0, height])]
    prop_tube(m, "staff", o, pts, [0.012, 0.014, 0.016], "wood", MAT_NATURAL, segs=6, ref=(0, 1, 0))
    top = o + np.array([0.0, 0.0, height + 0.045])
    b.disc(top, np.array([0.0, -1.0, 0.0]), 0.05, "pendant", [("staff", 1.0)])
    for sx in (1, -1):
        b.leaf_card(top + np.array([sx * 0.02, 0.0, -0.035]), np.array([sx * 0.8, 0.0, 0.6]), np.array([0, 1.0, 0]),
                    0.08, 0.02, [("staff", 1.0)])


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


def build_mallet(b):
    """Builder's mallet (build). Frame: right-hand grip at the origin, handle along +Z, a stout wooden head
    across its end with its axis along Y (the -Y face strikes)."""
    m = b.m
    o = b.j("mallet")
    L = 0.28
    pts = [np.array([0, 0, z]) for z in (-0.07, 0.12, L - 0.02)]
    prop_tube(m, "mallet", o, pts, [0.017, 0.015, 0.018], "wood", MAT_NATURAL, segs=6)
    hc = np.array([0, 0.0, L + 0.035])  # vanims.MALLET_FACE = (0, -0.105, 0.315)
    pts = [hc + np.array([0, y, 0]) for y in (-0.105, -0.092, 0.092, 0.105)]
    prop_tube(m, "mallet", o, pts, [0.046, 0.054, 0.054, 0.046], "bark", MAT_NATURAL, segs=8, ref=(0, 0, 1))
    # a binding ring where the handle meets the head
    prop_tube(m, "mallet", o, [np.array([0, 0, L - 0.05]), np.array([0, 0, L - 0.015])], [0.022, 0.022], "raffia",
              MAT_NATURAL, segs=6, cap=False)


def build_stake(b):
    """The stake a builder drives (build). Frame: where it enters the ground at the origin, shaft along +Z,
    its top at 0.9 m (scaled with the villager like the other props)."""
    m = b.m
    o = b.j("stake")
    H = 0.9
    pts = [np.array([0, 0, z]) for z in (-0.08, 0.25, H - 0.05, H)]
    prop_tube(m, "stake", o, pts, [0.034, 0.036, 0.036, 0.031], "bark", MAT_NATURAL, segs=6, ref=(0, 1, 0))
    # loose earth heaped round its foot
    rings = [tube_ring(o + np.array([0, 0, z]), (0, 0, 1), r) for z, r in ((0.0, 0.13), (0.025, 0.08), (0.04, 0.04))]
    loft(m, rings, 7, "clay", MAT_NATURAL, lambda i, th, p: [("stake", 1.0)])


def build_pole(b, thatch=False):
    """carry_pole: a long frame pole, or a bundle of thatch tied twice. Frame: where it rests on the
    shoulder at the origin, running along +Z toward its front end."""
    m = b.m
    o = b.j("pole")
    if not thatch:
        pts = [np.array([0.0, 0.0, z]) for z in (-1.35, -0.6, 0.2, 0.75, 1.15)]
        pts[2][0] += 0.012  # not quite straight
        prop_tube(m, "pole", o, pts, [0.03, 0.029, 0.027, 0.025, 0.021], "bark", MAT_NATURAL, segs=6, ref=(0, 1, 0))
        return
    prof = [(-0.78, 0.05), (-0.72, 0.105), (-0.5, 0.098), (-0.36, 0.074), (-0.1, 0.09), (0.24, 0.072),
            (0.42, 0.092), (0.62, 0.11), (0.68, 0.06)]
    rings = [tube_ring(o + np.array([0, 0, z]), (0, 0, 1), r, ref=(1, 0, 0), squash=0.85) for z, r in prof]
    loft(m, rings, 9, "raffia", MAT_NATURAL, lambda i, th, p: [("pole", 1.0)],
         vs=[0.02 + 0.96 * k / (len(prof) - 1) for k in range(len(prof))])
    for z in (-0.36, 0.24):
        rings = [tube_ring(o + np.array([0, 0, z + dz]), (0, 0, 1), 0.082, ref=(1, 0, 0), squash=0.85)
                 for dz in (-0.022, 0.022)]
        loft(m, rings, 8, "wicker", MAT_NATURAL, lambda i, th, p: [("pole", 1.0)])


# Who carries a pole and who a bundle of thatch (carry_pole).
THATCH = {"woman", "elder_woman", "girl", "keeper", "mother"}


# ------------------------------------------------------------------------------------- outfits
# Optional parts per variant (Crowd shows each with a probability; some are exclusive): see PARTS.
PARTS = {
    "woman": [("apron", 0.4), ("shawl", 0.6), ("headband", 0.3)],
    "man": [("vest", 0.7), ("headband", 0.4), ("shoulder cloth", 0.3)],
    "elder_woman": [("bun", 0.5), ("headscarf", 0.5), ("apron", 0.4)],
    "elder_man": [("mantle", 0.65), ("headband", 0.3)],
    "girl": [("flower crown", 0.6), ("apron", 0.3), ("shawl", 0.25)],
    "boy": [("headband", 0.45), ("vest", 0.35)],
    "keeper": [("mantle", 0.4)],
    "gatherer": [("satchel", 0.75), ("arm bands", 0.6), ("beads", 0.5)],
    "mother": [("apron", 0.55), ("headscarf", 0.65), ("bun", 0.35)],
    "toddler": [("beads", 0.4)],
}
# Pairs of parts of which exactly one is shown.
EXCLUSIVE = {"elder_woman": [(1, 2)], "mother": [(2, 3)]}


def build(variant):
    b = Builder(variant)
    P, j, m = b.P, b.j, b.m
    center, ha, hb, hc = b.head_geom()
    pel, sp, ch = j("pelvis")[2], j("spine")[2], j("chest")[2]
    knee_z = j("shin_L")[2]
    ank = P["ankle_h"]

    def limbs(sleeve=None, leg_top=0.45, bands=(), wrist=True, leg_cloth=None):
        with b.part("arms, hands, legs"):
            for s in "LR":
                b.arm(s, sleeve=sleeve)
                if leg_cloth:
                    leg_cloth(s)
                else:
                    b.leg(s, top_t=leg_top)
                b.foot(s)
        with b.part("jewellery"):
            for s, t in bands:
                b.armband(s, t, sleeve=sleeve)
            if wrist:
                for s in "LR":
                    b.armband(s, 1.86, width=0.016, r="beads", sleeve=sleeve)

    with b.part("head"):
        b.head()
        b.neck()

    if variant == "woman":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_B, bottom=pel - 0.02, shoulder_cover=False)
            b.skirt(sp + 0.01, knee_z - 0.2, P["waist_w"] + 0.015, P["hip_r"] + 0.11, mat=MAT_A)
            b.sash(sp - 0.015, width=0.07, knot_side=1)
            with b.optional(1):
                b.apron(sp - 0.02, knee_z - 0.06)
            with b.optional(2):
                b.mantle(ch - 0.02, r="shawl", mat=MAT_C, open_front=0.55, front_drop=0.16, back_drop=0.05)
        limbs(bands=[("L", 0.32)])
        with b.part("hair"):
            b.hair_cap("hair_dark", front=0.6, side=0.05, back=-0.5, top_puff=0.016)
            b.braid()
            b.locks("hair_dark", length=0.13)
            b1, b2 = j("braid1"), j("braid2")
            for k, t in enumerate((0.15, 0.55, 0.95)):
                p = b1 + (b2 - b1) * t + np.array([0.03 * (1 if k % 2 else -1), 0.022, 0])
                w = [("head", 1 - t), ("braid1", t)] if t < 1 else [("braid1", 1.0)]
                b.flower(p, np.array([0.5 * (1 if k % 2 else -1), 1.0, 0.1]), 0.026, w, spin=k)
            b.flower(center + np.array([ha * 0.82, -hb * 0.35, hc * 0.48]), np.array([1, -0.4, 0.4]), 0.034,
                     [("head", 1.0)], spin=0.3)
            b.flower(center + np.array([ha * 0.92, -hb * 0.02, hc * 0.36]), np.array([1, 0.1, 0.3]), 0.026,
                     [("head", 1.0)], kind="blossom_white", spin=0.9)
            with b.optional(3):
                b.headwrap("band", tails=2, tail_len=0.14)
        with b.part("jewellery"):
            b.beads(z_off=-0.015, drop=0.04, pendant="pendant")
            b.beads(z_off=-0.03, r_scale=1.12, drop=0.075, shift=3)
    elif variant == "man":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_B, bottom=pel - 0.02)
            with b.optional(1):
                b.torso("cloth_skirt", MAT_A, bottom=sp - 0.04, grow=0.016, open_front=True, segs=10)  # vest
            b.skirt(sp + 0.01, knee_z + 0.07, P["waist_w"] + 0.012, P["hip_r"] + 0.05, r="cloth_top", mat=MAT_B,
                    segs=12, n=4, thigh_follow=0.6)
            b.sash(sp - 0.01, width=0.07, knot_side=-1)
            with b.optional(3):
                b.mantle(ch + 0.04, r="shawl", mat=MAT_D, spread=1.02, open_front=0.75, front_drop=0.08)
        sleeve = ("sleeve", MAT_B, 1.35, 0.15)
        limbs(sleeve=sleeve, bands=[("L", 1.55), ("R", 1.55)], wrist=False,
              leg_cloth=lambda s: (b.leg(s, top_t=0.2, bottom_t=0.8, r="trouser", mat=MAT_C, grow=0.022, cuff=True,
                                         flare=0.012), b.leg(s, top_t=0.78, bottom_t=1.0)))
        with b.part("hair"):
            b.hair_cap("hair_dark", front=0.66, side=0.18, back=-0.4, top_puff=0.012)
            b.bun(center + np.array([0, hb * 0.42, hc * 0.95]), 0.058, "hair_dark", segs=7, rings=4)
            with b.optional(2):
                b.headwrap("band", tails=2, tail_len=0.12)
        with b.part("jewellery"):
            b.beads(z_off=-0.02, r_scale=1.05, drop=0.06, pendant="pendant", bead=0.013)
    elif variant == "elder_woman":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_B, bottom=pel - 0.02)
            b.skirt(sp + 0.01, ank + 0.04, P["waist_w"] + 0.02, P["hip_r"] + 0.12, mat=MAT_A, n=9)
            with b.optional(3):
                b.apron(sp - 0.02, knee_z - 0.12, half_angle=0.7)
            b.mantle(sp + 0.06, r="shawl", mat=MAT_C, spread=1.04, open_front=0.5, front_drop=0.12, back_drop=0.08)
        limbs(sleeve=("sleeve", MAT_B, 1.55, 0.25), leg_top=0.7)
        with b.part("hair"):
            b.hair_cap("hair_grey", front=0.6, side=0.12, back=-0.35, top_puff=0.012)
            with b.optional(1):
                b.locks("hair_grey", length=0.07, z0=0.3)
                b.bun(center + np.array([0, hb * 0.8, hc * 0.42]), 0.064, "hair_grey", segs=7, rings=4)
                b.flower(center + np.array([ha * 0.35, hb * 1.0, hc * 0.6]), np.array([0.4, 1, 0.3]), 0.032,
                         [("head", 1.0)], spin=0.4)
            with b.optional(2):
                b.headwrap("scarf", tails=2, tail_len=0.13)
        with b.part("jewellery"):
            b.beads(z_off=-0.02, drop=0.05, shift=1)
            b.beads(z_off=-0.035, r_scale=1.12, drop=0.085, pendant="shell", shift=5)
        with b.part("props"):
            build_staff(b, height=P["leg"] * 1.18)
    elif variant == "elder_man":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_B, bottom=pel - 0.02)
            b.skirt(sp + 0.01, ank + 0.03, P["waist_w"] + 0.02, P["hip_r"] + 0.09, r="robe", mat=MAT_A, n=9)
            b.sash(sp - 0.01, width=0.06, knot_side=1)
            with b.optional(1):
                b.mantle(j("pelvis")[2] - 0.12, r="shawl", mat=MAT_C, spread=1.06, open_front=0.62, front_drop=0.18,
                         back_drop=0.02)
        limbs(sleeve=("sleeve", MAT_A, 1.8, 0.35), leg_top=0.75, wrist=False, bands=[("L", 1.85), ("R", 1.85)])
        with b.part("hair"):
            b.hair_cap("hair_grey", front=0.5, side=0.12, back=-0.4)
            b.bun(center + np.array([0, hb * 0.3, hc * 1.02]), 0.046, "hair_grey", segs=7, rings=4)
            # beard: a full wedge under the chin
            rings = []
            for zz, wk, fk in ((-0.2, 0.98, 0.0), (-0.6, 0.9, 0.016), (-0.98, 0.7, 0.032), (-1.38, 0.44, 0.044),
                               (-1.72, 0.14, 0.05)):
                c0 = center + np.array([0, -hb * 0.55 - fk, hc * zz])

                def f(th, c0=c0, wk=wk):
                    return c0 + np.array([math.sin(th) * ha * 0.88 * wk, math.cos(th) * hb * 0.5 * wk, 0])
                rings.append(f)
            loft(m, rings, 8, "hair_grey", MAT_HAIR, lambda i, th, p: [("head", 1.0)], u_range=(0.25, 0.75),
                 vs=[0.0, 0.3, 0.55, 0.8, 1.0], outward=lambda p, i: p - (center + np.array([0, 0, p[2] - center[2]])))
            with b.optional(2):
                b.headwrap("band", tails=0)
        with b.part("jewellery"):
            b.beads(z_off=-0.035, r_scale=1.05, drop=0.07, pendant="pendant", bead=0.013, shift=2)
    elif variant == "girl":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_A, bottom=pel - 0.02)
            b.skirt(sp + 0.005, knee_z - 0.04, P["waist_w"] + 0.012, P["hip_r"] + 0.09, mat=MAT_A, segs=12, n=5,
                    thigh_follow=0.5)
            b.sash(sp - 0.005, width=0.045, knot_side=1, tails=False, grow=0.008)
            with b.optional(2):
                b.apron(sp - 0.015, knee_z, half_angle=0.6, rows=4, cols=5)
            with b.optional(3):
                b.mantle(ch, r="shawl", mat=MAT_C, open_front=0.6, front_drop=0.08)
        limbs(sleeve=("sleeve", MAT_A, 0.45, 0.2), leg_top=0.4, wrist=True)
        with b.part("hair"):
            b.hair_cap("hair_dark", front=0.62, side=0.05, back=-0.5)
            b.braid(r0=0.03)
            b.locks("hair_dark", length=0.09)
            b.flower(center + np.array([ha * 0.85, -hb * 0.2, hc * 0.45]), np.array([1, -0.2, 0.4]), 0.03,
                     [("head", 1.0)], spin=0.2)
            with b.optional(1):
                b.flower_crown(n=7, size=0.03)
        with b.part("jewellery"):
            b.beads(z_off=-0.012, r_scale=0.92, drop=0.035, bead=0.01, n=12)
    elif variant == "boy":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_A, bottom=pel - 0.02)
            with b.optional(2):
                b.torso("cloth_skirt", MAT_B, bottom=sp - 0.02, grow=0.014, open_front=True, segs=10)
            b.skirt(sp + 0.005, knee_z + 0.07, P["waist_w"] + 0.012, P["hip_r"] + 0.045, r="cloth_top", mat=MAT_A,
                    segs=12, n=4, thigh_follow=0.7)
            b.sash(sp - 0.008, width=0.05, knot_side=-1, grow=0.01)
        limbs(sleeve=("sleeve", MAT_A, 0.5, 0.15), wrist=True,
              leg_cloth=lambda s: (b.leg(s, top_t=0.25, bottom_t=0.52, r="trouser", mat=MAT_C, grow=0.016, cuff=True),
                                   b.leg(s, top_t=0.5)))
        with b.part("hair"):
            b.hair_cap("hair_dark", front=0.62, side=0.15, back=-0.38, thick=1.1, top_puff=0.02)
            for k in range(11):
                th = (k * 2.39996) % TAU
                el = 0.3 + 0.55 * ((k * 0.618) % 1.0)
                dirv = np.array([math.sin(th) * math.cos(el), math.cos(th) * math.cos(el), math.sin(el)])
                base = center + dirv * np.array([ha, hb, hc]) * 1.03
                tip = base + norm(dirv + np.array([0, 0.3, 0.25])) * 0.055
                prop_tube(m, "head", np.zeros(3), [base, tip], [0.022, 0.003], "hair_dark", MAT_HAIR, segs=4, cap=False)
            with b.optional(1):
                b.headwrap("band", tails=1, tail_len=0.1)
        with b.part("jewellery"):
            b.beads(z_off=-0.015, r_scale=0.92, drop=0.045, pendant="pendant", bead=0.011, n=12)
    elif variant == "keeper":
        with b.part("clothes"):
            b.torso("robe", MAT_B, bottom=pel - 0.02)
            b.skirt(sp + 0.01, ank + 0.015, P["waist_w"] + 0.02, P["hip_r"] + 0.12, r="robe", mat=MAT_B, n=9)
            b.sash(sp - 0.01, width=0.03, knot_side=1, tails=True, grow=0.016)
            b.stole(knee_z - 0.1)
            with b.optional(1):
                b.mantle(ch - 0.04, r="shawl", mat=MAT_D, spread=1.05, open_front=0.85, front_drop=0.1, back_drop=0.12)
        limbs(sleeve=("sleeve", MAT_B, 1.78, 0.5), leg_top=0.8, wrist=False, bands=[("L", 1.88), ("R", 1.88)])
        with b.part("hair"):
            b.hair_cap("hair_grey", front=0.58, side=0.14, back=-0.6, top_puff=0.01)
            b.long_hair("hair_grey", j("chest")[2] - 0.12)
            b.leaf_crown(n=11, length=0.12, flowers=5)
        with b.part("jewellery"):
            b.beads(z_off=-0.01, drop=0.045, shift=0)
            b.beads(z_off=-0.025, r_scale=1.12, drop=0.08, shift=2, pendant="shell")
            b.beads(z_off=-0.04, r_scale=1.24, drop=0.13, shift=5, pendant="pendant", bead=0.014)
        with b.part("props"):
            build_keeper_staff(b, height=P["leg"] * 1.45)
    elif variant == "gatherer":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_B, bottom=pel - 0.02, shoulder_cover=False)
            b.skirt(sp + 0.01, j("thigh_L")[2] - 0.2, P["waist_w"] + 0.012, P["hip_r"] + 0.07, r="cloth_skirt",
                    mat=MAT_A, segs=12, n=4, thigh_follow=0.7)
            b.sash(sp - 0.01, width=0.06, knot_side=1)
            with b.optional(1):
                b.satchel("R")
        limbs(wrist=False,
              leg_cloth=lambda s: (b.leg(s, top_t=0.3, bottom_t=0.93, r="trouser", mat=MAT_C, grow=0.008, cuff=True),
                                   b.leg(s, top_t=0.92, bottom_t=1.0)))
        with b.part("jewellery"):
            with b.optional(2):
                for s in "LR":
                    b.armband(s, 0.32, width=0.03)
                    b.armband(s, 1.84, width=0.02)
        with b.part("hair"):
            b.hair_cap("hair_dark", front=0.62, side=0.15, back=-0.45)
            b.headwrap("band", tails=2, tail_len=0.26)
        with b.part("jewellery"):
            with b.optional(3):
                b.beads(z_off=-0.02, r_scale=1.02, drop=0.05, pendant="shell", bead=0.012, shift=4)
    elif variant == "mother":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_B, bottom=pel - 0.02, shoulder_cover=False)
            b.skirt(sp + 0.01, knee_z - 0.18, P["waist_w"] + 0.016, P["hip_r"] + 0.11, mat=MAT_A)
            b.sash(sp - 0.015, width=0.065, knot_side=-1)
            with b.optional(1):
                b.apron(sp - 0.02, knee_z - 0.08)
        with b.part("baby"):
            b.baby()
        limbs(sleeve=("sleeve", MAT_B, 0.55, 0.15), bands=[("R", 1.0)])
        with b.part("hair"):
            b.hair_cap("hair_dark", front=0.6, side=0.08, back=-0.5, top_puff=0.012)
            with b.optional(3):
                b.locks("hair_dark", length=0.1)
                b.bun(center + np.array([0, hb * 0.85, -hc * 0.1]), 0.062, "hair_dark", segs=7, rings=4)
                b.flower(center + np.array([ha * 0.6, hb * 0.85, hc * 0.1]), np.array([0.6, 1, 0.2]), 0.028,
                         [("head", 1.0)], kind="marigold", spin=0.4)
            with b.optional(2):
                b.headwrap("scarf", tails=2, tail_len=0.15)
        with b.part("jewellery"):
            b.beads(z_off=-0.015, drop=0.035, shift=6)
    elif variant == "toddler":
        with b.part("clothes"):
            b.torso("cloth_top", MAT_A, bottom=pel - 0.02)
            b.skirt(sp + 0.005, knee_z + 0.02, P["waist_w"] + 0.01, P["hip_r"] + 0.05, mat=MAT_A, segs=12, n=4,
                    thigh_follow=0.6, inner=False)
            b.sash(sp - 0.004, width=0.03, knot_side=1, tails=False, grow=0.006)
        limbs(sleeve=("sleeve", MAT_A, 0.4, 0.15), leg_top=0.35, wrist=False)
        with b.part("hair"):
            b.hair_cap("hair_dark", front=0.55, side=0.1, back=-0.4, thick=1.05)
            top = center + np.array([0, 0.0, hc * 1.02])
            prop_tube(m, "head", np.zeros(3), [top, top + np.array([0, -0.005, 0.05]), top + np.array([0.012, 0.0, 0.075])],
                      [0.017, 0.012, 0.004], "hair_dark", MAT_HAIR, segs=5, cap=False)
            b.flower(top + np.array([0.0, -0.022, 0.012]), np.array([0, -1.0, 0.5]), 0.024, [("head", 1.0)],
                     kind="marigold", spin=0.2)
        with b.part("jewellery"):
            with b.optional(1):
                b.beads(z_off=-0.006, r_scale=0.9, drop=0.02, bead=0.008, n=10, shift=1)

    # props: children get smaller tools and loads (scaled about each prop's anchor); toddlers have none
    if variant != "toddler":
        k = prop_scale(P)
        with b.part("props"):
            pole = lambda b_: build_pole(b_, thatch=variant in THATCH)  # noqa: E731
            for fn in (build_axe, build_hoe, build_loads, build_mallet, build_stake, pole):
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
