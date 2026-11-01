"""Quick Workbench render of SDF parts or a glb, from several angles, for shape checks.

blender -b --python art/blender/heroine/preview_parts.py -- OUT.png [--glb FILE] [--parts head,arm_r]
    [--views front,side,q34,back] [--focus head|body|hands|feet|staff] [--size 512] [--decimate 0.05]
"""
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
WORK = os.path.join(HERE, "..", "..", "work", "heroine")

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
out = argv[0]
opts = {}
i = 1
while i < len(argv):
    opts[argv[i].lstrip("-")] = argv[i + 1]
    i += 2

if "blend" in opts:
    bpy.ops.wm.open_mainfile(filepath=opts["blend"])
else:
    bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
for ob in list(scene.objects):
    if ob.type == "CAMERA":
        bpy.data.objects.remove(ob)

if "blend" in opts:
    if opts.get("pose"):
        rig = bpy.data.objects.get("rig")
        rig.animation_data.action = bpy.data.actions[opts["pose"]]
        scene.frame_set(int(opts.get("frame", "1")))
elif "glb" in opts:
    bpy.ops.import_scene.gltf(filepath=opts["glb"])
    if opts.get("pose"):
        for ob in scene.objects:
            if ob.type == "ARMATURE" and ob.animation_data:
                act = bpy.data.actions.get(opts["pose"])
                if act:
                    ob.animation_data.action = act
        scene.frame_set(int(opts.get("frame", "1")))
else:
    for name in opts.get("parts", "head").split(","):
        d = np.load(os.path.join(WORK, name + ".npz"))
        me = bpy.data.meshes.new(name)
        me.from_pydata(d["verts"].tolist(), [], d["faces"].tolist())
        ob = bpy.data.objects.new(name, me)
        scene.collection.objects.link(ob)
        dec = float(opts.get("decimate", "0"))
        if dec > 0:
            m = ob.modifiers.new("dec", "DECIMATE")
            m.ratio = dec
        for p in me.polygons:
            p.use_smooth = True
    if opts.get("eyes", "1") == "1" and "blend" not in opts:
        sys.path.insert(0, HERE)
        import hero_dims as D
        for s in (1, -1):
            bpy.ops.mesh.primitive_uv_sphere_add(radius=D.EYE_R, location=tuple(D.EYE[s]), segments=24, ring_count=16)
            bpy.ops.object.shade_smooth()

FOCUS = {
    "head": (Vector((0, 0.02, 1.58)), 0.36),
    "body": (Vector((0, 0.05, 0.92)), 2.15),
    "upper": (Vector((0, 0.05, 1.25)), 1.0),
    "hands": (Vector((0, 0.08, 1.0)), 0.9),
    "feet": (Vector((0, 0.05, 0.15)), 0.5),
    "knees": (Vector((0, 0.05, 0.42)), 0.6),
    "staff": (Vector((0.36, 0.25, 1.80)), 0.42),
}
target, span = FOCUS[opts.get("focus", "head")]
VIEWS = {"front": 0.0, "q34": 35.0, "side": 90.0, "back": 180.0, "q34l": -35.0, "sidel": -90.0}
views = opts.get("views", "front,q34,side").split(",")
size = int(opts.get("size", "512"))

scene.render.engine = "BLENDER_WORKBENCH"
scene.display.shading.light = "STUDIO"
scene.display.shading.color_type = opts.get("color", "MATERIAL")
scene.display.shading.show_cavity = True
scene.display.shading.cavity_type = "BOTH"
scene.display.shading.show_shadows = False
scene.display.shading.show_specular_highlight = True
scene.render.resolution_x = size
scene.render.resolution_y = size if opts.get("focus", "head") != "body" else int(size * 1.5)
scene.render.film_transparent = False
scene.world = bpy.data.worlds.new("w")
scene.world.color = (0.32, 0.32, 0.33)

cam_data = bpy.data.cameras.new("cam")
cam_data.type = "ORTHO"
cam_data.ortho_scale = span
cam = bpy.data.objects.new("cam", cam_data)
scene.collection.objects.link(cam)
scene.camera = cam

frames = []
for vname in views:
    a = math.radians(VIEWS[vname])
    d = Vector((math.sin(a), math.cos(a), 0.4 if opts.get("high") else 0.0)) * 5.0
    cam.location = target + d
    look = (target - cam.location).normalized()
    cam.rotation_euler = look.to_track_quat("-Z", "Y").to_euler()
    path = out.replace(".png", f"_{vname}.png")
    scene.render.filepath = path
    bpy.ops.render.render(write_still=True)
    frames.append(path)

# Side-by-side sheet.
imgs = [bpy.data.images.load(p) for p in frames]
w, h = imgs[0].size
sheet = np.zeros((h, w * len(imgs), 4), dtype=np.float32)
for k, im in enumerate(imgs):
    px = np.array(im.pixels[:], dtype=np.float32).reshape(h, w, 4)
    sheet[:, k * w:(k + 1) * w] = px
res = bpy.data.images.new("sheet", w * len(imgs), h)
res.pixels = sheet.ravel()
res.filepath_raw = out
res.file_format = "PNG"
res.save()
for p in frames:
    os.remove(p)
print("preview:", out)
