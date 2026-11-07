"""The premium standing stones (the stone part's pilot: site_stone_a), chiseled after art/inbox/stone_01_standing_turnaround and stone_07_standing_game_camera. See the working notes

    & $blender -b --factory-startup --python-exit-code 1 --python art\\blender\\sites\\site_stone_chisel.py -- [--stage=form|full] [--voxel=0.03] [--out=build/stone/sites] [--ship] [--bake=2048]

A quarried slab: a tapered hull, a calm dressed front panel with the god's story carved in it, one corner broken in a stair of planar spalls with ledges, long diagonal fractures on the flanks, a steep slanted broken top.
Same contracts as site_stones.py: origin at the base centre, ground at z = 0, 1 m buried, the front at -Y (glTF +Z, towards the dais), the band and glyph columns from site_stones.STONES.

Outputs in game/assets/models/sites: <id>.glb, <id>_n.png, <id>_mask.png (R crack glow, G AO, B cavity, A glyphs), and <id>_mask2.png (R ledges, G ochre stain, B edge wear), read by site_stone.gdshader through use_mask2.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))

import bpy  # noqa: E402
import numpy as np  # noqa: E402

import lib  # noqa: E402
from lib import bake, export, img, report, rig, sdf, shapes  # noqa: E402

import rocks_chisel as rc  # noqa: E402
from rocks_chisel import Beds, Groove, Hull, Mass, Spall, apply_flakes, apply_grooves, edge_facet, finish, smoothstep, unit  # noqa: E402
import rocks_premium_build as rb  # noqa: E402
import site_common as sc  # noqa: E402

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in ARGV)
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/stone/sites"))
BAND = 0.09
VOX = [0.012]
CARVE = 0.015
CONCEPT = "art/inbox/stone_01_standing_turnaround/standing_turnaround.png"
# site_stones.py's definitions, so the glyph bands stay where the game expects them
S_A = dict(kind="slab", H=6.6, w0=0.84, w1=0.6, t0=0.44, t1=0.36, r=0.10, slant=0.55, col=0, back=2, seed=1, band=(0.55, 5.6))


def plane(n, through, chamfer=None):
    nn = unit(n)
    h = float(nn @ np.asarray(through, np.float32))
    return (nn, h) if chamfer is None else (nn, h, chamfer)


def _glyphs():
    """site_stones.py's glyph columns and cracks. Imported late: that script reads its arguments at import, harmlessly."""
    import site_stones as ss
    return ss


def stone_a_field(seed=1):
    # (the bands are site_stones.py's; a little more width is within the footprint's 5%)
    s = S_A
    rng = np.random.RandomState(seed * 7 + 3)
    nz = sc.Noise(100 + seed)
    H = s["H"]
    w0, w1, t0, t1 = s["w0"], s["w1"], s["t0"], s["t1"]
    ss = _glyphs()
    tw = (w0 - w1) / H
    tt = (t0 - t1) / H

    def wid(z):
        return w0 - tw * z

    hull = Hull([
        plane((0.0, -1.0, tt), (0, -t0, 0), 0.03),                    # 0 the front: the dressed panel
        plane((0.0, 1.0, tt), (0, t0, 0), 0.04),                      # 1 the back
        plane((-1.0, 0.0, tw), (-w0, 0, 0), 0.05),                    # 2 the broken side (-X)
        plane((1.0, 0.0, tw), (w0, 0, 0), 0.05),                      # 3 the calmer side (+X)
        plane((-0.66, 0.05, 1.0), (w1 - 0.02, 0, H), 0.05),           # 4 the slanted top, high on +X
        plane((-0.12, 0.72, 0.7), (0.2, t1 * 0.45, H - 0.3), 0.05),   # 5 the back of the top
        plane((0.7, -0.4, 0.6), (w1 + 0.04, -t1 * 0.4, H - 0.32), 0.05),  # 6 the shoulder of the tall corner
        plane((-0.7, 0.68, 0.05), (-w0 * 0.8, t0 * 0.8, 0), 0.05),    # 7 back corners: not a clean box
        plane((0.7, 0.7, 0.03), (w0 * 0.86, t0 * 0.8, 0), 0.05),      # 8
        plane((0, 0, -1), (0, 0, -1.0), 0.0),                         # 9
    ], center=(0, 0, 2.5))
    n_hand = len(hull.n)
    big = []

    # the broken corner on -X: a stair of big planar cuts up the stone, each taking the corner off to its own depth, its own way. An up-facing ledge where the next one goes deeper, a small overhang where it
    # goes less deep. The panel's left border is what they leave, so it wanders. This is what the stone is, from the game camera: calm on the right, broken on the left.
    # Uneven lengths, slanted ledges, each section leaning out a little as it rises, then the next one starts further in: the concept's left side. Each cut runs on upward: a roof over a cut leaves a thin fin between
    # it and the next one, which read as shark's teeth in the silhouette. One section keeps its roof, so one block overhangs.
    z_stops = [0.3, 1.55, 2.1, 3.45, 4.05, 5.25]
    x_ins = [0.26, 0.46, 0.34, 0.56, 0.46, 0.62]
    for k in range(len(z_stops)):
        z0 = z_stops[k]
        z1 = z_stops[k + 1] if k + 1 < len(z_stops) else 6.6
        zm = (z0 + z1) * 0.5
        wz = wid(zm)
        x_in = x_ins[k] * rng.uniform(0.92, 1.08)
        c = np.array((-wz + x_in, -(t0 - tt * zm) + 0.02, zm), np.float32)
        floor_n = unit((-0.84 + rng.uniform(-0.12, 0.12), -0.54 + rng.uniform(-0.12, 0.12), -rng.uniform(0.04, 0.13)))
        ledge = unit((rng.uniform(0.45, 0.85), rng.uniform(-0.25, 0.1), -1.0))
        risers = [(ledge, float(ledge @ (np.array((-wz, 0.0, z0), np.float32) - c)))]
        if k == 1:
            roof = unit((rng.uniform(0.1, 0.4), rng.uniform(-0.2, 0.2), 1.0))
            risers.append((roof, float(roof @ (np.array((-wz, 0.0, z1 + 0.5), np.float32) - c))))
        big.append(Spall(c, floor_n, 0.0, risers, extent=1e3, chamfer=0.022, dish=0.02, reach=1.2))
    # the -X flank behind that corner takes facets too, shallower
    for z, ln, dp in ((1.0, 1.7, 0.14), (2.9, 1.5, 0.19), (4.5, 1.6, 0.16)):
        c = np.array((-wid(z), rng.uniform(0.05, 0.25), z), np.float32)
        n = unit((-1.0, 0.25, rng.uniform(-0.05, 0.08)))
        big.append(rc._long_flake(c, n, np.array((0.03, 0.0, 1.0), np.float32), ln, dp, rng, 0.02))

    # the +X side: long diagonal fractures, as in the concept's side view: a flat fracture plane above a diagonal line, recessed, its rim the line
    for z0, dz, dp, sign in ((1.15, 1.05, 0.11, 1.0), (3.15, 1.15, 0.14, -1.0)):
        c = np.array((wid(z0), 0.0, z0 + dz * 0.5), np.float32)
        fl = unit((1.0, 0.12 * sign, rng.uniform(0.0, 0.1)))
        d_line = unit((0.0, sign * t0 * 2.0, dz))
        rim = unit(np.cross(d_line, fl))
        if rim[2] > 0:
            rim = -rim      # towards below the line: the part that stays
        big.append(Spall(c - fl * dp, fl, 0.0, [(rim - fl * 0.5, 0.0)], extent=1e3, chamfer=0.02, dish=0.02, reach=1.2))
    # (no big cuts across the back: it carries glyphs too, and they slashed straight through them. From outside the ring the back is what the player sees.)
    # the top: a slab gone from the slant (a step near the tall corner), the tall corner's shoulder
    tc = np.array((0.14, 0.0, H - 0.38), np.float32)
    big.append(Spall(tc, unit((-0.66, 0.1, 1.0)), 0.17, [(unit((1.0, 0.1, -0.42)), 0.0)], extent=1e3, chamfer=0.02, dish=0.02, reach=0.8))
    # a long plane on the right front corner, thin, broken by steps
    for z, ln, dp in ((1.7, 2.4, 0.05), (4.7, 1.3, 0.07)):
        c = np.array((wid(z) - 0.02, -(t0 - tt * z), z), np.float32)
        big.append(rc._long_flake(c, unit((0.72, -0.68, 0.02)), np.array((-0.04, 0.0, 1.0), np.float32), ln, dp, rng, 0.02))
    # right back corner
    big.append(rc._long_flake(np.array((wid(3.0) * 0.86, t0 * 0.7, 3.0), np.float32), unit((0.66, 0.74, 0.04)), np.array((-0.03, -0.02, 1.0), np.float32), 2.2, 0.06, rng, 0.02))
    hull.refine(rng, per_face=3, faces=[1, 3], tilt=(1.0, 3.5))
    hull.refine(rng, per_face=2, faces=[2, 4], tilt=(2.0, 5.0))

    def where(p):
        # chips mostly on the broken side and near the top; the panel's right edge stays cleaner
        side = 0.9 if p[0] < 0.0 else 0.06
        top = 0.5 + 0.5 * float(smoothstep(4.4, 6.0, float(p[2])))
        foot = 0.5 + 0.5 * float(1.0 - smoothstep(0.0, 1.0, float(p[2])))
        return side * max(top, foot)

    chips = rc.edge_chips(hull, rng, 32, (0.04, 0.13), (0.006, 0.02), where=where, chamfer=0.004)
    stone = Mass(hull, big, chips)
    beds = Beds(seed + 40, (0.02, -0.03, 1.0), thick=(0.5, 1.5), setback=0.008, notch=0.006, notch_w=0.014, wobble=0.06, wobble_f=0.5)
    grooves = [Groove((0.72, -0.1, 1.55), (0.02, 0.5, -0.85), 1.1, 0.016, 0.014, seed=1),
               Groove((-0.5, 0.05, 3.5), (0.2, 0.6, 0.77), 0.9, 0.016, 0.016, seed=2),
               Groove((0.3, 0.38, 2.8), (0.8, 0.0, 0.6), 1.2, 0.016, 0.012, seed=3),
               Groove((0.52, -0.36, 4.6), (0.1, 0.1, 1.0), 0.8, 0.016, 0.01, seed=4)]

    def form(P):
        Q = rc.sine_warp(P, seed + 3, 0.012, 3.7)
        # a slight lean is the game's business (SacredSite), the stone itself bows a little
        Q[:, 0] = Q[:, 0] - 0.018 * np.sin(P[:, 2] * 0.5)
        d = apply_flakes(stone.big, Q, hull.field(Q))
        return np.maximum(d, -(P[:, 2] + 1.0)), Q

    def f(P):
        d, Q = form(P)
        near = np.abs(d) < BAND
        if near.any():
            q = Q[near]
            pp = P[near]
            dn = apply_flakes(stone.small, q, d[near])
            # the panel was dressed: nearly no grain on the front inside the band, level bedding only on the flanks
            dressed = np.zeros(len(pp), np.float32)
            for side in (1, -1):
                u, v, ok = ss.band_uv(pp, s, side)
                edge = np.minimum(np.minimum(u, 1 - u) / 0.12, np.minimum(v, 1 - v) * 8.0)
                dressed = np.maximum(dressed, np.where(ok, np.clip(edge, 0, 1), 0.0).astype(np.float32))
            front = np.clip((np.abs(pp[:, 1]) - (t0 * 0.4)) / 0.2, 0, 1)   # both broad faces
            dressed = dressed * front
            across = hull.N[hull.face(q)]
            across = 1.0 - np.abs(across @ beds.dip)
            dn = dn + beds.offset(q) * smoothstep(0.1, 0.5, across) * (1.0 - dressed * 0.8)
            dn = dn + (apply_grooves(grooves, q, dn, nz) - dn) * (1.0 - front)
            busy = smoothstep(-0.12, 0.3, nz.fbm(q * 0.6 + 21.0, 2))
            dn = finish(q, dn, nz, busy * (1.0 - dressed * 0.85), voxel=VOX[0])
            # the god's story, carved 3 cm deep
            dn = dn + CARVE * smoothstep(0.42, 0.82, ss.glyph_value(pp, s, 2))
            # the hairline cracks that light up, as the old stones have them
            cd = ss.cracks(pp, s, nz)
            dn = sc.smax(dn, -(np.maximum(cd - 0.006 * np.clip(1 + dn / 0.016, 0, 1), -(dn + 0.016))), 0.003)
            d = d.copy()
            d[near] = dn
        return d

    def form_field(P):
        return form(P)[0]

    def masks(P):
        g = ss.glyph_value(P, s, 0)
        glyph = np.clip((g - 0.4) / 0.4, 0.0, 1.0)
        cd = ss.cracks(P, s, nz)
        crack = np.clip(1.0 - cd / 0.02, 0.0, 1.0)
        return crack, glyph

    return f, form_field, masks, (-1.05, -0.8, -1.1), (1.05, 0.8, H + 0.3)


PLAN = {"asset": "site_stone_a", "kind": "ring_stone", "budget_tris": [1000, 4000], "ground": {"sink_min": 0.8, "sink_max": 1.1},
        "parts": [{"name": "stone", "center": [0.0, 0.0, 2.8], "size": [1.6, 0.84, 7.6], "attach": "ground", "tol": 0.2, "open": True}]}
VIEWS = {"front": {"az": 180.0, "el": 0.0, "index": 0}, "side": {"az": 90.0, "el": 0.0, "index": 1}, "three_quarter": {"az": 215.0, "el": 20.0, "index": 2}}


def form_stage():
    lib.reset()
    f, form_field, masks, lo, hi = stone_a_field()
    vox = float(ARGS.get("voxel", "0.02"))
    VOX[0] = vox
    high = sdf.mesh(f, lo, hi, vox, name="site_stone_a", mat="stone", part="stone")
    os.makedirs(OUT, exist_ok=True)
    seen = rb.above_ground(high)
    nums = rig.critique_sheet([seen], os.path.join(OUT, "site_stone_a_form.png"), "SITE_STONE_A", concept=os.path.join(lib.ROOT, CONCEPT), views=VIEWS, rubric=rig.RUBRICS["stone"], fast=True)
    print("form:", shapes.bounds(high), nums.get("concept", {}))
    for az in [float(a) for a in ARGS.get("closeups", "").split(",") if a]:
        rig.render_view([high], os.path.join(OUT, f"site_stone_a_close_{int(az)}.png"), az=az, el=float(ARGS.get("el", "14")), res=1100, samples=32, proxy=False, close=True)


def full_stage():
    lib.reset()
    d = os.path.join(OUT, "site_stone_a")
    f, form_field, masks, lo, hi = stone_a_field()
    voxel = float(ARGS.get("voxel", "0.012"))
    VOX[0] = voxel
    bake_size = int(ARGS.get("bake", "2048"))
    low, high, maps = rb.build_stone("site_stone_a", f, None, lo, hi, voxel, 3600, 0.05, 0.14, bake_size, d, keep_below=-0.75, seed=1, form=form_field, form_voxel=0.025, extra_masks=masks)
    curv = rb.curv_mix(maps)
    cavity = 1.0 - rc.smoothstep(0.26, 0.47, curv)
    wear = rc.smoothstep(0.56, 0.76, curv)
    rain = np.clip(maps["stain"], 0, 1)    # ochre: joints and rain, as on the rocks
    # ledges: what faces up, in the world's sense: baked through the mask from the high poly's normals
    img.save(os.path.join(d, "site_stone_a_n.png"), maps["normal"][..., :3])
    img.save(os.path.join(d, "site_stone_a_mask.png"), np.stack([maps["crack"], np.clip(maps["ao"], 0, 1), cavity, maps["glyph"]], -1))
    img.save(os.path.join(d, "site_stone_a_mask2.png"), np.stack([maps["ledge"], rain, wear], -1))
    high.hide_render = True
    high.hide_viewport = True
    low["part"] = "stone"
    rep = report.check({"stone": low}, PLAN, out=os.path.join(d, "site_stone_a_report.json"))
    glb = os.path.join(d, "site_stone_a.glb")
    export.export_glb(low, glb, vertex_color="NONE", images="NONE")
    if "ship" in ARGS:
        import shutil
        models = os.path.join(lib.MODELS, "sites")
        shutil.copy(glb, os.path.join(models, "site_stone_a.glb"))
        for tail in ("_n.png", "_mask.png", "_mask2.png"):
            shutil.copy(os.path.join(d, "site_stone_a" + tail), os.path.join(models, "site_stone_a" + tail))
        if not os.path.exists(os.path.join(models, "site_stone_a_mask2.png.import")):
            export.texture_import_settings(os.path.join(models, "site_stone_a_mask2.png"), normal=False)
        print("shipped to", models)
    if "nosheet" not in ARGS:
        seen = rb.above_ground(low)
        rig.critique_sheet([seen], os.path.join(d, "site_stone_a_sheet.png"), "SITE_STONE_A", concept=os.path.join(lib.ROOT, CONCEPT), views=VIEWS, report=rep, rubric=rig.RUBRICS["stone"], fast="fast" in ARGS)
    print(f"site_stone_a: {shapes.tri_count(low)} tris, uv {maps['uv']}, report {'PASS' if rep['pass'] else 'FAIL ' + str(rep['failed'])}")


if __name__ == "__main__":
    if ARGS.get("stage", "full") == "form":
        form_stage()
    else:
        full_stage()
