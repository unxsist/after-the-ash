"""Workbench check of the face: the painted face projected onto the head (UV2), studio light.

blender -b --python art/blender/heroine/preview_face.py -- OUT.png [--blend art/work/heroine/heroine.blend]
    [--views front,q34,side] [--size 512]
"""
import math
import os
import sys

import bpy
from mathutils import Vector

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.normpath(os.path.join(HERE, "..", "..", ".."))
argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
out = argv[0]
opts = {argv[i].lstrip("-"): argv[i + 1] for i in range(1, len(argv) - 1, 2)}
bpy.ops.wm.open_mainfile(filepath=os.path.join(ROOT, opts.get("blend", "art/work/heroine/heroine.blend")))
scene = bpy.context.scene
body = bpy.data.objects["heroine"]
body.data.uv_layers["UV2"].active_render = True
body.data.uv_layers["UV2"].active = True
img = bpy.data.images.load(os.path.join(ROOT, "game", "assets", "textures", "heroine", "face.png"))
for name in ("skin", "eye"):
    m = bpy.data.materials[name]
    m.use_nodes = True
    nt = m.node_tree
    tex = nt.nodes.new("ShaderNodeTexImage")
    tex.image = img
    nt.nodes.active = tex
scene.render.engine = "BLENDER_WORKBENCH"
scene.display.shading.light = "STUDIO"
scene.display.shading.color_type = "TEXTURE"
scene.display.shading.show_cavity = True
scene.display.shading.show_specular_highlight = True
size = int(opts.get("size", "512"))
scene.render.resolution_x = size
scene.render.resolution_y = size
scene.world = bpy.data.worlds.new("w")
scene.world.color = (0.3, 0.3, 0.31)
cam_data = bpy.data.cameras.new("cam")
cam_data.type = "ORTHO"
cam_data.ortho_scale = float(opts.get("span", "0.30"))
cam = bpy.data.objects.new("cam", cam_data)
scene.collection.objects.link(cam)
scene.camera = cam
target = Vector((0.0, 0.03, 1.575))
paths = []
for v in opts.get("views", "front,q34,side").split(","):
    a = math.radians({"front": 0.0, "q34": 35.0, "side": 90.0, "q34l": -35.0}[v])
    cam.location = target + Vector((math.sin(a), math.cos(a), 0.0)) * 3.0
    cam.rotation_euler = (target - cam.location).normalized().to_track_quat("-Z", "Y").to_euler()
    p = out.replace(".png", f"_{v}.png")
    scene.render.filepath = p
    bpy.ops.render.render(write_still=True)
    paths.append(p)
ims = [bpy.data.images.load(p) for p in paths]
import numpy as np  # noqa: E402
w, h = ims[0].size
sheet = np.zeros((h, w * len(ims), 4), np.float32)
for k, im in enumerate(ims):
    sheet[:, k * w:(k + 1) * w] = np.array(im.pixels[:], np.float32).reshape(h, w, 4)
res = bpy.data.images.new("sheet", w * len(ims), h)
res.pixels = sheet.ravel()
res.filepath_raw = out
res.file_format = "PNG"
res.save()
for p in paths:
    os.remove(p)
print("preview:", out)
