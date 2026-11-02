"""Tree skeletons by space colonization, turned into bark tubes and leaf-card crowns.

The crown envelope is a union of ellipsoid lobes filled with attraction points. Branches grow toward
them from an explicit trunk; radii follow the pipe model. Thin twigs are dropped (the leaf cards hide
them) and the rest become tapered tubes whose side count drops with radius. Leaf cards sit on the
twig nodes near the crown surface, with normals bent outward from their clump and from the crown so
the foliage shades like soft volumes instead of flat cards.
"""
import bisect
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
    __slots__ = ("p", "parent", "children", "r", "tips")

    def __init__(self, p, parent):
        self.p = p
        self.parent = parent
        self.children = []
        self.r = 0.0
        self.tips = 0


def scaffold(trunk_pts, limbs=()):
    """Initial nodes: a trunk polyline plus limb polylines that branch off trunk node `i`
    (limbs: [(i, [points...]), ...]). Returns the node list (nodes[0] is the root)."""
    nodes = []
    prev = None
    for p in trunk_pts:
        n = Node(Vector(p), prev)
        if prev:
            prev.children.append(n)
        nodes.append(n)
        prev = n
    trunk = list(nodes)
    for i, pts in limbs:
        prev = trunk[i]
        for p in pts:
            n = Node(Vector(p), prev)
            prev.children.append(n)
            nodes.append(n)
            prev = n
    return nodes


def grow(trunk_pts, attractors, step, influence, kill, tropism=Vector((0, 0, 0)), max_iter=200,
         init_nodes=None):
    """Space colonization from an explicit trunk polyline (or prebuilt `init_nodes`, see scaffold)
    toward the attraction points."""
    if init_nodes is not None:
        nodes = list(init_nodes)
    else:
        nodes = scaffold(trunk_pts)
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


def finish(nodes, base_radius, tip_radius, exponent=2.3):
    """Pipe-model radii (scaled so the trunk base gets base_radius) and tip counts. Returns the
    nodes in depth-first order."""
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
               rng=None, sides_for=None, ao_floor=0.35, step_scale=1.0, ridges=0.0, lobes=5):
    root = nodes[0]
    rng = rng or random.Random(1)
    for ch in chains(root, min_radius):
        pts = [n.p for n in ch]
        radii = [n.r for n in ch]
        if ch[0] is not root:
            radii[0] = radii[1]  # a side branch starts at its parent's centre with its own radius
        r0 = radii[0]
        step = max(0.45, min(1.4, r0 * 9)) * step_scale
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
            rf = buttress(lobes, flare * 1.2, 0.6, seed=rng.random() * 6, ridges=ridges)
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
    cum = []
    acc = 0.0
    for w in weights:
        acc += w
        cum.append(acc)
    chosen = [cand[min(bisect.bisect_left(cum, rng.uniform(0, acc)), len(cand) - 1)]
              for _ in range(n_cards)]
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


def build_roots(geo, mat, trunk_r, count, rng, reach=(2.2, 3.4), thick=(0.4, 0.56), rise=0.3,
                sink=0.45, bark_tile=0.6, ao=0.5, sides=6, base_z=0.0, centre=None, wander=0.25):
    """Surface roots: tubes that leave the trunk a little above the ground, flare out along it in
    gentle arcs and dive under it, so the tree grips the ground. Bend weight 0 (they don't sway)."""
    centre = centre or Vector((0, 0, 0))
    a0 = rng.uniform(0, math.tau)
    for i in range(count):
        a = a0 + (i + rng.uniform(-0.3, 0.3)) * math.tau / count
        d = Vector((math.cos(a), math.sin(a), 0))
        side = Vector((-d.y, d.x, 0))
        length = trunk_r * rng.uniform(*reach)
        r0 = trunk_r * rng.uniform(*thick)
        curl = rng.uniform(-1, 1) * wander
        segs = 7
        pts, radii = [], []
        for s in range(segs + 1):
            t = s / segs
            horiz = trunk_r * 0.25 + length * t
            # high where it leaves the trunk, a long arched hump, then down into the soil
            z = base_z + (rise + r0 * 0.5) * (1 - t) ** 1.15 - sink * t ** 3.0 - r0 * 0.35 * t
            p = centre + d * horiz + side * (curl * length * t * t) + Vector((0, 0, z))
            pts.append(p)
            radii.append(r0 * (1.0 - 0.72 * t ** 0.8) + 0.012)
        phase = rng.random()

        def col(k, t, pts=pts, phase=phase):
            h = pts[k].z - base_z
            return (0.0, phase, lerp(ao * 0.7, ao, smoothstep(-0.1, 0.4, h)), 0.0)
        tube(geo, pts, radii, sides, mat, col, uv_scale_v=bark_tile,
             u_tiles=max(1, round(2 * math.pi * r0 / bark_tile)))


def far_crown_nodes(order, keep):
    """A subset of twig nodes for a far LOD crown: every node with at most `keep` tips."""
    return [n for n in order if n.tips <= keep and n.parent is not None]


# ------------------------------------------------------------------ M7 nature: spray cards
# A spray card is one quadrant of a 2 x 2 atlas (art/tools/veg_process.py writes the quadrants' stalk
# points to atlas.json): a leafy twig painted flat, its stalk entering at the bottom. The card hangs from
# a twig node by that stalk, points outward from its clump, faces up and out (toward the light and the
# god's-eye camera), droops a little under its own weight and is folded along its midrib, so a crown of
# them reads as layered foliage on real twigs instead of a heap of discs.

import json as _json
import os as _os

_ATLAS = None


def atlas_info(name):
    """{"grid": 2, "anchor": ..., "stalk": [[u, v], ...]} for a texture in atlas.json, or a default."""
    global _ATLAS
    if _ATLAS is None:
        path = _os.path.join(_os.path.dirname(__file__), "..", "..", "game", "assets", "textures",
                             "vegetation", "atlas.json")
        _ATLAS = _json.load(open(path)) if _os.path.exists(path) else {}
    return _ATLAS.get(name, {"grid": 2, "anchor": "bottom", "stalk": [[0.5, 0.98]] * 4})


def spray_card(geo, base, d, f, length, width, mat, quad, stalk, mirror, col_fn, nrm_fn, droop=0.18,
               fold=0.12, grid=2):
    """One spray: stalk at `base`, axis `d` (unit, toward the tip), facing `f` (roughly perpendicular).
    quad = atlas quadrant index (row-major from the top left); stalk = [u, v_from_top] in the quadrant.
    3 x 3 vertices (base, middle, tip rows; left, midrib, right columns), 8 triangles."""
    d = d.normalized()
    s = f.cross(d)
    if s.length < 1e-5:
        s = any_perp(d)
    s.normalize()
    n = d.cross(s).normalized()  # the card's face normal (close to f)
    qx, qy = quad % grid, quad // grid
    su, sv = stalk
    if mirror:
        su = 1.0 - su
    rows = []
    for r, t in enumerate((0.0, 0.5, 1.0)):  # along the spray, from the stalk end of the quadrant
        # quadrant v from the top: the stalk row (sv) at t = 0 ... the top edge at t = 1
        v_loc = sv * (1.0 - t) if sv > 0.5 else sv + (1.0 - sv) * t  # hanging (top-anchored) sprays run down
        along = length * t
        sag = droop * length * t * t
        row = []
        for c, u_loc in enumerate((0.0, su, 1.0)):
            lateral = (u_loc - su) * width
            lift = fold * width * (1.0 - abs(u_loc - su) / max(su, 1.0 - su)) * (0.35 + 0.65 * t)
            p = base + d * along + s * lateral + n * (lift - sag)
            uu = 1.0 - u_loc if mirror else u_loc
            uv = ((qx + uu) / grid, 1.0 - (qy + v_loc) / grid)
            edge = min(1.0, t * 0.9 + abs(u_loc - su) * 0.4)
            row.append(geo.vert(p, nrm_fn(p, n), uv, col_fn(p, edge)))
        rows.append(row)
    for r in range(2):
        for c in range(2):
            a, b = rows[r][c], rows[r][c + 1]
            cc, dd = rows[r + 1][c + 1], rows[r + 1][c]
            geo.face((a, b, cc), mat)
            geo.face((a, cc, dd), mat)


def build_sprays(geo, nodes, crown, mats, n_cards, size_range, height, reach, rng, atlases,
                 twig_tips=3, mat_weights=None, ao_floor=0.25, crown_normal_mix=0.45, clump_crown=None,
                 clump_ao=0.7, up_bias=0.35, max_rise=0.55, facing_up=0.55, droop=0.18, fold=0.12,
                 aspect=1.0, hang=False, weights_fn=None):
    """Spray cards on twig nodes (see the section comment). mats/atlases: material slot and atlas name per
    leaf material (chosen by mat_weights). `crown` gives the big-scale normals and AO, `clump_crown` the
    foliage clumps (sprays gather on their surfaces and shade like small clouds). hang: sprays hang down
    (weeping crowns)."""
    cand = [n for n in nodes if n.tips <= twig_tips and n.parent is not None]
    if weights_fn:
        weights = [weights_fn(n) for n in cand]
    elif hang:
        # weeping crowns: sprays hang from the top of the dome (and cover the limbs under it)
        weights = [smoothstep(0.5, 1.0, crown.depth(n.p)) * smoothstep(-0.2, 0.6, crown.normal(n.p).z) + 0.02
                   for n in cand]
    elif clump_crown:
        weights = [smoothstep(0.35, 0.95, clump_crown.depth(n.p)) * (1.0 - smoothstep(0.95, 1.3, clump_crown.depth(n.p)))
                   + 0.03 for n in cand]
    else:
        weights = [smoothstep(0.0, 1.0, crown.depth(n.p)) + 0.05 for n in cand]
    cum = []
    acc = 0.0
    for w in weights:
        acc += w
        cum.append(acc)
    chosen = [cand[min(bisect.bisect_left(cum, rng.uniform(0, acc)), len(cand) - 1)] for _ in range(n_cards)]
    cents = [l.c for l in clump_crown.lobes] if clump_crown else kmeans([n.p for n in chosen], 14, rng)
    up = Vector((0, 0, 1))

    def nrm_fn_for(cc):
        def f(p, card_n):
            a = crown.normal(p)
            b = p - cc
            b = b.normalized() if b.length > 1e-6 else a
            v = a * crown_normal_mix + b * (1 - crown_normal_mix) * 0.9 + card_n * 0.12
            return v.normalized()
        return f

    for n in chosen:
        cc = min(cents, key=lambda c: (c - n.p).length_squared)
        out = (crown.normal(n.p) + (n.p - cc).normalized() * 1.2).normalized()
        branch = (n.p - n.parent.p)
        branch = branch.normalized() if branch.length > 1e-6 else out
        d = (branch * 0.5 + out * 0.8 + up * up_bias + rand_unit(rng) * 0.35)
        if hang:
            d = (out * 0.35 + rand_unit(rng) * 0.15 - up * 1.0)
        d.normalize()
        # sprays reach outward, never straight up (seen from above they would be edge-on)
        if not hang and d.z > max_rise:
            h = Vector((d.x, d.y, 0))
            h = h.normalized() if h.length > 1e-4 else rand_unit(rng) * Vector((1, 1, 0))
            d = (h * math.sqrt(1 - max_rise ** 2) + up * max_rise).normalized()
        f = (out * (1.0 - facing_up) + up * facing_up + rand_unit(rng) * 0.3)
        f = f - d * f.dot(d)
        if f.length < 1e-4:
            f = any_perp(d)
        f.normalize()
        # a little roll around the spray's axis
        f = rot_about(f, d, rng.uniform(-0.45, 0.45))
        size = rng.uniform(*size_range)
        m = 0
        if mat_weights:
            r = rng.random()
            a = 0
            for mi, w in enumerate(mat_weights):
                a += w
                if r <= a:
                    m = mi
                    break
        info = atlas_info(atlases[m])
        quad = rng.randrange(info["grid"] ** 2)
        stalk = info["stalk"][quad]
        massy = info.get("anchor") == "centre"
        if massy:
            # Far-crown masses: cards hug the clump surface, facing out, painted "up" pointing up.
            f = (out + up * 0.35).normalized()
            d = up - f * up.dot(f)
            d = d.normalized() if d.length > 1e-4 else any_perp(f)
            d = rot_about(d, f, rng.uniform(-0.6, 0.6))
            stalk = [0.5, 1.0]
        phase = rng.random()
        w0 = bend_weight(n, height, reach)

        def col(p, edge, w0=w0, phase=phase, cc=cc):
            dd = crown.depth(p)
            ao = lerp(ao_floor, 1.0, smoothstep(0.3, 1.05, dd))
            ao *= lerp(0.72, 1.0, smoothstep(-0.6, 0.5, crown.normal(p).z))
            rel = p - cc
            if rel.length > 1e-4:
                ao *= lerp(clump_ao, 1.0, smoothstep(-0.7, 0.45, rel.normalized().z))
            return (min(1.0, w0 + 0.1 * edge), phase, ao, edge)

        if massy:
            base = n.p - d * size * 0.5 + f * size * 0.1
            spray_card(geo, base, d, f, size, size, mats[m], quad, stalk, rng.random() < 0.5, col,
                       nrm_fn_for(cc), droop=0.0, fold=0.1)
            continue
        base = n.p - d * size * 0.08
        spray_card(geo, base, d, f, size * aspect, size, mats[m], quad, stalk, rng.random() < 0.5, col,
                   nrm_fn_for(cc), droop=droop * (0.6 + 0.8 * rng.random()), fold=fold)
    return len(chosen)
