"""Quick clay preview of exported models (shape check without Godot), rendered with Cycles.

blender -b --python art/blender/preview.py -- out.png model.glb [model.glb ...]
"""
import math
import sys

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
out, models = argv[0], argv[1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
x = 0.0
objs = []
for path in models:
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new = [o for o in bpy.data.objects if o not in before and o.type == "MESH"]
    for o in new:
        w = o.dimensions.x
        o.location.x = x + w / 2
        x += w + 1.0
        objs.append(o)
clay = bpy.data.materials.new("clay")
clay.use_nodes = True
bsdf = clay.node_tree.nodes["Principled BSDF"]
bsdf.inputs["Base Color"].default_value = (0.3, 0.3, 0.29, 1)
bsdf.inputs["Roughness"].default_value = 0.8
for o in objs:
    o.data.materials.clear()
    o.data.materials.append(clay)
# ground, sun, sky
bpy.ops.mesh.primitive_plane_add(size=400)
scene.world = bpy.data.worlds.new("w")
scene.world.use_nodes = True
scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.5, 0.6, 0.75, 1)
scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.35
bpy.ops.object.light_add(type="SUN", rotation=(math.radians(50), 0, math.radians(-40)))
bpy.context.object.data.energy = 2.5
# camera framing everything
height = max(o.dimensions.z for o in objs)
cx = x / 2
dist = max(x, height * 2) * 0.95 + 3
bpy.ops.object.camera_add(location=(cx, -dist, height * 0.7 + dist * 0.25))
cam = bpy.context.object
d = Vector((cx, 0, height * 0.4)) - cam.location
cam.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
cam.data.lens = 40
scene.camera = cam
scene.render.engine = "CYCLES"
scene.cycles.samples = 24
scene.cycles.use_denoising = True
scene.render.resolution_x = 900
scene.render.resolution_y = 450
scene.render.filepath = out
bpy.ops.render.render(write_still=True)
