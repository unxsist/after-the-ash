"""The prayer totem, rebuilt (props rollout, decision 5): a dignified carved face in deep real relief, a leaf crown that grows out of the head all the way round, carved locks down the back, and old oak with real variation. Its own 2048 page, `pa_totem` (albedo, normal, ORM; ORM.b is the glow).

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\village\\pa_totem.py -- [--form] [--no-install] [--sheets] [--page=1024 --ao=24] [--out=build/props/totem]

The method:
- The face is a sculpted height over (x, z), `face_y`: heavy lids in deep sockets, a straight overhanging brow, a long wedge of a nose, carved lips, a square chin. Proportions read off the GPT concept (art/inbox/props_r_totem_face). The whole head leans back toward the sky (TILT), so the face still reads from a camera 25-45 degrees above it.
- The head is one column with the post; the locks of hair fall down the back and sides as round grooved ropes and run on as root channels into the buttresses. So the totem has no plain side: `_face_to_camera` went.
- The game mesh is `polar_low` of the same field without its fine cuts: rings and columns set where the face's edges are.
- `--form` renders the field in seconds (clay, front, game camera, three-quarter, side, back).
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
import pa_carved as PC  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/props/totem"))
SLOT = "pa_totem"
PAGE = int(ARGS.get("page", 2048))
AO_SAMPLES = int(ARGS.get("ao", 64))
INBOX = os.path.join(lib.ROOT, "art", "inbox")
TEX_OUT = os.path.join(lib.TEXTURES, "village")
MODELS = os.path.join(lib.ROOT, "game", "assets", "models", "village")

# Levels (head frame, z up, metres), read off the concept: the face is 1.05 m from the band's top to the chin, 0.75 m wide.
Z_BAND_TOP = 2.86
Z_BAND = 2.735
Z_CHIN = 1.81
TILT = math.radians(8.0)
FACE_PX0, FACE_SX, FACE_SZ = 543.0, 0.00072, 0.000766  # (concept pixels: x at the nose's middle, metres per pixel across and down from the band's top)
PIVOT_Z = 1.9
GATE_EYES = False  # (pa_gate_totems.py, send-back: the small faces get a shallow socket, a broad lid flush with the brow and cheek, and only a thin downturned line for the eye, as their concepts art/inbox/props_r_gate_face_*; the deep socket with a bulging lid stared at 0.8 m)
FACE_IMAGES = {}  # (asset index -> concept to project on that face; default the prayer totem's)
FACE_CHARS = {}  # (props wave 2: asset index -> CHAR for that face, for the paint's masks)
EYE_WASH = 0.0  # (pa_gate_totems.py: smaller faces, seen from further: a broad dark line for the closed eye, sockets lifted, or the pale lid in a dark socket reads as a staring eye)
HEAD_RX, HEAD_RY = 0.375, 0.345
CHAR = {}  # (props wave 2: the gate totems' own characters, set by pa_gate_totems.head_d before each face is evaluated; empty is the prayer totem)


def S(*x):
    return img.to_lin(np.array(x, np.float32) / 255.0)


def _ss(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def _bump(u, power=1.0):
    """1 at u = 0, 0 at |u| >= 1, a round dome."""
    return np.sqrt(np.clip(1.0 - u * u, 0.0, 1.0)) ** power


def warp(P):
    """Low-frequency warp: nothing stays ruler-straight or mirror-perfect."""
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    q = np.empty_like(P)
    q[:, 0] = x + 0.012 * np.sin(1.7 * z + 1.1) + 0.006 * np.sin(3.1 * y + 0.4 * z)
    q[:, 1] = y + 0.01 * np.sin(1.3 * z + 0.3) + 0.005 * np.sin(2.7 * x + 1.0)
    q[:, 2] = z + 0.004 * np.sin(2.3 * x + 0.6)
    return q


def to_head(P):
    c, s = math.cos(TILT), math.sin(TILT)
    Q = P.copy()
    y, z = P[:, 1], P[:, 2] - PIVOT_Z
    Q[:, 1] = y * c + z * s
    Q[:, 2] = -y * s + z * c + PIVOT_Z
    return Q


def face_y(x, z, fine=True):
    """The sculpt: how far forward the wood stands at (x, z) in the head's frame; (y, masks). Every number is read off the GPT concept art/inbox/props_r_totem_face/totem_face.png (px_of below is the mapping, so the paint registers): big flat planes, a brow arc over each great socket, a heavy closed lid in it, the long flat bridge from the band to the nose, broad wings, carved lips, a domed chin."""
    M = np.abs(x + 0.004 * np.sin(z * 3.1))
    m = {}
    C = CHAR
    md = C.get("mouth_dz", 0.0)
    # the broad front of the log
    y0 = 0.3 - 0.45 * M * M
    y = y0.copy()
    # the brow arc: its lower edge, read off the concept
    bz = np.interp(M, [0.0, 0.053, 0.074, 0.117, 0.204, 0.283, 0.333, 0.359, 0.4], [2.56, 2.607, 2.634, 2.653, 2.665, 2.653, 2.623, 2.584, 2.53])
    # the sockets: one great plane each, deepest under the brow and beside the nose, climbing out to the cheek. It faces up and out: that's what a high camera sees.
    deep = _ss(2.385, 2.63, z) * _ss(0.036, 0.07, M) * (1.0 - _ss(0.33, 0.39, M))
    under = z < bz
    SOCK = 0.034 if GATE_EYES else 0.096
    y = y - SOCK * deep * under
    m["socket"] = deep * under
    # the brow itself: a rim that stands proud of the forehead, hard underneath, soft above
    rim = _ss(bz - 0.002, bz + 0.012, z) * _ss(bz + 0.1, bz + 0.03, z) * _ss(0.03, 0.06, M)
    y = y + (0.016 if GATE_EYES else 0.03) * C.get("brow", 1.0) * rim
    m["brow"] = rim
    # the upper lid: a great smooth form bulging out of the socket, its lower edge the closed eye's line. u: -1 at the inner corner, +1 at the outer.
    u = np.clip((M - 0.205) / 0.124, -1.0, 1.0)
    inside = np.abs(M - 0.205) < 0.124
    line = 2.519 + np.where(u < 0.0, 0.012, 0.034) * u * u
    top = np.minimum(line + 0.15 * (1.0 - u * u) ** 0.5, bz - 0.002)
    s_up = np.clip((z - line) / np.maximum(top - line, 1e-4), 0.0, 1.0)
    round_u = np.clip(1.0 - u * u, 0.0, 1.0) ** 0.75
    lid_up = (1.0 - 0.6 * ((s_up - 0.18) / 0.82) ** 2) * round_u * inside * (z >= line) * (z <= top)
    # (from the socket's floor, wherever that is: the lid's height is above the floor at the eye's line)
    floor_at = SOCK * _ss(2.385, 2.63, z) * _ss(0.036, 0.07, M) * (1.0 - _ss(0.33, 0.39, M))
    if GATE_EYES:
        # (the lid rises from the socket's floor to just proud of the cheek: one broad smooth form, no rim of shadow round it)
        y = y + lid_up * (0.9 * floor_at + 0.012)
    else:
        y = y + lid_up * (0.082 + 0.45 * floor_at)
    # the lower lid: a low pouch under the line
    bot = line - 0.044 * (1.0 - u * u) ** 0.7
    s_dn = np.clip((line - z) / np.maximum(line - bot, 1e-4), 0.0, 1.0)
    lid_dn = np.clip(1.0 - s_dn * s_dn, 0.0, 1.0) * round_u * inside * (z < line) * (z >= bot)
    y = y + (0.016 if GATE_EYES else 0.042) * lid_dn * (0.6 + 0.4 * (1.0 - s_dn))
    m["lid"] = np.maximum(lid_up, lid_dn * 0.8)
    m["line"] = line
    # the cheekbone's edge: above it the socket's slope, below it the cheek falls away toward the jaw in one plane
    edge = np.interp(M, [0.1, 0.128, 0.25, 0.361, 0.42], [2.33, 2.33, 2.362, 2.46, 2.52])
    fall = np.maximum(edge - z, 0.0)
    y = y - fall * 0.34 * _ss(0.11, 0.34, M) - 0.25 * np.maximum(fall - 0.2, 0.0) * _ss(0.12, 0.3, M)
    # the muzzle the mouth stands on
    muzzle = _bump(np.clip(np.hypot(M / 0.26, (z - 2.16 - md * 0.7) / 0.17), 0.0, 1.0), 1.0)
    y = y + 0.05 * muzzle
    # the nose: the long flat bridge from the band, its sides planes; a wedge rising to the tip
    ns_ = C.get("nose", 1.0)
    nz_ = C.get("nose_dz", 0.0)
    t = np.clip((2.76 - z) / (2.76 - 2.345 - nz_), 0.0, 1.0)
    bridge_h = (0.03 + 0.158 * t ** 1.5) * (0.85 + 0.15 * ns_) * C.get("nose_h", 1.0)
    bridge_w = (0.0345 + 0.016 * t) * ns_
    side = bridge_h - np.maximum(M - bridge_w, 0.0) * 1.75
    nose = np.clip(side, 0.0, None) * _ss(2.285 + nz_, 2.3 + nz_, z) * _ss(2.78, 2.75, z)
    # the wings: flat broad ends with their own fold
    wing_u = np.hypot((M - 0.082 * ns_) / (0.05 * ns_), (z - 2.335 - nz_) / (0.066 * ns_))
    wing = _bump(np.clip(wing_u, 0.0, 1.0), 0.7) * 0.102 * ns_ * _ss(2.262 + nz_, 2.278 + nz_, z)
    nose = np.maximum(nose, wing)
    y = y + nose
    m["nose"] = nose
    # the fold beside the wing, running down past the mouth's corner
    fold_x = 0.13 + 0.28 * np.maximum(2.3 - z, 0.0)
    fold = np.exp(-(((M - fold_x) / 0.016) ** 2)) * _ss(2.1 + md * 0.6, 2.16 + md * 0.6, z) * _ss(2.36, 2.3, z)
    y = y - 0.018 * C.get("fold", 1.0) * fold
    m["fold"] = fold
    # the philtrum, two soft ridges either side
    phil = np.exp(-((M / 0.024) ** 2)) * _ss(2.19 + md, 2.21 + md, z) * _ss(2.28 + nz_, 2.26 + nz_, z)
    y = y - 0.016 * phil
    # the mouth: upper lip with its bow, lower lip fuller, a deep cut between
    lw = 0.196 * C.get("mouth_w", 1.0)
    lc = np.clip(M / lw, 0.0, 1.0)
    l_line = 2.144 + md - C.get("corner", 0.032) * lc * lc - 0.004 * np.exp(-((M / 0.04) ** 2))
    l_top = l_line + 0.061 * (1.0 - lc * lc) ** 0.7 - 0.012 * np.exp(-((M / 0.024) ** 2))
    s = np.clip((z - l_line) / np.maximum(l_top - l_line, 1e-4), 0.0, 1.0)
    upper = np.sqrt(np.clip(1.0 - (s - 0.1) ** 2 / 0.81, 0.0, 1.0)) * (z >= l_line) * (z <= l_top) * (M < lw) * (1.0 - lc ** 4)
    lw2 = 0.168 * C.get("mouth_w", 1.0)
    lc2 = np.clip(M / lw2, 0.0, 1.0)
    l_bot = l_line - 0.062 * (1.0 - lc2 * lc2) ** 0.45
    s2 = np.clip((l_line - z) / np.maximum(l_line - l_bot, 1e-4), 0.0, 1.0)
    lower = np.sqrt(np.clip(1.0 - (s2 - 0.45) ** 2 / 0.3025, 0.0, 1.0)) * (z < l_line) * (z >= l_bot) * (M < lw2) * (1.0 - lc2 ** 4)
    y = y + 0.034 * upper + 0.05 * lower
    m["lips"] = np.maximum(upper, lower)
    mline = np.exp(-(((z - l_line) / (0.0065 + 0.0025 * (1.0 - lc))) ** 2)) * (M < lw + 0.012)
    y = y - 0.035 * mline
    m["mouth"] = mline
    corner = np.exp(-(((M - lw - 0.004) / 0.018) ** 2 + ((z - l_line) / 0.024) ** 2))
    y = y - 0.024 * corner
    # the deep shadow under the lower lip
    ul = np.exp(-(((z - (l_bot - 0.016)) / 0.017) ** 2)) * _bump(np.clip(M / 0.15, 0.0, 1.0), 0.5)
    y = y - 0.03 * ul
    m["underlip"] = ul
    # the chin: a broad flat-fronted dome, then the jaw's plane under it
    cz = (np.abs(M / (0.17 * C.get("chin_s", 1.0))) ** 2.6 + np.abs((z - C.get("chin_z", 1.955)) / (0.125 * C.get("chin_s", 1.0))) ** 2.6) ** (1.0 / 2.6)
    chin = 1.0 - _ss(0.45, 1.12, cz)
    y = y + 0.062 * chin
    m["chin"] = chin
    # the jaw: from the corner under the cheek, a plane in to the chin
    jaw_edge = np.interp(M, [0.14, 0.17, 0.33, 0.4], [1.86, 1.89, 2.07, 2.12])
    y = y - np.maximum(jaw_edge - z, 0.0) * 1.15 * _ss(0.14, 0.21, M)
    if C:
        y = character_y(x, z, M, y, m, C, l_line, fine)
    y = np.maximum(y, 0.12)
    if fine:
        # the eye's one long cut
        eye = np.exp(-(((z - line) / ((0.0068 if GATE_EYES else 0.0078) - 0.0034 * np.abs(u))) ** 2)) * inside
        y = y - (0.026 if GATE_EYES else 0.04) * eye
        m["eye"] = eye
        # the crease over the lid, under the brow
        ns = np.exp(-(((M - 0.058 * ns_) / (0.026 * ns_)) ** 2 + ((z - 2.297 - nz_) / 0.0125) ** 2))
        y = y - 0.075 * ns_ ** 2 * ns  # (wave 2: her small nose: small, shallow nostrils, or they read as a moustache)
        m["nostril"] = ns
        # the story: one long age crack down the cheek, as the concept has it
        cx = np.interp(z, [1.98, 2.08, 2.2, 2.37, 2.48], [-0.21, -0.232, -0.238, -0.242, -0.222])
        ck = np.exp(-(((x - cx - 0.004 * np.sin(z * 19.0)) / 0.0048) ** 2)) * _ss(1.97, 2.02, z) * _ss(2.5, 2.47, z)
        y = y - 0.03 * C.get("crack", 1.0) * ck
        m["crack"] = ck
        # vertical checks in the band's cheeks and forehead
        ch = np.abs(((x * 11.0 + 0.3 * np.sin(z * 5.0)) % 1.0) - 0.5) / 11.0
        fh = (z > bz + 0.03) & (M > 0.07)
        y = y - 0.008 * np.exp(-((ch / 0.003) ** 2)) * fh * (np.sin(x * 57.0 + 1.0) > -0.1)
    else:
        m["eye"] = np.zeros_like(y)
        m["nostril"] = np.zeros_like(y)
        m["crack"] = np.zeros_like(y)
    return y, m


def character_y(x, z, M, y, m, C, l_line, fine):
    """Props wave 2: what makes a gate face its own person (decision 5: the two gate faces were near twins). Read off their concepts,
    art/inbox/props_r2_face_round/face_elder.png (the grandfather: furrows, crow's feet, gaunt cheeks, a drooping moustache and a beard
    in strands) and props_r2_face_plank/face_maiden.png (the young mother: full cheeks, a small nose, a smile, a soft small chin).
    Same frame and mapping as face_y. Deep cuts, so they read from the 25-45 degree camera."""
    bz = np.interp(M, [0.0, 0.053, 0.074, 0.117, 0.204, 0.283, 0.333, 0.359, 0.4], [2.56, 2.607, 2.634, 2.653, 2.665, 2.653, 2.623, 2.584, 2.53])
    if C.get("furrows"):
        # three long wavy furrows across the forehead, deepest in the middle of each side
        for k, zk in enumerate((2.672, 2.697, 2.721)):
            zc = zk + 0.005 * np.sin(x * 13.0 + k * 1.7) - 0.012 * (M / 0.33) ** 2 * (k == 0)
            g = np.exp(-(((z - zc) / 0.0055) ** 2)) * _ss(bz + 0.012, bz + 0.03, z) * (1.0 - _ss(0.27, 0.34, M)) * (0.6 + 0.4 * _ss(0.0, 0.12, M))
            y = y - 0.013 * C["furrows"] * g
        m["furrow"] = np.zeros_like(y)
    if C.get("crows"):
        # crow's feet: three short cuts fanning out from each outer eye corner
        for ang in (-0.42, 0.0, 0.4):
            dx, dz = math.cos(ang), math.sin(ang)
            px, pz = M - 0.322, z - 2.548
            along = px * dx + pz * dz
            across = -px * dz + pz * dx
            g = np.exp(-((across / 0.0045) ** 2)) * _ss(0.0, 0.012, along) * _ss(0.07, 0.04, along)
            y = y - 0.011 * C["crows"] * g
    if C.get("hollow"):
        y = y - C["hollow"] * _bump(np.clip(np.hypot((M - 0.25) / 0.1, (z - 2.28) / 0.09), 0.0, 1.0), 1.2)
    if C.get("cheeks"):
        y = y + C["cheeks"] * _bump(np.clip(np.hypot((M - 0.19) / 0.12, (z - 2.37) / 0.1), 0.0, 1.0), 1.0)
    if C.get("jaw_z"):
        # (a smaller, softer lower face: the wood falls back under her chin)
        y = y - np.maximum(C["jaw_z"] - z, 0.0) * 1.5
    if C.get("beard"):
        # the moustache: from under the nose, over the upper lip's ends and down past the mouth's corners, in thick strands
        t = np.clip((2.275 - z) / 0.25, 0.0, 1.0)
        xc = 0.03 + 0.2 * t ** 0.8
        w = 0.035 + 0.035 * np.sin(math.pi * t)
        mo = _bump(np.clip((M - xc) / w, -1.0, 1.0), 0.6) * _ss(2.285, 2.265, z) * _ss(2.0, 2.06, z) * (M > 0.015)
        strands = np.abs(np.sin(((M - xc) / w + 0.3 * t) * math.pi * 2.5))
        y = np.where(mo > 0.01, np.maximum(y, y + 0.04 * mo), y)  # (wave 2: 0.022 hardly showed)
        if fine:
            y = y - 0.006 * mo * (1.0 - strands)
        # the beard: under the lower lip, over the chin and the jaw, in long wavy strands; it carries on down the post (pa_gate_totems)
        bt = l_line - 0.05 + 0.13 * np.clip((M - 0.1) / 0.2, 0.0, 1.0)  # (round the mouth: up the sides to the moustache)
        bw = 0.31 - 0.05 * np.clip((bt - z) / 0.3, 0.0, 1.0)
        be = _ss(bt + 0.005, bt - 0.03, z) * (1.0 - _ss(bw - 0.05, bw, M))
        y = y + 0.036 * be
        if fine:
            # (wave 2b: the strands were one sine, 3.4 cm apart and all alike: a comb from close. Now their spacing wanders, each strand has its own depth, and every third or so a deeper parting groups them into locks.)
            xw = x  # (no fan here: the log's beard below carries the same strands on, narrowing to its point)
            pf = xw / 0.034 + 0.35 * np.sin(xw * 21.0 + 1.3) + 0.3 * np.sin(z * 14.0 + xw * 6.0) + 0.012 * np.sin(z * 26.0 + x * 9.0) / 0.034
            wav = np.abs(np.sin(pf * math.pi))
            kk = np.floor(pf)
            dep = 0.005 + 0.007 * ((np.sin(kk * 12.9898 + 4.1) * 43758.5453) % 1.0)
            part = np.abs(np.sin(pf * math.pi / 2.7 + 0.7))
            y = y - be * (dep * _ss(0.55, 0.0, wav) + 0.008 * _ss(0.22, 0.0, part))
        m["beard"] = np.maximum(mo, be)
    return y


def head_section(z):
    """Half widths of the head at height z: as wide as the post at the jaw, a hand wider at the temples."""
    rx = np.interp(z, [1.7, 1.81, 1.9, 2.0, 2.1, 2.5, 2.8, 3.0], [0.32, 0.32, 0.33, 0.348, 0.365, HEAD_RX, HEAD_RX, 0.36])
    ry = np.interp(z, [1.7, 1.81, 2.1, 2.5, 3.0], [0.31, 0.31, 0.335, HEAD_RY, HEAD_RY])
    return rx, ry


def head_field(Q, fine=True):
    x, y, z = Q[:, 0], Q[:, 1], Q[:, 2]
    rx, ry = head_section(z)
    pw = np.interp(z, [1.81, 2.25], [2.0, 2.6])
    se = ((np.abs(x) / rx) ** pw + (np.abs(y) / ry) ** pw) ** (1.0 / pw)
    d = (se - 1.0) * np.minimum(rx, ry)
    fy, m = face_y(x, z, fine)
    # the front is the sculpt: the head is what stands behind it. The sculpt may stand proud of the section (nose, chin).
    d_front = (y - fy) * 0.78
    d = np.where(y > 0.0, np.maximum(d, d_front), d)
    # proud forms: wherever the sculpt stands outside the section, the wood follows it
    outer = np.maximum(np.maximum(0.02 - y, d_front), np.abs(x) - (rx + 0.02))
    d = np.minimum(d, outer)
    return d, m


def lock_field(th, z):
    """The locks of hair, in (angle round the log, height): thick ropes falling from under the band down the sides and back, winding round each other, running on down the post and ending as the roots. Returns (height 0..1, comb grooves 0..1)."""
    h = np.zeros_like(th)
    comb = np.zeros_like(th)
    for i, (a0, w, z1, z0, ph, amp) in enumerate(LOCKS):
        a = a0 + amp * np.sin(z * 2.05 + ph) + 0.32 * amp * np.sin(z * 4.7 + ph * 2.1)
        da = np.abs((th - a + math.pi) % (2 * math.pi) - math.pi) / (w * (1.0 + 0.5 * (1.0 - _ss(0.0, 0.8, z))))
        ends = _ss(z0 - 0.02, z0 + 0.2, z) * _ss(z1 + 0.02, z1 - 0.1, z)
        v = _bump(np.clip(da, 0.0, 1.0), 0.7) * ends
        c = (0.5 + 0.5 * np.cos(da * 3.0 * math.pi)) * (da < 0.9) * ends
        comb = np.where(v > h, c, comb)
        h = np.maximum(h, v)
    return h, comb


# (angle from +Y through +X: 0 is the nose, pi the back; half width in radians; top z; bottom z; phase; how far it winds)
LOCKS = [(1.3, 0.13, 2.72, -0.2, 0.3, 0.05), (1.6, 0.17, 2.74, -0.2, 1.4, 0.13), (1.92, 0.15, 2.74, 1.05, 2.6, 0.17), (2.2, 0.175, 2.74, -0.2, 0.9, 0.2), (2.56, 0.15, 2.74, 1.2, 4.2, 0.2),
         (2.84, 0.18, 2.74, -0.2, 2.2, 0.17), (3.2, 0.165, 2.74, 0.95, 5.3, 0.2), (3.5, 0.18, 2.74, -0.2, 3.7, 0.18), (3.84, 0.15, 2.74, 1.25, 0.7, 0.2), (4.12, 0.175, 2.74, -0.2, 4.4, 0.2),
         (4.42, 0.15, 2.74, 0.9, 1.9, 0.17), (4.68, 0.17, 2.74, -0.2, 5.1, 0.13), (4.98, 0.13, 2.72, -0.2, 0.2, 0.05),
         (0.88, 0.14, 0.72, -0.2, 2.8, 0.06), (5.4, 0.14, 0.72, -0.2, 1.1, 0.06)]


def trunk_r(z):
    z = np.asarray(z)
    return 0.325 + 0.125 * (1.0 - _ss(0.0, 0.7, z)) ** 2 - 0.006 * _ss(1.3, 1.8, z)


def spiral_rel(th, z, rt, cz, R, th0, proud, pitch, depth, flip=1.0):
    """A raised spiral sun wrapped round the column. Returns the radius offset (rise) and the groove mask."""
    ang = (th - th0 + math.pi) % (2 * math.pi) - math.pi
    u = ang * rt
    dz = z - cz
    rho = np.hypot(u, dz)
    phi = np.arctan2(dz, u) * flip
    body = (1.0 - _ss(R - 0.02, R + 0.012, rho)) * (proud - 0.3 * proud * (rho / R) ** 2)
    q = (rho - 0.012) / pitch - phi / (2 * math.pi)
    f = np.abs((q % 1.0) - 0.5) * 2.0  # 0 on the groove's middle... 1 on the ridge
    groove = (1.0 - _ss(0.36, 0.82, f)) * (rho < R - 0.02) * (rho > 0.016)
    return body, groove


def leaf_rel(u, z, rt, leaf):
    u0, z0, u1, z1, w, h, _ = leaf
    period = 2 * math.pi * rt
    du = (u - u0 + period * 0.5) % period - period * 0.5
    dx, dz = u1 - u0, z1 - z0
    L = math.hypot(dx, dz)
    t = (du * dx + (z - z0) * dz) / (L * L)
    s = (du * dz - (z - z0) * dx) / L
    tc = np.clip(t, 0.0, 1.0)
    hw = 0.5 * w * np.maximum(np.sin(math.pi * tc ** 0.72), 0.0) ** 0.8
    inside = (t > 0) & (t < 1) & (np.abs(s) < hw)
    # folded along the midrib, thick at the edge: a raised form with a crisp outline
    eps = np.abs(s) / np.maximum(hw, 1e-3)
    rise = inside * h * (0.62 + 0.38 * eps ** 1.5) * _ss(0.0, 0.1, tc) * (1.0 - _ss(0.92, 1.0, tc) * 0.5) * (1.0 - _ss(0.86, 1.0, eps) * 0.45)
    rib = np.exp(-((s / (0.011 * (1.0 - 0.6 * tc))) ** 2)) * inside
    q = tc * 5.5 - eps * 0.9
    vein = (1.0 - _ss(0.05, 0.12, np.abs((q % 1.0) - 0.5))) * inside * _ss(0.06, 0.14, eps) * _ss(0.92, 0.82, eps)
    return rise, rib, vein, inside


# the plant on the lower trunk: (u base, z base, u tip, z tip, width, raise, colour)
LEAVES = [(0.0, 0.4, 0.0, 1.02, 0.33, 0.058, 3), (0.1, 0.36, 0.42, 0.92, 0.27, 0.052, 1), (-0.1, 0.36, -0.42, 0.92, 0.27, 0.052, 1), (0.36, 0.3, 0.76, 0.74, 0.27, 0.046, 0), (-0.36, 0.3, -0.76, 0.74, 0.27, 0.046, 2)]
SPIRAL_Z = 1.32
SPIRAL_R = 0.265
BACK_SPIRAL_Z = 0.8
ROOT_N = 7


def log_full(P, detail=False, coarse=False, want_masks=False):
    """The log: trunk, plant, spiral, locks, head: all one field."""
    W = warp(P)
    x, y, z = W[:, 0], W[:, 1], W[:, 2]
    n = len(P)
    rt = trunk_r(z)
    th = np.arctan2(x, y) % (2 * math.pi)
    r = np.hypot(x, y / 0.95)
    rise = np.zeros(n, np.float32)
    # root buttresses: the flare is not a cone
    root = (1.0 - _ss(0.0, 0.7, z)) ** 1.4
    # adze flats
    flats = 0.009 * np.abs(np.cos(th * 5.5 + 0.4 + 0.5 * np.sin(z * 2.1))) ** 0.8
    rise -= flats
    # the locks
    h, comb = lock_field(th, z)
    rise += 0.05 * h * (1.0 + 1.6 * root)
    if not coarse:
        rise -= 0.012 * comb * (h > 0.15) * _ss(1.2, 1.8, z)
    # the plant
    u = (((th + math.pi) % (2 * math.pi)) - math.pi) * rt
    leaf_id = np.full(n, -1, np.int32)
    rib_all = np.zeros(n, np.float32)
    vein_all = np.zeros(n, np.float32)
    mz = (z > 0.2) & (z < 1.1)
    if mz.any():
        ui, zi, rti = u[mz], z[mz], rt[mz]
        rr = np.zeros(len(ui), np.float32)
        li = np.full(len(ui), -1, np.int32)
        ri = np.zeros(len(ui), np.float32)
        vi = np.zeros(len(ui), np.float32)
        for k, leaf in reversed(list(enumerate(LEAVES))):
            rs, rb, vn, ins = leaf_rel(ui, zi, rti, leaf)
            rr = np.where(ins, rs, rr)
            li = np.where(ins, k, li)
            ri = np.where(ins, rb, ri)
            vi = np.where(ins, vn, vi)
        rise[mz] = np.where(li >= 0, rr, rise[mz])
        if not coarse:
            rise[mz] -= 0.018 * ri + 0.006 * vi
        leaf_id[mz] = li
        rib_all[mz] = ri
        vein_all[mz] = vi
    # the sun on the chest, the smaller one on the back
    sp_body, sp_groove = spiral_rel(th, z, rt, SPIRAL_Z, SPIRAL_R, 0.0, 0.05, 0.078, 0.05)
    rise = np.where(sp_body > 0.002, np.maximum(rise * 0.2, sp_body), rise)
    if not coarse:
        rise -= 0.048 * sp_groove * (sp_body > 0.002)
    bk_body, bk_groove = spiral_rel(th, z, rt, BACK_SPIRAL_Z, 0.17, math.pi, 0.036, 0.062, 0.036, -1.0)
    rise = np.where(bk_body > 0.002, np.maximum(rise * 0.2, bk_body), rise)
    if not coarse:
        rise -= 0.034 * bk_groove * (bk_body > 0.002)
    # a shadow groove round the chest, then the band of a collar under the chin
    collar = np.exp(-(((z - 1.76) / 0.02) ** 2)) * _ss(1.1, 0.5, np.abs(((th + math.pi) % (2 * math.pi)) - math.pi))
    rise -= 0.012 * collar
    d = (r - (rt + rise)) * 0.86
    d = np.maximum(d, -0.42 - z)
    d = np.maximum(d, z - 2.25)
    # the head
    mh = z > 1.62
    Q = to_head(W[mh])
    hd, hm = head_field(Q, fine=not coarse)
    # the locks on the head, in the head's frame: from the band down the sides and back
    th_h = np.arctan2(Q[:, 0], Q[:, 1]) % (2 * math.pi)
    hh, cc = lock_field(th_h, Q[:, 2])
    hair = hh * _ss(0.15, 0.08, Q[:, 1])
    hd = hd - 0.05 * hair
    if not coarse:
        hd = hd + 0.012 * cc * (hair > 0.2)
    # the head ends under the chin: an undercut over the post, more at the front
    chin_cut = Z_CHIN - Q[:, 2]
    hd = sdf.smax(hd, chin_cut, 0.01)
    # the top of the head: a low dome under the crown
    dome = Q[:, 2] - (Z_BAND_TOP + 0.3 - 1.5 * (Q[:, 0] ** 2 + Q[:, 1] ** 2))
    hd = sdf.smax(hd, dome, 0.02)
    # the brow band: a plain ring a thumb proud, standing out of the head: its upper edge is hidden by the crown
    rx, ry = head_section(Q[:, 2])
    be = ((np.abs(Q[:, 0]) / (rx + 0.03)) ** 2.6 + (np.abs(Q[:, 1]) / (ry + 0.03)) ** 2.6) ** (1.0 / 2.6)
    ph_b = np.arctan2(Q[:, 0], Q[:, 1])
    edge_lo = Z_BAND + 0.012 * np.sin(ph_b * 5.0 + 0.7) + 0.006 * np.sin(ph_b * 13.0)
    edge_hi = Z_BAND_TOP + 0.014 * np.sin(ph_b * 4.0 + 2.1) + 0.006 * np.sin(ph_b * 11.0 + 1.0)
    band = sdf.smax((be - 1.0) * np.minimum(rx, ry) - 0.006 * np.sin(ph_b * 7.0 + 0.4), np.maximum(edge_lo - Q[:, 2], Q[:, 2] - edge_hi), 0.012)
    hd = np.minimum(hd, band)
    if not coarse:
        # the band's cuts: it's hewn in uneven blocks, each cut a real notch through its skin; and a horizontal check or two
        ph = np.arctan2(Q[:, 0], Q[:, 1])
        rr_q = np.maximum(np.hypot(Q[:, 0], Q[:, 1]), 0.05)
        cell = (ph + 0.14 * np.sin(3.0 * ph + 1.0) + 0.05 * np.sin(7.0 * ph)) * 11 / (2 * math.pi)
        notch = np.abs((cell + 0.5) % 1.0 - 0.5) * (2 * math.pi / 11) * rr_q - 0.0065
        cuts = np.maximum(np.maximum(notch, -band - 0.03), np.maximum(Z_BAND - 0.01 - Q[:, 2], Q[:, 2] - Z_BAND_TOP - 0.01))
        hd = np.maximum(hd, -cuts)
    d[mh] = sdf.smin(d[mh], hd, 0.016)
    if detail:
        # the cracks along the grain
        ca = np.arctan2(x, y)
        rho = np.maximum(np.hypot(x, y), 0.05)
        for a, z1, z0, w, depth, ph in CRACKS:
            k = (z < z1 + 0.02) & (z > z0 - 0.02)
            if not k.any():
                continue
            zz = z[k]
            t = np.clip((z1 - zz) / (z1 - z0), 0.0, 1.0)
            center = a + 0.05 * np.sin(zz * 2.3 + ph) + 0.02 * np.sin(zz * 7.1 + ph * 2.0)
            dth = np.abs((ca[k] - center + math.pi) % (2 * math.pi) - math.pi) * rho[k]
            width = w * (1.0 - t) ** 0.7 + 0.0012
            crack = np.maximum(dth - width, -depth * (1.0 - 0.6 * t) - d[k])
            d[k] = np.maximum(d[k], -crack)
    if want_masks:
        masks = {"head": hm, "mh": mh, "leaf_id": leaf_id, "rib": rib_all, "vein": vein_all, "sp_groove": sp_groove * (sp_body > 0.002), "sp_body": sp_body, "bk_groove": bk_groove * (bk_body > 0.002), "lock": h, "z": z, "Q": Q}
        return d, masks
    return d, None


def _cracks():
    rng = random.Random(77)
    out = [(2.5, 2.8, 1.5, 0.008, 0.04, 2.8), (-2.2, 2.8, 1.9, 0.006, 0.035, 0.9),
           (-0.95, 1.5, 1.0, 0.006, 0.032, 1.1), (1.05, 1.7, 0.5, 0.0055, 0.03, 2.1), (2.8, 1.6, 0.3, 0.0075, 0.04, 0.5), (-1.9, 1.4, 0.2, 0.005, 0.03, 3.3)]
    for i in range(8):
        z1 = rng.uniform(0.3, 1.5)
        out.append((rng.uniform(-3.14, 3.14), z1, z1 - rng.uniform(0.18, 0.5), rng.uniform(0.0025, 0.0042), rng.uniform(0.012, 0.022), rng.uniform(0, 6)))
    return out


CRACKS = _cracks()


# ---------------------------------------------------------------- the crown

# One wreath round the head: (angle from the nose through +X, tilt from upright in degrees, base radius, length, width, curl, colour, kind). Masses of different sizes, not a fan. GOLD, MOSS, BARE paint; the front's tall leaf is the largest.
GOLD, MOSS, BARE, OCHRE = 0, 1, 2, 3
CROWN = [
    # (send-back: the old wreath was mirrored leaf for leaf round an upright front leaf and from the 35-degree camera read as a lotus; a first lopsided try still did, because the upright middle leaf in a cup of others IS a lotus bud.
    # Now there's no middle: ten leaves, fewer and larger, a plume behind the head and a spray swept to the right and back, as if grown toward the morning; the front is open, so the band and its moss show; the left is low and short; the colours don't alternate)
    # (a second try with a central plume still made a bud: the plume now sweeps off to the back-right, and the leaves are narrower, fronds rather than petals)
    (2.3, 30.0, 0.08, 0.86, 0.34, 0.06, GOLD, 0),
    (1.8, 40.0, 0.1, 0.76, 0.33, 0.1, MOSS, 0),
    (2.85, 22.0, 0.1, 0.66, 0.32, 0.1, OCHRE, 0),
    (1.2, 50.0, 0.14, 0.62, 0.32, 0.16, GOLD, 0),
    (0.7, 58.0, 0.18, 0.5, 0.3, 0.2, OCHRE, 0),
    (-2.6, 38.0, 0.12, 0.56, 0.31, 0.14, MOSS, 0),
    (-1.7, 56.0, 0.18, 0.46, 0.3, 0.22, GOLD, 1),
    (-0.8, 64.0, 0.22, 0.38, 0.28, 0.26, MOSS, 0),
    (2.4, 64.0, 0.26, 0.46, 0.32, 0.3, MOSS, 0),
    (3.2, 58.0, 0.26, 0.44, 0.31, 0.3, GOLD, 0),
]
CROWN_Z = Z_BAND_TOP + 0.015


def _leaf_outline(t, broken=0):
    t = np.asarray(t, np.float64)
    w = np.where(t < 0.36, 0.42 + 0.58 * (t / 0.36) ** 0.85, np.clip((1.0 - t) / 0.64, 0.0, 1.0) ** 0.56)
    if broken:
        w = np.where(t > 0.78, w * (1.0 - _ss(0.78, 0.8, t)) + 0.32 * _ss(0.78, 0.8, t), w)
    return w


def leaf_mesh(i, high=False):
    """A carved leaf of the crown: a real thick form, folded along its midrib: edges proud on the outer face, a smooth back. Rings along it, a loop of outer and inner points across. Low: 6 points a ring. High: dense, with the midrib's V-cut, side veins and chewed edges."""
    az, tilt, r0, L, W, curl, colour, broken = CROWN[i]
    L, W = L * 0.92, W * 1.24
    tilt_r = math.radians(tilt)
    out = np.array((math.sin(az), math.cos(az), 0.0))
    up = np.array((0.0, 0.0, 1.0))
    a = math.cos(tilt_r) * up + math.sin(tilt_r) * out
    n0 = -math.sin(tilt_r) * up + math.cos(tilt_r) * out
    side = np.cross(a, n0)
    base = out * r0 + up * (CROWN_Z - 0.05 - 0.1 * (r0 - 0.13))
    rng = random.Random(40 + i)
    sway = rng.uniform(-0.05, 0.05)
    thick = 0.036 + 0.075 * W
    if high:
        ts = np.linspace(0.0, 1.0, 180)
        es = np.linspace(-1.0, 1.0, 81)
    else:
        ts = np.array((0.0, 0.2, 0.5, 0.8, 0.995))
        es = np.array((-1.0, -0.5, 0.0, 0.5, 1.0))
    # (a lens across, thin at the rim, no plank; cupped: the bud's leaves curl in round the head, the drooping ones arch over)
    cup = np.interp(tilt, [5.0, 40.0, 70.0], [0.1, 0.14, 0.3])
    verts, uvs = [], []
    for t in ts:
        w = float(_leaf_outline(t, broken)) * 0.5 * W
        c = base + a * (L * t) + n0 * (curl * L * t * t) + side * (sway * L * math.sin(math.pi * t))
        tan = a * L + n0 * (2.0 * curl * L * t) + side * (sway * L * math.pi * math.cos(math.pi * t))
        tan = tan / np.linalg.norm(tan)
        n = n0 - tan * float(n0 @ tan)
        n = n / np.linalg.norm(n)
        s = np.cross(tan, n)
        taper = 1.0 - 0.6 * t ** 1.6
        loop = []
        for e in es:
            bow = -cup * w * (e * e)
            loop.append((e, bow + thick * taper * (0.08 + 0.5 * (1.0 - e * e))))
        for e in es[::-1]:
            bow = -cup * w * (e * e)
            loop.append((e, bow - thick * taper * (0.08 + 0.42 * (1.0 - e * e) ** 0.8)))
        for k, (e, h) in enumerate(loop):
            verts.append(c + s * (e * w) + n * h)
            uvs.append((t * L, e * W * 0.5))
    nr, nl = len(ts), 2 * len(es)
    faces = []
    for i_r in range(nr - 1):
        for k in range(nl):
            k1 = (k + 1) % nl
            faces.append((i_r * nl + k, i_r * nl + k1, (i_r + 1) * nl + k1, (i_r + 1) * nl + k))
    faces.append(tuple(range(nl - 1, -1, -1)))
    faces.append(tuple((nr - 1) * nl + k for k in range(nl)))
    # a loop_uv per face corner
    loop_uv = []
    for f in faces:
        for vi in f:
            loop_uv.append(uvs[vi])
    ob = shapes.from_arrays(f"blade{i}", verts, faces, loop_uv=loop_uv, mat=SLOT, part=f"blade{i}")
    if high:
        leaf_high(ob, i, ts, es, W, L, thick, colour, nl, nr)
    return ob


def leaf_high(ob, i, ts, es, W, L, thick, colour, nl, nr):
    """The carving and paint of a crown leaf, on the dense grid: rib, veins, edge wear; the colour stays on the outer face between them, worn to bare at the rim. Paint on the back is thin: from above you look into the inner bunch's backs."""
    v = shapes.verts_of(ob)
    me = ob.data
    me.update()
    n = np.empty(len(v) * 3, np.float32)
    me.vertex_normals.foreach_get("vector", n)
    n = n.reshape(-1, 3)
    T = np.repeat(ts, nl)[: len(v)]
    k = np.tile(np.arange(nl), nr)[: len(v)]
    half = nl // 2
    E = np.where(k < half, es[np.minimum(k, half - 1)], es[::-1][np.minimum(np.maximum(k - half, 0), half - 1)])
    outer = k < half
    rib = np.exp(-((E / (0.035 + 0.035 * (1.0 - T))) ** 2)) * outer
    vq = T * 6.2 - np.abs(E) * 1.15
    vein = (1.0 - _ss(0.03, 0.09, np.abs((vq % 1.0) - 0.5))) * outer * (np.abs(E) > 0.08) * (np.abs(E) < 0.9) * _ss(0.02, 0.1, T)
    nz = Noise(11 + i)
    q = v.astype(np.float32)
    lumps = nz.fbm(q * 11.0, 3)
    grain = nz.fbm(np.stack([T * L * 6.0, E * 26.0 + 3 * i, T * 2.0], 1).astype(np.float32), 2)
    off = -0.026 * rib - 0.008 * vein + 0.0045 * lumps + 0.0024 * grain
    # the rim: chewed by weather
    rim = _ss(0.8, 1.0, np.abs(E))
    off = off - rim * np.clip(lumps * 2.4 + 0.3, 0.0, 1.0) * 0.008
    shapes.set_verts(ob, v + n * off[:, None])
    gold, moss, ochre = S(208, 160, 76), S(122, 128, 64), S(190, 130, 60)
    c_paint = {GOLD: gold, MOSS: moss, BARE: S(132, 118, 92), OCHRE: ochre}[colour]
    col = np.ones((len(v), 3), np.float32) * c_paint
    bare = np.maximum(rib, vein)
    amount = (1.0 - bare) * (1.0 - 0.3 * rim) * np.where(outer, 1.0, 0.6)
    if colour == BARE:
        amount = amount * 0.35
    PC.set_paint(ob, col, np.clip(amount, 0.0, 1.0), moss=np.ones(len(v), np.float32))


# ---------------------------------------------------------------- the plinth

ROUND_RING = [(a, r, s, sz) for a, r, s, sz in (
    (0.5, 0.5, 0.46, 0.46), (1.16, 0.49, 0.5, 0.54), (1.84, 0.5, 0.45, 0.46), (2.5, 0.49, 0.5, 0.56), (3.16, 0.5, 0.46, 0.48),
    (3.8, 0.49, 0.5, 0.56), (4.46, 0.5, 0.46, 0.48), (5.12, 0.49, 0.5, 0.54), (5.78, 0.5, 0.45, 0.46))]
UPPER = []
OFFER = (0.0, 0.9, 0.0)
OFFER_TOP = 0.27


def stones_spec():
    """(x, y, z, sx, sy, sz, seed, name)."""
    out = []
    for n, (a, r, s, sz) in enumerate(ROUND_RING):
        out.append((math.sin(a) * r, math.cos(a) * r, sz * 0.32, s, s * (0.86 + 0.2 * math.sin(n * 2.1)), sz, 11 + n, f"st{n}"))
    for n, (a, r, s, sz, lift) in enumerate(UPPER):
        out.append((math.sin(a) * r, math.cos(a) * r, lift, s, s * 0.9, sz, 31 + n, f"su{n}"))
    return out


def round_stone(sp, high=False, tris=76):
    x, y, z, sx, sy, sz, seed, name = sp
    ob = shapes.hull_rock((sx * 1.2, sy * 1.2, sz * 1.15), points=22, cuts=1, seed=seed, name=name, mat=SLOT, part=name, cut_depth=(0.03, 0.07))
    # (rounded by weather: hull, then subdivision surface; the game mesh keeps about 50 triangles and shades round)
    shapes.subdivide(ob, 1)
    shapes.subsurf(ob, 2)
    if high:
        shapes.subsurf(ob, 2)
        shapes.displace(ob, [{"kind": "fbm", "freq": 5.0, "amp": 0.016, "octaves": 2}, {"kind": "fbm", "freq": 26.0, "amp": 0.0035, "octaves": 3}, {"kind": "fbm", "freq": 90.0, "amp": 0.0011, "octaves": 2}], seed=seed)
    else:
        shapes.smooth_verts(ob, 6, 0.5)
        sdf.decimate(ob, tris)
        ob.data.shade_smooth()
    v = shapes.verts_of(ob)
    a = (seed * 1.37) % 6.28
    c, s = math.cos(a), math.sin(a)
    shapes.set_verts(ob, np.stack([v[:, 0] * c - v[:, 1] * s + x, v[:, 0] * s + v[:, 1] * c + y, v[:, 2] + z - sz * 0.5], 1))
    return ob


def plinth_mound(high=False):
    prof = [(0.0, -0.1), (0.64, -0.1), (0.62, 0.0), (0.54, 0.05), (0.42, 0.12), (0.0, 0.18)]
    ob = shapes.lathe(prof, 96 if high else 12, name="plinth", mat=SLOT, part="plinth", seed=6, wobble=0.05, wobble_freq=2.3)
    if high:
        shapes.subdivide(ob, 3)
        shapes.displace(ob, [{"kind": "fbm", "freq": 12.0, "amp": 0.012, "octaves": 3}], seed=4)
    return ob


def offering_parts(high):
    off = Vector(OFFER)
    stone = shapes.hull_rock((0.62, 0.44, 0.26), points=18, cuts=4, seed=33, name="offer", mat=SLOT, part="offer", cut_depth=(0.04, 0.09))
    shapes.subdivide(stone, 1)
    shapes.subsurf(stone, 2)
    if high:
        shapes.subsurf(stone, 2)
        shapes.displace(stone, [{"kind": "fbm", "freq": 7.0, "amp": 0.012, "octaves": 2}, {"kind": "fbm", "freq": 30.0, "amp": 0.003, "octaves": 3}, {"kind": "fbm", "freq": 100.0, "amp": 0.001, "octaves": 2}], seed=33)
    else:
        sdf.decimate(stone, 90)
        stone.data.shade_smooth()
    v = shapes.verts_of(stone)
    v[:, 1] += off.y
    v[:, 2] = -0.06 + (v[:, 2] - v[:, 2].min()) / (v[:, 2].max() - v[:, 2].min()) * (OFFER_TOP + 0.06)
    shapes.set_verts(stone, v)
    b0 = PC.bowl_parts((-0.1, off.y + 0.01, OFFER_TOP - 0.035), 0.095, 0.08, "obowl0", seed=5, high=high)
    return [stone] + b0


ARM = [(0.15, 0.0, 1.31), (0.31, 0.012, 1.4), (0.47, 0.0, 1.5), (0.61, 0.012, 1.565)]
HANG = (0.585, 0.0, 1.565)
G_S = 0.86
G_L = 0.08


def arm_parts(high):
    sec = shapes.circle_section(0.074, 28 if high else 6, 0.1, 7)
    arm = shapes.sweep(sec, ARM, scale=lambda t: 1.3 - 0.5 * t, name="arm", mat=SLOT, part="arm", path_subdiv=8 if high else 1)
    a = Vector(HANG)
    if high:
        shapes.displace(arm, [{"kind": "fbm", "freq": 16.0, "amp": 0.003, "octaves": 2}, {"kind": "fbm", "freq": 70.0, "amp": 0.0009, "octaves": 2}], seed=2)
        lash = shapes.rope_lashing(tuple(a), (0.92, 0.0, 0.36), 0.042, 5, 0.0095, seed=8, name="arm_lash", mat=SLOT, part="arm_lash", steps=24, sides=8, tails=0.0)
    else:
        lash = shapes.rope_collar(tuple(a), (0.92, 0.0, 0.36), 0.042, 5, 0.0095, seed=8, name="arm_lash", mat=SLOT, part="arm_lash", seg=8)
    return [arm, lash]


def polar_game(field, zs, thetas, rmax, tris, name, smooth=62.0):
    """The game mesh of a radial field: a dense polar grid, collapse-decimated (triangles go to the edges, the heightfield has no spikes), then one clean cut down the back for the unwrap."""
    ob = PC.polar_low(field, zs, thetas, rmax, name, rmin=0.02)
    sdf.decimate(ob, tris)
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    back = [f for f in bm.faces if f.calc_center_median().y < 0.02]
    geom = list({v for f in back for v in f.verts} | {e for f in back for e in f.edges} | set(back))
    res = bmesh.ops.bisect_plane(bm, geom=geom, dist=0.0005, plane_co=(0.0, 0.0, 0.0), plane_no=(1.0, 0.0, 0.0))
    for e in bm.edges:
        e.seam = False
    n_cut = 0
    for g in res["geom_cut"]:
        if isinstance(g, bmesh.types.BMEdge):
            g.seam = True
            n_cut += 1
    bmesh.ops.triangulate(bm, faces=[f for f in bm.faces if len(f.verts) > 3])
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    print(f"{name} low:", shapes.tri_count(ob), "tris; seam edges", n_cut)
    shapes.smooth_shade(ob, smooth)
    return ob


def log_low(tris=None):
    tris = int(ARGS.get("log-tris", tris or 2300))
    zs = np.concatenate([np.linspace(-0.42, -0.02, 6), np.linspace(0.0, 1.5, 90), np.linspace(1.51, 2.95, 240)])
    thetas = np.radians(np.concatenate([np.arange(-90.0, 90.0, 1.0), np.arange(90.0, 270.0, 3.0)]))
    return polar_game(lambda P: log_full(P, False, coarse=True)[0], zs, thetas, 0.72, tris, "log")


def totem_low():
    parts = [log_low()]
    parts += [leaf_mesh(i) for i in range(len(CROWN))]
    parts.append(plinth_mound())
    parts += [round_stone(s) for s in stones_spec()]
    parts += arm_parts(False)
    g_parts, glow = PC.gourd_parts(HANG, G_L, "gourd", scale=G_S, seed=4)
    parts += g_parts
    parts += offering_parts(False)
    return parts, glow


def totem_plan():
    parts = [{"name": "log", "center": [0, 0.01, 1.27], "size": [0.84, 0.84, 3.4], "attach": "ground", "material": SLOT, "tol": 0.4, "allow_primitive": True}]
    for i in range(len(CROWN)):
        parts.append({"name": f"blade{i}", "center": [0, 0, 3.15], "size": [0.3, 0.2, 0.55], "attach": "log", "tol": 3.0, "repeat": "blades"})
    parts.append({"name": "plinth", "center": [0, 0, 0.05], "size": [1.44, 1.44, 0.3], "attach": "ground", "material": SLOT, "tol": 0.3, "allow_primitive": True})
    for st in stones_spec():
        parts.append({"name": st[7], "center": [st[0], st[1], st[2]], "size": [st[3], st[4], st[5]], "attach": "plinth", "tol": 1.2, "repeat": "stones"})
    parts += [{"name": "arm", "center": [0.38, 0, 1.44], "size": [0.5, 0.14, 0.32], "attach": "log", "tol": 0.5},
              {"name": "arm_lash", "center": [0.585, 0, 1.565], "size": [0.11, 0.11, 0.1], "attach": "arm", "tol": 1.0},
              {"name": "gourd", "center": [0.585, 0, 1.3], "size": [0.26, 0.26, 0.36], "attach": "gourd_cap", "tol": 0.4},
              {"name": "gourd_cap", "center": [0.585, 0, 1.45], "size": [0.12, 0.12, 0.08], "attach": "gourd_rope", "tol": 0.6},
              {"name": "gourd_rope", "center": [0.585, 0, 1.5], "size": [0.02, 0.02, 0.12], "attach": "arm", "tol": 1.0},
              {"name": "gourd_cord", "center": [0.585, 0, 1.06], "size": [0.01, 0.01, 0.11], "attach": "gourd", "tol": 1.0},
              {"name": "gourd_bead", "center": [0.585, 0, 1.06], "size": [0.05, 0.05, 0.05], "attach": "gourd_cord", "tol": 0.6},
              {"name": "gourd_tassel", "center": [0.585, 0, 0.95], "size": [0.06, 0.06, 0.12], "attach": "gourd_cord", "tol": 0.8},
              {"name": "offer", "center": [0, 0.9, 0.14], "size": [0.62, 0.44, 0.26], "attach": "ground", "tol": 0.5},
              {"name": "obowl0", "center": [-0.1, 0.91, 0.27], "size": [0.2, 0.2, 0.09], "attach": "offer", "tol": 0.6},
              {"name": "obowl0_ember", "center": [-0.1, 0.91, 0.29], "size": [0.17, 0.17, 0.04], "attach": "obowl0", "tol": 1.0}]
    return {"asset": "totem_prayer", "kind": "totem", "budget_tris": [1000, 6200], "ground": {"sink_min": 0.01, "sink_max": 0.5}, "parts": parts, "thresholds": {}}


# ---------------------------------------------------------------- the high poly

def paint_log_high(ob):
    """Paint on the log's high poly, from the same fields as the geometry. It's old: the albedo pass wears it from what stands proud, so mostly the recesses keep it."""
    v = shapes.verts_of(ob).astype(np.float32)
    d, m = log_full(v, True, want_masks=True)
    n = len(v)
    col = np.tile(S(150, 104, 54), (n, 1))
    amt = np.zeros(n, np.float32)
    solid = np.zeros(n, np.float32)
    ember = np.zeros(n, np.float32)
    # the plant: its leaves in old colours, worn; the veins bare
    lid = m["leaf_id"]
    pal = [S(112, 118, 62), S(182, 122, 56), S(126, 122, 66), S(198, 150, 70)]
    for i in range(4):
        sel = np.array([LEAVES[k][6] == i for k in range(len(LEAVES))])
        mk = lid >= 0
        hit = np.zeros(n, bool)
        hit[mk] = sel[lid[mk]]
        col[hit] = pal[i]
    is_leaf = lid >= 0
    amt[is_leaf] = 0.95
    solid[is_leaf] = 1.0
    bare = is_leaf & ((m["rib"] > 0.4) | (m["vein"] > 0.5))
    amt[bare] = 0.0
    # the spiral: ochre down in its groove, a ghost of gold on the ridge
    gr = m["sp_groove"] > 0.4
    col[gr] = S(138, 88, 42)
    amt[gr] = 0.8
    solid[gr] = 1.0
    ridge = (m["sp_body"] > 0.004) & ~gr
    col[ridge] = S(178, 134, 72)
    amt[ridge] = 0.42
    solid[ridge] = 1.0
    gb = m["bk_groove"] > 0.4
    col[gb] = S(104, 66, 34)
    amt[gb] = 0.72
    solid[gb] = 1.0
    # the face
    head = m["head"]
    idx = np.where(m["mh"])[0]
    Q = m["Q"]

    def put(mask, c, a, s=1.0):
        i = idx[mask]
        col[i] = c
        amt[i] = a
        solid[i] = s

    front = Q[:, 1] > 0.02
    put(front & (head["eye"] > 0.25), S(30, 20, 14), 1.0, 1.0)
    put(front & (head["mouth"] > 0.25), S(32, 20, 14), 1.0, 1.0)
    put(front & (head["nostril"] > 0.3), S(36, 24, 16), 1.0, 1.0)
    put(front & (head["crack"] > 0.3), S(36, 24, 16), 1.0, 1.0)
    PC.set_paint(ob, col, amt, ember=ember, moss=solid)


def log_high():
    log = sdf.mesh(lambda P: log_full(P, True)[0], (-0.66, -0.66, -0.44), (0.66, 0.74, 3.02), float(ARGS.get("voxel", 0.0046)), name="log_high", mat=SLOT, part="log")
    paint_log_high(log)
    Vg = shapes.verts_of(log)
    me = log.data
    me.update()
    nor = np.empty(len(Vg) * 3, np.float32)
    me.vertex_normals.foreach_get("vector", nor)
    nor = nor.reshape(-1, 3).astype(np.float64)
    nz = Noise(5)
    P = Vg.astype(np.float32)
    th = np.arctan2(P[:, 0], P[:, 1])
    rho = np.hypot(P[:, 0], P[:, 1])
    # the wood's own surface: long grain, adze scoops on the plain parts; quieter on the face
    face = _ss(1.7, 1.85, P[:, 2]) * _ss(0.1, 0.25, P[:, 1]) * (1.0 - _ss(2.55, 2.68, P[:, 2]))
    k = 1.0 - 0.65 * face
    g1 = nz.fbm(np.stack([th * 16.0, rho * 24.0, P[:, 2] * 1.1], 1), 3)
    g2 = nz.fbm(np.stack([th * 34.0, rho * 40.0, P[:, 2] * 3.0], 1), 2)
    off = (0.0044 * g1 + 0.0013 * g2) * k
    sc = sdf.scoops(P, 70, 0.075, seed=3, region=((-0.5, -0.5, 0.1), (0.5, 0.5, 2.9)), depth=0.0075)
    off = off - sc * k
    shapes.set_verts(log, Vg + nor * off[:, None])
    return log


def totem_high():
    highs = [log_high()]
    highs += [leaf_mesh(i, True) for i in range(len(CROWN))]
    highs.append(plinth_mound(True))
    highs += [round_stone(s, True) for s in stones_spec()]
    highs += arm_parts(True)
    g_parts, _ = PC.gourd_parts(HANG, G_L, "gourd", scale=G_S, seed=4, high=True)
    base_z = HANG[2] - G_L - PC.GOURD_H * G_S
    PC.gourd_high_detail(g_parts[0], base_z, G_S)
    highs += g_parts
    highs += offering_parts(True)
    return highs


# ---------------------------------------------------------------- the page

KIND_LOG, KIND_LEAF, KIND_STONE, KIND_CLAY, KIND_EMBER, KIND_ROPE, KIND_GOURD, KIND_ARM, KIND_EARTH = 0, 1, 2, 3, 4, 5, 6, 7, 8


def kind_of(name):
    if name == "log":
        return KIND_LOG
    if name.startswith("blade"):
        return KIND_LEAF
    if name == "arm":
        return KIND_ARM
    if name == "plinth":
        return KIND_EARTH
    if name.startswith(("st", "su", "offer")):
        return KIND_STONE
    if name.endswith("_ember"):
        return KIND_EMBER
    if name.startswith("obowl"):
        return KIND_CLAY
    if name == "gourd":
        return KIND_GOURD
    if "bead" in name:
        return KIND_ARM
    return KIND_ROPE


DENSITY = (("log", 1.5), ("gourd_cap", 1.2), ("gourd", 1.5), ("arm", 1.0), ("blade", 0.95), ("su", 0.46), ("st", 0.46), ("plinth", 0.2), ("offer", 0.7), ("obowl", 0.8))


def paint_page(low, maps, maps_dir, faces=None):
    import asset_textures as tex
    size = PAGE
    met = bake.uv_coords(low, "met", size)
    zp = bake.uv_coords(low, "zp", size)
    xy = bake.uv_coords(low, "xy", size)
    z, pk = zp[..., 0], np.round(zp[..., 1]).astype(np.int32)
    kind = pk % 10
    x, y = xy[..., 0], xy[..., 1]
    curv = maps["curvature"]["array"]
    wear, cavity = bake.masks_from_curvature(curv)
    ao = np.clip(maps["ao"]["array"][..., 0], 0, 1)
    nobj = maps["nobj"] * 2.0 - 1.0
    up = nobj[..., 2]
    paint = np.clip(maps["paint"][..., :3], 0, 1)
    pm = maps["pmask"]
    p_amt, p_glow, p_solid = pm[..., 0], pm[..., 1], pm[..., 2]
    wood_p = os.path.join(INBOX, "props_r_wood_old", "wood_old.png")
    if not os.path.exists(wood_p):
        wood_p = os.path.join(INBOX, "props_06_wood_swatch", "wood_oak.png")
    wood, _, _, wood_h, _ = PC.sw(wood_p, 1024, 1.0)
    rock, _, _, rock_h, _ = PC.sw(os.path.join(lib.TEXTURES, "vegetation", "rock_field.png"), 1024, 1.4)
    clay, _, _, _, _ = PC.sw(os.path.join(INBOX, "foundation_swatch_test", "fired_clay.png"), 1024, 0.8, (0.75, -0.06, 0.03))
    gourd, _, _, _, _ = PC.sw(os.path.join(INBOX, "props_11_gourd_swatch", "gourd_skin.png"), 1024, 0.4)
    weave, _, _, _, _ = PC.sw(os.path.join(INBOX, "props_07_weave_swatch", "weave_wicker.png"), 1024, 0.4)
    moss_tex = img.load(os.path.join(lib.TEXTURES, "vegetation", "moss_surface.png"))[..., :3]
    H, W = z.shape
    lin = np.zeros((H, W, 3), np.float32)
    rough = np.full((H, W), 0.9, np.float32)
    th = np.arctan2(x, y)
    m_log = kind == KIND_LOG
    m_leaf = kind == KIND_LEAF
    m_arm = kind == KIND_ARM
    m_wood = m_log | m_leaf | m_arm
    # ---- the wood: the GPT swatch's own colour and grain, keyed to the world: silver where weather bleached it, warm where it's sheltered
    cyl = np.stack([th * 0.36 % 1.0, z], -1)
    u_met, v_met = met[..., 0], met[..., 1]
    uv_w = np.where(m_log[..., None], cyl, np.stack([v_met * 0.9 + 0.31 * u_met, u_met * 0.9 + 0.17 * x], -1))
    w_c = img.to_lin(bake.sample_tiled(wood, uv_w, (1.0, 1.0))[..., :3])
    w_h = bake.sample_tiled(wood_h[..., None], uv_w, (1.0, 1.0))[..., 0]
    # (a second, far larger read of the same swatch: patches of tone a stride across)
    big = bake.sample_tiled(img.luma(wood)[..., None], np.stack([th * 0.11 % 1.0, z * 0.22], -1), (1.0, 1.0))[..., 0]
    big = (big - float(np.mean(big[m_log] if m_log.any() else big))) * 3.2
    y_n = img.luma(w_c)[..., None]
    y_n = y_n / max(float(np.mean(y_n[m_wood])), 1e-3)
    tone = S(*[float(c) for c in ARGS.get("wood", "178,152,122").split(",")])
    hue = np.clip(w_c / np.maximum(img.luma(w_c)[..., None], 1e-3), 0.0, 4.0) ** 0.5
    base = tone * (0.42 + 0.58 * y_n) * hue
    base = base * (1.0 + 0.5 * np.clip(big, -0.6, 0.6))[..., None]
    lin[m_wood] = base[m_wood]
    # bleached by the sky on what faces up and on the sun's shoulders
    bleach = _ss(0.05, 0.85, up)[..., None] * 0.46
    lin = np.where(m_wood[..., None], lin * (1 - bleach) + S(182, 170, 150) * (0.7 + 0.3 * y_n) * bleach, lin)
    # warm heartwood where it's sheltered: the cuts go honey before they go dark
    shelter = np.clip((0.8 - ao) * 2.0, 0.0, 1.0)[..., None] * np.where(m_leaf, 0.3, 0.7)[..., None]
    lin = np.where(m_wood[..., None], lin * (1 - shelter) + S(128, 84, 44) * (0.55 + 0.45 * y_n) * shelter, lin)
    # ---- paint: only what's left of it
    keep = np.clip(p_amt * (0.5 + 1.4 * cavity - 1.25 * wear + (w_h - 0.5) * 2.2), 0.0, 1.0)
    # (solid paint: laid on thick, it flakes in the grain instead of rubbing off from the high spots)
    flake = _ss(0.26, 0.44, w_h + (y_n[..., 0] - 1.0) * 0.5)
    flake = np.where(m_leaf, _ss(0.14, 0.32, w_h + (y_n[..., 0] - 1.0) * 0.5), flake)  # (the crown carries the asset's colour: more of it is left)
    solid_keep = p_amt * flake * (1.0 - 0.75 * np.clip(wear, 0.0, 1.0))
    keep = np.where(p_solid > 0.5, solid_keep, keep) * (m_wood | (kind == KIND_GOURD))
    k_paint = keep[..., None] * 0.92
    lin = np.where(m_wood[..., None], lin * (1 - k_paint) + paint * (0.72 + 0.34 * y_n) * k_paint, lin)
    # ---- the face: the concept itself, projected along the sculpt's own mapping, so its planes lie on the relief cut from the same numbers. Keyed to the world: less orange, and to the wood's value.
    Pw = np.stack([x, y, z], -1).reshape(-1, 3).astype(np.float32)
    Qh = to_head(warp(Pw)).reshape(H, W, 3)
    if faces:
        # (the gate totems: each asset's texels into its own scaled head, away from the others on the page: zp's part holds the asset, and PC.tag gave x, y in the asset's frame before the offset)
        Wp = warp(Pw)
        no_face = np.ones(H * W, bool)
        for k_, off_, s_, z0_, *rest_ in faces:
            no_face[(pk // 10).reshape(-1) == k_] = False
        Qh.reshape(-1, 3)[no_face, 1] = -9.0  # (the assets without a face: nothing projects on them)
        for k_, off_, s_, z0_, *rest_ in faces:
            sel = (pk // 10).reshape(-1) == k_
            Qq = Wp[sel].copy()
            Qq[:, 0] /= s_
            Qq[:, 1] /= s_
            Qq[:, 2] = (Qq[:, 2] - z0_) / s_ + Z_CHIN
            Qh.reshape(-1, 3)[sel] = to_head(Qq)
    def _concept(path):
        f_a = img.load(path)[..., :3]
        fh, fw = f_a.shape[:2]
        f_px = (FACE_PX0 - Qh[..., 0] / FACE_SX) / fw
        f_py = (Z_BAND_TOP - Qh[..., 2]) / FACE_SZ / fh
        f_rgb = img.to_lin(bake.sample_tiled(f_a, np.stack([f_px, 1.0 - f_py], -1), (1.0, 1.0))[..., :3])
        # (the concept's plain grey round the jaw and the top: not wood)
        sat = f_a.max(-1) - f_a.min(-1)
        grey = img.blur(((sat < 0.05) & (np.abs(f_a.mean(-1) - 0.5) < 0.09)).astype(np.float32)[..., None], 10.0, wrap=False)[..., 0]
        return f_rgb, bake.sample_tiled(grey[..., None], np.stack([f_px, 1.0 - f_py], -1), (1.0, 1.0))[..., 0]

    f_rgb, grey_s = _concept(os.path.join(INBOX, "props_r_totem_face", "totem_face.png"))
    for k_, path_ in FACE_IMAGES.items():
        sel_ = ((pk // 10) == k_).reshape(H, W)
        r_, g_ = _concept(path_)
        f_rgb = np.where(sel_[..., None], r_, f_rgb)
        grey_s = np.where(sel_, g_, grey_s)
    f_w = _ss(0.09, 0.2, Qh[..., 1]) * _ss(Z_CHIN - 0.03, Z_CHIN + 0.02, Qh[..., 2]) * _ss(Z_BAND_TOP + 0.01, Z_BAND_TOP - 0.02, Qh[..., 2]) * (1.0 - _ss(0.31, 0.365, np.abs(Qh[..., 0])))
    f_w = f_w * (1.0 - _ss(0.35, 0.7, grey_s)) * m_log
    f_y = img.luma(f_rgb)[..., None]
    f_mean = float(np.mean(f_y[f_w > 0.5])) if (f_w > 0.5).any() else 0.2
    f_c = f_y + (f_rgb - f_y) * float(ARGS.get("face-sat", 0.88))
    # (real relief makes its own shadows, and the concept's pale flecks went to frost under the sky: pull the values in)
    f_y2 = f_mean * (np.maximum(f_y, 1e-4) / f_mean) ** float(ARGS.get("face-con", 0.72))
    f_c = f_c * (f_y2 / np.maximum(f_y, 1e-4)) * np.array((1.05, 0.99, 0.9), np.float32) * (float(np.mean(img.luma(lin)[m_log])) / f_mean) ** 0.9 * float(ARGS.get("face-gain", 0.94))
    lin = np.where(m_log[..., None], lin * (1.0 - f_w[..., None] * 0.94) + f_c * (f_w[..., None] * 0.94), lin)
    # the sculpt's own masks at each texel: what the face needs in order to read at 40 m and not stare: lids in the same value as what's round them, a strong long line for the closed eye, a level mouth without a dark lip
    global CHAR
    CHAR = {}
    _fy, fm = face_y(Qh[..., 0].ravel(), Qh[..., 2].ravel(), True)
    for k_, ch_ in FACE_CHARS.items():
        # (props wave 2: each gate face's masks from its own character: her mouth sits higher)
        sel_ = ((pk // 10) == k_).ravel()
        if sel_.any():
            CHAR = ch_
            _f2, fm2 = face_y(Qh[..., 0].ravel()[sel_], Qh[..., 2].ravel()[sel_], True)
            for key_ in ("lid", "line", "eye", "lips", "socket"):
                fm[key_] = np.asarray(fm[key_], np.float64).copy() if np.ndim(fm[key_]) else fm[key_]
                fm[key_][sel_] = fm2[key_]
    CHAR = {}
    f_lid = (fm["lid"].reshape(H, W) * f_w)[..., None]
    LIDK = 0.1 if GATE_EYES else 0.34
    lin = lin * (1.0 - LIDK * f_lid) * (1.0 + np.array((0.08, -0.01, -0.12), np.float32) * f_lid)  # (warm: under the blue sky a neutral lid went grey-green)
    # (a soft wash under the lid's edge carries the closed eye further than the cut can)
    f_low = _ss(0.03, 0.0, np.abs(Qh[..., 2] - fm["line"].reshape(H, W) + 0.012)) * f_w * (fm["lid"].reshape(H, W) > 0.02)
    lin = lin * (1.0 - (0.15 if GATE_EYES else 0.4) * f_low[..., None])
    f_eye = np.clip(fm["eye"].reshape(H, W) * 1.5, 0.0, 1.0)[..., None] * f_w[..., None]
    lin = lin * (1.0 - 0.8 * f_eye) + S(30, 20, 14) * (0.8 * f_eye)
    if EYE_WASH > 0.0:
        f_soc = (fm["socket"].reshape(H, W) * f_w)[..., None]
        lin = lin * (1.0 + 0.8 * f_soc)
        lin = lin * (1.0 - 0.42 * (fm["lid"].reshape(H, W) * f_w)[..., None])  # (no pale lid: the same wood as round it)
        f_wash = (np.exp(-(((Qh[..., 2] - fm["line"].reshape(H, W)) / EYE_WASH) ** 2)) * (fm["lid"].reshape(H, W) > 0.02) * f_w)[..., None]
        lin = lin * (1.0 - 0.78 * f_wash) + S(34, 24, 16) * (0.78 * f_wash)
    f_lip = (fm["lips"].reshape(H, W) * f_w)[..., None]
    lin = lin * (1.0 + 0.3 * f_lip)
    # ---- dirt and depth
    pale = S(190, 170, 140)
    k = np.clip(wear * 0.42 * (0.5 + w_h) * (1.0 - 0.6 * f_w), 0.0, 0.55)[..., None]
    lin = np.where(m_wood[..., None], lin * (1 - k) + pale * k, lin)
    grime = np.clip(cavity * 0.7 * (1.0 - 0.6 * keep) * (1.0 - 0.35 * f_w) * (1.0 - 0.5 * (p_solid * m_log)), 0.0, 0.8)[..., None]
    lin = np.where(m_wood[..., None], lin * (1 - grime) + S(44, 30, 20) * grime, lin)
    # the value groups that have to carry the face at 40 m: real occlusion, painted in as old soot and damp
    deep = np.clip((0.55 - ao) * 2.2, 0.0, 1.0)[..., None]
    deep = deep * np.where(m_leaf, 0.35, 1.0)[..., None] * (1.0 - 0.55 * f_w[..., None]) * (1.0 - 0.6 * (p_solid * m_log)[..., None])
    lin = np.where(m_wood[..., None], lin * (1 - deep * 0.72) + S(30, 20, 14) * (deep * 0.72), lin)
    # rain stains running down from what overhangs: long, dark, in the grain
    streak = bake.sample_tiled(img.luma(wood)[..., None], np.stack([th * 1.1 % 1.0, z * 0.16], -1), (1.0, 1.0))[..., 0]
    streak = np.clip((float(np.median(streak[m_log] if m_log.any() else streak)) - streak) * 7.0, 0.0, 1.0)
    below = np.exp(-np.maximum(z - 1.2, 0.0) * 0.0) * (_ss(1.25, 1.6, z) * (1.0 - _ss(1.55, 1.68, z)) + 0.7 * _ss(2.35, 2.55, z) * (1.0 - _ss(2.6, 2.7, z)) + 0.5 * (1.0 - _ss(0.3, 0.75, z)))
    st = (streak * (0.35 + 0.65 * below) * np.clip(1.0 - up * 3.0, 0.0, 1.0) * m_log * 0.42)[..., None]
    lin = lin * (1 - st) + S(46, 38, 30) * st
    # ---- moss on the wood's tops: the band, the brow, the shoulders of the locks, the crown's lower leaves' hollows
    mk_n = bake.sample_tiled(img.luma(moss_tex)[..., None], np.stack([x, y + z * 0.6], -1) * 1.2, (1.0, 1.0))[..., 0]
    mk_n = (mk_n - float(np.mean(mk_n))) * 3.5 + 0.5
    moss_w = _ss(0.28, 0.72, up) * _ss(0.42, 0.72, mk_n) * m_wood * (0.45 + 0.55 * _ss(0.2, 0.5, cavity + (1.0 - ao)))
    moss_w = moss_w * np.where(m_leaf, _ss(3.1, 2.98, z) * 0.7, 1.0) * (z > 0.1)
    mc = img.to_lin(bake.sample_tiled(moss_tex, np.stack([x, y], -1) * 1.6, (1.0, 1.0))[..., :3])
    mc = mc * 0.28 + S(92, 92, 48) * (0.6 + 0.8 * img.luma(mc)[..., None])
    lin = lin * (1 - moss_w[..., None] * 0.9) + mc * (moss_w[..., None] * 0.9)
    # the mound of moss the crown grows from, thick, in its own light
    dome_m = (_ss(Z_BAND_TOP + 0.015, Z_BAND_TOP + 0.09, Qh[..., 2] + (mk_n - 0.5) * 0.12) * m_log * (Qh[..., 1] > -8.0))[..., None]
    for k_, off_, s_, z0_, *rest_ in faces or ():
        if rest_ and not rest_[0]:
            dome_m = dome_m * ((pk // 10) != k_)[..., None]  # (the plank goes on above its face: no moss mound)
    lin = lin * (1 - dome_m) + (mc * 0.65 + S(88, 84, 44) * (0.5 + 0.9 * (mk_n[..., None] - 0.2))) * dome_m
    # ---- stone
    m_st = kind == KIND_STONE
    if m_st.any():
        a = np.where(np.abs(nobj[..., 0]) > np.abs(nobj[..., 1]), y, x)
        st_uv = np.stack([a, z + x * 0.3], -1)
        top = up > 0.65
        st_uv = np.where(top[..., None], np.stack([x, y], -1), st_uv)
        c = bake.sample_tiled(rock, st_uv, 1.4)[..., :3]
        c_l = img.to_lin(c)
        c_y = img.luma(c_l)[..., None]
        c_m = float(np.mean(c_y[m_st]))
        bigs = bake.sample_tiled(img.luma(rock)[..., None], np.stack([x * 0.3 + 0.2 * z, y * 0.3], -1), 1.4)[..., 0]
        bigs = np.clip((bigs - float(np.mean(bigs[m_st]))) * 4.0, -0.5, 0.5)[..., None]
        lin[m_st] = (S(186, 162, 128) * (0.5 + 0.5 * c_y / max(c_m, 1e-3)) * (1.0 + 0.5 * bigs))[m_st]
        rock_n = bake.sample_tiled(rock_h[..., None], st_uv, 1.4)[..., 0]
        # (send-back: the moss was thin. Cushions over the tops and down into the joints, broken by a large blotch so stones differ)
        cush = bake.sample_tiled(img.luma(rock)[..., None], np.stack([x * 0.45 + 0.3, y * 0.45 - 0.2], -1), 1.4)[..., 0]
        mk = np.clip((_ss(0.1, 0.75, up) * 1.15 + (1.0 - ao) * 0.7) * np.clip((rock_n - 0.3) * 3.2 + (cush - 0.5) * 2.5, 0.0, 1.0), 0.0, 1.0)
        mc2 = img.to_lin(bake.sample_tiled(moss_tex, st_uv, 0.7)[..., :3])
        mc2 = mc2 * 0.34 + S(96, 102, 52) * (0.6 + 0.8 * img.luma(mc2)[..., None])
        lin = np.where(m_st[..., None], lin * (1 - mk[..., None] * 0.92) + mc2 * (mk[..., None] * 0.92), lin)
        lich = np.clip((rock_n - 0.6) * 10.0, 0.0, 1.0) * _ss(0.0, 0.6, up) * (1.0 - mk)
        lin = np.where(m_st[..., None], lin * (1 - lich[..., None] * 0.5) + S(176, 152, 84) * (lich[..., None] * 0.5), lin)
        g2 = np.clip(cavity * 0.5 + np.clip(0.6 - ao, 0, 1) * 1.1, 0.0, 0.75)[..., None]
        lin = np.where(m_st[..., None], lin * (1 - g2) + S(30, 26, 22) * g2, lin)
        rough[m_st] = 0.94
    # ---- the earth under the stones
    m_ea = kind == KIND_EARTH
    if m_ea.any():
        e_c = img.to_lin(bake.sample_tiled(moss_tex, np.stack([x, y], -1) * 0.9, (1.0, 1.0))[..., :3]) * 0.3 + S(98, 88, 58) * (0.6 + 0.8 * img.luma(img.to_lin(bake.sample_tiled(moss_tex, np.stack([x, y], -1) * 0.9, (1.0, 1.0))[..., :3]))[..., None])
        lin[m_ea] = e_c[m_ea]
    # ---- clay
    m_cl = kind == KIND_CLAY
    if m_cl.any():
        c = img.to_lin(bake.sample_tiled(clay, np.stack([u_met, v_met], -1), 0.8)[..., :3]) * np.array((1.0, 0.86, 0.68), np.float32)
        lin[m_cl] = c[m_cl]
        wr = np.clip(wear * 0.6, 0.0, 0.8)[..., None]
        lin = np.where(m_cl[..., None], lin * (1 - wr) + S(204, 164, 124) * wr, lin)
        lin = np.where(m_cl[..., None], lin * (0.45 + 0.55 * np.clip(ao * 1.2, 0, 1))[..., None], lin)
        rough[m_cl] = 0.8
    # ---- embers
    m_e = kind == KIND_EMBER
    glow = np.zeros_like(z)
    if m_e.any():
        n_ = bake.sample_tiled(img.luma(clay)[..., None], np.stack([u_met, v_met], -1) * 3.0, 0.8)[..., 0]
        crack = np.clip((n_ - float(np.median(n_[m_e]))) * 7.0 + 0.5, 0.0, 1.0)
        lin = np.where(m_e[..., None], S(26, 20, 18) * (1.0 - crack[..., None]) + S(120, 42, 14) * crack[..., None], lin)
        glow = np.where(m_e, 0.32 + 0.68 * crack, glow)
        rough[m_e] = 1.0
    # ---- rope
    m_r = kind == KIND_ROPE
    if m_r.any():
        c = img.to_lin(bake.sample_tiled(weave, np.stack([u_met, v_met], -1) * 2.5, 0.4)[..., :3])
        lin[m_r] = (S(170, 136, 92) * (0.5 + 1.1 * img.luma(c)[..., None]))[m_r]
        rough[m_r] = 0.92
    # ---- the gourd
    m_g = kind == KIND_GOURD
    if m_g.any():
        gc = img.to_lin(bake.sample_tiled(gourd, np.stack([u_met, v_met], -1), 0.4)[..., :3])
        gc = gc * 0.4 + S(150, 106, 60) * (0.5 + 0.5 * img.luma(gc)[..., None] / max(float(img.luma(gc).mean()), 1e-3)) * 0.6
        wind = p_amt[..., None]
        gcw = gc * (1 - wind * 0.95) + paint * (wind * 0.95)
        wr = np.clip(wear * 0.5, 0.0, 0.7)[..., None]
        gcw = gcw * (1 - wr) + S(206, 180, 132) * wr
        gcw = gcw * (1.0 - np.clip(cavity * 0.6, 0, 0.7))[..., None]
        lin = np.where(m_g[..., None], gcw, lin)
        rough[m_g] = 0.7 + 0.2 * p_amt[m_g]
        glow = np.maximum(glow, np.where(m_g, p_glow, 0.0))
    # ---- foot: earth splash
    foot = np.clip(1.0 - np.maximum(z, 0.0) / 0.26, 0.0, 1.0) ** 1.5 * np.clip(0.55 + (w_h - 0.45) * 1.4, 0.0, 1.0) * (m_wood | m_st)
    lin = lin * (1 - foot[..., None] * 0.55) + S(66, 54, 42) * (foot[..., None] * 0.55)
    r_w = 0.9 + (w_h - 0.5) * 0.14 - keep * 0.1
    rough = np.where(m_wood, np.clip(r_w, 0.55, 1.0), rough)
    albedo = img.to_srgb(np.clip(lin, 0, 1))
    print("albedo range:", tex.albedo_range(albedo))
    alb_path = os.path.join(maps_dir, SLOT + ".png")
    img.save(alb_path, albedo)
    orm_path = os.path.join(maps_dir, SLOT + "_orm.png")
    n2, a2, r2 = PC.clean_page(maps["normal"]["array"][..., :3], np.clip(np.where(kind == KIND_ROPE, 0.45 + 0.55 * ao, ao * 0.82 + 0.18), 0, 1), rough)
    bake.pack_orm(a2, r2, np.clip(glow, 0, 1), orm_path)
    n_path = os.path.join(maps_dir, SLOT + "_n.png")
    img.save(n_path, n2)
    return alb_path, n_path, orm_path


def weigh_density(low, part_names, margin):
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


def remove_hidden(low):
    bm = bmesh.new()
    bm.from_mesh(low.data)
    kill = [f for f in bm.faces if max(v.co.z for v in f.verts) < -0.05]
    n = len(kill)
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    bm.to_mesh(low.data)
    bm.free()
    low.data.update()
    return n


def form_views():
    """Clay of the whole high form, in under a minute."""
    os.makedirs(OUT, exist_ok=True)
    lib.reset()
    vox = float(ARGS.get("voxel", 0.0065))
    lo_z = 1.72 if "head" in ARGS else -0.1
    h = sdf.mesh(lambda P: log_full(P, True)[0], (-0.66, -0.66, lo_z), (0.66, 0.74, 3.02), vox, name="log_high", mat=SLOT, part="log")
    print("tris", shapes.tri_count(h))
    obs = [h]
    if "full" in ARGS:
        obs += [leaf_mesh(i, True) for i in range(len(CROWN))]
        obs += [round_stone(s) for s in stones_spec()]
        obs += arm_parts(False) + PC.gourd_parts(HANG, G_L, "gourd", scale=G_S, seed=4)[0] + offering_parts(False)
    views = (("front", 0, 0), ("game", 0, 35), ("high", 0, 50), ("q", 35, 28), ("side", 90, 8), ("back", 180, 25), ("backq", 140, 30), ("face", 0, 25))
    only = ARGS.get("views", "")
    for tag_, az, el in views:
        if only and tag_ not in only.split(","):
            continue
        rig.render_view(obs, os.path.join(OUT, f"form_{tag_}.png"), az=az, el=el, res=int(ARGS.get("res", 900)), samples=24)


def fast_low():
    """The game mesh and its report, in seconds."""
    os.makedirs(OUT, exist_ok=True)
    lib.reset()
    parts, glow = totem_low()
    rep = report.check(parts, totem_plan(), out=os.path.join(OUT, "totem_report.json"))
    print("report", rep["pass"], rep["failed"])
    print("tris", sum(shapes.tri_count(o) for o in parts), {o.get("part", o.name)[:5]: shapes.tri_count(o) for o in parts if o.get("part", o.name) in ("log", "blade0", "st0", "offer", "arm", "gourd", "plinth")})
    print("bounds", shapes.bounds(parts))
    for tag_, az, el in (("front", 0, 0), ("game", 0, 35), ("q", 35, 28), ("back", 180, 25)):
        rig.render_view(parts, os.path.join(OUT, f"low_{tag_}.png"), az=az, el=el, res=800, samples=16)


def main():
    t0 = time.time()
    if "form" in ARGS:
        form_views()
        return
    if "fast" in ARGS:
        fast_low()
        return
    os.makedirs(OUT, exist_ok=True)
    lib.reset()
    parts, glow = totem_low()
    rep = report.check(parts, totem_plan(), out=os.path.join(OUT, "totem_report.json"))
    results = {"report": {"pass": rep["pass"], "failed": rep["failed"], "tris": sum(shapes.tri_count(o) for o in parts)}}
    lib.reset()
    t_parts, t_glow = totem_low()
    for o in t_parts:
        PC.tag(o, 0, kind_of(o.get("part", o.name)))
    for o in t_parts:
        me = o.data
        ca = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
        fill = np.ones(len(me.vertices) * 4, np.float32)
        fill[3::4] = 0.6 if o.get("part", o.name).startswith("gourd") else 0.0
        ca.data.foreach_set("color", fill)
    part_names = []
    for o in t_parts:
        part_names.append(o.get("part", o.name))
        at = o.data.attributes.new("part_id", "INT", "FACE")
        at.data.foreach_set("value", np.full(len(o.data.polygons), len(part_names) - 1, np.int32))
    low = shapes.join(t_parts, "page")
    shapes.triangulate(low)
    print("hidden faces removed:", remove_hidden(low))
    shapes.smooth_shade(low, 62.0)
    lay = low.data.uv_layers.new(name="UVMap")
    low.data.uv_layers.active = lay
    lay.active_render = True
    st = uv.unwrap(low, seams=False, margin=0.004 * 2048 / PAGE, pack=False)
    print("page uv, shapes:", st)
    results["uv_shapes"] = st
    st = weigh_density(low, part_names, margin=0.004 * 2048 / PAGE)
    print("page uv:", st)
    print(f"low {shapes.tri_count(low)} tris; {time.time() - t0:.0f} s")
    highs = totem_high()
    print(f"high {sum(shapes.tri_count(h) for h in highs)} tris; {time.time() - t0:.0f} s")
    for h in highs:
        if "paint" not in h.data.color_attributes:
            PC.set_paint(h, np.zeros((len(h.data.vertices), 3), np.float32), np.zeros(len(h.data.vertices), np.float32))
    highs = [shapes.join(highs, "all_high")]
    maps_dir = os.path.join(OUT, "maps")
    os.makedirs(maps_dir, exist_ok=True)
    sc = bpy.context.scene
    sc.world = sc.world or bpy.data.worlds.new("_w")
    sc.world.light_settings.distance = 0.9
    ext, ray = 0.04, 0.13
    maps = bake.bake_maps(low, highs, PAGE, ("normal", "ao", "curvature"), maps_dir, "page", ao_samples=AO_SAMPLES, extrusion=ext, ray=ray, margin=8)
    maps["nobj"] = bake.bake_one(low, highs, "NORMAL", PAGE, 1, ext, ray, 8, normal_space="OBJECT")[..., :3]
    for attr in ("paint", "pmask"):
        em = bake.emit_attribute_material(attr)
        maps[attr] = bake.bake_one(low, highs, "EMIT", PAGE, 1, ext, ray, 8, high_materials=em)
        bpy.data.materials.remove(em)
    print(f"bakes {time.time() - t0:.0f} s")
    alb, nor, orm = paint_page(low, maps, maps_dir)
    low.data.materials.clear()
    for m in [m for m in bpy.data.materials if m.name.startswith(SLOT)]:
        m.name = "_old_" + m.name
    mat = export.pbr_material(SLOT, alb, nor, orm)
    low.data.materials.append(mat)
    for h in highs:
        shapes.remove(h)
    for lay_name in ("met", "zp", "xy"):
        uv.drop_layer(low, lay_name)
    low.data.attributes.remove(low.data.attributes["asset_id"])
    low.data.attributes.remove(low.data.attributes["part_id"])
    low.name = "totem_prayer"
    install = "no-install" not in ARGS
    glb_dir = os.path.join(OUT, "glb")
    os.makedirs(glb_dir, exist_ok=True)
    if install:
        for src, name, nrm in ((alb, SLOT + ".png", False), (nor, SLOT + "_n.png", True), (orm, SLOT + "_orm.png", False)):
            dst = os.path.join(TEX_OUT, name)
            shutil.copyfile(src, dst)
            export.texture_import_settings(dst, normal=nrm)
    if "sheets" in ARGS:
        c = os.path.join(INBOX, "props_r_totem_turn", "totem_turn2.png")
        numbers = rig.critique_sheet([low], os.path.join(OUT, "totem_prayer_sheet.png"), "TOTEM_PRAYER", c if os.path.exists(c) else None, rubric=rig.RUBRICS["prop"])
        results["sheet"] = {"concept": numbers.get("concept"), "value": numbers.get("value")}
    for az, el, tg in ((0, 24, "front"), (35, 24, "q"), (180, 24, "back"), (90, 12, "side")):
        rig.render_view([low], os.path.join(OUT, f"totem_{tg}.png"), az=az, el=el, res=1000)
    # the far version: same page
    far = export.make_far(low, int(ARGS.get("far-tris", 620)), "far_src")
    off = Vector(OFFER)
    lamps = [export.to_godot(off + Vector((-0.1, 0.01, OFFER_TOP + 0.08)))]
    flowers = shapes.join([pa_common.heap((OFFER[0] + 0.17, OFFER[1] + 0.02, 0.0), 0.15, 0.24, n_green=3, n_flower=5, seed=8, name="totem_cards", height=(0.15, 0.22)),
                           pa_common.heap((-0.6, 0.42, 0.0), 0.13, 0.18, n_green=3, n_flower=3, seed=12, name="totem_foot", height=(0.18, 0.26), kinds=("pink", "white", "gold")),
                           pa_common.heap((0.62, 0.18, 0.0), 0.12, 0.16, n_green=2, n_flower=3, seed=14, name="totem_foot2", height=(0.16, 0.24), kinds=("pink", "white", "gold"))], "totem_cards")
    dst_dir = MODELS if install else glb_dir
    m = export.kit_piece([low, flowers, export.contact_card([(0.0, 0.0, 0.5), (OFFER[0], OFFER[1], 0.26)], spread=2.2)], "totem_prayer", dst_dir)
    m.update({"radius": 1.1, "footprint": 0.55, "height": 3.68, "lanterns": [export.to_godot(t_glow)], "lamps": lamps, "offering": export.to_godot(off)})
    mf = export.kit_piece([far, export.contact_card([(0.0, 0.0, 0.5), (OFFER[0], OFFER[1], 0.26)], spread=2.2, segments=8)], "totem_prayer_far", dst_dir)  # (send-back: its contact ring too, or at 80 m it stood on the grass like a cut-out)
    meta = {"totem_prayer": m, "totem_prayer_far": mf}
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
