"""The village's carved wood and its hearth, props rollout: `plaza_post`, `carved_post`, `bench`, `stool`, `gourd_small`, `fire_ring`, `planter_log`, `chopping_block`, `firewood`, `ladder`, `tools`, `mats` on one 2048 page (`pa_wood`: albedo, normal, ORM; ORM.b is the lantern glow). Old oak from the GPT swatch props_r_wood_old, the same as the prayer totem's; concepts props_r_posts, props_r_bench_stool, props_r_fire_ring.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\village\\pa_wood.py -- [--form] [--no-install] [--sheets] [--page=1024 --ao=24] [--out=build/props/wood]

Posts are radial fields (polar grid, collapse-decimated, one cut down the back: pa_totem.py's recipe). Seats are fields too, meshed coarse and decimated for the game. Stones and logs are ordinary parts. Everything keeps its old anchors (`hook`, `lanterns`, `flame`, `light`, `seats`, `glow`) so the game's code doesn't change.
"""
import json
import math
import os
import random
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
from mathutils import Vector  # noqa: E402

import lib  # noqa: E402
from lib import bake, compat, export, img, report, rig, sdf, shapes, uv  # noqa: E402
from site_common import Noise  # noqa: E402
import veg_common as vc  # noqa: E402
import vk  # noqa: E402
import pa_common  # noqa: E402
import pa_carved as PC  # noqa: E402
import pa_totem as T  # noqa: E402
from pa_totem import _ss, _bump, S  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/props/wood"))
SLOT = "pa_wood"
PAGE = int(ARGS.get("page", 3072))  # (send-back: 2048 gave about 220 px/m across 12 assets, soft on the seats up close)
AO_SAMPLES = int(ARGS.get("ao", 64))
INBOX = os.path.join(lib.ROOT, "art", "inbox")
TEX_OUT = os.path.join(lib.TEXTURES, "village")
MODELS = os.path.join(lib.ROOT, "game", "assets", "models", "village")

KIND_WOOD, KIND_WOODX, KIND_STONE, KIND_ASH, KIND_CHAR, KIND_ROPE, KIND_GOURD, KIND_WOODM, KIND_MAT, KIND_SOIL = 0, 1, 2, 3, 4, 5, 6, 7, 8, 9


def wrap(a):
    return (a + math.pi) % (2 * math.pi) - math.pi


def cut_cracks(d, x, y, z, cracks):
    ca = np.arctan2(x, y)
    rho = np.maximum(np.hypot(x, y), 0.03)
    for a, z1, z0, w, depth, ph in cracks:
        k = (z < z1 + 0.02) & (z > z0 - 0.02)
        if not k.any():
            continue
        zz = z[k]
        t = np.clip((z1 - zz) / (z1 - z0), 0.0, 1.0)
        center = a + 0.06 * np.sin(zz * 2.3 + ph) + 0.03 * np.sin(zz * 7.1 + ph * 2.0)
        dth = np.abs(wrap(ca[k] - center)) * rho[k]
        width = w * (1.0 - t) ** 0.7 + 0.001
        crack = np.maximum(dth - width, -depth * (1.0 - 0.6 * t) - d[k])
        d[k] = np.maximum(d[k], -crack)
    return d


def _crack_list(seed, top, n_big=4):
    rng = random.Random(seed)
    out = []
    for i in range(n_big):
        z1 = rng.uniform(top * 0.5, top * 0.95)
        out.append((rng.uniform(-3.14, 3.14), z1, z1 - rng.uniform(0.6, 1.2), rng.uniform(0.004, 0.0065), rng.uniform(0.02, 0.034), rng.uniform(0, 6)))
    for i in range(7):
        z1 = rng.uniform(0.2, top * 0.9)
        out.append((rng.uniform(-3.14, 3.14), z1, z1 - rng.uniform(0.12, 0.4), rng.uniform(0.002, 0.0035), rng.uniform(0.01, 0.018), rng.uniform(0, 6)))
    return out


# ---------------------------------------------------------------- the plaza post

PP_TOP = 3.27
PP_CRACKS = _crack_list(5, 2.35)  # (the shaft's; the bud stays whole)


def plaza_rt(z):
    return 0.168 + 0.036 * (1.0 - _ss(0.0, 0.5, z)) ** 2 - 0.058 * _ss(0.2, 2.85, z)


def plaza_field(P, detail=False, coarse=False, masks=None):
    W = T.warp(P)
    x, y, z = W[:, 0], W[:, 1], W[:, 2]
    th = np.arctan2(x, y) % (2 * math.pi)
    r = np.hypot(x, y)
    rt = plaza_rt(z)
    rise = -0.006 * np.abs(np.cos(th * 3.5 + 0.4 + 0.3 * np.sin(z * 1.7))) ** 0.8
    # the spiral bands, front and back
    b0, g0 = T.spiral_rel(th, z, rt, 2.73, 0.112, 0.0, 0.03, 0.052, 0.032)
    b1, g1 = T.spiral_rel(th, z, rt, 2.73, 0.096, math.pi, 0.024, 0.046, 0.028, -1.0)
    rise = np.where(b0 > 0.002, np.maximum(rise, b0), rise)
    rise = np.where(b1 > 0.002, np.maximum(rise, b1), rise)
    if not coarse:
        rise -= 0.026 * g0 * (b0 > 0.002) + 0.022 * g1 * (b1 > 0.002)
    d = (r - (rt + rise)) * 0.9
    d = np.maximum(d, -0.42 - z)
    d = np.maximum(d, z - 2.9)
    # the bud: a shoulder under it, two tiers of petals. Their grooves run to the tip
    lobe1 = 0.8 + 0.2 * np.abs(np.cos(2.5 * th + 0.3)) ** 0.55
    lobe2 = 0.76 + 0.24 * np.abs(np.cos(2.5 * th + 0.3 + 0.63)) ** 0.55
    t1 = np.interp(z, [2.84, 2.88, 2.97, 3.07, 3.17], [0.12, 0.13, 0.162, 0.138, 0.05]) * lobe1
    top1 = 3.17 - 0.08 * (1.0 - np.abs(np.cos(2.5 * th + 0.3)) ** 2)
    t2 = np.interp(z, [2.92, 3.05, 3.18, PP_TOP], [0.09, 0.12, 0.094, 0.004]) * lobe2
    d1 = np.maximum(r - t1, np.maximum(2.8 - z, z - top1))
    d2 = np.maximum(r - t2, np.maximum(2.9 - z, z - PP_TOP))
    d = np.minimum(d, np.minimum(d1, d2) * 0.9)
    if detail:
        # cuts down each petal's middle
        vn1 = np.abs(((2.5 * th + 0.3) / math.pi) % 1.0 - 0.5) * (2 * math.pi / 5) * r
        d = np.maximum(d, -np.maximum(vn1 - 0.0028, np.maximum(-d1 - 0.0055, np.maximum(2.92 - z, z - 3.13))))
        d = cut_cracks(d, x, y, z, PP_CRACKS)
    if masks is not None:
        masks.update({"groove": (g0 * (b0 > 0.002) + g1 * (b1 > 0.002)), "disc": np.maximum(b0, b1), "z": z, "r": r, "petal": (z > 2.84)})
    return d


ARM_P = [(-0.17, 0.02, 2.53), (0.2, 0.024, 2.545), (0.5, 0.015, 2.55), (0.76, 0.02, 2.54)]
PP_HANG = (0.72, 0.02, 2.51)
PP_COLLAR = (0.0, 0.0, 2.38)
PP_STONES = [(math.cos(a) * 0.265, math.sin(a) * 0.265, 0.03, s, s * 0.9, s * 0.72, 90 + k, f"pst{k}") for k, (a, s) in enumerate(((0.3, 0.2), (1.35, 0.17), (2.4, 0.21), (3.5, 0.16), (4.5, 0.2), (5.5, 0.18)))]


def plaza_parts(high=False):
    if high:
        post = sdf.mesh(lambda P: plaza_field(P, True), (-0.32, -0.32, -0.44), (0.32, 0.32, 3.3), float(ARGS.get("voxel", 0.0036)), name="plaza_high", mat=SLOT, part="post")
        paint_post(post, plaza_field, "plaza")
        roughen(post, 2.8)
        parts = [post]
    else:
        zs = np.concatenate([np.linspace(-0.42, 0.0, 4), np.linspace(0.02, 2.55, 60), np.linspace(2.57, 2.9, 40), np.linspace(2.91, PP_TOP, 50)])
        parts = [T.polar_game(lambda P: plaza_field(P, False, coarse=True), zs, np.radians(np.arange(-180.0, 180.0, 3.0)), 0.3, int(ARGS.get("post-tris", 760)), "post")]
    sec = shapes.circle_section(0.058, 28 if high else 6, 0.1, 3)
    arm = shapes.sweep(sec, ARM_P, scale=lambda t: 1.0 - 0.25 * t, name="ppa", mat=SLOT, part="ppa", path_subdiv=8 if high else 1)
    parts.append(arm)
    if high:
        shapes.displace(arm, [{"kind": "fbm", "freq": 16.0, "amp": 0.003, "octaves": 2}, {"kind": "fbm", "freq": 70.0, "amp": 0.0009, "octaves": 2}], seed=2)
        parts.append(shapes.rope_lashing((0.0, 0.02, 2.545), (0, 0, 1), 0.11, 5, 0.0085, seed=4, name="pp_l0", mat=SLOT, part="pp_l0", steps=24, sides=8, tails=0.0))
        parts.append(shapes.rope_lashing(PP_COLLAR, (0, 0, 1), 0.112, 5, 0.012, seed=7, name="pp_l1", mat=SLOT, part="pp_l1", steps=24, sides=8, tails=0.0))
        parts.append(shapes.rope_lashing((0.7, 0.02, 2.54), (1, 0, 0), 0.044, 4, 0.0085, seed=8, name="pp_l2", mat=SLOT, part="pp_l2", steps=24, sides=8, tails=0.0))
    else:
        parts.append(shapes.rope_collar((0.0, 0.02, 2.545), (0, 0, 1), 0.11, 5, 0.0085, seed=4, name="pp_l0", mat=SLOT, part="pp_l0", seg=10))
        parts.append(shapes.rope_collar(PP_COLLAR, (0, 0, 1), 0.112, 5, 0.012, seed=7, name="pp_l1", mat=SLOT, part="pp_l1", seg=10))
        parts.append(shapes.rope_collar((0.7, 0.02, 2.54), (1, 0, 0), 0.044, 4, 0.0085, seed=8, name="pp_l2", mat=SLOT, part="pp_l2", seg=6))
    # the knot and its two tails, at the collar's front
    for j, pts_k in enumerate((((-0.055, 0.122, 2.415), (-0.015, 0.142, 2.402), (0.03, 0.14, 2.37), (0.06, 0.12, 2.35)), ((0.055, 0.122, 2.415), (0.015, 0.145, 2.404), (-0.03, 0.143, 2.37), (-0.06, 0.12, 2.35)))):
        kn = shapes.sweep(shapes.circle_section(0.0165, 14 if high else 5, 0.05, 2 + j), list(pts_k), name=f"pp_knot{j}", mat=SLOT, part=f"pp_knot{j}", path_subdiv=8 if high else 1)
        if high:
            shapes.displace(kn, [{"kind": "ridged", "freq": 85.0, "amp": 0.0028, "octaves": 2}], seed=3 + j)
        parts.append(kn)
    for j, ox in enumerate((-0.03, 0.028)):
        tl = shapes.sweep(shapes.circle_section(0.0105, 10 if high else 3, 0.05, 11 + j), [(ox, 0.14, 2.37), (ox * 1.5, 0.15, 2.28), (ox * 1.7, 0.147, 2.2 - 0.03 * j)], scale=lambda t: 1.0 - 0.2 * t, name=f"pp_tail{j}", mat=SLOT, part=f"pp_tail{j}", path_subdiv=6 if high else 0)
        parts.append(tl)
    g_parts, glow = PC.gourd_parts(PP_HANG, 0.15, "ppg", scale=0.74, seed=4, high=high)
    if high:
        PC.gourd_high_detail(g_parts[0], PP_HANG[2] - 0.15 - PC.GOURD_H * 0.74, 0.74)
    parts += g_parts
    parts += [T.round_stone(s, high) for s in PP_STONES]
    return parts, glow


# ---------------------------------------------------------------- the carved post

CP_CRACKS = _crack_list(21, 2.5, 3)


def cp_u(z, back=False):
    """The vine's arc length off the face's middle, an S: broad bends, the bends fall away down the sides."""
    if back:
        return 0.13 * np.sin(z * 3.1 + 2.2) - 0.02
    return 0.16 * np.sin(z * 3.5 + 0.5) + 0.02 * np.sin(z * 8.1)


# (height on the vine, side, length, width, angle up from the vine)
CP_LEAVES = [(0.82, 1.0, 0.27, 0.15, 0.95), (1.1, -1.0, 0.26, 0.14, 0.9), (1.56, 1.0, 0.27, 0.15, 0.85), (1.72, -1.0, 0.24, 0.13, 0.95), (2.22, 1.0, 0.26, 0.15, 0.82), (2.34, -1.0, 0.25, 0.14, 0.78)]
CP_BACK = [(1.0, 1.0, 0.2, 0.11, 0.9), (1.42, -1.0, 0.21, 0.11, 0.9), (1.88, 1.0, 0.2, 0.1, 0.9)]
CP_SPIRAL = 0.4


def carved_rt(z):
    return 0.19 + 0.04 * (1.0 - _ss(0.0, 0.4, z)) ** 2 - 0.024 * _ss(0.3, 2.6, z)


def carved_field(P, detail=False, coarse=False, masks=None):
    W = T.warp(P)
    x, y, z = W[:, 0], W[:, 1], W[:, 2]
    th = np.arctan2(x, y)
    r = np.hypot(x, y)
    rt = carved_rt(z)
    n = len(th)
    u = th * rt
    rise = -0.005 * np.abs(np.cos(th * 3.5 + 0.9 + 0.3 * np.sin(z * 1.7))) ** 0.8
    leaf_any = np.zeros(n, bool)
    rib_all = np.zeros(n, np.float32)
    vein_all = np.zeros(n, np.float32)
    vine_all = np.zeros(n, np.float32)
    for back, z0v, z1v, hw0, leaves in ((False, 0.5, 2.5, 0.036, CP_LEAVES), (True, 0.72, 2.2, 0.024, CP_BACK)):
        uu = u if not back else wrap(th - math.pi) * rt
        s_ = np.abs(uu - cp_u(z, back))
        live = _ss(z0v - 0.02, z0v + 0.06, z) * _ss(z1v + 0.06, z1v - 0.04, z)
        hw = hw0 * (1.0 - 0.32 * _ss(z0v, z1v, z))
        # the ground cut back round it: this is what makes it read as carved
        rise -= 0.012 * np.exp(-((s_ / (hw * 2.1)) ** 2)) * live
        vine = _bump(np.clip(s_ / hw, 0.0, 1.0), 0.55) * live
        if not coarse:
            vine = vine - 0.26 * np.exp(-((s_ / (hw * 0.28)) ** 2)) * live  # (a line down the stem)
        rise = np.maximum(rise, vine * 0.036 + rise * (1.0 - np.clip(vine * 4.0, 0.0, 1.0)))
        vine_all = np.maximum(vine_all, vine)
        for z0, side, L, w, ang in leaves:
            Rl = float(carved_rt(np.array(z0)))
            ub = float(cp_u(np.array(z0), back))
            u0 = ub + side * 0.012
            leaf = (u0, z0, u0 + side * L * math.sin(ang), z0 + L * math.cos(ang), w, 0.036, 0)
            mz = np.abs(z - (z0 + 0.13)) < 0.24
            if not mz.any():
                continue
            rs, rb, vn, ins = T.leaf_rel(uu[mz], z[mz], np.full(int(mz.sum()), Rl * 100.0), leaf)
            rr = rise[mz]
            rise[mz] = np.where(ins, np.maximum(rr, rs), rr)
            if not coarse:
                rise[mz] -= (0.014 * rb + 0.005 * vn)
            leaf_any[mz] = leaf_any[mz] | ins
            rib_all[mz] = np.maximum(rib_all[mz], rb)
            vein_all[mz] = np.maximum(vein_all[mz], vn)
    # the spiral the vine rises from
    sp_u = float(cp_u(np.array(0.5)))
    b0, g0 = T.spiral_rel(th % (2 * math.pi), z, rt, CP_SPIRAL, 0.115, (sp_u / 0.2) % (2 * math.pi), 0.034, 0.058, 0.03)
    rise = np.where(b0 > 0.002, np.maximum(rise, b0), rise)
    if not coarse:
        rise -= 0.03 * g0 * (b0 > 0.002)
    # roots at the foot
    rise += (1.0 - _ss(0.0, 0.3, z)) ** 1.5 * 0.022 * np.cos(5.0 * th + 0.7)
    d = (r - (rt + rise)) * 0.86
    d = np.maximum(d, -0.36 - z)
    # the top: one slanted axe cut
    top = (z - (2.56 + 0.34 * y)) * 0.9
    d = sdf.smax(d, top, 0.006)
    if detail:
        d = cut_cracks(d, x, y, z, CP_CRACKS)
    if masks is not None:
        masks.update({"groove": g0 * (b0 > 0.002), "disc": b0, "z": z, "r": r, "vine": vine_all, "leaf": leaf_any, "rib": rib_all, "vein": vein_all, "slant": top > -0.012})
    return d


def carved_parts(high=False):
    if high:
        post = sdf.mesh(lambda P: carved_field(P, True), (-0.31, -0.31, -0.37), (0.31, 0.31, 2.72), float(ARGS.get("voxel", 0.0036)), name="carved_high", mat=SLOT, part="cpost")
        paint_post(post, carved_field, "carved")
        roughen(post, 2.5)
        return [post]
    zs = np.concatenate([np.linspace(-0.36, 0.0, 4), np.linspace(0.02, 2.72, 170)])
    return [T.polar_game(lambda P: carved_field(P, False, coarse=True), zs, np.radians(np.arange(-180.0, 180.0, 2.0)), 0.31, int(ARGS.get("post-tris", 1050)), "cpost")]


def paint_post(ob, field, which):
    v = shapes.verts_of(ob).astype(np.float32)
    m = {}
    field(v, True, masks=m)
    n = len(v)
    col = np.tile(S(150, 104, 54), (n, 1))
    amt = np.zeros(n, np.float32)
    solid = np.zeros(n, np.float32)
    gr = m["groove"] > 0.4
    col[gr] = S(138, 88, 42)
    amt[gr] = 0.75
    solid[gr] = 1.0
    ridge = (m["disc"] > 0.004) & ~gr
    col[ridge] = S(184, 138, 74)
    amt[ridge] = 0.45
    solid[ridge] = 1.0
    if which == "carved":
        vn = m["vine"] > 0.15
        col[vn] = S(186, 134, 66)
        amt[vn] = 0.72
        solid[vn] = 1.0
        lf = m["leaf"]
        col[lf] = S(190, 140, 68)
        amt[lf] = 0.8
        solid[lf] = 1.0
        bare = lf & ((m["rib"] > 0.4) | (m["vein"] > 0.5))
        amt[bare] = 0.0
    else:
        pet = m["petal"]
        col[pet] = S(186, 136, 68)
        amt[pet] = 0.5
        solid[pet] = 1.0
    PC.set_paint(ob, col, amt, moss=solid)


def roughen(ob, top):
    """The wood's own surface, as on the totem: long grain, a few adze scoops."""
    Vg = shapes.verts_of(ob)
    ob.data.update()
    nor = np.empty(len(Vg) * 3, np.float32)
    ob.data.vertex_normals.foreach_get("vector", nor)
    nor = nor.reshape(-1, 3).astype(np.float64)
    nz = Noise(7)
    P = Vg.astype(np.float32)
    th = np.arctan2(P[:, 0], P[:, 1])
    rho = np.hypot(P[:, 0], P[:, 1])
    g1 = nz.fbm(np.stack([th * 9.0, rho * 40.0, P[:, 2] * 1.3], 1), 3)
    g2 = nz.fbm(np.stack([th * 22.0, rho * 70.0, P[:, 2] * 3.0], 1), 2)
    off = 0.0028 * g1 + 0.0009 * g2 - sdf.scoops(P, 30, 0.05, seed=3, region=((-0.3, -0.3, 0.1), (0.3, 0.3, top)), depth=0.0045)
    shapes.set_verts(ob, Vg + nor * off[:, None])


# ---------------------------------------------------------------- the bench and the stool: fields, meshed twice

BENCH_L = 2.1
BENCH_LEG_X = (-0.72, 0.72)


def sbox(p, c, h, k=0.0):
    q = np.abs(p - np.asarray(c, np.float32)) - (np.asarray(h, np.float32) - k)
    return np.minimum(q.max(1), 0.0) + np.linalg.norm(np.maximum(q, 0.0), axis=1) - k


def bench_field(P, detail=False, masks=None):
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    # wonky: sagging, wandering, not quite parallel
    z_ = z + 0.012 * np.cos(x * 1.5) - 0.006 * np.sin(x * 3.1 + 1.0)
    y_ = y + 0.014 * np.sin(x * 2.2 + 1.0) + 0.005 * np.sin(x * 5.3)
    TOP = 0.43
    top_z = TOP - 0.01 * np.exp(-((x / 0.7) ** 2)) + 0.003 * np.sin(x * 7.0)  # (dished where people sit)
    hy = 0.2 + 0.008 * np.sin(x * 1.7 + 0.5)
    # the seat: a hewn balk, soft edged, a little round below
    under = 0.25 + 0.05 * (y_ / hy) ** 2
    seat = sdf.smax(sdf.smax(np.abs(y_) - hy, np.maximum(z_ - top_z, under - z_), 0.03), np.abs(x) - (BENCH_L * 0.5 - 0.012 * np.sin(y_ * 9.0)), 0.016)
    # the legs: wide slabs, wider at the foot, wedged tenons through the seat
    legs = None
    for xl, wob in zip(BENCH_LEG_X, (0.014, -0.016)):
        qx = x - xl - wob * (z - 0.1)
        fl = 0.2 * (0.28 - np.clip(z, -0.2, 0.28))
        ylim = 0.135 + fl * 0.34
        xlim = 0.105 + fl * 0.26
        leg = sdf.smax(np.abs(qx) - xlim, np.abs(y) - ylim, 0.026)
        leg = np.maximum(leg, np.maximum(-0.22 - z, z - 0.3))
        tenon = sdf.smax(np.abs(qx) - 0.04, np.abs(y) - 0.075, 0.008)
        tenon = np.maximum(tenon, np.maximum(0.26 - z, z - (TOP + 0.052)))
        one = np.minimum(leg, tenon)
        if detail:
            wedge = np.maximum(np.maximum(np.abs(qx) - 0.0035, np.abs(y) - 0.08), np.maximum(TOP - 0.03 - z, z - (TOP + 0.06)))
            one = np.maximum(one, -wedge)
        legs = one if legs is None else np.minimum(legs, one)
    d = np.minimum(seat, legs)
    groove = np.zeros_like(x)
    bark = np.zeros_like(x)
    relief = np.zeros_like(x)
    if detail:
        # the seat's grain: cracks along it
        for y0, x0, x1, w, ph in ((0.05, -1.05, -0.2, 0.0035, 0.4), (-0.09, 0.1, 1.05, 0.0045, 1.4), (0.13, -0.5, 0.6, 0.0025, 2.1), (-0.15, -1.05, -0.45, 0.0035, 2.9)):
            line = np.abs(y_ - y0 - 0.012 * np.sin(x * 3.1 + ph) - 0.004 * np.sin(x * 11.0 + ph)) - w * (0.3 + 0.7 * np.clip(1.0 - np.abs(x - 0.5 * (x0 + x1)) / (0.5 * (x1 - x0)), 0.0, 1.0))
            d = np.maximum(d, -np.maximum(line, np.maximum(x0 - x, np.maximum(x - x1, top_z - 0.03 - z_))))
        # along the front: the bark left on, a band in the middle of the balk; the carving lies in it, a spiral, its stem and leaves
        cz = 0.345
        band = np.abs(z_ - cz - 0.006 * np.sin(x * 5.0)) < 0.07
        barkm = band & (y_ > 0.1) & (np.abs(x) < BENCH_L * 0.5 - 0.03)
        rho = np.hypot(x, z_ - cz)
        phi = np.arctan2(z_ - cz, x)
        q = (rho - 0.006) / 0.024 - phi / (2 * math.pi)
        sp = ((np.abs((q % 1.0) - 0.5) * 2.0 > 0.48) & (rho < 0.052)).astype(np.float32)
        stem_z = cz - 0.03 * np.cos((np.abs(x) - 0.05) * 7.0)
        stem = (np.abs(z_ - stem_z) < 0.0055) & (np.abs(x) > 0.05) & (np.abs(x) < 0.46)
        leaves = np.zeros_like(x, dtype=bool)
        for lx, lz, sgn in ((0.16, 0.045, 1.0), (0.3, -0.05, -1.0), (0.42, 0.04, 1.0)):
            for mirror in (1.0, -1.0):
                dx = (x * mirror - lx) / 0.052
                dz = (z_ - cz - lz * mirror) / 0.021
                c, s2 = 0.86, 0.5 * sgn * mirror
                a_ = dx * c + dz * s2 * 0.4
                b_ = (-dx * s2 * 0.4 + dz * c)
                leaves = leaves | (a_ * a_ + b_ * b_ < 1.0)
        relief = np.maximum(np.maximum(sp, stem.astype(np.float32)), leaves.astype(np.float32))
        fy = hy + 0.008 + 0.012 * relief
        mk = barkm & (relief > 0.0)
        d = np.where(mk, np.minimum(d, np.maximum(y_ - fy, 0.1 - y_)), d)
        # the bark itself stands proud of the hewn seat; it's rough, and missing in patches
        nb = Noise(23)
        bk = nb.fbm(np.stack([x * 6.0, z_ * 40.0, y_ * 8.0], 1).astype(np.float32), 3)
        bark = (barkm & (bk > -0.18)).astype(np.float32)
        d = np.where(barkm & (bk > -0.18) & ~mk, np.minimum(d, np.maximum(y_ - (hy + 0.008 + 0.006 * bk), 0.1 - y_)), d)
        # on the back edge too, low
        barkb = (y_ < -0.13) & (z_ < 0.34) & (z_ > 0.24) & (np.abs(x) < BENCH_L * 0.5 - 0.03) & (bk > -0.1)
        bark = np.maximum(bark, barkb.astype(np.float32))
        # the legs' leaf, a small sign on their fronts
        for xl in BENCH_LEG_X:
            rl = np.hypot((x - xl) / 0.028, (z - 0.12) / 0.075)
            cut_l = (rl < 1.0) & (y > 0.05) & (y > 0.135 + 0.2 * (0.28 - np.clip(z, -0.2, 0.28)) * 0.34 - 0.008)
            groove = np.maximum(groove, cut_l.astype(np.float32))
            d = np.where(cut_l, np.maximum(d, (0.135 + 0.2 * (0.28 - np.clip(z, -0.2, 0.28)) * 0.34 - 0.006) - y), d)
    if masks is not None:
        masks.update({"bark": bark, "relief": relief * (y_ > 0.1), "groove": groove, "top": _ss(top_z - 0.012, top_z - 0.002, z_)})
    return d


def stool_field(P, detail=False, masks=None):
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    x_ = x + 0.006 * np.sin(z * 8.0)
    rr = np.hypot(x_, y) + 0.006 * np.sin(np.arctan2(y, x_) * 5.0 + 0.7)
    dish = -0.03 * (1.0 - np.clip(rr / 0.17, 0.0, 1.0) ** 2)
    slab = sdf.smax(rr - 0.2, np.maximum(0.355 - z, z - (0.452 + dish)), 0.016)
    d = slab
    for k, (a, top_i, foot, r0) in enumerate(((0.3, 0.1, 0.19, 0.036), (2.4, 0.095, 0.2, 0.034), (4.5, 0.105, 0.185, 0.038))):
        p0 = np.array((math.cos(a) * foot, math.sin(a) * foot, -0.05), np.float32)
        p1 = np.array((math.cos(a + 0.12) * top_i, math.sin(a + 0.12) * top_i, 0.4), np.float32)
        d = np.minimum(d, sdf.capsule(P, p0, p1, r0, r0 * 0.86))
    if detail:
        for a0, w, rin in ((0.7, 0.003, 0.06), (2.6, 0.0035, 0.1), (4.2, 0.0025, 0.13)):
            lx = (np.cos(a0) * y - np.sin(a0) * x)
            ahead = np.cos(a0) * x + np.sin(a0) * y
            crack = np.maximum(np.abs(lx - 0.01 * np.sin(rr * 25.0 + a0)) - w * _ss(rin, rin + 0.06, rr), np.maximum(np.maximum(rin - rr, -ahead), np.maximum(z - 0.48, 0.405 - z)))
            d = np.maximum(d, -crack)
    if masks is not None:
        masks.update({"top": _ss(0.43, 0.445, z) * (rr < 0.2)})
    return d


def field_low(field, lo, hi, tris, name, vox=0.012):
    ob = sdf.mesh(lambda P: field(P, False), lo, hi, vox, name=name, mat=SLOT, part=name)
    sdf.decimate(ob, tris)
    shapes.smooth_shade(ob, 52.0)
    return ob


def bench_parts(high=False):
    lo, hi = (-1.12, -0.3, -0.24), (1.12, 0.3, 0.5)
    if high:
        ob = sdf.mesh(lambda P: bench_field(P, True), lo, hi, float(ARGS.get("voxel-b", 0.0042)), name="bench_high", mat=SLOT, part="bench")
        v = shapes.verts_of(ob).astype(np.float32)
        m = {}
        bench_field(v, True, masks=m)
        n = len(v)
        col = np.tile(S(150, 104, 54), (n, 1))
        amt = np.zeros(n, np.float32)
        solid = np.zeros(n, np.float32)
        gr = m["groove"] > 0.4
        col[gr] = S(150, 98, 46)
        amt[gr] = 0.8
        solid[gr] = 1.0
        bk_ = m["bark"] > 0.4
        col[bk_] = S(92, 70, 52)
        amt[bk_] = 1.0
        solid[bk_] = 1.0
        rl = m["relief"] > 0.4
        col[rl] = S(182, 136, 76)
        amt[rl] = 1.0
        solid[rl] = 1.0
        PC.set_paint(ob, col, amt, moss=solid)
        # grain along x; the bark's rough scales
        ob.data.update()
        Vg = shapes.verts_of(ob)
        nor = np.empty(len(Vg) * 3, np.float32)
        ob.data.vertex_normals.foreach_get("vector", nor)
        nor = nor.reshape(-1, 3).astype(np.float64)
        nz = Noise(13)
        g1 = nz.fbm(np.stack([Vg[:, 0] * 1.4, Vg[:, 1] * 34.0, Vg[:, 2] * 34.0], 1).astype(np.float32), 3)
        g2 = nz.fbm(np.stack([Vg[:, 0] * 3.0, Vg[:, 1] * 90.0, Vg[:, 2] * 90.0], 1).astype(np.float32), 2)
        leg = (np.abs(Vg[:, 2]) < 0.3) & (Vg[:, 2] < 0.27)
        g3 = nz.fbm(np.stack([Vg[:, 0] * 30.0, Vg[:, 1] * 30.0, Vg[:, 2] * 1.5], 1).astype(np.float32), 3)
        scales = nz.fbm(Vg.astype(np.float32) * 26.0, 3)
        off = np.where(leg, 0.003 * g3, 0.0022 * g1 + 0.0007 * g2) + m["bark"] * (1.0 - (m["relief"] > 0.4)) * 0.009 * scales
        shapes.set_verts(ob, Vg + nor * off[:, None])
        return [ob]
    return [field_low(bench_field, lo, hi, int(ARGS.get("bench-tris", 440)), "bench")]


def stool_parts(high=False):
    lo, hi = (-0.3, -0.3, -0.08), (0.3, 0.3, 0.5)
    if high:
        ob = sdf.mesh(lambda P: stool_field(P, True), lo, hi, 0.0026, name="stool_high", mat=SLOT, part="stool")
        Vg = shapes.verts_of(ob)
        ob.data.update()
        nor = np.empty(len(Vg) * 3, np.float32)
        ob.data.vertex_normals.foreach_get("vector", nor)
        nor = nor.reshape(-1, 3).astype(np.float64)
        nz = Noise(17)
        off = 0.0022 * nz.fbm(np.stack([Vg[:, 0] * 30.0, Vg[:, 1] * 30.0, Vg[:, 2] * 3.0], 1).astype(np.float32), 3)
        shapes.set_verts(ob, Vg + nor * off[:, None])
        parts = [ob]
        a = 2.4
        c = (math.cos(a + 0.06) * 0.15, math.sin(a + 0.06) * 0.15, 0.17)
        parts.append(shapes.rope_lashing(c, (-0.3, 0.2, 1.0), 0.036, 5, 0.0065, seed=3, name="stool_rope", mat=SLOT, part="stool_rope", steps=24, sides=8, tails=0.0))
        return parts
    a = 2.4
    c = (math.cos(a + 0.06) * 0.15, math.sin(a + 0.06) * 0.15, 0.17)
    return [field_low(stool_field, lo, hi, int(ARGS.get("stool-tris", 240)), "stool", vox=0.008), shapes.rope_collar(c, (-0.3, 0.2, 1.0), 0.036, 5, 0.0065, seed=3, name="stool_rope", mat=SLOT, part="stool_rope", seg=7)]


# ---------------------------------------------------------------- the lantern on the plaza strings

G_S = 0.62
G_LEN = 0.12


def gourd_small_parts(high=False):
    """A small teardrop on a short cord, origin at the hang point. 160 triangles: there are dozens on the strings; the windows are in the bake."""
    if high:
        parts, glow = PC.gourd_parts((0.0, 0.0, 0.0), G_LEN, "gsm", scale=G_S, seed=4, high=True)
        PC.gourd_high_detail(parts[0], -G_LEN - PC.GOURD_H * G_S, G_S)
        return parts, glow
    prof = [(0.0, 0.0), (0.066, 0.028), (0.112, 0.09), (0.128, 0.16), (0.104, 0.25), (0.066, 0.32), (0.046, 0.377), (0.052, 0.41), (0.014, 0.44), (0.0, 0.442)]
    top = Vector((0, 0, -G_LEN))
    base = top - Vector((0, 0, PC.GOURD_H * G_S))
    shell = shapes.lathe([(r * G_S, z * G_S) for r, z in prof], 9, name="gsm", mat=SLOT, part="gsm", seed=4, wobble=0.018, wobble_freq=1.4, center=tuple(base))
    cord = shapes.sweep(shapes.circle_section(0.007, 3, 0.0, 1), [(0.0, 0.0, 0.02), (0.002, 0.0, -G_LEN * 0.5), (0.0, 0.0, -G_LEN - 0.02)], name="gsm_rope", mat=SLOT, part="gsm_rope")
    return [shell, cord], base + Vector((0, 0, PC.GOURD_H * G_S * 0.42))


# ---------------------------------------------------------------- the fire ring

FR_STONES = []


def _fr_spec():
    rng = random.Random(44)
    out = []
    n = 13
    for k in range(n):
        a = 2 * math.pi * (k + rng.uniform(-0.1, 0.1)) / n
        s = rng.choice((0.56, 0.6, 0.66, 0.58))
        r = 1.04 + rng.uniform(-0.03, 0.04)
        out.append((math.cos(a) * r, math.sin(a) * r, 0.11, s * 0.68, s, s * rng.uniform(0.58, 0.68), 60 + k, f"frs{k}", a))
    return out


FR_STONES = _fr_spec()
FR_LOGS = []


def _fr_logs():
    """(p0, p1, r, kind, name). Charred logs laid log-cabin, thin ones leaning in; a stack of spare wood at the ring's side, whole."""
    rng = random.Random(45)
    out = []
    for i, (z, a0) in enumerate(((0.15, 0.4), (0.27, 2.0))):
        for sgn in (1, -1):
            d = Vector((math.cos(a0), math.sin(a0), 0))
            o = Vector((-d.y, d.x, 0)) * 0.27 * sgn
            r = rng.uniform(0.07, 0.085)
            out.append((tuple(o - d * rng.uniform(0.4, 0.52) + Vector((0, 0, z))), tuple(o + d * rng.uniform(0.4, 0.52) + Vector((0, 0, z))), r, KIND_CHAR, f"frl{len(out)}"))
    for k in range(4):
        a = 2 * math.pi * k / 4 + rng.uniform(-0.25, 0.25)
        foot = Vector((math.cos(a) * rng.uniform(0.34, 0.48), math.sin(a) * rng.uniform(0.34, 0.48), 0.09))
        top = Vector((math.cos(a + 0.5) * 0.08, math.sin(a + 0.5) * 0.08, rng.uniform(0.5, 0.68)))
        out.append((tuple(foot), tuple(top), rng.uniform(0.045, 0.062), KIND_CHAR, f"frl{len(out)}"))
    a = 2.75
    side = Vector((-math.sin(a), math.cos(a), 0))
    c0 = Vector((math.cos(a) * 1.5, math.sin(a) * 1.5, 0.0))
    for row, count in enumerate((3, 2)):
        for k in range(count):
            o = Vector((math.cos(a), math.sin(a), 0)) * (k - (count - 1) * 0.5) * 0.16
            p = c0 + o + Vector((0, 0, 0.06 + row * 0.13))
            d = side * rng.uniform(0.3, 0.48) + Vector((0, 0, rng.uniform(-0.012, 0.012)))
            sh = side * rng.uniform(-0.09, 0.09)
            out.append((tuple(p - d + sh), tuple(p + d + sh), rng.uniform(0.056, 0.086), KIND_WOODM, f"frw{len(out)}"))
    return out


FR_LOGS = _fr_logs()
FR_COALS = []


def _fr_coals():
    rng = random.Random(46)
    out = []
    # (wave 2: 26 small ones hardly showed. 40, most of them under the logs, bigger, half sunk in the ash)
    for k in range(40):
        a = rng.uniform(0, 6.28)
        r = rng.uniform(0.08, 0.6) if k < 28 else rng.uniform(0.5, 0.86)
        s = rng.uniform(0.08, 0.17) if k < 28 else rng.uniform(0.05, 0.11)
        h_ = np.interp(r, [0.0, 0.56, 0.82, 0.98], [0.085, 0.07, 0.045, -0.02])
        out.append((math.cos(a) * r, math.sin(a) * r, float(h_) - 0.018 - 0.1 * s, s, s * 0.8, s * 0.6, 120 + k, f"frc{k}"))
    return out


FR_COALS = _fr_coals()


def fr_stone(sp, high):
    """A round_stone turned to lie along the ring (round_stone turns by its seed: undo that)."""
    x, y, z, sx, sy, sz, seed, name, ang = sp
    ob = T.round_stone((0.0, 0.0, z, sx, sy, sz, seed, name), high, tris=124)
    v = shapes.verts_of(ob)
    t = ang - (seed * 1.37) % 6.28
    c, s_ = math.cos(t), math.sin(t)
    shapes.set_verts(ob, np.stack([v[:, 0] * c - v[:, 1] * s_ + x, v[:, 0] * s_ + v[:, 1] * c + y, v[:, 2]], 1))
    return ob


def fire_parts(high=False):
    """Stones, the ash bed, the logs, a little charcoal. The embers keep the kit's own slot, so they still answer the village's fire."""
    parts = [fr_stone(s, high) for s in FR_STONES]
    # (wave 2: the ash banks up against the stones and humps under the fire; the relief is twice as deep)
    prof = [(0.0, -0.08), (1.02, -0.08), (0.99, 0.0), (0.9, 0.058), (0.76, 0.05), (0.5, 0.068), (0.22, 0.09), (0.0, 0.092)]
    ash = shapes.lathe(prof, 96 if high else 18, name="frash", mat=SLOT, part="frash", seed=5, wobble=0.03, wobble_freq=2.1)
    if high:
        shapes.subdivide(ash, 3)
        shapes.displace(ash, [{"kind": "fbm", "freq": 3.2, "amp": 0.045, "octaves": 2}, {"kind": "voronoi", "freq": 9.0, "amp": 0.026}, {"kind": "fbm", "freq": 26.0, "amp": 0.016, "octaves": 3}, {"kind": "fbm", "freq": 90.0, "amp": 0.0035, "octaves": 2}], seed=5)  # (send-back: an uneven bed, raked and slumped, not a plate)
    parts.append(ash)
    for p0, p1, r, kind, name in FR_LOGS:
        sec = shapes.circle_section(r, 20 if high else 6, 0.22, 3 + len(name) + int(r * 1000))
        lg = shapes.sweep(sec, [p0, tuple(Vector(p0).lerp(Vector(p1), 0.5) + Vector((0.004, 0.004, 0.006))), p1], scale=lambda t: 1.0 - 0.12 * t, name=name, mat=SLOT, part=name, path_subdiv=10 if high else 0)
        if high:
            shapes.displace(lg, [{"kind": "voronoi", "freq": 34.0, "amp": 0.005 if kind == KIND_CHAR else 0.0015}, {"kind": "fbm", "freq": 12.0, "amp": 0.0015 if kind == KIND_CHAR else 0.009, "octaves": 3}, {"kind": "ridged", "freq": 42.0, "amp": 0.0 if kind == KIND_CHAR else 0.0045, "octaves": 2}, {"kind": "fbm", "freq": 60.0, "amp": 0.0012, "octaves": 2}], seed=int(name[3:]) + 3)
        parts.append(lg)
    for c in FR_COALS:
        parts.append(T.round_stone(c, high, tris=22))
    return parts


def fire_ember():
    """The kit's ember slot: a low cone under the logs."""
    return shapes.lathe([(0.0, 0.04), (0.44, 0.05), (0.28, 0.095), (0.0, 0.105)], 14, name="fre", mat="ember", part="fre", seed=7, wobble=0.1, wobble_freq=2.3)


# ---------------------------------------------------------------- the log planter, the chopping block, the firewood (wave 2)

def plog_field(P, detail=False, masks=None):
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    y_ = y + 0.012 * np.sin(x * 2.4 + 0.7)
    z_ = z - 0.3 - 0.012 * np.sin(x * 1.9 + 1.0)
    r0 = 0.245 + 0.016 * np.sin(x * 1.5 + 0.3)
    log = np.hypot(y_, z_) - r0
    lip_z = 0.11 + 0.028 * np.sin(x * 3.3 + 0.6) + 0.018 * np.sin(x * 7.7 + 2.0)
    d = sdf.smax(log, z_ - lip_z, 0.016)
    # (ends broken, a bit uneven)
    d = sdf.smax(d, np.abs(x) - (0.64 + 0.016 * np.sin(y_ * 13.0 + z_ * 9.0)), 0.01)
    # the hollow, open at the top; it stops short of each end
    hollow = np.maximum(np.hypot(y_, z_ - 0.05) - 0.16, np.abs(x) - (0.53 + 0.012 * np.sin(y_ * 15.0)))
    d = sdf.smax(d, -hollow, 0.012)
    if masks is not None:
        nb = Noise(29)
        bk = nb.fbm(np.stack([x * 3.0, y_ * 8.0, z_ * 8.0], 1).astype(np.float32), 3)
        masks["bark"] = ((np.hypot(y_, z_) > r0 - 0.012) & (bk > -0.28) & (z_ < lip_z - 0.022) & (np.abs(x) < 0.62)).astype(np.float32)
        masks["scales"] = bk
    return d


def chop_field(P, detail=False, masks=None):
    x, y, z = P[:, 0], P[:, 1], P[:, 2]
    r = np.hypot(x + 0.008 * np.sin(z * 4.0), y)
    th = np.arctan2(y, x)
    rt = 0.325 + 0.03 * (1.0 - _ss(-0.2, 0.2, z)) + 0.01 * np.cos(5.0 * th + 0.8)
    top = 0.5 + 0.018 * x - 0.012 * y
    d = sdf.smax(r - rt, np.maximum(z - top, -0.22 - z), 0.012)
    if detail:
        # checks across the end grain, axe scars on the top
        for a0, w, rin in ((0.3, 0.0024, 0.07), (2.3, 0.002, 0.1), (3.8, 0.0028, 0.05), (5.2, 0.0018, 0.13)):
            lx = np.cos(a0) * y - np.sin(a0) * x
            ahead = np.cos(a0) * x + np.sin(a0) * y
            cr = np.maximum(np.abs(lx - 0.012 * np.sin(r * 17.0 + a0)) - w * _ss(rin, rin + 0.07, r), np.maximum(rin - r, np.maximum(-ahead, top - 0.016 - z)))
            d = np.maximum(d, -cr)
        for cx, cy, a0, L_ in ((0.05, 0.0, 0.3, 0.16), (-0.12, 0.08, 1.2, 0.11), (0.13, -0.14, 2.2, 0.12), (-0.06, -0.12, 0.8, 0.1), (0.0, 0.17, 2.7, 0.09)):
            u_ = (x - cx) * math.cos(a0) + (y - cy) * math.sin(a0)
            v_ = -(x - cx) * math.sin(a0) + (y - cy) * math.cos(a0)
            scar = np.maximum(np.maximum(np.abs(u_) - L_, np.abs(v_) - 0.006), top - 0.012 - z)
            d = np.maximum(d, -scar)
    if masks is not None:
        nb = Noise(31)
        bk = nb.fbm(np.stack([th * 3.0, r * 8.0, z * 2.5], 1).astype(np.float32), 3)
        masks["bark"] = ((z < top - 0.02) & (bk > -0.22)).astype(np.float32)
        masks["scales"] = bk
    return d


def rough_bark(ob, m):
    Vg = shapes.verts_of(ob)
    ob.data.update()
    nor = np.empty(len(Vg) * 3, np.float32)
    ob.data.vertex_normals.foreach_get("vector", nor)
    nor = nor.reshape(-1, 3).astype(np.float64)
    nz = Noise(37)
    plates = nz.ridged(Vg.astype(np.float32) * 22.0, 3)
    fine = nz.fbm(Vg.astype(np.float32) * 70.0, 2)
    off = m["bark"] * (0.011 * plates + 0.002 * fine) + (1.0 - m["bark"]) * 0.0012 * fine
    shapes.set_verts(ob, Vg + nor * off[:, None])


def _bark_paint(ob, field):
    v = shapes.verts_of(ob).astype(np.float32)
    m = {}
    field(v, True, masks=m)
    n = len(v)
    col = np.tile(S(140, 106, 72), (n, 1))
    PC.set_paint(ob, col, m["bark"].astype(np.float32), moss=np.ones(n, np.float32))
    return m


def planter_log_parts(high=False):
    lo, hi = (-0.72, -0.32, -0.04), (0.72, 0.32, 0.46)
    if high:
        ob = sdf.mesh(lambda P: plog_field(P, True), lo, hi, 0.0042, name="plog_high", mat=SLOT, part="plk")
        m = _bark_paint(ob, plog_field)
        rough_bark(ob, m)
        parts = [ob]
    else:
        parts = [field_low(plog_field, lo, hi, 460, "plk", vox=0.01)]
    prof = [(0.0, 0.24), (0.172, 0.3), (0.16, 0.345), (0.1, 0.372), (0.0, 0.378)]
    soil = shapes.lathe(prof, 36 if high else 8, name="pls", mat=SLOT, part="pls", seed=3, wobble=0.09, wobble_freq=2.6)
    v = shapes.verts_of(soil)
    v[:, 0] *= 3.2
    shapes.set_verts(soil, v)
    if high:
        shapes.subdivide(soil, 2)
        shapes.displace(soil, [{"kind": "fbm", "freq": 14.0, "amp": 0.012, "octaves": 3}], seed=3)
    parts.append(soil)
    for k, (x_, w_) in enumerate(((-0.42, 0.06), (0.44, 0.07))):
        wd = shapes.chamfered_box((w_ * 2, 0.5 + 0.03 * k, 0.15), 0.012, jitter=0.01, seed=9 + k, name=f"plw{k}", mat=SLOT, part=f"plw{k}")
        v = shapes.verts_of(wd)
        # (wedge-shaped: narrow at the top)
        v[:, 1] *= 1.0 - 1.1 * (v[:, 2] + 0.075)
        v[:, 0] += x_ + wd.location.x
        v[:, 2] += 0.03
        shapes.set_verts(wd, v)
        if high:
            shapes.subdivide(wd, 4)
            shapes.displace(wd, [{"kind": "fbm", "freq": 40.0, "amp": 0.002, "octaves": 2}], seed=k)
        parts.append(wd)
    return parts


CHIPS = [(0.55, 0.3, 0.2, 0.06), (-0.5, 0.42, 1.3, 0.07), (0.2, -0.62, 2.1, 0.055), (-0.62, -0.2, 0.5, 0.05), (0.68, -0.26, 2.7, 0.065), (0.1, 0.62, 0.9, 0.05)]


def chopping_parts(high=False):
    lo, hi = (-0.42, -0.42, -0.25), (0.42, 0.42, 0.56)
    if high:
        ob = sdf.mesh(lambda P: chop_field(P, True), lo, hi, 0.0034, name="chop_high", mat=SLOT, part="chb")
        m = _bark_paint(ob, chop_field)
        rough_bark(ob, m)
        parts = [ob]
    else:
        parts = [field_low(chop_field, lo, hi, 300, "chb", vox=0.01)]
    # the axe, stuck in the block: its stone head in a scar, a long handle
    head = shapes.hull_rock((0.1, 0.34, 0.24), points=16, cuts=2, seed=71, name="chs", mat=SLOT, part="chs", cut_depth=(0.01, 0.03))
    shapes.subdivide(head, 1)
    shapes.subsurf(head, 2 if not high else 3)
    if not high:
        sdf.decimate(head, 40)
    v = shapes.verts_of(head)
    v[:, 2] += 0.58
    v[:, 0] += 0.05
    v[:, 1] += 0.03
    shapes.set_verts(head, v)
    parts.append(head)
    hd = shapes.sweep(shapes.circle_section(0.022, 12 if high else 4, 0.1, 5), [(0.05, -0.02, 0.57), (0.05, -0.3, 0.74), (0.05, -0.62, 0.95)], scale=lambda t: 1.0 - 0.12 * t, name="chh", mat=SLOT, part="chh", path_subdiv=6 if high else 0)
    parts.append(hd)
    parts.append((shapes.rope_lashing if high else shapes.rope_collar)((0.05, -0.05, 0.585), (0, -0.85, 0.53), 0.034, 4, 0.0065, seed=4, name="chr", mat=SLOT, part="chr", **(dict(steps=20, sides=8, tails=0.0) if high else dict(seg=6))))
    for k, (x_, y_, a_, r_) in enumerate(CHIPS):
        d_ = Vector((math.cos(a_), math.sin(a_), 0)) * (0.09 + r_ * 1.2)
        p = Vector((x_, y_, r_ * 0.1))
        ch = shapes.sweep([(r_, -r_ * 0.2), (0.0, r_ * 0.28), (-r_, -r_ * 0.2)], [tuple(p - d_), tuple(p + d_)], name=f"chx{k}", mat=SLOT, part=f"chx{k}")
        if high:
            shapes.subdivide(ch, 4)
            shapes.displace(ch, [{"kind": "fbm", "freq": 30.0, "amp": 0.004, "octaves": 2}], seed=k)
        parts.append(ch)
    return parts


FW = []


def _fw():
    rng = random.Random(98)
    out = []
    L = 0.92
    z = 0.0
    for row in range(4):
        n = 5 - (row // 2)
        for k in range(n):
            x = -L / 2 + (k + 0.5) * L / n + rng.uniform(-0.022, 0.022) + (0.04 if row % 2 else 0.0)
            r = rng.uniform(0.068, 0.088)
            y0, y1 = -0.2 - rng.uniform(0, 0.05), 0.18 + rng.uniform(0, 0.06)
            # (split halves: most lying flat side down or up, a few on edge)
            turn = rng.choice((0.0, 0.0, math.pi, math.pi, 0.5, -0.45)) + rng.uniform(-0.15, 0.15)
            out.append((x, y0, y1, z + r * 0.66, r, turn, len(out)))
        z += 0.112
    return out


FW = _fw()


def firewood_parts(high=False):
    parts = []
    for x, y0, y1, z, r, turn, k in FW:
        # a split billet: a wedge of a round: bark on the curved side, in a stack each turned its own way
        n_arc = 14 if high else 4
        sec = []
        for i in range(n_arc + 1):
            a = -1.42 + 2.84 * i / n_arc
            sec.append((r * 1.12 * math.sin(a), -r * 0.4 + r * 1.12 * math.cos(a)))
        q = []
        for u_, v_ in sec:
            c, s_ = math.cos(turn), math.sin(turn)
            q.append((u_ * c - v_ * s_, u_ * s_ + v_ * c))
        # (a counter-clockwise section; the wedge is listed clockwise before the turn)
        ob = shapes.sweep(q[::-1], [(x, y0, z), (x + 0.004 * math.sin(k), 0.5 * (y0 + y1), z + 0.003), (x, y1, z)], name=f"fwd{k}", mat=SLOT, part=f"fwd{k}", up=(0, 0, 1), path_subdiv=6 if high else 0)
        if high:
            shapes.subdivide(ob, 3)
            shapes.displace(ob, [{"kind": "fbm", "freq": 22.0, "amp": 0.003, "octaves": 3}, {"kind": "fbm", "freq": 80.0, "amp": 0.001, "octaves": 2}], seed=k)
        parts.append(ob)
    return parts


# ---------------------------------------------------------------- the ladder, the tools, the mats (wave 2)

def pole(a, b, r, name, high, seed=0, wander=0.012, taper=0.14, sides=6):
    """A peeled pole, never straight: one bend, a bit of wander."""
    rng = random.Random(seed + 700)
    a, b = Vector(a), Vector(b)
    m1 = a.lerp(b, 0.33) + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)) * wander
    m2 = a.lerp(b, 0.68) + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)) * wander
    ob = shapes.sweep(shapes.circle_section(r, 16 if high else sides, 0.1, seed), [tuple(a), tuple(m1), tuple(m2), tuple(b)], scale=lambda t: 1.0 - taper * t, name=name, mat=SLOT, part=name, path_subdiv=10 if high else 0)
    if high:
        shapes.displace(ob, [{"kind": "fbm", "freq": 26.0, "amp": 0.0016, "octaves": 3}, {"kind": "voronoi", "freq": 22.0, "amp": 0.0009}], seed=seed)
    return ob


def lash(c, axis, r, wraps, rope_r, name, high, seed=0, seg=6):
    if high:
        return shapes.rope_lashing(tuple(c), tuple(axis), r, wraps, rope_r, seed=seed, name=name, mat=SLOT, part=name, steps=20, sides=8, tails=0.0)
    return shapes.rope_collar(tuple(c), tuple(axis), r, wraps, rope_r, seed=seed, name=name, mat=SLOT, part=name, seg=seg)


def ladder_parts(high=False):
    foot, top = Vector((0.0, 0.95, -0.05)), Vector((0.0, 0.0, 2.6))
    t = (top - foot).normalized()
    side = Vector((1, 0, 0))
    parts = []
    w = 0.5
    for e, sd in ((-1, 3), (1, 4)):
        parts.append(pole(foot + side * (e * w * 0.5), top + side * (e * w * 0.46) + t * 0.13, 0.037 + 0.002 * e, f"lad{sd}", high, seed=sd, wander=0.016))
    L = (top - foot).length
    n = int((L - 0.2) / 0.32)
    for k in range(n):
        f = (k + 0.7) / (n + 0.4)
        c = foot.lerp(top, f) + t * (0.012 * math.sin(k * 2.7))
        wk = w * (0.5 - 0.04 * f) + 0.045 + 0.012 * math.sin(k * 1.9)
        tilt = Vector((0, 0, 0.012 * math.sin(k * 1.3)))
        parts.append(pole(c - side * wk - tilt, c + side * wk + tilt, 0.021 + 0.002 * math.sin(k * 3.1), f"lar{k}", high, seed=10 + k, wander=0.004, taper=0.06, sides=4))
        for e in (-1, 1):
            q = c + side * (e * (wk - 0.05))
            parts.append(lash(q, t, 0.028, 3, 0.006, f"lal{k}_{e + 1}", high, seed=k * 3 + e + 2, seg=5))
    return parts


T_TOPS = [(-0.45, -0.27, 1.42), (-0.12, -0.28, 1.52), (0.2, -0.26, 1.32), (0.48, -0.28, 1.37)]  # (wave 2: from y -0.12: Village puts them 0.3 m off the wall, so the tops leaned on air)
T_FEET = [(-0.55, 0.42, 0.0), (-0.2, 0.45, 0.02), (0.28, 0.4, 0.0), (0.62, 0.38, 0.0)]


def tools_parts(high=False):
    parts = []
    V = Vector
    # the hoe: a stone blade lashed to the foot of the shaft
    f, t_ = V(T_FEET[0]), V(T_TOPS[0])
    ax = (t_ - f).normalized()
    parts.append(pole(f + ax * 0.04, t_, 0.024, "tog0", high, seed=31))
    bl = shapes.hull_rock((0.2, 0.26, 0.05), points=14, cuts=2, seed=77, name="tos0", mat=SLOT, part="tos0", cut_depth=(0.004, 0.012))
    shapes.subdivide(bl, 1)
    shapes.subsurf(bl, 2 if not high else 3)
    if not high:
        sdf.decimate(bl, 40)
    v = shapes.verts_of(bl)
    c0 = f + ax * 0.1 + V((0, 0.09, -0.03))
    ca, sa = math.cos(0.5), math.sin(0.5)
    shapes.set_verts(bl, np.stack([v[:, 0] + c0.x, v[:, 1] * ca - v[:, 2] * sa + c0.y, v[:, 1] * sa + v[:, 2] * ca + c0.z], 1))
    parts.append(bl)
    parts.append(lash(f + ax * 0.15, ax, 0.036, 5, 0.0065, "tol0", high, seed=1, seg=6))
    # the rake: a crossbar, pegs, a forked brace of cord
    f, t_ = V(T_FEET[1]), V(T_TOPS[1])
    ax = (t_ - f).normalized()
    parts.append(pole(f + ax * 0.08, t_, 0.022, "tog1", high, seed=32))
    c = f + ax * 0.08
    parts.append(pole(c - V((0.23, 0, 0)), c + V((0.23, 0, 0.012)), 0.024, "tog2", high, seed=33, wander=0.004, taper=0.05))
    parts.append(lash(c + ax * 0.012, ax, 0.031, 4, 0.006, "tol1", high, seed=2, seg=6))
    for p_ in range(6):
        q = c + V((-0.19 + p_ * 0.076, 0, 0.003 * math.sin(p_ * 2.0)))
        parts.append(pole(q, q + V(((p_ - 2.5) * 0.002, 0.075, -0.09)), 0.0105 + 0.001 * math.sin(p_ * 3.0), f"top{p_}", high, seed=40 + p_, wander=0.002, taper=0.45, sides=3))
    # the broom: real twigs, bound
    f, t_ = V(T_FEET[2]), V(T_TOPS[2])
    ax = (t_ - f).normalized()
    parts.append(pole(f + ax * 0.32, t_, 0.022, "tog3", high, seed=34))
    head_top = f + ax * 0.46
    if high:
        rng = random.Random(61)
        n = 70
        for i in range(n):
            a = rng.uniform(0, 6.283)
            rb = 0.018 + rng.uniform(0, 0.034)
            rt = rng.uniform(0.03, 0.11) * (0.4 + 0.6 * (rb / 0.052))
            top = head_top + V((math.cos(a) * rb, math.sin(a) * rb, 0))
            bot = f + V((math.cos(a) * rt * 1.2, math.sin(a) * rt * 0.7, rng.uniform(-0.012, 0.02)))
            parts.append(shapes.sweep(shapes.circle_section(rng.uniform(0.0035, 0.0055), 5, 0.0, i), [tuple(top), tuple(top.lerp(bot, 0.55) + V((rng.uniform(-1, 1), rng.uniform(-1, 1), 0)) * 0.008), tuple(bot)], name=f"twig{i}", mat=SLOT, part="tob", path_subdiv=2))
    else:
        d_ = (f - head_top).normalized()
        sec = shapes.circle_section(1.0, 7, 0.1, 5)
        parts.append(shapes.sweep([(0.05 * x_, 0.05 * y_) for x_, y_ in sec], [tuple(head_top), tuple(head_top.lerp(f, 0.45)), tuple(f)], scale=lambda t: (0.72 + 1.5 * t, 0.72 + 0.7 * t), name="tob", mat=SLOT, part="tob"))
    parts.append(lash(f + ax * 0.42, ax, 0.046, 6, 0.0065, "tol2", high, seed=3, seg=7))
    # the digging stick, its grip wound
    f, t_ = V(T_FEET[3]), V(T_TOPS[3])
    ax = (t_ - f).normalized()
    parts.append(pole(f, t_, 0.026, "tog4", high, seed=35, taper=-0.1))
    parts.append(lash(t_ - ax * 0.2, ax, 0.031, 9, 0.0062, "tol3", high, seed=4, seg=6))
    return parts


MAT_W, MAT_H = 1.5, 1.0


def mat_tone(u_, v_, rows):
    """A plaited reed mat: rows of reed of slightly different tones, a band of older darker reed at each end, one patch of pale new reed."""
    rng = np.random.RandomState(4)
    tone = rng.uniform(0.0, 1.0, 256)[rows % 256]
    pale, reed, dark = np.array(S(190, 168, 124), np.float32), np.array(S(158, 132, 90), np.float32), np.array(S(100, 82, 60), np.float32)
    col = reed[None] * (1 - tone[:, None]) + pale[None] * tone[:, None]
    ends = (np.abs(u_) > MAT_W * 0.5 - 0.17) & (np.abs(u_) < MAT_W * 0.5 - 0.12)
    col = np.where(ends[:, None], dark[None] * (0.8 + 0.4 * tone[:, None]), col)
    return col


def mats_parts(high=False):
    if not high:
        nx, ny = 10, 7
        verts, faces, uvs = [], [], []
        for j in range(ny + 1):
            for i in range(nx + 1):
                u_, v_ = (i / nx - 0.5) * MAT_W, (j / ny - 0.5) * MAT_H
                z_ = 0.016 + 0.012 * math.sin(u_ * 3.1 + 0.6) * math.sin(v_ * 4.0 + 1.0) + 0.03 * max(0.0, abs(u_) - MAT_W * 0.5 + 0.12) ** 0.8
                verts.append((u_ + 0.03 * v_, v_ - 0.03 * u_, z_))
                uvs.append((u_, v_))
        for j in range(ny):
            for i in range(nx):
                a = j * (nx + 1) + i
                faces.append((a, a + 1, a + nx + 2, a + nx + 1))
        loop_uv = [uvs[vi] for f in faces for vi in f]
        flat = shapes.from_arrays("mata", verts, faces, loop_uv=loop_uv, mat=SLOT, part="mata")
    else:
        step = 0.0024
        nx, ny = int(MAT_W / step), int(MAT_H / step)
        U, V_ = np.meshgrid(np.linspace(-MAT_W * 0.5, MAT_W * 0.5, nx), np.linspace(-MAT_H * 0.5, MAT_H * 0.5, ny))
        row = 0.021
        k = (V_ + 0.003 * np.sin(U * 9.0)) / row
        ki = np.floor(k).astype(np.int64)
        fr = k - ki
        sect = np.sqrt(np.clip(1.0 - (2.0 * fr - 1.0) ** 2, 0.0, 1.0))
        stake = U / 0.028
        over = np.cos(math.pi * (stake + ki))
        h = 0.0035 * sect ** 0.7 + 0.0024 * over * sect
        Z = 0.016 + 0.012 * np.sin(U * 3.1 + 0.6) * np.sin(V_ * 4.0 + 1.0) + 0.03 * np.maximum(0.0, np.abs(U) - MAT_W * 0.5 + 0.12) ** 0.8 + h
        X = U + 0.03 * V_
        Y = V_ - 0.03 * U
        verts = np.stack([X.ravel(), Y.ravel(), Z.ravel()], 1)
        I, J = np.meshgrid(np.arange(ny - 1), np.arange(nx - 1), indexing="ij")
        a = I * nx + J
        q = np.stack([a.ravel(), (a + 1).ravel(), (a + nx + 1).ravel(), (a + nx).ravel()], 1)
        me = bpy.data.meshes.new("mata_h")
        me.vertices.add(len(verts))
        me.vertices.foreach_set("co", verts.astype(np.float32).ravel())
        me.loops.add(q.size)
        me.loops.foreach_set("vertex_index", q.ravel().astype(np.int32))
        me.polygons.add(len(q))
        me.polygons.foreach_set("loop_start", (np.arange(len(q)) * 4).astype(np.int32))
        me.update(calc_edges=True)
        me.validate()
        me.shade_smooth()
        flat = bpy.data.objects.new("mata_h", me)
        bpy.context.scene.collection.objects.link(flat)
        flat["part"] = "mata"
        col = mat_tone(U.ravel(), V_.ravel(), ki.ravel() + 128) * (0.72 + 0.28 * (0.5 + 0.5 * over.ravel()))[:, None] * (0.74 + 0.26 * sect.ravel())[:, None]
        PC.set_paint(flat, np.clip(col, 0, 1), np.ones(len(col), np.float32))
    parts = [flat]
    # the other, rolled up: a spiral end, two ties
    p0, p1 = Vector((-0.6, -0.78, 0.1)), Vector((0.55, -0.72, 0.1))
    roll = shapes.sweep(shapes.circle_section(0.1, 48 if high else 8, 0.03, 3), [tuple(p0), tuple(p0.lerp(p1, 0.5) + Vector((0, 0.008, -0.004))), tuple(p1)], name="matb", mat=SLOT, part="matb", path_subdiv=40 if high else 1)
    if high:
        v = shapes.verts_of(roll)
        c_ = np.array((p0.x, p0.y, p0.z), np.float32)
        s_ = np.clip((v[:, 0] - p0.x) / (p1.x - p0.x), 0.0, 1.0)
        centre_y = p0.y + (p1.y - p0.y) * s_
        rel_y, rel_z = v[:, 1] - centre_y, v[:, 2] - p0.z
        ang = np.arctan2(rel_z, rel_y)
        kx = np.floor(v[:, 0] / 0.021).astype(np.int64)
        fx = v[:, 0] / 0.021 - kx
        sectx = np.sqrt(np.clip(1.0 - (2.0 * fx - 1.0) ** 2, 0.0, 1.0))
        overx = np.cos(math.pi * (ang * 0.1 / 0.028 + kx))
        rr = 1.0 + (0.0035 * sectx ** 0.7 + 0.0024 * overx * sectx) / 0.1
        shapes.set_verts(roll, np.stack([v[:, 0], centre_y + rel_y * rr, p0.z + rel_z * rr], 1))
        col = mat_tone(v[:, 0], v[:, 1], kx + 128) * (0.72 + 0.28 * (0.5 + 0.5 * overx))[:, None] * (0.74 + 0.26 * sectx)[:, None]
        PC.set_paint(roll, np.clip(col, 0, 1), np.ones(len(col), np.float32))
    parts.append(roll)
    for k, x_ in enumerate((-0.32, 0.28)):
        yc = p0.y + (p1.y - p0.y) * (x_ - p0.x) / (p1.x - p0.x)
        parts.append(lash((x_, yc, 0.1), (1, 0.05, 0), 0.103, 3, 0.0065, f"matl{k}", high, seed=k + 5, seg=9))
    return parts


# ---------------------------------------------------------------- the extras on the kit's own slots: cloth, ribbons

RIB = [(0.86, 0.5, 0.4), (0.8, 0.66, 0.36), (0.52, 0.56, 0.32)]


def plaza_cloth():
    rng = random.Random(271)
    kit = vk.Kit("plaza_post")
    g = kit.geo
    vk.cloth(g, Vector((0.33, 0.07, 2.5)), Vector((1, 0, 0)), Vector((0, 0, -1)), 0.5, 1.35, kit.m("cloth"), rng, cols=3, rows=7, fold=0.03, cell=0)
    for k in range(2):
        a = 2 * math.pi * k / 2 + 1.0
        vk.ribbon(g, Vector((math.cos(a) * 0.12, math.sin(a) * 0.12, 2.36)), Vector((0, 0, -1)), rng.uniform(0.7, 1.05), 0.075, kit.m("ribbon"), rng, tint=RIB[k])
    return vc.to_object(g, "plaza_cloth")


# ---------------------------------------------------------------- the page

ASSETS = ["plaza_post", "carved_post", "bench", "stool", "gourd_small", "fire_ring", "planter_log", "chopping_block", "firewood", "ladder", "tools", "mats"]


def low_parts(a):
    glow = None
    if a == "plaza_post":
        parts, glow = plaza_parts(False)
    elif a == "carved_post":
        parts = carved_parts(False)
    elif a == "bench":
        parts = bench_parts(False)
    elif a == "stool":
        parts = stool_parts(False)
    elif a == "gourd_small":
        parts, glow = gourd_small_parts(False)
    elif a == "planter_log":
        parts = planter_log_parts(False)
    elif a == "chopping_block":
        parts = chopping_parts(False)
    elif a == "firewood":
        parts = firewood_parts(False)
    elif a == "ladder":
        parts = ladder_parts(False)
    elif a == "tools":
        parts = tools_parts(False)
    elif a == "mats":
        parts = mats_parts(False)
    else:
        parts = fire_parts(False)
    return parts, glow


def high_parts(a):
    if a == "plaza_post":
        return plaza_parts(True)[0]
    if a == "carved_post":
        return carved_parts(True)
    if a == "bench":
        return bench_parts(True)
    if a == "stool":
        return stool_parts(True)
    if a == "gourd_small":
        return gourd_small_parts(True)[0]
    if a == "planter_log":
        return planter_log_parts(True)
    if a == "chopping_block":
        return chopping_parts(True)
    if a == "firewood":
        return firewood_parts(True)
    if a == "ladder":
        return ladder_parts(True)
    if a == "tools":
        return tools_parts(True)
    if a == "mats":
        return mats_parts(True)
    return fire_parts(True)


def kind_of(a, nm):
    if nm in ("post", "cpost", "stool"):
        return KIND_WOOD
    if nm in ("bench", "plk"):
        return KIND_WOODX
    if nm == "chb":
        return KIND_WOOD
    if nm == "pls":
        return KIND_SOIL
    if nm in ("chs", "tos0"):
        return KIND_STONE
    if nm.startswith("mata") or nm == "matb":
        return KIND_MAT
    if nm == "tob":
        return KIND_ROPE
    if nm == "ppa" or nm.startswith(("frw", "plw", "chh", "chx", "fwd", "lad", "lar", "tog", "top")):
        return KIND_WOODM
    if nm.startswith("frl"):
        return KIND_CHAR
    if nm.startswith("frc"):
        return KIND_CHAR
    if nm.startswith(("pst", "frs")):
        return KIND_STONE
    if nm == "frash":
        return KIND_ASH
    if nm in ("ppg", "gsm"):
        return KIND_GOURD
    if nm.endswith("_bead"):
        return KIND_WOODM
    return KIND_ROPE


DENSITY = (("post", 1.25), ("cpost", 1.25), ("bench", 1.0), ("stool", 1.2), ("gsm", 1.5), ("ppg_cap", 1.0), ("ppg", 1.3), ("frs", 0.8), ("frash", 0.75), ("frl", 0.7), ("frc", 0.5), ("frw", 0.7), ("pst", 0.6), ("pp_", 0.9), ("ppa", 0.9), ("plk", 0.9), ("pls", 0.4), ("plw", 0.5), ("chb", 0.9), ("chs", 0.6), ("chh", 0.6), ("chx", 0.4), ("chr", 0.6), ("fwd", 0.55), ("lad", 0.6), ("lar", 0.6), ("lal", 0.5), ("tog", 0.75), ("top", 0.6), ("tos", 0.8), ("tol", 0.7), ("tob", 0.8), ("mata", 0.75), ("matb", 0.7), ("matl", 0.6))


def plan(a):
    """Light: small props, one critique round. Part boxes are wide on purpose; the report still checks floating parts, faceting, ground and the budget."""
    parts_, _ = low_parts(a)
    ps = []
    for o in parts_:
        lo_, hi_ = shapes.bounds([o])
        c = (lo_ + hi_) * 0.5
        sz = hi_ - lo_
        ps.append({"name": o.get("part", o.name), "center": [c.x, c.y, c.z], "size": [sz.x, sz.y, sz.z], "attach": "frash" if o.get("part", o.name).startswith("frc") else ("free" if o.get("part", o.name).startswith("fwd") else ("ground" if lo_.z < 0.03 else "free")), "material": SLOT, "tol": 0.6, "allow_primitive": True, "open": True})
    for o in parts_:
        shapes.remove(o)
    kind = {"bench": {"kind": "bench"}, "stool": {"kind": "stool"}}.get(a, {})
    return {"asset": a, **kind, "budget_tris": [50, 3400], "ground": {"sink_min": 0.0, "sink_max": 0.6}, "parts": ps, "thresholds": {}}


def paint_page(low, maps, maps_dir):
    import asset_textures as tex
    size = PAGE
    met = bake.uv_coords(low, "met", size)
    zp = bake.uv_coords(low, "zp", size)
    xy = bake.uv_coords(low, "xy", size)
    z, pk = zp[..., 0], np.round(zp[..., 1]).astype(np.int32)
    kind = pk % 10
    pid = pk // 10
    x, y = xy[..., 0], xy[..., 1]
    wear, cavity = bake.masks_from_curvature(maps["curvature"]["array"])
    ao = np.clip(maps["ao"]["array"][..., 0], 0, 1)
    nobj = maps["nobj"] * 2.0 - 1.0
    up = nobj[..., 2]
    paint = np.clip(maps["paint"][..., :3], 0, 1)
    pm = maps["pmask"]
    p_amt, p_glow, p_solid = pm[..., 0], pm[..., 1], pm[..., 2]
    wood, _, _, wood_h, _ = PC.sw(os.path.join(INBOX, "props_r_wood_old", "wood_old.png"), 1024, 1.0)
    rock, _, _, rock_h, _ = PC.sw(os.path.join(lib.TEXTURES, "vegetation", "rock_field.png"), 1024, 1.4)
    gourd, _, _, _, _ = PC.sw(os.path.join(INBOX, "props_11_gourd_swatch", "gourd_skin.png"), 1024, 0.4)
    weave, _, _, _, _ = PC.sw(os.path.join(INBOX, "props_07_weave_swatch", "weave_wicker.png"), 1024, 0.4)
    moss_tex = img.load(os.path.join(lib.TEXTURES, "vegetation", "moss_surface.png"))[..., :3]
    H, W = z.shape
    lin = np.zeros((H, W, 3), np.float32)
    rough = np.full((H, W), 0.9, np.float32)
    th = np.arctan2(x, y)
    m_v = kind == KIND_WOOD
    m_x = kind == KIND_WOODX
    m_m = kind == KIND_WOODM
    m_wood = m_v | m_x | m_m
    uv_v = np.stack([th * 0.2 % 1.0, z * 0.9], -1)
    uv_x = np.stack([(y + z * 0.7) * 0.9, x * 0.9], -1)
    uv_m = np.stack([met[..., 0] * 0.9, met[..., 1] * 0.9], -1)
    uv_w = np.where(m_x[..., None], uv_x, np.where(m_m[..., None], uv_m, uv_v))
    # (bench legs: vertical grain)
    is_leg = m_x & (z < 0.3) & (up < 0.5) & (pid == 2)
    uv_w = np.where(is_leg[..., None], np.stack([(x + y) * 0.9, z * 0.9], -1), uv_w)
    w_c = img.to_lin(bake.sample_tiled(wood, uv_w, (1.0, 1.0))[..., :3])
    w_h = bake.sample_tiled(wood_h[..., None], uv_w, (1.0, 1.0))[..., 0]
    big = bake.sample_tiled(img.luma(wood)[..., None], np.stack([(x + th * 0.3) * 0.21, z * 0.22], -1), (1.0, 1.0))[..., 0]
    big = (big - float(np.mean(big[m_wood]))) * 3.2
    y_n = img.luma(w_c)[..., None]
    y_n = y_n / max(float(np.mean(y_n[m_wood])), 1e-3)
    hue = np.clip(w_c / np.maximum(img.luma(w_c)[..., None], 1e-3), 0.0, 4.0) ** 0.5
    tones = np.zeros((H, W, 3), np.float32)
    for k, c in enumerate(((168, 144, 116), (160, 136, 108), (166, 134, 100), (150, 122, 92), (150, 124, 96), (138, 114, 90), (146, 118, 88), (150, 124, 94), (164, 134, 100), (152, 128, 98), (162, 136, 104), (150, 124, 94))):
        tones[pid == k] = S(*c)
    base = tones * (0.42 + 0.58 * y_n) * hue * (1.0 + 0.5 * np.clip(big, -0.6, 0.6))[..., None]
    lin[m_wood] = base[m_wood]
    bleach = _ss(0.05, 0.85, up)[..., None] * 0.42
    lin = np.where(m_wood[..., None], lin * (1 - bleach) + S(180, 168, 148) * (0.7 + 0.3 * y_n) * bleach, lin)
    shelter = np.clip((0.8 - ao) * 2.0, 0.0, 1.0)[..., None] * 0.7
    lin = np.where(m_wood[..., None], lin * (1 - shelter) + S(128, 84, 44) * (0.55 + 0.45 * y_n) * shelter, lin)
    # the seats' worn tops: warm, darker from hands, a little polish
    worn = ((pid == 2) | (pid == 3)) & m_wood & (up > 0.8)
    wk = worn[..., None] * 0.74
    lin = lin * (1 - wk) + S(150, 110, 70) * (0.7 + 0.42 * y_n) * wk
    # end grain on the seat's ends
    eg = m_x & (np.abs(nobj[..., 0]) > 0.72)
    if eg.any():
        lg = img.to_lin(bake.sample_tiled(wood, np.stack([z * 1.1 + 0.3, y * 1.6], -1), (1.0, 1.0))[..., :3])
        lin = np.where(eg[..., None], lg * np.array((0.86, 0.72, 0.58), np.float32), lin)
    # end grain: the block's top, each billet's ends: rings and a warm cut
    rr_ = np.hypot(x, y)
    m_top = (pid == 7) & m_v & (up > 0.8)
    m_end = (pid == 8) & m_m & (np.abs(nobj[..., 1]) > 0.72)
    if m_top.any():
        rings = 0.5 + 0.5 * np.sin(rr_ * 150.0 + 3.0 * np.sin(rr_ * 22.0) + np.arctan2(y, x) * 0.7)
        cut_c = S(156, 122, 86) * (0.66 + 0.34 * rings[..., None]) * (0.75 + 0.25 * y_n)
        lin = np.where(m_top[..., None], cut_c, lin)
    if m_end.any():
        rings = 0.5 + 0.5 * np.sin((x * 90.0 + z * 110.0) + 2.0 * np.sin(z * 37.0))
        tn = 0.78 + 0.34 * np.sin(x * 47.0 + z * 13.0)[..., None]
        cut_c = S(170, 130, 86) * (0.68 + 0.32 * rings[..., None]) * tn
        lin = np.where(m_end[..., None], cut_c, lin)
    # the billets: the split faces warm and fresh-ish, the rounds in old bark
    m_fwb = (pid == 8) & m_m & ~m_end
    if m_fwb.any():
        bark_n = bake.sample_tiled(wood_h[..., None], np.stack([met[..., 0] * 3.0, met[..., 1]], -1), 1.0)[..., 0]
        # (the round side is whichever lies furthest from a billet's middle: use the low mesh's flat shade through the object normal against the turn is costly: the bark is decided by the height map alone, in long strips)
        strip = _ss(0.42, 0.58, bark_n + 0.26 * np.sin(met[..., 0] * 44.0))
        lin = np.where(m_fwb[..., None], lin * (1 - strip[..., None] * 0.62) + S(70, 54, 42) * (0.7 + 0.6 * bark_n[..., None]) * (strip[..., None] * 0.62), lin)
    # the billets' tone, stick by stick: wood varies
    m_fw = (pid == 8) & m_m & ~m_end
    if m_fw.any():
        tn = 0.84 + 0.3 * np.sin(x * 41.0 + z * 67.0)[..., None]
        lin = np.where(m_fw[..., None], lin * tn, lin)
    # paint
    keep = np.clip(p_amt * (0.5 + 1.4 * cavity - 1.25 * wear + (w_h - 0.5) * 2.2), 0.0, 1.0)
    flake = _ss(0.26, 0.44, w_h + (y_n[..., 0] - 1.0) * 0.5)
    solid_keep = p_amt * flake * (1.0 - 0.75 * np.clip(wear, 0.0, 1.0))
    keep = np.where(p_solid > 0.5, solid_keep, keep) * m_wood
    k_paint = keep[..., None] * 0.92
    lin = np.where(m_wood[..., None], lin * (1 - k_paint) + paint * (0.72 + 0.34 * y_n) * k_paint, lin)
    # dirt and depth
    k = np.clip(wear * 0.42 * (0.5 + w_h), 0.0, 0.55)[..., None]
    lin = np.where(m_wood[..., None], lin * (1 - k) + S(190, 170, 140) * k, lin)
    grime = np.clip(cavity * 0.7 * (1.0 - 0.5 * p_solid), 0.0, 0.8)[..., None]
    lin = np.where(m_wood[..., None], lin * (1 - grime) + S(44, 30, 20) * grime, lin)
    deep = np.clip((0.55 - ao) * 2.2, 0.0, 1.0)[..., None]
    lin = np.where(m_wood[..., None], lin * (1 - deep * 0.72) + S(30, 20, 14) * (deep * 0.72), lin)
    # rain streaks on the posts, and moss where wood faces the sky or meets the ground
    streak = bake.sample_tiled(img.luma(wood)[..., None], np.stack([th * 0.5 % 1.0, z * 0.16], -1), (1.0, 1.0))[..., 0]
    streak = np.clip((float(np.median(streak[m_v])) - streak) * 7.0, 0.0, 1.0)
    st = (streak * m_v * np.clip(1.0 - up * 3.0, 0.0, 1.0) * 0.34)[..., None]
    lin = lin * (1 - st) + S(46, 38, 30) * st
    mk_n = bake.sample_tiled(img.luma(moss_tex)[..., None], np.stack([x, y + z * 0.6], -1) * 1.4, (1.0, 1.0))[..., 0]
    mk_n = (mk_n - float(np.mean(mk_n))) * 3.5 + 0.5
    # (the carved post's slanted top is thick with it; feet are patchy)
    low_moss = _ss(0.32, 0.03, z) * _ss(0.3, 0.6, mk_n) * m_v * 0.8
    top_moss = _ss(0.45, 0.8, up) * _ss(0.3, 0.55, mk_n) * m_v * (z > 2.4)
    mc = img.to_lin(bake.sample_tiled(moss_tex, np.stack([x, y], -1) * 1.6, (1.0, 1.0))[..., :3])
    mc = mc * 0.28 + S(92, 92, 48) * (0.6 + 0.8 * img.luma(mc)[..., None])
    mw = np.clip(np.maximum(low_moss, top_moss), 0.0, 1.0)[..., None] * 0.9
    lin = lin * (1 - mw) + mc * mw
    # ---- stone: rounded field stones, keyed warm, soot inside the fire ring
    m_st = kind == KIND_STONE
    a = np.where(np.abs(nobj[..., 0]) > np.abs(nobj[..., 1]), y, x)
    st_uv = np.stack([a, z + x * 0.3], -1)
    st_uv = np.where((up > 0.65)[..., None], np.stack([x, y], -1), st_uv)
    if m_st.any():
        c = bake.sample_tiled(rock, st_uv, 1.4)[..., :3]
        c_l = img.to_lin(c)
        c_y = img.luma(c_l)[..., None]
        c_m = float(np.mean(c_y[m_st]))
        bigs = bake.sample_tiled(img.luma(rock)[..., None], np.stack([x * 0.3 + 0.2 * z, y * 0.3], -1), 1.4)[..., 0]
        bigs = np.clip((bigs - float(np.mean(bigs[m_st]))) * 4.0, -0.5, 0.5)[..., None]
        lin[m_st] = (S(164, 145, 117) * (0.4 + 0.6 * c_y / max(c_m, 1e-3)) * (1.0 + 1.2 * bigs) * (1.0 + 0.1 * np.array((1.0, 0.0, -1.0), np.float32) * bigs))[m_st]
        rock_n = bake.sample_tiled(rock_h[..., None], st_uv, 1.4)[..., 0]
        mk = np.clip((_ss(0.35, 0.9, up) * 1.1 + (1.0 - ao) * 0.5) * np.clip((rock_n - 0.46) * 4.0, 0.0, 1.0), 0.0, 1.0)
        mk = mk * np.where(pid == 5, 0.0, 1.0)  # (send-back: no moss on a hearth's stones; it read as dark caps with the soot)
        mc2 = img.to_lin(bake.sample_tiled(moss_tex, st_uv, 0.7)[..., :3])
        mc2 = mc2 * 0.3 + S(92, 96, 50) * (0.6 + 0.8 * img.luma(mc2)[..., None])
        lin = np.where(m_st[..., None], lin * (1 - mk[..., None] * 0.86) + mc2 * (mk[..., None] * 0.86), lin)
        lich_n = bake.sample_tiled(img.luma(moss_tex)[..., None], st_uv, 0.55)[..., 0]
        lich = _ss(0.54, 0.7, lich_n + (rock_n - 0.5) * 0.5) * _ss(-0.3, 0.3, up) * (1.0 - mk)
        lin = np.where(m_st[..., None], lin * (1 - lich[..., None] * 0.62) + S(170, 150, 92) * (0.7 + 0.5 * c_y) * (lich[..., None] * 0.62), lin)
        g2 = np.clip(cavity * 0.5 + np.clip(0.6 - ao, 0, 1) * 1.1, 0.0, 0.75)[..., None]
        lin = np.where(m_st[..., None], lin * (1 - g2) + S(30, 26, 22) * g2, lin)
        rough[m_st] = 0.94
        # soot on the faces that look at the fire
        rad = np.maximum(np.hypot(x, y), 1e-3)
        inward = -(nobj[..., 0] * x + nobj[..., 1] * y) / rad
        # (send-back: soot is a stain the smoke leaves on the side that faces the fire, darkest low by the ash, licking up over the inner edge of the top; never a cap on the outside)
        sn = bake.sample_tiled(img.luma(rock)[..., None], np.stack([x, y + z], -1) * 0.9, 1.4)[..., 0] - 0.5
        side = _ss(0.0, 0.6, inward + sn * 0.6 + (rock_n - 0.5) * 0.5) * _ss(0.9, 0.45, up)
        low = _ss(0.36, 0.08, z + sn * 0.08)
        top_in = _ss(0.55, 0.85, up) * _ss(0.04, -0.12, rad - 1.04 + sn * 0.12)
        soot = np.clip(side * (0.55 + 0.45 * low) + top_in * 0.55, 0.0, 1.0) * (pid == 5) * m_st * 0.92
        lin = lin * (1 - soot[..., None]) + S(24, 22, 21) * (0.7 + 0.8 * c_y) * soot[..., None]
        rough[m_st] = np.where(soot[m_st] > 0.3, 0.98, 0.94)
        # (wave 2: the hearth stones read clean: ash dust settled on their tops, grey-brown grime where they sit in the ash and the earth, hearth dirt in the pits)
        dust = np.clip(_ss(0.45, 0.9, up) * _ss(0.48, 0.62, sn + 0.5 + (rock_n - 0.5) * 0.8) * (pid == 5) * m_st, 0.0, 1.0)[..., None] * 0.55
        lin = lin * (1 - dust) + S(150, 144, 136) * (0.85 + 0.3 * c_y) * dust
        base = (_ss(0.2, 0.04, z + sn * 0.05) * (pid == 5) * m_st * 0.6)[..., None]
        lin = lin * (1 - base) + S(70, 62, 54) * (0.8 + 0.4 * c_y) * base
        pits = (np.clip(cavity * 1.2, 0.0, 1.0) * (pid == 5) * m_st * 0.5)[..., None]
        lin = lin * (1 - pits) + S(40, 34, 30) * pits
    m_so = kind == KIND_SOIL
    if m_so.any():
        n_ = bake.sample_tiled(rock_h[..., None], np.stack([x, y], -1) * 1.8, 1.4)[..., 0]
        lin[m_so] = (S(62, 48, 36) * (0.55 + 0.9 * n_)[..., None])[m_so]
        rough[m_so] = 1.0
    m_mt = kind == KIND_MAT
    if m_mt.any():
        lin[m_mt] = paint[m_mt] * (0.86 + 0.26 * bake.sample_tiled(rock_h[..., None], np.stack([x, y], -1), 1.4)[..., 0][m_mt][..., None])
        lin = np.where(m_mt[..., None], lin * (0.55 + 0.45 * ao)[..., None], lin)
        rough[m_mt] = 0.96
    EMBER_GLOW = np.zeros_like(z)
    # ---- ash and charcoal
    m_a = kind == KIND_ASH
    if m_a.any():
        n_ = bake.sample_tiled(rock_h[..., None], np.stack([x, y], -1) * 1.4, 1.4)[..., 0]
        rad = np.hypot(x, y)
        # (warm: the sky is blue and pale neutral ash went to ice)
        bl = bake.sample_tiled(img.luma(rock)[..., None], np.stack([x, y], -1) * 0.5, 1.4)[..., 0]
        bl = _ss(0.42, 0.62, bl + (n_ - 0.5) * 0.5)[..., None]
        ash = S(168, 160, 148) * (0.62 + 0.76 * n_)[..., None] * (1 - bl) + S(84, 78, 72) * (0.7 + 0.6 * n_)[..., None] * bl
        # (send-back, second look: the old dark centre filled the whole bed, a dark plate from the plaza camera; char only under the logs now, the rest grey-white ash)
        cen = _ss(0.52, 0.18, rad + (n_ - 0.5) * 0.6)[..., None]
        ash = ash * (1 - cen * 0.78) + S(30, 27, 25) * (0.8 + 0.5 * n_)[..., None] * (cen * 0.78)
        outer = _ss(0.74, 1.0, rad + (n_ - 0.5) * 0.4)[..., None]
        ash = ash * (1 - outer * 0.7) + S(84, 70, 54) * (0.7 + 0.5 * n_)[..., None] * (outer * 0.7)
        # (send-back: char and half-burnt crumbs through the bed, so it isn't one grey plate; pale ash piled in the lee of the stones)
        chn = bake.sample_tiled(img.luma(rock)[..., None], np.stack([x * 1.9 + 0.31, y * 1.9 - 0.17], -1), 1.4)[..., 0]
        ch = (_ss(0.5, 0.64, chn + (n_ - 0.5) * 0.7) * (1.0 - outer[..., 0]) * 0.8)[..., None]
        ash = ash * (1 - ch) + S(30, 26, 23) * (0.7 + 0.7 * n_)[..., None] * ch
        fl = (_ss(0.66, 0.74, bake.sample_tiled(rock_h[..., None], np.stack([x, y], -1) * 5.0, 1.4)[..., 0]) * 0.7)[..., None]
        ash = ash * (1 - fl) + S(196, 188, 176) * fl
        ash = ash * (0.5 + 0.5 * ao)[..., None]
        lin[m_a] = ash[m_a]
        rough[m_a] = 1.0
    m_c = kind == KIND_CHAR
    if m_c.any():
        n_ = bake.sample_tiled(wood_h[..., None], np.stack([met[..., 0], met[..., 1]], -1) * 1.2, 1.0)[..., 0]
        burnt = S(24, 21, 20) * (0.7 + 0.9 * n_)[..., None]
        # (where the fire hasn't reached: brown wood at the outer ends)
        rad = np.hypot(x, y)
        raw = img.to_lin(bake.sample_tiled(wood, np.stack([met[..., 0] * 0.9, met[..., 1] * 0.9], -1), (1.0, 1.0))[..., :3]) * 0.8
        k_raw = (_ss(0.42, 0.62, rad + (n_ - 0.5) * 0.25) * (z < 0.5))[..., None]
        lin[m_c] = (burnt * (1 - k_raw) + raw * k_raw)[m_c]
        lin = np.where(m_c[..., None], lin * (1.0 - np.clip(cavity * 0.6, 0, 0.7))[..., None], lin)
        rough[m_c] = 0.95
        # (wave 2: the coals hardly showed: glowing cracks in what lies in the ash under the fire, dull red by day, alight at dusk through ORM.b)
        crack_n = bake.sample_tiled(wood_h[..., None], np.stack([met[..., 0] * 3.1, met[..., 1] * 3.1], -1), 1.0)[..., 0]
        hot = _ss(0.22, 0.06, z) * _ss(0.78, 0.5, rad) * (pid == 5)
        ember_k = np.clip(_ss(0.4, 0.62, crack_n + (1.0 - ao) * 0.5) * hot * m_c, 0.0, 1.0)
        lin = lin * (1 - ember_k[..., None] * 0.85) + S(168, 58, 18) * (ember_k[..., None] * 0.85)
        EMBER_GLOW[...] = ember_k
    # ---- rope
    m_r = kind == KIND_ROPE
    if m_r.any():
        c = img.to_lin(bake.sample_tiled(weave, np.stack([met[..., 0], met[..., 1]], -1) * 2.5, 0.4)[..., :3])
        lin[m_r] = (S(170, 136, 92) * (0.5 + 1.1 * img.luma(c)[..., None]))[m_r]
        lin = np.where(m_r[..., None], lin * (0.5 + 0.5 * ao)[..., None], lin)
        rough[m_r] = 0.92
    # ---- the gourd
    m_g = kind == KIND_GOURD
    glow = np.zeros_like(z)
    glow = np.maximum(glow, EMBER_GLOW * 0.85)
    if m_g.any():
        gc = img.to_lin(bake.sample_tiled(gourd, np.stack([met[..., 0], met[..., 1]], -1), 0.4)[..., :3])
        gc = gc * 0.4 + S(150, 106, 60) * (0.5 + 0.5 * img.luma(gc)[..., None] / max(float(img.luma(gc).mean()), 1e-3)) * 0.6
        wind = p_amt[..., None]
        gcw = gc * (1 - wind * 0.95) + paint * 1.9 * (wind * 0.95)  # (thin parchment, amber by day: a black window read as a hole)
        wr = np.clip(wear * 0.5, 0.0, 0.7)[..., None]
        gcw = gcw * (1 - wr) + S(206, 180, 132) * wr
        gcw = gcw * (1.0 - np.clip(cavity * 0.6, 0, 0.7))[..., None]
        lin = np.where(m_g[..., None], gcw, lin)
        rough[m_g] = 0.7 + 0.2 * p_amt[m_g]
        glow = np.where(m_g, p_glow, 0.0)
    # earth splash at the foot
    foot = np.clip(1.0 - np.maximum(z, 0.0) / 0.2, 0.0, 1.0) ** 1.5 * np.clip(0.55 + (w_h - 0.45) * 1.4, 0.0, 1.0) * (m_wood | m_st)
    foot = foot * np.where(pid == 5, 0.4, 1.0)
    lin = lin * (1 - foot[..., None] * 0.55) + S(66, 54, 42) * (foot[..., None] * 0.55)
    r_w = 0.9 + (w_h - 0.5) * 0.14 - keep * 0.1 - 0.22 * worn
    rough = np.where(m_wood, np.clip(r_w, 0.5, 1.0), rough)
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
    T.DENSITY = DENSITY
    T.PAGE = PAGE
    return T.weigh_density(low, part_names, margin)


def form():
    os.makedirs(OUT, exist_ok=True)
    only = ARGS.get("only", ",".join(ASSETS)).split(",")
    for a in only:
        lib.reset()
        hs = high_parts(a) if "high" in ARGS else low_parts(a)[0]
        print(a, "tris", sum(shapes.tri_count(o) for o in hs), "bounds", [tuple(round(c, 3) for c in b) for b in shapes.bounds(hs)])
        for tg, az, el in (("q", 30, 28), ("back", 200, 25)):
            rig.render_view(hs, os.path.join(OUT, f"{a}_{tg}{'_h' if 'high' in ARGS else ''}.png"), az=az, el=el, res=800, samples=16)


FAR_TRIS = {"plaza_post": 380, "fire_ring": 620, "carved_post": 300, "tools": 200, "ladder": 240, "planter_log": 220}
METAS = {}


def main():
    t0 = time.time()
    if "form" in ARGS:
        form()
        return
    os.makedirs(OUT, exist_ok=True)
    results = {"reports": {}}
    for a in ASSETS:
        lib.reset()
        pl = plan(a)
        parts_, _ = low_parts(a)
        rep = report.check(parts_, pl, out=os.path.join(OUT, f"{a}_report.json"))
        results["reports"][a] = {"pass": rep["pass"], "failed": rep["failed"], "tris": sum(shapes.tri_count(o) for o in parts_)}
    lib.reset()
    offsets = {a: 8.0 * k for k, a in enumerate(ASSETS)}
    lows, highs = [], []
    glows = {}
    for k, a in enumerate(ASSETS):
        parts_, glow = low_parts(a)
        glows[a] = glow
        for o in parts_:
            nm = o.get("part", o.name)
            PC.tag(o, k, kind_of(a, nm))
            me = o.data
            ca = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
            fill = np.ones(len(me.vertices) * 4, np.float32)
            hanging = nm.startswith(("ppg", "gsm"))
            fill[3::4] = 0.6 if hanging else 0.0
            ca.data.foreach_set("color", fill)
            PC.translate(o, offsets[a])
            o["asset"] = a
            lows.append(o)
        print(a, "low", sum(shapes.tri_count(o) for o in parts_), f"{time.time() - t0:.0f} s")
        hs = high_parts(a)
        for h in hs:
            if "paint" not in h.data.color_attributes:
                PC.set_paint(h, np.zeros((len(h.data.vertices), 3), np.float32), np.zeros(len(h.data.vertices), np.float32))
            PC.translate(h, offsets[a])
            highs.append(h)
    part_names = []
    for o in lows:
        part_names.append(o.get("part", o.name))
        at = o.data.attributes.new("part_id", "INT", "FACE")
        at.data.foreach_set("value", np.full(len(o.data.polygons), len(part_names) - 1, np.int32))
    low = shapes.join(lows, "page")
    shapes.triangulate(low)
    bm = bmesh.new()
    bm.from_mesh(low.data)
    la = bm.faces.layers.int.get("asset_id")
    kill = [f for f in bm.faces if max(v.co.z for v in f.verts) < -0.05 and f[la] != ASSETS.index("gourd_small")]
    print("hidden:", len(kill))
    bmesh.ops.delete(bm, geom=kill, context="FACES")
    bm.to_mesh(low.data)
    bm.free()
    low.data.update()
    shapes.smooth_shade(low, 56.0)
    lay = low.data.uv_layers.new(name="UVMap")
    low.data.uv_layers.active = lay
    lay.active_render = True
    print("uv shapes:", uv.unwrap(low, seams=False, margin=0.004 * 2048 / PAGE, pack=False))
    st = weigh_density(low, part_names, margin=0.004 * 2048 / PAGE)
    print("page uv:", st)
    results["uv"] = st
    print(f"low {shapes.tri_count(low)} tris, high {sum(shapes.tri_count(h) for h in highs)}; {time.time() - t0:.0f} s")
    highs = [shapes.join(highs, "all_high")]
    maps_dir = os.path.join(OUT, "maps")
    os.makedirs(maps_dir, exist_ok=True)
    sc = bpy.context.scene
    sc.world = sc.world or bpy.data.worlds.new("_w")
    sc.world.light_settings.distance = 0.7
    ext, ray = 0.025, 0.09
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
    low.data.materials.append(export.pbr_material(SLOT, alb, nor, orm))
    for h in highs:
        shapes.remove(h)
    for nm in ("met", "zp", "xy"):
        uv.drop_layer(low, nm)
    obs = {}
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
        obs[a] = ob
    shapes.remove(low)
    install = "no-install" not in ARGS
    glb_dir = os.path.join(OUT, "glb")
    os.makedirs(glb_dir, exist_ok=True)
    dst_dir = MODELS if install else glb_dir
    if install:
        for src, name, nrm in ((alb, SLOT + ".png", False), (nor, SLOT + "_n.png", True), (orm, SLOT + "_orm.png", False)):
            dst = os.path.join(TEX_OUT, name)
            shutil.copyfile(src, dst)
            export.texture_import_settings(dst, normal=nrm)
    if "sheets" in ARGS:
        for a, ob in obs.items():
            hid = [o for k_, o in obs.items() if k_ != a]
            for o in hid:
                o.hide_render = True
                o.hide_viewport = True
            for tg, az, el in (("q", 30, 26), ("back", 200, 26)):
                rig.render_view([ob], os.path.join(OUT, f"{a}_{tg}.png"), az=az, el=el, res=800)
            for o in hid:
                o.hide_render = False
                o.hide_viewport = False
    meta = {}
    for a, ob in obs.items():
        pieces = [ob]
        far = None
        if a in FAR_TRIS:
            far = export.make_far(ob, FAR_TRIS[a], "far_src")
        if a == "plaza_post":
            pieces += [plaza_cloth(), export.contact_card([(0.0, 0.0, 0.22)], spread=2.4)]
            info = {"radius": 0.45, "footprint": 0.35, "height": 3.2, "lanterns": [export.to_godot(glows[a])], "hook": export.to_godot((0.0, 0.0, 2.9))}
        elif a == "carved_post":
            pieces += [export.contact_card([(0.0, 0.0, 0.22)], spread=2.2)]
            info = {"footprint": 0.3, "height": 2.66, "radius": 0.35}
        elif a == "bench":
            pieces += [export.contact_card([(x_, 0.0, 0.17) for x_ in BENCH_LEG_X], spread=2.6)]
            info = {"radius": 1.2, "seats": [export.to_godot(Vector((x_, -0.35, 0.0))) for x_ in (-0.6, 0.0, 0.6)]}
        elif a == "stool":
            pieces += [export.contact_card([(0.0, 0.0, 0.2)], spread=1.8)]
            info = {"radius": 0.25}
        elif a == "gourd_small":
            info = {"radius": 0.1, "glow": export.to_godot(glows[a])}
        elif a == "planter_log":
            hp = pa_common.heap((-0.32, 0.0, 0.0), 0.14, 0.33, n_green=4, n_flower=4, seed=31, name="plc0", height=(0.2, 0.3), kinds=("white", "white", "gold"))
            hq = pa_common.heap((0.06, 0.02, 0.0), 0.13, 0.34, n_green=5, n_flower=3, seed=32, name="plc1", height=(0.22, 0.32), kinds=("white", "gold"))
            hr = pa_common.heap((0.38, -0.02, 0.0), 0.13, 0.33, n_green=4, n_flower=5, seed=33, name="plc2", height=(0.2, 0.3), kinds=("white", "white", "gold"))
            pieces += [shapes.join([hp, hq, hr], "plc"), export.contact_card([(-0.42, 0.0, 0.16), (0.44, 0.0, 0.17)], spread=2.4)]
            info = {"radius": 0.7, "footprint": 0.65}
        elif a == "chopping_block":
            pieces += [export.contact_card([(0.0, 0.0, 0.34)], spread=1.6)]
            info = {"radius": 0.9, "work": [export.to_godot(Vector((0, -0.8, 0)))]}
        elif a == "firewood":
            pieces += [export.contact_card([(0.0, 0.0, 0.34)], spread=2.0)]
            info = {"radius": 0.6}
        elif a == "ladder":
            pieces += [export.contact_card([(-0.25, 0.95, 0.05), (0.25, 0.95, 0.05)], spread=2.2)]
            info = {"radius": 0.5, "footprint": 0.4, "height": 2.7}
        elif a == "tools":
            pieces += [export.contact_card([(x_, y_, 0.04) for x_, y_, _z in T_FEET], spread=2.4)]
            info = {"radius": 0.7, "footprint": 0.5, "height": 1.6}
        elif a == "mats":
            info = {"radius": 0.95, "footprint": 0.9}
        else:
            pieces += [fire_ember(), export.contact_card([(0.0, 0.0, 1.1)], spread=1.35, dark=0.75, segments=24)]
            info = {"radius": 1.6, "light": export.to_godot(Vector((0, 0, 0.75))), "flame": export.to_godot(Vector((0, 0, 0.12)))}
        far_cc = []
        if far is not None:
            # (send-back: the far mesh keeps the contact ring, or from 80 m the props stood on the grass like cut-outs)
            for o_ in pieces:
                if o_.type == "MESH" and o_.data.materials and o_.data.materials[0] is not None and o_.data.materials[0].name.startswith("pa_contact"):
                    d_ = o_.copy()
                    d_.data = o_.data.copy()
                    bpy.context.scene.collection.objects.link(d_)
                    far_cc.append(d_)
        m = export.kit_piece(pieces, a, dst_dir)
        m.update(info)
        meta[a] = m
        if far is not None:
            meta[a + "_far"] = export.kit_piece([far] + far_cc, a + "_far", dst_dir)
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
