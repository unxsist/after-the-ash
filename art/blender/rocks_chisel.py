"""Chiseled stone as signed distance fields: the premium pass's stone part (the working notes).

The rule from the research: planar cuts first, small noise last. A stone here is built the way a stone mason (or a stylized environment artist with a planar
brush) would, big to small:

  Hull       a convex block of 6-14 hand-placed planes with real flat chamfers between them: the primary form, calm rest areas.
  Flake      a spall: one plane cut with sloped risers, bounded by a little polygon, so it leaves a flat floor and a stepped rim. Big ones are the secondary form,
             hundreds of small ones in clusters along edges are the tertiary break-up. No Voronoi mosaics, no displaced noise: every facet is an actual planar cut.
  edge_facet a long plane taking an edge off, with stepped ends: the planar fracture facets down the corners of a standing stone.
  Beds       bedding: uneven layers along a dip direction, each set back by its own amount, with a notch at the joints; strong on faces across the beds, nothing on faces along them.
  grooves    a few long hairline joints: thin V cuts that wander along a plane.
  finish     only then, inside a narrow band around the surface: very small undulation and grain, stronger where `busy` says so, so most of the surface stays calm.

Fields follow site_common's convention: fn(P) -> distances in metres, P (N, 3) float32, negative inside. After meshing:

  weathering_masks   curvature at two scales, a rain-streak flow down the high poly (water gathers on what faces up and runs down from edges), everything per vertex.
  finish_game_mesh   decimate, UVs, normal and mask bakes, the rock vertex colours.
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
for _p in (HERE, os.path.join(HERE, "sites")):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import numpy as np  # noqa: E402

from site_common import Noise, smax  # noqa: E402,F401

SQ = math.sqrt(0.5)


def unit(v):
    v = np.asarray(v, np.float32)
    return v / max(float(np.linalg.norm(v)), 1e-9)


def cmax(a, b, c=0.0):
    """Intersection of two fields with a flat chamfer of about c metres between them (hg_sdf's fOpIntersectionChamfer)."""
    m = np.maximum(a, b)
    if c <= 0:
        return m
    return np.maximum(m, (a + b + c) * SQ)


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def sine_warp(P, seed, amp, wavelength):
    """A cheap, smooth domain warp (no noise calls, it runs on every voxel): planes stop being perfectly flat, in the broadest way."""
    rng = np.random.RandomState(seed)
    out = P.copy()
    for ax in range(3):
        for k, a in ((1.0, 1.0), (2.3, 0.45)):
            d = unit(rng.normal(size=3))
            ph = rng.uniform(0, 6.283)
            out[:, ax] += amp * a * np.sin((P @ d) * (6.283 * k / wavelength) + ph)
    return out


class Hull:
    """A convex block: planes (normal, h[, chamfer]) with dot(P, n) <= h inside. `center` is any point inside, for sampling the surface."""

    def __init__(self, planes, center=(0, 0, 0), chamfer=0.05):
        self.center = np.asarray(center, np.float32)
        self.n = []
        self.h = []
        self.c = []
        for p in planes:
            nn = unit(p[0])
            self.n.append(nn)
            self.h.append(float(p[1]))
            self.c.append(float(p[2]) if len(p) > 2 else chamfer)
        self.N = np.stack(self.n)
        self.H = np.array(self.h, np.float32)

    def refine(self, rng, per_face=3, tilt=(3.0, 9.0), faces=None, chamfer=0.008):
        """Planes inside the planes: on each face, a few more planes tilted a few degrees off it, through a point on it. Convex, so each one meets the face along one straight crease:
        big calm facets with straight, soft ridges between them, never a dent. Appended after the hand-placed planes, so their indices stay valid."""
        base = list(range(len(self.n))) if faces is None else faces
        for i in base:
            for _ in range(per_face):
                n0 = self.N[i]
                if float(n0[2]) < -0.9:
                    continue
                p = None
                for _try in range(60):
                    v = n0 + rng.normal(size=3) * 0.7
                    q, f = self.ray(v)
                    if f == i:
                        p = q
                        break
                if p is None:
                    continue
                t = rng.normal(size=3)
                t = unit(t - n0 * float(t @ n0))
                nn = unit(n0 + t * math.tan(math.radians(rng.uniform(*tilt))))
                self.n.append(nn)
                self.h.append(float(nn @ p))
                self.c.append(chamfer)
        self.N = np.stack(self.n)
        self.H = np.array(self.h, np.float32)
        return self

    def field(self, P):
        d = P @ self.n[0] - self.h[0]
        for i in range(1, len(self.n)):
            d = cmax(d, P @ self.n[i] - self.h[i], self.c[i])
        return d

    def face(self, P):
        """Index of the plane each point is closest to being cut by."""
        return (P @ self.N.T - self.H).argmax(axis=1)

    def ray(self, direction):
        """From the centre out along a direction: the surface point and its plane."""
        d = unit(direction)
        den = self.N @ d
        num = self.H - self.N @ self.center
        t = np.where(den > 1e-5, num / np.maximum(den, 1e-5), 1e9)
        i = int(t.argmin())
        return self.center + d * float(t[i]), i

    def edge(self, i, j, t=0.5):
        """A point on the edge between planes i and j (t 0..1 along what's left of it after the other planes), and its direction. None if they don't meet."""
        ni, nj = self.N[i], self.N[j]
        u = np.cross(ni, nj)
        ln = float(np.linalg.norm(u))
        if ln < 1e-4:
            return None
        u = u / ln
        A = np.stack([ni, nj, u])
        p0 = np.linalg.solve(A, np.array([self.H[i], self.H[j], float(u @ self.center)], np.float32))
        t0, t1 = -1e6, 1e6
        for k in range(len(self.n)):
            if k in (i, j):
                continue
            den = float(self.N[k] @ u)
            num = float(self.H[k] - self.N[k] @ p0)
            if abs(den) < 1e-6:
                if num < 0:
                    return None
                continue
            tt = num / den
            if den > 0:
                t1 = min(t1, tt)
            else:
                t0 = max(t0, tt)
        if t1 - t0 < 0.05:
            return None
        return p0 + u * (t0 + (t1 - t0) * t), u.astype(np.float32), t1 - t0

    def adjacent(self):
        """The plane pairs that really share an edge, with its length."""
        out = []
        for i in range(len(self.n)):
            for j in range(i + 1, len(self.n)):
                e = self.edge(i, j)
                if e is not None:
                    out.append((i, j, e[2]))
        return out


class Flake:
    """One spall: everything above a floor plane (through c, normal n, `depth` below c), inside a polygon whose sides slope outward, is gone. `dish` makes the floor a little
    conchoidal (hollow in the middle, as struck rock breaks)."""
    __slots__ = ("c", "n", "t1", "t2", "e", "r", "depth", "R", "ch", "dish", "extent", "rmax")

    def __init__(self, c, n, size, depth, rng, along=None, aspect=1.0, sides=None, slope=(0.45, 1.3), chamfer=0.012, dish=0.25):
        self.c = np.asarray(c, np.float32)
        self.n = unit(n)
        ref = np.asarray(along if along is not None else rng.normal(size=3), np.float32)
        t1 = ref - self.n * float(ref @ self.n)
        if np.linalg.norm(t1) < 1e-4:
            t1 = np.cross(self.n, np.array((0.3, 0.5, 0.8), np.float32))
        self.t1 = unit(t1)
        self.t2 = unit(np.cross(self.n, self.t1))
        k = sides or rng.randint(4, 7)
        a0 = rng.uniform(0, 6.283)
        ang = np.sort(a0 + (np.arange(k) + rng.uniform(-0.28, 0.28, k)) * 6.283 / k)
        self.e = []
        self.r = []
        for a in ang:
            rad = math.cos(a) * self.t1 + math.sin(a) * self.t2
            s = rng.uniform(*slope)
            raw = rad - self.n * s
            self.e.append(raw / float(np.linalg.norm(raw)))
            # the polygon reaches further along `along`, by `aspect`; size is its reach where it meets the original surface (n.q = 0), so it's divided by the norm of the sloped normal
            scale = math.sqrt((aspect * math.cos(a)) ** 2 + math.sin(a) ** 2)
            self.r.append(size * scale * rng.uniform(0.7, 1.15) / float(np.linalg.norm(raw)))
        self.e = np.stack(self.e)
        self.r = np.array(self.r, np.float32)
        self.depth = float(depth)
        self.ch = chamfer
        self.dish = dish
        self.extent = float(size * max(aspect, 1.0) * 1.3 + self.depth * (1.5 + max(slope)))
        self.R = self.extent * self.extent
        self.rmax = float(size * max(aspect, 1.0))

    def bbox_hits(self, lo, hi):
        return all(self.c[i] + self.extent >= lo[i] and self.c[i] - self.extent <= hi[i] for i in range(3))

    def apply(self, P, d):
        q = P - self.c
        mask = (q * q).sum(axis=1) < self.R
        if not mask.any():
            return d
        qm = q[mask]
        h = qm @ self.n
        floor = h + self.depth
        if self.dish:
            u = qm @ self.t1
            v = qm @ self.t2
            floor = floor + self.dish * self.depth * ((u * u + v * v) / (self.rmax * self.rmax) - 0.4)
        prism = (qm @ self.e.T - self.r).max(axis=1)
        cutter = np.maximum(-floor, prism)
        d = d.copy()
        d[mask] = cmax(d[mask], -cutter, self.ch)
        return d


def apply_flakes(flakes, P, d):
    if not len(P):
        return d
    lo, hi = P.min(axis=0), P.max(axis=0)
    for f in flakes:
        if f is not None and f.bbox_hits(lo, hi):
            d = f.apply(P, d)
    return d


def edge_facet(hull, i, j, t, length, depth, rng, tilt=0.08, chamfer=0.02):
    """A long planar fracture taking the edge between faces i and j off, `depth` deep at its deepest, with stepped ends. Returns a Flake (or None)."""
    e = hull.edge(i, j, t)
    if e is None:
        return None
    p, u, _ = e
    n = unit(hull.N[i] + hull.N[j] + rng.normal(size=3) * tilt)
    return _long_flake(p, n, u, length, depth, rng, chamfer)


def _long_flake(p, n, u, length, depth, rng, chamfer):
    f = Flake(p, n, length * 0.5, depth, rng, along=u, aspect=1.0, sides=4, chamfer=chamfer, dish=0.1)
    # four sides: the two ends along the edge, sloped; the two long sides far out, so the plane itself sets the facet's outline
    t2 = f.t2
    ends = [unit(u - f.n * rng.uniform(0.5, 1.1)), unit(-u - f.n * rng.uniform(0.5, 1.1))]
    sides = [unit(t2 - f.n * 0.2), unit(-t2 - f.n * 0.2)]
    f.e = np.stack(ends + sides)
    f.r = np.array((length * 0.5 * rng.uniform(0.85, 1.15) * 0.75, length * 0.5 * rng.uniform(0.85, 1.15) * 0.75, length, length), np.float32)
    f.extent = 1e3   # no sphere: a cut that stops at a mask boundary is a jump in the field, and a jump meshes as a stair-stepped wall
    f.R = 1e6
    f.rmax = float(length)
    return f


def stepped(c, n, along, size, depth, rng, steps=2, aspect=1.5, drift=0.45, shrink=0.62, extra=0.55, chamfer=0.012):
    """A spall with terraces inside it: the big cut, then smaller and deeper ones off to one side of its floor. Returns a list of flakes."""
    out = [Flake(c, n, size, depth, rng, along=along, aspect=aspect, chamfer=chamfer)]
    cc = np.asarray(c, np.float32)
    nn = unit(n)
    d = depth
    s = size
    side = unit(rng.normal(size=3))
    for _ in range(steps):
        s *= shrink * rng.uniform(0.85, 1.15)
        d += depth * extra * rng.uniform(0.6, 1.3)
        cc = cc + side * s * drift + nn * 0.0
        nn2 = unit(nn + rng.normal(size=3) * 0.07)
        out.append(Flake(cc, nn2, s, d, rng, along=along, aspect=aspect, chamfer=chamfer * 0.8))
    return out


def scatter_flakes(hull, rng, count, size, depth, where=None, normal_jitter=0.12, aspect=(1.0, 1.8), up_bias=0.0, along=None, chamfer=0.006, tries=200):
    """Small spalls over a hull: `where(point, face)` -> 0..1 chance, so they cluster. Returns a list of flakes."""
    out = []
    n_try = 0
    while len(out) < count and n_try < count * tries:
        n_try += 1
        v = rng.normal(size=3)
        v[2] += up_bias
        p, f = hull.ray(v)
        if where is not None and rng.uniform() > where(p, f):
            continue
        n = unit(hull.N[f] + rng.normal(size=3) * normal_jitter)
        out.append(Flake(p, n, rng.uniform(*size), rng.uniform(*depth), rng, along=along, aspect=rng.uniform(*aspect), chamfer=chamfer))
    return out


class Beds:
    """Sedimentary layers along `dip` (the unit normal of the bedding planes). Uneven thickness, each bed set back by its own amount, a notch at each joint."""

    def __init__(self, seed, dip, thick=(0.15, 0.8), span=(-10.0, 12.0), setback=0.04, notch=0.02, notch_w=0.03, wobble=0.05, wobble_f=0.5):
        rng = np.random.RandomState(seed)
        self.dip = unit(dip)
        b = [span[0]]
        while b[-1] < span[1]:
            b.append(b[-1] + float(rng.uniform(*thick)) * (0.6 + 0.8 * rng.uniform() ** 2))
        self.b = np.array(b, np.float32)
        self.s = rng.uniform(0.0, 1.0, len(b) + 2).astype(np.float32) ** 1.6 * setback
        self.tone = rng.uniform(0.0, 1.0, len(b) + 2).astype(np.float32)
        self.notch = notch
        self.notch_w = notch_w
        self.wobble = wobble
        self.wobble_f = wobble_f
        self.nz = Noise(seed + 5)
        self.broken = (0.02, 0.32)
        self.broken_f = 0.8

    def coord(self, P):
        return P @ self.dip + self.wobble * self.nz.fbm(P * self.wobble_f, 2)

    def offset(self, P):
        """How far the surface goes in at each point (add to the distance). The joints fade in and out along their length: a line round the whole stone reads as a masonry course."""
        t = self.coord(P)
        i = np.clip(np.searchsorted(self.b, t) - 1, 0, len(self.b) - 2)
        edge = np.minimum(t - self.b[i], self.b[i + 1] - t)
        present = smoothstep(self.broken[0], self.broken[1], self.nz.fbm(P * self.broken_f + 3.3, 2))
        return self.s[i] * (0.3 + 0.7 * present) + self.notch * present * (1.0 - smoothstep(0.0, self.notch_w, edge))

    def tone_at(self, P):
        t = self.coord(P)
        i = np.clip(np.searchsorted(self.b, t) - 1, 0, len(self.b) - 2)
        return self.tone[i]


class Groove:
    """A hairline joint: a thin V along a plane through c, wandering a little, fading out at its ends."""
    __slots__ = ("c", "n", "R", "w", "depth", "wander", "seed")

    def __init__(self, c, n, reach, width, depth, wander=0.03, seed=0):
        self.c = np.asarray(c, np.float32)
        self.n = unit(n)
        self.R = reach
        self.w = width
        self.depth = depth
        self.wander = wander
        self.seed = seed

    def offset(self, P, nz):
        q = P - self.c
        r2 = (q * q).sum(axis=1)
        out = np.zeros(len(P), np.float32)
        m = r2 < self.R * self.R
        if not m.any():
            return out
        qm = q[m]
        s = qm @ self.n + self.wander * nz.fbm(qm * 2.3 + self.seed, 3)
        g = np.abs(s)
        fade = 1.0 - smoothstep(0.55, 1.0, np.sqrt(r2[m]) / self.R)
        out[m] = self.depth * fade * (1.0 - smoothstep(0.0, self.w, g)) * (0.5 + 0.5 * smoothstep(-0.3, 0.3, nz.perlin(qm * 1.7 + self.seed)))
        return out


def apply_grooves(grooves, P, d, nz):
    for g in grooves:
        d = d + g.offset(P, nz)
    return d


def finish(P, d, nz, busy, under=0.006, grain=0.0022, pits=0.003, voxel=0.012):
    """The last, smallest layer, near the surface only. `busy` 0..1 per point: calm areas keep a quarter of it. What the voxel can't resolve (a period under 3 voxels) is left out: noise
    sampled on a regular grid aliases into visible hatching."""
    a = 0.25 + 0.75 * busy
    max_f = 1.0 / (3.0 * voxel)

    def octaves(f0):
        n = 0
        f = f0
        while f <= max_f and n < 4:
            n += 1
            f *= 2.03
        return n

    k = octaves(2.4)
    if k:
        d = d + under * a * nz.fbm(P * 2.4, k)
    k = octaves(13.0)
    if k:
        d = d + grain * a * nz.fbm(P * 13.0 + 3.1, k)
    if pits and 19.0 <= max_f:
        d = d + pits * a * np.maximum(nz.perlin(P * 19.0 + 7.0) - 0.42, 0.0) * 6.0
    return d


class Mass:
    """One piece of rock: a hull, its big cuts, its small cuts. Cuts belong to the mass they were made for: a cut is open on its outer side, so applied to the union of several masses it would eat
    into the neighbour and stop at the near band, and that jump in the field meshes as a stair-stepped wall."""

    def __init__(self, hull, big=(), small=()):
        self.hull = hull
        self.big = [b for b in big if b is not None]
        self.small = [b for b in small if b is not None]

    def field(self, Q, band=0.09):
        d = apply_flakes(self.big, Q, self.hull.field(Q))
        if self.small:
            near = np.abs(d) < band
            if near.any():
                d = d.copy()
                d[near] = apply_flakes(self.small, Q[near], d[near])
        return d


class Block:
    """One jointed block of a bed: a chamfered hull, with its chips, and an axis-aligned box in which it's evaluated at all (a stack has dozens, most of the volume misses each one)."""
    __slots__ = ("mass", "lo", "hi", "tone")

    def __init__(self, hull, chips, corners, tone, margin=0.12, big=()):
        self.mass = Mass(hull, big, chips)
        c = np.asarray(corners, np.float32)
        self.lo = c.min(axis=0) - margin
        self.hi = c.max(axis=0) + margin
        self.tone = tone


def stack_field(blocks, P, band=0.09):
    """Union of many blocks, and the index of the block each point belongs to. Anything outside a block's box counts as far outside it."""
    d = np.full(len(P), 1.0, np.float32)
    which = np.zeros(len(P), np.int32)
    lo, hi = P.min(axis=0), P.max(axis=0)
    for k, b in enumerate(blocks):
        if (b.hi < lo).any() or (b.lo > hi).any():
            continue
        m = ((P >= b.lo) & (P <= b.hi)).all(axis=1)
        if not m.any():
            continue
        v = b.mass.field(P[m], band)
        cur = d[m]
        closer = v < cur
        cur[closer] = v[closer]
        d[m] = cur
        w = which[m]
        w[closer] = k
        which[m] = w
    return d, which


# ---------------------------------------------------------------- after meshing: per-vertex numbers on the high poly

def mesh_arrays(ob):
    me = ob.data
    n = len(me.vertices)
    co = np.empty(n * 3, np.float32)
    me.vertices.foreach_get("co", co)
    nor = np.empty(n * 3, np.float32)
    me.vertex_normals.foreach_get("vector", nor)
    ed = np.empty(len(me.edges) * 2, np.int32)
    me.edges.foreach_get("vertices", ed)
    return co.reshape(-1, 3), nor.reshape(-1, 3), ed.reshape(-1, 2)


def curvature(co, nor, ed, gain=4.0, smooth=1):
    """0.5 flat, above convex, below concave, from the mesh, widened by `smooth` passes (a pass reaches one voxel further). In numpy, over millions of vertices."""
    n = len(co)
    a, b = ed[:, 0], ed[:, 1]
    d = (co[a] - co[b]).astype(np.float64)
    ln = np.maximum(np.linalg.norm(d, axis=1), 1e-9)
    ka = (nor[a] * d).sum(1) / ln
    kb = (nor[b] * -d).sum(1) / ln
    k = (np.bincount(a, ka, n) + np.bincount(b, kb, n))
    cnt = np.maximum(np.bincount(a, minlength=n) + np.bincount(b, minlength=n), 1)
    k = k / cnt
    for _ in range(smooth):
        s = np.bincount(a, k[b], n) + np.bincount(b, k[a], n)
        k = 0.5 * k + 0.5 * s / cnt
    return np.clip(0.5 + 0.5 * k * gain, 0.0, 1.0).astype(np.float32)


def rain_flow(co, nor, ed, nz, up=(0, 0, 1), source_noise=2.1, decay_m=2.4, seed=0):
    """Rain streaks that follow the geometry: water gathers on what faces up and on the top of ledges, and leaves it over the edge, running down steep faces in
    rivulets, each vertex passing water to its lowest neighbours. Top to bottom over the sorted vertices. Returns 0..1 per vertex: where the water has run."""
    up = unit(up)
    n = len(co)
    height = co @ up
    order = np.argsort(-height)
    facing = nor @ up
    # a vertex's neighbours, lowest first (compressed sparse rows)
    a = np.concatenate([ed[:, 0], ed[:, 1]])
    b = np.concatenate([ed[:, 1], ed[:, 0]])
    srt = np.argsort(a, kind="stable")
    a, b = a[srt], b[srt]
    start = np.searchsorted(a, np.arange(n + 1))
    src = np.maximum(facing, 0.0) ** 2
    # rivulets start in columns: a noise that barely changes up the stone, so a streak keeps its place
    side = co - up * height[:, None]
    col = nz.fbm(side * source_noise + seed * 3.3, 3)
    src = src * np.clip(0.42 + col * 1.6, 0.0, 1.0)
    w = src.astype(np.float64)
    streak = np.zeros(n, np.float64)
    ln_edge = np.median(np.linalg.norm(co[ed[:2000, 0]] - co[ed[:2000, 1]], axis=1)) if len(ed) else 0.02
    keep = math.exp(-float(ln_edge) / decay_m)
    hs = height.tolist()
    st = start.tolist()
    bl = b.tolist()
    wl = w.tolist()
    sl = streak.tolist()
    for v in order.tolist():
        wv = wl[v]
        if wv > sl[v]:
            sl[v] = wv
        if wv < 0.03:
            continue
        hv = hs[v]
        best = -1
        second = -1
        bh = hv
        sh = hv
        for k in range(st[v], st[v + 1]):
            u = bl[k]
            hu = hs[u]
            if hu < bh:
                second, sh = best, bh
                best, bh = u, hu
            elif hu < sh:
                second, sh = u, hu
        if best >= 0:
            wl[best] = max(wl[best], wv * keep) + 0.0
            if second >= 0:
                wl[second] = max(wl[second], wv * keep * 0.82)
    return np.clip(np.array(sl, np.float32) * 1.0, 0.0, 1.0)


def spread(a, ed, passes=2):
    """A vertex-graph blur."""
    n = len(a)
    i, j = ed[:, 0], ed[:, 1]
    cnt = np.maximum(np.bincount(i, minlength=n) + np.bincount(j, minlength=n), 1)
    v = a.astype(np.float64)
    for _ in range(passes):
        s = np.bincount(i, v[j], n) + np.bincount(j, v[i], n)
        v = 0.5 * v + 0.5 * s / cnt
    return v.astype(np.float32)


# ---------------------------------------------------------------- spalls that run off an edge (never a pit in the middle of a face: that reads as a carved window)

class Spall:
    """A slab gone from an edge or a corner: everything above a floor plane and on the near side of a few riser planes. It has no sides towards the outside, so the cut runs off the stone
    and the only rim it leaves is the jagged inner one."""
    __slots__ = ("c", "n", "depth", "e", "r", "ch", "extent", "R", "t1", "t2", "dish", "rmax")

    def __init__(self, c, n, depth, risers, extent, chamfer=0.015, dish=0.12, reach=1.0):
        self.c = np.asarray(c, np.float32)
        self.n = unit(n)
        self.depth = float(depth)
        self.e = np.stack([unit(e) for e, _ in risers])
        self.r = np.array([r for _, r in risers], np.float32)
        self.ch = chamfer
        self.extent = float(extent)
        self.R = self.extent * self.extent
        ref = np.array((0.31, 0.53, 0.79), np.float32)
        self.t1 = unit(np.cross(self.n, ref))
        self.t2 = unit(np.cross(self.n, self.t1))
        self.dish = dish
        self.rmax = float(reach)  # the distance the dish is measured over: not from the risers, whose r can be anything

    def bbox_hits(self, lo, hi):
        return all(self.c[i] + self.extent >= lo[i] and self.c[i] - self.extent <= hi[i] for i in range(3))

    def apply(self, P, d):
        q = P - self.c
        mask = (q * q).sum(axis=1) < self.R
        if not mask.any():
            return d
        qm = q[mask]
        floor = qm @ self.n + self.depth
        if self.dish:
            u = qm @ self.t1
            v = qm @ self.t2
            floor = floor + self.dish * self.depth * ((u * u + v * v) / (self.rmax * self.rmax) - 0.4)
        prism = (qm @ self.e.T - self.r).max(axis=1)
        cutter = np.maximum(-floor, prism)
        d = d.copy()
        d[mask] = cmax(d[mask], -cutter, self.ch)
        return d


def edge_spall(hull, i, j, t, depth, reach_in, reach_along, rng, slope=(0.5, 1.2), jag=3, tilt=0.05, chamfer=0.015, floor_mix=0.0, ends=(True, True)):
    """A slab gone from the edge between faces i and j, at t along it. The floor is parallel to face i (mix towards j with floor_mix), `depth` below it; the rim runs across face i,
    reach_in metres from the edge and reach_along metres either way along it, in `jag` straight pieces of uneven length. ends: leave an end out and the cut runs off that way too, so the rim is an
    L and not a pocket. Returns a Spall or None."""
    e = hull.edge(i, j, t)
    if e is None:
        return None
    p, u, _ = e
    ni = hull.N[i]
    n = unit(ni * (1 - floor_mix) + hull.N[j] * floor_mix + rng.normal(size=3) * tilt)
    inward = unit(np.cross(ni, u))
    # inward on face i: away from face j
    if float(inward @ hull.N[j]) > 0:
        inward = -inward
    risers = []
    angles = np.sort(rng.uniform(-1.05, 1.05, jag))
    for a in angles:
        rad = unit(inward * math.cos(a) + u * math.sin(a))
        rise = rad - n * rng.uniform(*slope)
        reach = reach_in * rng.uniform(0.62, 1.25) * math.sqrt(math.cos(a) ** 2 + (reach_along / max(reach_in, 1e-3) * math.sin(a)) ** 2)
        risers.append((rise, reach / float(np.linalg.norm(rise))))
    # the two ends along the edge
    for sign, keep in zip((1.0, -1.0), ends):
        if keep:
            rise = u * sign - n * rng.uniform(*slope)
            risers.append((rise, reach_along * rng.uniform(0.85, 1.15) / float(np.linalg.norm(rise))))
    # (no sphere: see _long_flake)
    return Spall(p, n, depth, risers, extent=1e3, chamfer=chamfer, reach=max(reach_in, reach_along))


def corner_cut(c, n, depth, rng, risers=(), extent=2.0, chamfer=0.03):
    """A plane taking a whole corner off (with optional risers as (direction, distance))."""
    return Spall(c, n, depth, list(risers) or [(unit(np.cross(unit(n), (0.31, 0.53, 0.79))), extent * 2.0)], extent=extent, chamfer=chamfer, dish=0.06)


def edge_chips(hull, rng, count, size, depth, pairs=None, where=None, chamfer=0.004):
    """Small chips on the hull's convex edges: convex edges are what chips. Calm faces stay calm. `where(point)` -> 0..1 clusters them."""
    # real edges only: the shallow creases Hull.refine adds aren't edges, chips there are pits in the calm faces
    adj = pairs if pairs is not None else [(i, j) for i, j, ln in hull.adjacent() if ln > 0.15 and float(hull.N[i] @ hull.N[j]) < 0.86]
    out = []
    tries = 0
    if not adj:
        return out
    weights = np.array([hull.edge(i, j)[2] for i, j in adj], np.float64)
    weights /= weights.sum()
    while len(out) < count and tries < count * 80:
        tries += 1
        i, j = adj[int(rng.choice(len(adj), p=weights))]
        e = hull.edge(i, j, rng.uniform(0.02, 0.98))
        if e is None:
            continue
        p, u, _ = e
        if where is not None and rng.uniform() > where(p):
            continue
        n = unit(hull.N[i] * rng.uniform(0.3, 1.0) + hull.N[j] * rng.uniform(0.3, 1.0) + rng.normal(size=3) * 0.18)
        s = rng.uniform(*size)
        out.append(Flake(p, n, s, rng.uniform(*depth) + s * 0.1, rng, along=u, aspect=rng.uniform(1.2, 3.0), sides=rng.randint(4, 6), slope=(0.5, 1.4), chamfer=chamfer, dish=0.15))
    return out


def scrapes(hull, rng, count, size, depth, where=None, slope=(1.5, 3.5), jitter=0.05):
    """Small shallow scrapes with open risers (use sparingly; Hull.refine is the better way to break up a big face: a polygon dent reads as a thumb mark in clay)."""
    return scatter_flakes_slope(hull, rng, count, size, depth, where, slope, jitter)


def scatter_flakes_slope(hull, rng, count, size, depth, where, slope, jitter, chamfer=0.0):
    out = []
    tries = 0
    while len(out) < count and tries < count * 100:
        tries += 1
        p, f = hull.ray(rng.normal(size=3))
        if where is not None and rng.uniform() > where(p, f):
            continue
        n = unit(hull.N[f] + rng.normal(size=3) * jitter)
        out.append(Flake(p, n, rng.uniform(*size), rng.uniform(*depth), rng, aspect=rng.uniform(1.0, 2.2), sides=rng.randint(5, 8), slope=slope, chamfer=chamfer, dish=0.1))
    return out
