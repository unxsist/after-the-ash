"""The second half of rocks_premium.py: high poly to game mesh, for any chiseled stone. Bakes, weathering masks, the report, the sheet, the export.

    build_stone(name, field, tone, lo, hi, voxel, tris, extrusion, ray, ...) -> (low, high, numbers)

Masks are computed per vertex on the high poly (numpy, seconds) and baked through Emission:
  curvature  fine (one or two voxels' reach) and wide (a few centimetres) mixed: chamfers and chips light up, joints go dark
  rain       rocks_chisel.rain_flow: water gathers on what faces up and runs down from edges
  stain      ochre: bleeds out of the joints, follows the rain, big blotches, more on blocks of a low tone
  tone       per block or bed value drift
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
from mathutils import Matrix  # noqa: E402

import lib  # noqa: E402
from lib import bake, compat, export, img, report, rig, sdf, shapes, uv  # noqa: E402

import rocks_chisel as rc  # noqa: E402
import site_common as sc  # noqa: E402
import veg_common as vc  # noqa: E402


def set_attr(ob, name, rgb):
    me = ob.data
    if name in me.color_attributes:
        me.color_attributes.remove(me.color_attributes[name])
    a = me.color_attributes.new(name, "FLOAT_COLOR", "POINT")
    rgba = np.concatenate([np.asarray(rgb, np.float32), np.ones((len(rgb), 1), np.float32)], 1)
    a.data.foreach_set("color", rgba.ravel())


def bake_attr(low, high, attr, size, extrusion, ray):
    em = bake.emit_attribute_material(attr)
    a = bake.bake_one(low, [high], "EMIT", size, 1, extrusion, ray, 16, high_materials=em)
    bpy.data.materials.remove(em)
    return a


def smoothstep_(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def weathering(high, tone=None, up=(0, 0, 1), seed=0, decay_m=2.4, source_noise=1.3, extra_masks=None, stain_reach_m=0.32, moss_sites=None):
    """Per-vertex masks on the high poly, stored as colour attributes for the bakes: wm_a = (curvature, wide curvature, rain), wm_c = ledge (faces up, with somewhere to sit), wm_e = extra_masks(verts)."""
    co, nor, ed = rc.mesh_arrays(high)
    fine = rc.curvature(co, nor, ed, gain=4.0, smooth=1)
    wide = rc.curvature(co, nor, ed, gain=9.0, smooth=8)
    nz = sc.Noise(seed + 77)
    rain = rc.spread(rc.rain_flow(co, nor, ed, nz, up=up, source_noise=source_noise, decay_m=decay_m, seed=seed), ed, passes=2)
    set_attr(high, "wm_a", np.stack([fine, wide, rain], 1))
    # ochre: iron bleeds out of the joints and down the faces, in big blotches with a vertical grain (the concepts' warm mottling), more on blocks of a low tone
    joints = np.clip((0.5 - wide) * 7.0, 0.0, 1.0)
    halo = np.clip(rc.spread(joints, ed, passes=int(stain_reach_m / max(float(np.median(np.linalg.norm(co[ed[:2000, 0]] - co[ed[:2000, 1]], axis=1))), 1e-3))) * 3.2, 0.0, 1.0)
    ns = sc.Noise(seed + 211)
    blotch = smoothstep_(-0.22, 0.22, ns.fbm(co * np.array((0.8, 0.8, 0.3), np.float32) + 9.0, 3) + 0.25 * ns.fbm(co * 3.1 + 2.0, 2))
    per_block = np.clip((0.62 - tone(co)) * 1.8, 0.0, 1.0) if tone is not None else 0.0
    stain = np.clip((0.5 * halo + 0.35 * rain + 0.7 * per_block) * (0.15 + 0.85 * blotch) + 0.18 * blotch, 0.0, 1.0)
    set_attr(high, "wm_d", np.stack([stain, stain, stain], 1))
    facing = nor @ rc.unit(up)
    ledge = rc.smoothstep(0.55, 0.85, facing) * (1.0 - rc.smoothstep(0.55, 0.72, wide))
    upm = rc.smoothstep(0.42, 0.7, facing)
    # where moss could sit: big blotches, a little more in hollows
    nm = sc.Noise(seed + 131)
    site = 0.5 + 0.9 * nm.fbm(co * 0.5 + 3.0, 3) + 0.35 * (0.5 - wide)
    if moss_sites is not None:
        site = moss_sites(co)
    set_attr(high, "wm_c", np.stack([ledge, upm, np.clip(site, 0, 1)], 1))
    if extra_masks is not None:
        c, g = extra_masks(co)
        set_attr(high, "wm_e", np.stack([c, g, g], 1))
    if tone is not None:
        t = tone(co)
        set_attr(high, "wm_b", np.stack([t, t, t], 1))
    print(f"weathering: {len(co)} verts, curvature {fine.mean():.3f}, rain mean {rain.mean():.3f} max {rain.max():.3f}")


def drop_small_islands(ob, keep_min=400):
    """Removes loose pieces under keep_min vertices: slivers in joints and cavities the game mesh has no use for. Numpy union-find over the edges."""
    me = ob.data
    n = len(me.vertices)
    ed = np.empty(len(me.edges) * 2, np.int32)
    me.edges.foreach_get("vertices", ed)
    ed = ed.reshape(-1, 2)
    lab = np.arange(n, dtype=np.int64)
    # pointer-jumping label propagation
    while True:
        a, b = lab[ed[:, 0]], lab[ed[:, 1]]
        m = np.minimum(a, b)
        new = lab.copy()
        np.minimum.at(new, ed[:, 0], m)
        np.minimum.at(new, ed[:, 1], m)
        new = new[new]
        if (new == lab).all():
            break
        lab = new
    ids, inv, counts = np.unique(lab, return_inverse=True, return_counts=True)
    keep = counts[inv] >= keep_min
    print(f"islands: {len(ids)} pieces, keeping {int((counts >= keep_min).sum())}")
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.verts.ensure_lookup_table()
    dead = [v for v, k in zip(bm.verts, keep.tolist()) if not k]
    bmesh.ops.delete(bm, geom=dead, context="VERTS")
    bm.to_mesh(me)
    bm.free()


def delete_buried(low, keep_below):
    """Saves triangles: faces well below the ground that face down are gone. Opens the mesh there: nobody can see it."""
    bm = bmesh.new()
    bm.from_mesh(low.data)
    bm.normal_update()
    dead = [fc for fc in bm.faces if fc.calc_center_median().z < keep_below and fc.normal.z < -0.5]
    bmesh.ops.delete(bm, geom=dead, context="FACES")
    bm.to_mesh(low.data)
    bm.free()


def build_stone(name, field, tone, lo, hi, voxel, tris, extrusion, ray, bake_size=1024, out=None, keep_below=None, seed=0, ao_samples=96, uv_angle=60.0, up=(0, 0, 1), ground_ao=True, form=None, form_voxel=0.03, extra_masks=None, keep_min=40, moss_sites=None, decay_m=2.4):
    """Meshes the field, makes the game mesh, bakes. Returns (low, high, maps): maps has the numpy bakes (top row first): normal, ao, curv (fine), wide, rain, ledge, and tone / crack / glyph when asked for.
    form: the field without its small layers: the game mesh is decimated from it, so triangles go to the planes and the silhouette, not to carved glyphs or chips (those come from the bake)."""
    high = sdf.mesh(field, lo, hi, voxel, name=name + "_high", part=name + "_high")
    if not high.data.materials:
        high.data.materials.append(bpy.data.materials.new("bake_high"))
    print(f"{name}: high poly {shapes.tri_count(high)} tris")
    weathering(high, tone, up=up, seed=seed, extra_masks=extra_masks, moss_sites=moss_sites, decay_m=decay_m)
    if form is not None:
        mid = sdf.mesh(form, lo, hi, form_voxel, name=name + "_form", part=name + "_form")
        drop_small_islands(mid, keep_min=keep_min)
        low = sdf.low_from_high(mid, tris, "mesh")
        shapes.remove(mid)
    else:
        low = sdf.low_from_high(high, tris, "mesh")
    if keep_below is not None:
        delete_buried(low, keep_below)
    shapes.triangulate(low)
    low.data.materials.clear()
    low.data.materials.append(bpy.data.materials.new("rock"))
    # planar faces in, big islands out; the old route through a smoothed copy stretched them (p95 3)
    uv.smart(low, uv_angle, 0.005)
    st = uv.stats(low, bake_size)
    if st["uv_coverage"] < 0.3:
        # stone send-back: the crag's pack used 9% of its map (5.5 px/m at 2048), so its bakes were mush. Pack again, by convex outline.
        from lib import compat
        compat.select_only(low)
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        compat.uv_select_all(low)
        bpy.ops.uv.pack_islands(rotate=True, margin=0.003, shape_method="CONVEX")
        bpy.ops.object.mode_set(mode="OBJECT")
        st2 = uv.stats(low, bake_size)
        print(f"{name}: uv packed again, coverage {st['uv_coverage']} -> {st2['uv_coverage']}")
        st = st2
    print(f"{name}: low {shapes.tri_count(low)} tris, uv {st}")
    os.makedirs(out, exist_ok=True)
    maps = bake.bake_maps(low, [high], bake_size, ("normal", "ao"), out, name, ao_samples=ao_samples, extrusion=extrusion, ray=ray, ground_ao=ground_ao)
    a = bake_attr(low, high, "wm_a", bake_size, extrusion, ray)
    res = {"normal": maps["normal"]["array"], "ao": maps["ao"]["array"][..., 0], "curv": a[..., 0], "wide": a[..., 1], "rain": a[..., 2], "uv": st, "checks": {k: v["check"] for k, v in maps.items()}}
    c = bake_attr(low, high, "wm_c", bake_size, extrusion, ray)
    res["ledge"], res["up"], res["moss"] = c[..., 0], c[..., 1], c[..., 2]
    res["stain"] = bake_attr(low, high, "wm_d", bake_size, extrusion, ray)[..., 0]
    if tone is not None:
        res["tone"] = bake_attr(low, high, "wm_b", bake_size, extrusion, ray)[..., 0]
    if extra_masks is not None:
        e = bake_attr(low, high, "wm_e", bake_size, extrusion, ray)
        res["crack"], res["glyph"] = e[..., 0], e[..., 1]
    return low, high, res


def above_ground(ob):
    """A copy cut at the ground, for the sheet: the concept shows what's above it, and the buried part isn't part of the shape. Same materials."""
    c = shapes.duplicate(ob, ob.name + "_seen")
    shapes.planar_slice(c, [((0, 0, 0.0), (0, 0, -1))], fill=False) if False else None
    import bmesh as bm_
    bm = bm_.new()
    bm.from_mesh(c.data)
    bm_.ops.bisect_plane(bm, geom=bm.verts[:] + bm.edges[:] + bm.faces[:], plane_co=(0, 0, 0), plane_no=(0, 0, 1), clear_inner=True)
    bm.to_mesh(c.data)
    bm.free()
    c.data.update()
    return c


def curv_mix(maps):
    """Fine and wide curvature in one number: 0.5 flat."""
    return np.clip(0.5 + (maps["curv"] - 0.5) * 0.45 + (maps["wide"] - 0.5) * 0.7, 0.0, 1.0)


def rock_colours(low, field, ao_steps=(0.08, 0.2, 0.45, 0.9, 1.6)):
    """The rock convention (art/blender/README.md): B = AO, A = convexity. For LODs and anything that doesn't read the mask map."""
    v = sc.vert_array(low)
    n = sc.vert_normals(low)
    ao = sc.sdf_ao(field, v, n, steps=ao_steps, strength=1.15)
    ao *= np.clip(0.55 + v[:, 2] / 0.7, 0.0, 1.0) ** 0.6
    e = 0.12
    lap = np.zeros(len(v), np.float32)
    for k in range(3):
        o = np.zeros(3, np.float32)
        o[k] = e
        lap += field(v + o) + field(v - o)
    conv = np.clip(0.5 + lap / 6.0 / e * 3.0, 0.0, 1.0)
    zero = np.zeros_like(ao)
    col = sc.set_point_colors(low, "Color", np.stack([zero, zero, np.clip(ao, 0.15, 1.0), conv], 1))
    low.data.color_attributes.active_color = col
    low.data.color_attributes.render_color_index = low.data.color_attributes.active_color_index


def rock_mask(maps, alpha_moss=False):
    """R = AO, G = curvature (0.5 flat, fine and wide mixed), B = ochre stain (joints, rain, per block), A = tone."""
    curv = curv_mix(maps)
    tone = maps.get("tone", np.full_like(curv, 0.5))
    # alpha: tone on the steep faces, moss sites on what faces up (the shader only asks for each where it applies)
    alpha = maps["moss"] if alpha_moss else tone * (1.0 - maps["up"]) + maps["moss"] * maps["up"]
    return np.stack([np.clip(maps["ao"], 0, 1), curv, np.clip(maps["stain"], 0, 1), alpha], -1)


def full_stage(rid, spec, args, out, ship):
    import rocks_premium as rp
    lib.reset()
    d = os.path.join(out, rid)
    f, tone, lo, hi = spec["field"]()
    voxel = float(args.get("voxel", spec["voxel"]))
    rp.VOX[0] = voxel
    bake_size = int(args.get("bake", spec.get("bake", 1024)))
    low, high, maps = build_stone(rid, f, tone, lo, hi, voxel, spec["tris"], spec["extrusion"], spec["ray"], bake_size, d, keep_below=spec.get("keep_below"), seed=spec.get("seed", 1), form=getattr(f, "form", None), ground_ao=False, form_voxel=spec.get("form_voxel", 0.03), moss_sites=getattr(f, "moss_sites", None))
    rock_colours(low, f)
    mask = rock_mask(maps, alpha_moss=spec.get("alpha_moss", False))
    n_path = os.path.join(d, rid + "_n.png")
    m_path = os.path.join(d, rid + "_m.png")
    img.save(n_path, maps["normal"][..., :3])
    img.save(m_path, mask)
    chk = bake.check_map("normal", maps["normal"])
    print(f"{rid}: normal check {chk}; uv {maps['uv']}")
    # a preview material for the rig: the normal map on a plain stone colour
    high.hide_render = True
    high.hide_viewport = True
    low["part"] = "rock"
    plan = dict(spec["plan"])
    rep = report.check({"rock": low}, plan, out=os.path.join(d, rid + "_report.json"))
    export.check_asset(low, "mesh")
    glb = os.path.join(d, rid + ".glb")
    low.data.materials.clear()
    low.data.materials.append(vc.make_material("rock"))
    # the concept's front is Blender's +Y for the rig's sheets; Scatter's "downhill" kinds want their front on glTF's +Z, Blender's -Y: the mesh turns for the export only
    if spec.get("turn"):
        low.data.transform(Matrix.Rotation(math.pi, 4, "Z"))
        low.data.update()
    export.export_glb(low, glb, vertex_color="ACTIVE", images="NONE")
    # decision 8: the far mesh: same UVs and vertex colours, same material, a fraction of the triangles (Scatter: `far_scene` in the catalog, `far` and `reach` in ECO)
    far_glb = None
    if spec.get("far"):
        low.name = "mesh_near"
        src = low
        if spec.get("far_trim") is not None:
            # stone send-back: the far mesh spends its few triangles on what shows. Decimating the whole buried body as well
            # left the outcrop's far mesh 33 cm lower and 1.1 m shallower than the near one above the ground, a pop at the hand-over.
            src = shapes.duplicate(low, "mesh_trim")
            bm = bmesh.new()
            bm.from_mesh(src.data)
            dead = [fc for fc in bm.faces if max(v.co.z for v in fc.verts) < float(spec["far_trim"])]
            bmesh.ops.delete(bm, geom=dead, context="FACES")
            bm.to_mesh(src.data)
            bm.free()
        far = export.make_far(src, int(spec["far"]), "mesh")
        if src is not low:
            shapes.remove(src)

        def seen_bounds(ob):
            co = np.array([v.co[:] for v in ob.data.vertices], np.float32)
            co = co[co[:, 2] > 0.0]
            return np.round(co.min(axis=0), 2).tolist(), np.round(co.max(axis=0), 2).tolist()
        print(f"{rid}: above ground, near {seen_bounds(low)}, far {seen_bounds(far)}")
        far_glb = os.path.join(d, rid + "_far.glb")
        export.export_glb(far, far_glb, vertex_color="ACTIVE", images="NONE")
        print(f"{rid}: far mesh {shapes.tri_count(far)} tris")
        shapes.remove(far)
        low.name = "mesh"
    if spec.get("turn"):
        low.data.transform(Matrix.Rotation(math.pi, 4, "Z"))
        low.data.update()
    if ship:
        import shutil
        models = os.path.join(lib.MODELS, "rocks")
        shutil.copy(glb, os.path.join(models, rid + ".glb"))
        if far_glb:
            shutil.copy(far_glb, os.path.join(models, rid + "_far.glb"))
            with open(os.path.join(models, rid + "_far.tscn"), "w", newline="\n") as fh:
                fh.write(f'[gd_scene load_steps=3 format=3]\n\n[ext_resource type="PackedScene" path="res://assets/models/rocks/{rid}_far.glb" id="1"]\n[ext_resource type="Material" path="res://assets/models/rocks/materials/{rid}.tres" id="2"]\n\n'
                         f'[node name="{rid}_far" instance=ExtResource("1")]\n\n[node name="mesh" parent="." index="0"]\nsurface_material_override/0 = ExtResource("2")\n')
        shutil.copy(n_path, os.path.join(models, rid + "_n.png"))
        shutil.copy(m_path, os.path.join(models, rid + "_m.png"))
        if not os.path.exists(os.path.join(models, rid + "_m.png.import")):
            export.texture_import_settings(os.path.join(models, rid + "_m.png"), normal=False)
        print(f"{rid}: shipped to {models}")
    concept = spec.get("concept") if "concept" in spec and os.path.exists(os.path.join(lib.ROOT, spec["concept"])) else None
    if "nosheet" not in args:
        seen = above_ground(low)
        rig.critique_sheet([seen], os.path.join(d, rid + "_sheet.png"), rid.upper(), concept=os.path.join(lib.ROOT, concept) if concept else None, report=rep, rubric=rig.RUBRICS["stone"], fast="fast" in args)
    with open(os.path.join(d, rid + "_numbers.json"), "w") as fh:
        json.dump({"tris": shapes.tri_count(low), "uv": maps["uv"], "report_pass": rep["pass"], "failed": rep["failed"]}, fh, indent=1)
    print(f"{rid}: {shapes.tri_count(low)} tris, report {'PASS' if rep['pass'] else 'FAIL ' + str(rep['failed'])}")
    # what the catalog wants: measured above the ground (the buried part doesn't matter for spacing)
    v = sc.vert_array(low)
    above = v[v[:, 2] > 0.0]
    ext = above.max(axis=0) - above.min(axis=0)
    print(f"{rid}: above ground x {ext[0]:.2f} y {ext[1]:.2f} height {above[:, 2].max():.2f}, whole x {np.ptp(v[:, 0]):.2f} y {np.ptp(v[:, 1]):.2f}, catalog height_m {above[:, 2].max():.2f} radius_m {float(np.linalg.norm(above[:, :2], axis=1).max()):.2f}")
