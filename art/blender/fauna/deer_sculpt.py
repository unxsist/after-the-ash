"""The deer as signed distance fields: lofts along the skeleton whose sections are read off the concept (doe_side.png, doe_top_rear.png, the turnaround's front).

One field per part, unioned smoothly, in metres, Blender axes (X right, Y nose, Z up). The rest pose stands square; deer_rig.pose_concept() swings the legs into the
concept's stance for the silhouette IoU. `parts(P)` returns each part's distance, which is also what the skin weights use: a vertex goes with the bones of the parts it's near.

A section: r_up on the normal's side of the path, r_down on the other, half width hw, superellipse exponent n (above 2 is boxier: flat planes with soft edges, not a sausage),
skew (positive: wider on the normal's side). That is what makes it a sculpted animal rather than an egghead: every loft has its own planes.
"""
import math
import os
import sys

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
if HERE not in sys.path:
    sys.path.insert(0, HERE)
import deer_rig as R  # noqa: E402
from deer_rig import Y, Z, Yd, Zd  # noqa: E402


def smin(a, b, k):
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
    return b + (a - b) * h - k * h * (1.0 - h)


def smax(a, b, k):
    return -smin(-a, -b, k)


def _spline(a, f=4):
    """Catmull-Rom through the stations, f segments per span."""
    a = np.asarray(a, np.float32)
    squeeze = a.ndim == 1
    if squeeze:
        a = a[:, None]
    m = len(a)
    if m < 3:
        return a[:, 0] if squeeze else a
    i = np.arange((m - 1) * f + 1) / f
    k = np.minimum(i.astype(int), m - 2)
    s = (i - k)[:, None]
    p0 = a[np.maximum(k - 1, 0)]
    p1 = a[k]
    p2 = a[k + 1]
    p3 = a[np.minimum(k + 2, m - 1)]
    out = 0.5 * (2 * p1 + (p2 - p0) * s + (2 * p0 - 5 * p1 + 4 * p2 - p3) * s ** 2 + (3 * p1 - p0 - 3 * p2 + p3) * s ** 3)
    out = out.astype(np.float32)
    return out[:, 0] if squeeze else out


class Loft:
    """A section swept along a polyline in the sagittal (y, z) plane."""

    def __init__(self, name, path, up, down, hw, xc=0.0, n=2.0, skew=0.0, cap=1.0, mirror=False):
        self.name = name
        m = len(path)
        arr = lambda v: np.full(m, float(v), np.float32) if np.isscalar(v) else np.array(v, np.float32)
        # The stations are read off the concept: resampled along a smooth curve, or every station is a crease in the skin (the ribs of ridges that showed in the sun).
        self.path = _spline(np.array(path, np.float32))
        self.up, self.down, self.hw, self.xc, self.n, self.skew = (_spline(arr(a)) for a in (up, down, hw, xc, n, skew))
        self.cap = cap
        self.mirror = mirror
        lo = self.path.min(0)
        hi = self.path.max(0)
        reach = float(max(self.up.max(), self.down.max())) * 1.4 + 0.05
        self.lo = lo - reach
        self.hi = hi + reach
        wide = float((np.abs(self.xc) + self.hw).max()) * 1.4 + 0.05
        self.xmax = wide
        seg = self.path[1:] - self.path[:-1]
        self.seg = seg
        self.seglen = np.sqrt((seg * seg).sum(1))
        self.t = seg / self.seglen[:, None]
        self.nrm = np.stack([-self.t[:, 1], self.t[:, 0]], 1)

    def __call__(self, P, far=0.3):
        out = np.full(len(P), far, np.float32)
        x = np.abs(P[:, 0]) if self.mirror else P[:, 0]
        q = P[:, 1:3]
        sel = np.flatnonzero((q[:, 0] > self.lo[0]) & (q[:, 0] < self.hi[0]) & (q[:, 1] > self.lo[1]) & (q[:, 1] < self.hi[1]) & (np.abs(x) < self.xmax))
        if len(sel) == 0:
            return out
        q = q[sel]
        x = x[sel]
        # the nearest point on the polyline
        rel = q[:, None, :] - self.path[:-1][None]
        along = (rel * self.t[None]).sum(2)
        tt = np.clip(along, 0.0, self.seglen[None])
        foot = rel - tt[..., None] * self.t[None]
        dist2 = (foot * foot).sum(2)
        s = dist2.argmin(1)
        i = np.arange(len(q))
        a = tt[i, s] / self.seglen[s]
        beyond = along[i, s] - tt[i, s]
        v = (foot[i, s] * self.nrm[s]).sum(1)
        lerp = lambda arr: arr[s] + (arr[s + 1] - arr[s]) * a
        up, down, hw, xc, n, sk = lerp(self.up), lerp(self.down), lerp(self.hw), lerp(self.xc), lerp(self.n), lerp(self.skew)
        r = np.where(v > 0, up, down)
        vr = v / np.maximum(r, 1e-4)
        hw_eff = np.maximum(hw * (1.0 + sk * np.clip(vr, -1.0, 1.0)), 1e-3)
        ux = np.abs(x - xc) / hw_eff
        uv = np.abs(vr)
        # past the ends of the path: rounded off
        endr = np.minimum(r, hw) * self.cap
        ua = np.abs(beyond) / np.maximum(endr, 1e-3)
        f = (ux ** n + uv ** n + ua ** n) ** (1.0 / n)
        d = (f - 1.0) * np.minimum(r, hw_eff)
        out[sel] = d
        return out


def _py(tab, zero):
    """[(px, top py, bottom py, half width, ...)] along a straight path at py = zero -> path, up, down."""
    path = [(Y(t[0]), Z(zero)) for t in tab]
    up = [(zero - t[1]) * R.K for t in tab]
    down = [(t[2] - zero) * R.K for t in tab]
    return path, up, down


# ---------------------------------------------------------------- the sections, from the concepts' contours
ZERO_TORSO = 430.0
TORSO = [  # px, top py, bottom py, half width (m; the top view, 1.155 side px per top px)
    (354, 395, 448, 0.04), (362, 352, 498, 0.095), (390, 330, 550, 0.165), (420, 319, 560, 0.195), (450, 308, 560, 0.21), (480, 300, 555, 0.22), (510, 297, 545, 0.222),
    (540, 297, 532, 0.225), (570, 298, 530, 0.225), (600, 300, 546, 0.23), (630, 304, 560, 0.232), (660, 308, 568, 0.243), (690, 311, 572, 0.246), (720, 313, 573, 0.244),
    (750, 313, 571, 0.234), (780, 313, 567, 0.208), (810, 310, 565, 0.187), (840, 303, 565, 0.172), (870, 297, 566, 0.158), (900, 296, 562, 0.13), (930, 300, 558, 0.112),
    (960, 305, 548, 0.098), (990, 318, 522, 0.08), (1008, 335, 490, 0.062)]
NECK = [  # px, py on the axis, up (the mane side), down (the throat side), half width; along the axis from inside the chest to behind the head. (Thick at the base, as the game-camera concept has it, not the side sheet's giraffe.)
    (955, 440, 0.15, 0.16, 0.12), (985, 395, 0.155, 0.17, 0.112), (1015, 345, 0.115, 0.19, 0.098), (1045, 295, 0.08, 0.185, 0.088), (1070, 250, 0.062, 0.16, 0.074),
    (1095, 205, 0.052, 0.125, 0.064), (1115, 160, 0.05, 0.09, 0.057), (1128, 125, 0.042, 0.06, 0.052)]
ZERO_HEAD = 150.0
HEAD = [  # px, top py, bottom py, half width
    (1105, 108, 188, 0.042), (1130, 92, 200, 0.058), (1150, 90, 206, 0.07), (1170, 95, 205, 0.079), (1200, 103, 195, 0.08), (1230, 120, 190, 0.058), (1260, 130, 184, 0.046), (1290, 140, 182, 0.038), (1308, 148, 172, 0.026)]
TAIL = [(372, 345, 0.03, 0.03, 0.028), (345, 375, 0.03, 0.036, 0.03), (328, 410, 0.016, 0.03, 0.026), (319, 442, 0.004, 0.008, 0.008)]

# Fore leg, at rest. Along the path (elbow ... fetlock) in px of the neutral leg: front radius, back radius (both from the concept's near leg), half width and x (the front view).
FORE_LEG = [  # py, px, front, back, half width, x
    (505, 893, 0.075, 0.085, 0.055, 0.092), (560, 888, 0.058, 0.07, 0.048, 0.08), (620, 886, 0.046, 0.055, 0.039, 0.07), (670, 885, 0.04, 0.046, 0.033, 0.064), (700, 885, 0.036, 0.04, 0.03, 0.06),
    (720, 885, 0.039, 0.037, 0.031, 0.058), (745, 884, 0.032, 0.032, 0.025, 0.057), (770, 883, 0.026, 0.026, 0.018, 0.056), (820, 881, 0.024, 0.024, 0.0165, 0.055), (870, 879, 0.025, 0.026, 0.0175, 0.055),
    (905, 878, 0.0265, 0.031, 0.021, 0.055), (932, 880, 0.03, 0.033, 0.0225, 0.055), (955, 892, 0.026, 0.028, 0.0215, 0.055), (972, 904, 0.024, 0.027, 0.023, 0.055)]
# Hind leg: the thigh on a straight axis from the hip to the hock, its belly toward the stifle; then the cannon.
THIGH = [  # px, py, front, back, half width, x
    (480, 395, 0.09, 0.12, 0.09, 0.1), (470, 430, 0.13, 0.13, 0.105, 0.118), (452, 480, 0.15, 0.105, 0.098, 0.128), (432, 530, 0.14, 0.06, 0.083, 0.128), (410, 585, 0.118, 0.04, 0.062, 0.121), (392, 630, 0.083, 0.043, 0.047, 0.112), (376, 665, 0.052, 0.046, 0.038, 0.103), (365, 690, 0.04, 0.05, 0.039, 0.098)]
CANNON = [  # py, px, front, back, half width, x
    (680, 364, 0.042, 0.05, 0.04, 0.098), (710, 367, 0.037, 0.047, 0.037, 0.098), (740, 368, 0.034, 0.038, 0.03, 0.098), (775, 369, 0.03, 0.031, 0.022, 0.098), (820, 370, 0.0275, 0.028, 0.0175, 0.099), (870, 371, 0.028, 0.029, 0.018, 0.1),
    (905, 372, 0.0275, 0.032, 0.0225, 0.102), (932, 374, 0.03, 0.034, 0.024, 0.104), (955, 386, 0.026, 0.029, 0.0225, 0.105), (972, 398, 0.024, 0.027, 0.023, 0.105)]


def _leg_loft(name, tab, n=2.3, skew=0.0, cap=1.0):
    path = [(Y(t[1]), Z(t[0])) for t in tab]
    return Loft(name, path, [t[2] for t in tab], [t[3] for t in tab], [t[4] for t in tab], xc=[t[5] for t in tab], n=n, skew=skew, cap=cap, mirror=True)


# Where the body's soft planes sit, in the frame's pixels: the hip point, the flank hollow, the groove behind the shoulder (two ends)
BODY_MARKS = dict(hip=(500, 345), flank=(570, 450), groove=((835, 345), (810, 520)), flank_x=0.262, hip_x=0.115)  # (flank_x: at 0.24 the loin was a wasp waist from the god camera)
SCAP = [(858, 345), (915, 410), (960, 475)]
ARM = [(965, 470), (925, 497), (893, 525)]


def _stretch(a, m):
    """A per-station list resampled to m stations."""
    a = np.asarray(a, np.float32)
    return list(np.interp(np.linspace(0.0, 1.0, m), np.linspace(0.0, 1.0, len(a)), a))


def body_lofts(torso, zero_torso, neck, tail, fore, thigh, cannon, scap, arm):
    """Every loft of the body from its tables, in the current frame's pixels. (The head isn't here: it's always the doe's, HEAD_L.)"""
    tp, tu, td = _py(torso, zero_torso)
    m = len(torso)
    return dict(
        TORSO_L=Loft("torso", tp, tu, td, [t[3] for t in torso], n=_stretch([2.15] * 8 + [2.3] * 8 + [2.5] * 8, m), skew=_stretch([-0.08] * 7 + [-0.2] * 9 + [-0.3] * 8, m), cap=0.8),
        NECK_L=Loft("neck", [(Y(t[0]), Z(t[1])) for t in neck], [t[2] for t in neck], [t[3] for t in neck], [t[4] for t in neck], n=[2.2] * len(neck), skew=[-0.3] * len(neck)),
        TAIL_L=Loft("tail", [(Y(t[0]), Z(t[1])) for t in tail], [t[2] for t in tail], [t[3] for t in tail], [t[4] for t in tail], n=2.0),
        FORE_L=_leg_loft("fore", fore, n=2.4),
        THIGH_L=Loft("thigh", [(Y(t[0]), Z(t[1])) for t in thigh], [t[2] for t in thigh], [t[3] for t in thigh], [t[4] for t in thigh], xc=[t[5] for t in thigh], n=2.25, mirror=True),
        CANNON_L=_leg_loft("cannon", cannon, n=2.4),
        # The shoulder: a plate over the ribs (scapula and its muscles) with a flat face, and the upper arm from the shoulder point to the elbow.
        SCAP_L=Loft("scap", [(Y(q[0]), Z(q[1])) for q in scap], [0.05, 0.09, 0.055], [0.06, 0.1, 0.07], [0.022, 0.04, 0.03], xc=[0.06, 0.085, 0.06], n=2.5, mirror=True),
        ARM_L=Loft("arm", [(Y(q[0]), Z(q[1])) for q in arm], [0.05, 0.075, 0.075], [0.06, 0.075, 0.085], [0.03, 0.045, 0.055], xc=[0.058, 0.078, 0.09], n=2.4, mirror=True),
    )


_hp, _hu, _hd = _py(HEAD, ZERO_HEAD)
HEAD_L = Loft("head", _hp, _hu, _hd, [t[3] for t in HEAD], n=[2.2, 2.3, 2.4, 2.5, 2.5, 2.5, 2.5, 2.4, 2.2], skew=[-0.2, -0.3, -0.32, -0.3, -0.25, -0.2, -0.18, -0.15, 0.0], cap=0.6)
DOE_LOFTS = body_lofts(TORSO, ZERO_TORSO, NECK, TAIL, FORE_LEG, THIGH, CANNON, SCAP, ARM)
TORSO_L, NECK_L, TAIL_L, FORE_L, THIGH_L, CANNON_L, SCAP_L, ARM_L = (DOE_LOFTS[k] for k in ("TORSO_L", "NECK_L", "TAIL_L", "FORE_L", "THIGH_L", "CANNON_L", "SCAP_L", "ARM_L"))


def _mirror(P):
    q = P.copy()
    q[:, 0] = np.abs(q[:, 0])
    return q


def ellipsoid(P, c, r):
    q = (P - np.asarray(c, np.float32)) / np.asarray(r, np.float32)
    k0 = np.sqrt((q * q).sum(1))
    q2 = q / np.asarray(r, np.float32)
    k1 = np.sqrt((q2 * q2).sum(1))
    return k0 * (k0 - 1.0) / np.maximum(k1, 1e-6)


def prism(P, poly, cx, half, k=0.004):
    """A convex side profile [(y, z)] extruded across x (mirrored): the hoof wedge."""
    q = _mirror(P)
    y, z = q[:, 1], q[:, 2]
    poly = np.array(poly, np.float32)
    d = np.full(len(P), -1e3, np.float32)
    for i in range(len(poly)):
        a = poly[i]
        b = poly[(i + 1) % len(poly)]
        e = b - a
        n = np.array((e[1], -e[0]), np.float32)
        n /= np.linalg.norm(n)
        side = (y - a[0]) * n[0] + (z - a[1]) * n[1]
        d = smax(d, side, k)
    return smax(d, np.abs(q[:, 0] - cx) - half, k)


def _hoof(P, y0, cx):
    """A cloven hoof whose toe tip is at y0, z = 0, read off the concept: a long slanted front wall, a low heel, narrower at the top, a slit between the claws."""
    prof = [(y0 + 0.002, -0.004), (y0 - 0.058, 0.054), (y0 - 0.084, 0.046), (y0 - 0.086, -0.004)]
    q = _mirror(P)
    d = prism(P, prof, cx, 0.03, 0.009)
    # the sides lean in toward the top, the toe comes to a point in plan
    side = np.abs(q[:, 0] - cx) - (0.027 - 0.11 * np.maximum(q[:, 2], 0.0)) - np.maximum(q[:, 1] - (y0 - 0.03), 0.0) * 0.28
    d = smax(d, side, 0.006)
    # the two claws: a slit along the middle, open at the toe
    slit = np.maximum(np.abs(q[:, 0] - cx) - 0.0028, (y0 - 0.052) - q[:, 1])
    return smax(d, -slit, 0.003)


def _dewclaws(P, y, z, cx):
    q = _mirror(P)
    q[:, 0] = np.abs(q[:, 0] - cx)
    return ellipsoid(q, (0.013, y, z), (0.008, 0.009, 0.013))


def ear_frame(side):
    """(root, along, open-face normal, across) of an ear at rest."""
    root = np.array((side * R.X_EAR, R.J["ear"][0], R.J["ear"][1]), np.float32)
    tip_p = np.array((side * R.X_EAR_TIP, R.J["ear_tip"][0], R.J["ear_tip"][1]), np.float32)
    a = tip_p - root
    a /= np.linalg.norm(a)
    n = np.array((side * 0.7, 0.72, -0.05), np.float32)
    n -= a * (n @ a)
    n /= np.linalg.norm(n)
    return root, a, n, np.cross(n, a)


EAR_LENGTH = 0.16
EAR_WIDTH = 0.043


def ear_profile(uc):
    """The ear's half width at 0..1 along it."""
    return EAR_WIDTH * np.maximum(np.sin(math.pi * uc ** 0.72), 0.0) ** 0.85 + 0.032 * (1.0 - uc) ** 2  # (a broad root on the skull, no stem; the maximum: in float32 sin(pi) is a hair below zero, NaN at the power, NaN everywhere past the ear tip)


def _ear(P, side, base=0.008, tip=0.0045, cup=0.02):
    """A leaf-shaped ear, a cupped shell. Local axes: a along it, n out of its open face, w across. The ear's rest pose: up and out, the open face forward and out."""
    length = EAR_LENGTH
    root, a, n, w = ear_frame(side)
    q = P - root
    u = (q @ a) / length
    wv = q @ w
    nv = q @ n
    uc = np.clip(u, 0.0, 1.0)
    prof = ear_profile(uc)
    th = base + (tip - base) * uc
    # the shell: the open face dished in toward its middle (n is the open side)
    dish = -cup * (1.0 - np.clip(np.abs(wv) / np.maximum(prof, 1e-3), 0.0, 1.0) ** 2) * np.sin(math.pi * uc)
    shell = np.abs(nv - dish) - th
    outline = (np.abs(wv) - prof) * 0.85
    ends = np.maximum(-u, u - 1.0) * length
    d = smax(smax(shell, outline, 0.006), ends, 0.008)
    # the root: a stalk into the skull
    stalk = _capsule(P, root - a * 0.035, root + a * 0.05, 0.03, 0.017)
    return smin(d, stalk, 0.024)


def _capsule(P, a, b, ra, rb):
    a = np.asarray(a, np.float32)
    b = np.asarray(b, np.float32)
    ba = b - a
    t = np.clip(((P - a) @ ba) / float(ba @ ba), 0.0, 1.0)
    rel = P - a - t[:, None] * ba
    return np.sqrt((rel * rel).sum(1)) - (ra + (rb - ra) * t)


def _head_detail(P, d):
    """The planes and landmarks of the face: brow, eye dome, cheek, nostril, mouth line, the bridge of the nose."""
    q = _mirror(P)
    px = Yd
    pz = Zd
    # brow ridge over the eye, the eye's dome, a socket scooped in front of it
    brow = ellipsoid(q, (0.06, px(1175), pz(109)), (0.018, 0.042, 0.012))  # (narrower and further in: at 7 cm out it read as a second little ear from above)
    d = smin(d, brow, 0.026)
    eye = ellipsoid(q, (0.073, px(1186), pz(125)), (0.016, 0.021, 0.016))
    d = smin(d, eye, 0.006)
    tear = ellipsoid(q, (0.073, px(1212), pz(135)), (0.016, 0.03, 0.012))
    d = smax(d, -tear, 0.018)
    # the cheek: a flat round plate at the back of the jaw
    cheek = ellipsoid(q, (0.046, px(1152), pz(172)), (0.03, 0.058, 0.04))
    d = smin(d, cheek, 0.02)
    # mouth line and nostril
    mouth = _capsule(q, (0.05, px(1252), pz(173)), (0.02, px(1304), pz(167)), 0.0035, 0.0035)
    d = smax(d, -mouth, 0.004)
    if NOSE_V2:
        # wave 2: a firm, rounded nose pad (the rhinarium) instead of lumps, and comma nostrils that open forward and curl back and up its side
        pad = ellipsoid(q, (0.0, px(1301), pz(147)), (0.021, 0.015, 0.017))
        d = smin(d, pad, 0.007)
        n1 = _capsule(q, (0.012, px(1307), pz(149)), (0.0175, px(1297), pz(143)), 0.0042, 0.0034)
        n2 = _capsule(q, (0.0175, px(1297), pz(143)), (0.0205, px(1290), pz(146.5)), 0.0034, 0.0022)
        d = smax(d, -np.minimum(n1, n2), 0.003)
        # the philtrum: a soft groove down the middle of the pad to the lip
        groove = _capsule(P, (0.0, px(1309), pz(150)), (0.0, px(1303), pz(163)), 0.0022, 0.0022)
        d = smax(d, -groove, 0.003)
    else:
        nostril = ellipsoid(q, (0.016, px(1300), pz(150)), (0.01, 0.009, 0.007))
        d = smax(d, -nostril, 0.005)
    return d


NOSE_V2 = True  # wave 2 (--old-nose for the wave 1 nose)


def _body_detail(P, d):
    """Soft planes on the barrel: the groove behind the shoulder, the flank hollow, the hip point."""
    q = _mirror(P)
    m = BODY_MARKS
    hip_pt = ellipsoid(q, (m["hip_x"], Y(m["hip"][0]), Z(m["hip"][1])), (0.05, 0.075, 0.042))
    d = smin(d, hip_pt, 0.05)
    if m.get("no_cuts"):
        return d  # (the stag: the paint carries these forms. On his wide barrel only the edges of the cuts touched: a thin dark slit and a dent)
    flank = ellipsoid(q, (m["flank_x"], Y(m["flank"][0]), Z(m["flank"][1])), (0.05, 0.1, 0.1))
    d = smax(d, -flank, 0.07)
    g = m["groove"]
    behind_shoulder = _capsule(q, (m["flank_x"] - 0.04, Y(g[0][0]), Z(g[0][1])), (m["flank_x"] - 0.02, Y(g[1][0]), Z(g[1][1])), 0.022, 0.03)
    d = smax(d, -behind_shoulder, 0.05)
    return d


# ---------------------------------------------------------------- the variants: their own frames, joints and flesh. Each has its own bone columns (deer.py), so nothing needs to stay where the doe's is.
VARIANT = "doe"
ANTLER = []  # capsules: (a, b, ra, rb)
ANTLER_GROUP = []  # per capsule: 0 the beam, 1.. the tines (one UV chart each)
ANTLER_U = []  # per capsule: (u at a, u at b), 0 at the skull, 1 at a tip
HEAD_SCALE = 1.0  # the head is always the doe's sculpt: scaled about the poll, then moved (head_space)
HEAD_SHIFT = np.zeros(3, np.float32)
MUZZLE_K = 1.0  # the muzzle's length against the doe's, from the eye forward (the fawn's short face)
NECK_F = 1.0
DOE_JOINTS = dict(R.J)  # the concept sheet's doe: what the doe's sheets are registered to
EAR_SCALE = 1.0

# The doe as played: the sheet's neck is a giraffe's even after the first round; a little more off (the head moves down the neck, the sheets still look it up where they painted it: paint_coords).
DOE_NECK_F = 0.9  # (0.85 tried in the send-back round: the head then sits ~2 cm off where the four paint-overs painted it, and the front view put neck fur on the face)
DOE_NECK_BASE = 0.16  # the neck's base thicker, fading out by the poll: it reads shorter from behind without moving the head
DOE_HIP_K = 0.91  # rump and thigh widths (the thighs' x too) from behind
DOE_BARREL_K = 0.965

# The stag's own sheet (fauna_stag_side/stag_side.png): read off its outline in its own pixels, column by column. The legs squeezed less than the doe's: he stands taller.
STAG_FRAME = dict(K=0.0020, PX0=699.0, PY0=990.0, LEG_A=640.0, LEG_B=905.0, LEG_KEEP=0.8)
STAG_TOES = (948.0, 862.0, 556.0, 432.0)
STAG_HEAD_SCALE = 0.97
STAG_EYE = (1070.0, 272.0)
STAG_JOINTS_PX = dict(
    root=(699, 540), loin=(540, 500), mid=(740, 535), chest=(900, 535), neck0=(972, 470), neck1=(988, 395), neck2=(1002, 330),
    tail0=(412, 498), tail1=(404, 530), tail2=(409, 568),
    scap=(840, 435), shoulder=(950, 585), elbow=(868, 650), carpus=(863, 770), ffet=(862, 935), ftoe=(905, 990),
    hip=(525, 500), stifle=(505, 645), hock=(438, 745), hfet=(450, 935), htoe=(494, 990))
STAG_ZERO_TORSO = 540.0
STAG_TORSO = [  # px, top py, bottom py, half width (m). His top line is the sheet's; the belly's the sheet's where the legs don't cover it.
    (398, 505, 558, 0.042), (408, 488, 590, 0.10), (432, 470, 625, 0.175), (460, 457, 645, 0.21), (490, 447, 655, 0.225), (520, 438, 655, 0.235), (550, 432, 645, 0.242), (580, 429, 630, 0.242),
    (610, 430, 630, 0.242), (640, 433, 642, 0.248), (670, 436, 649, 0.255), (700, 437, 655, 0.265), (730, 438, 657, 0.268), (760, 438, 656, 0.265), (790, 433, 654, 0.255), (820, 425, 652, 0.225),
    (850, 416, 650, 0.205), (880, 411, 648, 0.185), (910, 404, 645, 0.165), (940, 405, 635, 0.14), (970, 420, 620, 0.12), (995, 445, 590, 0.09), (1010, 480, 560, 0.06)]
STAG_NECK = [  # px, py on the axis, up (mane side), down (throat side), half width. The ruff is in the flesh: as deep as the sheet's.
    (955, 520, 0.16, 0.2, 0.125), (972, 460, 0.165, 0.2, 0.13), (985, 400, 0.165, 0.18, 0.125), (997, 350, 0.125, 0.14, 0.105), (1006, 305, 0.09, 0.105, 0.085), (1012, 275, 0.06, 0.07, 0.065)]
STAG_TAIL = [(412, 498, 0.03, 0.03, 0.03), (404, 530, 0.03, 0.036, 0.032), (405, 555, 0.018, 0.03, 0.028), (409, 575, 0.004, 0.008, 0.008)]
STAG_MARKS = dict(hip=(545, 470), flank=(610, 560), groove=((825, 460), (805, 620)), flank_x=0.32, hip_x=0.12, no_cuts=True)  # (the hollow and the groove only just touch him: on his wide barrel their walls were dark jagged creases)
STAG_SCAP = [(843, 460), (900, 525), (945, 590)]
STAG_ARM = [(950, 585), (905, 620), (873, 650)]


def _leg_map(doe_rows, rows, offsets):
    """A doe leg table's station (py, px, ...) to his sheet: rows mapped joint to joint, columns moved by what the joints moved."""
    def to(py, px):
        return float(np.interp(py, doe_rows, rows)), float(px + np.interp(py, doe_rows, offsets))
    return to


def _stag_legs():
    # Fore: elbow, knee, fetlock, toe. Hind: hip, stifle, hock; hock, fetlock, toe. His legs are the doe's in metres, a little stouter.
    f = _leg_map([530, 715, 930, 991], [650, 770, 935, 990], [-12, -22, -16, -27])
    fore = [(*f(t[0], t[1]), t[2] * 1.08, t[3] * 1.08, t[4] * 1.08, t[5]) for t in FORE_LEG]
    # (the offset eases: a kink in this path, in the piecewise map, is a kink in the thigh's axis, and its big front radius folded on itself there: a thin dark double crease across the flank)
    def h(py, px):
        s = float(np.clip((py - 395.0) / (690.0 - 395.0), 0.0, 1.0))
        return float(np.interp(py, [395, 690], [480, 745])), float(px + 55.0 + 23.0 * s * s * (3.0 - 2.0 * s))
    thigh = [(h(t[1], t[0])[1], h(t[1], t[0])[0], t[2] * 1.06, t[3] * 1.06, t[4] * 1.06, t[5] * 1.03) for t in THIGH]
    c = _leg_map([690, 930, 991], [745, 935, 990], [78, 78, 66])
    cannon = [(*c(t[0], t[1]), t[2] * 1.08, t[3] * 1.08, t[4] * 1.08, t[5]) for t in CANNON]
    return fore, thigh, cannon


# His antlers, calm: a red stag's eight points, read as a shape from far above. In metres from the skull's top (y forward, z up, x outward); the beam sweeps back over the neck like his sheet's, the tines stand up off it.
# The two sides spread like a lyre, so they don't overlap from the side. Three tines and the beam's own tip.
# Send-back round: ten points (brow, bez, trez, a crown fork of two and the beam's tip). The beam is thicker at the base and curves back AND out, then the crown turns up and a
# little forward, so the two beams stand clear of each other from every side (the round before: one beam read as a bare pole, thin and tall).
BEAM_W1 = [(0.0, 0.0, 0.0), (-0.07, 0.06, 0.07), (-0.16, 0.12, 0.16), (-0.25, 0.19, 0.25), (-0.31, 0.28, 0.325), (-0.33, 0.38, 0.37), (-0.31, 0.47, 0.38), (-0.26, 0.54, 0.36)]  # (x a fifth wider after the first look: from a front quarter the far beam stood up as a pole)
# Wave 2: out first, then back, then the crown turns in and forward. The wave 1 beam went back and out in one straight line in plan, so from a front quarter
# (looking along that line) the far beam stood end-on, a bare upright pole. A curve in plan never lines up with the eye along its whole length.
BEAM = [(0.0, 0.0, 0.0), (-0.03, 0.07, 0.095), (-0.08, 0.15, 0.2), (-0.15, 0.23, 0.29), (-0.23, 0.31, 0.345), (-0.3, 0.4, 0.365), (-0.31, 0.48, 0.35), (-0.26, 0.55, 0.31)]
TINES = [
    # (where on the beam 0..1, stations as offsets from there (y, z, x), base radius, tip radius)
    (0.03, [(0.0, 0.0, 0.0), (0.09, 0.025, 0.012), (0.175, 0.095, 0.02)], 0.0175, 0.006),    # the brow tine
    (0.13, [(0.0, 0.0, 0.0), (0.08, 0.035, 0.008), (0.145, 0.1, 0.012)], 0.015, 0.0055),     # the bez
    (0.48, [(0.0, 0.0, 0.0), (0.06, 0.075, -0.012), (0.105, 0.165, -0.022)], 0.0145, 0.005),  # the trez
    (0.8, [(0.0, 0.0, 0.0), (0.0, 0.075, 0.035), (0.005, 0.15, 0.06)], 0.0125, 0.0045),      # the crown: out
    (0.8, [(0.0, 0.0, 0.0), (-0.06, 0.06, 0.0), (-0.1, 0.13, -0.005)], 0.012, 0.0045),       # the crown: back
]
ANTLER_BASE = (0.05, 0.075)  # (y, z) of the coronet from the poll


def _build_antler(seed=11):
    """Every capsule of both antlers. The two sides differ by a little (a long, slow wander; no stag's antlers are twins)."""
    rng = np.random.default_rng(seed)
    caps = []
    ANTLER_GROUP.clear()
    ANTLER_U.clear()
    poll = R.J["poll"]
    o = np.array((0.044, poll[0] + ANTLER_BASE[0], poll[1] + ANTLER_BASE[1]), np.float32)
    beam = _spline(np.array(BEAM, np.float32), 5)
    n = len(beam)
    s = np.linspace(0.0, 1.0, n)
    for side in (1.0, -1.0):
        sgn = np.array((side, 1.0, 1.0), np.float32)
        ph = rng.uniform(0.0, 6.28, 3)
        wob = np.stack([np.sin(s * 5.0 + ph[i]) for i in range(3)], 1).astype(np.float32) * 0.006 * s[:, None]
        b = beam + wob
        pts = np.stack([b[:, 2] + o[0], b[:, 0] + o[1], b[:, 1] + o[2]], 1) * sgn
        rad = 0.031 - 0.021 * s ** 0.7
        for i in range(n - 1):
            caps.append((pts[i], pts[i + 1], float(rad[i]), float(rad[i + 1])))
            ANTLER_GROUP.append(0)
            ANTLER_U.append((float(s[i]), float(s[i + 1])))
        for ti, (where, stations, r0, r1) in enumerate(TINES):
            st = _spline(np.array(stations, np.float32), 4)
            m = len(st)
            u = np.linspace(0.0, 1.0, m)
            jit = rng.normal(0.0, 0.008, 3).astype(np.float32)
            root = b[min(int(where * (n - 1) + 0.5), n - 1)]
            q = np.stack([root[2] + st[:, 2] + jit[0] * u + o[0], root[0] + st[:, 0] + jit[1] * u + o[1], root[1] + st[:, 1] + jit[2] * u + o[2]], 1) * sgn
            rr = r0 + (r1 - r0) * u ** 0.8
            for i in range(m - 1):
                caps.append((q[i], q[i + 1], float(rr[i]), float(rr[i + 1])))
                ANTLER_GROUP.append(ti + 1)
                ANTLER_U.append((0.25 + 0.75 * float(u[i]), 0.25 + 0.75 * float(u[i + 1])))
        # the coronet, the knobbed ring at the base
        c = o * sgn
        caps.append((c - np.array((side * 0.012, 0.0, 0.01), np.float32), c + np.array((side * 0.008, 0.0, 0.006), np.float32), 0.036, 0.033))
        ANTLER_GROUP.append(0)
        ANTLER_U.append((0.0, 0.0))
    return caps


def antler_chart(C):
    """Per point: which of the antler's parts it's on (for UV charts)."""
    best = np.full(len(C), 1e9, np.float32)
    out = np.zeros(len(C), np.int32)
    for (a, b, ra, rb), g in zip(ANTLER, ANTLER_GROUP):
        d = _capsule(C, a, b, ra, rb)
        sel = d < best
        best[sel] = d[sel]
        out[sel] = g
    return out


def antler_u(C):
    """Per point: how far along the antler it is, 0 at the skull, 1 at a tip."""
    best = np.full(len(C), 1e9, np.float32)
    out = np.zeros(len(C), np.float32)
    for (a, b, ra, rb), (u0, u1) in zip(ANTLER, ANTLER_U):
        d = _capsule(C, a, b, ra, rb)
        sel = d < best
        best[sel] = d[sel]
        ba = b - a
        t = np.clip(((C[sel] - a) @ ba) / max(float(ba @ ba), 1e-9), 0.0, 1.0)
        out[sel] = u0 + (u1 - u0) * t
    return out


def _antler_field(P, k=0.007):
    out = np.full(len(P), 0.5, np.float32)
    zmin = float(min(min(a[2], b[2]) for a, b, _, _ in ANTLER)) - 0.09
    ymin = float(min(min(a[1], b[1]) for a, b, _, _ in ANTLER)) - 0.09
    sel = np.flatnonzero((P[:, 2] > zmin) & (P[:, 1] > ymin))
    if len(sel) == 0:
        return out
    Q = P[sel]
    d = np.full(len(Q), 0.5, np.float32)
    for a, b, ra, rb in ANTLER:
        lo = np.minimum(a, b) - 0.09
        hi = np.maximum(a, b) + 0.09
        s2 = np.flatnonzero((Q[:, 0] > lo[0]) & (Q[:, 0] < hi[0]) & (Q[:, 1] > lo[1]) & (Q[:, 1] < hi[1]) & (Q[:, 2] > lo[2]) & (Q[:, 2] < hi[2]))
        if len(s2):
            d[s2] = smin(d[s2], _capsule(Q[s2], a, b, ra, rb), k)
    out[sel] = d
    return out


def _shag(P, d, amount=0.0018):  # (0.005 sculpted wrinkled swirls on the top of his neck; the locks are in the painting now)
    """Locks of the ruff: long shallow ridges running down the neck, broken along their length. In the normal map mostly; the silhouette gets the bigger ones."""
    t = (R.J["poll"][0] - P[:, 1]) * 0.75 + (R.J["poll"][1] - P[:, 2]) * 0.65  # along the hair
    a = np.abs(P[:, 0]) * 110.0 + t * 9.0 + 2.0 * np.sin(P[:, 1] * 37.0 + P[:, 2] * 23.0)
    locks = np.sin(a) * np.sin(a * 0.37 + t * 31.0) + 0.6 * np.sin(a * 2.3 + t * 47.0 + np.sign(P[:, 0]) * 1.3)
    return d - amount * locks


DOE_FLESH = {"EAR_LENGTH": EAR_LENGTH, "EAR_WIDTH": EAR_WIDTH, "BODY_MARKS": BODY_MARKS, **DOE_LOFTS}
_LOFT_KEYS = ("TORSO_L", "NECK_L", "TAIL_L", "FORE_L", "THIGH_L", "CANNON_L", "SCAP_L", "ARM_L")


def _shorter_neck(table, f, radius_k=1.0, base_k=0.0):
    """The neck from its base to the poll, at f of its length; returns the loft and the joints that move (the neck's, and the poll). base_k thickens it toward the chest."""
    base = np.array(R.J["neck0"], np.float32)
    poll = np.array(R.J["poll"], np.float32)

    def squeeze(p):
        v = np.array(p, np.float32) - base
        return tuple(base + v * f) if v @ (poll - base) > 0 else tuple(np.array(p, np.float32))
    path = [squeeze((Y(t[0]), Z(t[1]))) for t in table]
    nt = max(len(table) - 1, 1)
    rk = [radius_k * (1.0 + base_k * (1.0 - i / nt) ** 1.5) for i in range(len(table))]
    loft = Loft("neck", path, [t[2] * k for t, k in zip(table, rk)], [t[3] * k for t, k in zip(table, rk)], [t[4] * k for t, k in zip(table, rk)], n=[2.2] * len(table), skew=[-0.3] * len(table))
    new = {k: tuple(base + (np.array(R.J[k], np.float32) - base) * f) for k in ("neck1", "neck2", "poll")}
    return loft, new


def _place_head(poll, joints, scale):
    """The head's joints: the doe's, about her poll, scaled and moved to `poll`. Sets HEAD_SHIFT and HEAD_SCALE (head_space)."""
    global HEAD_SHIFT, HEAD_SCALE
    hj = np.array(DOE_JOINTS["poll"], np.float32)
    poll = np.asarray(poll, np.float32)
    ey = float(Yd(1186))
    for k in ("nose", "jaw", "chin", "ear", "ear_tip"):
        d = np.array(DOE_JOINTS[k], np.float32)
        if d[0] > ey:
            d[0] = ey + (d[0] - ey) * MUZZLE_K
        joints[k] = tuple(poll + scale * (d - hj))
    joints["poll"] = tuple(poll)
    HEAD_SHIFT = np.array((0.0, poll[0] - hj[0], poll[1] - hj[1]), np.float32)
    HEAD_SCALE = scale
    R.set_joints({k: (float(v[0]), float(v[1])) for k, v in joints.items()})


FAWN_LEG_KEEP = 0.58
FAWN_NECK_F = 0.6
FAWN_FLEE_STRIDE = 0.88
FAWN_MUZZLE = 0.72  # (a doe's long face on a calf read as a tapir)
FAWN_LEN = 0.85  # (its body is short: a calf is mostly head and legs, not a small doe)


def set_variant(name):
    """Swaps the flesh, the frame and the joints."""
    global MUZZLE_K, NECK_F, VARIANT, TORSO_L, NECK_L, TAIL_L, FORE_L, THIGH_L, CANNON_L, SCAP_L, ARM_L, ANTLER, EAR_LENGTH, EAR_WIDTH, EAR_SCALE, HI, LO, BODY_MARKS
    VARIANT = name
    if name == "doe":
        # Send-back round: narrower from behind (a pear before: wide thighs and a wide barrel's lower half), the sheets' lookups keep DOE_LOFTS (doe_space)
        def k_w(px):
            return float(np.interp(px, (354.0, 560.0, 640.0, 780.0, 900.0), (DOE_HIP_K, DOE_HIP_K, DOE_BARREL_K, DOE_BARREL_K, 1.0)))
        torso = [(t[0], t[1], t[2], t[3] * k_w(t[0])) for t in TORSO]
        n_th = len(THIGH) - 1
        thigh = [(t[0], t[1], t[2], t[3], t[4] * (DOE_HIP_K + (1.0 - DOE_HIP_K) * 0.5 * i / n_th), t[5] * (DOE_HIP_K + (1.0 - DOE_HIP_K) * i / n_th)) for i, t in enumerate(THIGH)]
        L = body_lofts(torso, ZERO_TORSO, NECK, TAIL, FORE_LEG, thigh, CANNON, SCAP, ARM)
        TORSO_L, THIGH_L = L["TORSO_L"], L["THIGH_L"]
        NECK_F = DOE_NECK_F
        NECK_L, new = _shorter_neck(NECK, NECK_F, base_k=DOE_NECK_BASE)
        _place_head(new.pop("poll"), new, 1.0)
    elif name == "stag":
        R.set_frame(STAG_FRAME)
        R.CONCEPT_TOES = STAG_TOES
        R.set_joints({k: (float(Y(v[0])), float(Z(v[1]))) for k, v in STAG_JOINTS_PX.items()})
        fore, thigh, cannon = _stag_legs()
        L = body_lofts(STAG_TORSO, STAG_ZERO_TORSO, STAG_NECK, STAG_TAIL, fore, thigh, cannon, STAG_SCAP, STAG_ARM)
        TORSO_L, NECK_L, TAIL_L, FORE_L, THIGH_L, CANNON_L, SCAP_L, ARM_L = (L[k] for k in _LOFT_KEYS)
        BODY_MARKS = STAG_MARKS
        eye = np.array((float(Y(STAG_EYE[0])), float(Z(STAG_EYE[1]))), np.float32)
        hj = np.array(DOE_JOINTS["poll"], np.float32)
        eye_d = np.array((float(Yd(1186)), float(Zd(125))), np.float32)
        _place_head(eye - STAG_HEAD_SCALE * (eye_d - hj), {}, STAG_HEAD_SCALE)
        EAR_LENGTH, EAR_WIDTH = 0.135, 0.038
        ANTLER = _build_antler()
        HI = np.array((0.58, 1.2, 2.2), np.float32)
        LO = np.array((-0.58, -0.8, -0.012), np.float32)
    elif name == "fawn":
        # A calf: shorter legs (its frame squeezes them harder), a shorter neck, a bigger head, small ears. A narrow body.
        R.set_frame(dict(R.DOE_FRAME, LEG_KEEP=FAWN_LEG_KEEP, LEN=FAWN_LEN))
        R.set_joints({k: (float(Y(v[0])), float(Z(v[1]))) for k, v in R.DOE_JOINTS_PX.items()})
        # (slimmed gently, top and sides hardly: hip, shoulder and thigh are the doe's, and stood proud of a narrower back as a crease along the spine)
        torso = [(t[0], ZERO_TORSO - (ZERO_TORSO - t[1]) * 1.045, ZERO_TORSO + (t[2] - ZERO_TORSO) * (0.97 - 0.13 * min(1.0, i / 10.0)), t[3] * 0.98) for i, t in enumerate(TORSO)]
        thigh = [(t[0], t[1], t[2] * 0.9, t[3] * 0.9, t[4] * 0.9, t[5] * 0.92) for t in THIGH]
        tail = [(t[0], t[1], t[2] * 0.7, t[3] * 0.7, t[4] * 0.7) for t in TAIL]
        L = body_lofts(torso, ZERO_TORSO, NECK, tail, FORE_LEG, thigh, CANNON, SCAP, ARM)
        TORSO_L, NECK_L, TAIL_L, FORE_L, THIGH_L, CANNON_L, SCAP_L, ARM_L = (L[k] for k in _LOFT_KEYS)
        NECK_F = FAWN_NECK_F
        MUZZLE_K = FAWN_MUZZLE
        NECK_L, new = _shorter_neck(NECK, NECK_F, 0.82)
        _place_head(new.pop("poll"), new, 1.14)
        EAR_LENGTH, EAR_WIDTH = 0.125, 0.037
        # (send-back round: the calf's short legs couldn't reach the doe's gallop stance, 0.66 cm of slide; a shorter stride, the same beat)
        R.FLEE.stride = 3.5 * FAWN_FLEE_STRIDE
        R.CLIPS["flee"]["speed"] = R.FLEE.speed


class doe_space:
    """Inside: the concept sheet's doe, her bones, flesh and frame, for looking things up on the sheets she was fitted to."""

    KEYS = ("TORSO_L", "NECK_L", "TAIL_L", "FORE_L", "THIGH_L", "CANNON_L", "SCAP_L", "ARM_L", "VARIANT", "ANTLER", "HEAD_SCALE", "HEAD_SHIFT", "MUZZLE_K", "EAR_LENGTH", "EAR_WIDTH", "BODY_MARKS")

    def __enter__(self):
        g = globals()
        self.saved = {k: g[k] for k in self.KEYS}
        self.joints = dict(R.J)
        self.frame = R.frame()
        self.toes = R.CONCEPT_TOES
        g.update(VARIANT="doe", ANTLER=[], HEAD_SCALE=1.0, HEAD_SHIFT=np.zeros(3, np.float32), MUZZLE_K=1.0, **DOE_FLESH)
        R.set_frame(R.DOE_FRAME)
        R.CONCEPT_TOES = (992.0, 873.0, 515.0, 342.0)
        R.set_joints(DOE_JOINTS)
        return self

    def __exit__(self, *a):
        globals().update(self.saved)
        R.set_frame(self.frame)
        R.CONCEPT_TOES = self.toes
        R.set_joints(self.joints)


def head_space(P):
    """A point of this variant's head, on the doe's head."""
    if HEAD_SCALE == 1.0 and not HEAD_SHIFT.any():
        return np.asarray(P, np.float32)
    hj = np.array((0.0, DOE_JOINTS["poll"][0], DOE_JOINTS["poll"][1]), np.float32)
    out = hj + (np.asarray(P, np.float32) - HEAD_SHIFT - hj) / HEAD_SCALE
    if MUZZLE_K != 1.0:
        ey = float(Yd(1186))
        out[..., 1] = np.where(out[..., 1] > ey, ey + (out[..., 1] - ey) / MUZZLE_K, out[..., 1])
    return out


def _stag_to_doe(V):
    """Roughly where a point of the stag lies on the sheet's doe: only for the views that aren't his own (the top and rear lookups before his paint-over)."""
    px = V[:, 1] / R.K + R.PX0
    py = R.PY(V[:, 2])
    out = np.array(V, np.float64)
    dpx = np.interp(px, [396, 525, 700, 985, 1100], [330, 470, 680, 1008, 1120])
    dpy = np.interp(py, [276, 438, 650, 770, 935, 990], [130, 305, 540, 715, 930, 991])
    out[:, 1] = R.Yd(dpx)
    out[:, 2] = R.Zd(dpy)
    out[:, 0] = V[:, 0] * 0.93
    return out


def paint_coords(V):
    """Where a vertex of this variant sits on the sheets' doe (the paint's lookups): its legs unsqueezed, its neck and head moved back."""
    V = np.asarray(V, np.float64)
    if VARIANT == "stag":
        pt = parts(np.asarray(V, np.float32))
        out = _stag_to_doe(V)
        head = (pt["head"] < pt["neck"] + 0.01) & (pt["head"] < 0.12)  # (0.3 is "far from this part": both far is not the head)
        out[head] = head_space(V[head])
        return out
    if HEAD_SCALE == 1.0 and not HEAD_SHIFT.any():
        return V
    pt = parts(np.asarray(V, np.float32))
    V2 = V.copy()
    if R.LEG_KEEP != R.DOE_FRAME["LEG_KEEP"]:
        V2[:, 2] = R.Zd(R.PY(V[:, 2]))
    V2[:, 1] = V[:, 1] / R.LEN
    out = V2.copy()
    base = np.array((0.0, DOE_JOINTS["neck0"][0], DOE_JOINTS["neck0"][1]))
    poll = np.array((0.0, DOE_JOINTS["poll"][0], DOE_JOINTS["poll"][1]))
    a = poll - base
    L = np.linalg.norm(a)
    a = a / L
    s = (V2 - base) @ a
    neck = (pt["neck"] < pt["torso"] + 0.02) & (s > 0.0)
    out[neck] = V2[neck] + a * (np.minimum(s[neck], L * NECK_F) * (1.0 / NECK_F - 1.0))[:, None]
    head = (pt["head"] < pt["neck"] + 0.01) & (s > L * NECK_F * 0.8)
    out[head] = head_space(V[head])
    return out


def parts(P):
    """{part: distance}. Paired parts: .R and .L."""
    torso = _body_detail(P, TORSO_L(P))
    neck = NECK_L(P)
    if VARIANT == "stag":
        neck = _shag(P, neck)
    if HEAD_SCALE != 1.0 or HEAD_SHIFT.any():
        Ph = head_space(P)
        head = _head_detail(Ph, HEAD_L(Ph)) * HEAD_SCALE
    else:
        head = _head_detail(P, HEAD_L(P))
    tail = TAIL_L(P)
    out = {"torso": torso, "neck": neck, "head": head, "tail": tail}
    if ANTLER:
        out["antler"] = _antler_field(P)
    # the legs are mirrored fields: the side decides which leg
    fore = smin(smin(FORE_L(P), smin(SCAP_L(P), ARM_L(P), 0.035), 0.03),
                _hoof(P, R.J["ftoe"][0], R.X_FORE), 0.012)
    fore = smin(fore, _dewclaws(P, R.J["ffet"][0] - 0.021, R.J["ffet"][1] + 0.009, R.X_FORE), 0.004)
    hind = smin(smin(THIGH_L(P), CANNON_L(P), 0.03), _hoof(P, R.J["htoe"][0], R.X_HIND), 0.012)
    hind = smin(hind, _dewclaws(P, R.J["hfet"][0] - 0.021, R.J["hfet"][1] + 0.009, R.X_HIND), 0.004)
    right = P[:, 0] >= 0
    far = 0.5
    out["fore.R"] = np.where(right, fore, far)
    out["fore.L"] = np.where(right, far, fore)
    out["hind.R"] = np.where(right, hind, far)
    out["hind.L"] = np.where(right, far, hind)
    if EAR_SCALE != 1.0:
        for side, nm in ((1.0, "ear.R"), (-1.0, "ear.L")):
            root = ear_frame(side)[0]
            out[nm] = _ear(root + (P - root) / EAR_SCALE, side) * EAR_SCALE
    else:
        out["ear.R"] = _ear(P, 1.0)
        out["ear.L"] = _ear(P, -1.0)
    return out


JOIN_K = {"neck": 0.075, "head": 0.022, "tail": 0.02, "fore": 0.035, "hind": 0.05, "ear": 0.022}


def field(P):
    """The whole animal."""
    pt = parts(P)
    d = smin(pt["torso"], pt["neck"], JOIN_K["neck"])
    d = smin(d, pt["head"], JOIN_K["head"])
    d = smin(d, pt["tail"], JOIN_K["tail"])
    fore = np.minimum(pt["fore.R"], pt["fore.L"])
    hind = np.minimum(pt["hind.R"], pt["hind.L"])
    d = smin(d, fore, JOIN_K["fore"])
    d = smin(d, hind, 0.09 if VARIANT == "stag" else JOIN_K["hind"])  # (his thigh only just stands out of his barrel: a tighter join is a crease)
    d = smin(d, np.minimum(pt["ear.R"], pt["ear.L"]), JOIN_K["ear"])
    if "antler" in pt:
        d = smin(d, pt["antler"], 0.006)
    # flat on the ground
    return smax(d, -P[:, 2] - 0.002, 0.003)


LO = np.array((-0.34, -0.72, -0.012), np.float32)
HI = np.array((0.34, 1.16, 1.74), np.float32)


def narrow_band(fn, lo, hi, h, coarse=4, band=1.2, chunk=400000, bound=None):
    """Samples fn over a box at voxel h, computing every voxel only near the surface: first a coarse grid, then the voxels within `band` coarse cells of it. Returns grid (x, y, z)."""
    lo = np.asarray(lo, np.float32)
    hi = np.asarray(hi, np.float32)
    n = (np.ceil((hi - lo) / h).astype(int) + 1)
    H = h * coarse
    nc = np.ceil((hi - lo) / H).astype(int) + 2
    xs = lo[0] + np.arange(nc[0], dtype=np.float32) * H
    ys = lo[1] + np.arange(nc[1], dtype=np.float32) * H
    zs = lo[2] + np.arange(nc[2], dtype=np.float32) * H
    GX, GY, GZ = np.meshgrid(xs, ys, zs, indexing="ij")
    P = np.stack([GX.ravel(), GY.ravel(), GZ.ravel()], 1)
    d = np.concatenate([fn(P[i:i + chunk]) for i in range(0, len(P), chunk)]).reshape(nc)
    near = np.abs(d) < H * (band + 1.0)
    # each fine voxel looks up its coarse cell
    ix = np.minimum(np.arange(n[0]) // coarse, nc[0] - 1)
    iy = np.minimum(np.arange(n[1]) // coarse, nc[1] - 1)
    iz = np.minimum(np.arange(n[2]) // coarse, nc[2] - 1)
    grid = d[np.ix_(ix, iy, iz)].astype(np.float32)
    mask = near[np.ix_(ix, iy, iz)]
    idx = np.flatnonzero(mask.ravel())
    print(f"narrow band: {len(idx) / 1e6:.2f} M of {n.prod() / 1e6:.1f} M voxels")
    gx, gy, gz = np.unravel_index(idx, n)
    Q = np.stack([lo[0] + gx * h, lo[1] + gy * h, lo[2] + gz * h], 1).astype(np.float32)
    vals = np.concatenate([fn(Q[i:i + chunk]) for i in range(0, len(Q), chunk)])
    grid[gx, gy, gz] = vals
    return grid


def mesh_grid(grid, lo, h):
    import openvdb as vdb
    g = vdb.FloatGrid(1.0)
    g.copyFromArray(np.clip(grid / h, -3.0, 3.0))
    pts, quads = g.convertToQuads(0.0)
    return np.asarray(lo, np.float32) + pts.astype(np.float32) * h, quads
