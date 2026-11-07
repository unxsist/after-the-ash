"""Hair cards over Liora's Meshy hair (2026-11-07 polish). Meshy made her hair from ribbon strips that read as glossy
paper bands up close; the strips stay as a dark, matte under-layer and these alpha cards lie over them, textured from
the lock atlas (art/tools/liora_hair_tex.py -> liora_hair_cards.png: eight locks, root at the top).

  1. The hair's outer envelope: every hair texel's triangle (the mask's A, not the braids) is sampled, and round the
     skull's centre each direction keeps the far end of the hair (a high percentile of the radius), smoothed over the
     sphere. Directions with too little hair are bare (the face, the neck).
  2. A hairstyle field like the concept's: from the centre part out over the crown, then down the sides and the back
     (the part's pull fades toward the back of the head, where everything falls).
  3. Evenly spaced streamlines of that field on the envelope, in three layers: dense locks close over the strips,
     wavy and curling locks a little above them, and sparse wisps on top for a soft edge.
  4. Each streamline becomes a strip of quads in the envelope's tangent plane (the side vector across the strand),
     the lock's root at its upper end, narrowed (and faded in the shader) so the part shows no cut edges. Every card vertex takes the bone weights of the nearest hair vertex, averaged
     along the card so it bends as one piece (head, chest or braid).

`cards(...)` returns positions, normals, UVs, colours (R sway, G occlusion, B tone, A layer), triangles and the source
vertex for the weights; meshy_liora.py makes the object "liora_hair" (material "liora_hair").
"""
import math

import numpy as np
from scipy import ndimage
from scipy.spatial import cKDTree

# (atlas columns, separation of the streamlines, card width, height above the envelope, segment length) per layer
LAYERS = (
    dict(name="dense", cols=(0, 1, 2), sep=0.015, width=0.030, lift=0.002, seg=0.010, jitter=0.0, tilt=0.0),
    dict(name="wavy", cols=(3, 4, 5), sep=0.024, width=0.021, lift=0.0055, seg=0.010, jitter=0.25, tilt=0.15),
    dict(name="wisp", cols=(6, 7), sep=0.040, width=0.026, lift=0.009, seg=0.012, jitter=0.4, tilt=0.45),
)
# rows of the atlas where each lock's tips end (liora_hair_tex.py prints them), of 1024
TIP_ROW = (998, 1001, 996, 990, 977, 981, 957, 933)
D_THETA = math.radians(2.5)
D_PHI = math.radians(2.5)
PHI0 = math.radians(-80.0)
MAX_LEN = 0.40
MIN_LEN = 0.05
Z_MIN = 1.30


def log(*a):
    print(*a, flush=True)


class Envelope:
    """The hair's outer surface as a radius per direction round `c` (theta: 0 = front +Y, 90 = her right +X;
    phi: elevation)."""

    def __init__(self, P, c, skin=None):
        self.c = c
        q = P - c
        r = np.linalg.norm(q, axis=1)
        th = np.arctan2(q[:, 0], q[:, 1]) % (2 * math.pi)
        ph = np.arcsin(np.clip(q[:, 2] / r, -1, 1))
        self.nt = int(round(2 * math.pi / D_THETA))
        self.np_ = int(round((math.pi / 2 - PHI0) / D_PHI)) + 1
        it = (th / D_THETA).astype(int) % self.nt
        ip = np.clip(((ph - PHI0) / D_PHI).astype(int), 0, self.np_ - 1)
        R = np.zeros((self.np_, self.nt))
        N = np.zeros((self.np_, self.nt))
        key = ip * self.nt + it
        order = np.argsort(key)
        ks, starts = np.unique(key[order], return_index=True)
        ends = np.append(starts[1:], len(order))
        for k, a, b in zip(ks, starts, ends):
            rr = r[order[a:b]]
            R.flat[k] = np.percentile(rr, 96) + 0.003
            N.flat[k] = len(rr)
        # smooth over the sphere (normalised convolution; theta wraps; the rows near the pole widen in theta)
        has = (N >= 3).astype(float)
        # (the outermost strips stand out of the smoothed surface where the hair is lumpy: take each direction's
        # neighbourhood's far end first, so the cards lie over them)
        R = np.maximum(R, ndimage.grey_dilation(R * has, size=(3, 3), mode=("nearest", "wrap")) - 0.006) * has
        num = ndimage.gaussian_filter(R * has, (1.2, 1.6), mode=("nearest", "wrap"))
        den = ndimage.gaussian_filter(has, (1.2, 1.6), mode=("nearest", "wrap"))
        good = den > 0.08
        R = np.where(good, num / np.maximum(den, 1e-6), 0.0)
        # (directions without hair take the nearest hair's radius, so the surface stays whole)
        _, (iy, ix) = ndimage.distance_transform_edt(~good, return_indices=True)
        self.R = R[iy, ix]
        top = self.np_ - 6
        self.R[top:] = self.R[top:].mean(1, keepdims=True) * 0.6 + self.R[top:] * 0.4
        dens = ndimage.gaussian_filter(np.minimum(N, 6.0) / 6.0, (1.0, 1.3), mode=("nearest", "wrap"))
        self.on = ndimage.binary_opening(dens > 0.33, iterations=1)
        self.on = ndimage.binary_closing(self.on, iterations=2, border_value=0)
        self.on = np.concatenate([self.on[:, -3:], self.on, self.on[:, :3]], 1)
        self.on = ndimage.binary_closing(self.on, iterations=2)[:, 3:-3]
        self.on[-4:] = True  # the crown
        if skin is not None and len(skin):
            # no hair where her skin is the outer surface (the face, the forehead below the hairline, the ears)
            qs = skin - c
            rs = np.linalg.norm(qs, axis=1)
            ts = (np.arctan2(qs[:, 0], qs[:, 1]) % (2 * math.pi) / D_THETA).astype(int) % self.nt
            ps = np.clip(((np.arcsin(np.clip(qs[:, 2] / rs, -1, 1)) - PHI0) / D_PHI).astype(int), 0, self.np_ - 1)
            out = rs > self.R[ps, ts] - 0.012
            bare = np.zeros_like(self.on)
            np.add.at(bare, (ps[out], ts[out]), True)
            bare = ndimage.binary_closing(bare, iterations=1)
            bare = ndimage.binary_dilation(bare, iterations=1)
            self.bare = bare
            self.on &= ~bare
            log("  hair envelope: %d directions bare (skin outside the hair)" % bare.sum())
        log("  hair envelope: %d x %d directions, %.0f%% with hair, radius %.3f..%.3f m" % (
            self.np_, self.nt, 100 * self.on.mean(), self.R[self.on].min(), self.R[self.on].max()))

    def _idx(self, u):
        th = math.atan2(u[0], u[1]) % (2 * math.pi)
        ph = math.asin(max(-1.0, min(1.0, u[2])))
        return th / D_THETA - 0.5, (ph - PHI0) / D_PHI - 0.5

    def radius(self, u):
        x, y = self._idx(u)
        y = min(max(y, 0.0), self.np_ - 1.001)
        x0, y0 = int(math.floor(x)), int(math.floor(y))
        fx, fy = x - x0, y - y0
        a = self.R[y0, x0 % self.nt] * (1 - fx) + self.R[y0, (x0 + 1) % self.nt] * fx
        b = self.R[y0 + 1, x0 % self.nt] * (1 - fx) + self.R[y0 + 1, (x0 + 1) % self.nt] * fx
        return a * (1 - fy) + b * fy

    def inside(self, u):
        x, y = self._idx(u)
        if y < 0:
            return False
        return bool(self.on[min(int(round(y)), self.np_ - 1), int(round(x)) % self.nt])

    def project(self, p):
        u = p - self.c
        u = u / np.linalg.norm(u)
        return self.c + u * self.radius(u)

    def normal(self, p):
        u = p - self.c
        u = u / np.linalg.norm(u)
        e1 = np.cross(u, (0.0, 0.0, 1.0))
        if np.linalg.norm(e1) < 1e-3:
            e1 = np.array([1.0, 0.0, 0.0])
        e1 /= np.linalg.norm(e1)
        e2 = np.cross(u, e1)
        d = 0.03
        pts = [self.project(self.c + (u + e * s * d)) for e, s in ((e1, 1), (e1, -1), (e2, 1), (e2, -1))]
        n = np.cross(pts[0] - pts[1], pts[2] - pts[3])
        n /= max(np.linalg.norm(n), 1e-9)
        return n if np.dot(n, u) > 0 else -n


def field(p, n, c, jitter, rng_phase):
    """The hairstyle: away from the centre part over the top and front, falling everywhere (projected on the surface)."""
    q = p - c
    qn = q / np.linalg.norm(q)
    front = 1.0 - smoothstep(-0.55, -0.05, -qn[1])  # 1 in front and on top, 0 at the back
    side = np.array([math.copysign(1.0, q[0]), 0.0, 0.0])
    # (over the top the part pulls sideways; on the sides and back everything falls, a little backward)
    g = side * (0.25 + 1.4 * front) * smoothstep(-0.2, 0.5, qn[2]) + np.array([0.0, -0.18, -1.0])
    # round the face (the concept: parted in the middle and swept back past the temples, the forehead clear)
    face = smoothstep(0.3, 0.75, qn[1]) * smoothstep(-0.45, 0.0, qn[2]) * (1.0 - smoothstep(0.6, 0.9, qn[2]))
    g = g + (side * 1.6 + np.array([0.0, -1.0, 0.6])) * face
    if jitter:
        a = jitter * math.sin(rng_phase + q[2] * 40.0 + q[0] * 25.0)
        g = g + np.cross(n, g) * a
    t = g - n * np.dot(g, n)
    ln = np.linalg.norm(t)
    return t / ln if ln > 1e-6 else None


def smoothstep(a, b, x):
    t = min(max((x - a) / (b - a), 0.0), 1.0)
    return t * t * (3 - 2 * t)


def trace(env, seed, sign, step, jitter, phase, max_len):
    pts = []
    p = env.project(seed)
    prev = None
    length = 0.0
    c = env.c
    x_sign = math.copysign(1.0, p[0] - c[0])
    while length < max_len:
        n = env.normal(p)
        t = field(p, n, c, jitter, phase)
        if t is None:
            break
        t = t * sign
        if prev is not None:
            if np.dot(t, prev) < 0.3:
                break
            t = prev * 0.45 + t * 0.55
            t = t / np.linalg.norm(t)
        pts.append(p)
        q = None
        # at the hairline the strand slides along it (turning away from the bare skin) instead of ending on it in a row
        # of cut locks
        for a in (0.0, 0.35, -0.35, 0.7, -0.7, 1.05, -1.05):
            tt = t * math.cos(a) + np.cross(n, t) * math.sin(a)
            qq = env.project(p + tt * step)
            uu = (qq - c) / np.linalg.norm(qq - c)
            if env.inside(uu) and qq[2] >= Z_MIN:
                q, u = qq, uu
                break
        if q is None:
            break
        # never across the part (the top, in front of the crown)
        if math.copysign(1.0, q[0] - c[0]) != x_sign and u[2] > 0.25 and (q[1] - c[1]) > -0.06:
            break
        length += np.linalg.norm(q - p)
        prev = (q - p) / max(np.linalg.norm(q - p), 1e-9)
        p = q
    return pts


def streamlines(env, rng, layer, seeds):
    """Evenly spaced (roughly): a seed is used only if no line passes within `sep`; lines stop when they run into
    another one closer than half of it."""
    sep, step = layer["sep"], layer["seg"]
    lines = []
    occ = []
    tree = None
    for s in seeds:
        p = env.project(s)
        if tree is not None and tree.query(p)[0] < sep:
            continue
        phase = rng.uniform(0, 2 * math.pi)
        down = trace(env, p, 1.0, step, layer["jitter"], phase, MAX_LEN)
        up = trace(env, p, -1.0, step, layer["jitter"], phase, MAX_LEN * 0.5)
        line = up[::-1][:-1] + down if len(up) else down
        if len(line) < 2:
            continue
        line = np.array(line)
        if tree is not None:
            d, _ = tree.query(line)
            near = d < sep * 0.45
            if near.any():
                # keep the longest run of the line away from the others
                best, cur, bs, start = 0, 0, 0, 0
                for i, b in enumerate(~near):
                    if b:
                        if cur == 0:
                            start = i
                        cur += 1
                        if cur > best:
                            best, bs = cur, start
                    else:
                        cur = 0
                line = line[bs:bs + best]
        if len(line) < 2:
            continue
        L = np.linalg.norm(np.diff(line, axis=0), axis=1).sum()
        if L < MIN_LEN:
            continue
        lines.append(line)
        occ.append(line)
        tree = cKDTree(np.concatenate(occ))
    return lines


def card_mesh(env, line, layer, col, rng, tone):
    """Quads along the line in the envelope's tangent plane; root (atlas top) at the line's start."""
    seg = np.linalg.norm(np.diff(line, axis=0), axis=1)
    s = np.concatenate([[0], np.cumsum(seg)])
    L = s[-1]
    # resample at the layer's segment length
    k = max(2, int(math.ceil(L / layer["seg"])) + 1)
    ss = np.linspace(0, L, k)
    P = np.stack([np.interp(ss, s, line[:, j]) for j in range(3)], 1)
    T = np.gradient(P, axis=0)
    T /= np.maximum(np.linalg.norm(T, axis=1, keepdims=True), 1e-9)
    N = np.array([env.normal(p) for p in P])
    tilt = layer["tilt"] * rng.uniform(-1, 1)
    B = np.cross(N, T)
    B /= np.maximum(np.linalg.norm(B, axis=1, keepdims=True), 1e-9)
    if tilt:
        B = B * math.cos(tilt) + N * math.sin(tilt)
        N = np.cross(T, B)
    u = ss / L
    # width: full at the root (the cards overlap there), narrowing a little to the tip; longer locks are a little wider
    w = layer["width"] * (0.85 + 0.3 * min(L / 0.25, 1.0)) * (1.0 - 0.25 * u) * rng.uniform(0.85, 1.15)
    w = w * (0.5 + 0.5 * smooth01(u / 0.12))  # (the roots gather into the scalp)
    lift = layer["lift"] * (1.0 + 0.3 * u)
    C = P + N * lift[:, None]
    left = C - B * (w / 2)[:, None]
    right = C + B * (w / 2)[:, None]
    X = np.empty((2 * k, 3))
    X[0::2], X[1::2] = left, right
    Nv = np.repeat(N, 2, 0)
    c0, c1 = col / 8.0 + 0.004, (col + 1) / 8.0 - 0.004
    tip = TIP_ROW[col] / 1024.0
    # (Blender's v runs up the image: the root at the top edge, v = 1)
    v = 1.0 - u * tip
    UV = np.empty((2 * k, 2))
    UV[0::2, 0], UV[1::2, 0] = c0, c1
    UV[0::2, 1] = UV[1::2, 1] = v
    col4 = np.zeros((2 * k, 4))
    col4[:, 0] = np.repeat(u ** 1.5, 2) * 0.8                                 # sway toward the tips
    col4[:, 1] = np.repeat(0.55 + 0.45 * smooth01(u * 3.0), 2) * (0.85 + 0.15 * (layer["lift"] > 0.004))  # dark roots
    col4[:, 2] = tone
    col4[:, 3] = LAYERS.index(layer) / 2.0
    tris = []
    for i in range(k - 1):
        a, b, c, d = 2 * i, 2 * i + 1, 2 * i + 2, 2 * i + 3
        tris += [(a, c, b), (b, c, d)]
    return X, Nv, UV, col4, np.array(tris), np.repeat(P, 2, 0)


def smooth01(x):
    x = np.clip(x, 0, 1)
    return x * x * (3 - 2 * x)


def cards(X, T, UV, hair_tex, braid_w, c, seed=7, skin_tex=None):
    """X, T, UV: the body; hair_tex: the hair mask (h x w, bottom-up, as the textures); braid_w: per-vertex braid
    weight (the braids get no cards); c: the skull's centre. Returns the card mesh and, per card vertex, its point on
    the strand (for the weights)."""
    rng = np.random.default_rng(seed)
    h, w = hair_tex.shape
    n = 5
    bs = np.array([((i + 0.33) / n, (j + 0.33) / n) for i in range(n) for j in range(n - i)])
    A, B, C = UV[T[:, 0]], UV[T[:, 1]], UV[T[:, 2]]
    pts = A[:, None] + (B - A)[:, None] * bs[None, :, :1] + (C - A)[:, None] * bs[None, :, 1:]
    ix = np.clip((pts[..., 0] * w).astype(int), 0, w - 1)
    iy = np.clip((pts[..., 1] * h).astype(int), 0, h - 1)
    hair_t = hair_tex[iy, ix].mean(1)
    P0, P1, P2 = X[T[:, 0]], X[T[:, 1]], X[T[:, 2]]
    cent = (P0 + P1 + P2) / 3
    area = 0.5 * np.linalg.norm(np.cross(P1 - P0, P2 - P0), axis=1)
    sel = (hair_t > 0.5) & (cent[:, 2] > Z_MIN) & (np.linalg.norm(cent - c, axis=1) < 0.26) & (braid_w[T].max(1) < 0.3)
    ii = np.nonzero(sel)[0]
    cnt = np.maximum(1, np.round(area[ii] / 1.5e-5).astype(int))
    tri = np.repeat(ii, cnt)
    r1, r2 = rng.random(len(tri)), rng.random(len(tri))
    flip = r1 + r2 > 1
    r1[flip], r2[flip] = 1 - r1[flip], 1 - r2[flip]
    S = P0[tri] + (P1[tri] - P0[tri]) * r1[:, None] + (P2[tri] - P0[tri]) * r2[:, None]
    log("  hair: %d triangles, %d samples" % (len(ii), len(S)))
    skin = None
    if skin_tex is not None:
        skin_t = skin_tex[iy, ix].mean(1)
        ks = np.nonzero((skin_t > 0.5) & (cent[:, 2] > Z_MIN) & (np.linalg.norm(cent - c, axis=1) < 0.2))[0]
        skin = cent[ks]
    env = Envelope(S, c, skin)
    seeds_all = S[rng.permutation(len(S))]
    out = dict(X=[], N=[], UV=[], C=[], T=[], src=[])
    base = 0
    for layer in LAYERS:
        # seeds: the top first (the lines then start at the part and run all the way down)
        z = seeds_all[:, 2] + rng.normal(0, 0.02, len(seeds_all))
        seeds = seeds_all[np.argsort(-z)]
        lines = streamlines(env, rng, layer, seeds)
        ntri = 0
        for line in lines:
            col = int(rng.choice(layer["cols"]))
            tone = rng.uniform(0.25, 0.75)
            Xc, Nc, UVc, Cc, Tc, src = card_mesh(env, line, layer, col, rng, tone)
            out["X"].append(Xc)
            out["N"].append(Nc)
            out["UV"].append(UVc)
            out["C"].append(Cc)
            out["T"].append(Tc + base)
            out["src"].append(src)
            base += len(Xc)
            ntri += len(Tc)
        log("  hair cards %s: %d locks, %d triangles, %.1f m of hair" % (
            layer["name"], len(lines), ntri, sum(np.linalg.norm(np.diff(l, axis=0), axis=1).sum() for l in lines)))
    res = {k: np.concatenate(v) for k, v in out.items()}
    res["env"] = env
    return res


def card_weights(src, Xb, bones, wts, hair_vertices, nb):
    """Bone weights for the card vertices: the nearest hair vertex's (by the card's centre line), as a dense row, then
    top four. Xb, bones, wts: the body's vertices and their top-4 weights; nb: the bone count."""
    tree = cKDTree(Xb[hair_vertices])
    d, j = tree.query(src, k=4)
    wv = 1.0 / np.maximum(d, 1e-4)
    wv /= wv.sum(1, keepdims=True)
    dense = np.zeros((len(src), nb))
    for k in range(4):
        vi = hair_vertices[j[:, k]]
        for m in range(4):
            np.add.at(dense, (np.arange(len(src)), bones[vi, m]), wv[:, k] * wts[vi, m])
    order = np.argsort(-dense, axis=1)[:, :4]
    w = np.take_along_axis(dense, order, 1)
    w[w < 0.02] = 0.0
    w /= np.maximum(w.sum(1, keepdims=True), 1e-9)
    return order, w
