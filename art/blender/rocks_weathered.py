"""Weathered field rocks (the stone rollout, decision 4: no faceted rocks; the working notes). Old stone that frost and rain have worked on for thousands of years: big soft masses, wide rounded shoulders, one old crack with worn lips,
long curved sheets peeling off a flank, rain pans on top, a crust of fine cracks. Big planes only where stone really splits (that's rock_outcrop, in rocks_premium.py). After art/inbox/stone_r_boulder_turnaround and stone_r_rocks_family.

Built through rocks_premium.py, same stages and the same contracts as the other rocks:
    & $blender -b --factory-startup --python-exit-code 1 --python art\\blender\\rocks_premium.py -- --stage=form --only=rock_boulder_round --voxel=0.03 --closeups=30,210
    & $blender -b --factory-startup --python-exit-code 1 --python art\\blender\\rocks_premium.py -- --stage=full --only=rock_boulder_round --ship

A rock is a table (`SPECS`), big to small:
    masses     soft_hull: planes meeting over a rounding radius k. Big convex faces that turn into each other: the primary form, never a facet, never a ball. Merged with a soft union.
    joints     cracks: a V with a wider slump round it, the side below it standing a little lower (one layer lapping over the next), fading out along their length.
    sheets     exfoliation: long curved sheets side by side, a sawtooth along a slowly bent coordinate, inside a soft region. (Terraces on the contours of a noise read as a contour map.)
    pans       rain pans on what faces up.
    crust      a Voronoi network of fine cracks, in patches, each cell of the crust at its own height. The high poly only; it's what stops the surface reading as cement.
"""
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "sites"))

import numpy as np  # noqa: E402

from lib import sdf  # noqa: E402
import rocks_chisel as rc  # noqa: E402
from rocks_chisel import finish, smoothstep, unit  # noqa: E402
import site_common as sc  # noqa: E402

VOX = [0.014]


def soft_hull(P, planes, k):
    """A convex block whose planes meet over a rounding of about k metres: a log-sum-exp (order doesn't matter, and it stays calm where three planes meet, which a chain of smooth maximums doesn't)."""
    N = np.stack([unit(pl[0]) for pl in planes])
    H = np.array([float(unit(pl[0]) @ np.asarray(pl[1], np.float32)) for pl in planes], np.float32)
    v = P @ N.T - H
    m = v.max(axis=1)
    return m + k * np.log(np.exp(np.maximum((v - m[:, None]) / k, -30.0)).sum(axis=1))


def _smin(a, b, k):
    return sc.smin(a, b, k) if k > 0 else np.minimum(a, b)


def _joint(Q, j, nz):
    n = unit(j["n"])
    c = np.asarray(j["c"], np.float32)
    q = Q - c
    w = q @ n + j.get("wander", 0.04) * nz.fbm(Q * j.get("wf", 1.6) + j.get("seed", 1.0), 3)
    if "s_amp" in j:
        # an S in it: a joint that bends along its length
        w = w + j["s_amp"] * np.sin(q @ unit(j["s_dir"]) * 6.283 / j["s_len"] + j.get("s_ph", 0.0))
    dist = np.sqrt((q * q).sum(axis=1))
    fade = 1.0 - smoothstep(0.55, 1.0, dist / j["reach"])
    g = np.abs(w)
    # the groove, its worn lips, and the side below it standing a little lower: one layer lapping over the next
    out = j["depth"] * (1.0 - smoothstep(0.0, j["w"], g)) + j.get("slump", 0.3) * j["depth"] * (1.0 - smoothstep(0.0, j["w"] * 5.0, g))
    if j.get("step"):
        out = out + j["step"] * smoothstep(0.0, j["w"] * 2.0, -w)
    return fade * out


def _sheet(Q, t, nz):
    """Peeling layers: long curved sheets sweeping over a flank, side by side, as frost takes them off. A sawtooth along a slowly bent coordinate: each sheet climbs gently, then its rim drops."""
    d = unit(t["dir"])
    c = np.asarray(t.get("c", (0, 0, 1.0)), np.float32)
    v = Q - c
    ln = np.maximum(np.linalg.norm(v, axis=1), 1e-3)
    region = smoothstep(t.get("cos0", 0.2), t.get("cos1", 0.6), (v @ d) / ln)
    across = unit(t["across"])
    along = unit(np.cross(across, d))
    x = v @ across + t.get("bend", 0.25) * np.sin(v @ along * t.get("bend_f", 1.4) + t.get("ph", 0.0)) + t.get("noise", 0.05) * nz.fbm(Q * 1.1 + t.get("seed", 3.0), 2)
    x = x + t["space"] * 0.22 * np.sin(x * 4.1 / max(t["space"] / 0.42, 0.2) + t.get("seed", 3.0))       # uneven widths
    u = x / t["space"]
    band = np.floor(u)
    u = u - band
    # (a rim drop under about 10 cm wide read as a shell's or an armadillo's plates)
    r0 = t.get("rim0", 0.72)
    profile = np.minimum(u / r0, 1.0) ** 1.3 * (1.0 - smoothstep(r0, 1.0, u))
    # each sheet its own: some deep, some nearly gone, and each one ends somewhere of its own along the flank (equal ribs read as a shell)
    h1 = np.modf(np.sin(band * 12.9898 + t.get("seed", 3.0)) * 43758.5453)[0] % 1.0
    h2 = np.modf(np.sin(band * 78.233 + t.get("seed", 3.0)) * 24634.6345)[0] % 1.0
    amp = 0.22 + 0.78 * h1 * h1 + 0.25 * h2
    ends = smoothstep(-0.25, 0.3, v @ along * np.where(h2 > 0.5, 1.0, -1.0) + 0.6 * h1 + 0.25 * nz.fbm(Q * 1.5 + 7.0, 2))
    return region * t["thick"] * profile * amp * ends


def build_field(spec, seed):
    nz = sc.Noise(seed)
    s = spec
    size = float(s["size"])

    def primary(P):
        """Everything down to the joints: what the game mesh is decimated from."""
        Q = rc.sine_warp(P, seed, s.get("warp", 0.04), 2.6 * size)
        Q = Q + s.get("lump", 0.05) * np.stack([nz.fbm(P * (1.1 / size) + o, 2) for o in (1.3, 7.7, 13.1)], 1)
        d = None
        for planes, k in s["masses"]:
            v = soft_hull(Q, planes, k)
            d = v if d is None else _smin(d, v, s.get("union_k", 0.15))
        for j in s.get("joints", ()):
            d = d + _joint(Q, j, nz)
        for t in s.get("sheets", ()):
            if t.get("form", False):
                d = d + _sheet(Q, t, nz)
        for c, r, dp in s.get("pans", ()):
            rr = np.linalg.norm(P - np.asarray(c, np.float32), axis=1) / r + 0.55 * nz.fbm(P * 1.9 + 4.0, 2)
            d = d + dp * (1.0 - smoothstep(0.3, 1.0, rr))
        for planes, k in s.get("pieces", ()):
            d = np.minimum(d, soft_hull(P, planes, k))
        for b in s.get("breaks", ()):
            n = unit(b["n"])
            d = sc.smax(d, (Q - np.asarray(b["c"], np.float32)) @ n + 0.012 * nz.fbm(Q * 3.0 + 3.0, 2), b.get("k", 0.02))
        cu = s.get("cushions")
        if cu:
            d = d - cu["thick"] * cushion_mask(P, Q, cu)
        return np.maximum(d, -(P[:, 2] + s.get("floor", 0.45))), Q

    def cushion_mask(P, Q, cu):
        """Where the moss lies, 0..1, soft-edged: on what faces `up` from the rock's middle, broken into tongues by a noise that runs downhill."""
        c = np.asarray((0.0, 0.0, 0.2), np.float32)
        v = Q - c
        v = v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-3)
        toward = v @ unit(cu["up"])
        tongues = nz.fbm(Q * np.array((cu["f"], cu["f"], cu["f"] * 0.35), np.float32) + cu.get("seed", 9.0), 2)
        lumps = nz.fbm(Q * 2.4 + 11.0, 2)
        m = smoothstep(cu["lo"], cu["hi"], toward + cu.get("tongue", 0.75) * tongues)
        return m * (1.0 + cu.get("lump", 0.03) / max(cu["thick"], 1e-3) * lumps)

    def f(P):
        d, Q = primary(P)
        near = np.abs(d) < 0.1
        if near.any():
            q = Q[near]
            dn = d[near].copy()
            for t in s.get("sheets", ()):
                if not t.get("form", False):
                    dn = dn + _sheet(q, t, nz)
            for j in s.get("fine_joints", ()):
                dn = dn + _joint(q, j, nz)
            # slow undulation of the skin, and pits, stronger where the rock is busy
            busy = smoothstep(-0.15, 0.25, nz.fbm(q * 0.7 + 21.0, 2))
            dn = dn + s.get("skin", 0.012) * nz.fbm(q * (4.0 / max(size, 1.0)) + 2.0, 3) * (0.5 + 0.5 * busy)
            taf = s.get("tafoni")
            if taf:
                # honeycomb: rounded pits close together, in a patch on the weather side (over the whole stone they read as a brain)
                c = np.asarray(taf.get("c", (0, 0, 0)), np.float32)
                v = q - c
                v = v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-3)
                region = smoothstep(taf["lo"], taf["hi"], v @ unit(taf["dir"]) + 0.3 * nz.fbm(q * 0.9 + 3.0, 2))
                F1, F2, cell = sdf.voronoi(q * taf["f"], seed + 5)
                # (pits apart read as polka dots, flat cells with thin walls as a dragon's egg: bowls that touch, deepest in the middle, each its own depth)
                dn = dn + region * taf["depth"] * (1.0 - smoothstep(0.08, 0.55, F1)) * smoothstep(0.0, 0.14, F2 - F1) * (0.35 + 0.65 * cell)
            crust = s.get("crust")
            if crust:
                m = np.abs(dn) < 0.05
                if m.any():
                    qq = q[m]
                    amt = smoothstep(crust.get("lo", -0.1), crust.get("hi", 0.2), nz.fbm(qq * crust.get("patch", 0.6) + 31.0, 2))
                    F1, F2, cell = sdf.voronoi(qq * crust["f"] + 0.25 * nz.fbm(qq * crust["f"] * 0.7, 2)[:, None], seed)
                    edge = 1.0 - smoothstep(0.0, crust.get("w", 0.07), F2 - F1)
                    dn[m] = dn[m] + amt * (crust["depth"] * edge + crust.get("step", 0.006) * (cell - 0.5))
            dn = finish(q, dn, nz, busy, under=s.get("under", 0.006), grain=s.get("grain", 0.0026), pits=s.get("pits", 0.0045), voxel=VOX[0])
            d = d.copy()
            d[near] = dn
        return d

    def form(P):
        return primary(P)[0]

    def tone(P):
        # zones of the rock a little lighter or darker: slow, with a soft grain of its own, so no face is one flat value
        return np.clip(0.5 + 0.95 * nz.fbm(P * (0.55 / max(size * 0.5, 0.5)) + 40.0, 3) + 0.22 * nz.fbm(P * 2.6 + 3.0, 2), 0.0, 1.0)

    f.form = form
    if s.get("cushions"):
        # the moss sites follow the cushions exactly, so the shader's moss lies on them and not beside them
        def moss_sites(P):
            Q = rc.sine_warp(P, seed, s.get("warp", 0.04), 2.6 * size)
            Q = Q + s.get("lump", 0.05) * np.stack([nz.fbm(P * (1.1 / size) + o, 2) for o in (1.3, 7.7, 13.1)], 1)
            return np.clip(cushion_mask(P, Q, s["cushions"]), 0.0, 1.0)
        f.moss_sites = moss_sites
    return f, tone, tuple(s["lo"]), tuple(s["hi"])


def p(nx, ny, nz_, x, y, z):
    return ((nx, ny, nz_), (x, y, z))


# ---------------------------------------------------------------- the rocks, by hand: the visible side is authored, the seed varies the small things

CRUST = dict(f=5.5, w=0.05, depth=0.008, step=0.007, patch=0.75, lo=0.0, hi=0.3)   # (stronger and everywhere read as cracked mud or elephant skin)

ROUND = dict(
    size=3.6,
    # After stone_r_boulder_turnaround: one heavy low mass, rising from a long low end (+X) to a high steep end (-X), the top a long soft slope with rain pans, shoulders wide and round.
    masses=[
        ([p(0.36, 0.04, 1.0, -0.3, 0.0, 2.72),           # the long top, falling toward +X
          p(0.86, 0.0, 0.5, 1.45, 0.0, 1.42),            # the low end's slope
          p(1.0, 0.05, 0.08, 2.28, 0.0, 0.5),            # the low end
          p(-1.0, 0.05, 0.06, -2.02, 0.0, 1.2),          # the high end, steep
          p(-0.72, 0.05, 0.7, -1.56, 0.0, 2.62),         # its shoulder
          p(0.1, 1.0, 0.1, 0.0, 1.76, 1.0),              # the front
          p(0.05, 0.72, 0.7, 0.0, 1.26, 2.2),            # the front's shoulder
          p(-0.1, -1.0, 0.12, 0.0, -1.76, 1.0),          # the back
          p(-0.05, -0.66, 0.75, 0.0, -1.2, 2.2),         # the back's shoulder
          p(0, 0, -1, 0, 0, -0.6)], 0.36),
        # a low haunch off the back corner: from above an oval reads as an egg, this breaks the outline
        ([p(0.2, -0.1, 1.0, 1.0, -1.0, 1.34), p(1.0, -0.3, 0.1, 1.95, -1.1, 0.5), p(-0.9, -0.1, 0.3, 0.2, -1.1, 0.8), p(0.2, -1.0, 0.15, 1.0, -2.05, 0.5), p(-0.2, 1.0, 0.1, 1.0, -0.2, 0.5), p(0, 0, -1, 0, 0, -0.6)], 0.26),
    ],
    union_k=0.1,
    warp=0.06,
    lump=0.075,
    # the one old crack, up the front from the low end to the high shoulder, with an S in it, ending on the top
    # (Two round pans above a crack that curves up at both ends is a smiling face. The crack climbs one way, the pans are shallow, uneven and off to one side.)
    # (with one smooth lip over the other, seen head-on, it was a closed mouth: it wanders now, and a branch leaves it)
    joints=[dict(c=(0.0, 1.5, 1.0), n=(0.62, 0.05, 1.0), reach=2.9, w=0.042, depth=0.09, wander=0.1, wf=1.9, slump=0.4, step=0.01, s_amp=0.14, s_dir=(0.85, 0.0, -0.5), s_len=2.1, s_ph=2.2, seed=2.0),
            dict(c=(-0.5, 1.45, 1.75), n=(0.2, 0.2, -1.0), reach=1.2, w=0.026, depth=0.04, wander=0.09, wf=2.1, slump=0.3, seed=11.0)],
    fine_joints=[dict(c=(-0.6, -1.5, 1.2), n=(0.5, 0.0, 1.0), reach=1.5, w=0.018, depth=0.02, wander=0.08, seed=6.0),
                 dict(c=(1.6, 0.5, 0.7), n=(0.3, 0.9, 0.5), reach=0.9, w=0.014, depth=0.014, seed=7.0),
                 dict(c=(0.8, -1.2, 1.2), n=(0.9, 0.2, 0.2), reach=1.1, w=0.016, depth=0.016, seed=9.0)],
    # the sheets sweep up the high end and round its corners, long and side by side
    # (one family only: two crossing sets read as basket weave)
    # (narrower and regular, at the small scales the site's rubble uses, they read as a clam's ribs)
    sheets=[dict(dir=(-1.0, 0.25, -0.15), c=(0, 0, 1.1), across=(0.5, 0.15, 0.85), space=0.72, thick=0.055, bend=0.34, bend_f=1.0, cos0=0.3, cos1=0.72, seed=3.0, form=True)],
    pans=[((-0.55, -0.75, 2.62), 0.42, 0.04), ((0.05, -0.55, 2.38), 0.26, 0.03), ((-1.05, -0.3, 2.52), 0.22, 0.03)],
    pits=0.0022,
    crust=CRUST,
    lo=(-2.35, -2.1, -0.5), hi=(2.5, 2.1, 3.0),
)

FLAT = dict(
    size=3.2, seed=211,
    # The whale's back of stone_r_rocks_family: long, low, flat-topped, one long crack across it, one long side broken into low ledges.
    masses=[
        ([p(0.04, 0.05, 1.0, 0.0, 0.0, 1.28),            # the broad top, barely tilted
          p(0.55, 0.0, 0.8, 1.5, 0.0, 1.2),              # falling to the far end
          p(-0.5, 0.0, 0.86, -1.6, 0.0, 1.22),
          p(1.0, 0.05, 0.05, 2.55, 0.0, 0.3),
          p(-1.0, 0.05, 0.05, -2.55, 0.0, 0.3),
          p(0.0, 1.0, 0.16, 0.0, 1.78, 0.3),             # the long sides
          p(0.0, 0.6, 0.8, 0.0, 1.05, 1.15),
          p(0.05, -1.0, 0.1, 0.0, -1.7, 0.3),
          p(0.0, -0.6, 0.8, 0.0, -1.0, 1.15),
          p(0, 0, -1, 0, 0, -0.6)], 0.34),
    ],
    # (at the first try it was two pillows: the hull needs to be less even, and the crack shouldn't halve it)
    warp=0.1, lump=0.11,
    joints=[dict(c=(1.2, 0.3, 1.1), n=(1.0, 0.55, 0.0), reach=2.3, w=0.045, depth=0.11, wander=0.07, wf=1.1, slump=0.3, step=0.012, s_amp=0.16, s_dir=(0.45, 1.0, 0.0), s_len=2.0, s_ph=0.8, seed=2.0)],
    fine_joints=[dict(c=(-1.3, 0.4, 1.0), n=(0.8, 0.6, 0.1), reach=1.3, w=0.016, depth=0.018, wander=0.08, seed=6.0),
                 dict(c=(1.7, -0.9, 0.7), n=(0.3, 0.9, 0.2), reach=1.0, w=0.014, depth=0.014, seed=7.0)],
    sheets=[dict(dir=(0.05, 1.0, -0.1), c=(0, 0, 0.5), across=(0.1, 0.5, 0.86), space=0.27, thick=0.04, bend=0.2, bend_f=0.9, cos0=0.35, cos1=0.75, seed=5.0, form=True),
            dict(dir=(-0.6, 0.2, 0.8), c=(0, 0, 0.0), across=(0.9, 0.42, 0.1), space=0.55, thick=0.035, bend=0.25, bend_f=0.8, cos0=0.55, cos1=0.85, seed=11.0, form=True)],
    pans=[((-1.05, -0.35, 1.2), 0.42, 0.03), ((-0.45, -0.65, 1.2), 0.22, 0.02)],
    pits=0.0022, crust=CRUST,
    lo=(-3.0, -2.2, -0.5), hi=(3.0, 2.2, 1.6),
)

MOSS = dict(
    size=2.2, seed=231,
    # The forest boulder: a round heavy back, under cushions of moss on the top and down one flank, which stand proud of the stone and spill in tongues.
    masses=[
        ([p(0.15, -0.1, 1.0, 0.0, 0.0, 1.5),
          p(0.8, 0.0, 0.6, 0.9, 0.0, 1.05),
          p(1.0, 0.0, 0.05, 1.62, 0.0, 0.3),
          p(-1.0, 0.1, 0.1, -1.4, 0.0, 0.5),
          p(-0.7, 0.0, 0.7, -0.95, 0.0, 1.2),
          p(0.05, 1.0, 0.1, 0.0, 1.3, 0.3),
          p(0.0, 0.7, 0.72, 0.0, 0.85, 1.05),
          p(0.05, -1.0, 0.12, 0.0, -1.34, 0.3),
          p(0.0, -0.65, 0.76, 0.0, -0.88, 1.05),
          p(0, 0, -1, 0, 0, -0.6)], 0.3),
    ],
    warp=0.04, lump=0.05,
    joints=[dict(c=(-0.4, 1.0, 0.7), n=(0.8, 0.1, 0.8), reach=1.8, w=0.04, depth=0.07, wander=0.05, wf=1.3, slump=0.35, step=0.02, seed=3.0)],
    fine_joints=[dict(c=(1.2, 0.3, 0.6), n=(0.3, 0.9, 0.4), reach=0.9, w=0.014, depth=0.014, seed=7.0)],
    # (a step at the cushion's rim lights up as worn edge: pale outlines round every tongue, like a contour map. The moss is mostly colour and normal. Deeper sheets left dark slits like eyes.)
    sheets=[dict(dir=(0.9, 0.5, -0.2), c=(0, 0, 0.6), across=(0.3, 0.2, 0.9), space=0.3, thick=0.012, bend=0.18, bend_f=1.2, cos0=0.35, cos1=0.75, seed=4.0, form=True)],
    # (a thick even cap with a clean rim read as a toupee: thinner, and it runs down in tongues)
    cushions=dict(thick=0.01, f=2.3, tongue=1.5, up=(-0.2, -0.45, 0.87), lo=-0.32, hi=-0.02, lump=0.012, seed=9.0),
    pits=0.002, crust=dict(CRUST, f=7.0),
    lo=(-2.0, -1.9, -0.5), hi=(2.1, 1.9, 1.9),
)

SMALL = dict(f=13.0, w=0.05, depth=0.004, step=0.004, patch=1.4, lo=-0.05, hi=0.25)

MEDIUM_A = dict(
    size=1.1, seed=223, scale=0.75,
    # Squat: a low soft stone with a sloping back, half sunk, a crack over one shoulder.
    masses=[
        ([p(0.3, 0.12, 1.0, 0.1, 0.0, 0.66),             # a long sloping back
          p(0.9, 0.0, 0.45, 0.42, 0.0, 0.46),
          p(1.0, -0.2, 0.05, 0.78, 0.0, 0.2),
          p(-1.0, 0.2, 0.12, -0.72, 0.0, 0.2),
          p(-0.66, -0.25, 0.7, -0.5, -0.2, 0.62),        # a broad shoulder, out of square with the rest
          p(0.25, 1.0, 0.14, 0.0, 0.58, 0.2),
          p(0.4, 0.62, 0.68, 0.1, 0.34, 0.55),
          p(0.2, -1.0, 0.16, 0.0, -0.56, 0.2),
          p(0.15, -0.6, 0.78, 0.0, -0.3, 0.6),
          p(0, 0, -1, 0, 0, -0.3)], 0.075),
    ],
    warp=0.03, lump=0.045,
    # (a crack right round read as a belt: this one crosses a shoulder and stops)
    joints=[dict(c=(0.32, 0.28, 0.42), n=(1.0, 0.75, 0.3), reach=0.55, w=0.024, depth=0.038, wander=0.03, wf=3.5, slump=0.35, step=0.01, seed=2.0)],
    sheets=[dict(dir=(-0.8, 0.5, 0.0), c=(0, 0, 0.3), across=(0.4, 0.3, 0.86), space=0.16, thick=0.018, bend=0.07, bend_f=3.0, cos0=0.3, cos1=0.72, seed=3.0, form=True)],
    skin=0.005, under=0.003, grain=0.0016, pits=0.0012, crust=SMALL, floor=0.3,
    lo=(-1.0, -0.9, -0.32), hi=(1.0, 0.9, 0.85),
)

MEDIUM_B = dict(
    size=1.1, seed=227, scale=0.72,
    # Upright: a stone that juts, its back rounded by weather, one side a clean old break, the one place a plane belongs on these. It's also the broken rock on steep slopes (rock_shards_slope).
    masses=[
        # (a steep top and tight rounding made a clean pyramid: decision 4)
        ([p(0.22, 0.12, 1.0, -0.05, 0.0, 1.08),
          p(0.82, 0.05, 0.42, 0.34, 0.0, 0.86),
          p(1.0, 0.15, -0.04, 0.58, 0.0, 0.3),
          p(-1.0, 0.15, 0.14, -0.56, 0.0, 0.3),
          p(-0.8, 0.25, 0.5, -0.42, 0.05, 0.86),
          p(0.2, 1.0, 0.12, 0.0, 0.52, 0.3),
          p(0.3, -1.0, 0.14, 0.0, -0.5, 0.3),
          p(0.2, 0.72, 0.6, 0.05, 0.36, 0.88),
          p(0.1, -0.74, 0.6, 0.0, -0.34, 0.88),
          p(0, 0, -1, 0, 0, -0.4)], 0.12),
    ],
    warp=0.03, lump=0.05,
    joints=[dict(c=(-0.28, 0.32, 0.5), n=(0.4, 0.5, 0.9), reach=0.5, w=0.02, depth=0.03, wander=0.03, wf=3.5, slump=0.3, step=0.01, seed=5.0)],
    # the old break: a plane through the near side, a little dished
    breaks=[dict(n=(0.35, -0.86, 0.2), c=(0.1, -0.36, 0.5), k=0.03)],
    sheets=[dict(dir=(-0.7, 0.6, 0.1), c=(0, 0, 0.4), across=(0.35, 0.3, 0.88), space=0.17, thick=0.018, bend=0.08, bend_f=3.0, cos0=0.3, cos1=0.72, seed=6.0, form=True)],
    skin=0.005, under=0.003, grain=0.0016, pits=0.0012, crust=SMALL, floor=0.4,
    lo=(-0.85, -0.8, -0.42), hi=(0.85, 0.8, 1.3),
)

SEA = dict(
    size=2.0, seed=31, scale=0.88,
    # A dome the sea has rounded: no cracks to speak of, a honeycomb on its upper weather side (stone_r_coast).
    masses=[
        ([p(0.1, 0.1, 1.0, 0.0, 0.0, 1.75),
          p(0.8, 0.0, 0.6, 1.0, 0.0, 1.35),
          p(1.0, 0.0, 0.05, 1.75, 0.0, 0.3),
          p(-1.0, 0.1, 0.05, -1.65, 0.0, 0.3),
          p(-0.72, 0.05, 0.68, -1.05, 0.0, 1.3),
          p(0.05, 1.0, 0.05, 0.0, 1.42, 0.3),
          p(0.05, 0.68, 0.72, 0.0, 0.85, 1.4),
          p(0.05, -1.0, 0.05, 0.0, -1.42, 0.3),
          p(0.0, -0.68, 0.72, 0.0, -0.92, 1.4),
          p(0, 0, -1, 0, 0, -0.9)], 0.4),
    ],
    warp=0.05, lump=0.06,
    fine_joints=[dict(c=(0.8, -0.5, 0.6), n=(0.7, 0.6, 0.4), reach=0.9, w=0.014, depth=0.016, seed=7.0)],
    tafoni=dict(dir=(0.45, -0.25, 0.85), c=(0, 0, 0.2), f=3.7, depth=0.13, lo=0.46, hi=0.66),
    skin=0.008, pits=0.002, floor=0.42,
    lo=(-1.9, -1.6, -0.45), hi=(1.9, 1.6, 1.8),
)

SPECS = {"rock_boulder_round": ROUND, "rock_sea_boulder": SEA, "rock_boulder_flat": FLAT, "rock_boulder_moss": MOSS, "rock_medium_a": MEDIUM_A, "rock_medium_b": MEDIUM_B}


def field_for(rid, seed=None):
    def make():
        spec = SPECS[rid]
        f, tone, lo, hi = build_field(spec, seed if seed is not None else spec.get("seed", 201))
        k = spec.get("scale", 1.0)
        if k == 1.0:
            return f, tone, lo, hi

        def f_s(P):
            return f(P / k) * k

        def tone_s(P):
            return tone(P / k)

        def form_s(P):
            return f.form(P / k) * k

        f_s.form = form_s
        if hasattr(f, "moss_sites"):
            f_s.moss_sites = lambda P: f.moss_sites(P / k)
        return f_s, tone_s, tuple(v * k for v in lo), tuple(v * k for v in hi)
    return make
