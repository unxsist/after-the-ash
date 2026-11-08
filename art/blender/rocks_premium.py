"""Premium rocks (the stone part): the bedrock outcrop here, planar cuts first and small noise last (rocks_chisel.py), and the weathered field rocks in rocks_weathered.py. See the working notes

    & $blender -b --factory-startup --python-exit-code 1 --python art\\blender\\rocks_premium.py -- [--only=rock_boulder_round,rock_outcrop] [--stage=form|full] [--voxel=0.03] [--out=build/stone/rocks] [--ship]

  --stage=form   the field at a coarse voxel and the fast critique sheet of the high poly (clay, silhouettes, true size): shape iteration, under a minute
  --stage=full   high poly, game mesh, bakes (normal, mask), geometry report, full sheet; --ship writes game/assets/models/rocks/<id>.glb, _n.png, _m.png, and <id>_far.glb and its scene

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
from rocks_chisel import Beds, Block, Groove, Hull, apply_grooves, finish, smoothstep, unit  # noqa: E402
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


def across_beds(fn, q, dip, eps=0.02):
    """0 on a face that lies along the bedding, 1 on one that cuts across it, from the field's gradient. (Lamination on a tread only shows where its wobble crosses the face: fine diagonal hatching all over the plates, from the game camera.)"""
    g = np.stack([fn(q + np.array(e, np.float32)) - fn(q - np.array(e, np.float32)) for e in ((eps, 0, 0), (0, eps, 0), (0, 0, eps))], 1)
    g = g / np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-6)
    return smoothstep(0.15, 0.55, 1.0 - np.abs(g @ dip))


def scaled(field, k):
    """A field and its companions at another size."""
    def make():
        f, tone, lo, hi = field()

        def fs(P):
            return f(P / k) * k

        def form(P):
            return f.form(P / k) * k

        fs.form = form
        return fs, (lambda P: tone(P / k)), tuple(v * k for v in lo), tuple(v * k for v in hi)
    return make


def union_hulls(hulls, P):
    d = None
    for h in hulls:
        v = h.field(P)
        d = v if d is None else np.minimum(d, v)
    return d


# ---------------------------------------------------------------- the outcrop

BOTTOM = 2.6          # send-back: the mesh reaches 2.6 m down (was 1.6), so the ground can fall away on the low side and still meet rock
OUTCROP_SCALE = 0.95  # about the old rock's height above ground; a sheet is longer than the old fins, see the working notes

# The dip slope: (width across the plates, how far it stands proud, where it ends along its length). Eleven thin uneven plates side by side, from the foot up the dip, after stone_06 and stone_r_outcrop_sides. Each stands a little proud of or below the next.
# (Why the pilot read as two or three broad plates: of its six plates, the first three ended below the ground. A plate at w comes out of the ground at a = w * ga, so only w above about -3.8 is ever seen.)
PLATES = [(0.52, -0.04, 5.0), (0.26, 0.04, 5.45), (0.44, 0.13, 5.1), (0.2, 0.06, 5.95), (0.66, 0.2, 5.6),
          (0.3, 0.1, 6.2), (0.5, 0.03, 5.85), (0.22, 0.17, 6.5), (0.6, 0.26, 6.6), (0.26, 0.14, 6.35)]
# How far the crest's beds reach past the last plate, and how thick each is: the back is these beds' broken ends, stacked and stepped, not one battered wall. Each lower bed ends a little short of the one above in the plates' frame, which stands the wall nearly upright in the world.
# Rubble: where along the back, how far out from the wall, its size.
RUBBLE = ((5.9, 0.16, 0.2), (5.2, 0.24, 0.14), (4.3, 0.18, 0.24), (3.5, 0.14, 0.13), (2.6, 0.22, 0.18), (1.8, 0.12, 0.15), (6.3, 0.26, 0.16), (4.8, 0.34, 0.1), (3.0, 0.3, 0.1))
BED_T = (0.3, 0.18, 0.5, 0.2, 0.62, 0.3, 0.16, 0.72, 0.42, 0.6)    # (even courses read as a dry-stone wall)


def outcrop_field(seed=41):
    """rock_outcrop, after art/inbox/stone_r_outcrop_sides and stone_06_rocks_game_camera: tilted bedrock breaking out of the land in a low wedge. Many thin plates lie side by side up the dip, each coming out of the ground at its own place and running long and straight to the crest or the high end.
    Behind the crest and along the high end the beds show their edges: a stack of thin layers, like the pages of an old book, broken into blocks that step down into the ground. Nothing stands free: every piece reaches well below z = 0."""
    rng = np.random.RandomState(seed)
    nz = sc.Noise(seed)
    # (send-back: at 47 degrees the sheet stood up off ridges like a pile of lumber; at 39 it lies in the hill, and Scatter buries its lower third)
    N = unit((0.2, 0.6, 0.78))               # the bedding planes' normal: a dip of about 39 degrees, towards the front (+Y)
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

    W_BACK = sum(p_[0] for p_ in PLATES) * 0.0 - 0.06 + 0.5 - 0.1     # where the back wall stands at the bedding plane n = 0 (plates end at w = -0.06, the beds reach half a metre further)
    # (send-back: an upright back with beds standing out by 40 cm read as stacked planks from the close camera, overhangs and all. Each lower bed now reaches a little further out than the one above, so the back is a stair leaning into the hill: no bed overhangs another.)
    LEAN = 0.12
    BN = unit(W - N * LEAN)          # the back wall's normal

    def back_clip(inset):
        return plane(BN, world(0.0, W_BACK - inset, 0.0), 0.0)

    def block(a0, a1, w0, w1, n_top, n_bot, tone, broken_end=False, tilt=0.012, chips_k=3.0, ch=0.03, clip=None, skew0=0.0, skew1=0.0, taper=0.0, breaks=0, corner=True):
        """A piece of one bed: its top on the bedding plane, sides along the joints. skew: the joint at each end runs slanted across the bed (square ends in rows read as brickwork)."""
        am, wm = (a0 + a1) * 0.5, (w0 + w1) * 0.5
        j = rng.normal(size=6) * tilt
        n_end = unit(A + W * rng.uniform(-0.5, 0.5) + N * rng.uniform(0.0, 0.5)) if broken_end else unit(A + W * skew1 + N * skew1 * 0.5)
        # (dead parallel sides with even dark joints read as boards, from the game camera: wooden pallets. A plate tapers, and its long edges are broken below.)
        # (`taper` is the share of its width a side gains or loses end to end: as a fixed slope the narrow plates closed up into spikes, and the core showed between them.)
        t1_, t0_ = (rng.uniform(-taper, taper) * abs(w1 - w0) / max(abs(a1 - a0), 0.5) for _ in range(2))
        pl = [
            plane(N + A * j[1] + W * j[2], world(am, wm, n_top), ch),
            plane(-N, world(am, wm, n_bot), 0.0),
            plane(unit(W + N * 0.06 + A * t1_), world(am, w1, n_top), ch),
            plane(unit(-W + N * 0.2 + A * t0_), world(am, w0, n_top), ch * 1.2),
            plane(n_end, world(a1, wm, n_top), ch * 1.6 if broken_end else ch * 0.8),
            plane(unit(-(A + W * skew0 + N * skew0 * 0.5)), world(a0, wm, n_top), ch * 0.8),
        ]
        if clip is not None:
            pl.append(clip)
        h = Hull(pl, center=world(am, wm, (n_top + n_bot) * 0.5 if clip is None else n_top - 0.12))
        if broken_end and corner:
            # a big plane takes a corner off, blocky
            sign = float(rng.choice([-1.0, 1.0]))
            nc = unit(A * 0.8 + W * sign * rng.uniform(0.5, 1.0) + N * rng.uniform(0.1, 0.5))
            cc = world(a1, wm + sign * (w1 - w0) * 0.45, n_top) - nc * rng.uniform(0.06, 0.16)
            h.n.append(nc)
            h.h.append(float(nc @ cc))
            h.c.append(ch)
            h.N = np.stack(h.n)
            h.H = np.array(h.h, np.float32)
        area = abs(a1 - a0) * abs(w1 - w0)
        if abs(a1 - a0) > 1.2:
            # (wave 2: two soft creases on a long top, not one: the widest faces read as one flat slab)
            h.refine(rng, per_face=2 if abs(w1 - w0) > 0.45 else 1, faces=[0], tilt=(0.8, 2.2))
        corners = [world(a, w, n) for a in (a0 - 0.3, a1 + 0.3) for w in (w0 - 0.3, w1 + 0.3) for n in (n_bot - 0.1, n_top + 0.1)]
        chips = rc.edge_chips(h, rng, int(np.clip(area * chips_k, 2, 10)), (0.04, 0.13), (0.005, 0.018), chamfer=0.004)
        # big bites out of the long edges: they run off the edge, so no chevrons on the face, and the plate's outline stops being a ruled line
        big = []
        for _ in range(breaks):
            big.append(rc.edge_spall(h, 0, 2 if rng.uniform() < 0.65 else 3, rng.uniform(0.06, 0.94), rng.uniform(0.04, 0.11), rng.uniform(0.07, 0.2), rng.uniform(0.25, 0.8), rng, jag=3, chamfer=0.012))
        blocks.append(Block(h, chips, corners, float(np.clip(tone, 0, 1)), big=big))

    # the dip slope's plates
    GAP = 0.016   # (a joint under about two voxels aliases into a comb along the edge)
    LAM_GAP = 0.012
    w = -sum(p_[0] for p_ in PLATES) - 0.06
    for pi, (width, proud, a_end) in enumerate(PLATES):
        width = width * rng.uniform(0.75, 1.35)    # (send-back: even widths and rises read as boards from the close camera)
        w0, w1 = w, w + width
        w = w1
        # (send-back: plates of nearly one length and one rise, all parallel, read as planks. Lengths vary by a metre and a half now, the rises by more, and each plate leans its own way.)
        a_end = a_end + rng.uniform(-1.1, 0.4)
        # (wave 2: rises of 5-45 cm, so the plates read as beds of very different thickness, not one deck of boards)
        proud = min(proud * 2.1 + rng.uniform(-0.08, 0.1), 0.4)   # (above about 0.4 the crest's plates towered over the back's beds and showed their sides as walls)
        a_in = w1 * ga - 2.6     # well under the ground, at its low end
        a_out = w0 * ga
        # Wave 2: cross joints break each plate into blocks (long and calm low down, short towards the crest), slanted and never in a row with the neighbour's. (Wave 1's one joint at most
        # left long boards; a joint every metre in rows read as brick.) Each block sits a little proud of or below its neighbour and leans its own way.
        stops = [a_in]
        a = max(a_out, a_in) + rng.uniform(0.6, 1.8)
        while a < a_end - 0.7:
            stops.append(a)
            a += rng.uniform(0.6, 1.1) if a > a_end - 2.6 else rng.uniform(1.0, 1.8)   # (0.5-1.0 / 0.8-1.6 read as a rubble pile; 0.7-1.4 / 1.3-2.4 left long boards on the low plates)
        stops.append(a_end)
        tone = rng.uniform(0.34, 0.82)
        sk0 = 0.0
        last = len(stops) - 2
        # a thin top layer (lamina) over part of the plate: on wide plates it covers only one side, so the widest faces get a ledge along them
        lam_t = rng.uniform(0.06, 0.16)
        lam_side = rng.choice([-1, 1])
        for k, (a0, a1) in enumerate(zip(stops[:-1], stops[1:])):
            sk = rng.uniform(-0.5, 0.5)
            if k == last - 1 and last >= 2 and rng.uniform() < 0.3:
                # a block gone from below the crest: the layer under it shows
                pr = proud - rng.uniform(0.12, 0.22)
            else:
                pr = proud + rng.uniform(-0.04, 0.045)
            bt = tone + rng.uniform(-0.14, 0.14)
            nb = int(np.clip((a1 - max(a0, a_out)) * 0.9, 1, 4))
            kw = dict(clip=back_clip(0.14), skew1=sk, skew0=sk0 if k else 0.0, taper=0.45, tilt=0.045)
            exposed = a1 > a_out + 0.3
            if k == last and exposed:
                # Wave 2: the plate's end breaks back in steps, each layer ending short of the one below (stone_r_outcrop_sides). Squared ends read as boards.
                # The whole end steps, layer by layer, down to about 1.5 m into the bed: one deep body with one end plane showed as a big flat triangle at the high end.
                ae = a1 - rng.uniform(0.3, 0.75)
                n_at = pr
                depth = 0.0
                first = True
                while depth < 1.2:
                    t_l = rng.uniform(0.07, 0.2) if rng.uniform() < 0.6 else rng.uniform(0.2, 0.38)
                    j0, j1 = rng.uniform(0.0, 0.05, 2)
                    block(a0 + GAP, ae - GAP, w0 + GAP + j0, w1 - GAP - j1, n_at, n_at - t_l + LAM_GAP * 0.5, bt + rng.uniform(-0.12, 0.1), broken_end=True, corner=False, breaks=max(nb - 1, 1) if first else 1, **dict(kw, taper=0.15))
                    n_at -= t_l + LAM_GAP * 0.5
                    depth += t_l
                    ae += rng.uniform(0.08, 0.3) if rng.uniform() < 0.8 else -rng.uniform(0.05, 0.15)
                    first = False
                block(a0 + GAP, ae + rng.uniform(0.1, 0.4) - GAP, w0 + GAP, w1 - GAP, n_at, pr - 3.2, bt - 0.1, broken_end=True, breaks=nb, **kw)
            elif w1 - w0 > 0.62 and exposed and rng.uniform() < 0.7:
                # a ledge: the top layer is left over one side only
                wl = w0 + (w1 - w0) * rng.uniform(0.42, 0.68)
                lw0, lw1 = (w0 + GAP, wl) if lam_side < 0 else (wl, w1 - GAP)
                block(a0 + GAP, a1 - GAP - rng.uniform(0.0, 0.3), lw0, lw1, pr, pr - lam_t + LAM_GAP * 0.5, bt + 0.08, broken_end=False, breaks=1, **dict(kw, taper=0.9))
                block(a0 + GAP, a1 - GAP, w0 + GAP, w1 - GAP, pr - lam_t - LAM_GAP * 0.5, pr - 3.2, bt - 0.06, broken_end=False, breaks=nb, **kw)
            else:
                block(a0 + GAP, a1 - GAP, w0 + GAP, w1 - GAP, pr, pr - 3.2, bt, broken_end=k == last, breaks=nb, **kw)
            sk0 = sk
    w_c = w      # where the plates end: the crest

    # the crest and the back: the same beds' edges, stacked. From the top bed down each is broken into blocks along its length; the top two into short ones, some gone, which draws the crest's broken line.
    n_top = 0.2
    for j, t in enumerate(BED_T):
        n_bot = n_top - t
        a_end = 6.55 - 0.1 * j + rng.uniform(-0.22, 0.22)
        a_low = -2.4 - 0.35 * j
        # beds weather back unevenly: each has its own overall ledge, and each block stands out or back from it by a good deal, so the back is a broken stair and not coursed masonry
        w_end = W_BACK + LEAN * n_top + rng.uniform(-0.14, 0.12)
        short = j < 2
        a = a_end
        sk0 = 0.0
        while a > a_low:
            ln = rng.uniform(0.6, 1.5) if short else rng.uniform(0.9, 2.4)
            a0 = max(a - ln, a_low)
            we = w_end + rng.uniform(-0.1, 0.1)
            gone = short and rng.uniform() < 0.25 and 1.5 < a < a_end - 0.5
            sk = rng.uniform(-0.8, 0.8)
            if not gone:
                # the top bed is a plate of its own, beside the last plate; the lower ones run in under the plates
                block(a0 + GAP, a - GAP, (w_c + GAP) if j == 0 else (we - 1.3), we, n_top + rng.uniform(-0.03, 0.03) - GAP, n_bot + GAP, rng.uniform(0.3, 0.75), broken_end=a == a_end, chips_k=4.0, ch=0.028, skew0=sk, skew1=sk0, taper=0.2, breaks=2 + int(ln > 2.0))
            sk0 = sk
            a = a0
        n_top = n_bot
    print(f"outcrop: {len(blocks)} blocks")
    tones = np.array([b.tone for b in blocks], np.float32)

    # A core under it all, set in from the faces: nothing shows through a missing block.
    core = Hull([plane(N, world(3.0, -1.0, -0.16), 0.0), back_clip(0.3), plane(unit(A - W * 0.42 + N * 0.15), world(4.4, 0.0, -0.6), 0.03), plane(-A, world(-3.8, 0, 0), 0.0), plane(-W, world(0, -6.0, 0), 0.0), plane((0, 0, -1), (0, 0, -BOTTOM), 0.0)], center=world(3.0, -1.0, -1.0))

    # Slabs fallen on the lower plates, running on down into the ground: they share the plates' plane, so they end where the plates end, whatever the ground does.
    scree = []
    # (none near the high end: there they hung in the air beyond the plates' ends)
    for a_c, w_up, length, width, th, turn in ((3.7, 0.5, 0.95, 0.7, 0.15, 0.08), (2.3, 0.4, 0.7, 0.52, 0.12, -0.12), (1.5, 0.18, 0.45, 0.4, 0.09, 0.18), (0.85, 0.3, 0.5, 0.42, 0.1, -0.1), (3.0, 0.12, 0.42, 0.34, 0.08, 0.3)):
        w_at = a_c / ga + w_up
        Ah = unit(A + W * turn)
        Wh = unit(np.cross(N, Ah))
        if float(Wh @ W) < 0:
            Wh = -Wh
        c = world(a_c, w_at, 0.0)
        n_top_ = unit(N + Wh * rng.uniform(-0.05, 0.03) + Ah * rng.uniform(-0.05, 0.05))
        scree.append(Hull([plane(n_top_, c + N * th, 0.02), plane(-N, c - N * 0.08, 0.0), plane(unit(Ah + N * 0.4), c + Ah * width * 0.5, 0.02), plane(unit(-Ah + N * 0.4), c - Ah * width * 0.5, 0.02),
                           plane(unit(Wh + N * 0.5 + Ah * rng.uniform(-0.6, 0.6)), c + Wh * length * 0.3, 0.025), plane(-Wh, c - Wh * 3.0, 0.0)], center=c - Wh * 0.1, chamfer=0.02))

    # Rubble at the foot of the back and the high end (stone_r_outcrop_sides): small blocks of the same beds, hard against the wall, their roots hidden by it and the ground.
    for a_r, out, sz in RUBBLE:
        z_r = rng.uniform(-0.08, 0.06)
        n_r = (z_r - float(A[2]) * a_r - float(W[2]) * (W_BACK + out)) / (LEAN * float(W[2]) + float(N[2]))
        if n_r > -0.3:
            continue      # (toward the low tip the wall is under the ground)
        c = world(a_r, W_BACK + LEAN * n_r + out, n_r)
        pl = []
        for ax in (N, -N, A, -A, W, -W):
            nn = unit(ax + rng.normal(size=3) * 0.1)
            pl.append(plane(nn, c + nn * sz * rng.uniform(0.6, 1.1)))
        pl.append(plane((0, 0, -1), (0, 0, -0.7)))
        scree.append(Hull(pl, center=c, chamfer=0.02))

    lam = Beds(seed + 3, N, thick=(0.06, 0.2), setback=0.005, notch=0.004, notch_w=0.012, wobble=0.012, wobble_f=1.0)
    lam.broken = (-0.1, 0.25)
    grooves = [Groove(world(a, w_, 0.1), unit(W + A * rng.uniform(-0.35, 0.35)), ln, 0.014, 0.012, seed=int(a * 10)) for a, w_, ln in ((4.4, -0.9, 0.6), (2.6, -0.2, 0.7), (5.3, -1.8, 0.5), (5.7, -2.9, 0.4), (4.9, -0.4, 0.4))]

    WARP = 0.045   # the plates' long lines bow a little: dead straight, they read as planks

    # The root (send-back): on a hill the ground falls away on the low side, and the stack's narrow buried end showed as a stem, a T, the underside of a pile of lumber.
    # Below Z_ROOT the outcrop's own cross-section at Z_ROOT carries on down and flares out by FLARE per metre (to at most ROOT_OUT), so whatever the ground uncovers is bedrock widening into the hill.
    Z_ROOT, FLARE, ROOT_OUT = -0.3, 0.6, 0.75

    def root(Q):
        d = np.ones(len(Q), np.float32)
        m = Q[:, 2] < Z_ROOT
        if m.any():
            q = Q[m].copy()
            depth = Z_ROOT - q[:, 2]
            q[:, 2] = Z_ROOT
            base = np.minimum(rc.stack_field(blocks, q, 0.0)[0], core.field(q))
            # (where a shore or a bank uncovered a lot of it, a clean flare read as a plinth: it breaks in lumps and steps of the beds)
            rough = 0.14 * nz.fbm(Q[m] * np.float32(0.7) + np.float32(3.0), 2) * smoothstep(0.0, 0.5, depth) + 0.06 * np.sin(Q[m] @ N * 9.0)
            d[m] = (base - np.minimum(depth * FLARE, ROOT_OUT) + rough) / 1.25
        return d

    def f(P):
        Q = rc.sine_warp(P, seed, WARP, 3.6)
        d, which = rc.stack_field(blocks, Q, BAND)
        d = np.minimum(d, core.field(Q))
        d = np.minimum(d, union_hulls(scree, Q))
        d = np.minimum(d, root(Q))
        d = np.maximum(d, -(P[:, 2] + BOTTOM))
        near = np.abs(d) < BAND
        if near.any():
            q = Q[near]
            dn = d[near]
            dn = dn + lam.offset(q) * across_beds(lambda x: rc.stack_field(blocks, x, 0.0)[0], q, N)
            dn = apply_grooves(grooves, q, dn, nz)
            busy = smoothstep(-0.12, 0.3, nz.fbm(q * 0.6 + 5.0, 2))
            dn = finish(q, dn, nz, busy, voxel=VOX[0])
            d = d.copy()
            d[near] = dn
        return d

    def tone(P):
        d, which = rc.stack_field(blocks, P, 0.0)
        # the core and the scree have no block: a calm middle tone
        return np.where(d > 0.03, 0.62, tones[which])

    def form(P):
        Q = rc.sine_warp(P, seed, WARP, 3.6)
        d, _ = rc.stack_field(blocks, Q, 0.0)
        # the game mesh closes the joints (a gap one voxel wide shatters a decimated mesh); they come back in the bake
        d = np.minimum(d - GAP - 0.006, core.field(Q))
        d = np.minimum(d, union_hulls(scree, Q))
        d = np.minimum(d, root(Q))
        return np.maximum(d, -(P[:, 2] + BOTTOM))

    f.form = form
    k = OUTCROP_SCALE

    def f_scaled(P):
        return f(P / k) * k

    def tone_scaled(P):
        return tone(P / k)

    def form_scaled(P):
        return form(P / k) * k

    f_scaled.form = form_scaled
    return f_scaled, tone_scaled, (-5.6 * k, -4.4 * k, -(BOTTOM + 0.1) * k), (5.4 * k, 5.2 * k, 3.2 * k)




# ---------------------------------------------------------------- the coast, after art/inbox/stone_r_coast: the same beds, at the sea

LEDGE_BEDS = [  # top of the bed where y = 0, thickness, how far its front reaches out (-y), its ends along x, tone
    (1.72, 0.2, -1.5, -1.6, 1.2, 0.62), (1.52, 0.5, -2.35, -2.75, 2.0, 0.5), (1.02, 0.14, -2.75, -2.1, 1.3, 0.7),
    (0.88, 0.62, -1.95, -3.0, 2.75, 0.45), (0.26, 0.24, -2.5, -2.4, 2.9, 0.66), (0.02, 0.7, -1.2, -3.0, 3.0, 0.6),
]


def ledge_beds(rng):
    """Stone wave 2: many thin beds (6-28 cm) instead of LEDGE_BEDS' six thick ones (a concrete slab from above, a ruin from its ends). The upper beds recede into the hill in steps, so the
    top is a broken stair and no tread is broad; the beds shorten towards the top, so the ends taper into the slope; each juts out its own way. Same tuple as LEDGE_BEDS."""
    beds = []
    zt = 1.85
    while zt > -0.55:
        th = rng.uniform(0.06, 0.16) if rng.uniform() < 0.6 else rng.uniform(0.16, 0.28)
        depth = 1.85 - zt
        front = -0.9 - 1.7 * smoothstep(0.0, 1.3, depth) + rng.uniform(-0.35, 0.3)
        half = 1.5 + 1.4 * smoothstep(0.0, 1.5, depth) + rng.uniform(-0.35, 0.35)
        mid = rng.uniform(-0.35, 0.35)
        beds.append((zt, th, front, mid - half, mid + half, rng.uniform(0.4, 0.72)))
        zt -= th + 0.012
    return beds


def ledge_field(seed=21):
    """rock_ledge: thin beds jutting out of a steep hillside, front toward -Y, each bed broken into blocks that reach out their own way, the back going into the hill (Scatter's downhill stands it level, its back buried)."""
    rng = np.random.RandomState(seed)
    nz = sc.Noise(seed)
    # (Nearly level beds in equal courses, broken by upright joints, read as a dry-stone wall: they dip and run on, and the joints are few and slanted.)
    # (wave 2: the beds dip back into the hill, so the hill swallows each tread a metre or two back and the outer edges tilt up, as in stone_r_coast; dipping out of it, the top bed was a broad slab)
    N = unit((0.15, 0.3, 1.0))
    Y = unit((0.0, 1.0, -0.3))
    X = unit(np.cross(Y, N))
    if X[0] < 0:
        X = -X
    blocks = []

    def world(x, y, n):
        return X * x + Y * y + N * n

    for zt, th, yf, x0, x1, tone in ledge_beds(rng):
        x = x0
        while x < x1 - 0.1:
            ln = min(rng.uniform(0.9, 2.6), x1 - x)
            if x1 - (x + ln) < 0.9:
                ln = x1 - x
            xa, xb = x, x + ln
            front = yf + rng.uniform(-0.28, 0.3)
            sk0, sk1 = rng.uniform(-0.5, 0.5), rng.uniform(-0.5, 0.5)
            top = zt + rng.uniform(-0.035, 0.035)
            xm = (xa + xb) * 0.5
            pl = [plane(N + Y * rng.uniform(-0.02, 0.02) + X * rng.uniform(-0.02, 0.02), world(xm, 0.0, top), 0.03),
                  plane(-N, world(xm, 0.0, top - th), 0.0),
                  plane(unit(-Y + X * rng.uniform(-0.35, 0.35) + N * rng.uniform(-0.05, 0.3)), world(xm, front, top), 0.04),
                  plane(Y, world(xm, 3.6, top), 0.0),
                  plane(unit(X + Y * sk1 * 1.2), world(xb - 0.012, 0.0, top), 0.03),
                  plane(unit(-X - Y * sk0 * 1.2), world(xa + 0.012, 0.0, top), 0.03)]
            c = world(xm, (front + 3.6) * 0.5, top - th * 0.5)
            h = Hull(pl, center=c)
            big = [rc.edge_spall(h, 0, 2, rng.uniform(0.1, 0.9), rng.uniform(0.03, 0.09), rng.uniform(0.1, 0.32), rng.uniform(0.3, 0.8), rng, jag=3, chamfer=0.012) for _ in range(3)]
            corners = [world(a, b, n) for a in (xa - 0.5, xb + 0.5) for b in (front - 0.5, 3.8) for n in (top - th - 0.1, top + 0.1)]
            blocks.append(Block(h, rc.edge_chips(h, rng, 3, (0.04, 0.12), (0.005, 0.016), chamfer=0.004), corners, float(np.clip(tone + rng.uniform(-0.12, 0.12), 0, 1)), big=big))
            x = xb
    tones = np.array([b.tone for b in blocks], np.float32)
    print(f"ledge: {len(blocks)} blocks")
    # what ties it to the hill: behind the fronts and under the beds
    core = Hull([plane(N, world(0.0, 0.0, 1.45), 0.05), plane(unit(-Y + N * 0.25), world(0.0, -0.75, 0.5), 0.05), plane(Y, world(0.0, 3.5, 0.0), 0.0), plane(X, world(2.6, 0.0, 0.0), 0.05), plane(-X, world(-2.7, 0.0, 0.0), 0.05), plane((0, 0, -1), (0, 0, -0.7), 0.0)], center=world(0.0, 1.2, 0.3))
    lam = Beds(seed + 3, N, thick=(0.05, 0.16), setback=0.004, notch=0.004, notch_w=0.012, wobble=0.012, wobble_f=1.0)
    lam.broken = (-0.1, 0.25)
    WARP = 0.03

    def f(P):
        Q = rc.sine_warp(P, seed, WARP, 3.0)
        d, _ = rc.stack_field(blocks, Q, BAND)
        d = np.minimum(d, core.field(Q))
        d = np.maximum(d, -(P[:, 2] + 0.7))
        near = np.abs(d) < BAND
        if near.any():
            q = Q[near]
            dn = d[near] + lam.offset(q) * across_beds(lambda x: rc.stack_field(blocks, x, 0.0)[0], q, N)
            dn = finish(q, dn, nz, smoothstep(-0.12, 0.3, nz.fbm(q * 0.6 + 5.0, 2)), voxel=VOX[0])
            d = d.copy()
            d[near] = dn
        return d

    def tone(P):
        d, which = rc.stack_field(blocks, P, 0.0)
        return np.where(d > 0.03, 0.55, tones[which])

    def form(P):
        Q = rc.sine_warp(P, seed, WARP, 3.0)
        d, _ = rc.stack_field(blocks, Q, 0.0)
        return np.maximum(np.minimum(d - 0.016, core.field(Q)), -(P[:, 2] + 0.7))

    f.form = form
    return f, tone, (-3.6, -3.6, -0.8), (3.6, 3.9, 2.4)


# (w0, w1, height along the plate): the plates of the sea stack, left to right. Their tops step down from the high side, each ending its own way.
STACK_PLATES = [(-3.5, -2.85, 5.9), (-2.85, -2.3, 7.2), (-2.3, -1.45, 6.7), (-1.45, -0.95, 8.8), (-0.95, -0.15, 8.3), (-0.15, 0.3, 10.3), (0.3, 1.2, 11.1), (1.2, 1.75, 10.4), (1.75, 2.6, 11.9), (2.6, 3.1, 9.6)]


def stack_plates(rng):
    """Stone wave 2: thinner plates (30-65 cm, STACK_PLATES had 45-90), more of them, their tops climbing to the high side in a ragged stair and falling off past it. Same tuple as STACK_PLATES."""
    out = []
    w = -3.1
    while w < 2.9:
        wd = rng.uniform(0.3, 0.65)
        top = 5.6 + 5.6 * smoothstep(-3.0, 2.2, w) + rng.uniform(-0.9, 0.7) - (2.4 if w > 2.3 else 0.0)
        out.append((w, w + wd, top))
        w += wd
    return out


def sea_stack_field(seed=11):
    """rock_sea_stack: a leaning stack of thick tilted plates, in blocks that step up to a broken top, the waves' fluting at the foot, fallen slabs round it. Its silhouette stands on the horizon of the village views: one tall leaning mass with a stepped top. (The old note holds: regular joints read as a masonry tower.)"""
    rng = np.random.RandomState(seed)
    nz = sc.Noise(seed)
    Nn = unit((0.9, 0.28, 0.3))
    A = unit(np.array((0, 0, 1), np.float32) - Nn * float(Nn[2]))
    Bx = unit(np.cross(Nn, A))
    O = np.array((1.3, 0.0, -0.9), np.float32)
    blocks = []

    def world(w, a, b):
        return O + Nn * w + A * a + Bx * b

    def half(w, a):
        return (1.75 * math.sqrt(max(1.0 - (w / 4.0) ** 2, 0.05)) + 0.35) * (1.0 - 0.35 * max(a, 0.0) / 12.0)   # (wave 2: 2.55 + 0.4 wide made a fist; a slab-stack is thinner across)

    for w0, w1, a_top in stack_plates(rng):
        a = a_top
        k = 0
        wm = (w0 + w1) * 0.5
        sk_up = 0.0
        while a > -3.0:
            # short blocks at the top, long calm ones below
            ln = rng.uniform(0.6, 1.3) if k < 1 else rng.uniform(1.6, 3.4)   # (wave 2: 2.6-5.5 m blocks under a row of short top blocks read as a stack of boxes)
            a0 = max(a - ln, -3.0)
            am = (a0 + a) * 0.5
            hb = half(wm, am)
            b0 = -hb + rng.uniform(-0.3, 0.35)   # (wave 2: +-0.12 left the stack's sides one flat wall)
            b1 = hb + rng.uniform(-0.35, 0.3)
            proud = rng.uniform(-0.16, 0.16)   # (wave 2: the outer plate face read as one smooth wall at +-6 cm)
            sk = rng.uniform(-0.8, 0.8)   # (wave 2: +-0.35 left level steps: a stack of boxes from above)
            n_top = unit(A + Bx * sk_up * 0.5 + Nn * rng.uniform(-0.35, 0.35))
            pl = [plane(Nn + A * rng.uniform(-0.015, 0.015) + Bx * rng.uniform(-0.03, 0.03), world(w1 + proud, am, 0.0), 0.03),
                  plane(-Nn + A * rng.uniform(-0.015, 0.015) + Bx * rng.uniform(-0.03, 0.03), world(w0 - proud * 0.5, am, 0.0), 0.03),
                  plane(n_top, world(wm, a - 0.015, 0.0), 0.04),
                  plane(unit(-A + Bx * sk * 0.5), world(wm, a0 + 0.015, 0.0), 0.03),
                  plane(unit(Bx + A * 0.1 + Nn * rng.uniform(-0.15, 0.15)), world(wm, am, b1), 0.04),
                  plane(unit(-Bx + A * 0.1 + Nn * rng.uniform(-0.15, 0.15)), world(wm, am, b0), 0.04)]
            h = Hull(pl, center=world(wm, am, 0.0))
            h.refine(rng, per_face=2, faces=[0, 1], tilt=(1.0, 3.0))
            corners = [world(v, u, t) for v in (w0 - 0.5, w1 + 0.5) for u in (a0 - 0.8, a + 0.8) for t in (b0 - 0.8, b1 + 0.8)]
            big = [rc.edge_spall(h, 2, int(rng.choice([4, 5])), rng.uniform(0.15, 0.85), rng.uniform(0.08, 0.2), rng.uniform(0.2, 0.5), rng.uniform(0.4, 1.0), rng, jag=3, chamfer=0.02) for _ in range(2)]   # (wave 2: broken top edges)
            blocks.append(Block(h, rc.edge_chips(h, rng, 4, (0.05, 0.14), (0.006, 0.02), chamfer=0.004), corners, float(rng.uniform(0.3, 0.8)), margin=0.2, big=big))
            sk_up = sk
            a = a0
            k += 1
    tones = np.array([b.tone for b in blocks], np.float32)
    print(f"stack: {len(blocks)} blocks")
    # a core, so no gap between plates ever shows daylight
    core = Hull([plane(Nn, world(3.0, 0, 0)), plane(-Nn, world(-3.4, 0, 0)), plane(unit(Bx + A * 0.12), world(0, 0, 2.3)), plane(unit(-Bx + A * 0.12), world(0, 0, -2.3)), plane(A, world(0, 9.0, 0)), plane((0, 0, -1), (0, 0, -2.6))], center=world(0, 3.0, 0), chamfer=0.1)
    # fallen slabs round the foot
    slabs = []
    for x, y, r, th in ((3.0, 1.5, 0.85, 0.5), (3.5, -0.8, 0.7, 0.4), (1.9, -2.5, 0.8, 0.45), (-1.4, -2.5, 0.7, 0.35), (-2.7, 1.3, 0.85, 0.55), (0.5, 2.6, 0.7, 0.42), (-3.0, -1.0, 0.55, 0.3)):
        c = np.array((x, y, th * 0.2), np.float32)
        pl = [plane(unit(rng.normal(size=3) * (1, 1, 0.1) + (0, 0, 3.0)), c + np.array((0, 0, th * 0.6), np.float32), 0.03), plane((0, 0, -1), (0, 0, -2.6), 0.0)]
        for a in np.arange(0.0, 6.28, 6.28 / 5.0) + rng.uniform(0, 1):
            n = unit((math.cos(a), math.sin(a), rng.uniform(0.1, 0.4)))
            pl.append(plane(n, c + n * r * rng.uniform(0.8, 1.2), 0.04))
        slabs.append(Hull(pl, center=c, chamfer=0.04))
    lam = Beds(seed + 3, Nn, thick=(0.08, 0.25), setback=0.006, notch=0.005, notch_w=0.014, wobble=0.015, wobble_f=0.8)
    lam.broken = (-0.1, 0.25)
    WARP = 0.05

    def foot(P):
        # the waves' work: a notch and flutes, stronger the lower it is
        lowz = 1.0 - smoothstep(0.3, 3.2, P[:, 2])
        flutes = np.abs(np.sin((P[:, 0] * 2.1 + P[:, 1] * 1.6) + 0.6 * nz.fbm(P * np.array((0.6, 0.6, 0.1), np.float32) + 1.0, 2)))
        return lowz * (0.22 + 0.2 * flutes)

    def f(P):
        Q = rc.sine_warp(P, seed, WARP, 4.0)
        d, _ = rc.stack_field(blocks, Q, BAND)
        d = np.minimum(d, core.field(Q)) + foot(P)
        d = np.minimum(d, union_hulls(slabs, Q))
        d = np.maximum(d, -(P[:, 2] + 2.6))
        near = np.abs(d) < BAND
        if near.any():
            q = Q[near]
            dn = d[near] + lam.offset(q) * across_beds(lambda x: rc.stack_field(blocks, x, 0.0)[0], q, Nn)
            dn = finish(q, dn, nz, smoothstep(-0.12, 0.3, nz.fbm(q * 0.6 + 5.0, 2)), voxel=VOX[0])
            d = d.copy()
            d[near] = dn
        return d

    def tone(P):
        d, which = rc.stack_field(blocks, P, 0.0)
        return np.where(d > 0.03, 0.55, tones[which])

    def form(P):
        Q = rc.sine_warp(P, seed, WARP, 4.0)
        d, _ = rc.stack_field(blocks, Q, 0.0)
        d = np.minimum(d - 0.03, core.field(Q)) + foot(P)
        return np.maximum(np.minimum(d, union_hulls(slabs, Q)), -(P[:, 2] + 2.6))

    f.form = form
    return f, tone, (-6.2, -5.0, -2.7), (6.2, 5.0, 12.8)

# ---------------------------------------------------------------- scree: the outcrop's fallen blocks (wave 2)

def scree_field(seed=9):
    """rock_scree: a skirt of fallen blocks and broken slabs of the outcrop's beds, half buried, big ones at the uphill edge (-Y here, the back after the export's turn) and smaller ones trailing
    downhill (+Y, the glTF front). Scatter uses it twice: at the feet of cliffs (rock_scree, rock_scree_slope) and as the outcrop's rubble (rock_outcrop_rubble, placed downhill of each outcrop).
    Every piece is a chamfered hull with its own bedding tilt; tops stand 4-30 cm proud of the ground and the rest is buried, so on any slope it reads as broken rock in the ash, not set on it."""
    rng = np.random.RandomState(seed)
    nz = sc.Noise(seed)
    blocks = []
    # (count, length range, where along y, half-width of the fan at that y)
    groups = ((8, (0.42, 0.85), (-1.7, -0.3)), (16, (0.2, 0.4), (-1.5, 1.0)), (30, (0.08, 0.18), (-1.3, 1.9)))
    placed = []
    for count, (l0, l1), (y0, y1) in groups:
        tries = 0
        n_ok = 0
        while n_ok < count and tries < 400:
            tries += 1
            y = rng.uniform(y0, y1)
            half = 1.1 + 0.55 * (y + 1.7)
            x = rng.normal(0.0, half * 0.5)
            if abs(x) > 2.0:
                continue
            L = rng.uniform(l0, l1)
            # small pieces may sit close to big ones, never inside
            if any(np.hypot(x - px, y - py) < (L + pl) * 0.42 for px, py, pl in placed):
                continue
            placed.append((x, y, L))
            n_ok += 1
            Wd = L * rng.uniform(0.45, 0.85)
            T = L * rng.uniform(0.3, 0.55) if L > 0.3 else L * rng.uniform(0.4, 0.75)
            yaw = rng.uniform(0, math.tau)
            # its own bed: tilted 5-28 degrees, mostly leaning downhill
            tilt = math.radians(rng.uniform(5, 28))
            ax = unit((math.cos(yaw), math.sin(yaw), 0.0))
            ay = unit(np.cross((0, 0, 1), ax))
            up = unit(np.array((0, 0, 1), np.float32) * math.cos(tilt) + unit(ay * 0.6 + np.array((0, 1, 0), np.float32) * 0.4) * math.sin(tilt))
            ax = unit(ax - up * float(ax @ up))
            ay = unit(np.cross(up, ax))
            show = rng.uniform(0.5, 0.85) * T
            c = np.array((x, y, show - T * 0.5), np.float32)
            j = lambda: rng.normal(size=3) * 0.08
            pl = [plane(unit(up + j() * 0.6), c + up * T * 0.5, 0.01 + 0.012 * L), plane(-up, c - up * T * 0.5, 0.0),
                  plane(unit(ax + j()), c + ax * L * 0.5, 0.012 + 0.014 * L), plane(unit(-ax + j()), c - ax * L * 0.5, 0.012 + 0.014 * L),
                  plane(unit(ay + j()), c + ay * Wd * 0.5, 0.012 + 0.014 * L), plane(unit(-ay + j()), c - ay * Wd * 0.5, 0.012 + 0.014 * L)]
            # a corner or two broken off: no box survives a fall
            for _ in range(rng.randint(1, 3)):
                nc = unit(up * rng.uniform(0.3, 1.0) + ax * rng.choice([-1, 1]) * rng.uniform(0.4, 1.0) + ay * rng.choice([-1, 1]) * rng.uniform(0.4, 1.0))
                pl.append(plane(nc, c + nc * rng.uniform(0.3, 0.42) * (L + Wd + T) * 0.5, 0.012))
            h = Hull(pl, center=c)
            r = (L + Wd + T) * 0.6
            corners = [c + np.array((sx, sy, sz), np.float32) * r for sx in (-1, 1) for sy in (-1, 1) for sz in (-1, 1)]
            chips = rc.edge_chips(h, rng, 2 if L > 0.3 else 0, (0.03, 0.08), (0.004, 0.012), chamfer=0.004) if L > 0.3 else []
            # the bigger slabs keep a step of their bed: a bite off the top edge (soap bars otherwise)
            big = [rc.edge_spall(h, 0, int(rng.randint(2, 6)), rng.uniform(0.2, 0.8), T * rng.uniform(0.25, 0.45), L * rng.uniform(0.2, 0.4), L * rng.uniform(0.3, 0.7), rng, jag=3, chamfer=0.01)
                   for _ in range(1 if L > 0.28 and rng.uniform() < 0.75 else 0)]
            blocks.append(Block(h, chips, corners, float(rng.uniform(0.3, 0.8)), margin=0.06, big=big))
    tones = np.array([b.tone for b in blocks], np.float32)
    print(f"scree: {len(blocks)} pieces")
    BOT = 0.45

    def f(P):
        d, _ = rc.stack_field(blocks, P, BAND)
        d = np.maximum(d, -(P[:, 2] + BOT))
        near = np.abs(d) < BAND
        if near.any():
            q = P[near]
            dn = finish(q, d[near], nz, smoothstep(-0.12, 0.3, nz.fbm(q * 0.9 + 5.0, 2)), voxel=VOX[0])
            d = d.copy()
            d[near] = dn
        return d

    def tone(P):
        d, which = rc.stack_field(blocks, P, 0.0)
        return np.where(d > 0.03, 0.55, tones[which])

    def form(P):
        d, _ = rc.stack_field(blocks, P, 0.0)
        return np.maximum(d, -(P[:, 2] + BOT))

    f.form = form
    return f, tone, (-2.4, -2.3, -BOT - 0.05), (2.4, 2.6, 0.6)


def pebbles_field(seed=10):
    """rock_pebbles: a bed of water-worn pebbles and cobbles (stone_r_coast's beaches), flattened ellipsoids packed in a band, the bigger ones in its middle, half sunk in the sand."""
    rng = np.random.RandomState(seed)
    nz = sc.Noise(seed)
    peb = []    # (centre, rotation, radii)
    placed = []
    for count, (r0, r1) in ((16, (0.11, 0.2)), (34, (0.065, 0.11))):   # (pebbles under 6 cm decimated to hexagons)
        n_ok, tries = 0, 0
        while n_ok < count and tries < 3000:
            tries += 1
            x = rng.normal(0.0, 0.62)
            y = rng.normal(0.0, 0.42)
            if (x / 1.55) ** 2 + (y / 1.05) ** 2 > 1.0:
                continue
            r = rng.uniform(r0, r1) * (1.0 - 0.35 * min((x / 1.55) ** 2 + (y / 1.05) ** 2, 1.0))
            if any(np.hypot(x - px, y - py) < (r + pr) * 0.85 for px, py, pr in placed):
                continue
            placed.append((x, y, r))
            n_ok += 1
            a = rng.uniform(0, math.tau)
            ca, sa = math.cos(a), math.sin(a)
            R = np.array(((ca, -sa, 0.0), (sa, ca, 0.0), (0.0, 0.0, 1.0)), np.float32)
            radii = np.array((r, r * rng.uniform(0.6, 0.9), r * rng.uniform(0.35, 0.55)), np.float32)
            peb.append((np.array((x, y, radii[2] * rng.uniform(0.1, 0.45)), np.float32), R, radii))
    print(f"pebbles: {len(peb)}")
    tones = np.array([rng.uniform(0.3, 0.8) for _ in peb], np.float32)

    def stones(P):
        d = np.full(len(P), 1.0, np.float32)
        which = np.zeros(len(P), np.int32)
        for i, (c, R, rad) in enumerate(peb):
            m = (np.abs(P[:, 0] - c[0]) < rad[0] + 0.05) & (np.abs(P[:, 1] - c[1]) < rad[0] + 0.05) & (P[:, 2] < c[2] + rad[2] + 0.05)
            if not m.any():
                continue
            q = (P[m] - c) @ R
            k = np.linalg.norm(q / rad, axis=1)
            v = (k - 1.0) * float(rad.min()) + 0.12 * float(rad.min()) * nz.fbm(P[m] * np.float32(0.55 / float(rad.min())) + np.float32(i * 1.7), 1)   # (perfect ellipsoids read as eggs)
            cur = d[m]
            closer = v < cur
            cur[closer] = v[closer]
            d[m] = cur
            w = which[m]
            w[closer] = i
            which[m] = w
        return d, which

    def f(P):
        d, _ = stones(P)
        d = np.maximum(d, -(P[:, 2] + 0.12))
        near = np.abs(d) < 0.02
        if near.any():
            d = d.copy()
            d[near] = d[near] + 0.002 * nz.fbm(P[near] * 18.0, 2)
        return d

    def tone(P):
        d, which = stones(P)
        return np.where(d > 0.02, 0.55, tones[which])

    def form(P):
        return np.maximum(stones(P)[0], -(P[:, 2] + 0.12))

    f.form = form
    return f, tone, (-1.8, -1.3, -0.15), (1.8, 1.3, 0.25)


import rocks_weathered as rw  # noqa: E402

rw.VOX = VOX

ROCKS = {
    # id: field factory, voxel, game triangles, bake extrusion, ray, tile/tex, far-plan
    "rock_boulder_round": dict(field=rw.field_for("rock_boulder_round"), far=320, keep_below=-0.3, voxel=0.012, tris=2600, extrusion=0.05, ray=0.16, plan={
        "asset": "rock_boulder_round", "budget_tris": [800, 4000], "ground": {"sink_min": 0.1, "sink_max": 0.5},
        "parts": [{"name": "rock", "center": [0.05, 0.0, 1.15], "size": [3.97, 3.64, 3.02], "attach": "ground", "islands": [1, 12], "tol": 0.25, "open": True}]}),
    "rock_boulder_flat": dict(field=rw.field_for("rock_boulder_flat"), far=260, keep_below=-0.3, voxel=0.012, tris=2000, extrusion=0.05, ray=0.16, seed=2, plan={
        "asset": "rock_boulder_flat", "budget_tris": [800, 3000], "ground": {"sink_min": 0.1, "sink_max": 0.6},
        "parts": [{"name": "rock", "center": [0.0, 0.0, 0.3], "size": [4.8, 3.4, 1.65], "attach": "ground", "islands": [1, 12], "tol": 0.3, "open": True}]}),
    "rock_boulder_moss": dict(field=rw.field_for("rock_boulder_moss"), far=240, keep_below=-0.3, voxel=0.01, tris=1800, extrusion=0.05, ray=0.16, seed=3, alpha_moss=True, plan={
        "asset": "rock_boulder_moss", "budget_tris": [800, 2500], "ground": {"sink_min": 0.1, "sink_max": 0.6},
        "parts": [{"name": "rock", "center": [0.0, 0.0, 0.4], "size": [3.0, 2.7, 1.85], "attach": "ground", "islands": [1, 12], "tol": 0.3, "open": True}]}),
    "rock_medium_a": dict(field=rw.field_for("rock_medium_a"), keep_below=-0.2, voxel=0.006, form_voxel=0.012, tris=780, bake=512, extrusion=0.025, ray=0.08, seed=4, plan={
        "asset": "rock_medium_a", "budget_tris": [300, 1000], "ground": {"sink_min": 0.05, "sink_max": 0.4},
        "parts": [{"name": "rock", "center": [0.0, 0.0, 0.2], "size": [1.14, 1.12, 0.76], "attach": "ground", "islands": [1, 4], "tol": 0.35, "open": True}]}),
    "rock_medium_b": dict(field=rw.field_for("rock_medium_b"), keep_below=-0.25, voxel=0.006, form_voxel=0.012, tris=780, bake=512, extrusion=0.025, ray=0.08, seed=5, plan={
        "asset": "rock_medium_b", "budget_tris": [300, 1000], "ground": {"sink_min": 0.05, "sink_max": 0.45},
        "parts": [{"name": "rock", "center": [0.0, 0.0, 0.3], "size": [0.9, 0.9, 1.05], "attach": "ground", "islands": [1, 4], "tol": 0.35, "open": True}]}),
    # (rock_ledge and rock_sea_stack: first tries, NOT shipped, the game keeps rocks_sdf.py's. The ledge reads as a ruin from its ends and as a concrete slab from above, the stack as a fist. See the working notes)
    "rock_ledge": dict(field=scaled(ledge_field, 0.86), far=420, keep_below=-0.55, voxel=0.014, tris=2800, bake=1024, turn=False, extrusion=0.05, ray=0.16, seed=6, plan={
        "asset": "rock_ledge", "budget_tris": [1000, 3200], "ground": {"sink_min": 0.2, "sink_max": 0.9},
        "parts": [{"name": "rock", "center": [0.0, 0.5, 0.5], "size": [6.0, 6.0, 2.6], "attach": "ground", "islands": [1, 14], "tol": 0.3, "open": True}]}),
    "rock_sea_stack": dict(field=sea_stack_field, far=560, keep_below=-2.2, voxel=0.03, form_voxel=0.05, tris=3800, bake=2048, extrusion=0.07, ray=0.2, seed=7, plan={
        "asset": "rock_sea_stack", "budget_tris": [1500, 4200], "ground": {"sink_min": 0.5, "sink_max": 2.8},
        "parts": [{"name": "rock", "center": [0.0, 0.0, 4.5], "size": [9.4, 7.5, 14.5], "attach": "ground", "islands": [1, 14], "tol": 0.3, "open": True}]}),
    "rock_sea_boulder": dict(field=rw.field_for("rock_sea_boulder"), far=240, keep_below=-0.3, voxel=0.01, tris=1400, extrusion=0.05, ray=0.16, seed=8, plan={
        "asset": "rock_sea_boulder", "budget_tris": [600, 2000], "ground": {"sink_min": 0.1, "sink_max": 0.6},
        "parts": [{"name": "rock", "center": [0.0, 0.0, 0.4], "size": [2.6, 2.1, 1.75], "attach": "ground", "islands": [1, 6], "tol": 0.3, "open": True}]}),
    # wave 2: one patch of fallen blocks for the feet of cliffs and for the outcrop's rubble skirt (no far mesh: Scatter culls it at about 90 m)
    "rock_scree": dict(field=scree_field, keep_below=-0.2, voxel=0.008, form_voxel=0.016, tris=1100, bake=1024, turn=True, extrusion=0.03, ray=0.1, seed=9, plan={
        "asset": "rock_scree", "budget_tris": [500, 1400], "ground": {"sink_min": 0.05, "sink_max": 0.5},
        "parts": [{"name": "rock", "center": [0.0, 0.0, 0.0], "size": [4.2, 4.2, 0.6], "attach": "ground", "islands": [10, 60], "tol": 0.5, "open": True}]}),
    "rock_pebbles": dict(field=pebbles_field, keep_below=-0.1, voxel=0.006, form_voxel=0.012, tris=1100, bake=1024, extrusion=0.02, ray=0.06, seed=10, plan={
        "asset": "rock_pebbles", "budget_tris": [400, 1200], "ground": {"sink_min": 0.03, "sink_max": 0.2},
        "parts": [{"name": "rock", "center": [0.0, 0.0, 0.0], "size": [3.2, 2.2, 0.2], "attach": "ground", "islands": [20, 140], "tol": 0.5, "open": True}]}),
    "rock_outcrop": dict(field=outcrop_field, far=480, far_trim=-0.8, keep_below=-0.9, concept="art/inbox/stone_03_outcrop_turnaround/outcrop_turnaround.png", voxel=0.014, tris=5000, bake=2048, turn=True, extrusion=0.05, ray=0.16, plan={
        "asset": "rock_outcrop", "budget_tris": [1000, 5200], "ground": {"sink_min": 0.2, "sink_max": 1.6},
        "parts": [{"name": "rock", "center": [-0.09, 0.57, 0.42], "size": [9.0, 7.27, 3.89], "attach": "ground", "islands": [1, 20], "tol": 0.3, "open": True}]}),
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
        rig.render_view([seen], os.path.join(OUT, f"{rid}_close_{int(az)}.png"), az=az, el=float(ARGS.get("el", "18")), res=1100, samples=32, proxy=False, close=True)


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
