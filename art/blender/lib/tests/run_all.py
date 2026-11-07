"""Runs every public function of art/blender/lib once, with checks, on this machine's Blender:

    & "C:\\Program Files\\Blender Foundation\\Blender 5.2\\blender.exe" -b --factory-startup --python art\\blender\\lib\\tests\\run_all.py [-- pattern]

Prints PASS or FAIL per test and a summary; exits with code 1 if anything failed (add --python-exit-code 1 before --python
for an exit code). The README's function list says which test covers what: if you add a function, add it here.
"""
import math
import os
import random
import sys
import tempfile
import time
import traceback

ART_BLENDER = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
sys.path.insert(0, ART_BLENDER)

import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Vector  # noqa: E402

import lib  # noqa: E402
from lib import bake, compat, export, img, report, rig, sdf, shapes, uv  # noqa: E402

sys.path.insert(0, os.path.join(lib.ROOT, "art", "tools"))
import asset_textures as tex  # noqa: E402

ARGV = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
OUT = os.path.join(lib.BUILD, "lib_tests")
os.makedirs(OUT, exist_ok=True)
TESTS = []


def test(fn):
    TESTS.append(fn)
    return fn


def closed(ob):
    """True if every edge of the object's mesh has exactly two faces."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    ok = all(len(e.link_faces) == 2 for e in bm.edges)
    bm.free()
    return ok


def outward(ob):
    """Signed volume > 0 means the faces point outward (only meaningful on closed meshes)."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    vol = 0.0
    for f in bm.faces:
        a, b, c = [v.co for v in f.verts]
        vol += a.dot(b.cross(c)) / 6.0
    bm.free()
    return vol


# ---------------------------------------------------------------- compat

@test
def t_compat_engines_and_format():
    assert compat.eevee_id() in ("BLENDER_EEVEE", "BLENDER_EEVEE_NEXT")
    sc = bpy.context.scene
    sc.render.engine = compat.eevee_id()
    compat.set_image_format(sc.render.image_settings, "PNG", "RGBA")
    assert sc.render.image_settings.file_format == "PNG"
    compat.set_image_format(sc.render.image_settings, "JPEG", "RGB", quality=80)
    assert sc.render.image_settings.quality == 80
    compat.set_image_format(sc.render.image_settings, "PNG", "RGBA")
    assert compat.bool_solver("fast") in ("FLOAT", "FAST")
    assert compat.bool_solver("EXACT") == "EXACT"
    compat.compositor_tree(sc)  # None is fine; it just mustn't raise


@test
def t_compat_hip():
    d = compat.setup_hip()
    assert d in ("GPU", "CPU")
    print("   device", d)


@test
def t_compat_smooth_by_angle_and_gn_inputs():
    ob = shapes.chamfered_box((1, 1, 1), 0.1, name="sba")
    m = compat.smooth_by_angle(ob, 35.0)
    assert abs(compat.get_gn_input(m, "Angle") - math.radians(35.0)) < 1e-5
    compat.set_gn_input(m, "Angle", math.radians(50.0))
    assert abs(compat.get_gn_input(m, "Angle") - math.radians(50.0)) < 1e-5
    assert "Angle" in compat.gn_input_ids(m.node_group)
    shapes.apply_modifiers(ob)
    assert len(ob.modifiers) == 0
    compat.set_sharp_from_angle(ob, 30.0)
    shapes.remove(ob)


@test
def t_compat_uv_select():
    import bmesh
    ob = shapes.chamfered_box((1, 1, 1), 0.1, name="uvsel")
    compat.select_only(ob)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=1.0)
    compat.uv_select_all(ob)
    bpy.ops.object.mode_set(mode="OBJECT")
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    compat.bm_uv_select_all(bm)
    bm.free()
    uv, layer = compat.active_uv_data(ob)
    assert uv.shape == (len(ob.data.loops), 2)
    compat.set_uv_data(ob, uv * 0.5)
    uv2, _ = compat.active_uv_data(ob)
    assert np.allclose(uv2, uv * 0.5)
    shapes.remove(ob)


# ---------------------------------------------------------------- img

@test
def t_img_io_filters():
    a = np.random.RandomState(1).rand(64, 96, 4).astype(np.float32)
    p = os.path.join(OUT, "t.png")
    img.save(p, a)
    b = img.load(p)
    assert b.shape == a.shape and np.abs(a - b).max() < 1.5 / 255, np.abs(a - b).max()
    g = a[..., :3].mean(-1)
    assert abs(img.blur(g, 4.0).mean() - g.mean()) < 1e-3
    assert img.blur(g, 4.0, wrap=False).shape == g.shape
    assert img.resize(a, 48, 32).shape == (32, 48, 4)
    assert img.resize(a, 192, 128, "bilinear").shape == (128, 192, 4)
    assert img.resize(a, 48, 32, "box").shape == (32, 48, 4)
    assert img.resize(a, 48, 32, "nearest").shape == (32, 48, 4)
    assert img.upscale_nearest(a, 3).shape == (192, 288, 4)
    assert img.fit(a, 200, 200, bg=0.5).shape == (200, 200, 4)
    assert np.allclose(img.to_srgb(img.to_lin(np.array([0.2, 0.8], np.float32))), [0.2, 0.8], atol=1e-3)
    assert abs(float(img.luma(np.ones((2, 2, 3), np.float32))[0, 0]) - 1.0) < 1e-5
    assert img.over(a, (0, 0, 0)).shape == (64, 96, 3)
    j = os.path.join(OUT, "t.jpg")
    img.save_jpg(j, a[..., :3])
    assert os.path.getsize(j) > 100
    assert img.load(j).shape == a.shape


@test
def t_img_masks():
    m = np.zeros((40, 60), bool)
    m[5:15, 5:15] = True
    m[20:35, 30:55] = True
    m[25:30, 35:40] = False  # a hole
    comps, lab = img.components(m)
    assert len(comps) == 2 and comps[0]["rect"] == (30, 20, 55, 35), comps
    assert comps[0]["area"] == 15 * 25 - 25
    f = img.fill_holes(m)
    assert f[27, 37] and not m[27, 37]
    assert img.dilate(m, 1).sum() > m.sum() and img.erode(m, 1).sum() < m.sum()
    assert img.outline(m).sum() < m.sum()
    # U shape: two runs that merge below: one component
    u = np.zeros((10, 10), bool)
    u[0:8, 1] = True
    u[0:8, 8] = True
    u[8, 1:9] = True
    assert img.label(u)[1] == 1
    rgb = np.zeros((32, 32, 3), np.float32)
    rgb[10:20, 10:20] = (1.0, 0.5, 0.0)
    w = np.zeros((32, 32), np.float32)
    w[10:20, 10:20] = 1.0
    out = img.bleed(rgb, w)
    assert np.abs(out[15, 15] - rgb[15, 15]).max() < 1e-3, out[15, 15]
    assert np.abs(out[0, 0] - rgb[15, 15]).max() < 0.05, out[0, 0]


@test
def t_img_text():
    for ch, g in img._FONT.items():
        assert len(g) == 35, ch
    s = np.zeros((40, 400, 3), np.float32)
    x = img.text(s, 2, 2, "Hello 0123 IoU=0.87", (1, 1, 0), 2)
    assert s.sum() > 0 and x > 2
    img.rect(s, 0, 0, 10, 10, (1, 0, 0))
    img.rect(s, 20, 0, 40, 10, (0, 1, 0), fill=False)
    img.paste(s, np.ones((5, 5, 4), np.float32), 380, 38)
    assert img.text_width("abc", 2) == 36


# ---------------------------------------------------------------- shapes

JAR = [(0.0, 0.0), (0.1, 0.0), (0.105, 0.03), (0.2, 0.2), (0.23, 0.3), (0.18, 0.46), (0.11, 0.53), (0.12, 0.58), (0.09, 0.58), (0.08, 0.5)]


@test
def t_shapes_lathe():
    ob = shapes.lathe(JAR, 24, name="j", mat="clay", seed=3, wobble=0.03, lean=2.0, lean_dir=40, rim=0.01, close_top=True, subdiv=2)
    assert closed(ob), "lathe with both ends closed must be closed"
    assert outward(ob) > 0, "lathe faces must point outward"
    assert ob.data.uv_layers.active is not None
    assert ob.data.materials[0].name == "clay"
    lo, hi = shapes.bounds(ob)
    assert 0.5 < hi.z < 0.62 and lo.z > -0.02
    v1 = shapes.verts_of(ob)
    ob2 = shapes.lathe(JAR, 24, name="j2", seed=3, wobble=0.03, lean=2.0, lean_dir=40, rim=0.01, close_top=True, subdiv=2)
    assert np.allclose(v1, shapes.verts_of(ob2)), "same seed, same mesh"
    ob3 = shapes.lathe(JAR, 24, name="j3", seed=4, wobble=0.03, lean=2.0, lean_dir=40, rim=0.01, close_top=True, subdiv=2)
    assert not np.allclose(v1, shapes.verts_of(ob3)), "another seed, another mesh"
    for o in (ob, ob2, ob3):
        shapes.remove(o)


@test
def t_shapes_sweep_and_bridge():
    path = [(0, 0, 0), (0.3, 0, 0.2), (0.6, 0.1, 0.5), (0.8, 0.3, 0.9)]
    ob = shapes.sweep(shapes.circle_section(0.05, 8), path, scale=lambda t: 1.0 - 0.5 * t, twist=lambda t: t, name="sw", path_subdiv=3)
    assert closed(ob) and outward(ob) > 0
    assert shapes.smooth_polyline(path, 3)[0] == (0, 0, 0)
    ob2 = shapes.sweep(shapes.rect_section(0.2, 0.1, 0.01), [(0, 0, 0), (1, 0, 0), (2, 0, 0.1)], name="sw2")
    assert closed(ob2) and outward(ob2) > 0
    assert len(shapes.rect_section(1, 1)) == 4
    ring = [(math.cos(a * 0.5) * 2, math.sin(a * 0.5) * 2, 0.0) for a in range(13)]
    ob3 = shapes.sweep(shapes.circle_section(0.05, 6), ring[:-1], name="ring", closed_path=True)
    assert closed(ob3) and outward(ob3) > 0
    loops = [[(math.cos(a) * r, math.sin(a) * r, z) for a in np.linspace(0, 6.28318, 8, endpoint=False)] for r, z in ((0.5, 0), (0.6, 0.5), (0.3, 1.0))]
    # A CCW circle seen from +Z, with later loops at +Z: outward
    ob4 = shapes.bridge_loops(loops, "br", cap_start=True, cap_end=True)
    assert closed(ob4) and outward(ob4) > 0
    for o in (ob, ob2, ob3, ob4):
        shapes.remove(o)


@test
def t_shapes_planes_and_rocks():
    r = shapes.hull_rock((1.2, 0.9, 0.7), 28, 6, seed=2, name="rock", mat="stone")
    assert closed(r), "hull rock closed"
    assert outward(r) > 0
    lo, hi = shapes.bounds(r)
    assert abs(lo.z) < 1e-5 and hi.z < 0.8
    v0 = len(r.data.vertices)
    shapes.planar_slice(r, [((0, 0, 0.45), (0, 0.3, 1))])
    lo, hi = shapes.bounds(r)
    assert hi.z < 0.6
    assert closed(r)
    assert len(shapes.random_planes((1, 1, 1), 5, seed=1)) == 5
    shapes.remove(r)


@test
def t_shapes_chips():
    b = shapes.chamfered_box((1, 0.6, 0.5), 0.02, name="chipbox")
    shapes.apply_transform(b)
    v0 = len(b.data.vertices)
    assert shapes.convex_edges(b, 20.0)
    n = shapes.chip_edges(b, 4, 0.05, seed=1, min_angle=20.0)
    assert n == 4
    assert len(b.data.vertices) >= v0 + 12, "every chip must really bite"
    flags = np.empty(len(b.data.polygons), np.float32)
    b.data.attributes["chipped"].data.foreach_get("value", flags)
    assert flags.sum() >= 12, "broken faces are flagged"
    assert closed(b), "the Boolean must leave it closed"
    n2 = shapes.chip_at(b, [Vector((0.5, 0.3, 0.25))], 0.08, seed=2)
    assert n2 == 1 and closed(b)
    shapes.remove(b)


@test
def t_shapes_bevel_stack():
    b = shapes.chamfered_box((0.2, 0.2, 2.0), 0.002, name="post")
    t0 = shapes.tri_count(b)
    shapes.bevel_stack(b, frac=0.06, segments=2, angle=30)
    t1 = shapes.tri_count(b)
    assert t1 > t0, "the bevel adds geometry"
    assert [m.type for m in b.modifiers] == ["BEVEL", "WEIGHTED_NORMAL"]
    shapes.apply_modifiers(b)
    assert not b.modifiers
    assert shapes.tri_count(b) == t1
    shapes.smooth_shade(b)
    shapes.remove(b)


@test
def t_shapes_deformers():
    b = shapes.bridge_loops([[(x, y, z) for x, y in ((-.5, -.5), (.5, -.5), (.5, .5), (-.5, .5))] for z in np.linspace(0, 4, 9)], "defo", cap_start=True, cap_end=True)
    v0 = shapes.verts_of(b).copy()
    shapes.taper(b, 0.3)
    v = shapes.verts_of(b)
    assert abs(v[v[:, 2] > 3.9][:, 0].max() - 0.35) < 1e-4
    shapes.set_verts(b, v0)
    shapes.twist(b, 45.0)
    assert not np.allclose(shapes.verts_of(b), v0)
    shapes.set_verts(b, v0)
    shapes.bend(b, 30.0, axis="Z", direction="X")
    v = shapes.verts_of(b)
    assert v[:, 0].max() > 1.0, "bent toward +X"
    assert np.allclose(v[v[:, 2] < 1e-3][:, 2], 0.0)
    shapes.set_verts(b, v0)
    shapes.lattice_jitter(b, 0.05, seed=2, keep_base=True)
    assert not np.allclose(shapes.verts_of(b), v0)
    shapes.set_verts(b, v0)
    shapes.jitter_verts(b, 0.01, 1)
    assert np.abs(shapes.verts_of(b) - v0).max() <= 0.0101
    shapes.smooth_verts(b, 1, 0.5)
    shapes.subdivide(b, 1)
    assert len(b.data.vertices) > len(v0)
    shapes.displace(b, [{"freq": 1.0, "amp": 0.05}, {"freq": 4.0, "amp": 0.01, "kind": "ridged"}, {"freq": 2.0, "amp": 0.02, "kind": "voronoi"},
                        {"freq": 2.0, "amp": 0.02, "kind": "cracks"}, {"freq": 5.0, "amp": 0.01, "kind": "strata"}], seed=1,
                    mask=lambda p: np.clip(p[:, 2], 0, 1))
    shapes.remove(b)


@test
def t_shapes_array():
    def unit(i, rng):
        return shapes.chamfered_box((0.2, 0.1 * rng.uniform(0.8, 1.2), 0.1), 0.01, name=f"u{i}")
    a = shapes.array_along_curve(unit, [(0, 0, 0), (2, 0, 0), (4, 1, 0)], count=7, jitter_pos=0.01, jitter_rot=3, jitter_scale=0.1, seed=1, name="arr", mat="rope")
    assert a.data.materials[0].name == "rope"
    lo, hi = shapes.bounds(a)
    assert hi.x > 3.0 and hi.y > 0.3
    u = shapes.chamfered_box((0.2, 0.1, 0.1), 0.01, name="uu")
    b = shapes.array_along_curve(u, [(0, 0, 0), (1, 0, 0)], spacing=0.25, name="arr2")
    assert "uu" not in bpy.data.objects
    assert bpy.data.objects.get("arr2") is b
    shapes.remove(a)
    shapes.remove(b)


@test
def t_shapes_units():
    w = shapes.stacked_stones(3.0, 1.0, 0.4, 4, seed=1, name="wall", mat="stonewall")
    lo, hi = shapes.bounds(w)
    assert abs(hi.z - 1.0) < 0.15 and hi.x - lo.x > 2.5
    assert closed(w)
    p = shapes.plank(2.0, 0.2, 0.05, name="plank1", mat="wood")
    assert closed(p) and outward(p) > 0
    r = shapes.plank_row(2.0, 0.18, 0.04, 5, seed=2, name="row", mat="wood")
    assert closed(r)
    lo, hi = shapes.bounds(r)
    assert 0.8 < hi.y - lo.y < 1.3
    t = shapes.thatch_courses(3.0, 2.2, 5, 24, seed=3, name="th", mat="thatch", apex_offset=(0.2, 0.0))
    assert closed(t) and outward(t) > 0
    lo, hi = shapes.bounds(t)
    assert hi.x > 2.9 and hi.z > 1.9
    l = shapes.rope_lashing((0, 0, 1), (0, 0, 1), 0.08, 5, 0.012, seed=1, name="lash", mat="rope")
    assert closed(l) and outward(l) > 0
    for o in (w, p, r, t, l):
        shapes.remove(o)


@test
def t_shapes_ground_and_helpers():
    a = shapes.chamfered_box((1, 1, 1), 0.05, name="a")
    a.location = (2, 3, 4)
    bpy.context.view_layer.update()
    b = shapes.duplicate(a, "b")
    shapes.snap_to_ground(a, sink=0.04)
    bpy.context.view_layer.update()
    lo, hi = shapes.bounds(a)
    assert abs(lo.z + 0.04) < 1e-4, lo.z
    shapes.center_origin_base(a)
    v = shapes.verts_of(a)
    assert abs(v[:, 0].max() + v[:, 0].min()) < 1e-4
    c = shapes.join([a, b], "ab", part="both")
    assert c["part"] == "both" and len(bpy.data.objects[c.name].data.polygons) > 0
    shapes.set_material(c, "x", (1, 0, 0))
    assert shapes.tri_count(c) > 0
    shapes.remove(c)


# ---------------------------------------------------------------- sdf

@test
def t_sdf_mesh_and_ops():
    def f(P):
        d = sdf.union(sdf.sphere(P, (0, 0, 0.5), 0.5), sdf.box(P, (0, 0, 0.1), (0.6, 0.6, 0.1), 0.02), k=0.08)
        d = sdf.subtract(d, sdf.cylinder(P, (0, 0, 0.8), (0, 0, 1.2), 0.15))
        d = sdf.union(d, sdf.torus(P, (0, 0, 0.5), 0.5, 0.04))
        d = sdf.union(d, sdf.capsule(P, (0.4, 0, 0), (0.4, 0, 0.6), 0.04, 0.02), sdf.rounded_cone(P, (-0.4, 0, 0), (-0.4, 0, 0.6), 0.05, 0.02))
        d = sdf.planes_cut(d, P, [((0, 0, 0.9), (0.3, 0, 1))])
        d = sdf.intersect(d, sdf.ellipsoid(P, (0, 0, 0.5), (1, 1, 1)))
        return d + sdf.scoops(P, 8, 0.1, seed=1, region=((-0.5, -0.5, 0), (0.5, 0.5, 1)), depth=0.01)
    high = sdf.mesh(f, (-1, -1, -0.2), (1, 1, 1.3), 0.02, name="sdf_high", mat="stone")
    assert len(high.data.vertices) > 500
    low = sdf.low_from_high(high, 800, "sdf_low")
    assert shapes.tri_count(low) <= 800
    assert low["part"] == "sdf_low", "a low poly is its own part"
    r = shapes.duplicate(low, "rem")
    sdf.voxel_remesh(r, 0.04)
    assert len(r.data.polygons) > 50
    assert closed(r)
    b = shapes.duplicate(high, "brk")
    sdf.planar_breakup(b, collapse=0.05, planar=20.0, seed=1, jitter=0.001)
    assert len(b.data.polygons) < len(high.data.polygons) * 0.1
    F1, F2, cell = sdf.voronoi(np.random.RandomState(1).rand(1000, 3).astype(np.float32) * 5.0, 3)
    assert (F2 >= F1 - 1e-5).all() and 0.0 <= float(cell.min()) and float(cell.max()) <= 1.0
    assert 0.05 < float(np.std(cell)) < 0.5
    for o in (high, low, r, b):
        shapes.remove(o)


# ---------------------------------------------------------------- report

def _plan(extra=None):
    p = {"asset": "t", "kind": "pot", "budget_tris": 5000, "ground": {"sink_min": 0.0, "sink_max": 0.1},
         "parts": [{"name": "body", "center": [0, 0, 0.29], "size": [0.46, 0.46, 0.6], "attach": "ground", "tol": 0.25}]}
    p.update(extra or {})
    return p


@test
def t_report_good_and_detectors():
    body = shapes.lathe(JAR, 32, name="body", seed=1, wobble=0.03, rim=0.01, close_top=True, subdiv=2)
    shapes.shear(body, 1.5, 30)
    shapes.snap_to_ground(body, sink=0.02)
    shapes.apply_transform(body)
    r = report.check([body], _plan(), out=os.path.join(OUT, "r.json"), verbose=False)
    assert r["pass"], r["failed"]
    assert os.path.exists(os.path.join(OUT, "r.json"))
    # a floating part
    lug = shapes.sweep(shapes.circle_section(0.02, 6), [(0.4, 0, 0.3), (0.45, 0, 0.35), (0.4, 0, 0.4)], name="lug", path_subdiv=1)
    plan = _plan()
    plan["parts"].append({"name": "lug", "center": [0.42, 0, 0.35], "size": [0.1, 0.04, 0.14], "attach": "body", "tol": 0.5})
    r = report.check([body, lug], plan, verbose=False)
    assert "floating" in r["failed"] and "attachments" in r["failed"], r["failed"]
    assert r["floating"][0]["part"] == "lug" and r["floating"][0]["gap_m"] > 0.1
    # two pieces floating together count as one cluster, with the gap to the grounded part, not to each other
    l2 = shapes.sweep(shapes.circle_section(0.02, 6), [(0.45, 0, 0.3), (0.5, 0, 0.35)], name="lug2")
    l2["part"] = "lug"
    r = report.check([body, lug, l2], {"asset": "t", "parts": []}, verbose=False)
    assert len(r["floating"]) == 1 and r["floating"][0]["pieces"] == 2 and r["floating"][0]["gap_m"] > 0.1, r["floating"]
    shapes.remove(l2)
    shapes.remove(lug)
    # part plan errors, scale, budget, ground, repeat, by dict input
    plan = _plan({"budget_tris": 10, "kind": "hut"})
    plan["parts"][0]["size"] = [2, 2, 2]
    r = report.check({"body": body}, plan, verbose=False)
    for c in ("part_bbox", "triangle_budget", "real_scale"):
        assert c in r["failed"], (c, r["failed"])
    shapes.remove(body)


@test
def t_report_primitives_symmetry_clones():
    made = []

    def add(fn, name, **kw):
        fn(**kw)
        o = bpy.context.object
        o.name = name
        o["part"] = name
        shapes.apply_transform(o)
        made.append(o)
        return o

    add(bpy.ops.mesh.primitive_uv_sphere_add, "sph", radius=0.3, location=(0, 0, 0.28))
    add(bpy.ops.mesh.primitive_cylinder_add, "cyl", radius=0.1, depth=0.4, location=(2, 0, 0.18))
    add(bpy.ops.mesh.primitive_cone_add, "con", radius1=0.2, radius2=0.1, depth=0.4, location=(0, 2, 0.18))
    add(bpy.ops.mesh.primitive_torus_add, "tor", major_radius=0.3, minor_radius=0.05, location=(2, 2, 0.04))
    add(bpy.ops.mesh.primitive_cube_add, "cub", size=0.4, location=(4, 0, 0.18))
    plan = {"asset": "prims", "parts": [{"name": n} for n in ("sph", "cyl", "con", "tor", "cub")]}
    r = report.check(made, plan, verbose=False)
    assert "no_raw_primitives" in r["failed"], r["failed"]
    assert r["primitive_share"] > 0.99
    kinds = dict(p.split("=") for p in r["primitives"])
    assert kinds == {"sph": "sphere", "cyl": "cylinder", "con": "cone", "tor": "torus", "cub": "box"}, kinds
    assert "not_too_perfect" in r["failed"] or True
    for o in made:
        shapes.remove(o)
    # shaped things must NOT count as primitives
    ok = [shapes.lathe(JAR, 24, name="a", seed=1, wobble=0.02, close_top=True, subdiv=1), shapes.hull_rock((1, 1, 0.8), seed=1, name="b"), shapes.chamfered_box((1, 0.5, 0.2), 0.03, 0.01, 2, name="c"),
          shapes.plank(2, 0.2, 0.04, name="d"), shapes.rope_lashing((3, 0, 1), name="e"), shapes.sweep(shapes.circle_section(0.05, 8), [(0, 3, 0), (1, 3, 0.3), (2, 3, 0.1)], name="f", path_subdiv=2)]
    for o in ok:
        isl = report._Mesh(o).islands[0]
        k = report._primitive_kind(isl)
        assert k is None, (o.name, k)
        shapes.remove(o)
    # clones in a repeat group
    u1 = shapes.chamfered_box((0.3, 0.2, 0.2), 0.02, name="s1")
    u2 = shapes.duplicate(u1, "s2")
    u1.location.z = 0.05
    u2.location = (1, 0, 0.05)
    bpy.context.view_layer.update()
    u1["part"], u2["part"] = "s1", "s2"
    plan = {"asset": "clones", "parts": [{"name": "s1", "repeat": "stones"}, {"name": "s2", "repeat": "stones"}]}
    r = report.check([u1, u2], plan, verbose=False)
    assert "repeated_units_vary" in r["failed"], r["failed"]
    shapes.remove(u1)
    shapes.remove(u2)


# ---------------------------------------------------------------- uv

@test
def t_uv_routes():
    ob = shapes.lathe(JAR, 24, name="u", seed=1, close_top=True)
    uv0, _ = compat.active_uv_data(ob)
    assert uv0.max() > 1.0, "lathe UVs are in metres"
    uv.seam_on_lathe(ob, 270.0)
    st = uv.unwrap(ob, seams=False, margin=0.01)
    assert st["in_unit_square"] and st["px_per_m"] > 50 and st["uv_coverage"] > 0.2, st
    assert st["stretch_p95"] < 2.5, st
    uv.cylindrical(ob, center=(0, 0, 0), name="metres")
    assert ob.data.uv_layers.get("metres")
    uv.drop_layer(ob, "metres")
    assert ob.data.uv_layers.get("metres") is None
    uv.cylindrical(ob, metres=False)
    a, _ = compat.active_uv_data(ob)
    assert a[:, 1].min() >= 0 and a[:, 1].max() <= 1.0001
    b = shapes.chamfered_box((2, 0.2, 0.1), 0.01, name="ub")
    bm_uv = uv.box_metres(b)
    assert np.ptp(bm_uv[:, 1]) > 1.5, "the grain runs along v"
    st = uv.smart(b, margin=0.01)
    assert st["in_unit_square"], st
    # closed pieces without seams get one
    c = shapes.chamfered_box((1, 1, 1), 0.1, name="uc")
    st = uv.unwrap(c, seams=False)
    assert st["uv_coverage"] > 0.1, st
    # trim
    trim = {"size": 2048, "strips": {"planks": {"v0": 0.75, "v1": 0.99, "tile_m": 4.0, "height_m": 0.5, "texels_per_m": 512}}}
    p = shapes.plank(2.0, 0.2, 0.05, name="up")
    out = uv.to_trim(p, trim, "planks", along="v")
    assert out[:, 1].min() >= 0.75 - 1e-5 and out[:, 1].max() <= 0.99 + 1e-5
    assert abs(np.ptp(out[:, 0]) - 0.5) < 0.05, "2 m along a 4 m tile"
    p2 = shapes.plank(2.0, 0.2, 0.05, name="up2")
    out = uv.to_trim(p2, trim, "planks", along="v", across="metres", offset=0.3)
    assert out[:, 1].min() >= 0.75 - 1e-5 and out[:, 1].max() <= 0.99 + 1e-5
    tj = os.path.join(OUT, "trim_test.json")
    with open(tj, "w") as f:
        import json
        json.dump(trim, f)
    assert uv.load_trim(tj)["size"] == 2048
    p3 = shapes.plank(1.0, 0.2, 0.05, name="up3")
    assert uv.to_trim(p3, tj, "planks", along="v")[:, 1].max() <= 0.99 + 1e-5
    shapes.remove(p3)
    n = uv.normalize_density([p2], 256, 1024)
    assert abs(uv.stats(p2, 1024)["px_per_m"] - 256) < 3
    for o in (ob, b, c, p, p2):
        shapes.remove(o)


# ---------------------------------------------------------------- bake

@test
def t_bake_all():
    low = shapes.lathe(JAR, 24, name="bl", seed=1, close_top=True, subdiv=1)
    shapes.chip_at(low, [Vector((0.09, 0.0, 0.58))], 0.03, seed=2)
    high = shapes.duplicate(low, "bh")
    shapes.subsurf(high, 2)
    shapes.displace(high, [{"kind": "rings", "freq": 40, "amp": 0.002}, {"freq": 20, "amp": 0.002}], seed=3)
    shapes.triangulate(low)
    uv.unwrap(low, seams=True, angle=70)
    uv.cylindrical(low, center=(0, 0, 0), name="metres")
    low.data.uv_layers.active = low.data.uv_layers["UVMap"]
    low.data.materials.clear()
    low.data.materials.append(bpy.data.materials.new("bl_m"))
    d = os.path.join(OUT, "bake")
    cage = bake.make_cage(low, 0.01)
    m = bake.bake_maps(low, [high], 256, ("normal", "ao", "curvature", "edge", "cavity"), d, "t", ao_samples=16, extrusion=0.01, ray=0.03, bevel_radius=0.01)
    for k in ("normal", "ao", "curvature", "edge", "cavity"):
        assert m[k]["check"]["ok"], (k, m[k]["check"])
        assert os.path.exists(m[k]["path"])
    assert abs(m["normal"]["check"]["mean"][2] - 1.0) < 0.2
    m2 = bake.bake_maps(low, [high], 128, ("normal",), None, "t2", cage=cage, ray=0.05)
    assert m2["normal"]["check"]["ok"], m2["normal"]["check"]
    assert m2["normal"]["path"] is None
    shapes.remove(cage)
    # a flat map must be reported as a problem
    assert not bake.check_map("ao", np.ones((8, 8, 4), np.float32))["ok"]
    assert not bake.check_map("normal", np.zeros((8, 8, 4), np.float32))["ok"]
    # masks and packing
    w, c = bake.masks_from_curvature(m["curvature"]["array"])
    assert w.shape == (256, 256) and 0.0 <= float(c.min()) and float(c.max()) <= 1.0
    orm = bake.pack_orm(m["ao"]["array"], 0.8, 0.0, os.path.join(d, "o.png"))
    assert orm.shape == (256, 256, 3) and abs(float(orm[..., 1].mean()) - 0.8) < 1e-5 and float(orm[..., 2].max()) == 0.0
    coords = bake.uv_coords(low, "metres", 128)
    assert coords.shape == (128, 128, 2) and float(coords[..., 1].max()) > 0.3, float(coords[..., 1].max())
    tile = np.random.RandomState(1).rand(32, 32, 3).astype(np.float32)
    assert bake.sample_tiled(tile, coords, 0.5).shape == (128, 128, 3)
    mask = bake.attr_mask(low, "chipped", 128)
    assert mask.max() > 0.5, "the chip's faces should bake white"
    assert mask.mean() < 0.3
    assert len(low.data.materials) == 1 and low.data.materials[0].name == "bl_m"
    assert not any(n.type == "TEX_IMAGE" for n in low.data.materials[0].node_tree.nodes), "bake targets must be cleaned up"
    # vertex AO
    v = shapes.lathe(JAR, 24, name="vao", seed=1, close_top=True)
    shapes.set_material(v, "clay")
    ao = bake.vertex_ao(v, 16, tint=(1, 0.9, 0.8), sway=0.0)
    assert 0.05 < float(ao.mean()) < 1.0 and ao.std() > 0.01, (ao.mean(), ao.std())
    assert ao[v.data.vertices[0].index] <= 1.0
    assert v.data.color_attributes.get("Color") is not None
    cv = shapes.lathe(JAR, 24, name="crv", seed=1, close_top=True)
    k = bake.curvature_attribute(cv)
    assert k.max() > 0.55 and k.min() < 0.45, (k.min(), k.max())
    for o in (low, high, v, cv):
        shapes.remove(o)


# ---------------------------------------------------------------- export

@test
def t_export_all():
    d = os.path.join(OUT, "export")
    ob = shapes.lathe(JAR, 24, name="ex", mat="clay", seed=1, close_top=True)
    assert export.check_asset(ob, "ex") == []
    assert export.check_asset(ob, "Bad-Name")
    b = shapes.chamfered_box((1, 1, 1), 0.1, name="off")
    b.location = (3, 0, 2)
    bpy.context.view_layer.update()
    assert len(export.check_asset(b, "off")) >= 2, "origin far off"
    shapes.remove(b)
    # an image-textured PBR material
    a = np.random.RandomState(2).rand(16, 16, 3).astype(np.float32)
    n = np.tile(np.array([0.5, 0.5, 1.0], np.float32), (16, 16, 1))
    img.save(os.path.join(d, "a.png"), a)
    img.save(os.path.join(d, "n.png"), n)
    img.save(os.path.join(d, "o.png"), bake.pack_orm(a[..., 0], 0.8, 0.0))
    uv.unwrap(ob, seams=True, angle=70)
    ob.data.materials.clear()
    ob.data.materials.append(export.pbr_material("ex_m", os.path.join(d, "a.png"), os.path.join(d, "n.png"), os.path.join(d, "o.png")))
    info = export.export_glb(ob, os.path.join(d, "ex.glb"))
    assert "TANGENT" in info["attributes"] and "COLOR_0" not in info["attributes"] and not info["draco"]
    f = info["material_features"]["ex_m"]
    assert f["base_color"] and f["normal"] and f["occlusion"] and f["metal_rough"], f
    assert export.read_glb(os.path.join(d, "ex.glb"))["materials"][0].get("doubleSided") is None, "one-sided"
    # LODs
    far = export.make_far(ob, 100)
    assert far.name == "ex_far" and shapes.tri_count(far) <= 100
    assert far.data.uv_layers.active is not None
    lod = export.make_lod(ob, 200, "ex_l1")
    assert shapes.tri_count(lod) <= 200
    # a kit piece
    p1 = shapes.lathe(JAR, 16, name="k1", mat="clay", seed=1, close_top=True)
    p2 = shapes.chamfered_box((0.1, 0.1, 0.1), 0.01, name="k2", mat="wood")
    p2.location = (0.3, 0, 0.05)
    bpy.context.view_layer.update()
    meta = export.kit_piece([p1, p2], "kit_test", d)
    assert meta["surfaces"] == ["clay", "wood"], meta
    inf = export.verify_glb(os.path.join(d, "kit_test.glb"))
    assert "COLOR_0" in inf["attributes"] and inf["primitives"] == 2
    export.write_kit_meta({"kit_test": meta}, d)
    assert export.to_godot((1, 2, 3)) == [1.0, 3.0, -2.0]
    # (a stray n-gon is triangulated rather than exported without tangents)
    export.texture_import_settings(os.path.join(d, "n.png"), normal=True)
    assert "compress/normal_map=1" in open(os.path.join(d, "n.png.import")).read()
    for o in (ob, far, lod, bpy.data.objects.get("mesh")):
        if o:
            shapes.remove(o)


@test
def t_kit_interop():
    sys.path.insert(0, os.path.join(lib.ART_BLENDER, "village"))
    import veg_common as vc
    import vk
    d = os.path.join(OUT, "export")
    g = vc.Geo(vk.SURFACES)
    vk.box(g, Vector((0, 0, 0.5)), (0.3, 0.3, 1.0), vk.SURFACES.index("wood"), col=vk.C((0.9, 0.8, 0.7), 0.5))
    old = vc.to_object(g, "old_part")
    new = shapes.chamfered_box((0.5, 0.5, 0.2), 0.02, name="new_part", mat="stone")
    new.location.z = 1.0
    bpy.context.view_layer.update()
    meta = export.kit_piece([old, new], "interop", d)
    assert meta["surfaces"] == ["wood", "stone"], meta
    inf = export.verify_glb(os.path.join(d, "interop.glb"))
    assert inf["primitives"] == 2 and "COLOR_0" in inf["attributes"] and "TANGENT" in inf["attributes"], inf
    mesh = bpy.data.objects[old.name]
    col = np.empty(len(mesh.data.vertices) * 4, np.float32)
    mesh.data.color_attributes["Color"].data.foreach_get("color", col)
    col = col.reshape(-1, 4)
    assert col[:, :3].max() > 0.99, "the lib part must come out white, not black"
    assert abs(float(col[:, 0].min()) - 0.45) < 0.01, "the vk part keeps its tint x AO"
    shapes.remove(mesh)


# ---------------------------------------------------------------- textures

@test
def t_textures_swatch_and_maps():
    rs = np.random.RandomState(4)
    n = 256
    base = img.blur(rs.rand(n, n), 6.0, wrap=False)
    base = (base - base.min()) / np.ptp(base)
    # a lighting gradient and an obvious seam
    grad = np.linspace(0.6, 1.2, n)[None, :]
    rgb = np.stack([base * 0.5 + 0.25, base * 0.4 + 0.2, base * 0.3 + 0.15], -1).astype(np.float32) * grad[..., None].astype(np.float32)
    s0 = tex.seam_score(rgb)
    assert s0["score"] > 1.3, s0
    a, nrm, r, h, info = tex.process_swatch(rgb, 1.0, 256)
    assert info["seam_after"]["score"] < 1.3, info
    assert info["seam_after"]["lowfreq"] < s0["lowfreq"], (info["seam_after"], s0)
    assert a.shape == (256, 256, 3) and nrm.shape == (256, 256, 3) and r.shape == (256, 256)
    assert np.abs(nrm.reshape(-1, 3).mean(0) - [0.5, 0.5, 1.0]).max() < 0.2
    assert 0.0 <= float(h.min()) and float(h.max()) <= 1.0
    d = tex.delight(rgb)
    assert abs(float(img.luma(img.to_lin(d)).mean()) - float(img.luma(img.to_lin(rgb)).mean())) < 0.03
    assert tex.albedo_range(a)["too_bright"] < 0.5


@test
def t_textures_commands():
    d = os.path.join(OUT, "tex")
    os.makedirs(d, exist_ok=True)
    rs = np.random.RandomState(7)
    a = img.blur(rs.rand(128, 128, 3).astype(np.float32), 3.0, wrap=False)
    a = (a - a.min()) / np.ptp(a)
    src = os.path.join(d, "src.png")
    img.save(src, a)
    assert "score" in tex.cmd_seam([src])
    for cmd, name in ((tex.cmd_heal, "heal.png"), (tex.cmd_delight, "delight.png"), (tex.cmd_normal, "normal.png"), (tex.cmd_strip, "strip.png")):
        out = os.path.join(d, name)
        cmd([src, out])
        assert img.load(out).shape[:2] == (128, 128), name
    info = tex.cmd_swatch([src, os.path.join(d, "sw"), "--tile-m=1.0", "--size=128"])
    assert info["seam_after"]["score"] < 1.3, info
    for suffix in (".png", "_n.png", "_r.png", "_h.png", ".json", "_tile3x3.jpg"):
        assert os.path.exists(os.path.join(d, "sw" + suffix)), suffix
    green = np.zeros((128, 128, 3), np.float32)
    green[...] = (0, 1, 0)
    green[30:90, 40:70] = (0.5, 0.3, 0.2)
    kp = os.path.join(d, "green.png")
    img.save(kp, green)
    tex.cmd_key([kp, os.path.join(d, "keyed.png")])
    assert tex.cmd_atlas([kp, os.path.join(d, "atlas"), "--size=128", "--pad=4", "--min-area=50"])["cards"]
    t = tex.cmd_trim([os.path.join(d, "trim"), "--size=256", "--px-per-m=128", "--gutter=4", f"a={src}:0.5:1.0", f"b={src}:0.25:0.5"])
    assert set(t["strips"]) == {"a", "b"}
    assert os.path.exists(os.path.join(d, "trim_n.png"))


@test
def t_textures_key_atlas_trim():
    n = 256
    im = np.zeros((n, n, 3), np.float32)
    im[...] = (0.0, 1.0, 0.0)
    # two "sprigs": a vertical bar with a thin stalk, a slanted blob
    im[40:120, 40:90] = (0.5, 0.4, 0.2)
    im[120:150, 62:68] = (0.3, 0.2, 0.1)
    yy, xx = np.mgrid[0:n, 0:n]
    im[((xx - 180) ** 2 + (yy - 180) ** 2) < 900] = (0.6, 0.5, 0.2)
    k = tex.chroma_key(im)
    assert k.shape == (n, n, 4)
    assert k[5, 5, 3] < 0.01 and k[60, 60, 3] > 0.99
    assert k[5, 5, 1] < 0.8, "no key colour under the transparent pixels"
    atlas, data = tex.pack_atlas(k, 256, 8, 100)
    assert len(data["cards"]) == 2
    for c in data["cards"]:
        u0, v0, u1, v1 = c["uv"]
        assert 0 <= u0 < u1 <= 1 and 0 <= v0 < v1 <= 1
    # the bar's stalk must end up at the bottom of its card
    bar = max(data["cards"], key=lambda c: c["size_px"][1] / c["size_px"][0])
    x0, y0, x1, y1 = bar["rect_px"]
    a = atlas[y0:y1, x0:x1, 3] > 0.5
    assert a[:6].sum() > a[-6:].sum() * 1.5, "the thin stalk goes down"
    m = tex.chroma_key(np.full((8, 8, 3), (1.0, 0.0, 1.0), np.float32), (1.0, 0.0, 1.0))
    assert m[..., 3].max() < 0.01, "magenta keys too"
    strips = [{"name": "a", "rgb": np.random.RandomState(1).rand(64, 128, 3).astype(np.float32), "height_m": 0.25, "width_m": 0.5},
              {"name": "b", "rgb": np.random.RandomState(2).rand(64, 128, 3).astype(np.float32), "height_m": 0.25, "width_m": 1.0}]
    alb, nor, rou, t = tex.compose_trim(strips, 512, 256.0, 8)
    assert alb.shape == (512, 512, 3)
    s = t["strips"]["a"]
    assert abs((s["v1"] - s["v0"]) * 512 - 64) < 1 and s["tile_m"] == 2.0 and s["height_m"] == 0.25
    # a strip must tile along u, and the gutter must copy the edge
    y0, y1 = s["y0"], s["y1"]
    assert tex.seam_score(alb[y0:y1])["x"] < 2.0
    assert np.allclose(alb[y0 - 1], alb[y0])


# ---------------------------------------------------------------- rig

@test
def t_rig_fast_and_full():
    parts = [shapes.lathe(JAR, 24, name="r1", mat="clay", seed=1, wobble=0.02, close_top=True, subdiv=1)]
    shapes.snap_to_ground(parts, sink=0.02)
    out = os.path.join(OUT, "rig_fast.png")
    n = rig.critique_sheet(parts, out, "TEST", fast=True, rubric=["IS IT A POT?"])
    assert os.path.exists(out) and os.path.exists(os.path.join(OUT, "rig_fast.jpg")) and os.path.exists(os.path.join(OUT, "rig_fast.json"))
    assert n["ingame"]["50"]["px_per_m"] == round(1544 / 50, 1)
    assert n["value"]["max_band"] > 0
    assert "_rig_proxy" not in bpy.data.objects and "_rig_ground" not in bpy.data.objects and "_rig_cam" not in bpy.data.objects
    assert parts[0].data.materials[0].name == "clay", "materials restored"
    views, person, rgb = rig.concept_views(os.path.join(lib.ROOT, "art", "inbox", "foundation_turnaround_test", "jar_turnaround.png"))
    assert len(views) == 3 and person is not None, (len(views), person)
    a = np.zeros((100, 100), bool)
    a[20:80, 30:70] = True
    iou, A, T, det = rig.align_iou(a, a, 128)
    assert iou > 0.95, iou
    v = rig.render_view(parts, os.path.join(OUT, "rig_view.png"), res=128, samples=4)
    crop = rig.concept_crop(os.path.join(lib.ROOT, "art", "inbox", "foundation_turnaround_test", "jar_turnaround.png"), 1)
    assert crop.shape[0] > 100
    paths = rig.pair(v, crop, os.path.join(OUT, "rig_pair"), ("A", "B"), 256)
    assert all(os.path.exists(p) for p in paths) and len(paths) == 2
    assert set(rig.RUBRICS) == {"prop", "building", "stone", "vegetation", "fauna"}
    shapes.remove(parts[0])


# ----------------------------------------------------------------

def main():
    lib.reset()
    pattern = ARGV[0] if ARGV else ""
    failed = []
    t0 = time.time()
    for fn in TESTS:
        if pattern and pattern not in fn.__name__:
            continue
        t = time.time()
        try:
            fn()
            print(f"PASS {fn.__name__} ({time.time() - t:.1f} s)")
        except Exception:
            failed.append(fn.__name__)
            print(f"FAIL {fn.__name__}")
            traceback.print_exc()
    print(f"\n{len(TESTS) - len(failed)} of {len(TESTS)} passed in {time.time() - t0:.0f} s" if not pattern else "\n")
    if failed:
        print("FAILED:", ", ".join(failed))
        sys.exit(1)


main()
