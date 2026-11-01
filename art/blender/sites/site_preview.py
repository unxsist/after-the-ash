"""Quick Cycles preview of site models with their baked normal maps (shape checks without Godot).

blender -b --python art/blender/sites/site_preview.py -- out.png model.glb [model.glb ...]
    [--az=DEG] [--el=DEG] [--dist=M] [--size=WxH] [--samples=N] [--target=x,y,z] [--mask=CH]
Models are placed side by side along X unless --keep (keep their own positions). --mask=0..3 shows a
channel of <id>_mask.png instead of shading.
"""
import math
import os
import sys

import bpy
from mathutils import Vector

argv = sys.argv[sys.argv.index("--") + 1:]
opts = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in argv if a.startswith("--"))
files = [a for a in argv if not a.startswith("--")]
out, models = files[0], files[1:]
bpy.ops.wm.read_factory_settings(use_empty=True)
scene = bpy.context.scene
objs = []
x = 0.0
for path in models:
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new = [o for o in bpy.data.objects if o not in before and o.type == "MESH"]
    for o in new:
        if "keep" not in opts:
            w = o.dimensions.x
            o.location.x = x + w / 2
            x += w + 2.0
        base = os.path.splitext(path)[0]
        mat = bpy.data.materials.new("m")
        mat.use_nodes = True
        nt = mat.node_tree
        bsdf = nt.nodes["Principled BSDF"]
        bsdf.inputs["Base Color"].default_value = (0.55, 0.52, 0.47, 1)
        bsdf.inputs["Roughness"].default_value = 0.85
        if os.path.exists(base + "_n.png"):
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = bpy.data.images.load(base + "_n.png")
            tex.image.colorspace_settings.name = "Non-Color"
            nm = nt.nodes.new("ShaderNodeNormalMap")
            nt.links.new(tex.outputs["Color"], nm.inputs["Color"])
            nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
        if os.path.exists(base + "_mask.png"):
            mt = nt.nodes.new("ShaderNodeTexImage")
            mt.image = bpy.data.images.load(base + "_mask.png")
            mt.image.colorspace_settings.name = "Non-Color"
            sep = nt.nodes.new("ShaderNodeSeparateColor")
            nt.links.new(mt.outputs["Color"], sep.inputs["Color"])
            ch = int(opts.get("mask", "-1"))
            if ch >= 0:
                src = mt.outputs["Alpha"] if ch == 3 else sep.outputs[ch]
                em = nt.nodes.new("ShaderNodeEmission")
                nt.links.new(src, em.inputs["Color"])
                nt.links.new(em.outputs["Emission"], nt.nodes["Material Output"].inputs["Surface"])
            else:
                # AO darkens, cracks and glyphs glow gold
                mix = nt.nodes.new("ShaderNodeMix")
                mix.data_type = "RGBA"
                mix.blend_type = "MULTIPLY"
                mix.inputs["Factor"].default_value = 1.0
                mix.inputs[6].default_value = (0.55, 0.52, 0.47, 1)
                nt.links.new(sep.outputs[1], mix.inputs[7])
                nt.links.new(mix.outputs[2], bsdf.inputs["Base Color"])
                glow = nt.nodes.new("ShaderNodeMath")
                glow.operation = "MAXIMUM"
                nt.links.new(sep.outputs[0], glow.inputs[0])
                nt.links.new(mt.outputs["Alpha"], glow.inputs[1])
                bsdf.inputs["Emission Color"].default_value = (1.0, 0.75, 0.35, 1)
                nt.links.new(glow.outputs[0], bsdf.inputs["Emission Strength"])
        o.data.materials.clear()
        o.data.materials.append(mat)
        objs.append(o)

bpy.ops.mesh.primitive_plane_add(size=600)
ground = bpy.context.object
gm = bpy.data.materials.new("ground")
gm.use_nodes = True
gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.42, 0.41, 0.40, 1)
ground.data.materials.append(gm)
scene.world = bpy.data.worlds.new("w")
scene.world.use_nodes = True
scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.5, 0.6, 0.75, 1)
scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.35
bpy.ops.object.light_add(type="SUN", rotation=(math.radians(55), 0, math.radians(-35)))
bpy.context.object.data.energy = 3.0
bpy.context.object.data.angle = math.radians(2)

lo = Vector((min(min((o.matrix_world @ Vector(c)).x for c in o.bound_box) for o in objs), 0, 0))
mins = [min((o.matrix_world @ Vector(c))[k] for o in objs for c in o.bound_box) for k in range(3)]
maxs = [max((o.matrix_world @ Vector(c))[k] for o in objs for c in o.bound_box) for k in range(3)]
center = Vector([(a + b) / 2 for a, b in zip(mins, maxs)])
center.z = (mins[2] + maxs[2]) * 0.4
if "target" in opts:
    center = Vector([float(v) for v in opts["target"].split(",")])
span = max(maxs[0] - mins[0], maxs[1] - mins[1], maxs[2] - mins[2])
dist = float(opts.get("dist", span * 1.5 + 2))
az = math.radians(float(opts.get("az", "-25")))
el = math.radians(float(opts.get("el", "25")))
cam_pos = center + Vector((math.sin(az) * math.cos(el), -math.cos(az) * math.cos(el), math.sin(el))) * dist
bpy.ops.object.camera_add(location=cam_pos)
cam = bpy.context.object
cam.rotation_euler = (center - cam_pos).to_track_quat("-Z", "Y").to_euler()
cam.data.lens = float(opts.get("lens", "40"))
cam.data.clip_end = 2000
scene.camera = cam
scene.render.engine = "CYCLES"
scene.cycles.samples = int(opts.get("samples", "24"))
scene.cycles.use_denoising = True
w, h = opts.get("size", "960x540").split("x")
scene.render.resolution_x = int(w)
scene.render.resolution_y = int(h)
scene.render.filepath = out
bpy.ops.render.render(write_still=True)
