"""Premium rocks (the stone part's pilot): chiseled boulders and bedrock, planar cuts first, small noise last (rocks_chisel.py, the working notes).

    & $blender -b --factory-startup --python-exit-code 1 --python art\\blender\\rocks_premium.py -- [--only=rock_boulder_round,rock_outcrop] [--stage=form|full] [--voxel=0.03] [--out=build/stone/rocks] [--ship]

  --stage=form   the field at a coarse voxel and the fast critique sheet of the high poly (clay, silhouettes, true size): shape iteration, under a minute
  --stage=full   high poly, game mesh, bakes (normal, mask), geometry report, full sheet; --ship writes game/assets/models/rocks/<id>.glb, _n.png, _m.png

Same contracts as the rocks they replace (rocks_sdf.py): 1 m = 1 unit, origin at the base centre, ground at z = 0 with the rock reaching below it, one object called `mesh`, slot `rock`,
vertex colours B = AO, A = convexity (rock.gdshader), plus a mask map that shader reads when has_mask is on: R = AO, G = curvature (0.5 flat), B = ochre stain, A = bed tone on steep faces, moss sites on what faces up.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "sites"))

import bmesh  # noqa: E402
import bpy  # noqa: E402
import numpy as np  # noqa: E402

import lib  # noqa: E402
from lib import bake, compat, export, img, report, rig, sdf, shapes, uv  # noqa: E402

import rocks_chisel as rc  # noqa: E402
from rocks_chisel import Beds, Block, Flake, Groove, Hull, Mass, apply_flakes, apply_grooves, edge_facet, finish, scatter_flakes, smoothstep, stepped, unit  # noqa: E402
import site_common as sc  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/stone/rocks"))
STAGE = ARGS.get("stage", "full")
SHIP = "ship" in ARGS
BAND = 0.09  # metres around the surface where the small layers run
VOX = [0.014]  # the voxel of the current meshing: finish() leaves out what it can't resolve (aliased noise on a regular grid shows as hatching)


def plane(n, through, chamfer=None):
    """A hull plane given its normal and a point on it."""
    nn = unit(n)
    h = float(nn @ np.asarray(through, np.float32))
    return (nn, h) if chamfer is None else (nn, h, chamfer)


def fragments(rng, spots, size=(0.14, 0.42)):
    """Fallen pieces at the foot: small sharp hulls, sunk. spots: [(x, y)]."""
    out = []
    for x, y in spots:
        s = rng.uniform(*size)
        planes = []
        c = np.array((x, y, s * rng.uniform(0.1, 0.35)), np.float32)
        # six jittered box sides close the hull (random planes alone can leave it open: a huge wedge), a few more break the corners
        for ax in ((1, 0, 0), (-1, 0, 0), (0, 1, 0), (0, -1, 0), (0, 0, 1), (0, 0, -1)):
            n = unit(np.array(ax, np.float32) + rng.normal(size=3) * 0.28)
            planes.append(plane(n, c + n * s * rng.uniform(0.7, 1.15) * (0.62 if abs(ax[2]) else 1.0)))
        for k in range(rng.randint(3, 6)):
            n = unit(rng.normal(size=3) * (1, 1, 0.75))
            planes.append(plane(n, c + n * s * rng.uniform(0.72, 1.0)))
        out.append(Hull(planes, c, chamfer=0.012 + s * 0.03))
    return out


def union_hulls(hulls, P):
    d = None
    for h in hulls:
        v = h.field(P)
        d = v if d is None else np.minimum(d, v)
    return d


# ---------------------------------------------------------------- the boulder

BOULDER_SCALE = 0.9   # the concept's block at the old boulder's height


def boulder_field(seed=201):
    """rock_boulder_round, after art/inbox/stone_02_boulder_turnaround: a split block, its front toward +Y. A big top plane falling away from one tall crisp corner, an overhanging brow of rock over a recessed front
    (the dark shadow line under it is what reads from far away), one long diagonal fracture across the front, a worn shoulder opposite the tall corner, faint level bedding, chips on the edges only, fallen pieces at the foot.
    Every cut runs off the stone: a pit in the middle of a face reads as a carved window."""
    rng = np.random.RandomState(seed)
    nz = sc.Noise(seed)
    top_n = unit((0.2, 0.3, 1.0))
    body = Hull([
        plane(top_n, (0, 0, 2.5), 0.05),                              # 0 the top plane
        plane((0.02, -1.0, -0.03), (0, -1.76, 1.0), 0.05),            # 1 back
        plane((-0.03, 1.0, 0.03), (0, 1.42, 1.0), 0.05),              # 2 front, recessed under the brow
        plane((-1.0, 0.0, 0.03), (-2.18, 0, 1.0), 0.05),              # 3 the tall side
        plane((1.0, 0.05, 0.14), (2.16, 0, 1.0), 0.05),               # 4 the worn side
        plane((0.78, 0.12, 0.62), (1.72, 0, 1.92), 0.1),              # 5 the worn shoulder
        plane((0.66, -0.6, 0.45), (1.5, -1.25, 1.95), 0.08),          # 6
        plane((-0.8, 0.1, 0.5), (-2.14, 0, 3.0), 0.05),               # 7 the tall corner's chamfers
        plane((-0.05, -0.8, 0.5), (-0.5, -1.7, 2.85), 0.05),          # 8
        plane((-0.7, -0.7, 0.1), (-1.86, -1.42, 1.5), 0.05),          # 9 corners
        plane((0.7, -0.7, 0.16), (1.8, -1.32, 1.0), 0.06),            # 10
        plane((-0.75, 0.65, 0.05), (-1.92, 1.15, 1.0), 0.05),         # 11
        plane((0.72, 0.66, 0.2), (1.86, 1.1, 1.0), 0.06),             # 12
        plane((0, 0, -1), (0, 0, -0.45), 0.0),                        # 13
    ], center=(0.0, 0.0, 1.1))
    n_body = len(body.n)
    brow = Hull([
        plane(top_n, (0, 0, 2.495), 0.03),                            # the same top plane: it's one surface with the body
        plane((-0.09, 0.05, -1.0), (0, 1.5, 1.58), 0.025),            # the underside, rising towards the tall side
        plane((0.1, 1.0, -0.12), (0, 1.82, 1.8), 0.05),               # its broken front
        plane((0.82, 0.52, 0.1), (1.38, 1.48, 1.7), 0.04),            # the ends
        plane((-1.0, 0.22, 0.05), (-1.32, 1.5, 1.8), 0.03),
        plane((0, -1, 0), (0, 0.4, 1.8), 0.0),
    ], center=(0.0, 1.0, 1.75))
    # the tall column beside the brow: a vertical joint separates it from the rest of the front
    column = Hull([
        plane(top_n, (0, 0, 2.51), 0.05),
        plane((-1.0, 0.0, 0.03), (-2.2, 0, 1.0), 0.04),
        plane((-0.03, 1.0, 0.0), (-1.8, 1.56, 1.0), 0.04),
        plane((-0.75, 0.65, 0.05), (-1.98, 1.2, 1.0), 0.05),
        plane((-0.8, 0.1, 0.5), (-2.16, 0, 3.02), 0.05),
        plane((1.0, 0.0, 0.0), (-1.42, 1.0, 1.0), 0.0),
        plane((0, -1, 0), (-1.8, 0.2, 1.0), 0.0),
        plane((0, 0, -1), (0, 0, -0.45), 0.0),
    ], center=(-1.8, 0.9, 1.2))

    big = []

    def es(hull, *a, **k):
        return rc.edge_spall(hull, *a, rng=rng, **k)

    # the diagonal fracture: everything on the upper left of the line is 11 cm further back than the wedge at the lower right
    front_n = body.N[2]
    d_line = unit((-0.74, 0.0, 0.67))
    perp = unit(np.cross(d_line, front_n))
    if perp[0] > 0:
        perp = -perp   # towards the wedge: -X, downward
    big.append(rc.Spall(np.array((0.0, 1.42, 0.82), np.float32), front_n, 0.11, [(perp - front_n * 0.7, 0.0)], extent=1e3, chamfer=0.02, dish=0.0))
    # the worn side, the back and the top keep their own big breaks; each runs off an edge
    big.append(es(body, 4, 5, 0.3, 0.16, 0.8, 0.85, jag=3, ends=(False, True)))
    big.append(es(body, 5, 0, 0.6, 0.12, 0.55, 0.75, jag=3, ends=(True, False)))
    big.append(es(body, 1, 8, 0.4, 0.2, 0.95, 1.1, jag=4, ends=(False, True)))
    big.append(es(body, 1, 10, 0.5, 0.14, 0.7, 0.55, jag=3, ends=(True, False)))
    big.append(es(body, 3, 7, 0.45, 0.16, 0.85, 0.7, jag=3, ends=(True, False)))
    big.append(es(body, 3, 9, 0.5, 0.1, 0.6, 0.6, jag=3))
    big.append(es(body, 0, 8, 0.35, 0.09, 0.8, 0.9, jag=4, ends=(True, False)))
    big.append(es(body, 0, 5, 0.65, 0.08, 0.6, 0.8, jag=3, ends=(False, True)))
    # the long facets down the upright edges
    for i, j, ln in ((3, 9, 1.4), (1, 9, 1.0), (1, 10, 1.5), (4, 10, 1.1), (4, 12, 1.3), (0, 7, 1.2), (0, 8, 1.0), (7, 8, 0.7)):
        big.append(edge_facet(body, i, j, rng.uniform(0.3, 0.7), ln, rng.uniform(0.05, 0.11), rng))
    big_brow = [es(brow, 2, 3, 0.5, 0.1, 0.4, 0.42, jag=3, ends=(False, True)), es(brow, 2, 1, 0.3, 0.07, 0.2, 0.55, jag=3)]
    big_col = [es(column, 2, 3, 0.35, 0.09, 0.5, 0.6, jag=3, ends=(True, False)), edge_facet(column, 1, 3, 0.5, 1.2, 0.07, rng)]
    # the top seen from above: two long breaks step across it, each leaving the far side lower, running off the stone
    tn = body.N[0]
    for cx, cy, dx, dy, dp in ((0.35, -0.75, 1.0, 0.55, 0.075), (-0.9, 0.35, 0.65, -1.0, 0.055)):
        rim = unit(np.cross(unit((dx, dy, 0.0)), tn))
        c = np.array((cx, cy, 2.5 - (tn[0] * cx + tn[1] * cy) / tn[2]), np.float32)
        big.append(rc.Spall(c - tn * dp, tn, 0.0, [(rim - tn * 0.8, 0.0)], extent=1e3, chamfer=0.016, dish=0.02, reach=1.5))
    body.refine(rng, per_face=3, faces=list(range(1, n_body - 1)))
    body.refine(rng, per_face=5, faces=[0], tilt=(3.0, 8.0))
    brow.refine(rng, per_face=2, faces=[0, 2], tilt=(3.0, 8.0))
    column.refine(rng, per_face=2, faces=[1, 2])

    # chips on convex edges, in two clusters and thin elsewhere
    def cluster(p):
        a = float(((p - np.array((-1.6, 1.0, 1.6), np.float32)) ** 2).sum())
        b = float(((p - np.array((1.5, -0.6, 1.9), np.float32)) ** 2).sum())
        return 0.1 + 0.9 * max(math.exp(-a / 1.5), math.exp(-b / 1.5))

    chips = dict(chamfer=0.004)
    small_b = rc.edge_chips(body, rng, 100, (0.05, 0.2), (0.006, 0.026), where=cluster, **chips)
    small_br = rc.edge_chips(brow, rng, 30, (0.05, 0.16), (0.006, 0.022), **chips)
    small_c = rc.edge_chips(column, rng, 18, (0.05, 0.16), (0.006, 0.022), **chips)
    masses = [Mass(body, big, small_b), Mass(brow, big_brow, small_br), Mass(column, big_col, small_c)]
    beds = Beds(seed, (0.03, -0.05, 1.0), thick=(0.45, 1.4), setback=0.012, notch=0.006, notch_w=0.015, wobble=0.09, wobble_f=0.4)
    beds.broken = (0.08, 0.36)
    grooves = [Groove((0.0, 1.32, 0.82), front_n * 0.0 + perp, 2.0, 0.02, 0.022, wander=0.02, seed=1),      # along the diagonal fracture
               Groove((-1.42, 1.5, 1.0), (1.0, 0.0, 0.08), 1.7, 0.02, 0.02, wander=0.055, seed=2),          # the column's joint
               Groove((2.1, 0.2, 1.0), (0.15, 0.95, 0.3), 1.2, 0.02, 0.018, seed=3),
               Groove((-0.5, 0.3, 2.3), (0.5, 0.86, 0.1), 1.3, 0.02, 0.012, seed=4),
               Groove((0.9, 0.2, 2.2), (0.9, -0.4, 0.1), 1.2, 0.02, 0.016, seed=6),
               Groove((-0.2, -0.9, 2.5), (0.2, 0.95, 0.1), 0.9, 0.02, 0.014, seed=7),
               Groove((0.4, -1.75, 1.0), (1.0, 0.0, 0.25), 1.0, 0.02, 0.02, seed=5)]
    frags = fragments(rng, [(1.95, 1.2), (2.2, 0.62), (1.2, 1.72), (-1.5, -1.62)], size=(0.12, 0.42))

    def f(P):
        Q = rc.sine_warp(P, seed, 0.016, 3.4)
        d = masses[0].field(Q, BAND)
        for m in masses[1:]:
            d = np.minimum(d, m.field(Q, BAND))
        d = np.minimum(d, union_hulls(frags, Q))
        d = np.maximum(d, -(P[:, 2] + 0.45))
        near = np.abs(d) < BAND
        if near.any():
            q = Q[near]
            dn = d[near]
            across = 1.0 - np.abs(body.N[body.face(q)] @ beds.dip)
            dn = dn + beds.offset(q) * smoothstep(0.1, 0.5, across)
            dn = apply_grooves(grooves, q, dn, nz)
            busy = smoothstep(-0.12, 0.3, nz.fbm(q * 0.55 + 11.0, 2))
            dn = finish(q, dn, nz, busy, voxel=VOX[0])
            d = d.copy()
            d[near] = dn
        return d

    def tone(P):
        return beds.tone_at(P)

    def form(P):
        Q = rc.sine_warp(P, seed, 0.016, 3.4)
        d = masses[0].field(Q, 0.0)
        for m in masses[1:]:
            d = np.minimum(d, m.field(Q, 0.0))
        d = np.minimum(d, union_hulls(frags, Q))
        return np.maximum(d, -(P[:, 2] + 0.45))

    f.form = form
    k = BOULDER_SCALE

    def f_scaled(P):
        return f(P / k) * k

    def tone_scaled(P):
        return tone(P / k)

    def form_scaled(P):
        return form(P / k) * k

    f_scaled.form = form_scaled
    return f_scaled, tone_scaled, (-2.7 * k, -2.4 * k, -0.5 * k), (2.9 * k, 2.5 * k, 3.5 * k)


# ---------------------------------------------------------------- the outcrop

OUTCROP_SCALE = 0.95   # about the old rock's height above ground; a sheet is longer than the old fins, see the working notes


def outcrop_field(seed=41):
    """rock_outcrop, after art/inbox/stone_06_rocks_game_camera: one long low dipping sheet of bedrock rising out of the land. Long plates lie side by side up the dip. Each comes out of the ground somewhere along its length (the top one at the low
    tip, +X, the front one only near the high end), so together they make a wedge that climbs out of the soil to a stepped, broken high end (-X). Each plate up the dip stands a little proud of the one below: that riser is the line that draws the sheet.
    Cross joints are thin and staggered, the plates stay long. Behind the crest a battered back goes down into the ground, converging on the low tip. Nothing stands free: every piece reaches well below z = 0. A stack of blocks read as planks or a loaf."""
    rng = np.random.RandomState(seed)
    nz = sc.Noise(seed)
    N = unit((0.2, 0.7, 0.68))               # the bedding planes' normal: a dip of about 47 degrees, towards the front (+Y)
    S = unit(np.cross(N, (0, 0, 1)))         # along the strike, level, towards the low end (+X)
    T = unit(np.cross(S, N))                 # up the dip
    if T[2] < 0:
        T = -T
    A = unit(T * math.sin(math.radians(33.0)) - S * math.cos(math.radians(33.0)))     # a plate's long axis: up and towards the high end
    W = unit(np.cross(N, A))                 # across the plates, up the dip
    if float(W @ T) < 0:
        W = -W
    O = np.array((2.9, 0.9, 0.0), np.float32)   # where the top plate's face meets the ground, at the low tip
    ga = -float(W[2]) / float(A[2])          # along a plate at w, the ground is at a = w * ga

    def world(a, w, n):
        return O + A * a + W * w + N * n

    blocks = []
    # the plates, from the foot up the dip: (w0, w1, proud, a_end, cross joints along a, tone)
    PLATES = [
        (-5.6, -4.45, -0.05, 4.7, (), 0.6),      # (split: as one plate its end was a long knife-straight edge)
        (-4.45, -3.4, 0.0, 5.3, (), 0.66),
        (-3.4, -2.35, 0.15, 5.8, (), 0.72),
        (-2.35, -1.2, 0.05, 6.25, (4.4,), 0.56),
        (-1.2, -0.42, 0.22, 6.6, (), 0.7),
        (-0.42, 0.3, 0.1, 6.2, (4.9,), 0.62),
    ]

    def plate_block(a0, a1, w0, w1, nf, tone, is_end):
        am, wm = (a0 + a1) * 0.5, (w0 + w1) * 0.5
        j = rng.normal(size=6) * 0.012
        n_end = unit(A + W * rng.uniform(-0.5, 0.5) + N * rng.uniform(0.0, 0.5)) if is_end else unit(A + W * j[0])
        pl = [
            plane(N + A * j[1] + W * j[2], world(am, wm, nf), 0.03),
            plane(-N, world(am, wm, nf - 2.2), 0.0),
            plane(unit(W + N * 0.06), world(am, w1, nf), 0.03),
            plane(unit(-W + N * 0.2), world(am, w0, nf), 0.035),
            plane(n_end, world(a1, wm, nf), 0.05 if is_end else 0.025),
            plane(unit(-A + W * j[3]), world(a0, wm, nf), 0.025),
        ]
        h = Hull(pl, center=world(am, wm, nf - 0.4))
        big = []
        if is_end:
            # the broken end: a big plane takes a corner off, blocky
            sign = float(rng.choice([-1.0, 1.0]))
            nc = unit(A * 0.8 + W * sign * rng.uniform(0.5, 1.0) + N * rng.uniform(0.1, 0.5))
            cc = world(a1, wm + sign * (w1 - w0) * 0.45, nf) - nc * rng.uniform(0.12, 0.3)
            h.n.append(nc)
            h.h.append(float(nc @ cc))
            h.c.append(0.03)
            h.N = np.stack(h.n)
            h.H = np.array(h.h, np.float32)
        area = abs(a1 - a0) * abs(w1 - w0)
        # (no spalls on the plates' faces: with closed ends they left chevrons, with open ends long straight lines that the stain outlined like inlay. The faces stay calm; risers, joints and edge chips draw the sheet.)
        h.refine(rng, per_face=1 if abs(a1 - a0) < 1.8 else 2, faces=[0], tilt=(0.5, 1.8))
        corners = [world(a, w, n) for a in (a0 - 0.3, a1 + 0.3) for w in (w0 - 0.3, w1 + 0.3) for n in (nf - 2.3, nf + 0.1)]
        chips = rc.edge_chips(h, rng, int(np.clip(area * 3.0, 2, 12)), (0.05, 0.16), (0.006, 0.022), chamfer=0.004)
        blocks.append(Block(h, chips, corners, float(np.clip(tone, 0, 1)), big=big))

    for w0, w1, proud, a_end, cuts, tone in PLATES:
        a_in = w1 * ga - 2.6     # where this plate is well under the ground, at its low end
        stops = [a_in] + [c + rng.uniform(-0.12, 0.12) for c in cuts if c > a_in] + [a_end]
        for k, (a0, a1) in enumerate(zip(stops[:-1], stops[1:])):
            gap = 0.024
            plate_block(a0 + gap, a1 - gap, w0, w1, proud + rng.uniform(-0.012, 0.012), tone + rng.uniform(-0.1, 0.1), k == len(stops) - 2)
    tones = np.array([b.tone for b in blocks], np.float32)
    print(f"outcrop: {len(blocks)} blocks")

    # The back goes down into the ground and converges on the low tip: a plane through the tip, the crest and a foot behind the crest.
    Bh = unit(np.array((A[0], A[1], 0.0), np.float32))
    Bx = unit(np.cross(np.array((0, 0, 1), np.float32), Bh))
    if float(Bx @ N) < 0:
        Bx = -Bx
    tip = world(0.3 * ga - 0.1, 0.3, 0.0)
    crest = world(6.3, 0.3, 0.1)

    def back_mass(batter, inset, drop):
        foot = crest - Bx * (float(crest[2]) / batter - inset) - np.array((0, 0, float(crest[2])), np.float32)
        n = unit(np.cross(crest - tip, foot - tip))
        if float(n[2]) < 0:
            n = -n
        pl = [plane(n, tip - n * inset * 0.5, 0.04), plane(N, world(3.0, 0.0, -0.12), 0.0), plane((0, 0, -1), (0, 0, -1.6), 0.0),
              plane(unit(W + N * 0.4), world(6.0, 0.3 - drop, 0.0), 0.04), plane(unit(A + W * 0.25 + N * 0.15), world(6.15 - drop, 0.0, 0.0), 0.05), plane(unit(-A), world(-3.6, 0.0, 0.0), 0.0)]
        h = Hull(pl, center=(tip + crest + foot) / 3.0 - np.array((0, 0, 0.6), np.float32))
        big = [rc.edge_spall(h, 0, 3, rng.uniform(0.2, 0.8), rng.uniform(0.04, 0.09), rng.uniform(0.15, 0.32), rng.uniform(0.4, 1.0), rng, jag=3, ends=(True, rng.uniform() < 0.5), chamfer=0.012) for _ in range(3)]
        h.refine(rng, per_face=4, faces=[0], tilt=(2.0, 6.0))
        return Mass(h, big, rc.edge_chips(h, rng, 16, (0.05, 0.18), (0.006, 0.026), chamfer=0.004))

    back = [back_mass(2.0, 0.0, 0.0), back_mass(1.35, 0.3, 0.55)]

    # Scree at the foot: thin broken slabs of the same bed, lying on the front plate's lower face and running on down it into the ground. They share the plates' plane, so they end where the plates end, whatever the ground does.
    # (Two rejected tries: pieces with roots showed as spikes where the ground fell away; an apron showed its cut outer edge as a shelf.)
    scree = []
    for a_c, w_up, length, width, th, turn in ((5.2, 0.55, 0.85, 0.72, 0.13, 0.12), (4.45, 0.3, 0.6, 0.5, 0.1, -0.2), (3.7, 0.5, 0.95, 0.85, 0.15, 0.08), (2.95, 0.22, 0.5, 0.42, 0.09, 0.25), (2.3, 0.4, 0.7, 0.62, 0.12, -0.12),
                                                 (1.5, 0.18, 0.45, 0.4, 0.09, 0.18), (0.85, 0.3, 0.5, 0.5, 0.1, -0.1), (4.9, 0.12, 0.4, 0.34, 0.08, -0.3), (3.25, 0.1, 0.42, 0.36, 0.08, 0.3), (1.95, 0.08, 0.34, 0.3, 0.07, 0.0)):
        w_c = a_c / ga + w_up
        Ah = unit(A + W * turn)
        Wh = unit(np.cross(N, Ah))
        if float(Wh @ W) < 0:
            Wh = -Wh
        c = world(a_c, w_c, 0.0)
        n_top = unit(N + Wh * rng.uniform(-0.05, 0.03) + Ah * rng.uniform(-0.05, 0.05))
        scree.append(Hull([plane(n_top, c + N * th, 0.02), plane(-N, c - N * 0.08, 0.0), plane(unit(Ah + N * 0.4), c + Ah * width * 0.5, 0.02), plane(unit(-Ah + N * 0.4), c - Ah * width * 0.5, 0.02),
                           plane(unit(Wh + N * 0.5 + Ah * rng.uniform(-0.6, 0.6)), c + Wh * length * 0.3, 0.025), plane(-Wh, c - Wh * 3.0, 0.0)], center=c - Wh * 0.1, chamfer=0.02))

    lam = Beds(seed + 3, N, thick=(0.08, 0.26), setback=0.005, notch=0.004, notch_w=0.012, wobble=0.012, wobble_f=1.0)
    lam.broken = (-0.1, 0.25)
    grooves = [Groove(world(a, w, 0.1), unit(W + A * rng.uniform(-0.35, 0.35)), ln, 0.014, 0.012, seed=int(a * 10)) for a, w, ln in ((4.4, -0.9, 0.6), (2.6, -0.2, 0.7), (5.3, -1.8, 0.5), (5.7, -2.9, 0.4))]

    def massive(Q, band):
        d = back[0].field(Q, band)
        for m in back[1:]:
            d = np.minimum(d, m.field(Q, band))
        return d

    def f(P):
        Q = rc.sine_warp(P, seed, 0.014, 3.6)
        d, which = rc.stack_field(blocks, Q, BAND)
        d = np.minimum(d, massive(Q, BAND))
        d = np.minimum(d, union_hulls(scree, Q))
        d = np.maximum(d, -(P[:, 2] + 1.6))
        near = np.abs(d) < BAND
        if near.any():
            q = Q[near]
            dn = d[near]
            dn = dn + lam.offset(q)
            dn = apply_grooves(grooves, q, dn, nz)
            busy = smoothstep(-0.12, 0.3, nz.fbm(q * 0.6 + 5.0, 2))
            dn = finish(q, dn, nz, busy, voxel=VOX[0])
            d = d.copy()
            d[near] = dn
        return d

    def tone(P):
        d, which = rc.stack_field(blocks, P, 0.0)
        # the back and the scree have no block: a calm middle tone
        return np.where(d > 0.03, 0.62, tones[which])

    def form(P):
        Q = rc.sine_warp(P, seed, 0.014, 3.6)
        d, _ = rc.stack_field(blocks, Q, 0.0)
        # the game mesh closes the joints (a gap one voxel wide shatters a decimated mesh); they come back in the bake
        d = np.minimum(d - 0.024, massive(Q, 0.0))
        d = np.minimum(d, union_hulls(scree, Q))
        return np.maximum(d, -(P[:, 2] + 1.6))

    f.form = form
    k = OUTCROP_SCALE

    def f_scaled(P):
        return f(P / k) * k

    def tone_scaled(P):
        return tone(P / k)

    def form_scaled(P):
        return form(P / k) * k

    f_scaled.form = form_scaled
    return f_scaled, tone_scaled, (-4.8 * k, -3.2 * k, -1.7 * k), (4.6 * k, 4.4 * k, 3.0 * k)


ROCKS = {
    # id: field factory, voxel, game triangles, bake extrusion, ray, tile/tex, far-plan
    "rock_boulder_round": dict(field=boulder_field, keep_below=-0.3, concept="art/inbox/stone_02_boulder_turnaround/boulder_turnaround.png", voxel=0.012, tris=3000, extrusion=0.05, ray=0.16, plan={
        "asset": "rock_boulder_round", "budget_tris": [800, 4000], "ground": {"sink_min": 0.1, "sink_max": 0.5},
        "parts": [{"name": "rock", "center": [0.1, -0.05, 1.2], "size": [4.2, 3.82, 3.26], "attach": "ground", "islands": [1, 12], "tol": 0.25, "open": True}]}),
    "rock_outcrop": dict(field=outcrop_field, keep_below=-0.9, concept="art/inbox/stone_03_outcrop_turnaround/outcrop_turnaround.png", voxel=0.014, tris=3900, bake=2048, turn=True, extrusion=0.05, ray=0.16, plan={
        "asset": "rock_outcrop", "budget_tris": [1000, 4000], "ground": {"sink_min": 0.2, "sink_max": 1.6},
        "parts": [{"name": "rock", "center": [-0.09, 0.57, 0.42], "size": [9.0, 7.27, 3.89], "attach": "ground", "islands": [1, 14], "tol": 0.25, "open": True}]}),
}


def form_stage(rid, spec):
    lib.reset()
    f, tone, lo, hi = spec["field"]()
    vox = float(ARGS.get("voxel", spec["voxel"] * 2.2))
    VOX[0] = vox
    high = sdf.mesh(f, lo, hi, vox, name=rid, mat="rock", part="rock")
    sheet = os.path.join(OUT, f"{rid}_form.png")
    os.makedirs(OUT, exist_ok=True)
    concept = spec.get("concept") if "concept" in spec and os.path.exists(os.path.join(lib.ROOT, spec["concept"])) else None
    import rocks_premium_build as b
    seen = b.above_ground(high)
    nums = rig.critique_sheet([seen], sheet, rid.upper(), concept=os.path.join(lib.ROOT, concept) if concept else None, rubric=rig.RUBRICS["stone"], fast=True)
    print("form:", shapes.bounds(high), nums.get("concept", {}))
    for az in [float(a) for a in ARGS.get("closeups", "").split(",") if a]:
        rig.render_view([high], os.path.join(OUT, f"{rid}_close_{int(az)}.png"), az=az, el=float(ARGS.get("el", "18")), res=1100, samples=32, proxy=False, close=True)


def main():
    only = ARGS.get("only", ",".join(ROCKS)).split(",")
    for rid in only:
        spec = ROCKS[rid]
        if STAGE == "form":
            form_stage(rid, spec)
        else:
            import rocks_premium_build as b
            b.full_stage(rid, spec, ARGS, OUT, SHIP)


if __name__ == "__main__":
    main()
