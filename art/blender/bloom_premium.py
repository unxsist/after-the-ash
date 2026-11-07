"""The premium vegetation pilot: bloom_oak (near, far, shadow proxy) and bloom_bush_round, on veg_lobed.py.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\bloom_premium.py -- [oak] [bush] [--sheet] [--fast] [--out=build/veg] [--seed=N] [--concept=PNG] [--bush_concept=PNG]

Writes game/assets/models/bloom/<id>.glb, <id>_far.glb and <id>_shadow.glb, then (--sheet) the geometry report and the critique sheet.
Recipe and parameters: the working notes
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector, noise  # noqa: E402

import veg_common as vc  # noqa: E402
import veg_tree as vt  # noqa: E402
import veg_lobed as vl  # noqa: E402
import lib  # noqa: E402
from lib import export, report, rig  # noqa: E402

ARGS = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OPTS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in ARGS if a.startswith("--"))
WHICH = [a for a in ARGS if not a.startswith("--")] or ["oak", "bush"]
OUT = os.path.join(lib.ROOT, OPTS.get("out", "build/veg"))


# ---------------------------------------------------------------- the oak

# The oak's gesture, read off the concept (art/inbox/vegetation_oak_turnaround): flat cloud pads on long sinuous limbs, with sky between them.
# centre (x, y, z), radii (x, y), thickness, which of the four great limbs feeds it.
OAK_PADS = (
    # the big masses: each is two or three pads that overlap and merge, so nothing reads as a row of equal balls
    ((-0.6, 0.7, 11.05), (3.7, 3.3), 1.5, 1),
    ((2.2, -0.8, 10.5), (2.9, 2.6), 1.3, 1),
    ((-3.3, 1.7, 10.0), (2.7, 2.4), 1.15, 0),
    ((-4.7, -1.5, 7.3), (3.2, 3.0), 1.35, 0),
    ((-2.3, -3.4, 6.85), (2.2, 2.0), 0.95, 0),
    # the middle size
    ((5.0, 1.6, 8.1), (2.7, 2.5), 1.2, 2),
    ((-1.1, 5.2, 7.7), (2.5, 2.1), 1.05, 3),
    # the small ones, standing off
    ((6.2, -2.1, 6.1), (1.45, 1.35), 0.68, 2),
    ((0.8, -5.2, 8.4), (1.8, 1.55), 0.8, 3),
    ((-6.3, 1.9, 8.5), (1.15, 1.2), 0.55, 0),
    ((3.2, 4.5, 6.5), (1.25, 1.15), 0.58, 2),
)
OAK = dict(height=12.2, radius=7.6, fork=3.0, base_r=1.0)


def curve_branch(tree, start, end, rng, step=0.5, s_amp=0.1, level=1, rise=0.3, out=0.8):
    """A branch from node `start` to point `end`: out first (`out`, `rise`), turning up late (gravitropism), with a slow S across its way. Returns its nodes."""
    p0 = start.p.copy()
    p3 = Vector(end)
    d = p3 - p0
    L = d.length
    h = Vector((d.x, d.y, 0.0))
    h = h.normalized() if h.length > 1e-3 else Vector((1, 0, 0))
    side = Vector((-h.y, h.x, 0.0))
    c1 = p0 + (h * out + Vector((0, 0, rise))) * L * 0.42
    c2 = p3 - (h * 0.25 + Vector((0, 0, 0.75))) * L * 0.36
    n = max(3, round(L / step))
    ph = rng.uniform(0, math.tau)
    nodes = []
    last = start
    for k in range(1, n + 1):
        t = k / n
        a = (1 - t)
        p = p0 * (a * a * a) + c1 * (3 * a * a * t) + c2 * (3 * a * t * t) + p3 * (t * t * t)
        p += side * math.sin(t * math.tau * 0.9 + ph) * s_amp * L * math.sin(t * math.pi)
        m = vt.Node(p, last)
        last.children.append(m)
        tree.nodes.append(m)
        nodes.append(m)
        last = m
    return nodes


def oak_skeleton(seed, jitter=0.0):
    """A short thick trunk, three great limbs, one branch per pad, and a fan of twigs through each pad: the twig tips gather into the lobes."""
    rng = random.Random(seed)
    tree = vl.Tree()
    lean_a = rng.uniform(0, math.tau)
    lean = Vector((math.cos(lean_a), math.sin(lean_a), 0))
    pts = []
    n = 9
    z0, z1 = -0.45, OAK["fork"]
    for i in range(n + 1):
        t = i / n
        z = vc.lerp(z0, z1, t)
        off = lean * (0.9 * t * t) + Vector((math.sin(t * 3.6 + seed), math.cos(t * 2.9 + seed), 0)) * 0.3 * t
        pts.append(Vector((off.x, off.y, z)))
    top = vl.polyline(tree, None, pts)
    pads = [(Vector(c) + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.4, 0.4))) * jitter, r, th, g) for c, r, th, g in OAK_PADS]
    for g in range(4):
        mine = [q for q in pads if q[3] == g]
        cen = sum((q[0] for q in mine), Vector()) / len(mine)
        # a great limb: from the fork most of the way toward its pads' middle, low
        target = top.p.lerp(Vector((cen.x, cen.y, cen.z - 1.4)), 0.5)
        limb = curve_branch(tree, top, target, rng, step=0.55, s_amp=0.14, rise=0.85, out=0.5)
        mine.sort(key=lambda q: q[0].z)
        for j, (c, r, th, _) in enumerate(mine):
            at = limb[min(len(limb) - 1, max(1, int(len(limb) * (0.5 + 0.5 * (j + 1) / len(mine))) - 1))]
            under = c - Vector((0, 0, th * 0.12)) - (c - top.p).normalized() * 0.5  # (well inside the pad: what thins out happens out of sight)
            br = curve_branch(tree, at, under, rng, step=0.42, s_amp=0.17, rise=0.5, out=0.65)
            # the fan: twigs out through the pad, each ending in a little broom
            count = max(5, round((r[0] * r[1]) * 0.85))
            a0 = rng.uniform(0, math.tau)
            for k in range(count):
                ang = a0 + (k + rng.uniform(-0.3, 0.3)) * math.tau / count
                rad = rng.uniform(0.45, 0.8)
                end = c + Vector((math.cos(ang) * r[0] * rad, math.sin(ang) * r[1] * rad, rng.uniform(-0.15, 0.45) * th))
                # (along the branch's last half, not all at its end: a spray, not a hand)
                at2 = br[min(len(br) - 1, int(len(br) * (0.45 + 0.55 * (k + rng.random()) / count)))]
                tw = curve_branch(tree, at2, end, rng, step=0.42, s_amp=0.08, rise=0.25, out=0.9)
                tree.tips.append(tw[-1].p.copy())
                for _s in range(2):
                    e2 = tw[-1].p + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.2, 0.5))) * 0.55
                    tw2 = curve_branch(tree, tw[max(0, len(tw) - 2)], e2, rng, step=0.35, s_amp=0.05)
                    tree.tips.append(tw2[-1].p.copy())
    tree.pads = pads
    return tree


def radii_with_taper(tree, base_r, tip_r=0.012, exponent=2.05, gain=0.058, power=0.92):
    """Pipe-model radii limited by the wood still to come, so branches taper along their length (pipe radii alone step at each fork)."""
    order = vt.finish(tree.nodes, base_r, tip_r, exponent=exponent)
    togo = {}
    for n in reversed(order):
        togo[id(n)] = max(((c.p - n.p).length + togo[id(c)] for c in n.children), default=0.0)
    root = order[0]
    for n in order:
        limit = tip_r + gain * togo[id(n)] ** power
        if n is not root:
            n.r = min(n.r, limit)
    return order


def lobes_from_tips(tree, seed):
    """One lobe per cluster of twig tips (k-means from the pads' places): centre and width from the cluster's spread, thickness from the pad's."""
    rng = np.random.default_rng(seed)
    tips = np.array([tuple(t) for t in tree.tips], np.float32)
    C = np.array([tuple(q[0]) for q in tree.pads], np.float64)
    for _ in range(10):
        lab = np.argmin(((tips[:, None, :] - C[None, :, :]) ** 2).sum(2), axis=1)
        for j in range(len(C)):
            if (lab == j).any():
                C[j] = tips[lab == j].mean(0)
    lobes = []
    for j, (c0, r, th, _) in enumerate(tree.pads):
        pts = tips[lab == j]
        std = pts.std(0) if len(pts) > 2 else np.array((r[0], r[1], th)) * 0.45
        rx = float(np.clip(std[0] * 1.9 + 0.5, r[0] * 0.8, r[0] * 1.1))
        ry = float(np.clip(std[1] * 1.9 + 0.5, r[1] * 0.8, r[1] * 1.1))
        lobes.append(vl.Lobe((C[j][0], C[j][1], C[j][2] + 0.1), (rx, ry, th * 1.18), float(rng.uniform(0, 1))))
    return lobes


def fit_footprint(tree, lobes, height, radius, fork):
    """Scales the crown (not the trunk) to the contract's footprint: height and radius within 5% of the old asset's."""
    top = max(float(L.c[2] + L.r[2]) for L in lobes)
    rad = max(float(np.linalg.norm(L.c[:2]) + L.r[:2].max()) for L in lobes)
    kz = (height - fork) / max(top - fork, 0.1)
    kxy = radius / max(rad, 0.1)
    print(f"  fit: top {top:.2f} rad {rad:.2f} -> kz {kz:.2f} kxy {kxy:.2f}")

    def sc(p):
        if p.z <= fork:
            return p
        return Vector((p.x * kxy, p.y * kxy, fork + (p.z - fork) * kz))
    for n in tree.nodes:
        n.p = sc(n.p)
    tree.tips = [sc(t) for t in tree.tips]
    for L in lobes:
        L.c = np.array((L.c[0] * kxy, L.c[1] * kxy, fork + (L.c[2] - fork) * kz), np.float32)
        L.r = np.array((L.r[0] * kxy, L.r[1] * kxy, L.r[2] * min(kz, 1.1)), np.float32)


def prune_hidden(tree, field, inset):
    """Wood completely inside the opaque body can't be seen: cut those twigs off (triangles, not looks)."""
    P = np.array([tuple(n.p) for n in tree.nodes], np.float32)
    D = field.d(P)
    inside = {id(n): bool(D[i] < -inset - 0.3) for i, n in enumerate(tree.nodes)}
    hidden = {}
    cut = 0

    def walk(n):
        nonlocal cut
        ok = inside[id(n)]
        for c in list(n.children):
            if not walk(c):
                ok = False
        hidden[id(n)] = ok
        return ok
    import sys as _s
    _s.setrecursionlimit(10000)
    walk(tree.nodes[0])
    for n in tree.nodes:
        keep = []
        for c in n.children:
            if hidden[id(c)]:
                cut += 1
            else:
                keep.append(c)
        n.children = keep
    print(f"  pruned {cut} hidden twig bases")


def oak_skin(tree, seed, voxel=0.055, skin_min=0.13):
    """The trunk, limbs and roots as one surface (veg_lobed.WoodSkin): sinews wound around the trunk, each running down into a root, and fillets at the forks."""
    rng = random.Random(seed + 31)
    P = np.array([tuple(n.p) for n in tree.nodes], np.float32)
    lo = np.minimum(P.min(0) - 1.0, (-5.0, -5.0, -0.55))
    hi = np.maximum(P.max(0) + 1.0, (5.0, 5.0, 1.0))
    skin = vl.WoodSkin(lo, hi, voxel)
    trunk_n = tree.nodes[:10]
    tp = np.array([tuple(n.p) for n in trunk_n], np.float32)
    fork = OAK["fork"]

    # the trunk's radius: a fat foot, narrowing to the fork. The chains above take over from there.
    def trunk_r(z):
        return vc.lerp(1.5, 0.9, min(max(z, 0.0) / fork, 1.0) ** 0.55)
    tr = np.array([trunk_r(float(p[2])) for p in tp], np.float32)
    skin.add(tp, tr * 0.72, 0.25, core=True)
    # the chains, thick to thin, a chain's start inside its parent: the fillet comes from k
    for ch in sorted(vt.chains(tree.nodes[0], skin_min), key=lambda c: -c[min(1, len(c) - 1)].r):
        keep = vl.skin_nodes(ch, skin_min)
        pts, rad = [tuple(n.p) for n in ch[:keep]], [n.r for n in ch[:keep]]
        if ch[0] is tree.nodes[0]:
            # the trunk's own chain: only from the fork on
            pts, rad = pts[9:], rad[9:]
        if len(pts) < 2:
            continue
        rad[0] = rad[1]
        pts = np.array(pts, np.float32)
        for _ in range(3):
            if len(pts) > 3:
                pts[1:-1] = (pts[:-2] + pts[1:-1] * 2.0 + pts[2:]) * 0.25
        pts, rad = vl.chaikin(pts, np.array(rad, np.float32))
        # a limb thins out to its end, inside the pad (the field's round cap, decimated, reads as a sawn stump from below)
        n_t = min(6, len(rad) - 1)
        rad[-n_t:] *= np.linspace(1.0, 0.85 if keep < len(ch) else 0.42, n_t, dtype=np.float32)  # (where a tube carries on, stay wider than the tube)
        r0 = float(rad[0])
        skin.add(pts, rad, min(0.42, 0.28 + r0 * 0.3), core=True)
        if r0 > 0.17:
            T, n1, n2, s_ = vl._chain_frames(pts)
            ph = rng.uniform(0, math.tau)
            tw = rng.choice((-1, 1)) * rng.uniform(0.75, 1.1) / max(r0 * 2.2, 0.5)
            for k in range(3):
                a = ph + k * math.tau / 3 + s_ * tw
                off = (n1 * np.cos(a)[:, None] + n2 * np.sin(a)[:, None]) * (rad * 0.62)[:, None]
                skin.add(pts + off, rad * rng.uniform(0.42, 0.56), 0.1)
    # the trunk's sinews, each ending in a root
    n_s = 7
    twist = rng.choice((-1, 1)) * rng.uniform(1.5, 1.9)
    a0 = rng.uniform(0, math.tau)
    for k in range(n_s):
        a = a0 + (k + rng.uniform(-0.2, 0.2)) * math.tau / n_s
        size = rng.uniform(0.34, 0.56)
        up, ur = [], []
        for j in range(16):
            t = j / 15
            z = vc.lerp(1.25, fork + 0.7, t)
            c = Vector(np.array([np.interp(z, tp[:, 2], tp[:, c_]) for c_ in range(3)]).tolist())
            R = trunk_r(z)
            an = a + twist * t * 1.5 + math.sin(t * 5.0 + k * 1.7) * 0.12
            up.append((c.x + math.cos(an) * R * 0.72, c.y + math.sin(an) * R * 0.72, z))
            ur.append(R * size * (1.0 if t < 0.62 else vc.lerp(1.0, 0.14, (t - 0.62) / 0.38)))  # (a blunt end stands out of the fork as a pale knob)
        skin.add(np.array(up, np.float32), np.array(ur, np.float32), 0.1)
        # down and out: the root. It starts on the sinew, drops to the ground and runs off, half buried, with a slow wander, sinking at its end.
        L = rng.uniform(1.7, 3.3) * (1.0 if k % 3 else 1.25)
        s0 = Vector(up[0])
        root_a = a - 0.25 * twist
        wander = rng.uniform(-0.7, 0.7)
        rp, rr = [tuple(s0)], [ur[0]]
        n_r = 18
        for j in range(1, n_r + 1):
            t = j / n_r
            rho = 0.95 + L * t ** 1.2
            an = root_a + wander * t * t + math.sin(t * 7.0 + k) * 0.09
            # a thick buttress that thins quickly, knuckled, and dives into the ground instead of ending in a point on it
            r_ = vc.lerp(ur[0] * 1.2, 0.07, t ** 0.42) * (1.0 + 0.14 * math.sin(t * 13.0 + k * 2.1))
            z = s0.z * (1.0 - t) ** 2.6 + r_ * 0.3 - 0.62 * vc.smoothstep(0.58, 1.0, t)
            rp.append((s0.x * (1 - t) ** 2 + math.cos(an) * rho * (1 - (1 - t) ** 2), s0.y * (1 - t) ** 2 + math.sin(an) * rho * (1 - (1 - t) ** 2), z))
            rr.append(r_)
        skin.add(np.array(rp, np.float32), np.array(rr, np.float32), 0.16, core=True)
        # the fin: a ridge standing on the root where it leaves the trunk, which is what makes the flare
        fp = [(p_[0], p_[1], p_[2] + rr[i] * 0.75) for i, p_ in enumerate(rp[:8])]
        skin.add(np.array(fp, np.float32), np.array(rr[:8], np.float32) * 0.5, 0.14)
        # side roots: every root forks
        for side in range(1 + (k % 2)):
            i0 = rng.randint(5, 9) + side * 3
            bp, br = [rp[i0]], [rr[i0] * 0.8]
            b_a = root_a + (1 if (k + side) % 2 else -1) * rng.uniform(0.45, 0.85)
            q = Vector(rp[i0])
            n_b = 7
            for j in range(1, n_b + 1):
                t = j / n_b
                r_ = vc.lerp(rr[i0] * 0.75, 0.07, t ** 0.7)
                q = q + Vector((math.cos(b_a), math.sin(b_a), 0.0)) * (L * 0.075)
                bp.append((q.x, q.y, rp[i0][2] * (1.0 - t) ** 2 + r_ * 0.25 * t - 0.5 * vc.smoothstep(0.5, 1.0, t)))
                br.append(r_)
            skin.add(np.array(bp, np.float32), np.array(br, np.float32), 0.1, core=True)
    return skin


def bark_sides(r):
    return 16 if r > 0.45 else 10 if r > 0.28 else 7 if r > 0.16 else 5 if r > 0.1 else 4 if r > 0.07 else 3


def build_oak(seed=11, cards=True, **kw):
    """Returns {"near": GeoX, "far": GeoX, "shadow": GeoX, "field": LobeField, "tree": Tree}."""
    P = dict(spacing=1.0, size=(1.25, 1.9), far_spacing=1.7, far_size=(1.9, 2.7), level=0.0, inset=0.52, blob_tris=700, far_blob_tris=200,
             shadow_tris=900, wood_min=0.118, ao_floor=0.56, bumps=9, skin_min=0.13, skin_tris=2960, far_skin_tris=560, shadow_skin_tris=220, rim_spacing=1.45, rim_size=(0.7, 1.15), far_rim_spacing=2.6, far_rim_size=(1.1, 1.6))
    P.update(kw)
    tree = oak_skeleton(seed, P.get("jitter", 0.0))
    lobes = lobes_from_tips(tree, seed)
    fit_footprint(tree, lobes, OAK["height"], OAK["radius"], OAK["fork"])
    rngb = np.random.default_rng(seed + 5)
    for L in lobes:
        vl.add_bumps(L, rngb, max(3, round(P["bumps"] * float(L.r[:2].mean()) / 2.4)), frac=(0.2, 0.5))
    field = vl.LobeField(lobes, k_union=0.42, k_bump=0.26, underside=0.55, under_k=0.45, wobble=(0.15, 0.85, 0.0), crown_grad=0.2, seed=seed)
    order = radii_with_taper(tree, OAK["base_r"], exponent=2.1, gain=0.085)
    # everything above the fork wanders a little: no ruler-straight limb, whatever its thickness
    for i, n in enumerate(tree.nodes):
        if i >= 10:
            n.p = n.p + noise.noise_vector(n.p * 0.42 + Vector((seed * 3.1, seed * 1.7, 0.0))) * 0.34
    height = OAK["height"]
    reach = OAK["radius"]
    prune_hidden(tree, field, P["inset"])
    wc = vl.WoodCrown(field)
    skin = oak_skin(tree, seed, skin_min=P["skin_min"])
    out = {"field": field, "tree": tree}

    def wood(geo, tris, twigs):
        """The skin at `tris`, and (near mesh only) the twigs on it as tubes: the far meshes see nothing thinner than the skin."""
        vl.add_skin(geo, skin, 0, tris, height, reach, wc)
        if twigs:
            r = random.Random(seed * 7)
            vl.build_wood(geo, tree.nodes, 0, height, reach, P["wood_min"], wc, r, bark_sides, flare=0.0, ridges=0.0, collar=0.0, skin_min=P["skin_min"])

    near = vl.GeoX(["bark", "leaves", "leaves_blob"])
    wood(near, P["skin_tris"], True)
    w_near = near.tri_count()
    n_blob = vl.add_blob(near, field, 2, P["inset"], P["blob_tris"], 0.28, height, reach, ao_floor=P["ao_floor"] + 0.15)
    n_cards = vl.add_cards(near, field, 1, P["spacing"], P["size"], P["level"], height, reach, seed + 100, ao_floor=P["ao_floor"], lobe_grad=0.3, tuft=0.2, n_jit=0.14, under_keep=0.7) if cards else 0
    n_cards += vl.add_cards(near, field, 1, P["rim_spacing"], P["rim_size"], 0.34, height, reach, seed + 300, ao_floor=P["ao_floor"], lobe_grad=0.3, tuft=0.15, n_jit=0.2, rim_only=True) if cards else 0
    print(f"bloom_oak: wood {w_near}, body {n_blob}, {n_cards} cards, total {near.tri_count()} tris")
    out["near"] = near

    far = vl.GeoX(["bark", "leaves", "leaves_blob"])
    wood(far, P["far_skin_tris"], False)
    w_far = far.tri_count()
    f_blob = vl.add_blob(far, field, 2, P["inset"] - 0.1, P["far_blob_tris"], 0.4, height, reach, ao_floor=P["ao_floor"] + 0.15)
    f_cards = vl.add_cards(far, field, 1, P["far_spacing"], P["far_size"], P["level"], height, reach, seed + 200, ao_floor=P["ao_floor"], under_keep_far=True, lobe_grad=0.3, tuft=0.2, n_jit=0.14) if cards else 0
    f_cards += vl.add_cards(far, field, 1, P["far_rim_spacing"], P["far_rim_size"], 0.34, height, reach, seed + 400, ao_floor=P["ao_floor"], lobe_grad=0.3, tuft=0.15, n_jit=0.2, rim_only=True) if cards else 0
    print(f"bloom_oak_far: wood {w_far}, body {f_blob}, {f_cards} cards, total {far.tri_count()} tris")
    out["far"] = far

    sh = vl.GeoX(["shadow"])
    wood(sh, P["shadow_skin_tris"], False)
    s_blob = vl.add_blob(sh, field, 0, 0.0, P["shadow_tris"], 0.2, height, reach, ao_floor=P["ao_floor"])
    print(f"bloom_oak_shadow: body {s_blob}, total {sh.tri_count()} tris")
    out["shadow"] = sh
    return out


OAK_PLAN = {"asset": "bloom_oak", "kind": "tree_oak", "budget_tris": [1500, 8000], "ground": {"sink_min": 0.1, "sink_max": 0.8},
            "thresholds": {"bbox_tol": 0.35},
            "parts": [{"name": "wood", "attach": "ground", "tol": 0.5, "flat_ok": False, "islands": [1, 400], "open": True, "allow_primitive": True, "center": [0, 0, 6.0], "size": [14, 14, 12]},
                      {"name": "body", "attach": "free", "tol": 0.35, "islands": [1, 12], "center": [0, 0, 9.0], "size": [13.5, 11.5, 5.5], "allow_primitive": True, "flat_ok": False},
                      {"name": "cards", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "allow_primitive": True, "center": [0, 0, 8.0], "size": [15.5, 15.5, 9.0], "tol": 0.3}]}


def split_for_report(geo):
    """Part objects (wood, body, cards) from a mesh's slots, for the report and the rig."""
    names = {0: "wood", 1: "cards", 2: "body"}
    if len(geo.materials) > 3:
        names[3] = "skirt"
    out = []
    for mi, nm in names.items():
        g = vl.GeoX([geo.materials[mi]])
        remap = {}
        for f, m in zip(geo.faces, geo.fmat):
            if m != mi:
                continue
            ids = []
            for v in f:
                if v not in remap:
                    remap[v] = g.vert(geo.co[v], geo.no[v], geo.uv[v], geo.col[v], geo.uv2[v], geo.c0[v], geo.c1[v])
                ids.append(remap[v])
            g.face(tuple(ids), 0)
        ob = vl.geo_object(g, nm)
        ob["part"] = nm
        out.append(ob)
    return out


def export_geo(geo, name):
    ob = vl.geo_object(geo, "mesh")
    path = vc.export(ob, "bloom", name)
    bpy.data.objects.remove(ob)
    return path


def run_oak():
    vc.reset()
    built = build_oak(int(OPTS.get("seed", 11)))
    export_geo(built["near"], "bloom_oak")
    export_geo(built["far"], "bloom_oak_far")
    export_geo(built["shadow"], "bloom_oak_shadow")
    if "sheet" in OPTS:
        os.makedirs(OUT, exist_ok=True)
        parts = split_for_report(built["near"])
        rep = report.check(parts, OAK_PLAN, out=os.path.join(OUT, "oak_report.json"))
        concept = OPTS.get("concept")
        rig.critique_sheet(parts, os.path.join(OUT, "oak_sheet.png"), "BLOOM OAK (PREMIUM)", concept=concept and os.path.join(lib.ROOT, concept), report=rep, rubric=rig.RUBRICS["vegetation"],
                           builder=(lambda s: split_for_report(build_oak(100 + s, jitter=0.5)["near"])) if "variants" in OPTS else None, fast="fast" in OPTS)
    return built


# ---------------------------------------------------------------- the round bush

def build_bush(seed=31, **kw):
    P = dict(spacing=0.46, size=(0.62, 0.98), far_spacing=0.62, far_size=(0.85, 1.2), inset=0.27, blob_tris=170, far_blob_tris=50, shadow_tris=60, ao_floor=0.62,
             rim_spacing=0.5, rim_size=(0.42, 0.62), far_rim_spacing=0.95, far_rim_size=(0.5, 0.7), skirt=14, far_skirt=7, r_max=1.66)
    P.update(kw)
    rng = np.random.default_rng(seed)
    # unequal mounds with valleys between them: one big, one tall, three small, not a ball with dents
    lobes = [vl.Lobe((0.22, 0.1, 0.72), (0.84, 0.76, 0.68), 0.2),
             vl.Lobe((-0.52, 0.38, 1.28), (0.52, 0.5, 0.46), 0.8),
             vl.Lobe((0.34, -0.84, 0.42), (0.44, 0.38, 0.34), 0.45),
             vl.Lobe((-0.86, -0.3, 0.48), (0.38, 0.42, 0.34), 0.62),
             vl.Lobe((0.76, 0.55, 1.14), (0.3, 0.28, 0.26), 0.05)]
    for L in lobes:
        vl.add_bumps(L, rng, 5, frac=(0.25, 0.48))
    field = vl.LobeField(lobes, k_union=0.07, k_bump=0.1, underside=0.8, under_k=0.14, wobble=(0.045, 2.1, 0.0), crown_grad=0.12, seed=seed)
    height, reach = 3.2, 2.6  # (bend weights for a low stiff shrub: as before, height * 1.6)
    # short stems fanning out of the ground, and twigs that reach past the outline
    tree = vl.Tree()
    r = random.Random(seed)
    root = vl.polyline(tree, None, [(0, 0, -0.15), (0, 0, 0.04)])
    for i in range(5):
        a = i * 2.399963 + r.uniform(-0.3, 0.3)
        d = Vector((math.cos(a) * 0.75, math.sin(a) * 0.75, 0.7))
        vl.grow_branch(tree, root, d, r.uniform(0.7, 1.0), 0.22, r, tropism=0.8, wander=0.25, level=3)
    n_tw = 8
    for i in range(n_tw):
        a = i * math.tau / n_tw + r.uniform(-0.25, 0.25)
        e = r.uniform(0.25, 0.95)
        d = Vector((math.cos(a) * math.cos(e), math.sin(a) * math.cos(e), math.sin(e)))
        ts = np.linspace(0.3, 2.2, 40, dtype=np.float32)
        Q = np.array((0.0, 0.0, 0.25), np.float32) + ts[:, None] * np.array(tuple(d), np.float32)
        out = np.nonzero(field.d(Q) > 0.0)[0]
        L = min(float(ts[out[0]]) if len(out) else 1.0, 1.25) + r.uniform(0.14, 0.26)
        vl.grow_branch(tree, root, d, L, 0.34, r, tropism=0.15, wander=0.3, level=3)
    order = vt.finish(tree.nodes, 0.055, 0.009, exponent=2.0)
    wc = vl.WoodCrown(field, deep=0.8)
    grads = dict(ao_floor=P["ao_floor"], roll=0.7, tuft=0.14, lobe_grad=0.26, up_bias=0.42, n_jit=0.32, under_keep=0.85)
    near = vl.GeoX(["bark", "leaves", "leaves_blob", "skirt"])
    vt.build_bark(near, tree.nodes, 0, height, reach, 0.0095, wc, bark_tile=0.4, flare=0.2, rng=r, sides_for=lambda x: 4 if x > 0.03 else 3, ao_floor=0.25)
    w = near.tri_count()
    nb = vl.add_blob(near, field, 2, P["inset"], P["blob_tris"], 0.075, height, reach, ao_floor=0.4)
    nc = vl.add_cards(near, field, 1, P["spacing"], P["size"], 0.0, height, reach, seed + 100, **grads)
    nc += vl.add_cards(near, field, 1, P["rim_spacing"], P["rim_size"], 0.27, height, reach, seed + 300, rim_only=True, **grads)
    ns = vl.add_skirt(near, field, 3, P["skirt"], height, seed + 500, P["r_max"], size=(0.55, 0.85), rise=(0.4, 0.62))
    print(f"bloom_bush_round: wood {w}, body {nb}, {nc} cards, skirt {ns}, total {near.tri_count()} tris")
    far = vl.GeoX(["bark", "leaves", "leaves_blob", "skirt"])
    fb = vl.add_blob(far, field, 2, P["inset"], P["far_blob_tris"], 0.14, height, reach, ao_floor=0.4)
    fc = vl.add_cards(far, field, 1, P["far_spacing"], P["far_size"], 0.0, height, reach, seed + 200, **grads)
    fc += vl.add_cards(far, field, 1, P["far_rim_spacing"], P["far_rim_size"], 0.27, height, reach, seed + 400, rim_only=True, **grads)
    fs = vl.add_skirt(far, field, 3, P["far_skirt"], height, seed + 600, P["r_max"], size=(0.7, 1.0), rise=(0.4, 0.62))
    print(f"bloom_bush_round_far: body {fb}, {fc} cards, skirt {fs}, total {far.tri_count()} tris")
    sh = vl.GeoX(["shadow"])
    sb = vl.add_blob(sh, field, 0, 0.05, P["shadow_tris"], 0.14, height, reach, ao_floor=P["ao_floor"])
    print(f"bloom_bush_round_shadow: total {sh.tri_count()} tris")
    return {"near": near, "far": far, "shadow": sh, "field": field}


BUSH_PLAN = {"asset": "bloom_bush_round", "kind": "bush", "budget_tris": [120, 1500], "ground": {"sink_min": 0.0, "sink_max": 0.4},
             "thresholds": {"bbox_tol": 0.35},
             "parts": [{"name": "wood", "attach": "ground", "tol": 0.8, "islands": [1, 40], "open": True, "allow_primitive": True, "center": [0, 0, 0.5], "size": [2.0, 2.0, 1.4]},
                       {"name": "skirt", "attach": "free", "open": True, "islands": [1, 999], "flat_ok": True, "allow_primitive": True, "center": [0, 0, 0.25], "size": [3.2, 3.2, 0.7], "tol": 0.5},
                       {"name": "body", "attach": "free", "tol": 0.4, "islands": [1, 4], "center": [0, 0, 1.0], "size": [1.8, 1.3, 1.2], "allow_primitive": True},
                       {"name": "cards", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "allow_primitive": True, "center": [0, 0, 1.0], "size": [3.2, 3.2, 2.1], "tol": 0.4}]}


def run_bush():
    vc.reset()
    built = build_bush(int(OPTS.get("seed", 31)))
    export_geo(built["near"], "bloom_bush_round")
    export_geo(built["far"], "bloom_bush_round_far")
    export_geo(built["shadow"], "bloom_bush_round_shadow")
    if "sheet" in OPTS:
        os.makedirs(OUT, exist_ok=True)
        parts = split_for_report(built["near"])
        rep = report.check(parts, BUSH_PLAN, out=os.path.join(OUT, "bush_report.json"))
        concept = OPTS.get("bush_concept")
        rig.critique_sheet([o for o in parts if o["part"] != "skirt"], os.path.join(OUT, "bush_sheet.png")  # (the rig ignores alpha: the skirt's grass quads would stand as a solid fence)
                          , "BLOOM BUSH ROUND (PREMIUM)", concept=concept and os.path.join(lib.ROOT, concept), report=rep, rubric=rig.RUBRICS["vegetation"], fast="fast" in OPTS)
    return built


if __name__ == "__main__":
    if "oak" in WHICH:
        run_oak()
    if "bush" in WHICH:
        run_bush()
