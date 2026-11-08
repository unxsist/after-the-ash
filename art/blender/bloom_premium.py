"""The premium vegetation pilot: bloom_oak (near, far, shadow proxy) and bloom_bush_round, on veg_lobed.py.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python-exit-code 1 --python art\\blender\\bloom_premium.py -- [oak] [bush] [--sheet] [--fast] [--out=build/veg] [--seed=N] [--concept=PNG] [--bush_concept=PNG]
Species after the pilot (rollout): beech from the SPECIES table, and bushwide. (Blossom, birch, olive, cypress and thuja were tried and lost to their old crowns: the working notes)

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

# The oak's crown (rollout, decision 1: no bonsai; target art/inbox/vegetation_r_oak_massed): one great canopy of a few huge masses that overlap and merge, in very different sizes, heavier
# on one side, with shallow folds between them. The first one alone is most of the crown. The rim hangs below the limbs (the field's `hollow`), so they're seen only for their first metres.
# centre (x, y, z), radii (x, y), radius z, which of the four great limbs feeds it.
OAK_PADS = (
    ((-0.5, 0.2, 8.6), (4.9, 4.5), 3.8, 1),
    ((4.3, -1.8, 6.6), (3.4, 2.9), 2.7, 2),
    ((-4.7, -0.7, 6.9), (3.0, 2.8), 2.2, 0),
    ((0.9, 4.6, 6.2), (3.2, 2.7), 2.3, 3),
    ((-0.9, -4.3, 7.6), (2.5, 2.2), 2.0, 2),
    # the small ones, on the shoulders and low on the rim: they break the outline, and they're not evenly round it: a long low arm on one side, a high shoulder on another, a dip between
    ((6.6, 1.1, 5.25), (2.3, 1.9), 1.35, 3),
    ((-3.6, 3.2, 10.15), (2.0, 1.8), 1.55, 0),
    ((3.2, -4.6, 5.3), (1.8, 1.5), 1.15, 2),
    ((2.3, 1.7, 11.0), (1.7, 1.6), 1.2, 1),
)
OAK = dict(height=10.95, radius=6.75, fork=3.0, base_r=0.8)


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
    z0, z1 = -1.1, OAK["fork"]  # (a long way down: on a slope the downhill side of the foot would stand on its roots as on legs)
    for i in range(n + 1):
        t = i / n
        z = vc.lerp(z0, z1, t)
        off = lean * (0.4 * t * t) + Vector((math.sin(t * 3.6 + seed), math.cos(t * 2.9 + seed), 0)) * 0.2 * t
        pts.append(Vector((off.x, off.y, z)))
    top = vl.polyline(tree, None, pts)
    pads = [(Vector(c) + Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-0.4, 0.4))) * jitter, r, th, g) for c, r, th, g in OAK_PADS]
    for g in range(4):
        mine = [q for q in pads if q[3] == g]
        cen = sum((q[0] for q in mine), Vector()) / len(mine)
        # a great limb: from the fork most of the way toward its pads' middle, low
        target = top.p.lerp(Vector((cen.x, cen.y, cen.z - 1.4)), 0.5)
        limb = curve_branch(tree, top, target, rng, step=0.55, s_amp=0.12, rise=1.25, out=0.32)  # (steep: they go into the crown within metres. A long low limb is the bonsai)
        mine.sort(key=lambda q: q[0].z)
        for j, (c, r, th, _) in enumerate(mine):
            at = limb[min(len(limb) - 1, max(1, int(len(limb) * (0.5 + 0.5 * (j + 1) / len(mine))) - 1))]
            under = c - Vector((0, 0, th * 0.12)) - (c - top.p).normalized() * 0.5  # (well inside the pad: what thins out happens out of sight)
            br = curve_branch(tree, at, under, rng, step=0.42, s_amp=0.17, rise=0.5, out=0.65)
            # the fan: twigs out through the pad, each ending in a little broom
            count = max(5, round((r[0] * r[1]) * 0.42))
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


def lobes_from_pads(tree, seed):
    """The pads as they are: the crown is composed, and the twigs are only there to feed it (they end out of sight)."""
    rng = np.random.default_rng(seed)
    return [vl.Lobe(tuple(c), (r[0], r[1], th), float(rng.uniform(0, 1))) for c, r, th, _ in tree.pads]


def fit_footprint(tree, lobes, height, radius, fork):
    """Scales the crown (not the trunk) to the contract's footprint: height and radius within 5% of the old asset's."""
    # (first the crown goes over the trunk: a crown hung out to one side of its trunk is the bonsai's gesture. The asymmetry stays in its masses)
    w = np.array([float(L.r[0] * L.r[1] * L.r[2]) for L in lobes])
    cen = sum(L.c * wi for L, wi in zip(lobes, w)) / w.sum()
    top0 = tree.nodes[9].p if len(tree.nodes) > 9 else tree.nodes[-1].p
    shift = np.array((float(cen[0]) - top0.x, float(cen[1]) - top0.y, 0.0), np.float32) * 0.8
    print(f"  crown over the trunk: shift {shift[0]:.2f} {shift[1]:.2f}")
    for L in lobes:
        L.c = L.c - shift
    for n in tree.nodes:
        if n.p.z > fork:
            n.p = n.p - Vector(tuple(float(x) for x in shift)) * min(1.0, (n.p.z - fork) / 2.0)
    tree.tips = [t - Vector(tuple(float(x) for x in shift)) for t in tree.tips]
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
    lo = np.minimum(P.min(0) - 0.3, (-5.0, -5.0, -1.25))
    hi = np.maximum(P.max(0) + 1.0, (5.0, 5.0, 1.0))
    skin = vl.WoodSkin(lo, hi, voxel)
    trunk_n = tree.nodes[:10]
    tp = np.array([tuple(n.p) for n in trunk_n], np.float32)
    fork = OAK["fork"]

    # the trunk's radius: a fat foot, narrowing to the fork. The chains above take over from there.
    def trunk_r(z):
        return vc.lerp(1.22, 0.68, min(max(z, 0.0) / fork, 1.0) ** 0.42)  # (wave 1b: a wider foot that narrows fast, the flare. Above it slim: 1.7 m through at breast height. A fat short trunk under a flat crown is the bonsai)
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
        n_t = min(9, len(rad) - 1)  # (wave 1b: a long taper to 0.16, not a blunt 0.38 end where the limb enters the crown)
        rad[-n_t:] *= np.linspace(1.0, 0.16, n_t, dtype=np.float32)  # (a tube, if one carries on, starts further back and comes out of the taper as the branch going on)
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
    twist = rng.choice((-1, 1)) * rng.uniform(3.0, 3.4)  # (wave 1b: was 2.1-2.4; the concept's trunk is wrung like a rope)
    a0 = rng.uniform(0, math.tau)
    for k in range(n_s):
        a = a0 + (k + rng.uniform(-0.2, 0.2)) * math.tau / n_s
        size = rng.uniform(0.4, 0.64)
        up, ur = [], []
        for j in range(16):
            t = j / 15
            z = vc.lerp(1.25, fork + 0.7, t)
            c = Vector(np.array([np.interp(z, tp[:, 2], tp[:, c_]) for c_ in range(3)]).tolist())
            R = trunk_r(z)
            an = a + twist * t * 1.5 + math.sin(t * 5.0 + k * 1.7) * 0.12
            up.append((c.x + math.cos(an) * R * 0.72, c.y + math.sin(an) * R * 0.72, z))
            ur.append(R * size * (1.0 + 0.16 * math.sin(t * 9.0 + k * 2.3)) * (1.0 if t < 0.62 else vc.lerp(1.0, 0.14, (t - 0.62) / 0.38)))  # (a blunt end stands out of the fork as a pale knob)
        skin.add(np.array(up, np.float32), np.array(ur, np.float32), 0.1)
        # down and out: the root. It starts on the sinew, drops to the ground and runs off, half buried, with a slow wander, sinking at its end.
        L = rng.uniform(1.6, 2.5) * (1.0 if k % 3 else 1.15)  # (wave 1b: was 2.1-3.3; on a slope the long one stood off the ground like a leg)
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
            r_ = vc.lerp(ur[0] * 1.35, 0.15, t ** 0.75) * (1.0 + 0.14 * math.sin(t * 13.0 + k * 2.1))
            z = s0.z * (1.0 - t) ** 2.6 + r_ * 0.22 - 0.3 * t - 0.85 * vc.smoothstep(0.45, 1.0, t)  # (wave 1b: sinks all along, then dives)
            rp.append((s0.x * (1 - t) ** 2 + math.cos(an) * rho * (1 - (1 - t) ** 2), s0.y * (1 - t) ** 2 + math.sin(an) * rho * (1 - (1 - t) ** 2), z))
            rr.append(r_)
        skin.add(np.array(rp, np.float32), np.array(rr, np.float32), 0.24, core=True)
        # the fin: a ridge standing on the root where it leaves the trunk, which is what makes the flare; a wide k webs it to its neighbours
        fp = [(p_[0], p_[1], p_[2] + rr[i] * 0.95) for i, p_ in enumerate(rp[:11])]
        skin.add(np.array(fp, np.float32), np.array(rr[:11], np.float32) * 0.74, 0.4)  # (wave 1b: a taller, wider buttress)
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
    # (wave 1b: sizes 2.3-3.4 / 3.2-4.4 uniform became 1.3-4.4 / 2.0-5.4 at size_pow 1.6: about the same mean card area, much more spread; notches and spray tips added)
    P = dict(spacing=1.7, size=(1.3, 4.4), size_pow=1.6, far_spacing=2.8, far_size=(2.0, 5.4), level=-0.35, notches=11, spray_spacing=3.0, spray_size=(0.8, 1.4), inset=0.85, blob_tris=700, far_blob_tris=200,
             shadow_tris=800, wood_min=0.095, ao_floor=0.5, bumps=7, skin_min=0.13, skin_tris=3300, far_skin_tris=420, shadow_skin_tris=180, rim_spacing=2.6, rim_size=(1.8, 2.6), far_rim_spacing=3.8, far_rim_size=(2.4, 3.4))
    P.update(kw)
    tree = oak_skeleton(seed, P.get("jitter", 0.0))
    lobes = lobes_from_pads(tree, seed)
    fit_footprint(tree, lobes, OAK["height"], OAK["radius"], OAK["fork"])
    rngb = np.random.default_rng(seed + 5)
    for L in lobes:
        vl.add_bumps(L, rngb, max(3, round(P["bumps"] * float(L.r[:2].mean()) / 3.6)), frac=(0.2, 0.46))
    field = vl.LobeField(lobes, k_union=0.85, k_bump=0.85, underside=0.82, under_k=0.8, wobble=(0.36, 0.5, 0.0), crown_grad=0.22, seed=seed, hollow=((0.2, 0.0, 3.0), (4.1, 4.1, 3.9), 0.9))
    # (wave 1b: the merged canopy read as a smooth balloon. Bites out of the outline make bays and, the deep ones, sky gaps between the masses)
    vl.add_notches(field, np.random.default_rng(seed + 9), P["notches"], radius=(1.0, 1.9), deep=0.3, sep=2.6)
    order = radii_with_taper(tree, OAK["base_r"], exponent=2.1, gain=0.085)
    # everything above the fork wanders a little: no ruler-straight limb, whatever its thickness
    for i, n in enumerate(tree.nodes):
        if i >= 10:
            n.p = n.p + noise.noise_vector(n.p * 0.42 + Vector((seed * 3.1, seed * 1.7, 0.0))) * 0.34
    height = OAK["height"]
    reach = OAK["radius"]
    prune_hidden(tree, field, P["inset"])
    wc = vl.WoodCrown(field, under=0.5)
    skin = oak_skin(tree, seed, skin_min=P["skin_min"])
    out = {"field": field, "tree": tree}

    def wood(geo, tris, twigs):
        """The skin at `tris`, and (near mesh only) the twigs on it as tubes: the far meshes see nothing thinner than the skin."""
        vl.add_skin(geo, skin, 0, tris, height, reach, wc, cut_below=-1.0, floor_z=-1.1)
        if twigs:
            r = random.Random(seed * 7)
            vl.build_wood(geo, tree.nodes, 0, height, reach, P["wood_min"], wc, r, bark_sides, flare=0.0, ridges=0.0, collar=0.0, skin_min=P["skin_min"])

    near = vl.GeoX(["bark", "leaves", "leaves_blob"])
    wood(near, P["skin_tris"], True)
    w_near = near.tri_count()
    n_blob = vl.add_blob(near, field, 2, P["inset"], P["blob_tris"], 0.28, height, reach, ao_floor=P["ao_floor"] + 0.15)
    # (wave 1b: ao_floor 0.46 -> 0.56 and a gentler crease: the shadow sides went near black at dusk)
    GR = dict(ao_floor=0.56, lobe_grad=0.3, lobe_mix=0.25, crease=(1.5, 0.5), project=0.7, phase_jit=0.05, edge_ao=1.0)
    SP = dict(size_pow=P["size_pow"], tuft=0.035)  # (most cards small, a few big: same-size cards tiled into fish scales from the game camera)
    n_cards = vl.add_cards(near, field, 1, P["spacing"], P["size"], P["level"], height, reach, seed + 100, n_jit=0.03, under_keep=0.7, **SP, **GR) if cards else 0
    n_cards += vl.add_cards(near, field, 1, P["rim_spacing"], P["rim_size"], 0.2, height, reach, seed + 300, tuft=0.05, n_jit=0.03, rim_only=True, **GR) if cards else 0
    # spray tips: small cards standing well past the outline (level 0.6), sparse, so the rim frays instead of scalloping
    n_cards += vl.add_cards(near, field, 1, P["spray_spacing"], P["spray_size"], 0.6, height, reach, seed + 500, tuft=0.0, n_jit=0.08, rim_only=True, **GR) if cards else 0
    print(f"bloom_oak: wood {w_near}, body {n_blob}, {n_cards} cards, total {near.tri_count()} tris")
    out["near"] = near

    far = vl.GeoX(["bark", "leaves", "leaves_blob"])
    wood(far, P["far_skin_tris"], False)
    w_far = far.tri_count()
    f_blob = vl.add_blob(far, field, 2, P["inset"] - 0.1, P["far_blob_tris"], 0.4, height, reach, ao_floor=P["ao_floor"] + 0.15)
    f_cards = vl.add_cards(far, field, 1, P["far_spacing"], P["far_size"], P["level"], height, reach, seed + 200, under_keep_far=True, n_jit=0.03, **SP, **GR) if cards else 0
    f_cards += vl.add_cards(far, field, 1, P["far_rim_spacing"], P["far_rim_size"], 0.2, height, reach, seed + 400, tuft=0.05, n_jit=0.03, rim_only=True, **GR) if cards else 0
    print(f"bloom_oak_far: wood {w_far}, body {f_blob}, {f_cards} cards, total {far.tri_count()} tris")
    out["far"] = far

    sh = vl.GeoX(["shadow"])
    wood(sh, P["shadow_skin_tris"], False)
    s_blob = vl.add_blob(sh, field, 0, 0.0, P["shadow_tris"], 0.2, height, reach, ao_floor=P["ao_floor"])
    print(f"bloom_oak_shadow: body {s_blob}, total {sh.tri_count()} tris")
    out["shadow"] = sh
    return out


OAK_PLAN = {"asset": "bloom_oak", "kind": "tree_oak", "budget_tris": [1500, 8000], "ground": {"sink_min": 0.1, "sink_max": 1.3},
            "thresholds": {"bbox_tol": 0.35},
            "parts": [{"name": "wood", "attach": "ground", "tol": 0.5, "flat_ok": False, "islands": [1, 400], "open": True, "allow_primitive": True, "center": [0, 0, 6.0], "size": [14, 14, 12]},
                      {"name": "body", "attach": "free", "open": True, "tol": 0.35, "islands": [1, 12], "center": [0, 0, 9.3], "size": [13.5, 12.0, 6.0], "allow_primitive": True, "flat_ok": False},
                      {"name": "cards", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "allow_primitive": True, "center": [0, 0, 8.0], "size": [15.5, 15.5, 9.0], "tol": 0.3}]}


def split_for_report(geo):
    """Part objects (wood, body, cards) from a mesh's slots, for the report and the rig."""
    names = {0: "wood", 1: "cards", 2: "body"}
    if len(geo.materials) > 3:
        names[3] = "skirt"
    if len(geo.materials) > 4:
        names[4] = "flowers"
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
             rim_spacing=0.5, rim_size=(0.42, 0.62), far_rim_spacing=0.95, far_rim_size=(0.5, 0.7), skirt=14, far_skirt=7, r_max=1.66, name="bloom_bush_round",
             # unequal mounds with valleys between them: one big, one tall, three small, not a ball with dents
             lobes=(((0.22, 0.1, 0.72), (0.84, 0.76, 0.68), 0.2),
                    ((-0.52, 0.38, 1.28), (0.52, 0.5, 0.46), 0.8),
                    ((0.34, -0.84, 0.42), (0.44, 0.38, 0.34), 0.45),
                    ((-0.86, -0.3, 0.48), (0.38, 0.42, 0.34), 0.62),
                    ((0.76, 0.55, 1.14), (0.3, 0.28, 0.26), 0.05)))
    P.update(kw)
    rng = np.random.default_rng(seed)
    lobes = [vl.Lobe(*L) for L in P["lobes"]]
    for L in lobes:
        vl.add_bumps(L, rng, 5, frac=(0.25, 0.48))
    field = vl.LobeField(lobes, k_union=0.1, k_bump=0.1, underside=0.8, under_k=0.14, wobble=(0.05, 2.1, 0.0), crown_grad=0.16, seed=seed)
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
    grads = dict(ao_floor=P["ao_floor"], roll=0.7, tuft=0.16, lobe_grad=0.26, up_bias=0.42, n_jit=0.32, under_keep=0.85, crease=(0.3, 0.3))
    slots = ["bark", "leaves", "leaves_blob", "skirt"] + (["flowers"] if "flowers" in P else [])

    # (wave 1b: the blossom gathers in a few sprays on the sunny side, not spread evenly over half the bush: spread out, it read as spots)
    groups = []
    if "flowers" in P:
        rg = np.random.default_rng(seed + 77)
        lo_, hi_ = field.bbox(0.1)
        S_ = field.surface_points(4000, lo_, hi_, rg)
        S_ = S_[(S_[:, 2] > 0.5) & (S_[:, 0] * 0.8 + S_[:, 1] * 0.5 > -0.4)]
        for i in rg.permutation(len(S_)):
            if len(groups) >= P.get("flower_groups", 4):
                break
            if all(np.linalg.norm(S_[i] - g[0]) > 0.95 for g in groups):
                groups.append((S_[i], float(rg.uniform(0.38, 0.55))))

    def drift(Q):
        if not groups:
            return (Q[:, 0] * 0.8 + Q[:, 1] * 0.5 + np.sin(Q[:, 0] * 2.1 + 0.7) * 0.5 > -0.25) & (Q[:, 2] > 0.45)
        return np.any([np.linalg.norm(Q - c, axis=1) < r for c, r in groups], axis=0)

    def add_flowers(geo, sp, sz, sd):
        if "flowers" not in P:
            return 0
        fg = {**grads, "lobe_grad": 0.1, "ao_floor": 0.72}
        return vl.add_cards(geo, field, 4, sp, sz, 0.08, height, reach, seed + sd, where=drift, **fg)
    near = vl.GeoX(slots)
    vt.build_bark(near, tree.nodes, 0, height, reach, 0.0095, wc, bark_tile=0.4, flare=0.2, rng=r, sides_for=lambda x: 4 if x > 0.03 else 3, ao_floor=0.25)
    w = near.tri_count()
    nb = vl.add_blob(near, field, 2, P["inset"], P["blob_tris"], 0.075, height, reach, ao_floor=0.4)
    nc = vl.add_cards(near, field, 1, P["spacing"], P["size"], 0.0, height, reach, seed + 100, **grads)
    nc += vl.add_cards(near, field, 1, P["rim_spacing"], P["rim_size"], 0.27, height, reach, seed + 300, rim_only=True, **grads)
    ns = vl.add_skirt(near, field, 3, P["skirt"], height, seed + 500, P["r_max"], size=(0.55, 0.85), rise=(0.4, 0.62))
    nc += add_flowers(near, P.get("flower_spacing", 0.0), P.get("flower_size"), 700)
    print(f"{P['name']}: wood {w}, body {nb}, {nc} cards, skirt {ns}, total {near.tri_count()} tris")
    far = vl.GeoX(slots)
    fb = vl.add_blob(far, field, 2, P["inset"], P["far_blob_tris"], 0.14, height, reach, ao_floor=0.4)
    fc = vl.add_cards(far, field, 1, P["far_spacing"], P["far_size"], 0.0, height, reach, seed + 200, **grads)
    fc += vl.add_cards(far, field, 1, P["far_rim_spacing"], P["far_rim_size"], 0.27, height, reach, seed + 400, rim_only=True, **grads)
    fs = vl.add_skirt(far, field, 3, P["far_skirt"], height, seed + 600, P["r_max"], size=(0.7, 1.0), rise=(0.4, 0.62))
    fc += add_flowers(far, P.get("flower_far_spacing", 0.0), P.get("flower_far_size"), 800)
    print(f"{P['name']}_far: body {fb}, {fc} cards, skirt {fs}, total {far.tri_count()} tris")
    sh = vl.GeoX(["shadow"])
    sb = vl.add_blob(sh, field, 0, 0.05, P["shadow_tris"], 0.14, height, reach, ao_floor=P["ao_floor"])
    print(f"{P['name']}_shadow: total {sh.tri_count()} tris")
    return {"near": near, "far": far, "shadow": sh, "field": field}


BUSH_PLAN = {"asset": "bloom_bush_round", "kind": "bush", "budget_tris": [120, 1500], "ground": {"sink_min": 0.0, "sink_max": 0.4},
             "thresholds": {"bbox_tol": 0.35},
             "parts": [{"name": "wood", "attach": "ground", "tol": 0.8, "islands": [1, 40], "open": True, "allow_primitive": True, "center": [0, 0, 0.5], "size": [2.0, 2.0, 1.4]},
                       {"name": "skirt", "attach": "free", "open": True, "islands": [1, 999], "flat_ok": True, "allow_primitive": True, "center": [0, 0, 0.25], "size": [3.2, 3.2, 0.7], "tol": 0.5},
                       {"name": "body", "attach": "free", "tol": 0.4, "islands": [1, 4], "center": [0, 0, 1.0], "size": [1.8, 1.3, 1.2], "allow_primitive": True},
                       {"name": "cards", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "allow_primitive": True, "center": [0, 0, 1.0], "size": [3.2, 3.2, 2.1], "tol": 0.4}]}


# The wide flowering shrub (art/inbox/vegetation_r_bushwide_turnaround): low uneven mounds that run into each other, one side longer. Old footprint 1.62 / 2.21.
BUSHWIDE = dict(name="bloom_bush_wide", flowers=True, flower_groups=4, flower_spacing=0.2, flower_size=(0.2, 0.34), flower_far_spacing=0.42, flower_far_size=(0.36, 0.56), r_max=2.1, spacing=0.5, size=(0.66, 1.02), far_spacing=0.72, far_size=(0.9, 1.25), rim_spacing=0.55, rim_size=(0.42, 0.62), far_rim_spacing=1.1, far_rim_size=(0.55, 0.8),
                skirt=16, far_skirt=8, blob_tris=190, far_blob_tris=56, shadow_tris=70,
                lobes=(((0.3, 0.05, 0.54), (1.04, 0.85, 0.5), 0.2),
                       ((-0.75, 0.28, 0.47), (0.74, 0.68, 0.42), 0.75),
                       ((1.12, -0.38, 0.36), (0.56, 0.47, 0.32), 0.45),
                       ((-0.18, -0.7, 0.4), (0.54, 0.45, 0.32), 0.6),
                       ((-1.3, -0.25, 0.27), (0.43, 0.38, 0.24), 0.1),
                       ((0.13, 0.55, 0.84), (0.44, 0.38, 0.27), 0.9)))

BUSHWIDE_PLAN = {**BUSH_PLAN, "asset": "bloom_bush_wide", "ground": {"sink_min": 0.0, "sink_max": 0.5}, "parts": [
    {"name": "wood", "attach": "ground", "tol": 0.9, "islands": [1, 40], "open": True, "allow_primitive": True, "center": [0, 0, 0.4], "size": [2.4, 2.2, 1.0]},
    {"name": "skirt", "attach": "free", "open": True, "islands": [1, 999], "flat_ok": True, "allow_primitive": True, "center": [0, 0, 0.25], "size": [4.2, 3.6, 0.7], "tol": 0.5},
    {"name": "body", "attach": "free", "open": True, "tol": 0.5, "islands": [1, 6], "center": [0, 0, 0.55], "size": [2.6, 1.6, 0.45], "allow_primitive": True},
    {"name": "cards", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "allow_primitive": True, "center": [0, 0, 0.7], "size": [4.3, 3.6, 1.6], "tol": 0.45},
    {"name": "flowers", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "allow_primitive": True, "center": [0.4, 0.2, 0.75], "size": [3.0, 2.2, 1.0], "tol": 0.7}]}


def run_shrub(key, seed, P, plan, concept=None):
    vc.reset()
    built = build_bush(seed, **P)
    export_geo(built["near"], P["name"])
    export_geo(built["far"], P["name"] + "_far")
    export_geo(built["shadow"], P["name"] + "_shadow")
    if "sheet" in OPTS:
        os.makedirs(OUT, exist_ok=True)
        parts = split_for_report(built["near"])
        rep = report.check(parts, plan, out=os.path.join(OUT, key + "_report.json"))
        rig.critique_sheet([o for o in parts if o["part"] != "skirt"], os.path.join(OUT, key + "_sheet.png"), P["name"].upper(), concept=concept and os.path.join(lib.ROOT, concept), report=rep, rubric=rig.RUBRICS["vegetation"], fast="fast" in OPTS)
    return built


def run_bushwide():
    return run_shrub("bushwide", 37, BUSHWIDE, BUSHWIDE_PLAN, "art/inbox/vegetation_r_bushwide_turnaround/vegetation_r_bushwide_turnaround.png")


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


# ---------------------------------------------------------------- the rollout: other trees on the oak's recipe

def stem_line(tree, parent, base, lean, top_z, n=9, wander=0.25, seed=0, z0=-0.9):
    """A trunk from below the ground to top_z. base (x, y) at the ground, lean (x, y) is the offset at the top."""
    pts = []
    for i in range(n + 1):
        t = i / n
        z = vc.lerp(z0, top_z, t)
        k = max(0.0, (z - z0) / (top_z - z0))
        o = Vector((math.sin(t * 3.6 + seed), math.cos(t * 2.9 + seed), 0)) * wander * t
        pts.append(Vector((base[0] + lean[0] * k * k + o.x, base[1] + lean[1] * k * k + o.y, z)))
    return vl.polyline(tree, parent, pts), len(pts)


def species_skeleton(S, seed):
    """One or more stems from one point underground, a great limb per group of pads, a branch per pad, a fan of twigs through it. Returns the tree, with `stems` = (first node index, node count, stem spec)."""
    rng = random.Random(seed)
    tree = vl.Tree()
    root = vl.polyline(tree, None, [(0.0, 0.0, -1.1)])
    tree.stems = []
    tops = []
    for sp in S["stems"]:
        i0 = len(tree.nodes)
        top, n = stem_line(tree, root, sp["base"], sp["lean"], sp["top"], wander=sp.get("wander", 0.25), seed=seed + i0)
        tree.stems.append((i0, n, sp))
        tops.append(top)
    kxy, kz, z0 = S.get("pad_k", (1.0, 1.0, 0.0))
    tree.pads = [((c[0] * kxy, c[1] * kxy, z0 + (c[2] - z0) * kz), (r[0] * kxy, r[1] * kxy), th * kz, g) for c, r, th, g in S["pads"]]
    for g, st in enumerate(S["limbs"]):
        mine = [q for q in tree.pads if q[3] == g]
        if not mine:
            continue
        top = tops[st]
        cen = sum((Vector(q[0]) for q in mine), Vector()) / len(mine)
        if S.get("limb_on_stem"):
            # (a birch: branches leave its stem all the way up, each below the mass it feeds; the last group goes on from the stem's top)
            i0, n, _ = tree.stems[st]
            on = [q for q in tree.nodes[i0:i0 + n] if q.p.z < cen.z - S.get("limb_drop", 1.0)]
            if on:
                top = on[-1]
        target = top.p.lerp(Vector((cen.x, cen.y, cen.z - S.get("limb_drop", 1.0))), S.get("limb_len", 0.5))
        limb = curve_branch(tree, top, target, rng, step=S.get("limb_step", 0.5), s_amp=S.get("limb_s", 0.1), rise=S.get("limb_rise", 0.85), out=S.get("limb_out", 0.5))
        mine.sort(key=lambda q: q[0][2])
        for j, (c, r, th, _) in enumerate(mine):
            c = Vector(c)
            at = limb[min(len(limb) - 1, max(1, int(len(limb) * (0.5 + 0.5 * (j + 1) / len(mine))) - 1))]
            under = c - Vector((0, 0, th * 0.12)) - (c - top.p).normalized() * 0.3
            br = curve_branch(tree, at, under, rng, step=0.4, s_amp=S.get("branch_s", 0.12), rise=0.5, out=0.65)
            count = max(S.get("twigs_min", 4), round(r[0] * r[1] * S.get("twigs", 0.42)))
            a0 = rng.uniform(0, math.tau)
            for k in range(count):
                ang = a0 + (k + rng.uniform(-0.3, 0.3)) * math.tau / count
                rad = rng.uniform(0.45, 0.85)
                end = c + Vector((math.cos(ang) * r[0] * rad, math.sin(ang) * r[1] * rad, rng.uniform(-0.3, 0.4) * th))
                at2 = br[min(len(br) - 1, int(len(br) * (0.45 + 0.55 * (k + rng.random()) / count)))]
                tw = curve_branch(tree, at2, end, rng, step=0.4, s_amp=0.08, rise=0.25, out=0.9)
                tree.tips.append(tw[-1].p.copy())
    return tree


def species_skin(tree, S, seed):
    """As oak_skin, from a table: stems with a radius profile and optional sinews, roots per stem, limbs as one surface."""
    rng = random.Random(seed + 31)
    P = np.array([tuple(n.p) for n in tree.nodes], np.float32)
    lo = np.minimum(P.min(0) - 0.3, (-3.6, -3.6, -1.25))
    hi = np.maximum(P.max(0) + 0.5, (3.6, 3.6, 1.0))
    skin = vl.WoodSkin(lo, hi, S.get("voxel", 0.045))
    stem_nodes = set()
    for i0, n, sp in tree.stems:
        nodes = tree.nodes[i0:i0 + n]
        stem_nodes.update(id(q) for q in nodes)
        tp = np.array([tuple(q.p) for q in nodes], np.float32)
        r_foot, r_top = sp["r"]
        z_top = float(tp[-1][2])

        def stem_r(z, r_foot=r_foot, r_top=r_top, z_top=z_top):
            return vc.lerp(r_foot, r_top, min(max(z, 0.0) / z_top, 1.0) ** 0.5)
        tr = np.array([stem_r(float(p[2])) for p in tp], np.float32)
        tp2, tr2 = vl.chaikin(tp, tr)
        skin.add(tp2, tr2 * sp.get("core", 0.9), 0.14, core=True)
        n_s = sp.get("sinews", 0)
        twist = rng.choice((-1, 1)) * sp.get("twist", 1.2)
        a0 = rng.uniform(0, math.tau)
        for k in range(sp.get("roots", 5)):
            a = a0 + (k + rng.uniform(-0.2, 0.2)) * math.tau / sp.get("roots", 5)
            size = rng.uniform(*sp.get("sinew_size", (0.34, 0.5)))
            up, ur = [], []
            z_hi = sp.get("sinew_top", z_top * 0.6)
            for j in range(14):
                t = j / 13
                z = vc.lerp(0.5, z_hi, t)
                c = np.array([np.interp(z, tp[:, 2], tp[:, c_]) for c_ in range(3)])
                R = stem_r(z)
                an = a + twist * t * 1.5
                up.append((c[0] + math.cos(an) * R * 0.7, c[1] + math.sin(an) * R * 0.7, z))
                ur.append(R * size * (1.0 if t < 0.5 else vc.lerp(1.0, 0.1, (t - 0.5) / 0.5)))
            if k < n_s or n_s == 0:  # (n_s < 0: no sinews, a smooth stem)
                skin.add(np.array(up, np.float32), np.array(ur, np.float32), sp.get("sinew_k", 0.1))
            # the root: drops off the sinew's foot and runs out, half buried, thinning, and dives
            L = rng.uniform(*sp.get("root_len", (1.0, 1.8)))
            s0 = Vector(up[0])
            root_a = a - 0.25 * twist
            wander = rng.uniform(-0.7, 0.7)
            rp, rr = [tuple(s0)], [ur[0]]
            for j in range(1, 15):
                t = j / 14
                rho = stem_r(0.0) * 0.85 + L * t ** 1.2
                an = root_a + wander * t * t
                r_ = vc.lerp(ur[0] * 1.2, sp.get("root_tip", 0.05), t ** 0.6) * (1.0 + 0.12 * math.sin(t * 13.0 + k * 2.1))
                z = s0.z * (1.0 - t) ** 2.6 + r_ * 0.3 - 0.5 * vc.smoothstep(0.55, 1.0, t)
                f = (1 - t) ** 2
                rp.append((s0.x * f + (nodes[1].p.x + math.cos(an) * rho) * (1 - f), s0.y * f + (nodes[1].p.y + math.sin(an) * rho) * (1 - f), z))
                rr.append(r_)
            skin.add(np.array(rp, np.float32), np.array(rr, np.float32), sp.get("root_k", 0.18), core=True)
            fp = [(p_[0], p_[1], p_[2] + rr[i] * 0.75) for i, p_ in enumerate(rp[:8])]
            skin.add(np.array(fp, np.float32), np.array(rr[:8], np.float32) * 0.6, sp.get("fin_k", 0.24))
    skin_min = S.get("skin_min", 0.08)
    for ch in sorted(vt.chains(tree.nodes[0], skin_min), key=lambda c: -c[min(1, len(c) - 1)].r):
        keep = vl.skin_nodes(ch, skin_min, min_len=S.get("min_len", 0.6))
        pts, rad = [tuple(q.p) for q in ch[:keep]], [q.r for q in ch[:keep]]
        drop = sum(1 for q in ch[:keep] if id(q) in stem_nodes or q.parent is None)
        if drop:
            pts, rad = pts[max(drop - 1, 0):], rad[max(drop - 1, 0):]
        if len(pts) < 2:
            continue
        rad[0] = rad[1]
        pts = np.array(pts, np.float32)
        for _ in range(3):
            if len(pts) > 3:
                pts[1:-1] = (pts[:-2] + pts[1:-1] * 2.0 + pts[2:]) * 0.25
        pts, rad = vl.chaikin(pts, np.array(rad, np.float32))
        n_t = min(6, len(rad) - 1)
        rad[-n_t:] *= np.linspace(1.0, 0.38, n_t, dtype=np.float32)
        r0 = float(rad[0])
        skin.add(pts, rad, min(0.3, S.get("fork_k", 0.14) + r0 * 0.3), core=True)
        if r0 > S.get("limb_sinew", 9.0):
            T, n1, n2, s_ = vl._chain_frames(pts)
            ph = rng.uniform(0, math.tau)
            tw = rng.choice((-1, 1)) * rng.uniform(0.75, 1.1) / max(r0 * 2.2, 0.5)
            for k in range(3):
                a = ph + k * math.tau / 3 + s_ * tw
                off = (n1 * np.cos(a)[:, None] + n2 * np.sin(a)[:, None]) * (rad * 0.62)[:, None]
                skin.add(pts + off, rad * rng.uniform(0.42, 0.56), 0.08)
    return skin


def build_species(name, seed=None, **kw):
    """The oak's recipe from a SPECIES entry. Returns {"near", "far", "shadow", "field", "tree"}."""
    S = {**SPECIES[name], **kw}
    seed = S.get("seed", 21) if seed is None else seed
    tree = species_skeleton(S, seed)
    lobes = [vl.Lobe(tuple(c), (r[0], r[1], th), float(np.random.default_rng(seed + i).uniform(0, 1))) for i, (c, r, th, _) in enumerate(tree.pads)]
    rngb = np.random.default_rng(seed + 5)
    for L in lobes:
        vl.add_bumps(L, rngb, max(2, round(S.get("bumps", 7) * float(L.r[:2].mean()) / 3.6)), frac=S.get("bump_frac", (0.2, 0.46)))
    field = vl.LobeField(lobes, seed=seed, **S["field"])
    radii_with_taper(tree, S.get("base_r", 0.4), exponent=S.get("pipe", 2.1), gain=S.get("gain", 0.06), tip_r=S.get("tip_r", 0.012))
    fixed = {id(q) for i0, c_, _ in tree.stems for q in tree.nodes[i0:i0 + c_]}
    for n in tree.nodes:
        if n.parent is not None and id(n) not in fixed:
            n.p = n.p + noise.noise_vector(n.p * 0.5 + Vector((seed * 3.1, seed * 1.7, 0.0))) * S.get("wander", 0.2)
    height, reach = S["sway"]
    inset = S["inset"]
    if S.get("prune", True):
        prune_hidden(tree, field, inset)
    wc = vl.WoodCrown(field, under=S.get("under", 0.5))
    skin = species_skin(tree, S, seed)

    def sides(r):
        return 7 if r > 0.16 else 5 if r > 0.1 else 4 if r > 0.05 else 3

    def wood(geo, tris, twigs):
        vl.add_skin(geo, skin, 0, tris, height, reach, wc, cut_below=-0.8, floor_z=-0.9, tile=S.get("bark_tile", 0.6))
        if twigs:
            vl.build_wood(geo, tree.nodes, 0, height, reach, S.get("wood_min", 0.03), wc, random.Random(seed * 7), sides, flare=0.0, ridges=0.0, collar=0.0, skin_min=S.get("skin_min", 0.08), bark_tile=S.get("bark_tile", 0.6))

    GR = dict(ao_floor=S.get("ao_floor", 0.46), lobe_grad=S.get("lobe_grad", 0.22), lobe_mix=S.get("lobe_mix", 0.2), crease=S.get("crease", (0.9, 0.45)), project=S.get("project", 0.5), phase_jit=S.get("phase_jit", 0.05), edge_ao=1.0, roll=S.get("roll", 0.45))
    cards = S["cards"]
    level = S.get("level", -0.25)
    rim_level = S.get("rim_level", 0.15)
    slots = ["bark", "leaves", "leaves_blob"] + (["skirt"] if "second" in S else [])  # ("skirt": the fourth slot, whatever it holds)
    second = S.get("second")

    def add_second(geo, sp, sz, sd):
        if second:
            return vl.add_cards(geo, field, 3, sp, sz, level + second.get("dl", 0.1), height, reach, seed + sd, tuft=0.05, n_jit=0.03, where=second["where"], **GR)
        return 0
    near = vl.GeoX(slots)
    wood(near, S["skin_tris"][0], True)
    w = near.tri_count()
    nb = vl.add_blob(near, field, 2, inset, S["blob_tris"][0], S.get("blob_voxel", 0.16), height, reach, ao_floor=S.get("ao_floor", 0.46) + 0.1, lobe_grad=S.get("lobe_grad", 0.22), crease=S.get("crease", (0.9, 0.45)))
    nc = vl.add_cards(near, field, 1, cards["spacing"], cards["size"], level, height, reach, seed + 100, tuft=S.get("tuft", 0.06), n_jit=S.get("n_jit", 0.03), under_keep=S.get("under_keep", 0.7), **GR)
    nc += vl.add_cards(near, field, 1, cards["rim_spacing"], cards["rim_size"], rim_level, height, reach, seed + 300, tuft=0.05, n_jit=0.03, rim_only=True, **GR)
    nc += add_second(near, second["spacing"], second["size"], 500) if second else 0
    for i_, sh_ in enumerate(S.get("shells", ())):  # (cards inside the crown too: a loose cloud with sky through it, not a shell)
        nc += vl.add_cards(near, field, 1, sh_["spacing"], sh_["size"], sh_["level"], height, reach, seed + 700 + i_, tuft=0.04, n_jit=0.05, **GR)
    print(f"{S['id']}: wood {w}, body {nb}, {nc} cards, total {near.tri_count()} tris")
    far = vl.GeoX(slots)
    wood(far, S["skin_tris"][1], False)
    w = far.tri_count()
    fb = vl.add_blob(far, field, 2, inset - 0.05, S["blob_tris"][1], S.get("blob_voxel", 0.16) * 1.5, height, reach, ao_floor=S.get("ao_floor", 0.46) + 0.1, lobe_grad=S.get("lobe_grad", 0.22), crease=S.get("crease", (0.9, 0.45)))
    fc = vl.add_cards(far, field, 1, cards["far_spacing"], cards["far_size"], level, height, reach, seed + 200, under_keep_far=True, tuft=S.get("tuft", 0.06), n_jit=S.get("n_jit", 0.03), **GR)
    fc += vl.add_cards(far, field, 1, cards["far_rim_spacing"], cards["far_rim_size"], rim_level, height, reach, seed + 400, tuft=0.05, n_jit=0.03, rim_only=True, **GR)
    fc += add_second(far, second["far_spacing"], second["far_size"], 600) if second else 0
    for i_, sh_ in enumerate(S.get("shells", ())):
        fc += vl.add_cards(far, field, 1, sh_["far_spacing"], sh_["far_size"], sh_["level"], height, reach, seed + 800 + i_, tuft=0.04, n_jit=0.05, **GR)
    print(f"{S['id']}_far: wood {w}, body {fb}, {fc} cards, total {far.tri_count()} tris")
    sh = vl.GeoX(["shadow"])
    wood(sh, S["skin_tris"][2], False)
    sb = vl.add_blob(sh, field, 0, S.get("shadow_inset", 0.0), S["blob_tris"][2], S.get("blob_voxel", 0.16), height, reach, ao_floor=0.5)
    print(f"{S['id']}_shadow: body {sb}, total {sh.tri_count()} tris")
    return {"near": near, "far": far, "shadow": sh, "field": field, "tree": tree}


def run_species(name):
    vc.reset()
    S = SPECIES[name]
    built = build_species(name, OPTS.get("seed") and int(OPTS["seed"]))
    export_geo(built["near"], S["id"])
    export_geo(built["far"], S["id"] + "_far")
    export_geo(built["shadow"], S["id"] + "_shadow")
    if "sheet" in OPTS:
        os.makedirs(OUT, exist_ok=True)
        parts = split_for_report(built["near"])
        rep = report.check(parts, S["plan"], out=os.path.join(OUT, name + "_report.json"))
        concept = S.get("concept")
        rig.critique_sheet(parts, os.path.join(OUT, name + "_sheet.png"), S["id"].upper(), concept=concept and os.path.join(lib.ROOT, concept), report=rep, rubric=rig.RUBRICS["vegetation"], fast="fast" in OPTS)
    return built


# The beech (art/inbox/vegetation_r_beech_turnaround): a tall asymmetric egg on a clean pale trunk, forking high. Old footprint 9.91 / 4.72.
def tree_plan(asset, kind, wood_c, wood_s, body_c, body_s, cards_c, cards_s, budget=(800, 6000), islands_body=(1, 12), second=None):
    extra = [{"name": "skirt", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "allow_primitive": True, "center": list(second[0]), "size": list(second[1]), "tol": 0.7}] if second else []
    return {"asset": asset, "kind": kind, "budget_tris": list(budget), "ground": {"sink_min": 0.05, "sink_max": 1.3}, "thresholds": {"bbox_tol": 0.35},
            "parts": [{"name": "wood", "attach": "ground", "tol": 0.6, "flat_ok": False, "islands": [1, 400], "open": True, "allow_primitive": True, "center": list(wood_c), "size": list(wood_s)},
                      {"name": "body", "attach": "free", "open": True, "tol": 0.45, "islands": list(islands_body), "center": list(body_c), "size": list(body_s), "allow_primitive": True, "flat_ok": False},
                      {"name": "cards", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True, "allow_primitive": True, "center": list(cards_c), "size": list(cards_s), "tol": 0.4}] + extra}


SPECIES = {
    "beech": dict(
        id="bloom_beech", seed=23, concept="art/inbox/vegetation_r_beech_turnaround/vegetation_r_beech_turnaround.png",
        stems=[dict(base=(0.0, 0.0), lean=(0.22, -0.12), top=3.3, r=(0.42, 0.27), core=0.95, sinews=0, roots=6, sinew_size=(0.3, 0.42), sinew_top=1.7, twist=0.35, root_len=(0.7, 1.4), root_tip=0.05, fin_k=0.2, wander=0.08)],
        limbs=[0, 0, 0],
        # (narrower than its 5% contract, 3.95 against 4.72 m, on purpose: the concept's slim egg is what tells it from the oak beside it, and narrower can't collide with anything)
        pads=(((0.1, 0.2, 6.5), (2.25, 2.1), 2.7, 0),
              ((-1.35, -0.8, 5.0), (1.9, 1.75), 1.3, 1),
              ((1.4, -0.7, 5.8), (1.5, 1.4), 1.3, 2),
              ((0.5, 1.6, 4.95), (1.6, 1.5), 1.1, 2),
              ((-0.5, 0.6, 8.0), (1.3, 1.25), 1.15, 0),
              ((1.05, 0.45, 7.65), (1.0, 0.95), 0.85, 0),
              ((-1.75, 1.0, 6.5), (1.1, 1.15), 1.0, 1),
              ((-2.75, -0.55, 5.1), (0.95, 0.85), 0.7, 1),
              ((2.75, -0.2, 4.75), (0.85, 0.75), 0.6, 2),
              ((-0.7, -2.45, 6.1), (0.8, 0.75), 0.65, 1)),
        limb_step=0.45, limb_len=0.55, limb_rise=1.0, limb_out=0.3, limb_s=0.06, branch_s=0.08,
        field=dict(k_union=0.6, k_bump=0.5, underside=0.82, under_k=0.55, wobble=(0.24, 0.8, 0.0), crown_grad=0.22, hollow=((0.1, 0.0, 2.2), (2.5, 2.5, 2.7), 0.6)),
        sway=(9.6, 4.6), base_r=0.3, gain=0.05, inset=0.65, wood_min=0.035, skin_min=0.075, voxel=0.04, under=0.55, bark_tile=0.6,
        cards=dict(spacing=1.08, size=(1.9, 2.8), far_spacing=1.75, far_size=(2.6, 3.6), rim_spacing=1.35, rim_size=(1.1, 1.6), far_rim_spacing=2.2, far_rim_size=(1.6, 2.2)),
        rim_level=0.3, n_jit=0.14, tuft=0.12, lobe_mix=0.4, phase_jit=0.14, skin_tris=(1000, 200, 90), blob_tris=(480, 130, 480), blob_voxel=0.12,
        plan=tree_plan("bloom_beech", "tree_oak", (0, 0, 3.8), (6, 6, 7.5), (0, 0, 6.5), (7.5, 7.0, 6.0), (0, 0, 6.2), (9.5, 9.5, 7.5), budget=(1000, 6000))),
}


if __name__ == "__main__":
    if "oak" in WHICH:
        run_oak()
    if "bush" in WHICH:
        run_bush()
    if "bushwide" in WHICH:
        run_bushwide()
    for _sp in SPECIES:
        if _sp in WHICH:
            run_species(_sp)
