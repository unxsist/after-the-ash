"""Projection painting: the concept's orthographic views, registered to the model by the silhouette fit, projected into the low poly's UVs and blended by how squarely each view sees each texel.

The report's re-registration recipe, with one change: the model was FITTED to these views instead of the views being repainted over a render, so there is nothing to warp but a few landmark bands
(the views disagree a little on where the hock is). Views: side (flanks; the legs through the real skin, in the concept's stance; the far legs' inner faces), top (the back), rear (the rump, the ear backs),
front (chest and face). What no view sees (the belly's midline) comes from the nearest view's edge, which is cream anyway. Light: the concepts are flat-lit; form shading in them is kept as painterly value.

    albedo, info = deer_paint.paint(V, N, corner_uv, tris, views, size)
"""
import numpy as np

import deer_rig as R
import deer_sculpt as S
import deer_skin as W
from lib import img, rig


def raster_uv(uv, tris, corner_attrs, size):
    """Interpolates per-corner attributes over UV space. uv (C, 2) per corner, tris (T, 3) corner indices, corner_attrs (C, k). Returns (mask (H, W), maps (H, W, k)), top row first."""
    h = w = size
    k = corner_attrs.shape[1]
    out = np.zeros((h, w, k), np.float32)
    mask = np.zeros((h, w), bool)
    xy = np.stack([uv[:, 0] * w - 0.5, (1.0 - uv[:, 1]) * h - 0.5], 1)
    a, b, c = xy[tris[:, 0]], xy[tris[:, 1]], xy[tris[:, 2]]
    x0 = np.floor(np.minimum(np.minimum(a[:, 0], b[:, 0]), c[:, 0]) - 1).astype(int).clip(0, w - 1)
    x1 = np.ceil(np.maximum(np.maximum(a[:, 0], b[:, 0]), c[:, 0]) + 1).astype(int).clip(0, w - 1)
    y0 = np.floor(np.minimum(np.minimum(a[:, 1], b[:, 1]), c[:, 1]) - 1).astype(int).clip(0, h - 1)
    y1 = np.ceil(np.maximum(np.maximum(a[:, 1], b[:, 1]), c[:, 1]) + 1).astype(int).clip(0, h - 1)
    area = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    # conservative: every triangle covers the texels within a pixel of it, however thin it is (a sliver that hit no texel centre showed the gutter's colour: dark specks on the coat)
    longest = np.maximum(np.maximum(np.linalg.norm(b - a, axis=1), np.linalg.norm(c - b, axis=1)), np.linalg.norm(a - c, axis=1))
    tol = np.minimum(1.5, 1.2 * longest / np.maximum(np.abs(area), 1e-6))
    A = corner_attrs[tris[:, 0]]
    B = corner_attrs[tris[:, 1]]
    C = corner_attrs[tris[:, 2]]
    for i in range(len(tris)):
        if abs(area[i]) < 1e-9:
            continue
        xs = np.arange(x0[i], x1[i] + 1, dtype=np.float32)
        ys = np.arange(y0[i], y1[i] + 1, dtype=np.float32)
        gx, gy = np.meshgrid(xs, ys)
        wa = ((b[i, 0] - gx) * (c[i, 1] - gy) - (b[i, 1] - gy) * (c[i, 0] - gx)) / area[i]
        wb = ((c[i, 0] - gx) * (a[i, 1] - gy) - (c[i, 1] - gy) * (a[i, 0] - gx)) / area[i]
        wc = 1.0 - wa - wb
        inside = (wa >= -tol[i]) & (wb >= -tol[i]) & (wc >= -tol[i])
        if not inside.any():
            continue
        yy = gy[inside].astype(int)
        xx = gx[inside].astype(int)
        # (clamped: a texel beside the triangle takes the triangle's nearest point, not an extrapolation, which ran off the concept into black specks at the chart edges)
        ca = np.clip(wa[inside], 0.0, 1.0)
        cb = np.clip(wb[inside], 0.0, 1.0)
        cc = np.clip(wc[inside], 0.0, 1.0)
        tot = np.maximum(ca + cb + cc, 1e-6)
        out[yy, xx] = (ca / tot)[:, None] * A[i] + (cb / tot)[:, None] * B[i] + (cc / tot)[:, None] * C[i]
        mask[yy, xx] = True
    return mask, out


def raster_depth(xy, depth, tris, w, h):
    """The nearest depth (largest value) per pixel of triangles; -inf where nothing is drawn."""
    d = np.full((h, w), -np.inf, np.float32)
    a, b, c = xy[tris[:, 0]], xy[tris[:, 1]], xy[tris[:, 2]]
    x0 = np.floor(np.minimum(np.minimum(a[:, 0], b[:, 0]), c[:, 0])).astype(int).clip(0, w - 1)
    x1 = np.ceil(np.maximum(np.maximum(a[:, 0], b[:, 0]), c[:, 0])).astype(int).clip(0, w - 1)
    y0 = np.floor(np.minimum(np.minimum(a[:, 1], b[:, 1]), c[:, 1])).astype(int).clip(0, h - 1)
    y1 = np.ceil(np.maximum(np.maximum(a[:, 1], b[:, 1]), c[:, 1])).astype(int).clip(0, h - 1)
    area = (b[:, 0] - a[:, 0]) * (c[:, 1] - a[:, 1]) - (b[:, 1] - a[:, 1]) * (c[:, 0] - a[:, 0])
    da, db, dc = depth[tris[:, 0]], depth[tris[:, 1]], depth[tris[:, 2]]
    for i in range(len(tris)):
        if abs(area[i]) < 1e-9 or x1[i] < x0[i] or y1[i] < y0[i]:
            continue
        xs = np.arange(x0[i], x1[i] + 1, dtype=np.float32) + 0.5
        ys = np.arange(y0[i], y1[i] + 1, dtype=np.float32) + 0.5
        gx, gy = np.meshgrid(xs, ys)
        wa = ((b[i, 0] - gx) * (c[i, 1] - gy) - (b[i, 1] - gy) * (c[i, 0] - gx)) / area[i]
        wb = ((c[i, 0] - gx) * (a[i, 1] - gy) - (c[i, 1] - gy) * (a[i, 0] - gx)) / area[i]
        wc = 1.0 - wa - wb
        z = wa * da[i] + wb * db[i] + wc * dc[i]
        inside = (wa >= -0.02) & (wb >= -0.02) & (wc >= -0.02)
        sub = d[y0[i]:y1[i] + 1, x0[i]:x1[i] + 1]
        sub[inside] = np.maximum(sub[inside], z[inside])
    return d


def bilinear(image, x, y):
    h, w = image.shape[:2]
    x = np.clip(x - 0.5, 0.0, w - 1.001)
    y = np.clip(y - 0.5, 0.0, h - 1.001)
    x0 = x.astype(np.int64)
    y0 = y.astype(np.int64)
    fx = (x - x0)[..., None]
    fy = (y - y0)[..., None]
    return (image[y0, x0] * (1 - fx) * (1 - fy) + image[y0, x0 + 1] * fx * (1 - fy) + image[y0 + 1, x0] * (1 - fx) * fy + image[y0 + 1, x0 + 1] * fx * fy)


def bled_image(path, rect=None, erode=2):
    """A concept image with its background replaced by the nearest painted colour, and the foreground mask (eroded a little: the antialiased edge is half grey)."""
    a = img.load(path)[..., :3]
    m, bg = rig._concept_mask(a, 0.06)
    lab, _ = img.label(m)
    # every big component counts (a sheet has several)
    areas = np.bincount(lab.ravel())
    keep = np.zeros_like(m)
    for i, ar in enumerate(areas):
        if i and ar > 2000:
            keep |= lab == i
    keep = img.fill_holes(keep)
    inner = img.erode(keep, erode)
    rgb = img.bleed(a, inner.astype(np.float32))
    return rgb, keep


def smooth01(a, b, x):
    u = np.clip((x - a) / (b - a), 0.0, 1.0)
    return u * u * (3.0 - 2.0 * u)


def calm_coat(rgb, region, target, white_from=None, sigma=3.5, edge=7.0):
    """Takes the big value bands out of a painted view where `region` (0..1) says, keeping the strokes: every channel's low frequencies set to the coat's median. The dark saddle ring round the rump patch and the
    bands across the croup are low frequencies. White and cream stay, their edge softened into the coat. white_from: rows above this aren't patch (the stag's sheet carries white up over the croup: a pale fleck)."""
    lin = img.to_lin(rgb)
    lum = lin @ np.array((0.3, 0.59, 0.11), np.float32)
    w = smooth01(0.42, 0.6, lin[..., 2] / np.maximum(lin[..., 0], 1e-4)) * smooth01(0.2, 0.32, lum)  # (white, not the cream fringe: kept, the fringe was a pale arc round the patch)
    if white_from is not None:
        w = w * smooth01(white_from, white_from + 25.0, np.arange(rgb.shape[0], dtype=np.float32))[:, None]
    coat = (1.0 - w) * region
    out = lin.copy()
    cw = img.blur((1.0 - w).astype(np.float32), sigma, wrap=False)
    soft = img.blur(w.astype(np.float32), edge, wrap=False)
    sw = np.maximum(img.blur(w.astype(np.float32), sigma * 0.5, wrap=False), 1e-3)
    for c in range(3):
        low = img.blur((lin[..., c] * (1.0 - w)).astype(np.float32), sigma, wrap=False) / np.maximum(cw, 1e-3)
        gain = np.clip(target[c] / np.maximum(low, 1e-4), 0.5, 2.6)
        white_low = img.blur((lin[..., c] * w).astype(np.float32), sigma * 0.5, wrap=False) / sw
        calm = lin[..., c] * gain
        mixed = calm * (1.0 - soft) + white_low * soft
        out[..., c] = lin[..., c] * (1.0 - region) + mixed * region
    # (a straight blend of white and orange is salmon pink; the concept goes through cream)
    k = (4.0 * soft * (1.0 - soft) * region)[..., None]
    out = out * (1.0 - k) + out * np.array((1.04, 0.97, 0.72), np.float32) * k
    return img.to_srgb(out)


def warp(v, pairs):
    """Piecewise-linear remap of model coordinates to a view's coordinates."""
    xs, ys = zip(*pairs)
    return np.interp(v, xs, ys)


class View:
    def __init__(self, name, rgb, x, y, depth, weight, dmap=None, mx=None):
        self.name = name
        self.rgb = rgb
        self.x = x  # per-texel image x
        self.y = y
        self.depth = depth  # per-texel depth (larger is nearer the camera)
        self.weight = weight
        self.dmap = dmap


def _lat_sign(V):
    return np.where(V[:, 0] >= 0, 1.0, -1.0)


# ------------------------------------------------------------------- where each concept lives
EARS = None  # set by paint()
TOP_K = 1.155 * R.K
REAR_K = 1.085 * R.K
FRONT_K = 1.69 / 960.0
# unsqueezed model z (R.Zu: the concepts have the long legs) -> the rear view's z, and the front view's (the views place the hock, the belly and the nose a little differently)
_ZC = lambda py: (R.PY0 - py) * R.K
REAR_Z = [(0.0, 0.0), (_ZC(690), 0.449), (_ZC(560), 0.693), (_ZC(335), 1.146), (1.45, 1.46), (1.69, 1.69)]
FRONT_Z = [(0.0, 0.0), (0.47, 0.4224), (0.741, 0.669), (1.209, 1.118), (1.40, 1.30), (1.455, 1.373), (1.507, 1.47), (1.564, 1.557), (1.69, 1.69)]
# model y -> the top view's x (tail tip, hips, shoulders, ears, eyes, nose)
TOP_Y = [(R.Y(314), 84.0), (R.Y(470), 217.0), (R.Y(868), 564.0), (R.Y(1118), 780.0), (R.Y(1186), 848.0), (R.Y(1312), 948.0)]


# The large head painting's place on the side view: doe_head_side.png x = 700 + HEAD_SCALE * (side x - 1186), y = 305 + HEAD_SCALE * (side y - 125). (Eye, nostril and mouth corner agree within a side pixel, no rotation.)
HEAD_SCALE = 6.2


# The stag's concept, warped into the doe's side view (the same skeleton carries both): thin-plate spline through these landmarks, (doe x, y, stag x, y). Nose, eye, brow, ear back, jaw corner, chin; mane and throat; neck base, chest;
# withers to tail tip along the top; rump, thigh; belly; each leg's hock or knee, fetlock, toe.
STAG_MARKS = [
    (1310, 155, 1168, 297), (1186, 125, 1070, 272), (1150, 90, 1040, 250), (1105, 105, 985, 280), (1150, 195, 1060, 345), (1265, 180, 1130, 322),
    (1050, 240, 960, 360), (1130, 250, 1080, 420), (975, 295, 905, 420), (1020, 470, 985, 590), (1000, 520, 960, 640),
    (880, 305, 800, 440), (680, 310, 640, 445), (500, 300, 530, 450), (420, 318, 470, 455), (385, 335, 420, 480), (318, 442, 408, 575),
    (345, 480, 425, 575), (365, 545, 445, 640), (405, 345, 492, 478), (372, 465, 462, 575), (412, 420, 518, 500), (555, 520, 610, 620), (700, 575, 720, 652), (860, 560, 860, 632), (868, 530, 870, 640),
    (510, 590, 520, 720), (380, 685, 450, 745), (445, 930, 495, 935), (515, 988, 555, 985),
    (305, 680, 400, 745), (282, 930, 385, 935), (340, 985, 432, 985),
    (905, 718, 893, 770), (928, 930, 905, 935), (990, 985, 948, 985),
    (845, 718, 825, 770), (815, 930, 815, 935), (872, 985, 860, 985)]


def tps_warp(rgb, marks, w, h, step=8):
    """rgb resampled so that marks' (x, y) show what's at their (u, v): a thin-plate spline, a little smoothed so a misplaced mark can't fold the image."""
    m = np.array(marks, np.float64)
    A, B = m[:, :2], m[:, 2:]
    def U(r2):
        return 0.5 * r2 * np.log(np.maximum(r2, 1e-9))
    d2 = ((A[:, None] - A[None]) ** 2).sum(2)
    n = len(A)
    Kk = U(d2) + np.eye(n) * 2e3
    Pp = np.concatenate([np.ones((n, 1)), A], 1)
    L = np.zeros((n + 3, n + 3))
    L[:n, :n] = Kk
    L[:n, n:] = Pp
    L[n:, :n] = Pp.T
    rhs = np.zeros((n + 3, 2))
    rhs[:n] = B
    sol = np.linalg.solve(L, rhs)
    gx, gy = np.meshgrid(np.arange(0, w + step, step, dtype=np.float64), np.arange(0, h + step, step, dtype=np.float64))
    G = np.stack([gx.ravel(), gy.ravel()], 1)
    Dd = ((G[:, None] - A[None]) ** 2).sum(2)
    uv = U(Dd) @ sol[:n] + np.concatenate([np.ones((len(G), 1)), G], 1) @ sol[n:]
    uv = uv.reshape(gx.shape + (2,))
    # up to full size
    fx, fy = np.meshgrid(np.arange(w, dtype=np.float64) / step, np.arange(h, dtype=np.float64) / step)
    x0, y0 = fx.astype(int), fy.astype(int)
    ax, ay = (fx - x0)[..., None], (fy - y0)[..., None]
    full = uv[y0, x0] * (1 - ax) * (1 - ay) + uv[y0, x0 + 1] * ax * (1 - ay) + uv[y0 + 1, x0] * (1 - ax) * ay + uv[y0 + 1, x0 + 1] * ax * ay
    return bilinear(rgb, full[..., 0], full[..., 1]).astype(np.float32)


def paint(V, N, corner_v, uv, tris, side_png, top_rear_png, front_png, ears_png, head_png, size=2048, log=print, pose=None, variant="doe", stag_turn=None, doe_side_png=None):
    """V, N (Nv, 3) low poly; corner_v (C,) the vertex of each UV corner; uv (C, 2); tris (T, 3) into corners. Returns (albedo (H, W, 3) sRGB, info, debug panels)."""
    global EARS
    EARS = ears_png
    info = {}
    # (the concepts are registered to the doe: the variants' flesh looks them up there)
    V_true = np.asarray(V)
    V = S.paint_coords(V_true)
    # The side view reads the skinned stance: mirrored onto one side, so both flanks wear the near flank; the legs' inner faces wear the far legs'.
    with S.doe_space():
        Pose = R.solve(pose or R.pose_concept())
        bones, wts = W.weights(V)
        Vp = W.skin(V, bones, wts, Pose)
        Vr = V.copy()
        Vr[:, 0] = np.abs(Vr[:, 0])
        b, w = W.weights(Vr)
        Vmr = W.skin(Vr, b, w, Pose)
        Vl = V.copy()
        Vl[:, 0] = -np.abs(Vl[:, 0])
        b, w = W.weights(Vl)
        Vml = W.skin(Vl, b, w, Pose)
    lat = N[:, 0] * _lat_sign(V)
    # (part masks: the legs below the barrel get the medial view; the hinds stay out of the front view)
    pt = S.parts(np.asarray(V_true, np.float32))
    leg = np.minimum(np.minimum(pt["fore.R"], pt["fore.L"]), np.minimum(pt["hind.R"], pt["hind.L"]))
    hind = np.minimum(pt["hind.R"], pt["hind.L"])
    is_leg = (leg < pt["torso"]) & (V[:, 2] < R.Z(560))
    is_hind = (hind < pt["torso"]) & (V[:, 2] < R.Z(430))
    # Ears: coordinates along and across, and which face (the concepts only show the open face; the back of the ear wears the neck's coat)
    ear_u = np.zeros(len(V))
    ear_w = np.zeros(len(V))
    ear_back = np.zeros(len(V))
    ear = np.minimum(pt["ear.R"], pt["ear.L"]) < np.minimum(pt["head"], pt["neck"]) - 0.002
    for side, part in ((1.0, V[:, 0] >= 0), (-1.0, V[:, 0] < 0)):
        root, a, n, w = S.ear_frame(side)
        sel = ear & part
        q = (V_true[sel] - root) / S.EAR_SCALE
        ear_u[sel] = q @ a
        ear_w[sel] = q @ w
        ear_back[sel] = np.clip(0.5 - (N[sel] @ n) * 3.0, 0.0, 1.0)
    tail = pt["tail"] < np.minimum(pt["torso"], np.minimum(pt["hind.R"], pt["hind.L"])) - 0.002
    tail_v = np.where(tail, np.clip(N @ np.array((0.0, 0.7, -0.7)), 0.0, 1.0), 0.0)
    tail_tris = tail[corner_v[tris]].all(1)
    antler = pt["antler"] < np.minimum(np.minimum(pt["head"], pt["neck"]), np.minimum(pt["ear.R"], pt["ear.L"])) - 0.004 if "antler" in pt else np.zeros(len(V), bool)
    attrs = np.concatenate([V, N, Vmr[:, 1:3], Vmr[:, 0:1], Vml[:, 1:3], Vml[:, 0:1], lat[:, None], is_leg[:, None].astype(np.float32), is_hind[:, None].astype(np.float32),
                            ear_u[:, None], ear_w[:, None], ear_back[:, None], tail_v[:, None], ear[:, None].astype(np.float32), tail[:, None].astype(np.float32), antler[:, None].astype(np.float32)], 1).astype(np.float32)
    mask, m = raster_uv(uv, tris, attrs[corner_v], size)
    P = m[..., 0:3]
    Nt = m[..., 3:6]
    Nt = Nt / np.maximum(np.linalg.norm(Nt, axis=-1, keepdims=True), 1e-6)
    t_mr = m[..., 6:9]
    t_ml = m[..., 9:12]
    t_lat = m[..., 12] / np.maximum(np.linalg.norm(m[..., 3:6], axis=-1), 1e-6)
    t_leg = m[..., 13]
    t_hind = m[..., 14]
    t_ear_u = m[..., 15]
    t_ear_w = m[..., 16]
    t_ear_back = m[..., 17]
    log(f"paint: {mask.mean() * 100:.0f}% of the texture covered")

    tris_v = corner_v[tris]
    side, side_keep = bled_image(side_png, erode=5 if variant == "stag" else 2)  # (the ruff's jagged edge keeps flecks of grey otherwise)
    if variant == "stag":
        side = tps_warp(side, STAG_MARKS, side.shape[1], side.shape[0])
    top_rear, tr_keep = bled_image(top_rear_png)
    front, front_keep = bled_image(front_png)
    H, Wd = side.shape[:2]
    side_doe = side
    rump_doe = None
    if variant == "stag":
        side_doe, _ = bled_image(doe_side_png)
        # his rump is the doe's shape, so it takes her painting, in his coat's colour: the warp left a pale fleck and hard strokes on the croup
        flank0 = np.median(img.to_lin(side[350:480, 560:800]).reshape(-1, 3), 0)
        rump_doe = calm_coat(side_doe, np.ones((H, Wd), np.float32), flank0)
    # the side view's rump, the same way
    # (one target for every view: the flank's own colour, so nothing steps where the rear view hands over to the side view)
    flank = np.median(img.to_lin(side[350:480, 560:800]).reshape(-1, 3), 0)
    Htr, Wtr = top_rear.shape[:2]
    top_rear = calm_coat(top_rear, smooth01(930.0, 980.0, np.arange(Wtr, dtype=np.float32))[None, :] * np.ones((Htr, 1), np.float32), flank)
    side = calm_coat(side, (1.0 - smooth01(430.0, 610.0, np.arange(Wd, dtype=np.float32)))[None, :] * np.ones((H, 1), np.float32), flank, white_from=372.0 if variant == "stag" else None)
    side_xy = np.stack([Vp[:, 1] / R.K + R.PX0, R.PY(Vp[:, 2])], 1)
    D_side = raster_depth(side_xy, Vp[:, 0], tris_v, Wd, H)
    views = []

    def samp(x, y, dmap, dep, bias):
        """Texel visibility: 1 where the texel is the nearest thing there."""
        d = bilinear(np.where(np.isfinite(dmap), dmap, -9.0)[..., None], x, y)[..., 0]
        return np.clip((dep - d + bias) / (bias * 0.5), 0.0, 1.0)

    # side, lateral
    x = t_mr[..., 0] / R.K + R.PX0
    y = R.PY(t_mr[..., 1])
    vis = samp(x, y, D_side, t_mr[..., 2], 0.03)
    w_side = np.maximum(t_lat, 0.0) ** 3 * (0.08 + 0.92 * vis) + 1e-5
    col_side = bilinear(side, x, y)
    if variant == "stag":
        # his skull is the doe's: the warp drags the dark antler base and ruff over it, a dark wedge on the forehead when he bends his neck
        k_skull = smooth01(1065.0, 1110.0, x)[..., None]
        col_side = col_side * (1.0 - k_skull) + bilinear(side_doe, x, y) * k_skull
        k_rump = (1.0 - smooth01(500.0, 620.0, x))[..., None]
        col_side = col_side * (1.0 - k_rump) + bilinear(rump_doe, x, y) * k_rump
    # the head's own painting, six times the side view's resolution, where the side view reads the head and the top of the neck
    head_rgb, head_keep = bled_image(head_png)
    hx = 700.0 + HEAD_SCALE * (x - 1186.0)
    hy = 305.0 + HEAD_SCALE * (y - 125.0)
    col_head = bilinear(head_rgb, hx, hy)
    hk = bilinear(img.erode(head_keep, 6).astype(np.float32)[..., None], hx, hy)[..., 0]
    region = np.clip((x - (1100.0 if variant == "stag" else 1090.0)) / 30.0, 0.0, 1.0) * np.clip((y - 60.0) / 10.0, 0.0, 1.0)  # (the stag's ruff is his own)
    # (not on top of the skull: squarely above, the side painting smears its brow line into pale stripes)
    w_head = np.maximum(t_lat, 0.0) ** 1.5 * (0.08 + 0.92 * vis) * region * hk * 16.0 * (1.0 - np.clip((Nt[..., 2] - 0.45) / 0.3, 0.0, 1.0))
    # side, medial: the far legs
    x = t_ml[..., 0] / R.K + R.PX0
    y = R.PY(t_ml[..., 1])
    vis = samp(x, y, D_side, t_ml[..., 2], 0.025)
    w_med = np.maximum(-t_lat, 0.0) ** 2 * t_leg * vis
    col_med = bilinear(side, x, y)
    # top
    Hk, Wk = top_rear.shape[:2]
    top_xy = np.stack([warp(V[:, 1], TOP_Y), 506.5 - V[:, 0] / TOP_K], 1)
    D_top = raster_depth(top_xy, V[:, 2], tris_v, Wk, Hk)
    x = warp(P[..., 1], TOP_Y)
    y = 506.5 - P[..., 0] / TOP_K
    # (not over the rump: the top view's patches land higher than the rear view's, and showed as white smears on the croup)
    w_top = np.maximum(Nt[..., 2], 0.0) ** 5 * samp(x, y, D_top, P[..., 2], 0.03) * np.clip((P[..., 1] - R.Y(470)) / 0.2, 0.0, 1.0) * (1.0 - np.clip((P[..., 1] - R.Y(1075)) / 0.03, 0.0, 1.0) * np.clip((np.abs(P[..., 0]) - 0.03) / 0.02, 0.0, 1.0))  # (nor the poll beside the midline: the top view's ears lie over it, pale blocks between the ears)
    col_top = bilinear(top_rear, x, y)
    # rear
    rear_xy = np.stack([1257.0 + V[:, 0] / REAR_K, 947.0 - warp(R.Zu(V[:, 2]), REAR_Z) / REAR_K], 1)
    # (the concept's rear view has the tail clamped down out of sight: ours must not throw its outline on the patch)
    D_rear = raster_depth(rear_xy, -V[:, 1], tris_v[~tail_tris], Wk, Hk)
    x = 1257.0 + P[..., 0] / REAR_K
    y = 947.0 - warp(R.Zu(P[..., 2]), REAR_Z) / REAR_K
    # The rump is the rear view's: a clean patch from one image, not two patches half agreeing. Not the tail's shadow in that view (bias: it stands a hand in front), and not the head and upper
    # neck: the concept has the ears turned and the eyes peeking out there.
    rump = np.clip((R.Y(430) - P[..., 1]) / 0.08, 0.0, 1.0)
    forward_part = np.clip((R.Y(1000) - P[..., 1]) / 0.1, 0.0, 1.0)
    w_rear = np.maximum(-Nt[..., 1], 0.0) ** (4.0 - 2.8 * rump) * samp(x, y, D_rear, -P[..., 1], 0.1) * (1.0 + 6.0 * rump) * forward_part * (1.0 - 0.7 * rump * np.clip(Nt[..., 2] * 1.4, 0.0, 1.0))
    col_rear = bilinear(top_rear, x, y)
    # front (the hinds aren't where the front view has them)
    Hf, Wf = front.shape[:2]
    front_xy = np.stack([767.0 - V[:, 0] / FRONT_K, 985.0 - warp(R.Zu(V[:, 2]), FRONT_Z) / FRONT_K], 1)
    D_front = raster_depth(front_xy, V[:, 1], tris_v, Wf, Hf)
    x = 767.0 - P[..., 0] / FRONT_K
    y = 985.0 - warp(R.Zu(P[..., 2]), FRONT_Z) / FRONT_K
    w_front = np.maximum(Nt[..., 1], 0.0) ** 4 * samp(x, y, D_front, P[..., 1], 0.03) * (1.0 - np.clip(t_hind, 0.0, 1.0)) * np.clip((P[..., 1] - R.Y(760)) / 0.12, 0.0, 1.0)  # (the front half only: the croup peeks over the back from the front, and caught whatever that view had there)
    col_front = bilinear(front, x, y)
    x_front, y_front = x, y
    if variant == "stag":
        # his chest and legs from his own front view (the doe's is cream where his ruff hangs); his face stays with the doe's better painting
        turn, _ = bled_image(stag_turn)
        col_stag = bilinear(turn, 182.0 - P[..., 0] / 0.002836, 888.0 - P[..., 2] / 0.002836)
        body = (1.0 - np.clip((P[..., 2] - R.Z(215)) / 0.03, 0.0, 1.0))[..., None]  # below the jaw
        col_front = col_stag * body + col_front * (1.0 - body)

    # Colour match: every view's overall tone to the side's, where both see the same coat
    def match(col, wgt, name):
        # (the coat only: cream and white land differently in each view, and pulled the gains to their limits)
        def coat(c):
            return (c[..., 0] > c[..., 2] * 1.7) & (c[..., 0] > 0.3)
        both = mask & (wgt > 0.15) & (w_side > 0.05) & coat(col) & coat(col_side)
        if both.sum() < 500:
            info[name + "_gain"] = None
            return col
        a = np.median(img.to_lin(col[both]), 0)
        b = np.median(img.to_lin(col_side[both]), 0)
        # (mostly a brightness match: per-channel limits pulled the hue, the top view's coat went pink)
        la, lb = float(a @ np.array((0.3, 0.59, 0.11))), float(b @ np.array((0.3, 0.59, 0.11)))
        g = (lb / max(la, 1e-4)) * ((b / np.maximum(a, 1e-4)) / (lb / max(la, 1e-4))) ** 0.3
        g = np.clip(g, 0.7, 1.35)
        info[name + "_gain"] = [round(float(v), 3) for v in g]
        return img.to_srgb(img.to_lin(col) * g)

    col_top = match(col_top, w_top, "top")
    col_rear = match(col_rear, w_rear, "rear")
    col_front = match(col_front, w_front, "front")
    if variant == "stag":
        # his face is the doe's painting and its own brightness: the gain above is for his chest, and bleached the forehead
        k_face = smooth01(R.Z(215), R.Z(215) + 0.03, P[..., 2])[..., None]
        col_front = col_front * (1.0 - k_face) + bilinear(front, x_front, y_front) * 0.95 * k_face
    col_head = match(col_head, w_head, "head")

    # The ears wear their own painting (fauna_doe_ears: the back on the left, the inside on the right, upright): along = how far up the ear, across = how far toward its rim, read off the painting's outline row by row.
    ear_rgb, ear_keep = bled_image(EARS)
    Eh, Ew = ear_rgb.shape[:2]
    rows = np.flatnonzero(ear_keep.any(1))
    e_top, e_bot = int(rows[0]), int(rows[-1])
    half = Ew // 2
    def outline(xs0, xs1):
        lo = np.zeros(Eh)
        hi = np.zeros(Eh)
        for r in range(Eh):
            cols = np.flatnonzero(ear_keep[r, xs0:xs1])
            if len(cols):
                lo[r], hi[r] = cols[0] + xs0, cols[-1] + xs0
            else:
                lo[r] = hi[r] = (xs0 + xs1) * 0.5
        return lo, hi
    lo_b, hi_b = outline(0, half)
    lo_f, hi_f = outline(half, Ew)
    e_mask = m[..., 19] > 0.5
    uu = np.clip(t_ear_u / S.EAR_LENGTH, 0.0, 1.0)
    prof = S.ear_profile(uu)
    wn = np.clip(t_ear_w / np.maximum(prof, 1e-3), -1.0, 1.0)
    ey = e_bot - (0.13 + 0.87 * uu) * (e_bot - e_top)  # (above the painting's pale root tuft: on the skull it was a pale collar)
    ry = np.clip(ey.astype(np.int64), 0, Eh - 1)
    # (the two faces mirror across the rim, so strokes meet at the edge)
    col_earb = bilinear(ear_rgb, 0.5 * (lo_b[ry] + hi_b[ry]) + wn * 0.5 * (hi_b[ry] - lo_b[ry]) * 0.97, ey)
    col_earf = bilinear(ear_rgb, 0.5 * (lo_f[ry] + hi_f[ry]) + wn * 0.5 * (hi_f[ry] - lo_f[ry]) * 0.97, ey)
    on_ear = e_mask * np.clip((t_ear_u - 0.012) / 0.04, 0.0, 1.0)  # (from a little way up: the painting's pale root tuft lay on the skull as stripes)
    w_earb = t_ear_back * on_ear * 60.0
    w_earf = (1.0 - t_ear_back) * on_ear * 60.0

    # The tail is the side view's, a clean chestnut blade; only the side view paints it
    t_tail = np.clip(m[..., 20], 0.0, 1.0)
    w_rear = w_rear * (1.0 - t_tail)
    w_top = w_top * (1.0 - t_tail)
    w_front = w_front * (1.0 - t_tail)
    w_side = w_side * (1.0 - t_tail) + t_tail * 2.0
    # the tail's underside: the white flag it shows when it's raised in flight
    tail_under = np.clip((m[..., 18] - 0.1) * 6.0, 0.0, 1.0)
    col_flag = np.broadcast_to(bilinear(top_rear, np.array([1225.0]), np.array([500.0]))[0], col_side.shape)
    w_flag = tail_under * 30.0

    if variant == "fawn":
        w_top = w_top * 0.15  # the spots are the side view's
    # antlers: read straight off his concept, in its own pixels
    t_antler = np.clip(m[..., 21], 0.0, 1.0)
    col_ant = col_side
    if variant == "stag":
        ax, ay = S.model_to_stag(P[..., 1], P[..., 2])
        # (well inside the painting: its tips are thin, and the grey around them was bleeding in)
        col_ant = bilinear(bled_image(side_png, erode=3)[0], ax, ay)
        # (no white-hot tips: bone, a warm tan, and the base's brown)
        col_ant = np.minimum(col_ant, np.array((0.74, 0.62, 0.46), np.float32))
    w_ant = t_antler * 400.0

    weights = np.stack([w_side, w_head, w_med, w_top, w_rear, w_front, w_earb, w_earf, w_flag, w_ant], -1)
    total = np.maximum(weights.sum(-1, keepdims=True), 1e-6)
    weights = weights / total
    cols = np.stack([col_side, col_head, col_med, col_top, col_rear, col_front, col_earb, col_earf, col_flag, col_ant], -2)
    lin = (img.to_lin(cols) * weights[..., None]).sum(-2)
    # Value groups, as the concept has them: the dark saddle a little darker, cream and white a little lighter (a coat's value range survives the game's light better with this push)
    lum = np.maximum(lin @ np.array((0.3, 0.59, 0.11), np.float32), 1e-4)
    lin = lin * np.clip((lum / 0.2) ** 0.33, 0.6, 1.45)[..., None]
    out = img.to_srgb(lin)
    # the gutter: colour pushed out of the islands so mips and seams stay clean
    out = img.bleed(out, mask.astype(np.float32))
    info["coverage"] = round(float(mask.mean()), 3)
    panels = {"mask": mask, "position": P, "normal": Nt}
    return np.clip(out, 0.0, 1.0), info, panels
