"""The crag the head rests on, after art/inbox/stone_r_crag: a hill's worth of bedrock in long broad slabs, tilted, stepping up behind the head (stone rollout). It keeps site_crag.py's envelope, so the head still sits on the hill, and cuts it into beds.

    & $blender -b --factory-startup --python-exit-code 1 --python art\\blender\\sites\\site_crag_premium.py -- [--stage=form|full] [--voxel=0.12] [--ship]

Each bed is a prism of the envelope along the bedding's normal, so it has a flat tread and a steep riser. It stands out or back from the envelope by its own amount, block by block along the strike, and big joints run across it. Large forms only: from far away it's five or six masses and the dark lines between them.
Outputs in game/assets/models/sites: site_crag.glb, site_crag_n.png, site_crag_mask.png (R 0, G AO, B cavity, A 0), site_crag_mask2.png (R ledges, G ochre, B edge wear).
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in ARGV)
_keep = sys.argv
sys.argv = sys.argv[:1]     # (site_crag.py reads its own arguments at import)

import numpy as np  # noqa: E402

import lib  # noqa: E402
from lib import export, img, rig, sdf, shapes  # noqa: E402

import rocks_chisel as rc  # noqa: E402
from rocks_chisel import cmax, smoothstep, unit  # noqa: E402
import rocks_premium_build as rb  # noqa: E402
import site_common as sc  # noqa: E402
import site_crag as old  # noqa: E402

sys.argv = _keep
OUT = os.path.join(lib.ROOT, "build/stone/sites/site_crag")
NZ = sc.Noise(77)
N = unit((0.2, -0.3, 1.0))                                  # the bedding's normal: the slabs tilt down toward where the face looks, and a little to one side
S = unit(np.cross(N, (0.0, 0.0, 1.0)))                      # along the strike
T = unit(np.cross(N, S))
_rng = np.random.RandomState(12)
_b = [-60.0]
while _b[-1] < 30.0:
    _b.append(_b[-1] + float(_rng.uniform(1.5, 4.2)))
B = np.array(_b, np.float32)                                # bed boundaries along N: uneven
PH = _rng.uniform(0, 40.0, len(B)).astype(np.float32)       # per bed: where its joints fall,
LN = _rng.uniform(11.0, 24.0, len(B)).astype(np.float32)    # how long its blocks are,
BIAS = _rng.uniform(-0.2, 1.0, len(B)).astype(np.float32)   # and how far it stands out as a whole
LO = np.array([-46.0, -24.0, -40.0], np.float32)
STEP = 0.9
_grid = None


def hash1(i):
    return np.modf(np.sin(i * 12.9898 + 4.1) * 43758.5453)[0] % 1.0


def envelope(P):
    """site_crag.py's mass, from a coarse grid: it's sampled three times per voxel, and it's smooth."""
    global _grid
    if _grid is None:
        hi = np.array([46.0, 58.0, 14.0], np.float32)
        n = np.ceil((hi - LO) / STEP).astype(int) + 1
        X, Y, Z = np.meshgrid(*[LO[k] + np.arange(n[k], dtype=np.float32) * STEP for k in range(3)], indexing="ij")
        _grid = old.mass(np.stack([X.ravel(), Y.ravel(), Z.ravel()], 1)).reshape(n).astype(np.float32)
    f = (P - LO) / STEP
    i = np.clip(np.floor(f).astype(np.int32), 0, np.array(_grid.shape) - 2)
    t = np.clip(f - i, 0.0, 1.0)
    g = _grid
    c = [g[i[:, 0] + a, i[:, 1] + b, i[:, 2] + d] for a in (0, 1) for b in (0, 1) for d in (0, 1)]
    x0 = [c[k] * (1 - t[:, 2]) + c[k + 1] * t[:, 2] for k in (0, 2, 4, 6)]
    y0 = [x0[k] * (1 - t[:, 1]) + x0[k + 1] * t[:, 1] for k in (0, 2)]
    return y0[0] * (1 - t[:, 0]) + y0[1] * t[:, 0]


def bed_field(P, t, k, guard):
    """Distance to bed k at each point: a prism of the envelope, set out or back block by block."""
    k = np.clip(k, 0, len(B) - 2)
    b0, b1 = B[k], B[k + 1]
    q = P - N[None, :] * (t - b1)[:, None]
    s = (P @ S) + 1.6 * np.sin((P @ T) * 0.11 + k * 1.3) + PH[k]
    cell = np.floor(s / LN[k])
    h = hash1(cell * 7.3 + k * 3.1)
    out = (BIAS[k] + 2.4 * (h - 0.4)) * guard
    e = envelope(q) - out
    return cmax(cmax(e, t - b1, 0.22), b0 - t, 0.05), cell, k


# The slabs, by hand, as in the concept: long broad beds rising behind the head in a stair, their treads tilted toward the face, stepping out diagonally. (row: distance back along F of its front edge, tread height there, [(start along L, end along L, how far it stands proud)])
F = unit((0.26, 1.0, 0.0))
L = unit(np.cross((0.0, 0.0, 1.0), F))
NS = unit((0.04, -0.13, 1.0))
# (The first try had even rows and spans out to +-44 m, each ending in a wall: a ziggurat with the head sitting in it. The rows are uneven now and the hill's own outline trims them, see primary().)
ROWS = [
    (-9.0, -3.0, [(-40.0, -13.5, 0.0), (12.0, 36.0, 0.5)]),
    (-3.5, -0.9, [(-36.0, -17.0, 0.9), (-17.0, -11.5, -0.3), (13.0, 25.0, 0.0), (25.0, 40.0, 0.8)]),
    (5.0, 0.8, [(-40.0, -22.0, -0.2), (-22.0, -11.5, 0.7), (11.0, 40.0, 0.4)]),
    (9.5, 3.4, [(-30.0, -12.0, 0.1), (12.0, 19.0, 1.0)]),
    (15.5, 4.2, [(-40.0, -14.0, 0.6), (-14.0, 11.0, 0.0), (19.0, 40.0, -0.3)]),
    (19.0, 7.0, [(-22.0, 5.0, 0.0), (5.0, 24.0, 0.9)]),
    (27.0, 7.8, [(-30.0, -8.0, 0.8), (-8.0, 30.0, 0.0)]),
]
BLOCKS = []


def _plane(n, through, c=None):
    nn = unit(n)
    h = float(nn @ np.asarray(through, np.float32))
    return (nn, h) if c is None else (nn, h, c)


def _sub_spans(rng, spans):
    """Stone wave 2: each hand-placed span breaks into long slabs 10-22 m along the strike (the concept's: few cross joints), each standing out or back a little, and some carry a thinner bed on the back of their tread
    (a step across it). Whole spans as single blocks left big smooth planes behind the head (wave 1)."""
    out = []
    for l0, l1, proud in spans:
        a = l0
        while a < l1 - 0.5:
            b = min(a + rng.uniform(10.0, 22.0), l1)
            if l1 - b < 5.0:
                b = l1
            out.append((a, b, proud + rng.uniform(-0.18, 0.18), 0.0))
            if rng.uniform() < 0.4 and b - a > 6.0:
                # a thinner bed left on the back of the tread: from 1.5-4.5 m back, 0.35-0.8 m up, not the block's full length
                s0 = a + rng.uniform(0.0, 0.3) * (b - a)
                s1 = b - rng.uniform(0.0, 0.3) * (b - a)
                out.append((s0, s1, proud + rng.uniform(0.35, 0.8), rng.uniform(1.5, 4.5)))
            a = b
    return out


def _make_blocks():
    rng = np.random.RandomState(5)
    for row, (v0_row, z0_row, spans) in enumerate(ROWS):
        for l0, l1, proud, back in _sub_spans(rng, spans):
            v0 = v0_row + back
            z0 = z0_row + back * 0.15
            # the tread passes through this point: `v0`, the middle of the span, z0
            lm = (l0 + l1) * 0.5
            base = F * v0 + L * lm
            top = np.array((base[0], base[1], z0 + proud), np.float32)
            jf = rng.uniform(-0.2, 0.2)
            # (wave 2: chamfers 0.15, were 0.3: soft edges on 1-2 m slabs read as cushions; the concept's slabs are crisp)
            pl = [_plane(NS + F * rng.uniform(-0.05, 0.05) + L * rng.uniform(-0.045, 0.045), top, 0.15),
                  _plane(-F + L * jf + np.array((0, 0, rng.uniform(0.0, 0.25)), np.float32), top + (0, 0, 0), 0.15),      # the front, the riser
                  _plane(F + np.array((0, 0, 0.5), np.float32), base + F * 16.0 + np.array((0, 0, z0), np.float32), 0.3),   # the back: it goes down behind the next rows
                  _plane(L + F * rng.uniform(-0.3, 0.3) + np.array((0, 0, rng.uniform(0.1, 0.5)), np.float32), np.array((0, 0, z0), np.float32) + L * l1 + F * v0, 0.35),
                  _plane(-L + F * rng.uniform(-0.3, 0.3) + np.array((0, 0, rng.uniform(0.1, 0.5)), np.float32), np.array((0, 0, z0), np.float32) + L * l0 + F * v0, 0.35),
                  _plane((0, 0, -1), (0, 0, z0 - 7.5), 0.0)]    # (reaching far down, the trim became their side: a smooth pale wall. The bedded hill shows under them now.)
            # a corner gone from its front end, so the ends aren't square
            sgn = float(rng.choice([-1.0, 1.0]))
            pl.append(_plane(-F * 0.7 + L * sgn * 0.7 + np.array((0, 0, 0.2), np.float32), top + L * sgn * (abs(l1 - l0) * 0.5 - rng.uniform(0.6, max(0.7, min(3.5, abs(l1 - l0) * 0.4)))), 0.25))
            h = rc.Hull(pl, center=top + F * 5.0 - np.array((0, 0, 3.0), np.float32))
            h.refine(rng, per_face=4, faces=[0, 1], tilt=(0.6, 2.4), chamfer=0.08)   # (send-back: two facets a face left big smooth planes)
            corners = [a * L + b * F + np.array((0, 0, c), np.float32) for a in (l0 - 7.0, l1 + 7.0) for b in (v0 - 3.0, v0 + 24.0) for c in (z0 - 27.0, z0 + 12.0)]
            BLOCKS.append(rc.Block(h, [], corners, float(rng.uniform(0.25, 0.85)), margin=0.5))
            # wave 2: a few cracks across the tread and down the riser (the concept's slabs each have one or two), so no tread is one clean plane
            for _ in range(int(np.clip(abs(l1 - l0) / 6.0, 1, 3))):
                c = top + L * rng.uniform(-0.4, 0.4) * abs(l1 - l0) + F * rng.uniform(0.5, 4.0)
                CRACKS.append(rc.Groove(c, unit(L + F * rng.uniform(-0.6, 0.6)), rng.uniform(3.0, 6.5), 0.16, 0.09, wander=0.25, seed=float(rng.uniform(0, 50))))
    print(f"crag: {len(BLOCKS)} slabs, {len(CRACKS)} cracks")


CRACKS = []


def slabs(P):
    if not BLOCKS:
        _make_blocks()
    return rc.stack_field(BLOCKS, P, 0.0)[0]


def primary(P):
    # The hill's own outline trims the slabs, raised behind the head so they rise round it: no slab ends in a built wall. The trim is broken, the stone there is falling away.
    w = np.exp(-(P[:, 0] / 24.0) ** 2) * smoothstep(-2.0, 18.0, P[:, 1]) * (1.0 - smoothstep(30.0, 44.0, P[:, 1]))
    Q = P - np.stack([np.zeros(len(P), np.float32), np.zeros(len(P), np.float32), 7.0 * w], 1)
    near = envelope(Q)
    # (send-back: a 0.9 m noise in the trim, met over a 0.4 m round, made the top lumpy. The trim breaks in straight steps now, along the bedding, and meets the slabs crisply.)
    u = (P @ NS) / 1.1 + 0.3 * NZ.fbm(P * 0.03 + 1.0, 1)
    fr = u - np.floor(u)
    step = (np.floor(u) + smoothstep(0.8, 1.0, fr) - u) * 1.1     # a continuous terrace: a jump in a field meshes as a voxel stair
    trim = near + 0.35 * NZ.fbm(P * 0.08 + 9.0, 2) + 0.25 * step - 0.8
    return np.minimum(cmax(slabs(P), trim, 0.15), lower(P))


def lower(P):
    d0 = envelope(P)
    d = d0.copy()
    near = np.abs(d0) < 7.0
    tone_c = np.zeros(len(P), np.float32)
    if near.any():
        p = P[near]
        t = p @ N + 0.5 * NZ.fbm(p * 0.05 + 4.0, 1)
        k = np.clip(np.searchsorted(B, t) - 1, 0, len(B) - 2)
        # the face: nothing grows out over it
        guard = smoothstep(-5.0, 4.0, p[:, 1]) * 0.6 - 0.5
        best = None
        for dk in (-1, 0, 1):
            v, cell, kk = bed_field(p, t, k + dk, guard)
            if best is None:
                best, bc, bk = v, cell, kk
            else:
                m = v < best
                best = np.where(m, v, best)
                bc = np.where(m, cell, bc)
                bk = np.where(m, kk, bk)
        # the block joints: a narrow dark cut where one block meets the next
        s = (p @ S) + 1.6 * np.sin((p @ T) * 0.11 + bk * 1.3) + PH[bk]
        u = s / LN[bk]
        j = np.minimum(u - np.floor(u), np.ceil(u) - u) * LN[bk]
        best = best + 0.5 * (1.0 - smoothstep(0.0, 0.32, j))
        # the blocks' tops and fronts aren't ruled: broad bows
        best = best + 0.16 * NZ.fbm(p * 0.14 + 2.0, 2)
        d[near] = best
    return np.maximum(d, old.BOTTOM - P[:, 2])


def field(P):
    d = primary(P)
    near = np.abs(d) < 0.8
    if near.any():
        q = P[near]
        d = d.copy()
        # (send-back: 9 cm of noise was the lump; the slabs' long faces get the bedding's laminations instead, crisp lines along the slab)
        d[near] = rc.apply_grooves(CRACKS, q, d[near] + 0.04 * NZ.fbm(q * 0.9 + 6.0, 3) + 0.018 * NZ.fbm(q * 3.4 + 2.0, 2) + LAM.offset(q), NZ)
    return d


LAM = rc.Beds(31, NS, thick=(0.3, 1.2), span=(-48.0, 22.0), setback=0.05, notch=0.025, notch_w=0.14, wobble=0.07, wobble_f=0.15)   # (0.09 m steps every 0.25-0.7 m read as corrugation from the site camera)


def tone(P):
    t = P @ N
    k = np.clip(np.searchsorted(B, t) - 1, 0, len(B) - 2)
    s = (P @ S) + PH[k]
    return np.clip(0.25 + 0.6 * hash1(np.floor(s / LN[k]) * 3.7 + k * 5.1), 0.0, 1.0).astype(np.float32)


def masks(P):
    z = np.zeros(len(P), np.float32)
    return z, z


BOUNDS = ((-45.0, -22.0, old.BOTTOM - 0.5), (45.0, 56.0, 13.0))


def main():
    lib.reset()
    lo, hi = BOUNDS
    if ARGS.get("stage", "full") == "form":
        high = sdf.mesh(primary, lo, hi, float(ARGS.get("voxel", "0.25")), name="site_crag", mat="stone", part="stone")
        os.makedirs(OUT, exist_ok=True)
        for az in [float(a) for a in ARGS.get("closeups", "200,110").split(",") if a]:
            rig.render_view([high], os.path.join(OUT, f"form_{int(az)}.png"), az=az, el=float(ARGS.get("el", "25")), res=1100, samples=24, proxy=False, close=True)
        print("form:", shapes.bounds(high), shapes.tri_count(high))
        return
    voxel = float(ARGS.get("voxel", "0.12"))
    bake_size = int(ARGS.get("bake", "2048"))
    low, high, maps = rb.build_stone("site_crag", field, tone, lo, hi, voxel, int(ARGS.get("tris", "12000")), 0.4, 1.0, bake_size, OUT, keep_below=old.BOTTOM + 0.6, seed=8, form=primary, form_voxel=0.25, extra_masks=masks, uv_angle=66.0, ao_samples=48, decay_m=14.0, keep_min=400)
    curv = rb.curv_mix(maps)
    cavity = 1.0 - rc.smoothstep(0.26, 0.47, curv)
    wear = rc.smoothstep(0.56, 0.76, curv)
    z = np.zeros_like(curv)
    img.save(os.path.join(OUT, "site_crag_n.png"), maps["normal"][..., :3])
    img.save(os.path.join(OUT, "site_crag_mask.png"), np.stack([z, 0.35 + 0.65 * np.clip(maps["ao"], 0, 1), cavity, z], -1))
    img.save(os.path.join(OUT, "site_crag_mask2.png"), np.stack([maps["ledge"], np.clip(maps["stain"], 0, 1), wear, maps["tone"]], -1))
    glb = os.path.join(OUT, "site_crag.glb")
    export.export_glb(low, glb, vertex_color="NONE", images="NONE")
    if "ship" in ARGS:
        import shutil
        models = os.path.join(lib.MODELS, "sites")
        shutil.copy(glb, os.path.join(models, "site_crag.glb"))
        for tail in ("_n.png", "_mask.png", "_mask2.png"):
            shutil.copy(os.path.join(OUT, "site_crag" + tail), os.path.join(models, "site_crag" + tail))
        if not os.path.exists(os.path.join(models, "site_crag_mask2.png.import")):
            export.texture_import_settings(os.path.join(models, "site_crag_mask2.png"), normal=False)
        print("shipped to", models)
    print(f"site_crag: {shapes.tri_count(low)} tris, uv {maps['uv']}")


if __name__ == "__main__":
    main()
