"""Tree skeletons by space colonization, turned into bark tubes and leaf-card crowns.

The crown envelope is a union of ellipsoid lobes filled with attraction points. Branches grow toward
them from an explicit trunk; radii follow the pipe model. Thin twigs are dropped (the leaf cards hide
them) and the rest become tapered tubes whose side count drops with radius. Leaf cards sit on the
twig nodes near the crown surface, with normals bent outward from their clump and from the crown so
the foliage shades like soft volumes instead of flat cards.
"""
import math
import random

from mathutils import Vector, kdtree, noise

from veg_common import (Geo, any_perp, buttress, lerp, rand_unit, resample, rot_about, smoothstep,
                        tube)


class Lobe:
    def __init__(self, center, radii):
        self.c = Vector(center)
        self.r = Vector(radii)

    def dist(self, p):
        d = p - self.c
        return math.sqrt((d.x / self.r.x) ** 2 + (d.y / self.r.y) ** 2 + (d.z / self.r.z) ** 2)

    def normal(self, p):
        d = p - self.c
        return Vector((d.x / self.r.x ** 2, d.y / self.r.y ** 2, d.z / self.r.z ** 2)).normalized()


class Crown:
    def __init__(self, lobes):
        self.lobes = lobes

    def depth(self, p):
        """0 at the crown centre, 1 at the envelope (min over lobes)."""
        return min(lb.dist(p) for lb in self.lobes)

    def normal(self, p):
        """Smooth outward normal: blend of lobe normals weighted by proximity."""
        acc = Vector((0, 0, 0))
        for lb in self.lobes:
            w = math.exp(-4.0 * lb.dist(p))
            acc += lb.normal(p) * w
        return acc.normalized() if acc.length > 1e-9 else Vector((0, 0, 1))

    def sample(self, rng, n, shell=0.0):
        lo = Vector((min(l.c.x - l.r.x for l in self.lobes), min(l.c.y - l.r.y for l in self.lobes),
                     min(l.c.z - l.r.z for l in self.lobes)))
        hi = Vector((max(l.c.x + l.r.x for l in self.lobes), max(l.c.y + l.r.y for l in self.lobes),
                     max(l.c.z + l.r.z for l in self.lobes)))
        pts = []
        while len(pts) < n:
            p = Vector((rng.uniform(lo.x, hi.x), rng.uniform(lo.y, hi.y), rng.uniform(lo.z, hi.z)))
            d = self.depth(p)
            if d <= 1.0 and (shell <= 0 or rng.random() < smoothstep(0.0, 1.0, d) ** shell):
                pts.append(p)
        return pts


def clumped(env, rng, n, r_range, depth=(0.3, 0.88), min_gap=0.85):
    """Foliage clumps: small spheres spread through the envelope, biased toward its surface."""
    lobes = []
    tries = 0
    pts = env.sample(rng, n * 40, shell=1.5)
    for p in pts:
        if len(lobes) >= n:
            break
        d = env.depth(p)
        if not depth[0] <= d <= depth[1]:
            continue
        r = rng.uniform(*r_range)
        if any((p - l.c).length < (r + l.r.x) * 0.5 * min_gap for l in lobes):
            continue
        lobes.append(Lobe(p, (r, r, r * rng.uniform(0.7, 0.9))))
    return Crown(lobes)


class Node:
    __slots__ = ("p", "parent", "children", "r", "tips", "dist", "phase", "w")

    def __init__(self, p, parent):
        self.p = p
        self.parent = parent
        self.children = []
        self.r = 0.0
        self.tips = 0
        self.dist = 0.0
        self.phase = 0.0
        self.w = 0.0


def grow(trunk_pts, attractors, step, influence, kill, tropism=Vector((0, 0, 0)), max_iter=200,
         rng=None):
    nodes = []
    prev = None
    for p in trunk_pts:
        n = Node(Vector(p), prev)
        if prev:
            prev.children.append(n)
        nodes.append(n)
        prev = n
    att = list(attractors)
    for _ in range(max_iter):
        if not att:
            break
        kd = kdtree.KDTree(len(nodes))
        for i, n in enumerate(nodes):
            kd.insert(n.p, i)
        kd.balance()
        pull = {}
        alive = []
        for a in att:
            co, idx, d = kd.find(a)
            if d < kill:
                continue
            alive.append(a)
            if d < influence:
                pull.setdefault(idx, Vector((0, 0, 0)))
                pull[idx] += (a - co).normalized()
        att = alive
        if not pull:
            break
        for idx, v in pull.items():
            parent = nodes[idx]
            d = (v.normalized() + tropism)
            if d.length < 1e-6:
                continue
            # avoid stacking two children in the same direction
            newp = parent.p + d.normalized() * step
            if any((c.p - newp).length < step * 0.3 for c in parent.children):
                continue
            n = Node(newp, parent)
            parent.children.append(n)
            nodes.append(n)
    return nodes


def finish(nodes, base_radius, tip_radius, exponent=2.3, rng=None):
    """Pipe-model radii, path distances and per-branch phases."""
    root = nodes[0]
    order = []
    stack = [root]
    while stack:
        n = stack.pop()
        order.append(n)
        stack.extend(n.children)
    for n in reversed(order):
        if not n.children:
            n.tips = 1
            n.r = 1.0
        else:
            n.tips = sum(c.tips for c in n.children)
            n.r = sum(c.r ** exponent for c in n.children) ** (1.0 / exponent)
    scale = base_radius / root.r
    for n in order:
        n.r = max(n.r * scale, tip_radius)
    for n in order:
        if n.parent:
            n.dist = n.parent.dist + (n.p - n.parent.p).length
    return order


def wiggle(nodes, amp, freq, seed=0.0, keep=0):
    """Smooth noise displacement so branches aren't ruler-straight (thin ones move more)."""
    off = Vector((seed * 13.1, seed * 7.7, seed * 3.3))
    for i, n in enumerate(nodes):
        if i < keep:
            continue
        k = amp * min(1.0, 0.04 / max(n.r, 0.005)) ** 0.5
        n.p = n.p + noise.noise_vector(n.p * freq + off) * k


def chains(root, min_radius):
    """Splits the tree into branch chains: each follows its thickest child."""
    out = []
    stack = [(root, None)]
    while stack:
        start, parent = stack.pop()
        chain = [parent] if parent is not None else []
        n = start
        while True:
            chain.append(n)
            if not n.children:
                break
            kids = sorted(n.children, key=lambda c: -c.r)
            for k in kids[1:]:
                if k.r >= min_radius:
                    stack.append((k, n))
            n = kids[0]
            if n.r < min_radius:
                break
        if len(chain) >= 2:
            out.append(chain)
    return out


def bend_weight(n, height, reach):
    """0 at the trunk base, 1 at the branch tips (shared by bark and leaves)."""
    h = max(n.p.z, 0.0) / height
    side = Vector((n.p.x, n.p.y)).length / max(reach, 0.1)
    return min(1.0, 0.75 * h ** 1.6 + 0.45 * side ** 1.3)


def build_bark(geo, nodes, mat, height, reach, min_radius, crown, bark_tile=0.6, flare=0.5,
               rng=None, sides_for=None, ao_floor=0.35):
    root = nodes[0]
    rng = rng or random.Random(1)
    for ch in chains(root, min_radius):
        pts = [n.p for n in ch]
        radii = [n.r for n in ch]
        if ch[0] is not root:
            radii[0] = radii[1]  # a side branch starts at its parent's centre with its own radius
        r0 = radii[0]
        step = max(0.45, min(1.4, r0 * 9))
        rp, rr = resample(pts, radii, step)
        if sides_for:
            sides = sides_for(r0)
        else:
            sides = 9 if r0 > 0.2 else 6 if r0 > 0.1 else 5 if r0 > 0.06 else 4 if r0 > 0.035 else 3
        u_tiles = max(1, round(2 * math.pi * r0 / bark_tile))
        phase = rng.random()
        is_trunk = ch[0] is root
        if is_trunk:
            for i, p in enumerate(rp):
                rr[i] *= 1.0 + flare * 0.6 * math.exp(-max(p.z, 0) / 0.5)
        # map resampled points back to bend weights via nearest original node
        def col(i, t, rp=rp, ch=ch, phase=phase):
            p = rp[i]
            best = min(ch, key=lambda n: (n.p - p).length_squared)
            w = bend_weight(best, height, reach)
            d = crown.depth(p) if crown else 1.0
            ao = lerp(ao_floor, 1.0, smoothstep(0.2, 1.05, d))
            if p.z < 0.6:
                ao *= lerp(0.55, 1.0, max(p.z, 0) / 0.6)
            return (w, phase, ao, 0.0)
        rf = None
        if is_trunk and flare > 0:
            rf = buttress(5, flare * 1.2, 0.6, seed=rng.random() * 6)
        tube(geo, rp, rr, sides, mat, col, uv_scale_v=bark_tile, u_tiles=u_tiles,
             cap_end=r0 < 0.12, radius_fn=rf)


def card(geo, center, normal, size, mat, rng, col_fn, bulge=0.12, flip=None, aspect=1.0,
         twist=None, nrm_fn=None):
    """A square leaf card with a raised centre (4 triangles). col_fn(p, edge01) -> RGBA."""
    n = normal.normalized()
    t = any_perp(n)
    ang = rng.uniform(0, 2 * math.pi) if twist is None else twist
    t = rot_about(t, n, ang)
    b = n.cross(t)
    h = size * 0.5
    corners = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
    flip = rng.random() < 0.5 if flip is None else flip
    ids = []
    for cx, cy in corners:
        p = center + t * (cx * h) + b * (cy * h * aspect)
        u = (cx * 0.5 + 0.5)
        if flip:
            u = 1 - u
        v = 1 - (cy * 0.5 + 0.5)
        nn = nrm_fn(p, n) if nrm_fn else n
        ids.append(geo.vert(p, nn, (u, v), col_fn(p, 1.0)))
    cp = center + n * (size * bulge)
    cn = nrm_fn(cp, n) if nrm_fn else n
    c = geo.vert(cp, cn, (0.5, 0.5), col_fn(cp, 0.0))
    for i in range(4):
        geo.face((ids[i], ids[(i + 1) % 4], c), mat)


def kmeans(points, k, rng, iters=8):
    cents = rng.sample(points, min(k, len(points)))
    for _ in range(iters):
        groups = [[] for _ in cents]
        for p in points:
            j = min(range(len(cents)), key=lambda i: (cents[i] - p).length_squared)
            groups[j].append(p)
        cents = [sum(g, Vector()) / len(g) if g else cents[i] for i, g in enumerate(groups)]
    return cents


def build_crown(geo, nodes, crown, mats, n_cards, size_range, height, reach, rng,
                twig_tips=3, clumps=24, mat_weights=None, bulge=0.12, ao_floor=0.25,
                crown_normal_mix=0.55, shell_bias=0.6, clump_ao=0.7, clump_crown=None):
    """Leaf cards on twig nodes. mats: list of material slots, chosen by mat_weights.
    `crown` is the overall envelope (big-scale normals, AO); `clump_crown`, when given, holds the
    foliage clumps: cards gather on their surfaces and take their local normals."""
    cand = [n for n in nodes if n.tips <= twig_tips and n.parent is not None]
    if clump_crown:
        weights = [smoothstep(0.35, 0.95, clump_crown.depth(n.p)) * (1.0 - smoothstep(0.95, 1.25, clump_crown.depth(n.p))) + 0.02
                   for n in cand]
    else:
        weights = [smoothstep(shell_bias - 0.6, 1.0, crown.depth(n.p)) + 0.05 for n in cand]
    chosen = []
    total = sum(weights)
    for _ in range(n_cards):
        r = rng.uniform(0, total)
        acc = 0
        for n, w in zip(cand, weights):
            acc += w
            if acc >= r:
                chosen.append(n)
                break
    if clump_crown:
        cents = [l.c for l in clump_crown.lobes]
    else:
        cents = kmeans([n.p for n in chosen], clumps, rng)

    def nrm_fn_for(cc):
        def f(p, card_n):
            a = crown.normal(p)
            b = (p - cc)
            b = b.normalized() if b.length > 1e-6 else a
            v = a * crown_normal_mix + b * (1 - crown_normal_mix) * 0.85 + card_n * 0.15
            return v.normalized()
        return f

    for n in chosen:
        cc = min(cents, key=lambda c: (c - n.p).length_squared)
        out = (crown.normal(n.p) + (n.p - cc).normalized()).normalized() if clump_crown else crown.normal(n.p)
        nrm = (out * 0.6 + rand_unit(rng) * 0.7)
        if n.parent:
            nrm += (n.p - n.parent.p).normalized() * 0.3
        size = rng.uniform(*size_range)
        center = n.p + out * size * 0.15
        phase = rng.random()
        w0 = bend_weight(n, height, reach)
        d = crown.depth(center)
        cd = (center - cc).length

        def col(p, edge, w0=w0, phase=phase, cc=cc):
            dd = crown.depth(p)
            ao = lerp(ao_floor, 1.0, smoothstep(0.35, 1.05, dd))
            ao *= lerp(0.72, 1.0, smoothstep(-0.6, 0.5, crown.normal(p).z))
            # each clump is darker underneath, like a small cloud
            rel = p - cc
            if rel.length > 1e-4:
                ao *= lerp(clump_ao, 1.0, smoothstep(-0.7, 0.4, rel.normalized().z))
            return (min(1.0, w0 + 0.08 * edge), phase, ao, edge)

        m = 0
        if mat_weights:
            r = rng.random()
            acc = 0
            for mi, w in enumerate(mat_weights):
                acc += w
                if r <= acc:
                    m = mi
                    break
        card(geo, center, nrm, size, mats[m], rng, col, bulge=bulge, nrm_fn=nrm_fn_for(cc))
    return len(chosen)
