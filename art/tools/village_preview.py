"""Quick look at village kit models without Godot: builds them with the kit scripts
(art/blender/village/huts.py, props.py) and renders them with Cycles on the CPU: each material slot
gets its game texture at the game's UV scale (village_kit.gd) times the baked vertex colour, foliage
cards are alpha-tested. An approximation of the game's look, for shapes, proportions and detail.

blender -b --python art/tools/village_preview.py -- out.png id[,id...] [--size=960x540] [--samples=24]
    [--cam=dist,elev_deg,azim_deg] [--sun=elev_deg,azim_deg]
"""
import math
import os
import sys

import bpy
from mathutils import Vector

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "art", "blender", "village"))
import vk  # noqa: E402
import huts  # noqa: E402
import props  # noqa: E402
import props2  # noqa: E402
import growth  # noqa: E402

BUILDERS = {**huts.BUILDERS, **props.BUILDERS, **props2.BUILDERS, **growth.BUILDERS}
# construction stages of the homes (Milestone 6): hut_small_s0 .. hut_small_s3
for _h in huts.STAGED:
    for _k in range(len(huts.STAGES)):
        BUILDERS["%s_s%d" % (_h, _k)] = (lambda h=_h, k=_k: huts.BUILDERS[h](k))

COLORS = {
    "daub": (0.78, 0.62, 0.42), "wattle": (0.42, 0.33, 0.24), "wood": (0.3, 0.21, 0.14),
    "carved": (0.42, 0.29, 0.18), "roof": (0.3, 0.42, 0.16), "thatch": (0.62, 0.5, 0.3),
    "stone": (0.5, 0.48, 0.44), "stonewall": (0.5, 0.47, 0.42), "carved_stone": (0.7, 0.62, 0.5),
    "cloth": (0.85, 0.8, 0.66), "ribbon": (0.8, 0.6, 0.3), "gourd": (0.85, 0.55, 0.25),
    "rope": (0.6, 0.5, 0.33), "interior": (0.12, 0.08, 0.05), "logend": (0.75, 0.6, 0.42),
    "ember": (0.08, 0.05, 0.04), "earth": (0.45, 0.33, 0.22), "clay": (0.62, 0.36, 0.24),
    "water": (0.1, 0.18, 0.2), "totem": (0.45, 0.32, 0.2), "grass": (0.32, 0.5, 0.16),
    "flowers": (0.75, 0.75, 0.45), "ivy": (0.2, 0.38, 0.12), "leaves": (0.3, 0.5, 0.18),
    "blossom": (0.98, 0.85, 0.88), "herbs": (0.4, 0.5, 0.25), "bark": (0.3, 0.22, 0.16),
    "crop": (0.45, 0.6, 0.2), "pottery": (0.62, 0.38, 0.24), "daub_painted": (0.8, 0.7, 0.55),
    "thatch_rim": (0.62, 0.5, 0.3), "reed": (0.6, 0.5, 0.32), "trim": (0.42, 0.29, 0.18),
    "canopy": (0.85, 0.8, 0.66), "herbs_dry": (0.55, 0.45, 0.5), "meadow": (0.4, 0.55, 0.2),
}
FOLIAGE = {"grass", "flowers", "ivy", "leaves", "blossom", "herbs", "crop", "roof_grass", "herbs_dry", "meadow"}


def arg(name, default):
    for a in sys.argv:
        if a.startswith("--" + name + "="):
            return a.split("=", 1)[1]
    return default


TEX = os.path.join(ROOT, "game", "assets", "textures")
# slot: (texture, uv scale x, uv scale y, tint, saturation) as in game/src/tribe/village_kit.gd
TEXTURED = {
    "daub": ("village/village_daub", 0.7, 0.7, (1.12, 1.0, 0.8), 0.38),
    "wattle": ("village/village_wattle", 1.1, 1.1, (1, 1, 1), 0.85),
    "wood": ("vegetation/bark_broadleaf", 1.6, 0.96, (0.82, 0.72, 0.62), 0.8),
    "carved": ("village/village_wood_carved", 2.4, 2.4, (1.05, 0.98, 0.9), 1.0),
    "roof": ("village/village_living_roof", 0.62, 0.62, (1.18, 1.08, 0.74), 0.85),
    "thatch": ("village/village_thatch", 1.3, 2.08, (1.1, 0.95, 0.7), 1.0),
    "stonewall": ("village/village_stone", 0.75, 0.75, (1, 1, 1), 1.0),
    "carved_stone": ("village/village_carved_stone", 1.0, 1.0, (1, 1, 1), 0.85),
    "cloth": ("village/village_banners", 1.0, 1.0, (1, 1, 1), 1.0),
    "ribbon": ("village/village_cloth", 1.4, 1.4, (1, 1, 1), 0.6),
    "gourd": ("village/village_wood_carved", 2.0, 2.5, (1.0, 0.7, 0.4), 0.5),
    "rope": ("village/village_thatch", 3.0, 3.0, (0.85, 0.75, 0.55), 1.0),
    "logend": ("village/village_thatch", 0.5, 0.5, (1.0, 0.86, 0.66), 0.45),
    "clay": ("village/village_daub", 1.5, 1.5, (0.86, 0.5, 0.34), 0.7),
    "totem": ("village/village_totem", 1.0, 1.0, (1, 1, 1), 1.0),
    "stone": ("vegetation/rock_surface", 1.4, 1.4, (1.0, 0.97, 0.92), 1.0),
    "grass": ("vegetation/grass_clump", 1, 1, (1, 1, 1), 1.0),
    "roof_grass": ("vegetation/grass_clump", 1, 1, (1.25, 1.1, 0.65), 0.8),
    "flowers": ("vegetation/flowers_clump", 1, 1, (1, 1, 1), 1.0),
    "ivy": ("vegetation/leaf_bush", 1, 1, (1, 1, 1), 1.0),
    "leaves": ("vegetation/leaf_broad_a", 1, 1, (1, 1, 1), 1.0),
    "blossom": ("vegetation/leaf_blossom", 1, 1, (1, 1, 1), 1.0),
    "herbs": ("vegetation/fern_frond", 1, 1, (0.78, 0.82, 0.55), 1.0),
    "crop": ("village/village_crops", 1, 1, (1, 1, 1), 1.0),
    "bark": ("vegetation/bark_broadleaf", 1, 1, (1, 1, 1), 1.0),
    # village v2
    "pottery": ("village/village_pottery", 1, 1, (1, 1, 1), 1.0),
    "daub_painted": ("village/village_daub_painted", 1, 1, (1.05, 1.0, 0.92), 0.85),
    "thatch_rim": ("village/village_thatch_rim", 1, 1, (1.05, 0.95, 0.75), 1.0),
    "reed": ("village/village_reed_mat", 1, 1, (1, 1, 1), 1.0),
    "trim": ("village/village_carved_trim", 1, 1, (1, 1, 1), 1.0),
    "canopy": ("village/village_canopy", 0.66, 0.66, (1, 1, 1), 1.0),
    "herbs_dry": ("village/village_herbs", 1, 1, (1, 1, 1), 1.0),
    "meadow": ("village/village_wildflowers", 1, 1, (1, 1, 1), 1.0),
}


def material(name, slot_names):
    m = bpy.data.materials.new("pv_" + name)
    m.use_nodes = True
    nt = m.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    base = COLORS.get(name, (0.6, 0.6, 0.6))
    bsdf.inputs["Roughness"].default_value = 0.85
    spec = TEXTURED.get(name)
    path = os.path.join(TEX, spec[0] + ".png") if spec else ""
    if spec and os.path.exists(path):
        img = nt.nodes.new("ShaderNodeTexImage")
        img.image = bpy.data.images.load(path, check_existing=True)
        uv = nt.nodes.new("ShaderNodeUVMap")
        mp = nt.nodes.new("ShaderNodeMapping")
        mp.inputs["Scale"].default_value = (spec[1], spec[2], 1.0)
        nt.links.new(uv.outputs["UV"], mp.inputs["Vector"])
        nt.links.new(mp.outputs["Vector"], img.inputs["Vector"])
        hs = nt.nodes.new("ShaderNodeHueSaturation")
        hs.inputs["Saturation"].default_value = spec[4]
        nt.links.new(img.outputs["Color"], hs.inputs["Color"])
        tint = nt.nodes.new("ShaderNodeMix")
        tint.data_type = "RGBA"
        tint.blend_type = "MULTIPLY"
        tint.inputs["Factor"].default_value = 1.0
        tint.inputs[7].default_value = (*spec[3], 1)
        nt.links.new(hs.outputs["Color"], tint.inputs[6])
        col_out = tint.outputs[2]
        if name in FOLIAGE:
            nt.links.new(img.outputs["Alpha"], bsdf.inputs["Alpha"])
            # (bent card normals go black in Cycles: a little self-light stands in for the game's
            # translucency and wrap lighting)
            nt.links.new(tint.outputs[2], bsdf.inputs["Emission Color"])
            bsdf.inputs["Emission Strength"].default_value = 0.35
        else:
            attr = nt.nodes.new("ShaderNodeVertexColor")
            mix = nt.nodes.new("ShaderNodeMix")
            mix.data_type = "RGBA"
            mix.blend_type = "MULTIPLY"
            mix.inputs["Factor"].default_value = 1.0
            nt.links.new(col_out, mix.inputs[6])
            nt.links.new(attr.outputs["Color"], mix.inputs[7])
            col_out = mix.outputs[2]
        nt.links.new(col_out, bsdf.inputs["Base Color"])
    elif name in FOLIAGE:
        bsdf.inputs["Base Color"].default_value = (*base, 1)
    else:
        attr = nt.nodes.new("ShaderNodeVertexColor")
        mix = nt.nodes.new("ShaderNodeMix")
        mix.data_type = "RGBA"
        mix.blend_type = "MULTIPLY"
        mix.inputs["Factor"].default_value = 1.0
        mix.inputs[6].default_value = (*base, 1)
        nt.links.new(attr.outputs["Color"], mix.inputs[7])
        nt.links.new(mix.outputs[2], bsdf.inputs["Base Color"])
    if name == "interior":
        bsdf.inputs["Emission Color"].default_value = (1.0, 0.5, 0.2, 1)
        bsdf.inputs["Emission Strength"].default_value = float(arg("glow", "0"))
    if name == "gourd" and float(arg("glow", "0")) > 0:
        bsdf.inputs["Emission Color"].default_value = (1.0, 0.55, 0.22, 1)
        bsdf.inputs["Emission Strength"].default_value = float(arg("glow", "0")) * 1.5
    return m


def main():
    argv = sys.argv[sys.argv.index("--") + 1:]
    out = os.path.abspath(argv[0])
    ids = argv[1].split(",")
    w, h = (int(v) for v in arg("size", "960x540").split("x"))
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)
    x = 0.0
    radii = []
    objs = []
    for i in ids:
        kit = BUILDERS[i]()
        new = [vk.vc.to_object(kit.geo, i)]
        r = max(max(abs(v.co.x), abs(v.co.y)) for o in new for v in o.data.vertices)
        radii.append(r)
        objs.append(new)
    total = sum(r * 2 + 1.0 for r in radii)
    x = -total / 2
    for new, r in zip(objs, radii):
        x += r + 0.5
        for o in new:
            o.location.x += x
            for slot in o.material_slots:
                slot.material = material(slot.material.name.split(".")[0], None)
        x += r + 0.5
    # ground
    bpy.ops.mesh.primitive_plane_add(size=200)
    g = bpy.context.active_object
    gm = bpy.data.materials.new("ground")
    gm.use_nodes = True
    gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.2, 0.3, 0.12, 1)
    g.data.materials.append(gm)
    # sun and sky
    se, sa = (float(v) for v in arg("sun", "45,-40").split(","))
    bpy.ops.object.light_add(type="SUN")
    sun = bpy.context.active_object
    sun.data.energy = 4.0
    sun.data.angle = math.radians(3)
    sun.rotation_euler = (math.radians(90 - se), 0, math.radians(sa))
    world = bpy.data.worlds.new("w")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.45, 0.55, 0.7, 1)
    world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.6
    bpy.context.scene.world = world
    # camera
    d, ce, ca = (float(v) for v in arg("cam", f"{max(total * 0.9, 8)},28,0").split(","))
    target = Vector((0, 0, max(radii) * 0.5))
    eye = target + Vector((math.sin(math.radians(ca)) * math.cos(math.radians(ce)),
                           -math.cos(math.radians(ca)) * math.cos(math.radians(ce)), math.sin(math.radians(ce)))) * d
    bpy.ops.object.camera_add(location=eye)
    cam = bpy.context.active_object
    cam.rotation_euler = (target - eye).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = 40
    sc = bpy.context.scene
    sc.camera = cam
    sc.render.engine = "CYCLES"
    sc.cycles.device = "CPU"
    sc.cycles.samples = int(arg("samples", "24"))
    sc.cycles.use_denoising = True
    sc.render.resolution_x = w
    sc.render.resolution_y = h
    sc.render.film_transparent = False
    sc.view_settings.view_transform = "AgX"
    sc.render.filepath = out
    sc.render.threads_mode = "FIXED"
    sc.render.threads = 4
    bpy.ops.render.render(write_still=True)
    print("preview:", out)


main()
