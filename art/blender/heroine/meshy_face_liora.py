"""Where Liora's eyes are on her Meshy texture, so her shader can blink them.

Meshy paints the eyes into the colour map. The head is rasterised from the front (orthographic, a z-buffer on her own
triangles), each pixel keeping the texture coordinate it shows, so every pixel of the face maps to its texel. The pupils
are the dark blobs each side of the nose with eye white beside them; the eye opening is as wide as its white reaches along
the pupil's row and a little taller than the iris. Each front pixel inside an eye (padded) is then written where it lands
on the texture: a control map (liora_face.png, covering only `rect` of the texture, at the texture's own resolution):
R, G = where in the eye (across and up, -1.5..1.5, as (q + 1.5) / 3), B = inside a feature, A = 0.25 her right eye,
0.5 her left. The lid's colour is the skin just above the eye. A debug image goes to build/liora/face_found.png.
"""
import os

import numpy as np

RES = 1400         # front view pixels across the face box
BOX = 0.20         # metres across (the face from brow to chin, ear to ear)
HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
TEX = os.path.join(ROOT, "game", "assets", "textures", "heroine")
DBG = os.path.join(ROOT, "build", "liora")


def front_view(X, T, UV, centre, size, res):
    """Rasterises the triangles facing +Y in a box round centre (x, z): per pixel the UV and the 3D point it shows
    (nearest to a camera in front, at +Y). Row 0 is the top."""
    uvimg = np.full((res, res, 2), -1.0)
    pos = np.zeros((res, res, 3))
    depth = np.full((res, res), -9.0)
    k = res / size
    px = (X[:, 0] - centre[0]) * -k + res / 2      # her right (+X) on the image's left, as seen from the front
    py = (centre[2] - X[:, 2]) * k + res / 2
    inbox = (np.abs(px - res / 2) < res * 0.6) & (np.abs(py - res / 2) < res * 0.6)
    tri = T[inbox[T].all(1)]
    for t in tri:
        a, b, c = t
        xs, ys = px[t], py[t]
        x0, x1 = int(max(np.floor(xs.min()), 0)), int(min(np.ceil(xs.max()), res - 1))
        y0, y1 = int(max(np.floor(ys.min()), 0)), int(min(np.ceil(ys.max()), res - 1))
        if x1 < x0 or y1 < y0:
            continue
        d = (ys[1] - ys[2]) * (xs[0] - xs[2]) + (xs[2] - xs[1]) * (ys[0] - ys[2])
        if abs(d) < 1e-9:
            continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        w1 = ((ys[1] - ys[2]) * (gx - xs[2]) + (xs[2] - xs[1]) * (gy - ys[2])) / d
        w2 = ((ys[2] - ys[0]) * (gx - xs[2]) + (xs[0] - xs[2]) * (gy - ys[2])) / d
        w3 = 1 - w1 - w2
        ins = (w1 >= -1e-4) & (w2 >= -1e-4) & (w3 >= -1e-4)
        if not ins.any():
            continue
        P = w1[..., None] * X[a] + w2[..., None] * X[b] + w3[..., None] * X[c]
        dep = P[..., 1]
        sub_d = depth[y0:y1 + 1, x0:x1 + 1]
        win = ins & (dep > sub_d)
        if not win.any():
            continue
        U = w1[..., None] * UV[a] + w2[..., None] * UV[b] + w3[..., None] * UV[c]
        sub_d[win] = dep[win]
        uvimg[y0:y1 + 1, x0:x1 + 1][win] = U[win]
        pos[y0:y1 + 1, x0:x1 + 1][win] = P[win]
    return uvimg, pos, depth > -9.0


def sample(tex, uv):
    h, w = tex.shape[:2]
    x = np.clip((uv[..., 0] * w).astype(int), 0, w - 1)
    y = np.clip((uv[..., 1] * h).astype(int), 0, h - 1)
    return tex[y, x]


def components(mask, min_size=8):
    from scipy import ndimage
    lab, n = ndimage.label(mask)
    out = []
    for i in range(1, n + 1):
        ys, xs = np.nonzero(lab == i)
        if len(xs) >= min_size:
            out.append(np.stack([ys, xs], 1))
    return out


def find(X, T, UV, base, F, canon):
    """base: the padded colour map (rows bottom-up, Blender's order). Returns {eye: [x, y, z] (between the eyes),
    face_rect: [u0, v0, du, dv] (glTF/Godot UV: v down), lid: rgb, eyes_found}."""
    from PIL import Image
    head = np.array([0.0, 0.0, float(F.eye_guess_z)])
    centre = np.array([0.0, 0.0, head[2] - 0.01])
    uvimg, pos, on = front_view(X, T, UV, centre, BOX, RES)
    rgb = np.zeros((RES, RES, 3))
    rgb[on] = sample(base, uvimg[on])
    mx, mn = rgb.max(-1), rgb.min(-1)
    sat = np.where(mx > 1e-4, (mx - mn) / np.maximum(mx, 1e-4), 0.0)
    val = mx
    k = RES / BOX
    rows = np.arange(RES)[:, None].repeat(RES, 1)
    cols = np.arange(RES)[None, :].repeat(RES, 0)
    zz = centre[2] + (RES / 2 - (rows + 0.5)) / k
    xx = -((cols + 0.5) - RES / 2) / k
    whiteish = on & (val > 0.55) & (sat < 0.28)
    band = on & (np.abs(zz - F.eye_guess_z) < 0.03)
    eyes = {}
    pupils = {}
    for side in (1, -1):
        half = band & (xx * side > 0.012) & (xx * side < 0.06)
        best, best_score = None, 0
        for dark_max in (0.12, 0.18, 0.24):
            for blob in components(half & (val < dark_max), 12):
                ys, xs = blob.T
                cy, cx = ys.mean(), xs.mean()
                r = max(np.ptp(xs), np.ptp(ys), 4) / 2
                rowband = np.abs(rows - cy) < max(r * 0.5, 2)
                left = rowband & (cols > cx - 4 * r) & (cols < cx - 0.8 * r) & whiteish
                right = rowband & (cols < cx + 4 * r) & (cols > cx + 0.8 * r) & whiteish
                score = int(min(left.sum(), right.sum()))
                if score > best_score and r < 0.012 * k:
                    best, best_score = blob, score
            if best is not None and best_score >= 6:
                break
        if best is None:
            print("  face: no pupil found on side %+d" % side)
            continue
        pupils[side] = best
    lid_cols = []
    from scipy import ndimage
    # hair strands in front of the face: much nearer the camera than the smoothed face around them
    dep = np.where(on, pos[..., 1], np.nan)
    smooth = ndimage.median_filter(np.nan_to_num(dep, nan=-1.0), size=41)
    face = on & (np.abs(dep - smooth) < 0.005)
    pz = np.mean([zz[int(b[:, 0].mean()), 0] for b in pupils.values()]) if pupils else F.eye_guess_z
    px_ = np.mean([abs(xx[0, int(b[:, 1].mean())]) for b in pupils.values()]) if pupils else 0.032
    skin = np.median(rgb[face & (np.abs(zz - (pz - 0.024)) < 0.004) & (np.abs(np.abs(xx) - px_) < 0.008)], 0)
    print("  face: skin under the eyes %s" % np.round(skin, 3))
    for side, blob in pupils.items():
        ys, xs = blob.T
        pcx, pcy = xs.mean(), ys.mean()
        # the opening: everything round the pupil that isn't skin (the whites, the iris, the lash line), joined to it
        win = (np.abs(cols - pcx) < 0.017 * k) & (np.abs(rows - pcy) < 0.010 * k)
        lum = rgb @ np.array([0.3, 0.59, 0.11])
        lum_s = float(skin @ np.array([0.3, 0.59, 0.11]))
        diff = np.abs(lum - lum_s) / max(lum_s, 0.05) + np.linalg.norm(rgb - skin, axis=-1) / max(lum_s, 0.05) * 0.5
        notskin = face & win & (((sat < 0.3) & (lum > 0.38)) | (lum < 0.62 * lum_s))
        notskin = ndimage.binary_closing(notskin, iterations=2)
        lab, _ = ndimage.label(notskin)
        l0 = lab[int(round(pcy)), int(round(pcx))]
        if l0 == 0:
            near = np.argwhere(lab > 0)
            l0 = lab[tuple(near[np.argmin(np.hypot(near[:, 0] - pcy, near[:, 1] - pcx))])] if len(near) else 0
        reg = lab == l0
        ry, rx = np.nonzero(reg)
        x0, x1 = np.percentile(rx, 1), np.percentile(rx, 99)
        y0, y1 = np.percentile(ry, 3), np.percentile(ry, 97)
        mid, cy = (x0 + x1) / 2, (y0 + y1) / 2
        w, h = (x1 - x0) * 1.04, (y1 - y0) * 1.0
        eyes[side] = (mid, cy, w / 2, h / 2)
        above = face & (rows > y0 - 0.45 * h) & (rows < y0 - 0.1 * h) & (np.abs(cols - mid) < w * 0.3)
        if above.sum() > 10:
            lid_cols.append(np.median(rgb[above], 0))
        print("  face: eye %+d at x %.4f z %.4f, %.1f x %.1f mm" % (side, xx[0, int(mid)], zz[int(cy), 0], w / k * 1000, h / k * 1000))
    on = face
    out = {"eyes_found": len(eyes)}
    if len(eyes) == 2:
        P = [pos[int(e[1]), int(e[0])] for e in eyes.values()]
        out["eye"] = [0.0, float(np.mean([p[1] for p in P])), float(np.mean([p[2] for p in P]))]
    else:
        out["eye"] = [0.0, 0.07, float(F.eye_guess_z)]
    lid = np.median(lid_cols, 0) if lid_cols else np.array([0.55, 0.36, 0.26])
    out["lid"] = [float(c) for c in lid]
    # the control map at the texture's resolution (the eyes are spread over several of Meshy's islands): R, G = q,
    # B = inside, A = which eye
    th, tw = base.shape[:2]
    acc = np.zeros((th, tw, 4))
    cnt = np.zeros((th, tw))
    for side, (cx, cy, ax, ay) in eyes.items():
        qx = (cols + 0.5 - cx) / ax
        qy = -(rows + 0.5 - cy) / ay
        inside = on & (np.abs(qx) < 1.5) & (np.abs(qy) < 1.5)
        uv = uvimg[inside]
        tx = np.clip((uv[:, 0] * tw).astype(int), 0, tw - 1)
        ty = np.clip((uv[:, 1] * th).astype(int), 0, th - 1)
        vals = np.stack([(qx[inside] + 1.5) / 3, (qy[inside] + 1.5) / 3, np.ones(inside.sum()),
                         np.full(inside.sum(), 0.25 if side > 0 else 0.5)], -1)
        np.add.at(acc, (ty, tx), vals)
        np.add.at(cnt, (ty, tx), 1)
    got = cnt > 0
    fmap = np.zeros((th, tw, 4))
    fmap[got] = acc[got] / cnt[got][:, None]
    for _ in range(3):
        nb = np.zeros_like(fmap)
        nc = np.zeros((th, tw))
        for dy, dx in ((-1, 0), (1, 0), (0, -1), (0, 1)):
            nb += np.roll(np.roll(fmap, dy, 0), dx, 1) * np.roll(np.roll(got, dy, 0), dx, 1)[..., None]
            nc += np.roll(np.roll(got, dy, 0), dx, 1)
        fill = ~got & (nc >= 2)
        fmap[fill] = nb[fill] / nc[fill][:, None]
        got |= fill
    img = np.clip(np.round(fmap[::-1] * 255), 0, 255).astype(np.uint8)
    os.makedirs(TEX, exist_ok=True)
    Image.fromarray(img, "RGBA").save(os.path.join(TEX, "liora_face.png"), optimize=True)
    print("  face: control map, %d texels in the eyes" % int(got.sum()))
    # debug: what was found
    dbg = (np.clip(rgb, 0, 1) * 255).astype(np.uint8).copy()
    for side, (cx, cy, ax, ay) in eyes.items():
        x0_, x1_, y0_, y1_ = int(cx - ax), int(cx + ax), int(cy - ay), int(cy + ay)
        dbg[max(0, y0_):y1_ + 1, [max(0, x0_), min(RES - 1, x1_)]] = (0, 255, 0)
        dbg[[max(0, y0_), min(RES - 1, y1_)], max(0, x0_):x1_ + 1] = (0, 255, 0)
    os.makedirs(DBG, exist_ok=True)
    Image.fromarray(dbg).save(os.path.join(DBG, "face_found.png"))
    return out
