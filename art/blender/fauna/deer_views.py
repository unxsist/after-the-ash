"""Orthographic flat-lit views of a deer on grey: the under-drawings of the relay's paint-overs. Every view writes a JSON with its camera, so the painted image comes back registered to the mesh.

deer.py calls render_views when it runs with --views=DIR. Views: "side" in the concept stance (four legs, near pair forward; the coat's near flank to the camera), "rear", "top" at rest. The sheets at the proportions we
want start here: the painter works on our silhouette, so a sheet never disagrees with the model about legs and necks.
"""
import json
import math
import os

import bpy
import mathutils
import numpy as np

from lib import img

# name: (direction from the animal to the camera, image size)
VIEWS = {
    "side": ((1.0, 0.0, 0.0), (1536, 1024)),
    "rear": ((0.0, -1.0, 0.0), (1024, 1536)),
    "top": ((0.0, 0.0, 1.0), (1536, 1024)),
    "front": ((0.0, 1.0, 0.0), (1024, 1536)),
}


def camera_axes(to_cam):
    f = -np.array(to_cam, np.float64)
    f /= np.linalg.norm(f)
    if abs(f[2]) >= 0.99:
        right = np.array((0.0, 1.0, 0.0))  # (the top view: head to the right of the picture)
        up = np.cross(right, f)
        return right, up, f
    right = np.cross(f, np.array((0.0, 0.0, 1.0)))
    right /= np.linalg.norm(right)
    return right, np.cross(right, f), f


def _flat_material(me, albedo, orm):
    mat = bpy.data.materials.new("flat_view")
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out_n = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    ta = nt.nodes.new("ShaderNodeTexImage")
    ta.image = bpy.data.images.load(albedo)
    to = nt.nodes.new("ShaderNodeTexImage")
    to.image = bpy.data.images.load(orm)
    to.image.colorspace_settings.name = "Non-Color"
    uvn = nt.nodes.new("ShaderNodeUVMap")
    uvn.uv_map = me.uv_layers[0].name
    nt.links.new(uvn.outputs[0], ta.inputs[0])
    nt.links.new(uvn.outputs[0], to.inputs[0])
    sep = nt.nodes.new("ShaderNodeSeparateColor")
    nt.links.new(to.outputs[0], sep.inputs[0])
    # albedo x (0.55 + 0.45 AO): the forms stay readable for the painter
    rng = nt.nodes.new("ShaderNodeMapRange")
    rng.inputs["To Min"].default_value = 0.55
    rng.inputs["To Max"].default_value = 1.0
    nt.links.new(sep.outputs[0], rng.inputs["Value"])
    mix = nt.nodes.new("ShaderNodeMix")
    mix.data_type = "RGBA"
    mix.blend_type = "MULTIPLY"
    mix.inputs["Factor"].default_value = 1.0
    nt.links.new(ta.outputs[0], mix.inputs[6])
    nt.links.new(rng.outputs[0], mix.inputs[7])
    nt.links.new(mix.outputs[2], em.inputs[0])
    nt.links.new(em.outputs[0], out_n.inputs[0])
    return mat


def render_views(ob, albedo, orm, out_dir, prefix, names=("side", "rear", "top"), posed=None, fill=0.86, samples=16):
    """ob: the low poly with UVs. posed: {view name: (N, 3) vertex positions} for views not at rest. Returns {name: camera}."""
    os.makedirs(out_dir, exist_ok=True)
    sc = bpy.context.scene
    keep_engine = sc.render.engine
    others = [o for o in sc.objects if o.type == "MESH" and o is not ob]
    hidden = [(o, o.hide_render) for o in others]
    for o in others:
        o.hide_render = True
    me = ob.data
    n = len(me.vertices)
    co0 = np.empty(n * 3, np.float32)
    me.vertices.foreach_get("co", co0)
    mats = list(me.materials)
    me.materials.clear()
    me.materials.append(_flat_material(me, albedo, orm))
    sc.render.engine = "CYCLES"
    sc.cycles.samples = samples
    sc.cycles.use_denoising = False
    prefs = bpy.context.preferences.addons["cycles"].preferences
    prefs.compute_device_type = "HIP"
    prefs.get_devices()
    for d in prefs.devices:
        d.use = d.type == "HIP" and "RX" in d.name
    sc.cycles.device = "GPU"
    view = (sc.view_settings.view_transform, sc.view_settings.look)
    sc.view_settings.view_transform = "Standard"
    sc.view_settings.look = "None"
    world = sc.world
    w = bpy.data.worlds.new("flat_grey")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (0.2158, 0.2158, 0.2158, 1.0)  # #808080 in linear
    sc.world = w
    cam_d = bpy.data.cameras.new("flat_cam")
    cam_d.type = "ORTHO"
    cam = bpy.data.objects.new("flat_cam", cam_d)
    sc.collection.objects.link(cam)
    keep_cam = sc.camera
    sc.camera = cam
    out = {}
    for name in names:
        to_cam, (w_px, h_px) = VIEWS[name]
        V = posed[name] if posed and name in posed else co0.reshape(-1, 3)
        me.vertices.foreach_set("co", np.asarray(V, np.float32).reshape(-1))
        me.update()
        right, up, f = camera_axes(to_cam)
        xs, ys = V @ right, V @ up
        cx, cy = 0.5 * (xs.min() + xs.max()), 0.5 * (ys.min() + ys.max())
        span = max((xs.max() - xs.min()) / w_px, (ys.max() - ys.min()) / h_px) / fill  # metres per pixel
        centre = right * cx + up * cy
        depth = float(np.abs((V - centre) @ f).max()) + 2.0
        R3 = np.stack([right, up, -f], 1)  # (a Blender camera looks along its -Z, X right, Y up)
        cam.matrix_world = mathutils.Matrix.Translation(tuple(centre - f * depth)) @ mathutils.Matrix(R3.tolist()).to_4x4()
        cam_d.ortho_scale = span * max(w_px, h_px)
        cam_d.clip_end = depth * 3.0
        sc.render.resolution_x, sc.render.resolution_y = w_px, h_px
        sc.render.resolution_percentage = 100
        sc.render.image_settings.file_format = "PNG"
        png = os.path.join(out_dir, f"{prefix}_{name}_tmp.png")
        sc.render.filepath = png
        bpy.ops.render.render(write_still=True)
        a = img.load(png)[..., :3]
        img.save_jpg(os.path.join(out_dir, f"{prefix}_{name}.jpg"), a, 90)
        os.remove(png)
        cam_json = {"right": right.tolist(), "up": up.tolist(), "forward": f.tolist(), "px_per_m": 1.0 / span, "cx": w_px * 0.5 - cx / span, "cy": h_px * 0.5 + cy / span, "w": w_px, "h": h_px}
        with open(os.path.join(out_dir, f"{prefix}_{name}.json"), "w", newline="\n") as fo:
            json.dump(cam_json, fo, indent=1)
        out[name] = cam_json
    me.vertices.foreach_set("co", co0)
    me.update()
    me.materials.clear()
    for m in mats:
        me.materials.append(m)
    sc.world = world
    sc.camera = keep_cam
    sc.render.engine = keep_engine
    sc.view_settings.view_transform, sc.view_settings.look = view
    for o, h in hidden:
        o.hide_render = h
    return out
