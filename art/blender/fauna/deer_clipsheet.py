"""Contact sheets of the deer's clips: the sculpt skinned exactly as the shader does, frame by frame, side on and from the game camera, on a ground line with the planted feet marked. Seconds.

    blender -b --factory-startup --python-exit-code 1 --python art/blender/fauna/deer_clipsheet.py -- [--clips=walk,flee,graze,idle,head_down,head_up] [--frames=12] [--out=build/fauna/clips.png]

Red dots: toes on the ground this frame. The ground moves back at the clip's speed: a tick mark every metre, and a planted toe should stay on its tick from frame to frame.
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))
import numpy as np  # noqa: E402

import deer_rig as R  # noqa: E402
import deer_sculpt as S  # noqa: E402
import deer_skin as W  # noqa: E402
from lib import img  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))


def shade(xy, depth, N, tris, w, h, canvas, light):
    """Z-buffered flat clay."""
    zb = np.full((h, w), -1e9, np.float32)
    a, b, c = xy[tris[:, 0]], xy[tris[:, 1]], xy[tris[:, 2]]
    x0 = np.floor(np.minimum(np.minimum(a[:, 0], b[:, 0]), c[:, 0])).astype(int).clip(0, w - 1)
    x1 = np.ceil(np.maximum(np.maximum(a[:, 0], b[:, 0]), c[:, 0])).astype(int).clip(0, w - 1)
    y0 = np.floor(np.minimum(np.minimum(a[:, 1], b[:, 1]), c[:, 1])).astype(int).clip(0, h - 1)
    y1 = np.ceil(np.maximum(np.maximum(a[:, 1], b[:, 1]), c[:, 1])).astype(int).clip(0, h - 1)
    area = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    tone = 0.3 + 0.62 * np.clip(N[tris].mean(1) @ light, 0.0, 1.0)
    da, db, dc = depth[tris[:, 0]], depth[tris[:, 1]], depth[tris[:, 2]]
    for i in range(len(tris)):
        if abs(area[i]) < 1e-6 or x1[i] < x0[i] or y1[i] < y0[i]:
            continue
        gx, gy = np.meshgrid(np.arange(x0[i], x1[i] + 1) + 0.5, np.arange(y0[i], y1[i] + 1) + 0.5)
        wa = ((b[i, 0] - gx) * (c[i, 1] - gy) - (b[i, 1] - gy) * (c[i, 0] - gx)) / area[i]
        wb = ((c[i, 0] - gx) * (a[i, 1] - gy) - (c[i, 1] - gy) * (a[i, 0] - gx)) / area[i]
        wc = 1.0 - wa - wb
        ins = (wa >= -0.01) & (wb >= -0.01) & (wc >= -0.01)
        if not ins.any():
            continue
        z = wa * da[i] + wb * db[i] + wc * dc[i]
        ys, xs = np.nonzero(ins)
        ys = ys + y0[i]
        xs = xs + x0[i]
        zz = z[ins]
        front = zz > zb[ys, xs]
        zb[ys[front], xs[front]] = zz[front]
        canvas[ys[front], xs[front]] = tone[i]


def normals(V, tris):
    n = np.zeros_like(V)
    fn = np.cross(V[tris[:, 1]] - V[tris[:, 0]], V[tris[:, 2]] - V[tris[:, 0]])
    for k in range(3):
        np.add.at(n, tris[:, k], fn)
    return n / np.maximum(np.linalg.norm(n, axis=1, keepdims=True), 1e-9)


def main():
    voxel = float(ARGS.get("voxel", "0.016"))
    grid = S.narrow_band(S.field, S.LO, S.HI, voxel, coarse=2)
    V, Q = S.mesh_grid(grid, S.LO, voxel)
    tris = np.concatenate([Q[:, [0, 1, 2]], Q[:, [0, 2, 3]]])
    bones, wts = W.weights(V)
    R.fit_graze(0.12)
    names = ARGS.get("clips", "walk,flee").split(",")
    fr = int(ARGS.get("frames", "10"))
    cw, ch = 300, 260
    sheet = np.full((ch * len(names) * 2 + 8, cw * fr, 3), 0.22, np.float32)
    pxm = 118.0
    for row, name in enumerate(names):
        c = R.CLIPS[name]
        gait = R.GAITS.get(name)
        for f in range(fr):
            t = c["duration"] * (f / max(fr - 1, 1) if c["once"] else f / fr)
            P = c["fn"](t)
            So = R.solve(P)
            Vp = W.skin(V, bones, wts, So)
            Np = normals(Vp, tris)
            # side on
            canvas = np.full((ch, cw), -1.0, np.float32)
            xy = np.stack([(Vp[:, 1] + 0.75) * pxm + 20, ch - 20 - Vp[:, 2] * pxm], 1)
            shade(xy, Vp[:, 0], Np, tris, cw, ch, canvas, np.array((0.55, 0.25, 0.8)))
            cell = np.where(canvas[..., None] >= 0, canvas[..., None] * np.array((1.0, 0.86, 0.72)), np.array((0.2, 0.22, 0.26)))
            cell[ch - 20:] = (0.13, 0.12, 0.1)
            # metre ticks running back with the ground, to check the planted toes against
            if gait:
                for m in range(-3, 40):
                    gx = (m * 0.5 - gait.speed * t) % 60.0
                    for off in (0.0,):
                        tx = int((m * 0.25 - (gait.speed * t) % 0.25 - 0.75 + 0.75) * pxm + 20)
                        if 0 <= tx < cw:
                            cell[ch - 20:ch - 14, tx] = (0.7, 0.7, 0.5)
            for foot, bone in R.FOOT_BONE.items():
                i = R.IDX[bone]
                toe = So.W[i] @ (R.TAILS[i] - R.HEADS[i]) + So.H[i]
                x = int((toe[1] + 0.75) * pxm + 20)
                y = int(ch - 20 - toe[2] * pxm)
                on = toe[2] < 0.002
                if 2 <= x < cw - 2 and 2 <= y < ch - 2 and on:
                    cell[y - 2:y + 3, x - 2:x + 3] = (1.0, 0.2, 0.15) if foot[1] == "R" else (0.2, 0.8, 1.0)
            img.text(cell, 4, 4, f"{name} {f}/{fr}", (1, 1, 0.6), 1)
            img.paste(sheet, cell, f * cw, row * 2 * ch)
            # from the game camera, 45 degrees down, three-quarter
            canvas = np.full((ch, cw), -1.0, np.float32)
            a = math.radians(50.0)
            el = math.radians(40.0)
            right = np.array((-math.cos(a), math.sin(a), 0.0))
            fwd = np.array((math.sin(a), math.cos(a), 0.0))
            up = np.array((fwd[0] * -math.sin(el), fwd[1] * -math.sin(el), math.cos(el)))
            view = np.array((fwd[0] * math.cos(el), fwd[1] * math.cos(el), math.sin(el)))
            cx = Vp - np.array((0.0, 0.2, 0.6))
            xy = np.stack([(cx @ right) * pxm * 0.95 + cw * 0.5, ch * 0.5 - (cx @ up) * pxm * 0.95], 1)
            shade(xy, cx @ view, Np, tris, cw, ch, canvas, np.array((0.55, 0.25, 0.8)))
            cell = np.where(canvas[..., None] >= 0, canvas[..., None] * np.array((1.0, 0.86, 0.72)), np.array((0.24, 0.3, 0.2)))
            img.paste(sheet, cell, f * cw, row * 2 * ch + ch)
    out = os.path.join(ROOT, ARGS.get("out", "build/fauna/clips.png"))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    img.save(out, sheet)
    print("clips:", out, sheet.shape)


main()
