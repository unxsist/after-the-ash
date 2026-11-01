"""Builds the villager crowd assets: one mesh per TribeDefs.VARIANTS entry plus its vertex animation
texture (VAT) holding every clip in TribeDefs.ANIMS.

blender -b --python art/blender/villagers/build_villagers.py -- [--only=woman,man] [--preview=clip:t[,clip:t]]
    [--preview-out=art/work/villagers/preview.png] [--no-export]

Outputs (game/assets/models/villagers/):
  villager_<variant>.glb      rest mesh; TEXCOORD_0 = atlas UV, TEXCOORD_1 = (VAT column, tint slot + 8 * load)
  villager_<variant>_vat.exr  half float, width = vertex count, rows [0, F) positions (Godot axes, A = visible),
                              rows [F, 2F) normals
  villagers.json              fps, per variant: vertex/triangle counts, frames, clip table (start, frames,
                              duration, ground speed at playback rate 1)
"""
import json
import math
import os
import sys

import bpy  # noqa: E402
sys.dont_write_bytecode = True
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import vanims  # noqa: E402
import vbake  # noqa: E402
import vbody  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(ROOT, "game", "assets", "models", "villagers")

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
args = {}
for a in argv:
    if a.startswith("--"):
        k, _, v = a[2:].partition("=")
        args[k] = v
VARIANTS = ["woman", "man", "elder_woman", "elder_man", "girl", "boy"]
only = args.get("only")
variants = only.split(",") if only else VARIANTS


def to_godot(v):
    """Blender (x, y, z) -> glTF / Godot (x, z, -y)."""
    return np.stack([v[..., 0], v[..., 2], -v[..., 1]], axis=-1)


def make_object(b, baked=None, frame=None):
    m = b.m
    co = np.array(m.co) if frame is None else baked.pos[frame]
    me = bpy.data.meshes.new("villager_" + b.variant)
    me.from_pydata([tuple(v) for v in co], [], [tuple(int(i) for i in f) for f in m.faces])
    me.validate(clean_customdata=False)
    mat = bpy.data.materials.get("villager") or bpy.data.materials.new("villager")
    me.materials.append(mat)
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    uv = me.uv_layers.new(name="UVMap")
    vat = me.uv_layers.new(name="VAT")
    vidx = np.array([lp.vertex_index for lp in me.loops])
    uvs = np.array(m.uv)[vidx]
    uv.data.foreach_set("uv", uvs.reshape(-1))
    slot = np.array(m.mat) + 8 * np.array(m.load)
    # glTF stores V flipped (v -> 1 - v); pre-flip so Godot reads the slot value as is
    vat_uv = np.stack([vidx.astype(float), 1.0 - slot[vidx].astype(float)], axis=1)
    vat.data.foreach_set("uv", vat_uv.reshape(-1))
    if baked is not None:
        nrm = baked.nrm[frame if frame is not None else 0]
    else:
        nrm = vbake.normals(co, vbake.triangles(m), vbake.weld_map(m))
    me.normals_split_custom_set_from_vertices([tuple(n) for n in nrm])
    col = me.color_attributes.new("Slot", "FLOAT_COLOR", "POINT")
    pal = {0: (0.45, 0.28, 0.18), 1: (0.06, 0.045, 0.04), 2: (0.33, 0.45, 0.22), 3: (0.85, 0.8, 0.68),
           4: (0.78, 0.55, 0.24), 5: (0.4, 0.28, 0.18), 6: (0.95, 0.6, 0.7)}
    cols = np.array([pal.get(s % 8, (1, 0, 1)) + (1.0,) for s in slot])
    if baked is not None and frame is not None:
        cols[baked.vis[frame] < 0.5] = (1, 0, 1, 0)
        show = 2 if b.variant in ("woman", "girl", "elder_woman") else 3
        loads = np.array(m.load)
        cols[(loads > 0) & (loads != show)] = (1, 0, 1, 0)
    col.data.foreach_set("color", cols.reshape(-1))
    me.update()
    ob = bpy.data.objects.new("villager_" + b.variant, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def export_glb(ob, path):
    for o in bpy.context.scene.objects:
        o.select_set(o == ob)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_normals=True, export_tangents=False, export_texcoords=True,
                              export_vertex_color="NONE", export_materials="PLACEHOLDER", export_image_format="NONE",
                              export_attributes=False, export_skins=False, export_animations=False)


def write_vat(baked, path):
    pos = to_godot(np.array(baked.pos))  # (F, N, 3)
    nrm = to_godot(np.array(baked.nrm))
    vis = np.array(baked.vis)[..., None]
    F, N, _ = pos.shape
    img = np.zeros((2 * F, N, 4), np.float32)
    img[:F, :, :3] = pos
    img[:F, :, 3:] = vis
    img[F:, :, :3] = nrm
    img[F:, :, 3:] = vis
    # Blender images start at the bottom row; Godot reads the file top-down: flip so row r = frame r
    flipped = img[::-1].copy()
    im = bpy.data.images.new("vat", width=N, height=2 * F, alpha=True, float_buffer=True)
    im.colorspace_settings.name = "Non-Color"
    im.pixels.foreach_set(flipped.reshape(-1))
    scene = bpy.context.scene
    s = scene.render.image_settings
    s.file_format = "OPEN_EXR"
    s.color_mode = "RGBA"
    s.color_depth = "16"
    s.exr_codec = "ZIP"
    im.filepath_raw = path
    im.file_format = "OPEN_EXR"
    im.save_render(path, scene=scene)
    bpy.data.images.remove(im)
    # read back to verify the round trip
    chk = bpy.data.images.load(path)
    px = np.array(chk.pixels[:]).reshape(2 * F, N, 4)[::-1]
    err = np.abs(px[:F, :, :3] - pos).max()
    bpy.data.images.remove(chk)
    return err


def preview(builds, specs, out):
    """Clay-ish lineup of the variants at clip:phase poses (Cycles, small)."""
    scene = bpy.context.scene
    x = 0.0
    for spec in specs:
        clip, _, ph = spec.partition(":")
        ph = float(ph or 0)
        for b, baked in builds:
            c = next(c for c in baked.clips if c["name"] == clip)
            f = c["start"] + int(ph * c["frames"]) % c["frames"]
            ob = make_object(b, baked, f)
            ob.location.x = x
            ob.rotation_euler.z = math.radians(float(args.get("preview-yaw", "0")))
            x += 0.9
        x += 0.6
    mat = bpy.data.materials["villager"]
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    attr = nt.nodes.new("ShaderNodeAttribute")
    attr.attribute_name = "Slot"
    nt.links.new(attr.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(attr.outputs["Alpha"], bsdf.inputs["Alpha"])
    bsdf.inputs["Roughness"].default_value = 0.8
    bpy.ops.mesh.primitive_plane_add(size=60)
    ground = bpy.context.object
    gm = bpy.data.materials.new("ground")
    gm.use_nodes = True
    gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.35, 0.33, 0.28, 1)
    ground.data.materials.append(gm)
    scene.world = bpy.data.worlds.new("w")
    scene.world.use_nodes = True
    scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.55, 0.65, 0.8, 1)
    scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.6
    bpy.ops.object.light_add(type="SUN", rotation=(math.radians(45), 0, math.radians(-30)))
    bpy.context.object.data.energy = 3.0
    cx = (x - 1.5) / 2
    aspect = int(args.get("preview-w", "1280")) / int(args.get("preview-h", "520"))
    half_w = max((x - 0.6) / 2 + 0.5, 1.4 * aspect)
    dist = half_w / math.tan(math.atan(18 / 50)) * 1.0
    bpy.ops.object.camera_add(location=(cx, -dist, 1.0 + dist * 0.12))
    cam = bpy.context.object
    from mathutils import Vector
    d = Vector((cx, 0, 0.8)) - cam.location
    cam.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 50
    scene.camera = cam
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 12
    scene.cycles.use_denoising = False
    scene.render.resolution_x = int(args.get("preview-w", "1280"))
    scene.render.resolution_y = int(args.get("preview-h", "520"))
    scene.render.filepath = out
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_depth = "8"
    bpy.ops.render.render(write_still=True)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    os.makedirs(OUT, exist_ok=True)
    meta_path = os.path.join(OUT, "villagers.json")
    meta = json.load(open(meta_path)) if os.path.exists(meta_path) else {"fps": vbake.FPS, "variants": {}}
    meta["fps"] = vbake.FPS
    meta["clips"] = vanims.CLIPS
    builds = []
    clips = args.get("clips")
    clips = clips.split(",") if clips else None
    for v in variants:
        b = vbody.build(v)
        baked = vbake.bake(b, clips=clips)
        builds.append((b, baked))
        n, t = len(b.m.co), b.m.tri_count()
        print(f"villager {v}: {n} vertices, {t} triangles, {len(baked.pos)} frames")
        if "preview" in args or "no-export" in args:
            continue
        ob = make_object(b)
        export_glb(ob, os.path.join(OUT, f"villager_{v}.glb"))
        bpy.data.objects.remove(ob)
        err = write_vat(baked, os.path.join(OUT, f"villager_{v}_vat.exr"))
        print(f"villager {v}: VAT round trip max error {err:.5f} m")
        height = float(np.array(b.m.co)[:, 2].max())
        meta["variants"][v] = dict(vertices=n, triangles=t, frames=len(baked.pos), height=round(height, 3),
                                   clips={c["name"]: dict(start=c["start"], frames=c["frames"],
                                                          duration=round(c["duration"], 4),
                                                          speed=round(c["speed"], 4)) for c in baked.clips})
    if "preview" in args:
        out = args.get("preview-out", os.path.join(ROOT, "art", "work", "villagers", "preview.png"))
        os.makedirs(os.path.dirname(out), exist_ok=True)
        preview(builds, args["preview"].split(","), out)
        return
    if "no-export" not in args:
        with open(meta_path, "w") as f:
            json.dump(meta, f, indent=1)


main()
