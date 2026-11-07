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
from deer_rig import K, Y, Z  # noqa: E402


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
    up = [(zero - t[1]) * K for t in tab]
    down = [(t[2] - zero) * K for t in tab]
    return path, up, down


# ---------------------------------------------------------------- the sections, from the concepts' contours
ZERO_TORSO = 430.0
TORSO = [  # px, top py, bottom py, half width (m; the top view, 1.155 side px per top px)
    (354, 395, 448, 0.04), (362, 352, 498, 0.095), (390, 330, 550, 0.165), (420, 319, 560, 0.195), (450, 308, 560, 0.21), (480, 300, 555, 0.22), (510, 297, 545, 0.222),
    (540, 297, 532, 0.215), (570, 298, 530, 0.212), (600, 300, 546, 0.22), (630, 304, 560, 0.232), (660, 308, 568, 0.243), (690, 311, 572, 0.246), (720, 313, 573, 0.244),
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


_tp, _tu, _td = _py(TORSO, ZERO_TORSO)
TORSO_L = Loft("torso", _tp, _tu, _td, [t[3] for t in TORSO], n=[2.15] * 8 + [2.3] * 8 + [2.5] * 8, skew=[-0.08] * 7 + [-0.2] * 9 + [-0.3] * 8, cap=0.8)
NECK_L = Loft("neck", [(Y(t[0]), Z(t[1])) for t in NECK], [t[2] for t in NECK], [t[3] for t in NECK], [t[4] for t in NECK], n=[2.2] * 8, skew=[-0.3] * 8)
_hp, _hu, _hd = _py(HEAD, ZERO_HEAD)
HEAD_L = Loft("head", _hp, _hu, _hd, [t[3] for t in HEAD], n=[2.2, 2.3, 2.4, 2.5, 2.5, 2.5, 2.5, 2.4, 2.2], skew=[-0.2, -0.3, -0.32, -0.3, -0.25, -0.2, -0.18, -0.15, 0.0], cap=0.6)
TAIL_L = Loft("tail", [(Y(t[0]), Z(t[1])) for t in TAIL], [t[2] for t in TAIL], [t[3] for t in TAIL], [t[4] for t in TAIL], n=2.0)
FORE_L = _leg_loft("fore", FORE_LEG, n=2.4)
THIGH_L = Loft("thigh", [(Y(t[0]), Z(t[1])) for t in THIGH], [t[2] for t in THIGH], [t[3] for t in THIGH], [t[4] for t in THIGH], xc=[t[5] for t in THIGH], n=2.25, mirror=True)
CANNON_L = _leg_loft("cannon", CANNON, n=2.4)
# The shoulder: a plate over the ribs (scapula and its muscles) with a flat face, and the upper arm from the shoulder point to the elbow.
SCAP_L = Loft("scap", [(Y(858), Z(345)), (Y(915), Z(410)), (Y(960), Z(475))], [0.05, 0.09, 0.055], [0.06, 0.1, 0.07], [0.022, 0.04, 0.03], xc=[0.06, 0.085, 0.06], n=2.5, mirror=True)
ARM_L = Loft("arm", [(Y(965), Z(470)), (Y(925), Z(497)), (Y(893), Z(525))], [0.05, 0.075, 0.075], [0.06, 0.075, 0.085], [0.03, 0.045, 0.055], xc=[0.058, 0.078, 0.09], n=2.4, mirror=True)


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
    px = lambda v: Y(v)
    pz = lambda v: Z(v)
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
    nostril = ellipsoid(q, (0.016, px(1300), pz(150)), (0.01, 0.009, 0.007))
    d = smax(d, -nostril, 0.005)
    return d


def _body_detail(P, d):
    """Soft planes on the barrel: the groove behind the shoulder, the flank hollow, the hip point."""
    q = _mirror(P)
    px = lambda v: Y(v)
    pz = lambda v: Z(v)
    hip_pt = ellipsoid(q, (0.115, px(500), pz(345)), (0.05, 0.075, 0.042))
    d = smin(d, hip_pt, 0.05)
    flank = ellipsoid(q, (0.24, px(570), pz(450)), (0.05, 0.1, 0.1))
    d = smax(d, -flank, 0.07)
    behind_shoulder = _capsule(q, (0.2, px(835), pz(345)), (0.22, px(810), pz(520)), 0.022, 0.03)
    d = smax(d, -behind_shoulder, 0.05)
    return d


# ---------------------------------------------------------------- the stag and the fawn: the same skeleton, other flesh (the bones' joints must stay where they are: the clips are shared)
VARIANT = "doe"
ANTLER = []  # capsules: (a, b, ra, rb)
HEAD_SCALE = 1.0  # the fawn's big head: scaled about the poll
HEAD_SHIFT = np.zeros(3, np.float32)  # the fawn's short neck: the head moved down the neck
NECK_F = 1.0
DOE_JOINTS = dict(R.J)
EAR_SCALE = 1.0
# Stag concept (fauna_stag_side/stag_side.png): its px and py to the model, anchored at the eye (the head's the same size in both, by eye to nostril)
STAG_K = 0.00198
STAG_EYE = (1070.0, 272.0)


def stag_to_model(px, py):
    return (Y(1186) + (px - STAG_EYE[0]) * STAG_K, Z(125) + (STAG_EYE[1] - py) * STAG_K)


def model_to_stag(y, z):
    return (STAG_EYE[0] + (y - Y(1186)) / STAG_K, STAG_EYE[1] - (z - Z(125)) / STAG_K)


# A main beam and its tines in the concept's pixels; (px, py) stations, base and tip radius. The lateral spread is from the turnaround's front view.
BEAM = [(1036, 240), (1000, 218), (950, 198), (890, 188), (835, 178), (775, 172), (722, 135)]
TINES = [
    # (lean: metres out from the beam at the tip, negative inward.) Five tines and the beam's own tip: the concept's clean six points a side, not a brush.
    ([(1040, 232), (1068, 190), (1072, 135)], 0.0135, 0.0055, -0.015),
    ([(1005, 220), (1028, 170), (1022, 115)], 0.0135, 0.0055, 0.035),
    ([(890, 188), (905, 125), (895, 55)], 0.014, 0.0055, -0.03),
    ([(835, 178), (815, 100), (805, 18)], 0.014, 0.0055, 0.03),
    ([(800, 175), (760, 125), (715, 60)], 0.014, 0.0055, 0.04),
]


ANTLER_GROUP = []  # per capsule: 0 the beam, 1.. the tines (one UV chart each)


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


def _build_antler(seed=11):
    """Every capsule of both antlers. The beam leans out as it goes back; each tine leaves the beam and keeps leaning. The two sides differ by a little: no stag's antlers are twins."""
    rng = np.random.default_rng(seed)
    caps = []
    beam = _spline(np.array(BEAM, np.float32))
    n = len(beam)
    s = np.linspace(0.0, 1.0, n)
    for side in (1.0, -1.0):
        xs = side * (0.042 + 0.17 * s ** 1.1)
        pts = np.array([(x, *stag_to_model(p[0], p[1])) for x, p in zip(xs, beam)], np.float32)
        pts[:, 1:] += rng.normal(0.0, 0.003, 2).astype(np.float32) * s[:, None]
        rad = 0.023 - 0.012 * s
        for i in range(n - 1):
            caps.append((pts[i], pts[i + 1], float(rad[i]), float(rad[i + 1])))
            ANTLER_GROUP.append(0)
        for ti, (stations, r0, r1, lean) in enumerate(TINES):
            st = _spline(np.array(stations, np.float32))
            m = len(st)
            u = np.linspace(0.0, 1.0, m)
            # the tine starts at the beam: the x of the beam's nearest station, then leans
            d = ((beam - st[0]) ** 2).sum(1)
            x0 = abs(xs[int(d.argmin())])
            jit = rng.normal(0.0, 0.012, 2).astype(np.float32)
            q = np.array([(side * (x0 + lean * a), *stag_to_model(b[0], b[1])) for a, b in zip(u, st)], np.float32)
            q[:, 1:] += jit * u[:, None]
            rr = r0 + (r1 - r0) * u ** 0.8
            for i in range(m - 1):
                caps.append((q[i], q[i + 1], float(rr[i]), float(rr[i + 1])))
                ANTLER_GROUP.append(ti + 1)
    # the coronet, the knobbed ring at the base
    for side in (1.0, -1.0):
        c = np.array((side * 0.04, *stag_to_model(1036, 246)), np.float32)
        caps.append((c - np.array((side * 0.012, 0.0, 0.012), np.float32), c + np.array((side * 0.01, 0.0, 0.006), np.float32), 0.027, 0.025))
        ANTLER_GROUP.append(0)
    return caps


def _antler_field(P, k=0.007):
    out = np.full(len(P), 0.5, np.float32)
    sel = np.flatnonzero((P[:, 2] > 1.42) & (P[:, 1] > 0.05))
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


def _shag(P, d, amount=0.005):
    """Locks of the ruff: long shallow ridges running down the neck, broken along their length. In the normal map mostly; the silhouette gets the bigger ones."""
    t = (Y(1120) - P[:, 1]) * 0.75 + (Z(120) - P[:, 2]) * 0.65  # along the hair
    a = np.abs(P[:, 0]) * 110.0 + t * 9.0 + 2.0 * np.sin(P[:, 1] * 37.0 + P[:, 2] * 23.0)
    locks = np.sin(a) * np.sin(a * 0.37 + t * 31.0) + 0.6 * np.sin(a * 2.3 + t * 47.0 + np.sign(P[:, 0]) * 1.3)
    return d - amount * locks


DOE_FLESH = {"TORSO_L": TORSO_L, "NECK_L": NECK_L, "HEAD_L": HEAD_L, "TAIL_L": TAIL_L, "EAR_LENGTH": EAR_LENGTH, "EAR_WIDTH": EAR_WIDTH}


def set_variant(name):
    """Swaps the flesh. Only sections change, never the skeleton (deer_rig's joints)."""
    global NECK_F, HEAD_SHIFT, VARIANT, TORSO_L, NECK_L, HEAD_L, TAIL_L, ANTLER, EAR_LENGTH, EAR_WIDTH, HEAD_SCALE, EAR_SCALE, HI, LO
    VARIANT = name
    if name == "stag":
        # Heavier: a deep chest, a thick neck carrying the ruff, the concept's smaller ears and antlers
        tp, tu, td = _py(TORSO, ZERO_TORSO)
        hw = [t[3] * (1.04 + 0.06 * min(1.0, i / 16.0)) for i, t in enumerate(TORSO)]
        tu2 = [u * (1.02 + 0.03 * min(1.0, i / 18.0)) for i, u in enumerate(tu)]
        td2 = [d * (1.02 + 0.12 * min(1.0, i / 14.0)) for i, d in enumerate(td)]
        TORSO_L = Loft("torso", tp, tu2, td2, hw, n=[2.15] * 8 + [2.3] * 8 + [2.5] * 8, skew=[-0.08] * 7 + [-0.2] * 9 + [-0.3] * 8, cap=0.8)
        ups = [1.05, 1.08, 1.12, 1.25, 1.35, 1.3, 1.2, 1.1]
        downs = [1.1, 1.15, 1.25, 1.3, 1.35, 1.3, 1.1, 1.05]
        hws = [1.05, 1.1, 1.15, 1.2, 1.25, 1.25, 1.12, 1.05]
        NECK_L = Loft("neck", [(Y(t[0]), Z(t[1])) for t in NECK], [t[2] * k for t, k in zip(NECK, ups)], [t[3] * k for t, k in zip(NECK, downs)], [t[4] * k for t, k in zip(NECK, hws)], n=[2.2] * 8, skew=[-0.3] * 8)
        HEAD_L = Loft("head", _hp, _hu, _hd, [t[3] * 1.07 for t in HEAD], n=[2.2, 2.3, 2.4, 2.5, 2.5, 2.5, 2.5, 2.4, 2.2], skew=[-0.2, -0.3, -0.32, -0.3, -0.25, -0.2, -0.18, -0.15, 0.0], cap=0.6)
        EAR_LENGTH, EAR_WIDTH = 0.135, 0.038
        ANTLER = _build_antler()
        HI = np.array((0.42, 1.16, 2.1), np.float32)
        LO = np.array((-0.42, -0.72, -0.012), np.float32)
    elif name == "fawn":
        # A calf: a narrow body, a shorter neck (its own bones, its own bone columns: deer.py), a big head, small-ish ears that sit on the skull
        tp, tu, td = _py(TORSO, ZERO_TORSO)
        # (slimmer amidships and at the belly; the rump stays nearly full, or the hip points and thighs stand proud of it)
        # (slimmed gently, top and sides hardly: hip, shoulder and thigh are the doe's, and stood proud of a narrower back as a crease along the spine)
        k_top = [1.0 - 0.03 * min(1.0, i / 12.0) for i in range(len(TORSO))]
        k_low = [0.97 - 0.13 * min(1.0, i / 10.0) for i in range(len(TORSO))]
        k_w = [1.0 - 0.05 * min(1.0, i / 12.0) for i in range(len(TORSO))]
        TORSO_L = Loft("torso", tp, [u * k for u, k in zip(tu, k_top)], [d * k for d, k in zip(td, k_low)], [t[3] * k for t, k in zip(TORSO, k_w)], n=[2.15] * 8 + [2.3] * 8 + [2.5] * 8, skew=[-0.08] * 7 + [-0.2] * 9 + [-0.3] * 8, cap=0.8)
        TAIL_L = Loft("tail", [(Y(t[0]), Z(t[1])) for t in TAIL], [t[2] * 0.7 for t in TAIL], [t[3] * 0.7 for t in TAIL], [t[4] * 0.7 for t in TAIL], n=2.0)
        NECK_F = 0.72
        base = np.array(R.J["neck0"], np.float32)
        poll = np.array(R.J["poll"], np.float32)
        shift = (poll - base) * (NECK_F - 1.0)
        HEAD_SHIFT = np.array((0.0, shift[0], shift[1]), np.float32)
        def squeeze(p):
            v = np.array(p, np.float32) - base
            return tuple(base + v * NECK_F) if v @ (poll - base) > 0 else tuple(np.array(p, np.float32))
        pathn = [squeeze((Y(t[0]), Z(t[1]))) for t in NECK]
        NECK_L = Loft("neck", pathn, [t[2] * 0.82 for t in NECK], [t[3] * 0.82 for t in NECK], [t[4] * 0.82 for t in NECK], n=[2.2] * 8, skew=[-0.3] * 8)
        new = {k: tuple(np.array(R.J[k], np.float32) + shift) for k in ("poll", "nose", "jaw", "chin", "ear", "ear_tip")}
        for k in ("neck1", "neck2"):
            new[k] = tuple(base + (np.array(R.J[k], np.float32) - base) * NECK_F)
        R.set_joints({k: (float(v[0]), float(v[1])) for k, v in new.items()})
        HEAD_SCALE, EAR_SCALE = 1.14, 1.0
        EAR_LENGTH, EAR_WIDTH = 0.16, 0.046


class doe_space:
    """Inside: the doe's bones and flesh, for looking things up on the concepts she was fitted to."""

    KEYS = ("TORSO_L", "NECK_L", "HEAD_L", "TAIL_L", "VARIANT", "ANTLER", "HEAD_SCALE", "HEAD_SHIFT", "EAR_LENGTH", "EAR_WIDTH")

    def __enter__(self):
        g = globals()
        self.saved = {k: g[k] for k in self.KEYS}
        self.joints = dict(R.J)
        g.update(TORSO_L=DOE_FLESH["TORSO_L"], NECK_L=DOE_FLESH["NECK_L"], HEAD_L=DOE_FLESH["HEAD_L"], TAIL_L=DOE_FLESH["TAIL_L"], VARIANT="doe", ANTLER=[], HEAD_SCALE=1.0, HEAD_SHIFT=np.zeros(3, np.float32), EAR_LENGTH=DOE_FLESH["EAR_LENGTH"], EAR_WIDTH=DOE_FLESH["EAR_WIDTH"])
        R.set_joints(DOE_JOINTS)
        return self

    def __exit__(self, *a):
        globals().update(self.saved)
        R.set_joints(self.joints)


def head_space(P):
    """A point of this variant's head, on the doe's head."""
    if HEAD_SCALE == 1.0 and not HEAD_SHIFT.any():
        return np.asarray(P, np.float32)
    hj = np.array((0.0, DOE_JOINTS["poll"][0], DOE_JOINTS["poll"][1]), np.float32)
    return hj + (np.asarray(P, np.float32) - HEAD_SHIFT - hj) / HEAD_SCALE


def paint_coords(V):
    """Where a vertex of this variant sits on the doe the concepts were registered to: the fawn's head and neck, moved back."""
    V = np.asarray(V, np.float64)
    if HEAD_SCALE == 1.0 and not HEAD_SHIFT.any():
        return V
    pt = parts(np.asarray(V, np.float32))
    out = V.copy()
    base = np.array((0.0, DOE_JOINTS["neck0"][0], DOE_JOINTS["neck0"][1]))
    poll = np.array((0.0, DOE_JOINTS["poll"][0], DOE_JOINTS["poll"][1]))
    a = poll - base
    L = np.linalg.norm(a)
    a = a / L
    s = (V - base) @ a
    neck = (pt["neck"] < pt["torso"] + 0.02) & (s > 0.0)
    out[neck] = V[neck] + a * (np.minimum(s[neck], L * NECK_F) * (1.0 / NECK_F - 1.0))[:, None]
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
    fore = smin(fore, _dewclaws(P, Y(866), Z(925), R.X_FORE), 0.004)
    hind = smin(smin(THIGH_L(P), CANNON_L(P), 0.03), _hoof(P, R.J["htoe"][0], R.X_HIND), 0.012)
    hind = smin(hind, _dewclaws(P, Y(360), Z(925), R.X_HIND), 0.004)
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
    d = smin(d, hind, JOIN_K["hind"])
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
