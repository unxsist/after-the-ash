"""Three small generators that don't ship, one per asset class demo_jar.py doesn't cover: a working starting point to copy from, not a quality target. All three pass the report.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python art\\blender\\lib\\examples\\other_classes.py -- [--out=build/lib_examples] [--only=well|stone|tree]

  well   a kit-style building: stone courses as jittered units, posts, lashings, a thatch roof; vertex AO; a kit piece for VillageKit (slots by name)
  stone  a standing stone: an SDF cut by planes first, small noise after, decimated, Smart UV, baked high to low, ORM; a glb with its own maps
  tree   a card plant: how to plan loose cards in the report; 3000 cards take under a second

Then, from game\\:  godot_console --rendering-driver vulkan res://scenes/dev/asset_view.tscn -- --glb=build/lib_examples/stone.glb --dist=12 --pitch=25 --shot=build/lib_examples/stone_godot.jpg --shot-size=2560x1440
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import lib  # noqa: E402
from lib import bake, export, img, report, rig, sdf, shapes, uv  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/lib_examples"))
ONLY = ARGS.get("only", "all")

POST_ANGLES = (0.6, 2.6, 4.2)
WELL_R = 1.2


# ---------------------------------------------------------------- a kit-style building

def build_well(seed=1):
    """Stone courses that really rest on each other, three posts with lashings, a thatch roof the posts reach into."""
    courses = []
    z = 0.09
    for k in range(3):
        n = 12 - k
        pts = [(WELL_R * math.cos(a), WELL_R * math.sin(a), z) for a in np.linspace(0, 2 * math.pi, n + 1)]

        def stone(i, rng, h=0.25 - 0.015 * k):
            return shapes.chamfered_box((rng.uniform(0.52, 0.66), rng.uniform(0.28, 0.36), h * rng.uniform(0.95, 1.1)), 0.02, 0.012, rng.randrange(1 << 30), name=f"st{k}_{i}")

        courses.append(shapes.array_along_curve(stone, pts, count=n, jitter_rot=2.5, jitter_scale=0.05, seed=seed + k * 7, name=f"course{k}", mat="stone"))
        z += 0.21 - 0.015 * k
    base = shapes.join(courses, "base", "base")
    base.data.shade_flat()
    parts = [base]
    for i, a in enumerate(POST_ANGLES):
        c, s = math.cos(a), math.sin(a)
        post = shapes.sweep(shapes.rect_section(0.14, 0.14, 0.025), [(WELL_R * c, WELL_R * s, 0.35), (WELL_R * 0.98 * c, WELL_R * 0.98 * s, 1.2), (WELL_R * 0.94 * c, WELL_R * 0.94 * s, 2.15)], name=f"post{i}", mat="wood")
        shapes.lattice_jitter(post, 0.02, seed=seed + i, keep_base=False)
        lash = shapes.rope_lashing((WELL_R * 0.94 * c, WELL_R * 0.94 * s, 1.85), (0, 0, 1), 0.075, 5, 0.012, seed=seed + i, name=f"lash{i}", mat="rope")
        parts += [post, lash]
    roof = shapes.thatch_courses(1.75, 1.2, 4, 56, thick=0.11, overhang=0.2, shag=0.08, seed=seed, name="roof", mat="thatch", apex_offset=(0.06, 0.03))
    roof.matrix_world = Matrix.Translation((0, 0, 1.92))
    shapes.apply_transform(roof)
    parts.append(roof)
    shapes.snap_to_ground(parts, sink=0.03)
    for o in parts:
        shapes.apply_transform(o)
    return parts


WELL_PLAN = {"asset": "well_house", "budget_tris": 9000, "ground": {"sink_min": 0.0, "sink_max": 0.1}, "parts": [
    {"name": "base", "center": [0, 0, 0.27], "size": [2.9, 2.9, 0.62], "attach": "ground", "islands": [30, 40], "repeat": "stones", "flat_ok": True, "tol": 0.25},
    {"name": "roof", "center": [0, 0, 2.6], "size": [4.3, 4.3, 1.5], "attach": "post0", "islands": [5, 5], "tol": 0.2}]
    + [{"name": f"post{i}", "center": [1.2 * 0.97 * math.cos(a), 1.2 * 0.97 * math.sin(a), 1.2], "size": [0.2, 0.2, 1.8], "attach": "base", "tol": 0.4, "flat_ok": True} for i, a in enumerate(POST_ANGLES)]
    + [{"name": f"lash{i}", "center": [1.13 * math.cos(a), 1.13 * math.sin(a), 1.82], "size": [0.2, 0.2, 0.2], "attach": f"post{i}", "tol": 0.6} for i, a in enumerate(POST_ANGLES)]}


def run_well():
    lib.reset()
    parts = build_well()
    rep = report.check(parts, WELL_PLAN, out=os.path.join(OUT, "well_report.json"))
    rig.critique_sheet(parts, os.path.join(OUT, "well_sheet.png"), "WELL HOUSE (EXAMPLE)", report=rep, builder=lambda s: build_well(s), rubric=rig.RUBRICS["building"], fast="fast" in ARGS)
    # as a kit piece: AO over everything together, so the roof shades the stones, then one mesh with slots by name
    kit = shapes.join([shapes.duplicate(o, o.name + "_k") for o in parts], "kit_copy")
    bake.vertex_ao(kit, 32)
    print("kit:", export.kit_piece(kit, "well_house", OUT))
    print(f"then: godot_console ... asset_view.tscn -- --glb={os.path.relpath(OUT, lib.ROOT)}/well_house.glb --surfaces=stone,wood,rope,thatch --dist=20 --pitch=40")
    return rep


# ---------------------------------------------------------------- a standing stone from a field

def build_stone_high(seed=4, voxel=0.012):
    """Chiseled first: a box cut by planes. Only then a little noise: big form at 5 cm, grain at 6 mm."""
    nz = sdf.Noise(seed)
    planes = shapes.random_planes((0.45, 0.32, 1.1), 7, seed, depth=(0.04, 0.2), center=(0, 0, 1.0))

    def f(P):
        d = sdf.box(P, (0, 0, 0.95), (0.46, 0.32, 1.15), 0.06)
        d = sdf.planes_cut(d, P, planes)
        return d + 0.05 * nz.fbm(P * np.array([1.6, 1.6, 0.4], np.float32), 2) + 0.006 * nz.fbm(P * 14.0, 3)

    return sdf.mesh(f, (-0.9, -0.8, -0.4), (0.9, 0.8, 2.3), voxel, name="stone_high", mat="stone", part="stone_high")


STONE_PLAN = {"asset": "stone_example", "kind": "standing_stone", "budget_tris": 4000, "ground": {"sink_min": 0.1, "sink_max": 0.6}, "parts": [{"name": "stone", "center": [0, 0, 0.95], "size": [1.0, 0.7, 2.35], "attach": "ground", "tol": 0.3}]}


def run_stone():
    lib.reset()
    d = os.path.join(OUT, "stone")
    high = build_stone_high()
    low = sdf.low_from_high(high, 1800, "stone")
    shapes.triangulate(low)
    print("uv:", uv.smart(low, 60.0, 0.006))
    maps = bake.bake_maps(low, [high], 1024, ("normal", "ao", "curvature"), d, "stone", ao_samples=64, extrusion=0.03, ray=0.09)
    # no swatch here: grey from wear and cavity alone, enough to see the bake
    wear, cav = bake.masks_from_curvature(maps["curvature"]["array"])
    covered = (maps["ao"]["array"][..., 0:1] > 0.002)
    albedo = np.clip(0.42 + wear[..., None] * 0.2 - cav[..., None] * 0.18, 0, 1) * np.array((1, 0.97, 0.9), np.float32) * covered
    img.save(os.path.join(d, "stone_albedo.png"), albedo)
    bake.pack_orm(maps["ao"]["array"], 0.88, 0.0, os.path.join(d, "stone_orm.png"))
    low.data.materials.clear()
    low.data.materials.append(export.pbr_material("stone_example", os.path.join(d, "stone_albedo.png"), maps["normal"]["path"], os.path.join(d, "stone_orm.png")))
    high.hide_render = True
    rep = report.check([low], STONE_PLAN, out=os.path.join(OUT, "stone_report.json"))
    export.export_glb(low, os.path.join(OUT, "stone.glb"))
    far = export.make_far(low, 300, "stone_far")
    far.hide_render = True
    export.export_glb(far, os.path.join(OUT, "stone_far.glb"))
    rig.critique_sheet([low], os.path.join(OUT, "stone_sheet.png"), "SDF STONE (EXAMPLE)", report=rep, rubric=rig.RUBRICS["stone"], fast="fast" in ARGS)
    return rep


# ---------------------------------------------------------------- a card plant

def run_tree():
    lib.reset()
    rng = random.Random(1)
    verts, faces, uvs = [], [], []
    for i in range(3000):
        c = Vector((rng.gauss(0, 2.2), rng.gauss(0, 2.2), 6.5 + rng.gauss(0, 1.4)))
        a = rng.uniform(0, 6.28)
        d = Vector((math.cos(a), math.sin(a), 0)) * 0.3
        u = Vector((0, 0, 0.3))
        k = len(verts)
        verts += [c - d - u, c + d - u, c + d + u, c - d + u]
        faces.append((k, k + 1, k + 2, k + 3))
        uvs += [(0, 0), (1, 0), (1, 1), (0, 1)]
    cards = shapes.from_arrays("cards", verts, faces, uvs, mat="leaves")
    trunk = shapes.lathe([(0, 0), (0.42, 0), (0.3, 1), (0.2, 3), (0.12, 6), (0, 7)], 12, name="trunk", mat="bark", wobble=0.05)
    shapes.snap_to_ground([trunk], sink=0.2)
    shapes.apply_transform(trunk)
    plan = {"asset": "tree_example", "budget_tris": 9000, "parts": [{"name": "cards", "attach": "free", "open": True, "islands": [1, 99999], "flat_ok": True}, {"name": "trunk", "attach": "ground"}]}
    rep = report.check([cards, trunk], plan, out=os.path.join(OUT, "tree_report.json"))
    rig.critique_sheet([cards, trunk], os.path.join(OUT, "tree_sheet.png"), "CARD TREE (EXAMPLE)", report=rep, rubric=rig.RUBRICS["vegetation"], samples=16, fast="fast" in ARGS)
    return rep


def main():
    bad = []
    for name, fn in (("well", run_well), ("stone", run_stone), ("tree", run_tree)):
        if ONLY in ("all", name):
            r = fn()
            print(f"{name}: report {'PASS' if r['pass'] else 'FAIL ' + str(r['failed'])}")
            if not r["pass"]:
                bad.append(name)
    print("other_classes:", "all reports pass" if not bad else f"FAILED: {bad}")


main()
