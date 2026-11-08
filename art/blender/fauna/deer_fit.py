"""The silhouette check, per deer, against the sheets at the proportions we want: the paint-overs (art/inbox/fauna_r_*), drawn on this deer's own under-drawing. 5-30 s a run.

    blender -b --factory-startup --python-exit-code 1 --python art/blender/fauna/deer_fit.py -- [--variant=doe|stag|fawn] [--voxel=0.008] [--out=build/fauna/fit]

Writes overlays (blue render, orange sheet) and fit_<variant>.json. Gates: side >= 0.9, front >= 0.85, direct and through rig.align_iou.
These sheets started from the model's outline, so a high IoU says the paint will land where it was painted and the painter kept the outline, not that the anatomy is right: that is judged by eye (the rollout's fauna doc).
The doe also gets the old side sheet as a reference (fauna_doe_side, which has longer legs and neck on purpose: it's no gate any more).
"""
import json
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
VOXEL = float(ARGS.get("voxel", "0.008"))
VARIANT = ARGS.get("variant", "doe")
GATES = {"side": 0.9, "front": 0.85}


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


def sheet_mask(path):
    a = img.load(path)[..., :3]
    m, _ = rig._concept_mask(a, 0.06)
    lab, _ = img.label(m)
    areas = np.bincount(lab.ravel())
    keep = np.zeros_like(m)
    for i, ar in enumerate(areas):
        if i and ar > 2000:
            keep |= lab == i
    return img.fill_holes(keep)


def overlay(render, target, iou, path, title):
    h, w = target.shape
    out = np.zeros((h, w, 3), np.float32)
    out[...] = 0.15
    out[target & ~render] = (1.0, 0.55, 0.1)
    out[render & ~target] = (0.2, 0.5, 1.0)
    out[render & target] = (0.8, 0.8, 0.8)
    img.text(out, 8, 8, f"{title} IOU {iou:.3f}", (1, 1, 0.5), 3)
    img.save(path, out)


def latest_sheet(view):
    png = None
    for tag in ("", "2", "3"):
        p = os.path.join(ROOT, f"art/inbox/fauna_r_{VARIANT}_{view}{tag}/{VARIANT}_{view}{tag}.png")
        if os.path.exists(p):
            png = p
    return png


def proportions():
    """The numbers the eye argues about, in metres, from the joints and the flesh."""
    J = R.J
    wither = float(S.TORSO_L.path[:, 1].max() + 0.0)
    return {"poll_height": round(float(J["poll"][1]), 3), "neck_length": round(float(np.linalg.norm(np.array(J["poll"]) - np.array(J["neck0"]))), 3),
            "fore_leg_elbow_to_toe": round(float(J["elbow"][1]), 3), "body_hip_to_shoulder": round(float(J["shoulder"][0] - J["hip"][0]), 3),
            "ear_length": S.EAR_LENGTH * S.HEAD_SCALE, "head_scale": S.HEAD_SCALE, "muzzle": S.MUZZLE_K, "torso_path_top": round(wither, 3)}


def run():
    S.set_variant(VARIANT)
    os.makedirs(OUT, exist_ok=True)
    t0 = time.time()
    grid = S.narrow_band(S.field, S.LO, S.HI, VOXEL)
    V, Q = S.mesh_grid(grid, S.LO, VOXEL)
    print(f"mesh {len(V)} verts, {len(Q)} quads, {time.time() - t0:.1f} s")
    tris = np.concatenate([Q[:, [0, 1, 2]], Q[:, [0, 2, 3]]])
    bones, wts = W.weights(V)
    pose = R.pose_concept()
    pose["hock_L"] = np.zeros(1)
    Vs = W.skin(V, bones, wts, R.solve(pose))
    res = {"variant": VARIANT, "voxel": VOXEL, "proportions": proportions()}
    for view in ("side", "front", "rear", "top"):
        png = latest_sheet(view)
        if png is None:
            res[view] = None
            continue
        cam = json.load(open(os.path.join(ROOT, f"art/jobs/fauna_r/{VARIANT}_{view}.json")))
        right, up = np.array(cam["right"]), np.array(cam["up"])
        P = Vs if view == "side" else V
        xy = np.stack([P @ right * cam["px_per_m"] + cam["cx"], cam["cy"] - P @ up * cam["px_per_m"]], 1)
        target = sheet_mask(png)
        h, w = target.shape
        rm = raster_mask(xy, tris, w, h)
        direct = float((rm & target).sum()) / max(float((rm | target).sum()), 1.0)
        aligned = rig.align_iou(rm, target, 512)[0]
        overlay(rm, target, direct, os.path.join(OUT, f"{VARIANT}_{view}.png"), f"{VARIANT} {view}")
        res[view] = {"direct": round(direct, 3), "aligned": round(float(aligned), 3), "sheet": os.path.basename(os.path.dirname(png))}
        if view in GATES:
            res[view]["gate"] = GATES[view]
            res[view]["pass"] = bool(max(direct, aligned) >= GATES[view])
    if VARIANT == "doe":
        old = sheet_mask(os.path.join(ROOT, "art/inbox/fauna_doe_side/doe_side.png"))
        xy = np.stack([Vs[:, 1] / R.K + R.PX0, R.PY0 - Vs[:, 2] / R.K], 1)
        res["old_side_sheet"] = round(float(rig.align_iou(raster_mask(xy, tris, old.shape[1], old.shape[0]), old, 512)[0]), 3)
    res["seconds"] = round(time.time() - t0, 1)
    print(json.dumps(res, indent=1))
    with open(os.path.join(OUT, f"fit_{VARIANT}.json"), "w", newline="\n") as f:
        json.dump(res, f, indent=1)


run()
