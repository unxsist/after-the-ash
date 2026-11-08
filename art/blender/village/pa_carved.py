"""The premium props pilot, carved half: `totem_prayer` and `lantern_post` on one 2048 atlas page (`pa_carved`: albedo, normal, ORM; ORM.b is the lantern and ember glow), one material, so a post is one draw (plus cloth and flowers on the totem).

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\village\\pa_carved.py -- [--fast] [--no-install] [--sheets] [--only=totem,lantern] [--out=build/props/carved]

The log and the post are signed distance fields: a head of flat chisel planes (polytopes, mirrored, then warped so the sides differ), not displacement on a cylinder. `log_full(P, detail, ...)` is one function for both meshes:
the game mesh is `polar_low`: rays in from outside at each (angle, height) until they hit the coarse field: a clean grid that keeps the big planes, shades well, unwraps with one seam at the back and has no decimation mess (decimated SDFs gave spikes, loose pieces and UV stretch of 3.9). The high poly (detail=True) adds the cracks along the grain and the deep cuts, meshed fine. Paint is stored on the high poly's vertices (colour and amount, from the same fields) and baked through; the albedo keeps it only in the recesses (cavity mask).
Rope is a collar in the game mesh and real rope in the bake (shapes.rope_collar). All sources are joined before the bake: selected-to-active casts per source object, so 30 objects took 8 minutes.

Concepts: art/inbox/props_01_totem_turn, props_03_lantern_turn, props_10_totem_camera, props_12_lantern_camera.
"""
import json
import math
import os
import random
import shutil
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))  # art/blender: lib, veg_common
sys.path.insert(0, HERE)  # vk
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), "tools"))

import bmesh  # noqa: E402
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import lib  # noqa: E402
from lib import bake, compat, export, img, report, rig, sdf, shapes, uv  # noqa: E402
from site_common import Noise  # noqa: E402
import pa_common  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/props/carved"))
SLOT = "pa_carved"
PAGE = int(ARGS.get("page", 2048))  # (--page=1024 --ao=24 for a quick look: the full page takes up to 13 minutes when other jobs share the card)
AO_SAMPLES = int(ARGS.get("ao", 64))
INBOX = os.path.join(lib.ROOT, "art", "inbox")
TEX_OUT = os.path.join(lib.TEXTURES, "village")
MODELS = os.path.join(lib.ROOT, "game", "assets", "models", "village")

KIND_LOG, KIND_MET, KIND_STONE, KIND_CLAY, KIND_EMBER, KIND_ROPE, KIND_GOURD, KIND_POST = 0, 1, 2, 3, 4, 5, 6, 7


def S(*x):
    return img.to_lin(np.array(x, np.float32) / 255.0)


def _ss(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def plane_d(P, point, normal):
    n = np.asarray(normal, np.float32)
    n = n / np.linalg.norm(n)
    return (P - np.asarray(point, np.float32)) @ n


def poly(P, planes, k=0.0):
    """A convex block of flat planes: (point, outward normal) each. k rounds its edges (a chisel never leaves a razor)."""
    d = plane_d(P, *planes[0])
    for pl in planes[1:]:
        e = plane_d(P, *pl)
        d = sdf.smax(d, e, k) if k > 0 else np.maximum(d, e)
    return d


def union(a, b, k=0.0):
    return sdf.smin(a, b, k) if k > 0 else np.minimum(a, b)


def cut(a, b, k=0.0):
    """a minus b."""
    return sdf.smax(a, -b, k) if k > 0 else np.maximum(a, -b)


def cap_chain(p, pts, ra, rb=None):
    rb = ra if rb is None else rb
    d = None
    n = len(pts) - 1
    for i in range(n):
        r0 = ra + (rb - ra) * i / n
        r1 = ra + (rb - ra) * (i + 1) / n
        e = sdf.capsule(p, np.array(pts[i], np.float32), np.array(pts[i + 1], np.float32), r0, r1)
        d = e if d is None else np.minimum(d, e)
    return d


# ---------------------------------------------------------------- the totem's log

TILT = math.radians(4.0)  # the head lifted toward the sky (and toward the high camera)
PIVOT_Z = 2.0
HEAD_ZMIN = 1.86
TOP_Z = 2.965
SPIRAL_Z = 1.40
R_REF = 0.34


def trunk_r(z):
    """The trunk's radius with height: flaring into the plinth, then one straight column right up into the head (no neck: the concept is a single post with a face cut into it)."""
    z = np.asarray(z)
    return 0.345 + 0.11 * (1.0 - _ss(0.0, 0.75, z)) ** 2 - 0.012 * _ss(0.6, 1.5, z) + 0.022 * _ss(1.45, 1.95, z)


def warp(P):
    """Low-frequency warp: nothing stays ruler-straight or mirror-perfect. Cheap sines, not noise: a whole grid goes through here."""
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    q = np.empty_like(P)
    q[:, 0] = x + 0.012 * np.sin(1.7 * z + 1.1) + 0.006 * np.sin(3.1 * y + 0.4 * z)
    q[:, 1] = y + 0.01 * np.sin(1.3 * z + 0.3) + 0.005 * np.sin(2.7 * x + 1.0)
    q[:, 2] = z + 0.006 * np.sin(2.3 * x + 0.6) + 0.004 * np.sin(1.9 * y + 2.0)
    return q


def to_head(P):
    """World to the head's own frame: the head is modelled upright, then lifted by TILT around the jaw."""
    c, s = math.cos(TILT), math.sin(TILT)
    Q = P.copy()
    y, z = P[:, 1], P[:, 2] - PIVOT_Z
    Q[:, 1] = y * c + z * s
    Q[:, 2] = -y * s + z * c + PIVOT_Z
    return Q


# a broken corner of the headband on the weather side, a chunk out of the top: one deliberate asymmetry (world space: point, outward normal)
BROKEN = (((-0.3, -0.28, 2.965), (-0.62, -0.5, 0.6)),)


def head_fields(Q, fine=True):
    """The head in its own frame: Q has x, y, z. A rounded block a hand wider than the column at most, the face cut into its front in big flat planes: calm, level, closed eyes under a straight brow, a long straight nose, a level mouth, a square chin a thumb proud of the post. Fine cuts only for the bake source. Returns (d, masks of signed distances for the paint)."""
    M = Q.copy()
    M[:, 0] = np.abs(Q[:, 0])
    m = {}
    z_ = Q[:, 2]
    wx = np.interp(z_, [1.9, 2.1, 2.4, 2.72, 2.97], [0.335, 0.345, 0.362, 0.37, 0.37])
    wy = np.interp(z_, [1.9, 2.1, 2.4, 2.97], [0.312, 0.325, 0.34, 0.34])
    yc = Q[:, 1] + 0.012
    se = ((M[:, 0] / wx) ** 3.0 + (np.abs(yc) / wy) ** 3.0) ** (1.0 / 3.0)
    block = (se - 1.0) * np.minimum(wx, wy) * 0.85
    # the face's planes: the front, the cheeks going back from it, the jaw; the block ends at the chin with a shadow line
    block = sdf.smax(block, poly(M, [((0, 0, 2.96), (0, 0, 1)), ((0, 0, 1.92), (0, -0.1, -1)), ((0, 0.312, 2.5), (0, 1, 0.02)), ((0.255, 0.255, 2.4), (0.66, 0.75, -0.04)), ((0.3, 0.2, 2.03), (0.66, 0.42, -0.62))], 0.01), 0.012)
    d = block
    # the brow and forehead: one plane sloping back up to the band, a straight strong edge that lifts a little toward the temples
    brow = poly(M, [((0, 0.358, 2.595), (0, 0.5, 0.86)), ((0, 0.352, 2.585), (0.07, 0.25, -0.96)), ((0, 0.15, 0), (0, -1, 0)), ((0.29, 0.25, 2.6), (0.72, 0.69, 0)), ((0, 0.356, 2.6), (0, 1, 0.1))], 0.008)
    d = union(d, brow, 0.008)
    # the sockets: an almond of flat planes, deep at the nose, shallower toward the temple
    socket = poly(M, [((0.062, 0, 2.47), (-1, 0, 0.12)), ((0.305, 0, 2.47), (1, 0, 0.1)), ((0.19, 0, 2.578), (-0.08, 0, 1)), ((0.19, 0, 2.405), (0.12, 0, -1)), ((0.19, 0.218, 0), (-0.42, -1, 0))], 0.007)
    d = cut(d, socket, 0.005)
    m["socket"] = socket
    # the closed lids: low, wide, calm: a shape lying in the socket
    lid = sdf.ellipsoid(M, np.array((0.183, 0.2, 2.482), np.float32), np.array((0.114, 0.07, 0.056), np.float32))
    d = union(d, lid, 0.006)
    m["lid"] = lid
    if fine:
        # the line of the closed eye: level, a shallow bow: serene, not sad
        slit = cap_chain(M, [(0.08, 0.222, 2.446), (0.133, 0.248, 2.436), (0.21, 0.248, 2.436), (0.276, 0.226, 2.446)], 0.012, 0.009)
        d = cut(d, slit, 0.002)
        m["slit"] = slit
    # the nose: one long wedge from the brow, flat sides, a clean square end; nothing bulbous
    A, B, C = np.array((0, 0.36, 2.6)), np.array((0, 0.482, 2.19)), np.array((0.118, 0.3, 2.19))
    nside = np.cross(B - A, C - A)
    nside = nside if nside[0] > 0 else -nside
    nose = poly(M, [(tuple(A), tuple(nside)), ((0, 0.482, 2.18), (0, 0.3, -0.95)), ((0, 0.15, 0), (0, -1, 0)), ((0, 0.36, 2.62), (0, 0.2, 1)), ((0, 0.47, 2.3), (0, 1, 0.14))], 0.006)
    d = union(d, nose, 0.006)
    if fine:
        nostril = sdf.ellipsoid(M, np.array((0.05, 0.4, 2.176), np.float32), np.array((0.026, 0.05, 0.012), np.float32))
        d = cut(d, nostril)
        m["nostril"] = nostril
    # the mouth: two flat lips, wide, level
    lips = poly(M, [((0, 0.348, 2.09), (0, 1, 0.08)), ((0, 0.346, 2.15), (0, 0.5, 0.87)), ((0, 0.346, 2.03), (0, 0.55, -0.83)), ((0.182, 0.3, 2.09), (0.85, 0.52, 0)), ((0, 0.15, 0), (0, -1, 0))], 0.006)
    d = union(d, lips, 0.008)
    if fine:
        line = cap_chain(M, [(0.0, 0.354, 2.092), (0.09, 0.345, 2.092), (0.152, 0.32, 2.092)], 0.0135, 0.0095)
        d = cut(d, line, 0.002)
        m["mouth"] = line
    # the chin: a square block, a thumb proud of the post, so there's a shadow line and no neck
    chin = poly(M, [((0, 0.34, 1.98), (0, 1, -0.04)), ((0, 0.31, 1.925), (0, 0.15, -1)), ((0, 0.335, 2.025), (0, 0.6, 0.8)), ((0.15, 0.3, 0), (0.85, 0.52, 0)), ((0, 0.15, 0), (0, -1, 0))], 0.008)
    d = union(d, chin, 0.008)
    # the headband: a plain broad ring a thumb proud of the head, following it all round, with one line of cuts
    be = ((M[:, 0] / (wx + 0.022)) ** 3.0 + (np.abs(yc) / (wy + 0.022)) ** 3.0) ** (1.0 / 3.0)
    band = sdf.smax((be - 1.0) * np.minimum(wx, wy) * 0.85, np.maximum(2.745 - z_, z_ - TOP_Z), 0.008)
    d = union(d, band)
    m["band"] = band
    if fine:
        zc = 2.855
        ph = np.arctan2(Q[:, 0], Q[:, 1])
        rr = np.maximum(np.hypot(Q[:, 0], Q[:, 1]), 0.05)
        cell = (ph + 0.09 * np.sin(3.0 * ph + 1.0)) * 11 / (2 * math.pi)
        vz = np.abs((cell + 0.5) % 1.0 - 0.5) * (2 * math.pi / 11) * rr - 0.0075
        cuts = np.maximum(np.maximum(vz, -0.024 - band), band - 0.004)
        d = cut(d, np.maximum(cuts, -(TOP_Z - 0.012 - z_)))
        m["bandcut"] = cuts
    return d, m


def spiral_disc(P, cz, R, sign, y_front, pitch=0.074, heart=True, cx=0.0):
    """A big raised disc on the +Y (sign 1) or -Y (sign -1) side with a deep spiral groove. Returns (raised body, cut, pit, ember, rho)."""
    x = P[:, 0] - cx
    z = P[:, 2] - cz
    y = P[:, 1] * sign
    rho = np.hypot(x, z)
    phi = np.arctan2(z, x)
    yf = y_front - 0.06 * rho * rho / max(R, 1e-3)
    disc = np.maximum(sdf.smax(rho - R, y - yf, 0.012), (y_front - 0.22) - y)
    u = (rho - 0.03) / pitch - phi / (2 * math.pi)
    f = np.abs((u % 1.0) - 0.5) * pitch
    groove = np.maximum(np.maximum(f - 0.02 + 0.32 * np.maximum(yf - y, 0.0), (yf - 0.05) - y), np.maximum(0.016 - rho, rho - (R - 0.022)))
    if heart:
        pit = np.sqrt(x * x + z * z + (y - (y_front + 0.022)) ** 2) - 0.07
        ember = np.sqrt(x * x + z * z + (y - (y_front - 0.05)) ** 2) - 0.048
    else:
        pit = np.full_like(x, 1.0)
        ember = np.full_like(x, 1.0)
    return disc, groove, pit, ember, rho


def spiral_wrap(th, z, r, rt, cz, R, th0, proud, pitch, depth, flip=1.0):
    """A raised disc wrapped round the column, with a deep spiral groove: (body, groove). In (arc length round the log, height)."""
    ang = (th - th0 + math.pi) % (2 * math.pi) - math.pi
    u = ang * rt
    dz = z - cz
    rho = np.hypot(u, dz)
    phi = np.arctan2(dz, u) * flip
    top = rt + proud - 0.25 * proud * (rho / R) ** 2
    body = sdf.smax(rho - R, r - top, 0.008)
    q = (rho - 0.012) / pitch - phi / (2 * math.pi)
    f = np.abs((q % 1.0) - 0.5) * pitch
    groove = np.maximum(np.maximum(f - 0.019 + 0.3 * np.maximum(top - r, 0.0), (top - depth) - r), np.maximum(0.012 - rho, rho - (R - 0.022)))
    return body, groove


# the leaf relief round the lower trunk: (u base, z base, u tip, z tip, width, raise, colour index)
LEAVES = [
    (0.0, 0.5, 0.0, 1.06, 0.3, 0.056, 3),
    (0.1, 0.46, 0.4, 0.98, 0.25, 0.05, 1),
    (-0.1, 0.46, -0.4, 0.98, 0.25, 0.05, 1),
    (0.42, 0.38, 0.86, 0.82, 0.3, 0.045, 0),
    (-0.42, 0.38, -0.86, 0.82, 0.3, 0.045, 2),
    (0.92, 0.42, 1.2, 0.98, 0.28, 0.042, 2),
    (-0.92, 0.42, -1.2, 0.98, 0.28, 0.042, 0),
    (1.07, 0.34, 1.07, 0.94, 0.3, 0.042, 1),
]


def leaf_field(u, z, r, rt, leaf):
    u0, z0, u1, z1, w, h, _ = leaf
    # wrap u around the back
    period = 2 * math.pi * R_REF
    du = (u - u0 + period * 0.5) % period - period * 0.5
    dx, dz = u1 - u0, z1 - z0
    L = math.hypot(dx, dz)
    t = (du * dx + (z - z0) * dz) / (L * L)
    s = (du * dz - (z - z0) * dx) / L
    tc = np.clip(t, 0.0, 1.0)
    hw = 0.5 * w * np.maximum(np.sin(math.pi * tc ** 0.72), 0.0) ** 0.8
    d2 = np.maximum(np.abs(s) - hw, np.maximum(-t, t - 1.0) * L)
    top = rt + h - 0.1 * np.abs(s) * (h / max(w, 1e-3)) * 2.0
    body = sdf.smax(d2, r - top, 0.004)
    vein = np.maximum(np.abs(s) - 0.009 * (1.0 - 0.5 * tc), (top - 0.018) - r)
    q = tc * 6.5 - np.abs(s) / np.maximum(w * 0.5, 1e-3) * 1.1
    side = np.maximum(np.maximum(np.abs((q % 1.0) - 0.5) / 6.5 * L - 0.0052, (top - 0.012) - r), d2 + 0.016)
    return body, vein, side, d2, s, tc


def _cracks(rng):
    """Cracks along the grain: (angle round the log, top z, bottom z, half width, depth, wander phase). Big ones through the head, thin ones on the trunk, clustered: a split down the head right of the nose, one through the left cheek."""
    out = [
        (1.25, 2.98, 2.32, 0.007, 0.04, 0.3),
        (-1.3, 2.98, 2.02, 0.0075, 0.04, 1.3),
        (2.5, 3.0, 1.95, 0.008, 0.04, 2.8),
        (-2.2, 2.98, 2.2, 0.006, 0.035, 0.9),
        (-0.95, 1.74, 1.2, 0.0065, 0.035, 1.1),
        (1.15, 1.9, 0.5, 0.0055, 0.03, 2.1),
        (2.7, 1.75, 0.3, 0.0075, 0.04, 0.5),
        (-1.9, 1.5, 0.2, 0.005, 0.03, 3.3),
    ]
    for i in range(8):
        z1 = rng.uniform(0.3, 1.9)
        out.append((rng.uniform(-3.14, 3.14), z1, z1 - rng.uniform(0.18, 0.5), rng.uniform(0.0025, 0.0042), rng.uniform(0.012, 0.022), rng.uniform(0, 6)))
    return out


CRACKS = _cracks(random.Random(77))


def log_field(P, detail=False):
    """The log: trunk, leaves, spiral, head, all one field. Returns d."""
    return log_full(P, detail)[0]


def log_coarse(P):
    """What the game mesh follows: big forms only: no grooves, no veins, no cracks."""
    return log_full(P, False, coarse=True)[0]


def log_full(P, detail, want_masks=False, coarse=False):
    n = len(P)
    W = warp(P)
    x, y, z = W[:, 0], W[:, 1], W[:, 2]
    rt = trunk_r(z)
    r = np.hypot(x, y / 0.92)
    th0 = np.arctan2(x, y)
    root = (1.0 - _ss(0.0, 0.62, z)) ** 1.5
    rt_flare = rt * (1.0 + root * (0.14 * np.cos(5.0 * th0 + 0.6) + 0.06 * np.cos(9.0 * th0 + 2.0)))
    d = r - rt_flare
    # hewn: flat adze planes round the log
    rng = random.Random(9)
    for k in range(11):
        a = 2 * math.pi * (k + rng.uniform(-0.2, 0.2)) / 11
        e = (x * math.cos(a) + y * math.sin(a) / 0.92) - rt * rng.uniform(0.93, 0.98) * (1.0 + 0.22 * root)
        d = np.maximum(d, e)
    d = np.maximum(d, -0.42 - z)
    d = np.maximum(d, z - 2.4)
    masks = {}
    # leaves
    u = np.arctan2(x, y) * R_REF
    leaf_id = np.full(n, -1, np.int32)
    leaf_vein = np.zeros(n, np.float32) if want_masks else None
    mask_z = (z > 0.2) & (z < 1.2)
    if coarse:
        d = np.minimum(d, r - (rt - 0.03 + 0.076 * _ss(0.3, 0.5, z) * (1.0 - _ss(0.98, 1.34, z))))
    elif mask_z.any():
        ui, zi, ri, rti = u[mask_z], z[mask_z], r[mask_z], rt[mask_z]
        dz = d[mask_z]
        lid = np.full(len(ui), -1, np.int32)
        veins = np.full(len(ui), 1.0, np.float32)
        for li, leaf in reversed(list(enumerate(LEAVES))):
            body, vein, side, d2, s, tc = leaf_field(ui, zi, ri, rti, leaf)
            newd = np.minimum(dz, body)
            if detail or want_masks:
                newd = np.where(body < 0.0, np.maximum(newd, -vein), newd)
                newd = np.where(body < 0.0, np.maximum(newd, -side), newd)
            won = (body < dz + 0.004)
            lid = np.where(won, li, lid)
            veins = np.where(won, np.minimum(vein, side), veins)
            dz = newd
        d[mask_z] = dz
        if want_masks:
            leaf_id[mask_z] = lid
            leaf_vein[mask_z] = veins
    # the spiral sun on the chest, a smaller one on the back
    groove_all = np.full(n, 1.0, np.float32)
    ember_all = np.full(n, 1.0, np.float32)
    disc_all = np.full(n, 1.0, np.float32)
    th_w = np.arctan2(x, y)
    for cz, R, th0, proud, flip in ((SPIRAL_Z, 0.25, 0.0, 0.034, 1.0), (SPIRAL_Z - 0.02, 0.19, math.pi, 0.026, -1.0)):
        mz = np.abs(z - cz) < R + 0.06
        disc, groove = spiral_wrap(th_w[mz], z[mz], r[mz], rt[mz], cz, R, th0, proud, 0.072, 0.05, flip)
        if coarse:
            ang = (th_w[mz] - th0 + math.pi) % (2 * math.pi) - math.pi
            rho_d = np.hypot(ang * rt[mz], z[mz] - cz)
            dd = np.minimum(d[mz], r[mz] - (rt[mz] - 0.03 + (proud + 0.038) * (1.0 - _ss(R - 0.015, R + 0.04, rho_d))))
        else:
            dd = np.maximum(np.minimum(d[mz], disc), -groove)
        d[mz] = dd
        groove_all[mz] = np.minimum(groove_all[mz], groove)
        disc_all[mz] = np.minimum(disc_all[mz], disc)
    # the head
    head_m = {}
    mh = z > HEAD_ZMIN - 0.15
    Q = to_head(W[mh])
    hd, head_m = head_fields(Q, fine=not coarse)
    # (a spiral on the back of the head, so it doesn't end in a plain block from behind)
    bdisc, bgroove, _, _, _ = spiral_disc(Q, 2.42, 0.17, -1, 0.385, pitch=0.062, heart=False)
    hd = np.minimum(hd, bdisc)
    if not coarse:
        hd = np.maximum(hd, -bgroove)
    d[mh] = np.minimum(d[mh], hd)
    d[mh] = sdf.smin(d[mh], hd, 0.035)
    groove_all[mh] = np.minimum(groove_all[mh], bgroove)
    if want_masks:
        masks.update({"groove": groove_all, "ember": ember_all, "disc": disc_all, "leaf_id": leaf_id, "leaf_vein": leaf_vein, "mh": mh, "head": head_m})
    # a broken corner of the headband on the weather side, a chunk out of the top: one deliberate asymmetry
    for pt, nr in BROKEN:
        d = np.maximum(d, plane_d(P, pt, nr))
    if detail:
        # the cracks, cut into the field: along the grain, wandering, wide at the top and closing downward
        th = np.arctan2(x, y)
        rho = np.maximum(np.hypot(x, y), 0.05)
        for a, z1, z0, w, depth, ph in CRACKS:
            mz = (z < z1 + 0.02) & (z > z0 - 0.02)
            if not mz.any():
                continue
            zz = z[mz]
            t = np.clip((z1 - zz) / (z1 - z0), 0.0, 1.0)
            center = a + 0.05 * np.sin(zz * 2.3 + ph) + 0.02 * np.sin(zz * 7.1 + ph * 2.0)
            dth = np.abs((th[mz] - center + math.pi) % (2 * math.pi) - math.pi) * rho[mz]
            width = w * (1.0 - t) ** 0.7 + 0.0012
            crack = np.maximum(dth - width, -depth * (1.0 - 0.6 * t) - d[mz])
            d[mz] = np.maximum(d[mz], -crack)
    if want_masks:
        return d, masks
    return d, None


# ---------------------------------------------------------------- crown, bowls, arm: ordinary low-and-high parts

def leaf_blade_parts(i, base, tip, width, thick, curve, seed, high, name, face=None):
    """One carved leaf of the crown: a thick plank with a chamfered edge and a raised spine, cut to a leaf's outline, a little curved. Low: 8-sided section, 5 rings. High: dense, so the bake gets clean V-cut veins."""
    n_path = 160 if high else 4
    n_sec = 160 if high else 8
    base, tip = Vector(base), Vector(tip)
    pts = [tuple(base), tuple(base.lerp(tip, 0.25) + Vector(curve) * 0.55), tuple(base.lerp(tip, 0.5) + Vector(curve)), tuple(base.lerp(tip, 0.75) + Vector(curve) * 0.75), tuple(tip)]
    path = shapes.smooth_polyline(pts, n_path // 4) if high else pts + []
    # the plank's section, counter-clockwise: edge, chamfer, spine, chamfer, edge...
    w, t = 0.5 * width, 0.5 * thick
    outline = [(w, -0.5 * t), (w, 0.5 * t), (0.74 * w, t), (0.0, 1.12 * t), (-0.74 * w, t), (-w, 0.5 * t), (-w, -0.5 * t), (-0.74 * w, -t), (0.0, -1.12 * t), (0.74 * w, -t)]
    if high:
        sec = []
        per = n_sec // 10
        for k in range(10):
            a, b = outline[k], outline[(k + 1) % 10]
            for f in range(per):
                sec.append((a[0] + (b[0] - a[0]) * f / per, a[1] + (b[1] - a[1]) * f / per))
    else:
        sec = outline

    def sc(t_):
        # the leaf's outline: from a narrow stem to the widest at 40%, then a straight run to a real point
        return max(0.02, 0.42 + 0.58 * (t_ / 0.4)) if t_ < 0.4 else max(0.02, ((1.0 - t_) / 0.6) ** 0.8)

    return shapes.sweep(sec, path, scale=lambda t_: (sc(t_), 0.4 + 0.6 * min(1.0, sc(t_) * 1.6)), name=name, mat=SLOT, part=name, up=tuple((face or Vector((0, 1, 0))).normalized()))


# crown: three deliberate tiers, a fan seen from the front: (fan angle from vertical in degrees, depth y, lean back, length, width, colour)
GOLD, MOSS, LEAF = 0, 1, 2
CROWN = [(0.0, -0.02, 0.0, 0.98, 0.46, GOLD), (-27.0, -0.03, -0.1, 0.84, 0.4, MOSS), (27.0, -0.03, -0.1, 0.84, 0.4, LEAF), (-52.0, -0.03, -0.14, 0.68, 0.34, GOLD), (52.0, -0.03, -0.14, 0.68, 0.34, GOLD),
         (-14.0, -0.2, -0.4, 0.74, 0.36, LEAF), (14.0, -0.2, -0.4, 0.74, 0.36, MOSS), (-42.0, -0.22, -0.44, 0.62, 0.32, MOSS), (42.0, -0.22, -0.44, 0.62, 0.32, LEAF),
         (-74.0, -0.05, -0.1, 0.5, 0.28, LEAF), (74.0, -0.05, -0.1, 0.5, 0.28, MOSS)]


def _blade_frame(i):
    fan, y0, back, length, width, _ = CROWN[i]
    a = math.radians(fan)
    base = Vector((math.sin(a) * 0.2, y0, TOP_Z - 0.09 + 0.04 * (1.0 - abs(math.sin(a)))))
    axis = Vector((math.sin(a), back, math.cos(a))).normalized()
    # a nudge per leaf: not a machine's fan
    tip = base + axis * (length * (1.0 + 0.05 * math.sin(i * 2.3)))
    return base, tip, axis


def crown_blades(high, seed=5):
    out = []
    for i, c in enumerate(CROWN):
        base, tip, axis = _blade_frame(i)
        side = axis.cross(Vector((0, 1, 0)))
        curve = side * (0.018 * math.sin(i * 1.7)) + Vector((0, 0.02, 0))
        out.append(leaf_blade_parts(i, base, tip, c[4], 0.082, curve, seed + i, high, f"blade{i}", face=Vector((0, 1, 0.0))))
    return out


def blade_paint(ob, i):
    """Vertex paint and carving of a crown leaf: a deep V-cut midrib and side veins in bare wood; the leaf's colour on the rest, thin at the edge."""
    fan, y0, back, length, width, colour = CROWN[i]
    base, tip, axis = _blade_frame(i)
    base, axis = np.array(base, np.float32), np.array(axis, np.float32)
    side = np.cross(axis, np.array((0, 1, 0), np.float32))
    side = side / np.linalg.norm(side)
    v = shapes.verts_of(ob)
    me = ob.data
    n = np.empty(len(v) * 3, np.float32)
    me.vertex_normals.foreach_get("vector", n)
    n = n.reshape(-1, 3)
    q = v - base
    t = q @ axis
    sd = q @ side
    tn = np.clip(t / length, 0, 1)
    rib = np.clip(1.0 - np.abs(sd) / 0.016, 0, 1)
    vq = tn * 5.5 - np.abs(sd) / (width * 0.5) * 1.3
    vd = np.abs((vq % 1.0) - 0.5)
    vein = np.clip(1.0 - vd / 0.085, 0, 1) * (np.abs(sd) > 0.016) * (np.abs(sd) < width * 0.42)
    shapes.set_verts(ob, v - n * (0.014 * rib + 0.01 * vein)[:, None])
    gold, moss, leaf = S(216, 158, 62), S(108, 112, 60), S(138, 134, 70)
    base_c = (gold, moss, leaf)[colour]
    col = base_c * np.ones((len(v), 3), np.float32)
    bare = np.maximum(rib, vein)
    amount = (1.0 - bare) * np.clip(1.3 - np.abs(sd) / (width * 0.5) * 0.45, 0.6, 0.96)
    set_paint(ob, col, amount, moss=np.ones(len(v), np.float32))


def set_paint(ob, col, amount, ember=None, moss=None):
    me = ob.data
    n = len(me.vertices)
    a = np.ones((n, 4), np.float32)
    a[:, :3] = col
    at = me.color_attributes.new("paint", "FLOAT_COLOR", "POINT")
    at.data.foreach_set("color", a.ravel())
    b = np.ones((n, 4), np.float32)
    b[:, 0] = amount
    b[:, 1] = 0.0 if ember is None else ember
    b[:, 2] = 0.0 if moss is None else moss
    at = me.color_attributes.new("pmask", "FLOAT_COLOR", "POINT")
    at.data.foreach_set("color", b.ravel())


def bowl_parts(center, r, h, name, ember=True, high=False, seed=0):
    """A small clay bowl with an ember bed in it. [bowl, ember]."""
    seg = 72 if high else 10
    prof = [(0.0, 0.0), (r * 0.66, 0.0), (r * 0.98, h * 0.72), (r * 1.06, h), (r * 0.94, h * 1.04), (r * 0.8, h * 0.66), (0.0, h * 0.3)]
    prof = prof if not high else ([prof[0]] + shapes.smooth_polyline(prof[1:-1], 4) + [prof[-1]])
    b = shapes.lathe(prof, seg, name=name, mat=SLOT, part=name, seed=seed, wobble=0.03, wobble_freq=1.6, center=center)
    out = [b]
    if ember:
        e = shapes.lathe([(0.0, h * 0.5), (r * 0.82, h * 0.62), (r * 0.5, h * 0.84), (0.0, h * 0.9)], 36 if high else 7, name=name + "_ember", mat=SLOT, part=name + "_ember", seed=seed + 1, wobble=0.08, wobble_freq=2.2, center=center)
        out.append(e)
    return out


def stone_parts(spec, high=False, round_big=True):
    """Fieldstones: hull rocks, each a little different. spec: (x, y, sx, sy, sz, seed). The big ones get one level of subsurf in the game mesh, so they are boulders and not cut gems (the concept)."""
    out = []
    for i, (x, y, sx, sy, sz, seed, name) in enumerate(spec):
        ob = shapes.hull_rock((sx, sy, sz), points=14, cuts=3, seed=seed, name=name, mat=SLOT, part=name, cut_depth=(0.06, 0.2))
        v = shapes.verts_of(ob)
        a = (seed * 1.37) % 6.28
        c, s = math.cos(a), math.sin(a)
        v2 = np.stack([v[:, 0] * c - v[:, 1] * s + x, v[:, 0] * s + v[:, 1] * c + y, v[:, 2] - sz * 0.22 + ST_Z.get(name, 0.0)], 1)
        shapes.set_verts(ob, v2)
        if round_big and max(sx, sy) > 0.28:
            shapes.subsurf(ob, 1)
            sdf.decimate(ob, 36)
            shapes.smooth_shade(ob, 60.0)
        out.append(ob)
    return out


GOURD = [(0.0, 0.0), (0.026, 0.004), (0.066, 0.028), (0.104, 0.074), (0.128, 0.13), (0.128, 0.185), (0.108, 0.243), (0.08, 0.293), (0.058, 0.337), (0.046, 0.377), (0.04, 0.407), (0.026, 0.422), (0.0, 0.426)]
GOURD_H = 0.426
GOURD_PANELS = 5


def gourd_parts(hang, length, name, scale=1.0, seed=3, high=False):
    """A hanging gourd lantern from `hang` (Blender metres): rope, woven cap, the shell (with leaf windows on the high poly), a bead and a tassel. Returns ([parts], glow centre)."""
    s = scale
    top = Vector(hang) - Vector((0, 0, length))
    h = GOURD_H * s
    base = top - Vector((0, 0, h))
    prof = [(r * s, z * s) for r, z in GOURD]
    prof = prof if not high else ([prof[0]] + shapes.smooth_polyline(prof[1:-1], 24) + [prof[-1]])
    shell = shapes.lathe(prof, 320 if high else 18, name=name, mat=SLOT, part=name, seed=seed, wobble=0.018, wobble_freq=1.4, center=tuple(base))
    parts = [shell]
    # the woven cap round the stalk
    cap_prof = [(0.0, 0.352), (0.062, 0.353), (0.067, 0.372), (0.058, 0.402), (0.036, 0.428), (0.014, 0.44), (0.0, 0.442)]
    cap_prof = [(r * s, z * s) for r, z in cap_prof]
    cap_prof = cap_prof if not high else ([cap_prof[0]] + shapes.smooth_polyline(cap_prof[1:-1], 4) + [cap_prof[-1]])
    cap = shapes.lathe(cap_prof, 60 if high else 10, name=name + "_cap", mat=SLOT, part=name + "_cap", seed=seed + 1, wobble=0.03, center=tuple(base))
    parts.append(cap)
    rope = shapes.sweep(shapes.circle_section(0.0095 * s, 12 if high else 4, 0.0, seed), [tuple(Vector(hang) + Vector((0, 0, 0.06))), tuple(top.lerp(Vector(hang), 0.5) + Vector((0.004, 0, 0))), tuple(top - Vector((0, 0, 0.02 * s)))], name=name + "_rope", mat=SLOT, part=name + "_rope", path_subdiv=8 if high else 0)
    parts.append(rope)
    # under it: a wooden bead on a cord and a short tassel
    c0 = base + Vector((0, 0, 0.006))
    cord = shapes.sweep(shapes.circle_section(0.005 * s, 8 if high else 3, 0.0, seed), [tuple(c0), tuple(c0 - Vector((0, 0, 0.12 * s)))], name=name + "_cord", mat=SLOT, part=name + "_cord")
    parts.append(cord)
    bead = shapes.lathe([(0.0, -0.022), (0.016, -0.018), (0.024, 0.0), (0.016, 0.018), (0.0, 0.022)] if not high else [(0.0, -0.022)] + shapes.smooth_polyline([(0.016, -0.018), (0.024, 0.0), (0.016, 0.018)], 6) + [(0.0, 0.022)], 24 if high else 6, name=name + "_bead", mat=SLOT, part=name + "_bead", seed=seed + 2, center=tuple(c0 - Vector((0, 0, 0.06 * s))))
    parts.append(bead)
    tassel = shapes.lathe([(0.0, -0.13), (0.022, -0.125), (0.034, -0.05), (0.014, 0.0), (0.0, 0.004)] if not high else [(0.0, -0.13)] + shapes.smooth_polyline([(0.022, -0.125), (0.034, -0.05), (0.014, 0.0)], 6) + [(0.0, 0.004)], 24 if high else 5, name=name + "_tassel", mat=SLOT, part=name + "_tassel", seed=seed + 3, wobble=0.06, center=tuple(c0 - Vector((0, 0, 0.12 * s))))
    parts.append(tassel)
    return parts, base + Vector((0, 0, h * 0.42))


def gourd_panel_fn(theta, z_rel, s):
    """Leaf-shaped windows round the shell, in (angle, height above the shell's base). Returns (window 0..1, vein 0..1, rim distance in metres): shared by the high poly's relief and the glow mask."""
    rr = np.ones_like(theta)
    seg = 2 * math.pi / GOURD_PANELS
    q = (theta + 0.2) % seg - seg * 0.5
    r_at = np.interp(z_rel, [p[1] * s for p in GOURD], [p[0] * s for p in GOURD])
    u = q * r_at
    # the leaf, tip up, widest low: length 0.25 m on a 0.4 m gourd
    z0, z1 = 0.06 * s, 0.3 * s
    t = (z_rel - z0) / (z1 - z0)
    tc = np.clip(t, 0, 1)
    hw = 0.056 * s * np.maximum(np.sin(math.pi * tc ** 0.78), 0.0) ** 0.85
    d2 = np.maximum(np.abs(u) - hw, np.maximum(-t, t - 1.0) * (z1 - z0))
    window = _ss(0.0015, -0.0015, d2)
    # the uncut ribs of the leaf: a midrib and side veins stay shell
    mid = 1.0 - _ss(0.0035 * s, 0.0065 * s, np.abs(u))
    vq = tc * 2.6 - np.abs(u) / np.maximum(0.074 * s, 1e-3) * 0.75
    side = 1.0 - _ss(0.035, 0.07, np.abs((vq % 1.0) - 0.5))
    vein = np.maximum(mid, side)
    return window, vein, d2


def gourd_high_detail(ob, base_z, s, seed=1):
    """Cut the windows into the high shell, add the skin's dimples, and store the glow mask."""
    v = shapes.verts_of(ob)
    cx, cy = float(v[:, 0].mean()), float(v[:, 1].mean())
    theta = np.arctan2(v[:, 1] - cy, v[:, 0] - cx) % (2 * math.pi)
    z = v[:, 2] - base_z
    w, vn, d2 = gourd_panel_fn(theta, z, s)
    glass = w * (1.0 - vn)
    me = ob.data
    n = np.empty(len(v) * 3, np.float32)
    me.vertex_normals.foreach_get("vector", n)
    n = n.reshape(-1, 3)
    bevel = _ss(0.0, 0.012, d2)
    rim = (1.0 - bevel) * (1.0 - w)
    off = -0.013 * glass - 0.0034 * rim
    shapes.set_verts(ob, v + n * off[:, None])
    shapes.displace(ob, [{"kind": "fbm", "freq": 22.0, "amp": 0.0009, "octaves": 2}, {"kind": "fbm", "freq": 110.0, "amp": 0.00022, "octaves": 2}], seed=seed)
    col = np.zeros((len(v), 3), np.float32)
    # by day the windows are thin brown parchment: dark amber
    col[:] = S(96, 60, 30)  # (wave 2: from 58, 32, 16: by day the windows were black holes; thin parchment is a dark amber)
    # glow: the windows, a halo on the shell at their rims, a dim honey through the shell near them
    glow = np.clip(glass * 1.0 + rim * 0.18 + 0.1 * (1.0 - w), 0.0, 1.0)
    set_paint(ob, col, glass, ember=glow)


# ---------------------------------------------------------------- the totem

def _plinth():
    """Three heaped courses of fieldstones against the trunk, with the low mound under them: big ones high up against the post, a gap at the front for the offering stone. (x, y, sx, sy, sz, seed, name), height in ST_Z."""
    rng = random.Random(21)
    out = []
    n = 0
    for count, radius, size, height, lift in ((9, 0.47, (0.52, 0.68), (0.38, 0.5), 0.22), (12, 0.73, (0.52, 0.72), (0.34, 0.44), 0.09), (15, 0.95, (0.34, 0.52), (0.22, 0.32), 0.0)):
        for k in range(count):
            a = 2 * math.pi * (k + 0.5 * (radius > 0.7)) / count + rng.uniform(-0.09, 0.09)
            sx, sy, sz = rng.uniform(*size), rng.uniform(*size), rng.uniform(*height)
            out.append((math.sin(a) * radius, math.cos(a) * radius * 0.96, sx, sy, sz, 11 + n, f"st{n}"))
            ST_Z[f"st{n}"] = lift + rng.uniform(-0.015, 0.015)
            n += 1
    return out


ST_Z = {}
STONES = _plinth()
OFFER = (0.0, 1.22, 0.0)
OFFER_TOP = 0.22
TOP_BOWL = (0.0, 0.1, TOP_Z - 0.02)


def polar_low(field, zs, thetas, rmax, name, rmin=0.012, relax=0):
    """The game mesh of a field: rays in from outside at each (angle round, height); the first hit is the surface. theta 0 is +Y, +90 is +X. One seam column at the back, poles at the ends. Closed."""
    zs, thetas = np.asarray(zs, np.float64), np.asarray(thetas, np.float64)
    nz, nt = len(zs), len(thetas)
    rr = np.linspace(rmax, rmin, 150)
    Z, T, R = np.meshgrid(zs, thetas, rr, indexing="ij")
    P = np.stack([R * np.sin(T), R * np.cos(T), Z], -1).reshape(-1, 3).astype(np.float32)
    d = field(P).reshape(nz, nt, len(rr))
    inside = d < 0.0
    first = inside.argmax(axis=2)
    I, J = np.meshgrid(np.arange(nz), np.arange(nt), indexing="ij")
    prev = np.maximum(first - 1, 0)
    d0, d1 = d[I, J, prev], d[I, J, first]
    t = np.clip(d0 / np.minimum(d0 - d1, -1e-6) * -1.0, 0.0, 1.0)
    r = rr[prev] + (rr[first] - rr[prev]) * t
    r = np.where(inside.any(axis=2), r, rmin)
    for _ in range(relax):
        r = 0.6 * r + 0.2 * np.roll(r, 1, axis=1) + 0.2 * np.roll(r, -1, axis=1)
    x = r * np.sin(thetas)[None, :]
    y = r * np.cos(thetas)[None, :]
    v = np.stack([x, y, np.broadcast_to(zs[:, None], x.shape)], -1).reshape(-1, 3)
    bot, top = nz * nt, nz * nt + 1
    verts = np.concatenate([v, [[0.0, 0.0, zs[0] - 0.01], [0.0, 0.0, zs[-1] + 0.005]]], 0)
    faces = []
    for i in range(nz - 1):
        for j in range(nt):
            j1 = (j + 1) % nt
            faces.append((i * nt + j, (i + 1) * nt + j, (i + 1) * nt + j1, i * nt + j1))
    for j in range(nt):
        j1 = (j + 1) % nt
        faces.append((bot, j, j1))
        faces.append((top, (nz - 1) * nt + j1, (nz - 1) * nt + j))
    ob = shapes.from_arrays(name, verts, faces, mat=SLOT, part=name)
    # the seam: the column nearest the back
    jb = int(np.argmin(np.abs((thetas % (2 * math.pi)) - math.pi)))
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.verts.ensure_lookup_table()
    col = {i * nt + jb for i in range(nz)} | {bot, top}
    for e in bm.edges:
        if e.verts[0].index in col and e.verts[1].index in col:
            e.seam = True
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return ob


def totem_rings():
    return [-0.42, -0.02, 0.2, 0.42, 0.56, 0.8, 1.04, 1.14, 1.2, 1.36, 1.52, 1.66, 1.8, 1.9, 1.93, 1.96, 2.0, 2.03, 2.07, 2.12, 2.17, 2.195, 2.23, 2.3, 2.38, 2.43, 2.48, 2.53, 2.58, 2.61, 2.67, 2.74, 2.76, 2.86, 2.95, 2.965]


def polar_thetas(front=56.0, df=5.6, db=20.0):
    f = np.arange(-front, front, df)
    b = np.arange(front, 360.0 - front, db)
    return np.radians(np.concatenate([f, b]))


def plinth_mound(high=False):
    """The earth the stones are heaped on: mossy, closes the gaps between them."""
    prof = [(0.0, -0.1), (0.9, -0.1), (0.88, 0.01), (0.76, 0.1), (0.58, 0.2), (0.38, 0.3), (0.0, 0.32)]
    return shapes.lathe(prof, 96 if high else 16, name="plinth", mat=SLOT, part="plinth", seed=6, wobble=0.04, wobble_freq=2.3)


def totem_low():
    """The game parts: the log (one grid, trunk to band), blades, stones, the top bowl, the arm, its rope, the gourd, the offering stone and its bowls."""
    log = polar_low(log_coarse, totem_rings(), polar_thetas(), 0.6, "log")
    parts = [log]
    parts += crown_blades(False)
    parts.append(plinth_mound())
    parts += stone_parts(STONES)
    parts += bowl_parts(TOP_BOWL, 0.17, 0.11, "topbowl", seed=2)
    parts += arm_parts(False)
    g_parts, glow = gourd_parts((0.73, 0.0, 1.885), 0.1, "gourd", scale=0.92, seed=4)
    parts += g_parts
    parts += offering_parts(False)
    return parts, glow


def arm_parts(high):
    pts = [(0.14, 0.0, 1.62), (0.33, 0.01, 1.72), (0.55, 0.0, 1.84), (0.76, 0.01, 1.915)]
    sec = shapes.circle_section(0.07, 28 if high else 6, 0.08, 7)
    arm = shapes.sweep(sec, pts, scale=lambda t: 1.3 - 0.55 * t, name="arm", mat=SLOT, part="arm", path_subdiv=8 if high else 1)
    if high:
        lash = shapes.rope_lashing((0.72, 0.0, 1.9), (0.92, 0.0, 0.36), 0.042, 5, 0.0095, seed=8, name="arm_lash", mat=SLOT, part="arm_lash", steps=24, sides=8, tails=0.0)
    else:
        lash = shapes.rope_collar((0.72, 0.0, 1.9), (0.92, 0.0, 0.36), 0.042, 5, 0.0095, seed=8, name="arm_lash", mat=SLOT, part="arm_lash", seg=8)
    return [arm, lash]


def offering_parts(high):
    off = Vector(OFFER)
    stone = shapes.hull_rock((0.86, 0.6, 0.3), points=20, cuts=5, seed=31, name="offer", mat=SLOT, part="offer", cut_depth=(0.05, 0.14))
    v = shapes.verts_of(stone)
    v[:, 1] += off.y
    v[:, 2] -= 0.05
    shapes.set_verts(stone, v)
    if not high:
        shapes.subsurf(stone, 1)
        sdf.decimate(stone, 130)
        shapes.smooth_shade(stone, 60.0)
    b0 = bowl_parts((-0.17, off.y + 0.02, OFFER_TOP - 0.04), 0.1, 0.085, "obowl0", seed=5, high=high)
    b1 = bowl_parts((0.18, off.y - 0.03, OFFER_TOP - 0.05), 0.09, 0.07, "obowl1", ember=False, seed=6, high=high)
    return [stone] + b0 + b1


def totem_plan():
    parts = [{"name": "log", "center": [0, 0.01, 1.27], "size": [0.84, 0.84, 3.4], "attach": "ground", "material": SLOT, "tol": 0.3, "allow_primitive": True}]
    for i in range(len(CROWN)):
        parts.append({"name": f"blade{i}", "center": [0, 0, 3.15], "size": [0.3, 0.2, 0.55], "attach": "log", "tol": 3.0, "repeat": "blades"})
    parts.append({"name": "plinth", "center": [0, 0, 0.11], "size": [1.8, 1.8, 0.42], "attach": "ground", "material": SLOT, "tol": 0.3, "allow_primitive": True})
    for st in STONES:
        parts.append({"name": st[6], "center": [st[0], st[1], st[4] * 0.35 + ST_Z.get(st[6], 0.0)], "size": [st[2], st[3], st[4]], "attach": "plinth", "tol": 1.2, "repeat": "stones"})
    parts += [{"name": "topbowl", "center": [0, 0.1, 3.0], "size": [0.36, 0.36, 0.12], "attach": "log", "tol": 0.6},
              {"name": "topbowl_ember", "center": [0, 0.1, 3.0], "size": [0.28, 0.28, 0.05], "attach": "topbowl", "tol": 1.0},
              {"name": "arm", "center": [0.45, 0, 1.77], "size": [0.68, 0.14, 0.4], "attach": "log", "tol": 0.5},
              {"name": "arm_lash", "center": [0.72, 0, 1.9], "size": [0.11, 0.11, 0.1], "attach": "arm", "tol": 1.0},
              {"name": "gourd", "center": [0.73, 0, 1.6], "size": [0.3, 0.3, 0.38], "attach": "gourd_cap", "tol": 0.4},
              {"name": "gourd_cap", "center": [0.73, 0, 1.76], "size": [0.14, 0.14, 0.08], "attach": "gourd_rope", "tol": 0.6},
              {"name": "gourd_rope", "center": [0.73, 0, 1.83], "size": [0.02, 0.02, 0.12], "attach": "arm", "tol": 1.0},
              {"name": "gourd_cord", "center": [0.73, 0, 1.36], "size": [0.01, 0.01, 0.11], "attach": "gourd", "tol": 1.0},
              {"name": "gourd_bead", "center": [0.73, 0, 1.36], "size": [0.05, 0.05, 0.05], "attach": "gourd_cord", "tol": 0.6},
              {"name": "gourd_tassel", "center": [0.73, 0, 1.25], "size": [0.06, 0.06, 0.12], "attach": "gourd_cord", "tol": 0.8},
              {"name": "offer", "center": [0, 1.22, 0.08], "size": [0.86, 0.6, 0.3], "attach": "ground", "tol": 0.5},
              {"name": "obowl0", "center": [-0.17, 1.24, 0.25], "size": [0.21, 0.21, 0.09], "attach": "offer", "tol": 0.6},
              {"name": "obowl0_ember", "center": [-0.17, 1.24, 0.27], "size": [0.17, 0.17, 0.04], "attach": "obowl0", "tol": 1.0},
              {"name": "obowl1", "center": [0.18, 1.19, 0.24], "size": [0.19, 0.19, 0.08], "attach": "offer", "tol": 0.6}]
    return {"asset": "totem_prayer", "kind": "totem", "budget_tris": [1000, 7000], "ground": {"sink_min": 0.01, "sink_max": 0.5}, "parts": parts,
            "thresholds": {}}


def paint_log_high(ob):
    """Paint on the log's high poly, from the same fields as the geometry. Colour goes where a carver's helper would brush it; the albedo pass then keeps it only in the recesses."""
    v = shapes.verts_of(ob).astype(np.float32)
    d, m = log_full(v, True, want_masks=True)
    n = len(v)
    wood = np.zeros((n, 3), np.float32)
    amt = np.zeros(n, np.float32)
    ember = np.zeros(n, np.float32)
    solid = np.zeros(n, np.float32)  # (1: painted whole, with clean edges: the leaves, the grooves, the face's darks. 0: worn into the recesses)
    moss_c, leaf_c, ochre, cream, clay, gold, bark = S(84, 115, 58), S(128, 168, 77), S(199, 140, 61), S(230, 217, 184), S(158, 92, 61), S(217, 168, 77), S(87, 61, 43)
    col = np.tile(ochre, (n, 1))
    # leaves
    lid = m["leaf_id"]
    vein = m["leaf_vein"]
    palette = [S(108, 112, 60), ochre, S(138, 134, 70), gold]  # (the crown's greens: the plain palette greens went plastic in the sun)
    for i in range(4):
        sel = np.array([LEAVES[k][6] == i for k in range(len(LEAVES))])
        mk = (lid >= 0)
        hit = np.zeros(n, bool)
        hit[mk] = sel[lid[mk]]
        col[hit] = palette[i]
    is_leaf = lid >= 0
    amt[is_leaf] = 0.92
    solid[is_leaf] = 1.0
    in_vein = is_leaf & (vein < 0.002)
    col[in_vein] = S(126, 84, 44)
    amt[in_vein] = 0.9
    # the spiral: the groove ochre, its heart ember
    gr = m["groove"] < 0.004
    col[gr] = S(122, 78, 38)
    amt[gr] = 0.85
    solid[gr] = 1.0
    onr = (m["disc"] < 0.006) & ~gr
    col[onr] = S(226, 168, 88)
    amt[onr] = 0.62
    solid[onr] = 1.0
    em = m["ember"] < 0.006
    ember[em] = 1.0
    col[em] = S(40, 24, 18)
    amt[em] = 1.0
    # the head
    head = m["head"]
    mh = m["mh"]
    idx = np.where(mh)[0]

    def put(mask, c, a):
        i = idx[mask]
        col[i] = c
        amt[i] = a
        solid[i] = 1.0

    # the face: its darks are what read at the game camera: the sockets in a deep earth wash, the lids bare, the eye's and the mouth's lines dark; a little moss and rain on what faces the sky
    q_z = v[idx, 2]
    put(head["socket"] < 0.012, S(140, 90, 44), 0.55)
    put(head["lid"] < 0.006, S(206, 174, 120), 0.0)
    put(head["slit"] < 0.007, S(44, 28, 18), 1.0)
    put(head["mouth"] < 0.008, S(62, 34, 20), 1.0)
    put(head["nostril"] < 0.004, S(58, 36, 22), 0.9)
    put((head["bandcut"] < 0.005) & (q_z < TOP_Z - 0.03), S(92, 58, 30), 0.95)
    put(q_z > TOP_Z - 0.016, moss_c, 0.62)
    set_paint(ob, col, amt, ember=ember, moss=solid)


def totem_high():
    """The bake sources, in the same places as the low parts."""
    log = sdf.mesh(lambda P: log_field(P, True), (-0.72, -0.72, -0.44), (0.72, 0.74, 3.02), float(ARGS.get("voxel", 0.0042)), name="log_high", mat=SLOT, part="log")
    paint_log_high(log)
    # the wood's own surface: long grain, adze scoops on the plain parts, calm on the face
    def calm(p):
        y, z = p[:, 1], p[:, 2]
        face = _ss(1.9, 2.05, z) * _ss(0.15, 0.3, y) * (1.0 - _ss(2.72, 2.8, z))
        return 1.0 - 0.72 * face

    Vg = shapes.verts_of(log)
    me = log.data
    nor = np.empty(len(Vg) * 3, np.float32)
    me.vertex_normals.foreach_get("vector", nor)
    nor = nor.reshape(-1, 3).astype(np.float64)
    nz = Noise(5)
    P = Vg.astype(np.float32)
    # grain: noise stretched hard along z
    th = np.arctan2(P[:, 0], P[:, 1])
    rho = np.hypot(P[:, 0], P[:, 1])
    grain_p = np.stack([th * 5.5, rho * 8.0, P[:, 2] * 1.1], 1)
    g1 = nz.fbm(grain_p * np.array((3.0, 3.0, 1.0), np.float32), 3)
    fine_p = np.stack([th * 34.0, rho * 40.0, P[:, 2] * 3.0], 1)
    g2 = nz.fbm(fine_p, 2)
    k = calm(P)
    off = (0.0034 * g1 + 0.0012 * g2) * k
    # broad adze scoops, not on the face
    sc = sdf.scoops(P, 70, 0.075, seed=3, region=((-0.5, -0.5, 0.1), (0.5, 0.5, 2.9)), depth=0.0075)
    off = off - sc * k
    shapes.set_verts(log, Vg + nor * off[:, None])
    highs = [log]
    for i, b in enumerate(crown_blades(True)):
        blade_paint(b, i)
        highs.append(b)
    pm = plinth_mound(True)
    shapes.subdivide(pm, 3)
    shapes.displace(pm, [{"kind": "fbm", "freq": 12.0, "amp": 0.012, "octaves": 3}], seed=4)
    highs.append(pm)
    highs += high_stones(stone_parts(STONES, round_big=False))
    tb = bowl_parts(TOP_BOWL, 0.17, 0.11, "topbowl", seed=2, high=True)
    highs += tb
    highs += high_arm()
    g_parts, _ = gourd_parts((0.73, 0.0, 1.885), 0.1, "gourd", scale=0.92, seed=4, high=True)
    base_z = 1.885 - 0.1 - GOURD_H * 0.92
    gourd_high_detail(g_parts[0], base_z, 0.92)
    highs += g_parts
    off = offering_parts(True)
    highs += high_stones(off[:1])
    highs += off[1:]
    return highs


def high_arm():
    arm, lash = arm_parts(True)
    shapes.displace(arm, [{"kind": "fbm", "freq": 16.0, "amp": 0.003, "octaves": 2}, {"kind": "fbm", "freq": 70.0, "amp": 0.0009, "octaves": 2}], seed=2)
    return [arm, lash]


def high_stones(stones):
    """Hull rock to bake source: small rounding, planar facets kept, then fine grit: chiseled, not blobby."""
    out = []
    for s in stones:
        shapes.subdivide(s, 3)
        shapes.subsurf(s, 2)
        shapes.displace(s, [{"kind": "ridged", "freq": 7.0, "amp": 0.012, "octaves": 2}, {"kind": "voronoi", "freq": 24.0, "amp": 0.004}, {"kind": "fbm", "freq": 70.0, "amp": 0.0016, "octaves": 3}], seed=int(abs(hash(s.name)) % 1000) if False else 7)
        out.append(s)
    return out


# ---------------------------------------------------------------- the lantern post

POST_TOP = 2.3
POST_R = 0.118  # (a third over life: from the high camera a post is its width)


def post_r(z):
    z = np.asarray(z)
    return POST_R + 0.028 * (1.0 - _ss(-0.1, 0.5, z)) ** 2 - 0.012 * _ss(1.8, 2.3, z)


_CARVE = {}


def carving_mask():
    """The climbing vine from the GPT mask (art/inbox/props_16_post_carving): white is the cut. Two blurs: the crisp edge and a wider bevel."""
    if not _CARVE:
        a = img.load(os.path.join(INBOX, "props_16_post_carving", "post_carving.png"))[..., 0].astype(np.float32)
        _CARVE["a"] = a
        _CARVE["soft"] = img.blur(a, 6.0, wrap=False)
        # (wave 2: the vine stands proud in a sunk field. dome: the stem's rounded top, highest down its middle; halo: the field cut back round it, fading out into the post)
        _CARVE["dome"] = img.blur(a, 11.0, wrap=False)
        _CARVE["halo"] = img.blur(a, 26.0, wrap=False)
    return _CARVE["a"], _CARVE["soft"]


def carve_at(th, z, relief=False):
    """(cut 0..1, bevel 0..1) at angle round the post and height: the design on the two faces square to the arm, twice up, between the lashings."""
    a, soft = carving_mask()
    # the faces at +90 and -90 degrees; +90 reads upward mirrored, a second hand's work
    side = np.where(np.sin(th) >= 0, 1.0, -1.0)
    ang = np.abs((th - side * math.pi * 0.5 + math.pi) % (2 * math.pi) - math.pi)
    sgn = np.sign((th - side * math.pi * 0.5 + math.pi) % (2 * math.pi) - math.pi) * side
    u = 0.5 + sgn * ang * POST_R / 0.36
    z0 = 0.46
    v = ((z - z0) / 0.54) % 1.0
    on = (np.abs(u - 0.5) < 0.5) & (z > z0 + 0.02) & (z < z0 + 2 * 0.54 + 0.36)
    uvs = np.stack([np.clip(u, 0.0, 1.0), v], -1)
    # (image row 0 is the top)
    cut = bake.sample_tiled(a[::-1, :, None], uvs, (1.0, 1.0))[..., 0] * on
    bev = bake.sample_tiled(soft[::-1, :, None], uvs, (1.0, 1.0))[..., 0] * on
    if not relief:
        return cut, bev
    # (the field fades out toward the panel's sides instead of ending at the image's edge)
    edge = _ss(0.5, 0.36, np.abs(u - 0.5))
    dome = bake.sample_tiled(_CARVE["dome"][::-1, :, None], uvs, (1.0, 1.0))[..., 0] * on
    halo = bake.sample_tiled(_CARVE["halo"][::-1, :, None], uvs, (1.0, 1.0))[..., 0] * on * edge
    return cut, bev, dome, halo


def post_surface(th, z, detail=False):
    """Radius of the post at (angle, height). Big form: slightly oval, wandering, hewn into soft flats; detail: bark up the foot and at the top, grain, the cut."""
    rt = post_r(z)
    wander = 0.006 * np.sin(1.3 * z + 0.7) * np.cos(th - 0.8) + 0.005 * np.sin(2.1 * z + 2.0) * np.cos(th + 1.7)
    flats = 0.006 * np.abs(np.cos(th * 4.0 + 0.13)) ** 0.7
    r = rt * (1.0 + 0.03 * np.cos(2.0 * th + 1.0)) + wander - flats
    # the bud finial: neck, collar, leaf bud
    return r


def post_field(P, detail=False):
    """The post as a field, for polar_low (big forms). The finial's bud is cut with two planes."""
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    th = np.arctan2(x, y)
    rho = np.hypot(x, y)
    d = rho - post_surface(th, z)
    d = np.maximum(d, -0.38 - z)
    d = np.maximum(d, z - POST_TOP)
    bud = sdf.ellipsoid(P, np.array((0.0, 0.0, POST_TOP + 0.13), np.float32), np.array((0.1, 0.075, 0.19), np.float32))
    neck = np.maximum(rho - 0.065, np.maximum(POST_TOP - 0.03 - z, z - POST_TOP - 0.08))
    M = P.copy()
    M[:, 0] = np.abs(x)
    bud = np.maximum(bud, plane_d(M, (0.058, 0.0, POST_TOP + 0.2), (0.8, 0.0, 0.6)))
    bud = np.maximum(bud, plane_d(M, (0.0, 0.048, POST_TOP + 0.13), (0.0, 0.98, 0.2)))
    bud = np.maximum(bud, plane_d(M, (0.0, -0.048, POST_TOP + 0.13), (0.0, -0.98, 0.2)))
    # (wave 2b: the finial was a plain bud. Four seams cut down it from the tip, so it reads as a closed leaf bud, and a rounded collar
    # where it sits on the neck, a carved cap)
    for g in (np.abs(x), np.abs(y)):
        bud = np.maximum(bud, -np.maximum(g - 0.0045, -bud - 0.011))
    collar = np.maximum(rho - 0.094, np.abs(z - (POST_TOP + 0.005)) - 0.016)
    d = union(d, neck, 0.01)
    d = union(d, collar, 0.006)
    d = union(d, bud, 0.012)
    return d


def post_high():
    """The bake source: a dense polar grid, so the carving and the bark are vertex displacements, with colour on the same vertices."""
    voxel = float(ARGS.get("post-voxel", 0.0024))
    na = int(2 * math.pi * 0.14 / voxel)
    zs = np.arange(-0.38, POST_TOP + 0.34, voxel)
    thetas = np.linspace(-math.pi, math.pi, na, endpoint=False)
    T, Z = np.meshgrid(thetas, zs)
    nz = Noise(11)
    # rays per column for the finial; the shaft is the function itself
    shaft = post_surface(T, Z)
    top_mask = Z > POST_TOP - 0.05
    R = shaft.copy()
    if top_mask.any():
        rr = np.linspace(0.16, 0.001, 400)
        tt, zz = T[top_mask], Z[top_mask]
        Pq = np.stack([rr[None, :] * np.sin(tt)[:, None], rr[None, :] * np.cos(tt)[:, None], np.broadcast_to(zz[:, None], (len(zz), 400))], -1).reshape(-1, 3).astype(np.float32)
        dq = post_field(Pq).reshape(len(zz), 400)
        ins = dq < 0
        first = ins.argmax(1)
        R[top_mask] = np.where(ins.any(1), rr[first], 0.0015)
    Pp = np.stack([T.ravel() * 3.0, np.zeros(T.size), Z.ravel()], 1).astype(np.float32)
    grain_a = np.stack([np.sin(T.ravel()) * 9.0, np.cos(T.ravel()) * 9.0, Z.ravel() * 1.2], 1).astype(np.float32)
    grain_b = np.stack([np.sin(T.ravel()) * 36.0, np.cos(T.ravel()) * 36.0, Z.ravel() * 3.5], 1).astype(np.float32)
    g1 = nz.fbm(grain_a, 3).reshape(T.shape)
    g2 = nz.fbm(grain_b, 2).reshape(T.shape)
    bark = (1.0 - _ss(0.25, 0.62, Z)) + _ss(1.98, 2.12, Z) * (1.0 - _ss(2.24, 2.28, Z))
    cut, bev, dome, halo = carve_at(T.ravel(), Z.ravel(), relief=True)
    cut, bev, dome, halo = (c_.reshape(T.shape) for c_ in (cut, bev, dome, halo))
    shaft_only = 1.0 - _ss(POST_TOP - 0.02, POST_TOP + 0.01, Z)
    off = (0.0022 * g1 + 0.0008 * g2 + bark * (0.0075 * g1 + 0.0035 * g2)) * shaft_only
    # (wave 2: the vine was a soft recess full of cream paint, which read as painted on. Now it's raised relief: the field round it
    # is cut back 13 mm with a steep wall at the vine, the stem and leaves stand with rounded tops, the leaves' veins are cuts.
    # The chisel's facets: the field's floor is uneven.)
    vine = _ss(0.32, 0.62, cut)
    field = np.clip(halo * 2.8, 0.0, 1.0) * (1.0 - vine)
    chis = 0.0018 * np.sin(T * 41.0 + Z * 23.0) * np.sin(Z * 57.0 + T * 7.0)
    off = off + (-0.013 * field + chis * field + vine * (0.0012 + 0.0055 * np.clip(dome * 1.5, 0.0, 1.0))) * shaft_only
    # (the vine's own grain is finer: no bark on the carved face)
    off = off - 0.4 * vine * bark * (0.0075 * g1 + 0.0035 * g2) * shaft_only
    # cracks along the grain, clustered
    for a0, z1, z0, w, depth, ph in ((0.5, 2.3, 1.75, 0.005, 0.016, 0.4), (2.4, 0.72, 0.1, 0.007, 0.02, 1.3), (-1.3, 2.25, 1.92, 0.004, 0.012, 2.1), (-2.5, 0.65, 0.2, 0.005, 0.015, 3.0)):
        t = np.clip((z1 - Z) / (z1 - z0), 0.0, 1.0)
        on = (Z < z1) & (Z > z0)
        c = a0 + 0.09 * np.sin(Z * 3.3 + ph)
        dth = np.abs((T - c + math.pi) % (2 * math.pi) - math.pi) * POST_R
        off = off - on * depth * (1.0 - t * 0.6) * (1.0 - _ss(0.0, w * (1.0 - t) ** 0.7 + 0.0012, dth))
    R = np.maximum(R + off, 0.001)
    X, Y = R * np.sin(T), R * np.cos(T)
    verts = np.stack([X.ravel(), Y.ravel(), Z.ravel()], 1).astype(np.float32)
    nzz, nt = T.shape
    I, J = np.meshgrid(np.arange(nzz - 1), np.arange(nt), indexing="ij")
    a = I * nt + J
    b = I * nt + (J + 1) % nt
    c = (I + 1) * nt + (J + 1) % nt
    d = (I + 1) * nt + J
    # (T runs -pi..pi, x = r sin T: a, d, c, b faces outward)
    faces = np.stack([a.ravel(), d.ravel(), c.ravel(), b.ravel()], 1)
    me = bpy.data.meshes.new("post_high")
    me.vertices.add(len(verts))
    me.vertices.foreach_set("co", verts.ravel())
    me.loops.add(faces.size)
    me.loops.foreach_set("vertex_index", faces.ravel().astype(np.int32))
    me.polygons.add(len(faces))
    me.polygons.foreach_set("loop_start", (np.arange(len(faces)) * 4).astype(np.int32))
    me.update(calc_edges=True)
    me.validate()
    me.shade_smooth()
    ob = bpy.data.objects.new("post_high", me)
    bpy.context.scene.collection.objects.link(ob)
    ob["part"] = "post"
    shapes.set_material(ob, SLOT)
    # paint: the sunk field keeps the carver's old clay-red, worn and flaking; the proud vine is bare wood rubbed pale
    v_r, f_r = vine.ravel(), field.ravel()
    col = np.where(v_r[:, None] > 0.5, S(206, 168, 116)[None, :], S(128, 62, 38)[None, :]).astype(np.float32)
    amt = np.clip(np.maximum(f_r * 0.85, v_r * 0.6), 0.0, 1.0)
    set_paint(ob, col, amt)
    return ob


LSTONES = [(0.22, 0.08, 0.36, 0.3, 0.3, 41, "lst0"), (-0.19, 0.19, 0.32, 0.34, 0.27, 42, "lst1"), (0.03, -0.25, 0.38, 0.3, 0.3, 43, "lst2"), (-0.26, -0.13, 0.28, 0.26, 0.22, 44, "lst3"), (0.3, -0.19, 0.22, 0.22, 0.16, 45, "lst4")]
L_HANG = (0.0, 0.64, 2.0)
L_LEN = 0.12
L_GOURD = 1.26
# the rope bindings on the post: (height, wraps)
LASHES = ((2.2, 4, "llash_top"), (1.36, 4, "llash1"), (0.4, 5, "llash_low"))
LR = 0.0085  # the rope's radius (it was 13 mm: from the camera a collar of hawser)


def lantern_arm(high):
    """A natural curved branch through the post's lashing, its end carved to a leaf; a brace below it; the rope bindings (collars in the game mesh, real rope in the bake); the loop it hangs from."""
    seg = 24 if high else 7
    path = [(0.012, -0.16, 1.975), (0.0, 0.05, 2.01), (-0.008, 0.26, 2.075), (0.006, 0.5, 2.09), (0.0, 0.72, 2.06), (0.0, 0.88, 2.02)]
    sec = shapes.circle_section(0.062, seg, 0.1, 7)
    arm = shapes.sweep(sec, path, scale=lambda t: 1.0 - 0.42 * t ** 1.2, name="larm", mat=SLOT, part="larm", path_subdiv=8 if high else 1)
    brace = shapes.sweep(shapes.circle_section(0.036, seg, 0.12, 9), [(0.0, 0.0, 1.32), (0.0, 0.17, 1.62), (0.0, 0.37, 2.07)], scale=lambda t: 1.0 - 0.25 * t, name="lbrace", mat=SLOT, part="lbrace", path_subdiv=6 if high else 1)
    out = [arm, brace]
    for z, wraps, nm in LASHES:
        r0 = float(post_r(z)) + 0.002  # (wave 2: from 0.004, tighter)
        if high:
            out.append(shapes.rope_lashing((0.0, 0.0, z), (0, 0, 1), r0, wraps, LR, seed=wraps + 3, name=nm, mat=SLOT, part=nm, steps=36, sides=10, tails=0.0))
        else:
            out.append(shapes.rope_collar((0.0, 0.0, z), (0, 0, 1), r0, wraps, LR, seed=wraps + 3, name=nm, mat=SLOT, part=nm, seg=10))
    # the X over the crossing of branch and post: two bands hugging the post, tilted opposite ways. Three strands in the bake, one flat band in the game mesh
    for k, sign in enumerate((1.0, -1.0)):
        out += x_band(k, sign, high)
    # the hanging binding on the branch
    hc = (0.0, L_HANG[1], L_HANG[2] + 0.075)
    if high:
        out.append(shapes.rope_lashing(hc, (0, 1, -0.12), 0.036, 4, LR, seed=4, name="llash2", mat=SLOT, part="llash2", steps=24, sides=8, tails=0.0))
    else:
        out.append(shapes.rope_collar(hc, (0, 1, -0.12), 0.036, 4, LR, seed=4, name="llash2", mat=SLOT, part="llash2", seg=8))
    return out


def x_band(k, sign, high):
    r0 = float(post_r(2.0)) + 0.006
    n = 96 if high else 24
    res = []

    def path(dz):
        pts = []
        for j in range(n):
            a = 2 * math.pi * j / n
            # (wave 2: the old rings crossed on the arm, where the arm hides the crossing, and swelled over it: from the side, two loose
            # hoops.) Now the two turns cross on the post's two sides, where the camera sees them, and pass above and below the arm:
            # one goes over it in front and under it behind, its twin the other way. Each hugs the post's own surface, a little sunk.
            z = 2.025 + dz + sign * 0.112 * math.cos(a)
            r = float(post_surface(np.array(a), np.array(z))) + LR * 0.55
            pts.append((r * math.sin(a), r * math.cos(a), z))
        return pts

    nm = f"llash_x{k}"
    if high:
        for q, dz in enumerate((-LR * 2.0, 0.0, LR * 2.0)):
            res.append(shapes.sweep(shapes.circle_section(LR, 8, 0.05, q), path(dz), closed_path=True, name=nm + str(q), mat=SLOT, part=nm, cap_start=False, cap_end=False))
    else:
        o = shapes.sweep([(0.012, -LR * 3.0), (0.012, LR * 3.0), (-0.012, LR * 3.0), (-0.012, -LR * 3.0)], path(0.0), closed_path=True, name=nm, mat=SLOT, part=nm, cap_start=False, cap_end=False, up=(0, 0, 1))
        pa_common.seam_ring(o, n, 4)
        res.append(o)
    return res


def lantern_low(tris=620):
    zs = [-0.38, -0.05, 0.12, 0.3, 0.5, 0.8, 1.1, 1.4, 1.7, 1.95, 2.15, 2.3, 2.33, 2.37, 2.42, 2.47, 2.52, 2.57]
    post = polar_low(lambda P: post_field(P, False), zs, np.radians(np.arange(-180.0, 180.0, 36.0)), 0.3, "post")
    parts = [post] + lantern_arm(False) + stone_parts(LSTONES)
    g_parts, glow = gourd_parts(L_HANG, L_LEN, "lgourd", scale=L_GOURD, seed=9)
    parts += g_parts
    return parts, glow


def lantern_high():
    post = post_high()
    highs = [post]
    for o in lantern_arm(True):
        if o["part"] in ("larm", "lbrace"):
            shapes.displace(o, [{"kind": "fbm", "freq": 18.0, "amp": 0.003, "octaves": 2}, {"kind": "fbm", "freq": 90.0, "amp": 0.0007, "octaves": 2}], seed=3)
        highs.append(o)
    highs += high_stones(stone_parts(LSTONES, round_big=False))
    g_parts, _ = gourd_parts(L_HANG, L_LEN, "lgourd", scale=L_GOURD, seed=9, high=True)
    gourd_high_detail(g_parts[0], L_HANG[2] - L_LEN - GOURD_H * L_GOURD, L_GOURD)
    highs += g_parts
    return highs


def lantern_plan():
    parts = [{"name": "post", "center": [0, 0, 1.08], "size": [0.26, 0.26, 2.95], "attach": "ground", "material": SLOT, "tol": 0.3, "allow_primitive": True},
             {"name": "larm", "center": [0, 0.36, 2.03], "size": [0.12, 1.06, 0.2], "attach": "post", "tol": 0.4},
             {"name": "lbrace", "center": [0, 0.18, 1.7], "size": [0.07, 0.42, 0.78], "attach": "post", "tol": 0.3},
             {"name": "llash2", "center": [0, 0.64, 2.075], "size": [0.12, 0.1, 0.12], "attach": "larm", "tol": 0.8},
             {"name": "lgourd", "center": [0, 0.64, 1.62], "size": [0.33, 0.33, 0.54], "attach": "lgourd_cap", "tol": 0.3},
             {"name": "lgourd_cap", "center": [0, 0.64, 1.84], "size": [0.17, 0.17, 0.11], "attach": "lgourd_rope", "tol": 0.6},
             {"name": "llash_x0", "center": [0, 0, 2.015], "size": [0.3, 0.3, 0.25], "attach": "post", "tol": 0.6}, {"name": "llash_x1", "center": [0, 0, 2.015], "size": [0.3, 0.3, 0.25], "attach": "post", "tol": 0.6},
             {"name": "lgourd_rope", "center": [0, 0.64, 1.94], "size": [0.03, 0.03, 0.14], "attach": "larm", "tol": 1.0},
             {"name": "lgourd_cord", "center": [0, 0.64, 1.27], "size": [0.02, 0.02, 0.15], "attach": "lgourd", "tol": 1.0},
             {"name": "lgourd_bead", "center": [0, 0.64, 1.27], "size": [0.06, 0.06, 0.06], "attach": "lgourd_cord", "tol": 0.6},
             {"name": "lgourd_tassel", "center": [0, 0.64, 1.14], "size": [0.08, 0.08, 0.16], "attach": "lgourd_cord", "tol": 0.8}]
    for z, wraps, nm in LASHES:
        parts.append({"name": nm, "center": [0, 0, z], "size": [0.3, 0.3, 0.13], "attach": "post", "tol": 0.6, "repeat": "lashes"})
    for st in LSTONES:
        parts.append({"name": st[6], "center": [st[0], st[1], st[4] * 0.3], "size": [st[2], st[3], st[4]], "attach": "ground", "tol": 0.8, "repeat": "lstones"})
    return {"asset": "lantern_post", "kind": "lantern_post", "budget_tris": [800, 2800], "ground": {"sink_min": 0.01, "sink_max": 0.5}, "parts": parts}


# ---------------------------------------------------------------- the page

def kind_of(name):
    if name in ("log",):
        return KIND_LOG
    if name in ("post",):
        return KIND_POST
    if name.startswith(("blade", "arm", "larm", "lleaf", "lbrace")) and "lash" not in name:
        return KIND_MET
    if name.startswith(("st", "offer", "lst", "plinth")):
        return KIND_STONE
    if name.endswith("_ember"):
        return KIND_EMBER
    if name.startswith(("topbowl", "obowl")):
        return KIND_CLAY
    if name in ("gourd", "lgourd"):
        return KIND_GOURD
    if "bead" in name:
        return KIND_MET
    return KIND_ROPE


def tag(ob, pid, kind):
    me = ob.data
    if not me.uv_layers:
        me.uv_layers.new(name="met")
    me.uv_layers[0].name = "met"
    n = len(me.loops)
    vi = np.empty(n, np.int32)
    me.loops.foreach_get("vertex_index", vi)
    co = shapes.verts_of(ob)
    compat.set_uv_data(ob, np.stack([co[vi, 2], np.full(n, pid * 10 + kind, np.float64)], 1), "zp")
    compat.set_uv_data(ob, co[vi, :2], "xy")
    at = me.attributes.new("asset_id", "INT", "FACE")
    at.data.foreach_set("value", np.full(len(me.polygons), pid, np.int32))


def translate(ob, x):
    v = shapes.verts_of(ob)
    v[:, 0] += x
    shapes.set_verts(ob, v)


def sw(path, size, tile_m, rough=(0.85, -0.08, 0.04), fallback=None):
    import asset_textures as tex
    p = path if os.path.exists(path) else fallback
    src = img.load(p)[..., :3]
    return tex.process_swatch(src, tile_m, size, 0.8, rough)


def paint_page(low, maps, maps_dir, offsets):
    import asset_textures as tex
    size = PAGE
    met = bake.uv_coords(low, "met", size)
    zp = bake.uv_coords(low, "zp", size)
    xy = bake.uv_coords(low, "xy", size)
    z, pk = zp[..., 0], np.round(zp[..., 1]).astype(np.int32)
    pid, kind = pk // 10, pk % 10
    x = xy[..., 0] - np.where(pid == 0, offsets["totem"], offsets["lantern"])
    y = xy[..., 1]
    curv = maps["curvature"]["array"]
    wear, cavity = bake.masks_from_curvature(curv)
    ao = maps["ao"]["array"][..., 0]
    nobj = maps["nobj"] * 2.0 - 1.0
    up = nobj[..., 2]
    paint = maps["paint"][..., :3]
    pm = maps["pmask"]
    p_amt, p_glow, p_solid = pm[..., 0], pm[..., 1], pm[..., 2]
    # swatches
    wood, _, _, wood_h, _ = sw(os.path.join(INBOX, "props_06_wood_swatch", "wood_oak.png"), 1024, 0.8, fallback=os.path.join(lib.TEXTURES, "village", "village_timber.png"))
    rock, _, _, rock_h, _ = sw(os.path.join(lib.TEXTURES, "vegetation", "rock_surface.png"), 1024, 1.2)
    clay, _, _, clay_h, _ = sw(os.path.join(INBOX, "foundation_swatch_test", "fired_clay.png"), 1024, 0.8, (0.75, -0.06, 0.03))
    # (wave 2: the dried, mottled gourd skin, props_r2_gourd_dried; the old swatch was clean orange)
    gourd_src = os.path.join(INBOX, "props_r2_gourd_dried", "gourd_dried.png")
    dried = os.path.exists(gourd_src)
    gourd, _, _, gourd_h, _ = sw(gourd_src if dried else os.path.join(INBOX, "props_11_gourd_swatch", "gourd_skin.png"), 1024, 0.4, fallback=os.path.join(lib.TEXTURES, "village", "village_wood_carved.png"))
    print("gourd swatch:", "dried" if dried else "old")
    weave, _, _, _, _ = sw(os.path.join(INBOX, "props_07_weave_swatch", "weave_wicker.png"), 1024, 0.4, fallback=os.path.join(lib.TEXTURES, "village", "village_wattle.png"))
    moss_tex = img.load(os.path.join(lib.TEXTURES, "vegetation", "moss_surface.png"))[..., :3]
    H, W = z.shape
    lin = np.zeros((H, W, 3), np.float32)
    rough = np.full((H, W), 0.86, np.float32)
    th = np.arctan2(x, y)
    # ---- wood round a log: grain up the height, undistorted around
    n_t = 3
    cyl = np.stack([(th / (2 * math.pi) * n_t) % 1.0, z / 0.8], -1)
    wood_cyl = bake.sample_tiled(wood, cyl, (1.0, 1.0))[..., :3]
    wood_h_cyl = bake.sample_tiled(wood_h[..., None], cyl, (1.0, 1.0))[..., 0]
    u_met, v_met = met[..., 0], met[..., 1]
    wood_met = bake.sample_tiled(wood, np.stack([u_met, v_met], -1), 0.8)[..., :3]
    wood_h_met = bake.sample_tiled(wood_h[..., None], np.stack([u_met, v_met], -1), 0.8)[..., 0]
    m_cyl = (kind == KIND_LOG) | (kind == KIND_POST)
    m_met = kind == KIND_MET
    grain_h = np.where(m_cyl, wood_h_cyl, wood_h_met)
    lin[m_cyl] = img.to_lin(wood_cyl[m_cyl])
    lin[m_met] = img.to_lin(wood_met[m_met])
    m_wood = m_cyl | m_met
    # warm honey wood, the concept's, on the totem; dark old timber on the lantern post. The swatch only gives the grain, at half strength: it fought the carving. Sun-bleached on what faces the sky.
    silver = _ss(-0.15, 0.75, up)[..., None]
    y_n = img.luma(lin)[..., None]
    y_n = y_n / max(float(np.mean(y_n[m_wood])), 1e-3)
    gold_w, dark_w = S(188, 130, 72), S(178, 146, 110)  # (wave 2: the post from 110, 72, 44, then 126, 88, 56, then 142, 108, 80: still the darkest wood in the village. Wave 2b: a weathered honey-grey, with the plaza posts and benches)
    tone = np.where((pid[..., None] == 0), gold_w, dark_w)
    lin = np.where(m_wood[..., None], tone * (0.46 + 0.54 * y_n) * (0.96 + 0.2 * silver), lin)
    # ---- paint, only in the recesses: the carver's colour, worn off the proud surfaces
    keep = np.clip(p_amt * (0.55 + 1.5 * cavity - 1.3 * wear + (grain_h - 0.5) * 0.9), 0.0, 1.0)
    keep = keep * (m_wood | (kind == KIND_GOURD))
    keep = np.where(p_solid > 0.5, p_amt * (1.0 - 0.45 * np.clip(wear, 0.0, 1.0)), keep)
    keep = np.where(kind == KIND_MET, np.where(p_solid > 0.5, keep * np.clip(0.72 + (grain_h - 0.5) * 2.6, 0.2, 1.0), 0.0), keep)  # (the crown's leaves: painted whole, worn at the edges)
    # (wave 2: the post's sunk field keeps old clay-red paint, flaked by the grain and gone where hands and weather rub; the proud vine is bare wood, a little bleached)
    keep = np.where(kind == KIND_POST, np.clip(p_amt * np.clip(0.62 + (grain_h - 0.5) * 2.4 - 0.9 * np.clip(wear, 0.0, 1.0), 0.0, 1.0) * (0.75 + 0.35 * np.clip(ao, 0.0, 1.0)), 0.0, 1.0), keep)
    k_paint = keep[..., None] * 0.94
    lin = np.where(m_wood[..., None], lin * (1 - k_paint) + np.clip(paint, 0, 1) * k_paint, lin)
    # ---- dirt and depth: cracks and undercuts dark, edges pale where hands and weather rub
    pale = S(226, 188, 128)
    k = np.clip(wear * 0.42 * (0.5 + grain_h) * (1.0 - 0.85 * p_solid) * np.where(kind == KIND_POST, 0.7, 1.0), 0.0, 0.6)[..., None]
    lin = np.where(m_wood[..., None], lin * (1 - k) + pale * k, lin)
    grime = np.clip(cavity * 0.6 * (1.0 - np.where(p_solid > 0.5, 0.95, keep * 0.88)), 0.0, 0.7)[..., None]
    lin = np.where(m_wood[..., None], lin * (1 - grime) + S(66, 42, 24) * grime, lin)
    # rain stains running down from the band and the brow
    streak = bake.sample_tiled(img.luma(wood)[..., None], np.stack([cyl[..., 0], z / 3.5], -1), (1.0, 1.0))[..., 0]
    streak = np.clip((streak - float(np.median(streak))) * 6.0, 0.0, 1.0)
    fall = np.clip(1.0 - up * 3.0, 0.0, 1.0)
    st = streak * fall * m_cyl
    lin = lin * (1 - st[..., None] * 0.18) + S(52, 44, 36) * (st[..., None] * 0.18)
    # ---- stone
    m_st = kind == KIND_STONE
    if m_st.any():
        # triplanar-free: the swatch through x-z and y-z by the normal's side
        a = np.where(np.abs(nobj[..., 0]) > np.abs(nobj[..., 1]), y, x)
        st_uv = np.stack([a, z + (x * 0.3)], -1)
        top_uv = np.stack([x, y], -1)
        top = up > 0.65
        st_uv = np.where(top[..., None], top_uv, st_uv)
        c = bake.sample_tiled(rock, st_uv, 1.2)[..., :3]
        c_l = img.to_lin(c)
        c_y = img.luma(c_l)[..., None]
        c_m = float(np.mean(c_y[m_st]))
        # (warm: the sky light is blue and takes it toward grey: a neutral stone reads slate)
        lin[m_st] = (S(198, 160, 112) * (0.55 + 0.45 * c_y / max(c_m, 1e-3)))[m_st]
        rock_n = bake.sample_tiled(rock_h[..., None], st_uv, 1.2)[..., 0]
        # moss on what faces up, in the hollows between stones
        mc = img.to_lin(bake.sample_tiled(moss_tex, st_uv, 0.7)[..., :3])
        # (moss in patches on the tops, its colour pulled to the palette: the swatch alone went slate blue under the sky light)
        mk = np.clip((_ss(0.6, 0.98, up) * 0.95 + cavity * 0.12) * np.clip((rock_n - 0.5) * 5.0, 0.0, 1.0), 0.0, 1.0)
        mc = mc * 0.3 + S(122, 124, 50) * (0.6 + 0.8 * img.luma(mc)[..., None])
        lin = np.where(m_st[..., None], lin * (1 - mk[..., None] * 0.85) + mc * (mk[..., None] * 0.85), lin)
        lich = np.clip((rock_n - 0.56) * 9.0, 0.0, 1.0) * _ss(0.05, 0.6, up) * (1.0 - mk)
        lin = np.where(m_st[..., None], lin * (1 - lich[..., None] * 0.55) + S(196, 156, 66) * (lich[..., None] * 0.55), lin)
        g2 = np.clip(cavity * 0.45, 0.0, 0.6)[..., None]
        lin = np.where(m_st[..., None], lin * (1 - g2) + S(30, 26, 22) * g2, lin)
        rough[m_st] = 0.92
    # ---- clay bowls
    m_cl = kind == KIND_CLAY
    if m_cl.any():
        c = img.to_lin(bake.sample_tiled(clay, np.stack([u_met, v_met], -1), 0.8)[..., :3]) * np.array((1.0, 0.86, 0.68), np.float32)
        lin[m_cl] = c[m_cl]
        wr = np.clip(wear * 0.6, 0.0, 0.8)[..., None]
        lin = np.where(m_cl[..., None], lin * (1 - wr) + S(204, 164, 124) * wr, lin)
        # soot inside the bowl
        lin = np.where(m_cl[..., None], lin * (0.45 + 0.55 * np.clip(ao * 1.2, 0, 1))[..., None], lin)
        rough[m_cl] = 0.8
    # ---- ember beds
    m_e = kind == KIND_EMBER
    glow = np.zeros_like(z)
    if m_e.any():
        n = bake.sample_tiled(img.luma(clay)[..., None], np.stack([u_met, v_met], -1) * 3.0, 0.8)[..., 0]
        crack = np.clip((n - float(np.median(n[m_e]))) * 7.0 + 0.5, 0.0, 1.0)
        lin = np.where(m_e[..., None], S(26, 20, 18) * (1.0 - crack[..., None]) + S(120, 42, 14) * crack[..., None], lin)
        glow = np.where(m_e, 0.32 + 0.68 * crack, glow)
        rough[m_e] = 1.0
    # ---- rope
    m_r = kind == KIND_ROPE
    if m_r.any():
        c = img.to_lin(bake.sample_tiled(weave, np.stack([u_met, v_met], -1) * 2.5, 0.4)[..., :3]) * np.array((1.02, 0.94, 0.78), np.float32)
        c_y = img.luma(c)[..., None]
        lin[m_r] = (S(194, 148, 88) * (0.5 + 1.1 * c_y))[m_r]
        rough[m_r] = 0.92
    # ---- the gourd: oiled skin, the windows dark parchment by day, the skin worn pale on its shoulders
    m_g = kind == KIND_GOURD
    if m_g.any():
        gc = img.to_lin(bake.sample_tiled(gourd, np.stack([u_met, v_met], -1), 0.4)[..., :3])
        if dried:
            # (the swatch's own mottling, its value range widened a little and warmed toward the world's straw: a dull, greyed tan, never orange)
            gy = img.luma(gc)[..., None]
            gm = max(float(gy.mean()), 1e-3)
            # (first try: the swatch's contrast widened read as camouflage, grey-white blotches on near-black: now a warm tan with the mottling held in a narrow band)
            # (second try, 0.62 + 0.38: a smooth plain shell. The mottling has to read from the path)
            gc = (gc / gm) ** 0.5 * 0.25 * gm + S(160, 128, 90) * (0.42 + 0.58 * np.clip(gy / gm, 0.3, 1.5) ** 1.5) * 0.75  # (fourth try: 156, 122, 82 was peach-orange in the sun, 150, 128, 100 grey-blue under the sky)
        else:
            gc = gc * 0.25 + S(160, 128, 88) * (0.55 + 0.45 * img.luma(gc)[..., None] / max(float(img.luma(gc).mean()), 1e-3)) * 0.75
        wind = p_amt[..., None]
        gcw = gc * (1 - wind * 0.95) + np.clip(paint, 0, 1) * (wind * 0.95)
        wr = np.clip(wear * 0.25, 0.0, 0.35)[..., None]  # (wave 2: from 0.5, 0.7: pale blotches)
        gcw = gcw * (1 - wr) + S(200, 170, 120) * wr
        gcw = gcw * (1.0 - np.clip(cavity * 0.6, 0, 0.7))[..., None]
        lin = np.where(m_g[..., None], gcw, lin)
        rough[m_g] = 0.72 + 0.18 * p_amt[m_g]  # (wave 2: dry, not oiled: from 0.55)
    # the spiral's heart on the log, the windows: glow from the high poly's mask
    glow = np.maximum(glow, np.where(m_cyl | m_g, p_glow, 0.0))
    # the ember in the log's heart
    # ---- foot: earth splash at the ground
    foot = np.clip(1.0 - np.maximum(z, 0.0) / 0.32, 0.0, 1.0) ** 1.5 * np.clip(0.55 + (grain_h - 0.45) * 1.4, 0.0, 1.0)
    foot = foot * (m_wood | m_st)
    lin = lin * (1 - foot[..., None] * 0.6) + S(70, 56, 42) * (foot[..., None] * 0.6)
    # ---- roughness
    r_w = 0.86 + (grain_h - 0.5) * 0.2 - keep * 0.18
    rough = np.where(m_wood, np.clip(r_w, 0.4, 1.0), rough)
    albedo = img.to_srgb(np.clip(lin, 0, 1))
    print("albedo range:", tex.albedo_range(albedo))
    alb_path = os.path.join(maps_dir, SLOT + ".png")
    img.save(alb_path, albedo)
    orm_path = os.path.join(maps_dir, SLOT + "_orm.png")
    n2, a2, r2 = clean_page(maps["normal"]["array"][..., :3], np.clip(np.where(kind == KIND_ROPE, 0.45 + 0.55 * ao, (ao * 0.8 + 0.2) + (1.0 - ao) * keep * 0.35), 0, 1), rough)
    bake.pack_orm(a2, r2, np.clip(glow, 0, 1), orm_path)
    n_path = os.path.join(maps_dir, SLOT + "_n.png")
    img.save(n_path, n2)
    return alb_path, n_path, orm_path


def clean_page(n_rgb, ao, rough, glow=None):
    """Outside the islands (past the bake's margin) a normal bake is black and AO is 0: the mips would bleed them into every island's edge, which reads as dark seams and dull pieces from far away. Flat normal, open AO, mid roughness there."""
    outside = n_rgb.sum(-1) < 0.02
    n2 = n_rgb.copy()
    n2[outside] = (0.5, 0.5, 1.0)
    a2 = ao.copy()
    a2[outside] = 1.0
    r2 = rough.copy()
    r2[outside] = 0.85
    return n2, a2, r2


DENSITY = (("log", 1.45), ("lgourd_cap", 1.4), ("lgourd", 2.4), ("post", 1.7), ("larm", 1.4), ("lbrace", 1.3), ("llash", 0.9), ("gourd", 1.2), ("blade", 0.85), ("st", 0.28), ("lst", 0.5), ("plinth", 0.16), ("offer", 0.6), ("obowl", 0.8), ("topbowl", 0.8))


def weigh_density(low, part_names, margin):
    """The unwrap gives every face the same density. A lantern stands in the village eight times, close to the paths, and its gourd is its face; a stone is a stone: scale the islands per part, then pack (the packer keeps their relative sizes). Prints the px/m per part."""
    me = low.data
    uvs = compat.active_uv_data(low)[0].copy()
    ids = np.empty(len(me.polygons), np.int32)
    me.attributes["part_id"].data.foreach_get("value", ids)
    start = np.empty(len(me.polygons), np.int32)
    total = np.empty(len(me.polygons), np.int32)
    me.polygons.foreach_get("loop_start", start)
    me.polygons.foreach_get("loop_total", total)

    def factor(name):
        for pre, f in DENSITY:
            if name.startswith(pre):
                return f
        return 1.0

    for s, t, k in zip(start, total, ids):
        uvs[s:s + t] *= factor(part_names[k])
    compat.set_uv_data(low, uvs, "UVMap")
    compat.select_only(low)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="FACE")
    bpy.ops.mesh.select_all(action="SELECT")
    compat.uv_select_all(low)
    bpy.ops.uv.pack_islands(rotate=True, margin_method="FRACTION", margin=margin, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")
    res = uv.stats(low, PAGE)
    # px/m per kind of part
    uvs = compat.active_uv_data(low)[0]
    co = shapes.verts_of(low)
    vi = np.empty(len(me.loops), np.int32)
    me.loops.foreach_get("vertex_index", vi)
    a3, au = {}, {}
    for s, k in zip(start, ids):
        p = co[vi[s:s + 3]]
        q = uvs[s:s + 3]
        nm = part_names[k].rstrip("0123456789")
        a3[nm] = a3.get(nm, 0.0) + 0.5 * float(np.linalg.norm(np.cross(p[1] - p[0], p[2] - p[0])))
        au[nm] = au.get(nm, 0.0) + 0.5 * abs(float((q[1][0] - q[0][0]) * (q[2][1] - q[0][1]) - (q[1][1] - q[0][1]) * (q[2][0] - q[0][0])))
    print("px/m per part:", {k: round(math.sqrt(au[k] / max(a3[k], 1e-9)) * PAGE) for k in sorted(a3)})
    return res


def remove_hidden(low, part_names):
    """Faces nobody can see waste the atlas: what's buried in the ground, the trunk's top inside the head, the backs of the discs inside the log. The report has run on the closed parts already."""
    bm = bmesh.new()
    bm.from_mesh(low.data)
    la = bm.faces.layers.int.get("part_id")
    kill = []
    for f in bm.faces:
        zs = [v.co.z for v in f.verts]
        if max(zs) < -0.05:
            kill.append(f)
    n = len(kill)
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    bm.to_mesh(low.data)
    bm.free()
    low.data.update()
    return n


def main():
    t0 = time.time()
    os.makedirs(OUT, exist_ok=True)
    # (wave 2: the prayer totem lives on its own page now (pa_totem.py); the lantern gets this whole page unless --with-totem)
    with_totem = "with-totem" in ARGS
    only = ARGS.get("only", "totem,lantern" if with_totem else "lantern").split(",")
    results = {"reports": {}}
    if "fast" in ARGS:
        for a in only:
            lib.reset()
            if a == "totem":
                parts, glow = totem_low()
                plan = totem_plan()
                c = os.path.join(INBOX, "props_01_totem_turn", "totem_turn.png")
            else:
                parts, glow = lantern_low()
                plan = lantern_plan()
                c = os.path.join(INBOX, "props_03_lantern_turn", "lantern_turn.png")
            rep = report.check(parts, plan, out=os.path.join(OUT, f"{a}_report.json"))
            rig.critique_sheet(parts, os.path.join(OUT, f"{a}_fast.png"), a.upper() + ", FAST", c if os.path.exists(c) else None, report=rep, rubric=rig.RUBRICS["prop"], fast=True)
            print(a, "tris", sum(shapes.tri_count(o) for o in parts))
            if "head-view" in ARGS and a == "totem":
                lib.reset()
                h = sdf.mesh(lambda P: head_fields(to_head(warp(P)), fine=True)[0], (-0.62, -0.72, 1.72), (0.62, 0.72, 3.1), 0.005, name="head", mat=SLOT, part="head")
                for az, el, tag_ in ((0, 0, "front"), (0, 35, "game"), (40, 28, "q"), (90, 0, "side")):
                    rig.render_view([h], os.path.join(OUT, f"head_{tag_}.png"), az=az, el=el, res=900, samples=16)
                print("head views done")
                continue
            if "high-view" in ARGS:
                lib.reset()
                highs = totem_high() if a == "totem" else lantern_high()
                print("high tris", sum(shapes.tri_count(o) for o in highs))
                for az, tag_ in ((0, "front"), (35, "q"), (90, "side"), (200, "back")):
                    rig.render_view(highs, os.path.join(OUT, f"{a}_high_{tag_}.png"), az=az, el=24, res=1000, samples=16)
        print(f"fast {time.time() - t0:.0f} s")
        return
    # reports
    for a in only:
        lib.reset()
        parts, glow = totem_low() if a == "totem" else lantern_low()
        rep = report.check(parts, totem_plan() if a == "totem" else lantern_plan(), out=os.path.join(OUT, f"{a}_report.json"))
        results["reports"][a] = {"pass": rep["pass"], "failed": rep["failed"], "tris": sum(shapes.tri_count(o) for o in parts)}
    lib.reset()
    offsets = {"totem": 0.0, "lantern": 7.0}
    lows, highs = [], []
    t_parts, t_glow = totem_low() if with_totem else ([], None)
    l_parts, l_glow = lantern_low()
    sway_names = ("gourd", "lgourd")
    for o in t_parts:
        tag(o, 0, kind_of(o.get("part", o.name)))
    for o in l_parts:
        tag(o, 1, kind_of(o.get("part", o.name)))
        translate(o, offsets["lantern"])
    # the hanging parts sway with the wind: alpha in the kit's vertex colour
    for o in t_parts + l_parts:
        me = o.data
        ca = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
        fill = np.ones(len(me.vertices) * 4, np.float32)
        nm = o.get("part", o.name)
        fill[3::4] = 0.6 if nm.startswith(sway_names) else 0.0
        ca.data.foreach_set("color", fill)
    lows = t_parts + l_parts
    part_names = []
    for o in lows:
        part_names.append(o.get("part", o.name))
        at = o.data.attributes.new("part_id", "INT", "FACE")
        at.data.foreach_set("value", np.full(len(o.data.polygons), len(part_names) - 1, np.int32))
    low = shapes.join(lows, "page")
    shapes.triangulate(low)
    print("hidden faces removed:", remove_hidden(low, part_names))
    shapes.smooth_shade(low, 50.0)
    # the atlas gets its own layer: "met", "zp" and "xy" stay as they are for the paint
    lay = low.data.uv_layers.new(name="UVMap")
    low.data.uv_layers.active = lay
    lay.active_render = True
    # seams: hard edges and the closed-piece rule; the rope rings get theirs from the rule too
    st = uv.unwrap(low, seams=False, margin=0.004 * 2048 / PAGE, pack=False)
    print("page uv, shapes:", st)
    st = weigh_density(low, part_names, margin=0.004 * 2048 / PAGE)
    print("page uv:", st)
    print(f"low {shapes.tri_count(low)} tris; {time.time() - t0:.0f} s")
    highs = totem_high() if with_totem else []
    hl = lantern_high()
    for o in hl:
        translate(o, offsets["lantern"])
    highs += hl
    print(f"high {sum(shapes.tri_count(h) for h in highs)} tris; {time.time() - t0:.0f} s")
    # (one source object: selected-to-active casts per object, 30 of them cost minutes. Parts without paint carry none.)
    for h in highs:
        if "paint" not in h.data.color_attributes:
            set_paint(h, np.zeros((len(h.data.vertices), 3), np.float32), np.zeros(len(h.data.vertices), np.float32))
    highs = [shapes.join(highs, "all_high")]
    maps_dir = os.path.join(OUT, "maps")
    os.makedirs(maps_dir, exist_ok=True)
    sc = bpy.context.scene
    sc.world = sc.world or bpy.data.worlds.new("_w")
    sc.world.light_settings.distance = 0.9
    ext, ray = 0.03, 0.11
    maps = bake.bake_maps(low, highs, PAGE, ("normal", "ao", "curvature"), maps_dir, "page", ao_samples=AO_SAMPLES, extrusion=ext, ray=ray, margin=8)
    maps["nobj"] = bake.bake_one(low, highs, "NORMAL", PAGE, 1, ext, ray, 8, normal_space="OBJECT")[..., :3]
    for attr in ("paint", "pmask"):
        em = bake.emit_attribute_material(attr)
        maps[attr] = bake.bake_one(low, highs, "EMIT", PAGE, 1, ext, ray, 8, high_materials=em)
        bpy.data.materials.remove(em)
    print(f"bakes {time.time() - t0:.0f} s")
    alb, nor, orm = paint_page(low, maps, maps_dir, offsets)
    low.data.materials.clear()
    for m in [m for m in bpy.data.materials if m.name.startswith(SLOT)]:
        m.name = "_old_" + m.name
    mat = export.pbr_material(SLOT, alb, nor, orm)
    low.data.materials.append(mat)
    for h in highs:
        shapes.remove(h)
    for lay_name in ("met", "zp", "xy"):
        uv.drop_layer(low, lay_name)
    obs = {}
    for k, a in enumerate(("totem_prayer", "lantern_post")):
        if k == 0 and not with_totem:
            continue
        ob = shapes.duplicate(low, a)
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        la = bm.faces.layers.int.get("asset_id")
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f[la] != k], context="FACES")
        bm.to_mesh(ob.data)
        bm.free()
        ob.data.update()
        translate(ob, -(offsets["totem"] if k == 0 else offsets["lantern"]))
        ob.data.attributes.remove(ob.data.attributes["asset_id"])
        ob.data.attributes.remove(ob.data.attributes["part_id"])
        obs[a] = ob
    shapes.remove(low)
    install = "no-install" not in ARGS
    glb_dir = os.path.join(OUT, "glb")
    os.makedirs(glb_dir, exist_ok=True)
    if install:
        for src, name, nrm in ((alb, SLOT + ".png", False), (nor, SLOT + "_n.png", True), (orm, SLOT + "_orm.png", False)):
            dst = os.path.join(TEX_OUT, name)
            shutil.copyfile(src, dst)
            export.texture_import_settings(dst, normal=nrm)
    # sheets, before the kit join
    if "sheets" in ARGS:
        for a, ob in obs.items():
            other = [o for k, o in obs.items() if k != a]
            for o in other:
                o.hide_render = True
                o.hide_viewport = True
            c = os.path.join(INBOX, "props_01_totem_turn", "totem_turn.png") if a == "totem_prayer" else os.path.join(INBOX, "props_03_lantern_turn", "lantern_turn.png")
            # (the lantern concept's front has the arm to the left: the camera on -X)
            vw = {"front": {"az": -90, "el": 0, "index": 0}, "side": {"az": 0, "el": 0, "index": 1}, "three_quarter": {"az": -60, "el": 20, "index": 2}} if a == "lantern_post" else None
            numbers = rig.critique_sheet([ob], os.path.join(OUT, f"{a}_sheet.png"), a.upper(), c if os.path.exists(c) else None, views=vw, rubric=rig.RUBRICS["prop"])
            for az, tg in ((0, "front"), (35, "q")):
                rig.render_view([ob], os.path.join(OUT, f"{a}_{tg}.png"), az=az, el=24, res=1000)
            for o in other:
                o.hide_render = False
                o.hide_viewport = False
            results.setdefault("sheets", {})[a] = {"concept": numbers.get("concept"), "value": numbers.get("value")}
    # anchors: Godot coordinates (the kit's convention)
    off = Vector(OFFER)
    lamps = [export.to_godot(off + Vector((-0.17, 0.02, OFFER_TOP + 0.08))), export.to_godot((TOP_BOWL[0], TOP_BOWL[1], TOP_Z + 0.05))]
    meta = {}
    if with_totem:
        flowers = pa_common.heap((OFFER[0] + 0.3, OFFER[1] + 0.12, 0.0), 0.16, 0.1, n_green=3, n_flower=6, seed=8, name="totem_cards", height=(0.16, 0.24))
        flowers = shapes.join([flowers, pa_common.wreath((0.0, 0.0, 0.0), 0.4, TOP_Z - 0.03, n=6, seed=9, name="totem_wreath", height=(0.17, 0.24), arc=(math.radians(-70.0), math.radians(40.0))), pa_common.wreath((0.0, 0.0, 0.0), 0.4, TOP_Z - 0.03, n=6, seed=10, name="totem_wreath2", height=(0.17, 0.24), arc=(math.radians(140.0), math.radians(250.0))), pa_common.heap((-0.66, 0.5, 0.0), 0.16, 0.2, n_green=3, n_flower=4, seed=12, name="totem_foot", height=(0.2, 0.3), kinds=("pink", "white", "gold")), pa_common.heap((0.72, 0.28, 0.0), 0.14, 0.2, n_green=2, n_flower=3, seed=14, name="totem_foot2", height=(0.18, 0.26), kinds=("pink", "white", "gold"))], "totem_cards")
    # (the prayer totem lives in pa_totem.py now: its old version here only ever goes to the output folder, so a rebuild of the lantern can't overwrite it)
        export.kit_piece([obs["totem_prayer"], flowers, export.contact_card([(0.0, 0.0, 0.5), (OFFER[0], OFFER[1], 0.3)], spread=2.3)], "totem_prayer", glb_dir)
    far_l = export.make_far(obs["lantern_post"], 300, "far_src")
    m = export.kit_piece([obs["lantern_post"], export.contact_card([(0.0, 0.0, 0.17)], spread=3.0)], "lantern_post", MODELS if install else glb_dir)
    m.update({"radius": 0.4, "lanterns": [export.to_godot(l_glow)]})
    meta["lantern_post"] = m
    meta["lantern_post_far"] = export.kit_piece([far_l], "lantern_post_far", MODELS if install else glb_dir)
    print(meta)
    if install:
        export.write_kit_meta(meta, MODELS)
    results["meta"] = meta
    results["seconds"] = round(time.time() - t0, 1)
    with open(os.path.join(OUT, "summary.json"), "w", newline="\n") as f:
        json.dump(results, f, indent=1, default=str)
    print(f"done {time.time() - t0:.0f} s")


if __name__ == "__main__":
    main()
