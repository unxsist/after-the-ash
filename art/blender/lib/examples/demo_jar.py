"""A demo that doesn't ship: a clay storage jar through every stage of the working notes, plus a deliberately bad
"primitive assembly" jar that the same report and rubric must fail. Read this as the worked example for your own generators.

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python art\\blender\\lib\\examples\\demo_jar.py -- [--only=good|bad|all] [--out=build/demo_jar] [--fast]

Writes (under --out): good_report.json, good_sheet.png + .jpg + .json, demo_jar.glb and demo_jar_kit.glb, maps in maps/; the same for bad_*.
Then, from game\\:  godot_console --rendering-driver vulkan res://scenes/dev/asset_view.tscn -- --glb=build/demo_jar/demo_jar.glb --dists=3,20,50 --pitch=35 --hour=15 --shot=build/demo_jar/godot.jpg --shot-size=2560x1440
           and:      ... --glb=build/demo_jar/demo_jar_kit.glb --surfaces=clay ...
"""
import json
import math
import os
import random
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))))

import bmesh  # noqa: E402
import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402

import lib  # noqa: E402
from lib import bake, export, img, report, rig, shapes, uv  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
OUT = os.path.join(lib.ROOT, ARGS.get("out", "build/demo_jar"))
CONCEPT = os.path.join(lib.ROOT, "art", "inbox", "foundation_turnaround_test", "jar_turnaround.png")
SWATCH = os.path.join(lib.ROOT, "art", "inbox", "foundation_swatch_test", "fired_clay.png")
POTTERY = os.path.join(lib.TEXTURES, "village", "village_pottery.png")

# ---------------------------------------------------------------- stage 1: the plan
# A storage jar a village potter threw years ago, for grain. Its lip is chipped, its belly rain-stained. 0.62 m tall. It sits in the yard next to a door, so
# its scale is measured against people. What must read from the game camera: the wide belly against the narrow neck, the thick lip. The concept came from
# : art/inbox/foundation_turnaround_test/jar_turnaround.png.
# The concept's human says the jar came out 0.78 m tall and 0.71 m wide, not the 0.62 and 0.46 I asked for: image models hold proportions, not sizes. So the plan keeps
# the concept's PROPORTIONS (belly/height = 0.91) at the real height I want: 0.62 m tall, 0.56 m across.

H = 0.62  # m

# ---------------------------------------------------------------- stage 2: the part plan
PLAN = {
    "asset": "demo_jar",
    "kind": "storage_jar",
    "budget_tris": [800, 3500],
    "ground": {"sink_min": 0.01, "sink_max": 0.06},
    "parts": [
        {"name": "body", "center": [0.0, 0.0, 0.29], "size": [0.57, 0.57, 0.62], "attach": "ground", "material": "clay", "tol": 0.12},
        {"name": "lug_a", "center": [0.228, 0.0, 0.39], "size": [0.165, 0.075, 0.175], "attach": "body", "material": "clay", "tol": 0.3, "repeat": "lugs"},
        {"name": "lug_b", "center": [-0.228, 0.0, 0.39], "size": [0.165, 0.075, 0.175], "attach": "body", "material": "clay", "tol": 0.3, "repeat": "lugs"},
    ],
}
RUBRIC = rig.RUBRICS["prop"]

# The profile, read off the concept's front view (m, foot to lip, then down the throat)
PROFILE = [(0.0, 0.0), (0.145, 0.0), (0.156, 0.012), (0.152, 0.036), (0.163, 0.05), (0.205, 0.095), (0.25, 0.165), (0.278, 0.24), (0.284, 0.29), (0.272, 0.35), (0.235, 0.415),
           (0.18, 0.47), (0.14, 0.503), (0.126, 0.53), (0.127, 0.548), (0.148, 0.553), (0.171, 0.566), (0.181, 0.588), (0.174, 0.61), (0.152, 0.62), (0.13, 0.613), (0.117, 0.59), (0.106, 0.555), (0.115, 0.5), (0.15, 0.43), (0.11, 0.37), (0.0, 0.345)]
MAKER_LEAN = 1.1  # degrees: nobody's potter's wheel is perfect


# ---------------------------------------------------------------- stage 3: the generator

def _lug(side, seed, segments=10):
    """A strap handle: flat oval section, grows out of the shoulder and back in, hand-made uneven. side = +1 or -1 along X."""
    rng = random.Random(seed)
    r0, r1 = 0.15 + rng.uniform(-0.004, 0.004), 0.235  # both ends well inside the body: joints are embedded, never just touching
    pts = [(r0, 0.0, 0.455), (0.232 + rng.uniform(-0.004, 0.004), 0.0, 0.487), (0.272 + rng.uniform(-0.004, 0.004), 0.0, 0.468), (0.296 + rng.uniform(-0.004, 0.004), 0.0, 0.425),
           (0.288 + rng.uniform(-0.004, 0.004), 0.0, 0.38), (0.262, 0.0, 0.355), (r1, 0.0, 0.352)]
    # (the report wants repeated units to differ: no potter pulls two handles alike)
    k_size = 1.0 + side * rng.uniform(0.04, 0.09)
    pts = [(p[0] * side, rng.uniform(-0.004, 0.004), 0.41 + (p[2] - 0.41) * k_size) for p in pts]
    sec = [(0.018 * k_size * math.cos(a), 0.026 * k_size * math.sin(a)) for a in np.linspace(0, 2 * math.pi, 8, endpoint=False)]
    ob = shapes.sweep(sec, pts, scale=lambda t: 1.0 + 0.5 * (2 * t - 1) ** 4 + rng.uniform(-0.02, 0.02), name="lug_" + ("a" if side > 0 else "b"), mat="clay",
                      part="lug_" + ("a" if side > 0 else "b"), path_subdiv=2, up=(0, 1, 0))
    return ob


def build_jar(seed=0, segments=36, wobble=0.016, lean=MAKER_LEAN, chips=True, height=H):
    """The jar as parts, in metres, base at z = 0 and slightly sunk. Same seed, same jar. Returns [body, lug_a, lug_b]."""
    rng = random.Random(seed * 7 + 1)
    k = height / H
    jitter = [(r * k * (1 + 0.012 * math.sin(i * 1.3 + seed)), z * k) for i, (r, z) in enumerate(PROFILE)]
    body = shapes.lathe(jitter, segments, name="body", mat="clay", seed=seed, wobble=wobble, wobble_freq=1.4, rim=0.008, rim_band=0.06)
    uv.seam_on_lathe(body, 270.0)  # the seam goes at the back
    # Story: a broad chip out of the lip on the front, a small one on the foot: two clusters, no more.
    if chips:
        a0 = math.radians(rng.uniform(62, 118))  # around the front (+Y, the door side)
        rim_r, rim_z = 0.172 * k, 0.61 * k
        out = Vector((math.cos(a0), math.sin(a0), 0.75)).normalized()
        centers = [Vector((rim_r * math.cos(a0), rim_r * math.sin(a0), rim_z))]
        sizes = [0.052 * k]
        normals = [out]
        af = rng.uniform(0, 6.28)
        centers.append(Vector((0.156 * k * math.cos(af), 0.156 * k * math.sin(af), 0.012 * k)))
        sizes.append(0.018 * k)
        normals.append(Vector((math.cos(af), math.sin(af), -0.2)).normalized())
        shapes.chip_at(body, centers, sizes, seed=seed + 5, normals=normals)
    lug_a = _lug(1, seed + 11)
    lug_b = _lug(-1, seed + 12)
    parts = [body, lug_a, lug_b]
    if k != 1.0:
        for o in (lug_a, lug_b):
            shapes.set_verts(o, shapes.verts_of(o) * k)
    lean_dir = rng.uniform(0, 360)
    for o in parts:
        shapes.shear(o, lean + rng.uniform(-0.3, 0.3) * 0, lean_dir)
    shapes.snap_to_ground(parts, sink=0.025)
    for o in parts:
        shapes.apply_transform(o)
    return parts


# ---------------------------------------------------------------- the bad one, for calibrating the checks

def build_bad_jar(seed=0):
    """The failure the research warns about: a jar assembled from raw primitives. A scaled UV sphere, cylinders, a torus; nothing touches quite right; flat shaded; same every time."""
    objs = []

    def add(fn, name, **kw):
        fn(**kw)
        o = bpy.context.object
        o.name = name
        o["part"] = name
        o.data.materials.append(bpy.data.materials.get("clay") or bpy.data.materials.new("clay"))
        shapes.apply_transform(o)
        objs.append(o)
        return o

    add(bpy.ops.mesh.primitive_uv_sphere_add, "body", segments=24, ring_count=16, radius=0.28, location=(0, 0, 0.3))
    add(bpy.ops.mesh.primitive_cylinder_add, "neck", vertices=24, radius=0.13, depth=0.14, location=(0, 0, 0.62))
    add(bpy.ops.mesh.primitive_torus_add, "lip", major_radius=0.14, minor_radius=0.025, major_segments=24, minor_segments=8, location=(0, 0, 0.69))
    add(bpy.ops.mesh.primitive_cylinder_add, "foot", vertices=24, radius=0.15, depth=0.03, location=(0, 0, 0.02))
    # handles: tori that don't touch the jar (2.5 cm air), identical twins
    for side, nm in ((1, "lug_a"), (-1, "lug_b")):
        o = add(bpy.ops.mesh.primitive_torus_add, nm, major_radius=0.05, minor_radius=0.014, major_segments=16, minor_segments=6, location=(side * 0.365, 0, 0.42), rotation=(math.pi / 2, 0, 0))
    return objs


BAD_PLAN = dict(PLAN)
BAD_PLAN["parts"] = PLAN["parts"] + [
    {"name": "neck", "center": [0, 0, 0.62], "size": [0.26, 0.26, 0.14], "attach": "body", "material": "clay"},
    {"name": "lip", "center": [0, 0, 0.69], "size": [0.33, 0.33, 0.05], "attach": "neck", "material": "clay"},
    {"name": "foot", "center": [0, 0, 0.02], "size": [0.3, 0.3, 0.03], "attach": "ground", "material": "clay"},
]


# ---------------------------------------------------------------- stage 7: surface

def high_poly_of(low):
    """The usual way from a low poly to a high poly here: subsurf (edges round off, chips soften) plus layered displacement, big to small. Calm at the lower belly, one patch of pitting."""
    high = shapes.duplicate(low, "jar_high")
    # keep the seam of UVs out of it: only geometry matters here
    shapes.subsurf(high, 3)
    mask_lip = lambda p: 0.35 + 0.65 * np.clip((p[:, 2] - 0.42) / 0.1, 0, 1)
    shapes.displace(high, [
        {"kind": "rings", "freq": 55.0, "amp": 0.00038, "wander": 1.6},  # throwing lines, 1.8 cm apart, the hand-thrown read in close-ups
        {"kind": "fbm", "freq": 7.0, "amp": 0.0032, "octaves": 2},  # thumb-sized undulation
        {"kind": "fbm", "freq": 42.0, "amp": 0.00055, "octaves": 3},  # grog
    ], seed=9)
    shapes.displace(high, [{"kind": "voronoi", "freq": 90.0, "amp": 0.00035}], seed=10, mask=mask_lip)
    # the fresh break is rough where the skin is smooth: subsurf carried the "chipped" flag along, so displace those faces harder
    me = high.data
    if "chipped" in me.attributes:
        flags = np.empty(len(me.polygons), np.float32)
        me.attributes["chipped"].data.foreach_get("value", flags)
        n = len(me.polygons)
        total = np.empty(n, np.int32)
        me.polygons.foreach_get("loop_total", total)
        vi = np.empty(len(me.loops), np.int32)
        me.loops.foreach_get("vertex_index", vi)
        v_flag = np.zeros(len(me.vertices), np.float32)
        np.maximum.at(v_flag, vi, np.repeat(flags, total))
        shapes.displace(high, [{"kind": "voronoi", "freq": 60.0, "amp": 0.0032}, {"kind": "fbm", "freq": 120.0, "amp": 0.0014}], seed=11, mask=lambda p: v_flag)
    return high


def surface(low, high, size=1024, maps_dir=None):
    """UVs, bakes, the swatch projected through metre UVs, wear from curvature, a painted band from the pottery atlas, ORM. Returns the PBR material."""
    os.makedirs(maps_dir, exist_ok=True)
    t = {}
    t0 = time.time()
    # (Triangulate first: the bake's tangents and the export's must agree, and the chips left n-gons.)
    shapes.triangulate(low)
    st = uv.unwrap(low, seams=False, margin=0.01)
    print("uv:", st, uv.stats(low, size))
    uv.cylindrical(low, center=(0, 0, 0), name="metres")
    low.data.uv_layers.active = low.data.uv_layers["UVMap"]
    low.data.uv_layers["UVMap"].active_render = True
    t["uv"] = round(time.time() - t0, 1)

    t0 = time.time()
    baked = bake.bake_maps(low, [high], size, ("normal", "ao", "curvature"), maps_dir, "jar", ao_samples=64, extrusion=0.012, ray=0.04)
    t["bake"] = round(time.time() - t0, 1)
    coords = bake.uv_coords(low, "metres", size)
    chipped = bake.attr_mask(low, "chipped", size)
    wear, cavity = bake.masks_from_curvature(baked["curvature"]["array"])
    ao = baked["ao"]["array"][..., 0]

    # albedo: the GPT swatch, cleaned, tiled through metre UVs. The band comes from the existing painted pottery atlas (GPT image, row 2 of 4: cream spirals).
    sys.path.insert(0, os.path.join(lib.ROOT, "art", "tools"))
    import asset_textures as tex
    src = img.load(SWATCH)[..., :3]
    swatch, sw_n, sw_r, sw_h, info = tex.process_swatch(src, 0.8, 1024, 0.8, (0.75, -0.06, 0.03))
    print("swatch:", info["seam_before"], "->", info["seam_after"], info["gates"])
    base = bake.sample_tiled(swatch, coords, 0.8)[..., :3]
    # the swatch runs a little orange against the concept: pull it down, in linear
    lin = img.to_lin(base)
    y = img.luma(lin)[..., None]
    lin = (y + (lin - y) * 0.9) * np.array((0.95, 0.86, 0.72), np.float32)
    pot = img.load(POTTERY)[..., :3]
    h = pot.shape[0]
    strip = pot[int(h * 0.29):int(h * 0.495)]
    z, u = coords[..., 1], coords[..., 0]
    z0, z1 = 0.235, 0.385
    wraps = 2.0
    circ = 2 * math.pi * 0.284
    band_uv = np.stack([u, (z - z0) / (z1 - z0)], -1)
    band = bake.sample_tiled(strip, band_uv, (circ / wraps, 1.0))[..., :3]
    # the band's edges come off where a brush would have worn: the swatch's height roughens them
    rag = bake.sample_tiled(sw_h, coords, 0.8)[..., 0]
    e = np.minimum((z - z0) / 0.012, (z1 - z) / 0.012) + (rag - 0.5) * 1.6
    band_m = np.clip(e, 0.0, 1.0)
    outside = np.ones_like(z, bool)
    lin = lin * (1 - band_m[..., None] * 0.92) + img.to_lin(band) * (band_m[..., None] * 0.92)
    # wear: pale raw clay on convex edges (lip, handles, foot), broken faces paler still; dirt in the cavities; rain stains under the shoulder and at the foot
    pale = img.to_lin(np.array((0.8, 0.68, 0.52), np.float32))
    k = np.clip(wear * 0.6, 0.0, 1.0)[..., None]
    lin = lin * (1 - k) + pale * k
    # a fresh break is the clay's own body, a little lighter than the fired skin, and its edge isn't ruled: the swatch's height frays the mask
    fresh = img.to_lin(np.array((0.84, 0.62, 0.46), np.float32)) * (0.8 + 0.5 * rag[..., None])
    k = np.clip((chipped - 0.25 + (rag - 0.5) * 0.5) * 2.4, 0.0, 1.0)[..., None]
    lin = lin * (1 - k) + fresh * k
    dirt = img.to_lin(np.array((0.2, 0.15, 0.11), np.float32))
    grime = np.clip(cavity * 0.55, 0, 1)[..., None]
    lin = lin * (1 - grime) + dirt * grime
    # rain stains running down from the shoulder: the swatch's height, stretched along the fall line (still the GPT image, only sampled long)
    streak = bake.sample_tiled(sw_h, np.stack([u, z * 0.08], -1), 0.8)[..., 0]
    st = np.clip((streak - 0.56) * 5.0, 0.0, 1.0) * np.clip((0.42 - z) / 0.1, 0.0, 1.0) * np.clip(z / 0.1, 0.0, 1.0)
    st = img.blur(st, 5.0, wrap=False)  # (the swatch's patches are blocky at this stretch)
    lin = lin * (1 - st[..., None] * 0.3)
    foot = np.clip((0.12 - z) / 0.1, 0.0, 1.0)[..., None] ** 1.5
    lin = lin * (1 - foot * 0.45) + (img.to_lin(np.array((0.38, 0.3, 0.2), np.float32))) * (foot * 0.45)
    albedo = img.to_srgb(lin)  # occlusion stays out: it's in the ORM, and the village shader darkens the sky light with it
    alb_path = os.path.join(maps_dir, "jar_albedo.png")
    img.save(alb_path, albedo)
    rough = np.clip(0.78 - band_m * 0.1 - wear * 0.1 + chipped * 0.12, 0.3, 1.0)
    orm_path = os.path.join(maps_dir, "jar_orm.png")
    bake.pack_orm(ao, rough, 0.0, orm_path)
    print("albedo range:", tex.albedo_range(albedo), "timing", t)
    mat = export.pbr_material("demo_jar_clay", alb_path, baked["normal"]["path"], orm_path)
    return mat, {"uv": uv.stats(low, size), "bake_seconds": t, "checks": {k: v["check"] for k, v in baked.items()}, "swatch": info}


# ---------------------------------------------------------------- the two runs

def run_good():
    lib.reset()
    t0 = time.time()
    parts = build_jar(seed=1)
    rep = report.check(parts, PLAN, out=os.path.join(OUT, "good_report.json"))
    if "fast" in ARGS:
        rig.critique_sheet(parts, os.path.join(OUT, "good_sheet_fast.png"), "DEMO JAR, FAST", CONCEPT, builder=lambda s: build_jar(s, chips=False), report=rep, rubric=RUBRIC, fast=True)
        return rep
    low = shapes.join(parts, "demo_jar", part="demo_jar")
    high = high_poly_of(low)
    mat, info = surface(low, high, 1024, os.path.join(OUT, "maps"))
    low.data.materials.clear()
    low.data.materials.append(mat)
    # low-poly smoothing: all smooth, except the broken edges of the chips
    shapes.smooth_shade(low, 55.0)
    high.hide_render = True
    uv.drop_layer(low, "metres")
    probs = export.check_asset(low, "demo_jar")
    info_glb = export.export_glb(low, os.path.join(OUT, "demo_jar.glb"), vertex_color="NONE")
    far = export.make_far(low, 300, "demo_jar_far")
    far_glb = export.export_glb(far, os.path.join(OUT, "demo_jar_far.glb"), vertex_color="NONE")
    far.hide_render = True
    numbers = rig.critique_sheet([low], os.path.join(OUT, "good_sheet.png"), "DEMO JAR (GOOD): FINAL", CONCEPT, builder=lambda s: build_jar(s), report=rep, rubric=RUBRIC)
    rig.render_view([low], os.path.join(OUT, "good_view.png"), az=35, el=20)
    # The same jar as a kit piece: shared "clay" slot, vertex AO, metre UVs, no textures in the glb
    kit_parts = build_jar(seed=1)
    kit_low = shapes.join(kit_parts, "kit", part="kit")
    bake.vertex_ao(kit_low, 48)
    kit_meta = export.kit_piece(kit_low, "demo_jar_kit", OUT)
    with open(os.path.join(OUT, "good_summary.json"), "w", newline="\n") as f:
        json.dump({"report_pass": rep["pass"], "failed": rep["failed"], "sheet": numbers, "surface": info, "glb": info_glb, "far_glb": far_glb, "kit": kit_meta, "check_asset": probs, "seconds": round(time.time() - t0, 1)}, f, indent=1)
    print(f"good jar: report {'PASS' if rep['pass'] else 'FAIL'}; IoU {numbers.get('concept', {}).get('iou_min')}; value {numbers.get('value', {}).get('pass')}; {time.time() - t0:.0f} s")
    return rep


def run_bad():
    lib.reset()
    parts = build_bad_jar()
    rep = report.check(parts, BAD_PLAN, out=os.path.join(OUT, "bad_report.json"))
    numbers = rig.critique_sheet(parts, os.path.join(OUT, "bad_sheet.png"), "DEMO JAR (BAD): PRIMITIVE ASSEMBLY", CONCEPT, builder=lambda s: build_bad_jar(s), report=rep, rubric=RUBRIC)
    rig.render_view(parts, os.path.join(OUT, "bad_view.png"), az=35, el=20)
    # Stage 8's pairwise critique: both orders, concept vs each jar, and the jars against each other
    crop = rig.concept_crop(CONCEPT, 2)
    good = os.path.join(OUT, "good_view.png")
    bad = os.path.join(OUT, "bad_view.png")
    if os.path.exists(good):
        rig.pair(crop, good, os.path.join(OUT, "pair_concept_good"), ("CONCEPT", "RENDER"))
        rig.pair(bad, good, os.path.join(OUT, "pair_bad_good"), ("BAD", "GOOD"))
    rig.pair(crop, bad, os.path.join(OUT, "pair_concept_bad"), ("CONCEPT", "RENDER"))
    print(f"bad jar: report {'PASS' if rep['pass'] else 'FAIL'} ({rep['failed']}); IoU {numbers.get('concept', {}).get('iou_min')}; value {numbers.get('value', {}).get('pass')}")
    return rep


def main():
    only = ARGS.get("only", "all")
    if only in ("all", "good"):
        run_good()
    if only in ("all", "bad"):
        run_bad()


main()
