"""The gate totems and the build totem, props rollout (wave 2): `totem_round`, `totem_plank`, `totem_build`, on their own 2048 page `pa_gate` (albedo, normal, ORM; ORM.b is the build totem's lantern). The prayer totem's method (pa_totem.py): its sculpted face, scaled, in real relief and with the concept projected through the same mapping; its crown leaves; its wood. Their old versions wore a painted tiki on a tube.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\village\\pa_gate_totems.py -- [--form] [--no-install] [--page=1024 --ao=24] [--out=build/props/gate]

The two stand either side of the lane into a site (`Village`: `totem_round` on the left, `totem_plank` on the right, facing out along the lane). Concept: art/inbox/props_r_totem_pair.
"""
import json
import math
import os
import shutil
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), "tools"))

import bmesh  # noqa: E402
import bpy  # noqa: E402
import numpy as np  # noqa: E402

import lib  # noqa: E402
from lib import bake, compat, export, img, report, rig, sdf, shapes, uv  # noqa: E402
from site_common import Noise  # noqa: E402
import pa_carved as PC  # noqa: E402
import pa_totem as T  # noqa: E402
from pa_totem import _ss, S  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/props/gate"))
SLOT = "pa_gate"
PAGE = int(ARGS.get("page", 2048))
AO_SAMPLES = int(ARGS.get("ao", 64))
INBOX = os.path.join(lib.ROOT, "art", "inbox")
TEX_OUT = os.path.join(lib.TEXTURES, "village")
MODELS = os.path.join(lib.ROOT, "game", "assets", "models", "village")
T.SLOT = SLOT
T.EYE_WASH = 0.0  # (send-back: the wash and darker lids didn't cure the stare; the eyes are now their own sculpt and concept)
T.GATE_EYES = True
# (wave 2: the two faces were near twins. Each is its own person now, from its own concept: the round totem the grandfather, the plank the young mother)
T.FACE_IMAGES = {0: os.path.join(INBOX, "props_r2_face_round", "face_elder.png"), 1: os.path.join(INBOX, "props_r2_face_plank", "face_maiden.png")}
ELDER = {"furrows": 1.0, "crows": 1.0, "hollow": 0.024, "fold": 1.7, "beard": 1.0, "brow": 1.35, "corner": 0.05, "mouth_w": 0.86, "band": "rope"}
MAIDEN = {"cheeks": 0.026, "fold": 0.15, "crack": 0.0, "nose": 0.74, "nose_h": 0.7, "nose_dz": 0.028, "mouth_dz": 0.08, "mouth_w": 0.8, "corner": 0.026, "chin_z": 2.085, "chin_s": 0.62, "jaw_z": 2.0, "chin_cut": 1.99, "brow": 0.6, "band": "leaves"}
T.FACE_CHARS = {0: ELDER, 1: MAIDEN}
T.ARGS.setdefault("face-sat", "0.6")  # (wave 2: the new concepts are oranger than the old wood: from the lane her face read orange on a grey post)
T.ARGS.setdefault("face-gain", "0.9")
PC.SLOT = SLOT

# ---- the mapping into the prayer totem's head: s, and the world height of its chin
RS, RZ = 0.78, 2.72  # round
PS, PZ = 0.72, 2.28  # plank
ASSETS = ["totem_round", "totem_plank", "totem_build"]
ROUND_R = 0.272


def to_q(W, s, z0):
    Q = W.copy()
    Q[:, 0] = W[:, 0] / s
    Q[:, 1] = W[:, 1] / s
    Q[:, 2] = (W[:, 2] - z0) / s + T.Z_CHIN
    return T.to_head(Q)


def head_d(Q, s, fine, char=None):
    """The prayer totem's head from its chin to its band, in world metres; the band is its top here (each totem finishes it its own way)."""
    T.CHAR = char or {}
    hd, m = T.head_field(Q, fine=fine)
    T.CHAR = {}
    rx, ry = T.head_section(Q[:, 2])
    be = ((np.abs(Q[:, 0]) / (rx + 0.03)) ** 2.6 + (np.abs(Q[:, 1]) / (ry + 0.03)) ** 2.6) ** (1.0 / 2.6)
    ph = np.arctan2(Q[:, 0], Q[:, 1])
    lo = T.Z_BAND + 0.012 * np.sin(ph * 5.0 + 0.7) + 0.006 * np.sin(ph * 13.0)
    hi = T.Z_BAND_TOP + 0.014 * np.sin(ph * 4.0 + 2.1) + 0.006 * np.sin(ph * 11.0 + 1.0)
    style = (char or {}).get("band")
    radial = (be - 1.0) * np.minimum(rx, ry) - 0.006 * np.sin(ph * 7.0 + 0.4)
    if style:
        zt = np.clip((Q[:, 2] - lo) / np.maximum(hi - lo, 1e-3), 0.0, 1.0)
        arc = ph * np.minimum(rx, ry)
        if style == "rope":
            # (wave 2, the grandfather: a thick twisted cord, round in section, its strands laid at 40 degrees)
            radial = radial - 0.022 * np.sqrt(np.clip(1.0 - (2.0 * zt - 1.0) ** 2, 0.0, 1.0)) + 0.012
            if fine:
                lay = ((arc + (Q[:, 2] - lo) * 1.2) / 0.06) % 1.0
                radial = radial + 0.014 * _ss(0.32, 0.0, np.minimum(lay, 1.0 - lay))
        else:
            # (wave 2, the young mother: a circlet of small overlapping leaves, pointing away from the brow's middle)
            q = (np.abs(arc) / 0.052) % 1.0
            lz = 0.5 + 0.22 * np.where(((np.abs(arc) / 0.052).astype(np.int32) % 2) == 0, 1.0, -1.0)
            leaf = np.clip(1.0 - ((q - 0.55) / 0.62) ** 2 - ((zt - lz) / (0.34 * (1.0 - q * 0.6))) ** 2, 0.0, 1.0) ** 0.5
            radial = radial + 0.01 - 0.02 * leaf
            if fine:
                radial = radial + 0.004 * leaf * np.exp(-(((zt - lz) / 0.05) ** 2))
    band = sdf.smax(radial, np.maximum(lo - Q[:, 2], Q[:, 2] - hi), 0.012)
    hd = np.minimum(hd, band)
    hd = sdf.smax(hd, (char or {}).get("chin_cut", T.Z_CHIN) - Q[:, 2], 0.01)  # (wave 2: under her small chin the board shows, not the old jaw's block)
    hd = sdf.smax(hd, Q[:, 2] - (T.Z_BAND_TOP + 0.26 - 1.4 * (Q[:, 0] ** 2 + Q[:, 1] ** 2)), 0.02)
    return hd * s, m


LEAF_R = [(0.0, 0.6, 0.0, 1.92, 0.36, 0.05, 3), (0.08, 0.7, 0.42, 1.56, 0.3, 0.046, 1), (-0.08, 0.7, -0.42, 1.56, 0.3, 0.046, 1), (0.1, 0.44, 0.56, 1.06, 0.3, 0.042, 0), (-0.1, 0.44, -0.56, 1.06, 0.3, 0.042, 2)]


def paint_masks(masks, rise, leaf_id, rib, vein, g0, b0, g1, b1):
    masks.update({"leaf_id": leaf_id, "rib": rib, "vein": vein, "groove": g0 * (b0 > 0.002) + g1 * (b1 > 0.002), "disc": np.maximum(b0, b1)})


def plants(u, z, rt, rise, coarse, leaves, zr):
    n = len(u)
    leaf_id = np.full(n, -1, np.int32)
    rib_all = np.zeros(n, np.float32)
    vein_all = np.zeros(n, np.float32)
    mz = (z > zr[0]) & (z < zr[1])
    if mz.any():
        ui, zi, rti = u[mz], z[mz], rt[mz]
        rr = np.zeros(len(ui), np.float32)
        li = np.full(len(ui), -1, np.int32)
        ri = np.zeros(len(ui), np.float32)
        vi = np.zeros(len(ui), np.float32)
        for k, leaf in reversed(list(enumerate(leaves))):
            rs, rb, vn, ins = T.leaf_rel(ui, zi, rti, leaf)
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
    return rise, leaf_id, rib_all, vein_all


def round_field(P, detail=False, coarse=False, masks=None):
    W = T.warp(P)
    x, y, z = W[:, 0], W[:, 1], W[:, 2]
    th = np.arctan2(x, y) % (2 * math.pi)
    r = np.hypot(x, y / 0.97)
    rt = ROUND_R + 0.012 * _ss(2.0, 2.7, z) + 0.1 * (1.0 - _ss(0.0, 0.6, z)) ** 2
    root = (1.0 - _ss(0.0, 0.62, z)) ** 1.4
    rise = -0.008 * np.abs(np.cos(th * 5.5 + 0.4 + 0.5 * np.sin(z * 2.1))) ** 0.8
    h, comb = T.lock_field(th, z * 0.76)
    rise += 0.04 * h * (1.0 + 1.6 * root)
    if not coarse:
        rise -= 0.01 * comb * (h > 0.15) * _ss(0.8, 1.3, z)
    u = (((th + math.pi) % (2 * math.pi)) - math.pi) * rt
    rise, leaf_id, rib, vein = plants(u, z, rt, rise, coarse, LEAF_R, (0.3, 2.0))
    # (wave 2: the front spiral moved down and smaller: his beard comes down the post over where it was)
    b0, g0 = T.spiral_rel(th, z, rt, 2.04, 0.2, 0.0, 0.045, 0.07, 0.045)
    # his beard, carried on down the log from the chin in long wavy strands to a point
    bz_ = np.clip((z - (RZ - 0.42)) / 0.42, 0.0, 1.0)
    bw_ = 0.04 + 0.2 * bz_ ** 0.7
    ub = np.abs(u) / bw_
    bea = np.sqrt(np.clip(1.0 - ub * ub, 0.0, 1.0)) * (z > RZ - 0.42) * _ss(RZ + 0.22, RZ - 0.02, z)  # (it comes out of the face's beard: no ledge under the chin)
    rise = np.where(bea > 0.01, np.maximum(rise, 0.042 * bea ** 0.6), rise)
    if not coarse:
        # (wave 2b: as the face's beard: wandering spacing, a depth per strand, partings into locks, instead of one even sine)
        uw = -u / (0.5 + 0.5 * bz_)  # (u runs the other way round the log from the face's x)
        pf = uw / 0.034 + 0.35 * np.sin(uw * 21.0 + 1.3) + 0.3 * np.sin(z * 14.0 + uw * 6.0) + 0.012 * np.sin(z * 22.0) / 0.034
        wav = np.abs(np.sin(pf * math.pi))
        dep = 0.006 + 0.007 * ((np.sin(np.floor(pf) * 12.9898 + 4.1) * 43758.5453) % 1.0)
        part = np.abs(np.sin(pf * math.pi / 2.7 + 0.7))
        rise -= bea * (dep * _ss(0.55, 0.0, wav) + 0.008 * _ss(0.22, 0.0, part))
    b1, g1 = T.spiral_rel(th, z, rt, 1.0, 0.16, math.pi, 0.032, 0.058, 0.034, -1.0)
    rise = np.where(b0 > 0.002, np.maximum(rise * 0.2, b0), rise)
    rise = np.where(b1 > 0.002, np.maximum(rise * 0.2, b1), rise)
    if not coarse:
        rise -= 0.042 * g0 * (b0 > 0.002) + 0.03 * g1 * (b1 > 0.002)
    d = (r - (rt + rise)) * 0.86
    d = np.maximum(d, -0.42 - z)
    d = np.maximum(d, z - (RZ + 0.42))
    mh = z > RZ - 0.1
    Q = to_q(W[mh], RS, RZ)
    hd, hm = head_d(Q, RS, not coarse, ELDER)
    th_h = np.arctan2(Q[:, 0], Q[:, 1]) % (2 * math.pi)
    hh, cc = T.lock_field(th_h, Q[:, 2])
    hair = hh * _ss(0.15, 0.08, Q[:, 1])
    hd = hd - 0.04 * hair
    if not coarse:
        hd = hd + 0.009 * cc * (hair > 0.2)
    d[mh] = sdf.smin(d[mh], hd, 0.014)
    if detail:
        d = cut(d, x, y, z, RCRACKS)
    if masks is not None:
        paint_masks(masks, rise, leaf_id, rib, vein, g0, b0, g1, b1)
        masks.update({"head": hm, "mh": mh, "Q": Q})
    return d


def cut(d, x, y, z, cracks):
    ca = np.arctan2(x, y)
    rho = np.maximum(np.hypot(x, y), 0.05)
    for a, z1, z0, w, depth, ph in cracks:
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
    return d


RCRACKS = [(2.5, 3.3, 1.9, 0.008, 0.04, 2.8), (-2.2, 3.1, 2.0, 0.006, 0.035, 0.9), (1.2, 1.9, 0.9, 0.0055, 0.03, 2.1), (-1.0, 1.7, 0.7, 0.006, 0.032, 1.1), (2.9, 1.4, 0.4, 0.0075, 0.04, 0.5)]
PL_W, PL_D = 0.29, 0.17
DISC_Z, DISC_R = 3.72, 0.44
VINE_LEAVES = [(0.86, 1.0), (1.18, -1.0), (1.5, 1.0), (1.8, -1.0)]


def plank_field(P, detail=False, coarse=False, masks=None):
    W = T.warp(P)
    x, y, z = W[:, 0], W[:, 1], W[:, 2]
    n = len(x)
    fl = 0.06 * (1.0 - _ss(0.0, 0.45, z)) ** 2
    hw = PL_W + fl - 0.018 * _ss(0.5, 3.3, z) + 0.004 * np.sin(z * 3.3)
    hd_ = PL_D + fl * 0.8
    # chewed edges: only in the bake
    if not coarse:
        nz = Noise(31)
        ed = nz.fbm(np.stack([z * 7.0, x * 2.0, y * 3.0], 1).astype(np.float32), 3)
        hw = hw + 0.007 * ed
    rise = np.zeros(n, np.float32)
    # the vine, front and back: a stem wandering on the board, with its ground cut back
    leaf_any = np.zeros(n, bool)
    rib_all = np.zeros(n, np.float32)
    vein_all = np.zeros(n, np.float32)
    vine_all = np.zeros(n, np.float32)
    for side_, zlo, zhi, amp in ((1.0, 0.6, 2.06, 0.11), (-1.0, 0.5, 3.1, 0.14)):
        here = (y * side_) > 0.0
        cx = amp * np.sin(z * 3.3 + 0.5 * side_) * side_
        s_ = np.abs(x - cx)
        live = _ss(zlo - 0.02, zlo + 0.06, z) * _ss(zhi + 0.06, zhi - 0.04, z) * here
        w_ = 0.03 * (1.0 - 0.3 * _ss(zlo, zhi, z))
        rise -= 0.011 * np.exp(-((s_ / (w_ * 2.2)) ** 2)) * live
        vine = np.sqrt(np.clip(1.0 - (s_ / w_) ** 2, 0.0, 1.0)) ** 0.55 * live
        rise = np.where(vine > 0.01, np.maximum(rise, 0.028 * vine), rise)
        vine_all = np.maximum(vine_all, vine)
        for z0, sg in VINE_LEAVES if side_ > 0 else [(z_ * 1.5 - 0.2, -s2) for z_, s2 in VINE_LEAVES]:
            cx0 = float(amp * math.sin(z0 * 3.3 + 0.5 * side_) * side_)
            leaf = (cx0 + sg * 0.012, z0, cx0 + sg * 0.25, z0 + 0.19, 0.16, 0.036, 0)
            mz = (np.abs(z - z0 - 0.1) < 0.24) & here
            if not mz.any():
                continue
            rs, rb, vn, ins = T.leaf_rel(x[mz], z[mz], np.full(int(mz.sum()), 50.0), leaf)
            rise[mz] = np.where(ins, np.maximum(rise[mz], rs), rise[mz])
            if not coarse:
                rise[mz] -= 0.012 * rb + 0.004 * vn
            leaf_any[mz] = leaf_any[mz] | ins
            rib_all[mz] = np.maximum(rib_all[mz], rb)
            vein_all[mz] = np.maximum(vein_all[mz], vn)
    # the two leaves that hold up the disc, in relief, front and back
    for side_ in (1.0, -1.0):
        here = (y * side_) > 0.0
        mz = (z > 3.0) & (z < 3.36) & here
        for sg in (1.0, -1.0):
            leaf = (sg * 0.01, 3.03, sg * 0.255, 3.27, 0.165, 0.042, 0)
            if mz.any():
                rs, rb, vn, ins = T.leaf_rel(x[mz], z[mz], np.full(int(mz.sum()), 50.0), leaf)
                rise[mz] = np.where(ins, np.maximum(rise[mz], rs), rise[mz])
                if not coarse:
                    rise[mz] -= 0.012 * rb + 0.004 * vn
                leaf_any[mz] = leaf_any[mz] | ins
                rib_all[mz] = np.maximum(rib_all[mz], rb)
                vein_all[mz] = np.maximum(vein_all[mz], vn)
    # the board, soft edged
    qx = np.abs(x) - hw
    qy = np.abs(y) - (hd_ + rise)
    k_ = 0.022
    d = np.minimum(np.maximum(qx, qy), 0.0) + np.hypot(np.maximum(qx + k_, 0.0), np.maximum(qy + k_, 0.0)) - k_
    d = d * 0.88
    d = np.maximum(d, -0.42 - z)
    d = np.maximum(d, z - (DISC_Z - DISC_R + 0.05))
    zh0, zh1 = PZ + (MAIDEN["chin_cut"] - T.Z_CHIN) * PS + 0.004, PZ + (T.Z_BAND_TOP - T.Z_CHIN) * PS - 0.03
    in_head = (z > zh0) & (z < zh1)
    d = np.where(in_head, np.maximum(d, y - 0.03), d)
    # the face, standing proud of the board's front, under its own band
    mh = z > PZ - 0.1
    Q = to_q(W[mh], PS, PZ)
    hd, hm = head_d(Q, PS, not coarse, MAIDEN)
    hd = np.maximum(hd, -y[mh] - (PL_D - 0.012))  # (flat behind: it's a relief, not a head)
    d[mh] = sdf.smin(d[mh], hd, 0.012)
    # (wave 2: her two braids, from under the circlet past the jaw down the board, plaited: alternating lobes)
    for sx_ in (-1.0, 1.0):
        zb = np.clip((PZ + 0.6 - z) / 1.0, 0.0, 1.0)
        lob = (z - (PZ + 0.6)) / 0.058
        xc = sx_ * (0.238 - 0.03 * zb) + 0.011 * np.sin(lob * math.pi)
        rb = (0.036 - 0.012 * zb) * (0.78 + 0.22 * np.abs(np.cos(lob * math.pi))) if not coarse else (0.034 - 0.012 * zb)
        rb = rb * (0.35 + 0.65 * _ss(PZ + 0.64, PZ + 0.52, z))  # (they come out from under the circlet, no cut ends)
        tube = np.hypot(x - xc, (y - (PL_D + 0.012)) * 1.25) - rb
        tube = np.maximum(tube, np.maximum(z - (PZ + 0.62), (PZ - 0.42) - z))
        d = sdf.smin(d, tube, 0.01)
    # the sun disc on top, a spiral in both faces, its back a smaller heart
    rho = np.hypot(x, z - DISC_Z)
    phi = np.arctan2(z - DISC_Z, x)
    thick = 0.15 - 0.035 * (rho / DISC_R) ** 2
    body = sdf.smax(rho - DISC_R, np.abs(y) - thick, 0.016)
    d = np.minimum(d, body)
    # (send-back: a regular spiral of even grooves read as a dartboard. Hand-cut: the pitch wanders, the grooves are worn shallow in patches, a chunk is gone from the rim, a split runs in from the edge)
    rho_w = rho + 0.011 * np.sin(phi * 3.0 + 1.3) + 0.006 * np.sin(rho * 31.0 + phi * 2.0)
    q = (rho_w - 0.012) / (0.082 + 0.012 * np.sin(rho * 9.0 + 0.4)) - phi * np.where(y > 0.0, 1.0, -1.0) / (2 * math.pi)
    fq = np.abs((q % 1.0) - 0.5) * 2.0
    worn = 0.55 + 0.45 * _ss(-0.6, 0.4, np.sin(phi * 2.3 + rho * 7.0 + 0.8) + 0.5 * np.sin(phi * 5.1 - 1.0))
    gr = (1.0 - _ss(0.34, 0.8, fq)) * (rho < DISC_R - 0.022) * (rho > 0.018) * worn
    chip = np.hypot(x - DISC_R * math.cos(0.55), z - DISC_Z - DISC_R * math.sin(0.55)) - (0.075 + 0.02 * np.sin(y * 40.0 + x * 25.0))
    d = sdf.smax(d, -chip, 0.012) if not coarse else np.maximum(d, -chip)
    split = np.abs((z - DISC_Z) - 0.18 * (x + 0.05) - 0.01 * np.sin(x * 37.0)) - 0.006 * _ss(-0.12, -0.44, x)
    if not coarse:
        d = np.where((rho < DISC_R + 0.02) & (x < -0.1) & (z > DISC_Z - DISC_R), np.maximum(d, -split), d)
    if not coarse:
        g_ = (np.abs(y) - (thick - 0.04 * gr))
        d = np.where((rho < DISC_R + 0.01) & (z > DISC_Z - DISC_R - 0.02), np.maximum(d, np.where(gr > 0.02, g_, d)), d)
    if detail:
        d = cut(d, x, y, z, PCRACKS)
    if masks is not None:
        masks.update({"leaf_id": np.where(leaf_any, 0, -1), "rib": rib_all, "vein": vein_all, "groove": gr * (rho < DISC_R), "disc": (rho < DISC_R) * 1.0, "vine": vine_all, "head": hm, "mh": mh, "Q": Q})
    return d


# ---- the build totem: no face (the village's faces pray; this one marks out work): a plain hewn post with bands of chevrons and a small crown, a bundle of stakes tied to it, a ring of marking stakes, a lantern
BUILD_TOP = 2.5
BCRACKS = [(2.1, 2.45, 1.5, 0.006, 0.03, 0.4), (-1.2, 2.2, 1.0, 0.0055, 0.03, 1.9), (0.5, 1.5, 0.5, 0.0045, 0.022, 2.7), (-2.6, 1.3, 0.3, 0.005, 0.024, 3.3)]
B_BANDS = ((0.92, 1.26), (1.56, 2.02))


def build_field(P, detail=False, coarse=False, masks=None):
    W = T.warp(P)
    x, y, z = W[:, 0], W[:, 1], W[:, 2]
    th = np.arctan2(x, y)
    r = np.hypot(x, y)
    rt = 0.175 + 0.07 * (1.0 - _ss(0.0, 0.5, z)) ** 2 - 0.018 * _ss(0.4, 2.4, z)
    rise = -0.005 * np.abs(np.cos(th * 3.5 + 0.4 + 0.3 * np.sin(z * 1.7))) ** 0.8
    rise += (1.0 - _ss(0.0, 0.34, z)) ** 1.4 * 0.024 * np.cos(5.0 * th + 0.4)
    band = np.zeros_like(z)
    groove = np.zeros_like(z)
    for z0, z1 in B_BANDS:
        inb = (z > z0) & (z < z1)
        band = np.maximum(band, _ss(z0, z0 + 0.012, z) * _ss(z1, z1 - 0.012, z))
        tri = np.abs(((th / (2 * math.pi) * 8.0) % 1.0) - 0.5) * 2.0
        q = ((z - z0) / 0.102 + tri * 0.9) % 1.0
        gr = (1.0 - _ss(0.15, 0.4, np.abs(q - 0.5))) * inb
        groove = np.maximum(groove, gr)
    rise += 0.016 * band
    if not coarse:
        rise -= 0.026 * groove
    d = (r - (rt + rise)) * 0.88
    d = np.maximum(d, -0.4 - z)
    # the top: a domed head, hewn; the crown stands on it
    d = sdf.smax(d, z - (BUILD_TOP + 0.05 - 2.4 * (x * x + y * y)), 0.012)
    if detail:
        d = cut(d, x, y, z, BCRACKS)
    if masks is not None:
        n = len(z)
        masks.update({"leaf_id": np.full(n, -1, np.int32), "rib": np.zeros(n), "vein": np.zeros(n), "groove": groove, "disc": band, "vine": np.zeros(n)})
    return d


B_CROWN = [(a, t, r * 0.8, L * 0.9, W * 0.92, c, col, b) for a, t, r, L, W, c, col, b in (
    (0.0, 7.0, 0.05, 0.62, 0.34, 0.05, T.GOLD, 0), (3.0, 11.0, 0.05, 0.54, 0.32, 0.07, T.OCHRE, 0), (1.5, 26.0, 0.07, 0.5, 0.3, 0.14, T.MOSS, 0), (-1.55, 24.0, 0.07, 0.52, 0.3, 0.14, T.GOLD, 0),
    (0.8, 40.0, 0.11, 0.42, 0.28, 0.2, T.OCHRE, 0), (-0.85, 38.0, 0.11, 0.42, 0.28, 0.2, T.MOSS, 0), (2.2, 44.0, 0.11, 0.42, 0.28, 0.22, T.GOLD, 0), (-2.25, 46.0, 0.11, 0.4, 0.27, 0.22, T.OCHRE, 1))]
B_ARM = [(-0.1, 0.0, 2.15), (-0.28, 0.02, 2.22), (-0.45, 0.03, 2.27), (-0.6, 0.05, 2.285)]
B_HANG = (-0.56, 0.05, 2.27)
B_STAKES = [(math.cos(0.4 + k * 2 * math.pi / 7 + 0.1 * math.sin(k * 2.3)) * (0.86 + 0.04 * math.sin(k * 1.7)), math.sin(0.4 + k * 2 * math.pi / 7 + 0.1 * math.sin(k * 2.3)) * (0.86 + 0.04 * math.sin(k * 1.7)), 0.62 + 0.3 * abs(math.sin(k * 1.3)), 0.4 + k * 2 * math.pi / 7) for k in range(7)]
B_STONES = [(math.cos(a) * r, math.sin(a) * r, sz * 0.3, s, s * 0.88, sz, 240 + k, f"st{k}") for k, (a, r, s, sz) in enumerate(((0.9, 0.34, 0.3, 0.28), (2.6, 0.34, 0.28, 0.24), (4.0, 0.35, 0.3, 0.27), (5.4, 0.34, 0.26, 0.22)))]


def build_parts(high):
    """Low or high: [post..., crown..., arm, lashes, gourd, stakes, the bundle, stones]; (parts, glow)."""
    if high:
        parts = [high_log(build_field, (-0.34, -0.34, -0.42), (0.34, 0.34, BUILD_TOP + 0.1), float(ARGS.get("voxel-b", 0.0036)))]
    else:
        zs = np.concatenate([np.linspace(-0.4, 0.0, 4), np.linspace(0.02, BUILD_TOP + 0.06, 130)])
        parts = [T.polar_game(lambda P: build_field(P, False, coarse=True), zs, np.radians(np.arange(-180.0, 180.0, 3.0)), 0.34, int(ARGS.get("build-tris", 620)), "log")]
    parts += crown(B_CROWN, BUILD_TOP + 0.03, high=high)
    arm = shapes.sweep(shapes.circle_section(0.048, 22 if high else 6, 0.1, 3), B_ARM, scale=lambda t: 1.15 - 0.3 * t, name="arm", mat=SLOT, part="arm", path_subdiv=8 if high else 1)
    if high:
        shapes.displace(arm, [{"kind": "fbm", "freq": 16.0, "amp": 0.003, "octaves": 2}, {"kind": "fbm", "freq": 70.0, "amp": 0.0009, "octaves": 2}], seed=2)
    parts.append(arm)
    lash_fn = shapes.rope_lashing if high else shapes.rope_collar
    kw = dict(steps=24, sides=8, tails=0.0) if high else dict(seg=14)
    parts.append(lash_fn((-0.54, 0.05, 2.28), (1, 0.05, 0.1), 0.036, 4, 0.0075, seed=4, name="lash_a", mat=SLOT, part="lash_a", **kw))
    # the bundle of stakes tied to the post
    for k in range(4):
        a = -0.9 + k * 0.2
        foot = (math.cos(a) * 0.3, math.sin(a) * 0.3, -0.06)
        top = (math.cos(a) * 0.205, math.sin(a) * 0.205, 1.42 + 0.1 * math.sin(k * 2.1))
        st = shapes.sweep(shapes.circle_section(0.024, 12 if high else 4, 0.14, k), [foot, tuple(0.5 * (np.array(foot) + np.array(top))), top], scale=lambda t: 1.0 - 0.3 * t, name=f"armb{k}", mat=SLOT, part=f"armb{k}", path_subdiv=4 if high else 0)
        parts.append(st)
    parts.append(lash_fn((0.05, -0.04, 0.9), (0, 0, 1), 0.232, 5, 0.0075, seed=8, name="lash_b", mat=SLOT, part="lash_b", **kw))
    # the marking stakes
    for k, (sx, sy, h_, a) in enumerate(B_STAKES):
        tip = (sx + math.cos(a) * 0.05, sy + math.sin(a) * 0.05, h_)
        st = shapes.sweep(shapes.circle_section(0.031, 12 if high else 4, 0.16, 20 + k), [(sx, sy, -0.24), (sx + math.cos(a) * 0.02, sy + math.sin(a) * 0.02, 0.3), tip], scale=lambda t: 1.0 - 0.3 * t, name=f"arms{k}", mat=SLOT, part=f"arms{k}", path_subdiv=4 if high else 0)
        if high:
            shapes.displace(st, [{"kind": "fbm", "freq": 40.0, "amp": 0.0015, "octaves": 2}], seed=k)
        parts.append(st)
    g_parts, glow = PC.gourd_parts(B_HANG, 0.16, "gourd", scale=0.74, seed=4, high=high)
    if high:
        PC.gourd_high_detail(g_parts[0], B_HANG[2] - 0.16 - PC.GOURD_H * 0.74, 0.74)
    parts += g_parts
    parts += [T.round_stone(s, high) for s in B_STONES]
    return parts, glow


def build_ribbons():
    import random as _r
    import veg_common as vc
    import vk
    from mathutils import Vector
    rng = _r.Random(311)
    kit = vk.Kit("totem_build")
    g = kit.geo
    tints = [(0.86, 0.6, 0.34), (0.56, 0.6, 0.36), (0.84, 0.76, 0.56)]
    for k, (sx, sy, h_, a_) in enumerate(B_STAKES):
        d = Vector((math.cos(a_), math.sin(a_), 0))
        vk.ribbon(g, Vector((sx, sy, h_ - 0.09)) + d * 0.05, Vector((d.x * 0.2, d.y * 0.2, -1)), rng.uniform(0.22, 0.36), 0.055, kit.m("ribbon"), rng, tint=tints[k % 3])
    return vc.to_object(g, "build_ribbons")


PCRACKS = [(1.25, 3.3, 2.6, 0.0065, 0.04, 0.7), (2.6, 3.4, 1.4, 0.008, 0.045, 2.1), (-0.6, 1.9, 0.6, 0.007, 0.04, 1.3), (-2.3, 2.4, 0.8, 0.006, 0.03, 2.9)]
R_CROWN = [
    (0.02, 7.0, 0.07, 0.62, 0.36, 0.05, T.GOLD, 0), (3.1, 10.0, 0.07, 0.56, 0.34, 0.07, T.GOLD, 0), (1.55, 22.0, 0.08, 0.52, 0.32, 0.12, T.MOSS, 0), (-1.6, 20.0, 0.08, 0.52, 0.32, 0.12, T.OCHRE, 0),
    (0.84, 30.0, 0.12, 0.46, 0.32, 0.14, T.MOSS, 0), (-0.88, 28.0, 0.12, 0.48, 0.33, 0.14, T.OCHRE, 0), (2.2, 42.0, 0.14, 0.44, 0.32, 0.2, T.OCHRE, 0), (-2.3, 46.0, 0.14, 0.42, 0.31, 0.22, T.GOLD, 1), (2.9, 44.0, 0.14, 0.44, 0.32, 0.2, T.MOSS, 0),
    (1.4, 56.0, 0.2, 0.36, 0.27, 0.26, T.GOLD, 0), (-1.42, 58.0, 0.2, 0.34, 0.27, 0.26, T.MOSS, 0),
]
R_CROWN = [(a, t, r * 1.3, L * 1.3, W * 1.26, c, col, b) for a, t, r, L, W, c, col, b in R_CROWN]
# (send-back: that mirrored wreath read as a lotus from the village camera, as the prayer totem's did. Now the prayer totem's new swept spray, mirrored (the round totem stands on the lane's other side), smaller)
R_CROWN = [(-a, t, r * 0.85 * 1.3, L * 0.74 * 1.3, W * 1.26, c, col, b) for a, t, r, L, W, c, col, b in T.CROWN if not -1.9 < a < -0.5]  # (and one-sided: on a log this narrow a full ring is a flower whatever its leaves do)
PL_LEAVES = []
R_STONES = [(math.sin(a) * r, math.cos(a) * r, sz * 0.32, s, s * 0.88, sz, 200 + k, f"st{k}") for k, (a, r, s, sz) in enumerate(((0.6, 0.42, 0.46, 0.46), (1.9, 0.44, 0.42, 0.4), (3.2, 0.42, 0.46, 0.48), (4.5, 0.44, 0.42, 0.42), (5.5, 0.44, 0.44, 0.4)))]
P_STONES = [(x, y, sz * 0.32, s, s * 0.88, sz, 220 + k, f"st{k}") for k, (x, y, s, sz) in enumerate(((0.44, 0.16, 0.44, 0.44), (-0.44, 0.13, 0.4, 0.4), (0.22, -0.3, 0.4, 0.34), (-0.3, -0.29, 0.44, 0.38)))]


def crown(table, z, name_at=0, high=False):
    old = T.CROWN, T.CROWN_Z
    T.CROWN, T.CROWN_Z = table, z
    out = []
    for i in range(len(table)):
        out.append(T.leaf_mesh(i, high))
    T.CROWN, T.CROWN_Z = old
    return out


def plank_leaf(i, high):
    """The two leaves under the disc lie along the plank's shoulders."""
    old = T.CROWN, T.CROWN_Z
    T.CROWN, T.CROWN_Z = PL_LEAVES, DISC_Z - 0.3
    ob = T.leaf_mesh(i, high)
    T.CROWN, T.CROWN_Z = old
    return ob


def low_parts(a):
    if a == "totem_build":
        return build_parts(False)[0]
    if a == "totem_round":
        zs = np.concatenate([np.linspace(-0.42, 0.0, 5), np.linspace(0.02, 2.65, 130), np.linspace(2.67, 3.74, 200)])
        thetas = np.radians(np.concatenate([np.arange(-90.0, 90.0, 1.2), np.arange(90.0, 270.0, 3.5)]))
        parts = [T.polar_game(lambda P: round_field(P, False, coarse=True), zs, thetas, 0.56, int(ARGS.get("round-tris", 2000)), "log")]
        parts += crown(R_CROWN, RZ + (T.Z_BAND_TOP - T.Z_CHIN) * RS + 0.01)
        parts += [T.round_stone(s) for s in R_STONES]
    else:
        zs = np.concatenate([np.linspace(-0.42, 0.0, 4), np.linspace(0.02, 2.26, 80), np.linspace(2.28, 3.05, 150), np.linspace(3.07, DISC_Z + DISC_R + 0.01, 70)])
        thetas = np.radians(np.arange(-180.0, 180.0, 1.0))
        parts = [T.polar_game(lambda P: plank_field(P, False, coarse=True), zs, thetas, 0.56, int(ARGS.get("plank-tris", 2100)), "log")]
        parts += [plank_leaf(i, False) for i in range(len(PL_LEAVES))]
        parts += [T.round_stone(s) for s in P_STONES]
    return parts


def paint_post(ob, field):
    v = shapes.verts_of(ob).astype(np.float32)
    m = {}
    field(v, True, masks=m)
    n = len(v)
    col = np.tile(S(150, 104, 54), (n, 1))
    amt = np.zeros(n, np.float32)
    solid = np.zeros(n, np.float32)
    lid = m["leaf_id"]
    pal = [S(122, 128, 64), S(190, 130, 60), S(126, 122, 66), S(208, 160, 76)]
    tints = [LEAF_R[k][6] for k in range(len(LEAF_R))] if "vine" not in m else [3]
    for k, c_ in enumerate(tints):
        col[lid == k] = pal[c_]
    is_leaf = lid >= 0
    amt[is_leaf] = 0.95
    solid[is_leaf] = 1.0
    amt[is_leaf & ((m["rib"] > 0.4) | (m["vein"] > 0.5))] = 0.0
    gr = m["groove"] > 0.4
    patch = 0.5 + 0.5 * np.sin(v[:, 0] * 11.0 + v[:, 2] * 7.0 + 1.0) * np.sin(v[:, 2] * 5.0 - v[:, 0] * 3.0)
    col[gr] = S(138, 88, 42)
    amt[gr] = 0.2 + 0.6 * patch[gr]  # (0.5 x patch lost the spiral: it read as a log's end grain)
    solid[gr] = 1.0
    ridge = (m["disc"] > 0.004) & ~gr
    col[ridge] = S(190, 146, 80)
    amt[ridge] = 0.15 * patch[ridge]
    solid[ridge] = 1.0
    if "vine" in m:
        vn = m["vine"] > 0.15
        col[vn] = S(186, 134, 66)
        amt[vn] = 0.7
        solid[vn] = 1.0
        vary = (np.sin(v[:, 2] * 9.0) > 0.0) & is_leaf
        col[vary] = pal[1]
    if "head" not in m:
        PC.set_paint(ob, col, amt, moss=solid)
        return
    head, idx, Q = m["head"], np.where(m["mh"])[0], m["Q"]
    front = Q[:, 1] > 0.02

    def put(mask, c):
        i = idx[mask]
        col[i] = c
        amt[i] = 1.0
        solid[i] = 1.0

    for key in ("eye", "mouth", "nostril", "crack"):
        put(front & (head[key] > 0.28), S(32, 22, 15))
    PC.set_paint(ob, col, amt, moss=solid)


def high_log(field, lo, hi, vox):
    ob = sdf.mesh(lambda P: field(P, True), lo, hi, vox, name="hlog", mat=SLOT, part="log")
    paint_post(ob, field)
    Vg = shapes.verts_of(ob)
    ob.data.update()
    nor = np.empty(len(Vg) * 3, np.float32)
    ob.data.vertex_normals.foreach_get("vector", nor)
    nor = nor.reshape(-1, 3).astype(np.float64)
    nz = Noise(5)
    P = Vg.astype(np.float32)
    th = np.arctan2(P[:, 0], P[:, 1])
    rho = np.hypot(P[:, 0], P[:, 1])
    g1 = nz.fbm(np.stack([th * 16.0, rho * 24.0, P[:, 2] * 1.1], 1), 3)
    g2 = nz.fbm(np.stack([th * 34.0, rho * 40.0, P[:, 2] * 3.0], 1), 2)
    off = 0.0036 * g1 + 0.0011 * g2 - sdf.scoops(P, 50, 0.07, seed=3, region=((-0.5, -0.5, 0.1), (0.5, 0.5, 3.0)), depth=0.006)
    shapes.set_verts(ob, Vg + nor * off[:, None])
    return ob


def high_parts(a):
    vox = float(ARGS.get("voxel", 0.0036))  # (0.0046 lost the closed eye's cut at this scale)
    if a == "totem_build":
        return build_parts(True)[0]
    if a == "totem_round":
        out = [high_log(round_field, (-0.56, -0.56, -0.44), (0.56, 0.62, 3.8), vox)]
        out += crown(R_CROWN, RZ + (T.Z_BAND_TOP - T.Z_CHIN) * RS + 0.01, high=True)
        out += [T.round_stone(s, True) for s in R_STONES]
    else:
        out = [high_log(plank_field, (-0.56, -0.5, -0.44), (0.56, 0.56, DISC_Z + DISC_R + 0.03), vox)]
        out += [plank_leaf(i, True) for i in range(len(PL_LEAVES))]
        out += [T.round_stone(s, True) for s in P_STONES]
    return out


def kind_of(nm):
    if nm == "log":
        return T.KIND_LOG
    if nm.startswith("blade"):
        return T.KIND_LEAF
    if nm == "gourd":
        return T.KIND_GOURD
    if nm.endswith("_bead"):
        return T.KIND_ARM
    if nm.startswith("arm"):
        return T.KIND_ARM
    if nm.startswith(("gourd", "lash")):
        return T.KIND_ROPE
    return T.KIND_STONE


def form():
    os.makedirs(OUT, exist_ok=True)
    for a in ASSETS:
        lib.reset()
        if "head" in ARGS and a != "totem_build":
            # (wave 2: the face alone at a fine voxel, to judge the characters: --form --head)
            field = round_field if a == "totem_round" else plank_field
            z0 = RZ if a == "totem_round" else PZ
            hs = [sdf.mesh(lambda P: field(P, True), (-0.4, -0.1, z0 - 0.5), (0.4, 0.5, z0 + 0.95), float(ARGS.get("voxel", 0.004)), name="hlog", mat=SLOT, part="log")]
            for tg, az, el in (("hfront", 0, 0), ("hgame", 15, 35), ("hside", 55, 20)):
                rig.render_view(hs, os.path.join(OUT, f"{a}_{tg}.png"), az=az, el=el, res=800, samples=16)
            continue
        if "head" in ARGS:
            continue
        if "high" in ARGS:
            field = round_field if a == "totem_round" else plank_field
            hs = [sdf.mesh(lambda P: field(P, True), (-0.56, -0.56, -0.1), (0.56, 0.62, 4.2), float(ARGS.get("voxel", 0.008)), name="hlog", mat=SLOT, part="log")]
            hs += crown(R_CROWN, RZ + (T.Z_BAND_TOP - T.Z_CHIN) * RS + 0.01) if a == "totem_round" else [plank_leaf(i, False) for i in range(len(PL_LEAVES))]
        else:
            hs = low_parts(a)
        print(a, "tris", sum(shapes.tri_count(o) for o in hs), "bounds", [tuple(round(c, 3) for c in b) for b in shapes.bounds(hs)])
        for tg, az, el in (("front", 0, 0), ("game", 20, 35), ("back", 190, 30)):
            rig.render_view(hs, os.path.join(OUT, f"{a}_{tg}.png"), az=az, el=el, res=800, samples=16)


def main():
    t0 = time.time()
    if "form" in ARGS:
        form()
        return
    os.makedirs(OUT, exist_ok=True)
    results = {"reports": {}}
    for a in ASSETS:
        lib.reset()
        parts = low_parts(a)
        ps = []
        for o in parts:
            lo_, hi_ = shapes.bounds([o])
            c, sz = (lo_ + hi_) * 0.5, hi_ - lo_
            ps.append({"name": o.get("part", o.name), "center": [c.x, c.y, c.z], "size": [sz.x, sz.y, sz.z], "attach": "ground" if lo_.z < 0.03 else "free", "material": SLOT, "tol": 0.6, "allow_primitive": True, "open": True})
        rep = report.check(parts, {"asset": a, "budget_tris": [500, 4600], "ground": {"sink_min": 0.0, "sink_max": 0.6}, "parts": ps, "thresholds": {}}, out=os.path.join(OUT, f"{a}_report.json"))
        results["reports"][a] = {"pass": rep["pass"], "failed": rep["failed"], "tris": sum(shapes.tri_count(o) for o in parts)}
    lib.reset()
    offsets = {a: 6.0 * k for k, a in enumerate(ASSETS)}
    lows, highs = [], []
    part_names = []
    for k, a in enumerate(ASSETS):
        for o in low_parts(a):
            nm = o.get("part", o.name)
            PC.tag(o, k, kind_of(nm))
            ca = o.data.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
            fill = np.ones(len(o.data.vertices) * 4, np.float32)
            fill[3::4] = 0.6 if nm.startswith("gourd") else 0.0
            ca.data.foreach_set("color", fill)
            PC.translate(o, offsets[a])
            part_names.append(nm)
            at = o.data.attributes.new("part_id", "INT", "FACE")
            at.data.foreach_set("value", np.full(len(o.data.polygons), len(part_names) - 1, np.int32))
            lows.append(o)
        for h in high_parts(a):
            if "paint" not in h.data.color_attributes:
                PC.set_paint(h, np.zeros((len(h.data.vertices), 3), np.float32), np.zeros(len(h.data.vertices), np.float32))
            PC.translate(h, offsets[a])
            highs.append(h)
        print(a, f"{time.time() - t0:.0f} s")
    low = shapes.join(lows, "page")
    shapes.triangulate(low)
    print("hidden:", T.remove_hidden(low))
    shapes.smooth_shade(low, 62.0)
    lay = low.data.uv_layers.new(name="UVMap")
    low.data.uv_layers.active = lay
    lay.active_render = True
    print("uv shapes:", uv.unwrap(low, seams=False, margin=0.004 * 2048 / PAGE, pack=False))
    T.DENSITY = (("log", 1.5), ("blade", 0.95), ("st", 0.42), ("gourd_cap", 1.2), ("gourd", 1.5), ("armb", 0.5), ("arms", 0.6), ("arm", 1.0), ("lash", 0.7))
    T.PAGE = PAGE
    st = T.weigh_density(low, part_names, margin=0.004 * 2048 / PAGE)
    print("page uv:", st)
    print(f"low {shapes.tri_count(low)} tris, high {sum(shapes.tri_count(h) for h in highs)}; {time.time() - t0:.0f} s")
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
    alb, nor, orm = T.paint_page(low, maps, maps_dir, faces=((0, 0.0, RS, RZ, True), (1, offsets["totem_plank"], PS, PZ, False)))
    low.data.materials.clear()
    for m in [m for m in bpy.data.materials if m.name.startswith(SLOT)]:
        m.name = "_old_" + m.name
    low.data.materials.append(export.pbr_material(SLOT, alb, nor, orm))
    for h in highs:
        shapes.remove(h)
    for nm in ("met", "zp", "xy"):
        uv.drop_layer(low, nm)
    install = "no-install" not in ARGS
    glb_dir = os.path.join(OUT, "glb")
    os.makedirs(glb_dir, exist_ok=True)
    dst = MODELS if install else glb_dir
    if install:
        for src, name, nrm in ((alb, SLOT + ".png", False), (nor, SLOT + "_n.png", True), (orm, SLOT + "_orm.png", False)):
            d_ = os.path.join(TEX_OUT, name)
            shutil.copyfile(src, d_)
            export.texture_import_settings(d_, normal=nrm)
    meta = {}
    for k, a in enumerate(ASSETS):
        ob = shapes.duplicate(low, a)
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        la = bm.faces.layers.int.get("asset_id")
        bmesh.ops.delete(bm, geom=[f for f in bm.faces if f[la] != k], context="FACES")
        bm.to_mesh(ob.data)
        bm.free()
        ob.data.update()
        PC.translate(ob, -offsets[a])
        for nm in ("asset_id", "part_id"):
            if nm in ob.data.attributes:
                ob.data.attributes.remove(ob.data.attributes[nm])
        for tg, az, el in (("front", 0, 24), ("back", 190, 24)):
            rig.render_view([ob], os.path.join(OUT, f"{a}_{tg}_final.png"), az=az, el=el, res=800)
        far = export.make_far(ob, 300 if a == "totem_build" else 520, "far_src")
        if a == "totem_build":
            _p, _g = build_parts(False)
            glow = export.to_godot(_g)
            for o_ in _p:
                shapes.remove(o_)
            cards = [build_ribbons(), export.contact_card([(0.0, 0.0, 0.24)] + [(sx, sy, 0.045) for sx, sy, _h, _a in B_STAKES], spread=2.2)]
            m = export.kit_piece([ob] + cards, a, dst)
            m.update({"radius": 1.15, "footprint": 0.5, "height": 3.1, "lanterns": [glow], "lamps": [[0.0, 2.3, -0.15]]})
        else:
            m = export.kit_piece([ob, export.contact_card([(0.0, 0.0, 0.42)], spread=2.0)], a, dst)
            m.update({"height": 4.65 if a == "totem_round" else 4.5, "radius": 0.7 if a == "totem_round" else 0.65})
        meta[a] = m
        meta[a + "_far"] = export.kit_piece([far, export.contact_card([(0.0, 0.0, 0.24 if a == "totem_build" else 0.42)], spread=2.0, segments=8)], a + "_far", dst)  # (send-back: with its contact ring)
    print(meta)
    if install:
        export.write_kit_meta(meta, MODELS)
    results["meta"] = meta
    with open(os.path.join(OUT, "summary.json"), "w", newline="\n") as f:
        json.dump(results, f, indent=1, default=str)
    print(f"done {time.time() - t0:.0f} s")


if __name__ == "__main__":
    main()
