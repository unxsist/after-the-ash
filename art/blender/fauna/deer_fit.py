"""The silhouette loop: meshes the sculpt, swings it into the concept's stance with the real skin, and measures the IoU against each concept view. 5-30 s a run.

    blender -b --factory-startup --python-exit-code 1 --python art/blender/fauna/deer_fit.py -- [--voxel=0.012] [--out=build/fauna/fit]

Writes overlays (blue render, orange concept) and fit.json. Gates: side >= 0.9, front >= 0.85.
"""
import json
import math
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))
import numpy as np  # noqa: E402

import deer_rig as R  # noqa: E402
import deer_sculpt as S  # noqa: E402
import deer_skin as W  # noqa: E402
from lib import img, rig  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(ROOT, ARGS.get("out", "build/fauna/fit"))
VOXEL = float(ARGS.get("voxel", "0.012"))

SIDE = os.path.join(ROOT, "art/inbox/fauna_doe_side/doe_side.png")
TOP_REAR = os.path.join(ROOT, "art/inbox/fauna_doe_top_rear/doe_top_rear.png")
TURN = os.path.join(ROOT, "art/inbox/fauna_doe_turnaround/doe_turnaround.png")


def raster_mask(xy, tris, w, h):
    """Fills triangles (pixels, x right, y down) into a boolean mask, in numpy."""
    m = np.zeros((h, w), bool)
    a, b, c = xy[tris[:, 0]], xy[tris[:, 1]], xy[tris[:, 2]]
    x0 = np.clip(np.floor(np.minimum(np.minimum(a[:, 0], b[:, 0]), c[:, 0])).astype(int), 0, w - 1)
    x1 = np.clip(np.ceil(np.maximum(np.maximum(a[:, 0], b[:, 0]), c[:, 0])).astype(int), 0, w - 1)
    y0 = np.clip(np.floor(np.minimum(np.minimum(a[:, 1], b[:, 1]), c[:, 1])).astype(int), 0, h - 1)
    y1 = np.clip(np.ceil(np.maximum(np.maximum(a[:, 1], b[:, 1]), c[:, 1])).astype(int), 0, h - 1)
    for i in range(len(tris)):
        if x1[i] < x0[i] or y1[i] < y0[i]:
            continue
        xs = np.arange(x0[i], x1[i] + 1) + 0.5
        ys = np.arange(y0[i], y1[i] + 1) + 0.5
        gx, gy = np.meshgrid(xs, ys)
        ax, ay = a[i]
        bx, by = b[i]
        cx, cy = c[i]
        d0 = (bx - ax) * (gy - ay) - (by - ay) * (gx - ax)
        d1 = (cx - bx) * (gy - by) - (cy - by) * (gx - bx)
        d2 = (ax - cx) * (gy - cy) - (ay - cy) * (gx - cx)
        inside = ((d0 >= -0.01) & (d1 >= -0.01) & (d2 >= -0.01)) | ((d0 <= 0.01) & (d1 <= 0.01) & (d2 <= 0.01))
        m[y0[i]:y1[i] + 1, x0[i]:x1[i] + 1] |= inside
    return m


def concept_target(path, rect=None, index=None, human=True):
    views, person, rgb = rig.concept_views(path, human=human)
    if rect is None:
        rect = views[index]["rect"]
    return rig._crop_mask(rgb, rect), rect, rgb


def overlay(render, target, iou, path, title):
    h, w = target.shape
    out = np.zeros((h, w, 3), np.float32)
    out[...] = 0.15
    out[target & ~render] = (1.0, 0.55, 0.1)
    out[render & ~target] = (0.2, 0.5, 1.0)
    out[render & target] = (0.8, 0.8, 0.8)
    img.text(out, 8, 8, f"{title} IOU {iou:.3f}", (1, 1, 0.5), 3)
    img.save(path, out)


def side_mask(V, w=1536, h=1024):
    # (straight concept pixels, not the squeezed rows: the shorter legs must count against the IoU, as they should)
    xy = np.stack([V[:, 1] / R.K + R.PX0, R.PY0 - V[:, 2] / R.K], 1)
    return xy


def run():
    os.makedirs(OUT, exist_ok=True)
    t0 = time.time()
    grid = S.narrow_band(S.field, S.LO, S.HI, VOXEL)
    V, Q = S.mesh_grid(grid, S.LO, VOXEL)
    print(f"mesh {len(V)} verts, {len(Q)} quads, {time.time() - t0:.1f} s")
    tris = np.concatenate([Q[:, [0, 1, 2]], Q[:, [0, 2, 3]]])
    bones, wts = W.weights(V)
    Pose = R.solve(R.pose_concept())
    print("concept pose short:", Pose.short)
    Vp = W.skin(V, bones, wts, Pose)
    res = {}
    # side: in the concept's own pixels, so the overlay shows exactly where the mesh is off, no alignment at all; and through rig.align_iou for the gate
    a = img.load(SIDE)[..., :3]
    tmask, bg = rig._concept_mask(a, 0.06)
    lab, _ = img.label(tmask)
    areas = np.bincount(lab.ravel())
    areas[0] = 0
    tmask = img.fill_holes(lab == areas.argmax())
    rm = raster_mask(side_mask(Vp), tris, a.shape[1], a.shape[0])
    direct = (rm & tmask).sum() / max((rm | tmask).sum(), 1)
    iou, A, T, det = rig.align_iou(rm, tmask, 512)
    overlay(rm, tmask, direct, os.path.join(OUT, "side.png"), "SIDE DIRECT")
    res["side"] = {"direct": round(float(direct), 3), "aligned": round(iou, 3), **det}
    # How much of the pass rests on the fit-only poses: the same measure without the extra hock opening, and in the plain rest stance the game's standing clips start from
    def side_iou(pose):
        rm_ = raster_mask(side_mask(W.skin(V, bones, wts, R.solve(pose))), tris, a.shape[1], a.shape[0])
        return round(float(rig.align_iou(rm_, tmask, 512)[0]), 3)
    no_hock = R.pose_concept()
    no_hock["hock_L"] = np.zeros(1)
    res["side_no_hock_opening"] = side_iou(no_hock)
    # how much of the loss is the shortened legs: the same stance measured in the squeezed rows, so only the neck, ears and body's changes count
    xy_sq = np.stack([Vp[:, 1] / R.K + R.PX0, R.PY(Vp[:, 2])], 1)
    res["side_legs_discounted"] = round(float(rig.align_iou(raster_mask(xy_sq, tris, a.shape[1], a.shape[0]), tmask, 512)[0]), 3)
    res["side_rest_stance"] = side_iou(R.base_pose())
    # turnaround: front (rest square; the concept's legs are square there) and side (its own pixels)
    views, person, rgb = rig.concept_views(TURN)
    target, rect, _ = concept_target(TURN, index=0)
    sc = target.shape[0] / 1.69 * 1.0
    Vf = W.skin(V, bones, wts, R.solve(R.pose_front()))
    xy = np.stack([Vf[:, 0] * sc + target.shape[1] * 0.5, target.shape[0] - Vf[:, 2] * sc], 1)
    rm2 = raster_mask(xy, tris, target.shape[1] + 200, target.shape[0] + 40)
    iou, A, T, det = rig.align_iou(rm2, target, 512)
    overlay(A, T, iou, os.path.join(OUT, "front.png"), "FRONT")
    res["front"] = {"aligned": round(iou, 3), **det}
    Vr_ = W.skin(V, bones, wts, R.solve(R.base_pose()))
    xy_ = np.stack([Vr_[:, 0] * sc + target.shape[1] * 0.5, target.shape[0] - Vr_[:, 2] * sc], 1)
    res["front_rest_stance"] = round(float(rig.align_iou(raster_mask(xy_, tris, target.shape[1] + 200, target.shape[0] + 40), target, 512)[0]), 3)
    target, rect, _ = concept_target(TURN, index=1)
    sc = target.shape[1] / 1.84
    xy = np.stack([(V[:, 1] + 0.75) * sc, target.shape[0] - Vp[:, 2] * sc], 1)
    xy[:, 0] = (Vp[:, 1] + 0.75) * sc
    rm3 = raster_mask(xy, tris, target.shape[1] + 80, target.shape[0] + 80)
    iou, A, T, det = rig.align_iou(rm3, target, 512)
    overlay(A, T, iou, os.path.join(OUT, "side_turn.png"), "SIDE (TURNAROUND)")
    res["side_turnaround"] = {"aligned": round(iou, 3), **det}
    # top and rear
    views2, _, rgb2 = rig.concept_views(TOP_REAR, human=False)
    tv = [v for v in views2 if v["rect"][2] - v["rect"][0] > v["rect"][3] - v["rect"][1]][0]
    rv = [v for v in views2 if v is not tv][0]
    t2 = rig._crop_mask(rgb2, tv["rect"])
    sc = t2.shape[1] / 1.76
    xy = np.stack([(V[:, 1] + 0.66) * sc, t2.shape[0] * 0.5 - V[:, 0] * sc], 1)
    rm4 = raster_mask(xy, tris, t2.shape[1] + 40, t2.shape[0] + 40)
    iou, A, T, det = rig.align_iou(rm4, t2, 512)
    overlay(A, T, iou, os.path.join(OUT, "top.png"), "TOP")
    res["top"] = {"aligned": round(iou, 3), **det}
    t3 = rig._crop_mask(rgb2, rv["rect"])
    sc = t3.shape[0] / 1.69
    xy = np.stack([V[:, 0] * sc + t3.shape[1] * 0.5, t3.shape[0] - V[:, 2] * sc], 1)
    rm5 = raster_mask(xy, tris, t3.shape[1] + 100, t3.shape[0] + 40)
    iou, A, T, det = rig.align_iou(rm5, t3, 512)
    overlay(A, T, iou, os.path.join(OUT, "rear.png"), "REAR")
    res["rear"] = {"aligned": round(iou, 3), **det}
    res["voxel"] = VOXEL
    res["seconds"] = round(time.time() - t0, 1)
    print(json.dumps(res, indent=1))
    with open(os.path.join(OUT, "fit.json"), "w", newline="\n") as f:
        json.dump(res, f, indent=1)
    np.savez(os.path.join(OUT, "mesh.npz"), V=V, Q=Q)


run()
