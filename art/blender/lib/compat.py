"""Version switches between Blender 4.5 (the small machine) and 5.2 LTS (the build PC, the reference).

Everything here was run on 5.2.3 (art/blender/lib/tests/run_all.py). The 4.5 branches follow the research notes
(the working notes) and could not be run on the build PC: 5.2 is
what's tested. API drift is the main cause of failed runs, so call these instead of the raw API.
"""
import math
import os

import bpy

VERSION = bpy.app.version
IS_5 = VERSION >= (5, 0, 0)
IS_52 = VERSION >= (5, 2, 0)


# ---------------------------------------------------------------- render engines and image formats

def eevee_id():
    """The EEVEE engine identifier: BLENDER_EEVEE on 5.0+, BLENDER_EEVEE_NEXT on 4.2-4.5."""
    return "BLENDER_EEVEE" if IS_5 else "BLENDER_EEVEE_NEXT"


def set_image_format(settings, file_format="PNG", color_mode="RGBA", color_depth="8", quality=90):
    """Sets scene.render.image_settings (or any ImageFormatSettings): media_type must come before file_format on 5.0+."""
    if hasattr(settings, "media_type"):
        settings.media_type = "IMAGE"
    settings.file_format = file_format
    settings.color_mode = color_mode
    if file_format == "PNG":
        settings.color_depth = color_depth
    if file_format == "JPEG":
        settings.quality = quality


def compositor_tree(scene):
    """The scene's compositor node group (scene.compositing_node_group on 5.0+, scene.node_tree before), or None."""
    return scene.compositing_node_group if IS_5 else scene.node_tree


def setup_hip(scene=None, want_gpu=True):
    """Cycles on the RX card only (never the integrated "AMD Radeon(TM) Graphics": it slows renders down). Falls
    back to the CPU where there's no HIP device (the small machine). Returns "GPU" or "CPU"."""
    scene = scene or bpy.context.scene
    scene.render.engine = "CYCLES"
    device = "CPU"
    if want_gpu:
        try:
            prefs = bpy.context.preferences.addons["cycles"].preferences
            prefs.compute_device_type = "HIP"
            prefs.get_devices()
            found = False
            for d in prefs.devices:
                d.use = d.type == "HIP" and "RX" in d.name
                found = found or d.use
            if found:
                device = "GPU"
        except Exception as e:  # no HIP on this machine
            print("compat.setup_hip:", e)
    scene.cycles.device = device
    return device


# ---------------------------------------------------------------- booleans

def bool_solver(name="EXACT"):
    """A Boolean solver name valid on this version: the fast solver is FLOAT on 5.0+, FAST before."""
    name = name.upper()
    if name in ("FAST", "FLOAT"):
        return "FLOAT" if IS_5 else "FAST"
    return name


# ---------------------------------------------------------------- geometry-node modifier inputs by interface name

def gn_input_ids(node_group):
    """{interface socket name: identifier} of a geometry node group's inputs."""
    out = {}
    for it in node_group.interface.items_tree:
        if it.item_type == "SOCKET" and it.in_out == "INPUT":
            out[it.name] = it.identifier
    return out


def _gn_id(mod, name):
    ids = gn_input_ids(mod.node_group)
    if name not in ids:
        raise KeyError(f"{mod.node_group.name} has no input '{name}' (it has {sorted(ids)})")
    return ids[name]


def set_gn_input(mod, name, value):
    """Sets a geometry-nodes modifier input by its interface name (5.2 moved them to mod.properties.inputs.<id>.value)."""
    sid = _gn_id(mod, name)
    if hasattr(mod, "properties"):
        getattr(mod.properties.inputs, sid).value = value
    else:
        mod[sid] = value
    mod.id_data.update_tag()


def get_gn_input(mod, name):
    """Reads a geometry-nodes modifier input by its interface name."""
    sid = _gn_id(mod, name)
    if hasattr(mod, "properties"):
        return getattr(mod.properties.inputs, sid).value
    return mod[sid]


# ---------------------------------------------------------------- Smooth by Angle

def _append_smooth_by_angle():
    ng = bpy.data.node_groups.get("Smooth by Angle")
    if ng:
        return ng
    root = os.path.join(bpy.utils.system_resource("DATAFILES"), "assets")
    # 5.x bundles it in the nodes essentials; 4.x had geometry_nodes/smooth_by_angle.blend
    for path in (os.path.join(root, "nodes", "geometry_nodes_essentials.blend"),
                 os.path.join(root, "geometry_nodes", "smooth_by_angle.blend")):
        if os.path.exists(path):
            with bpy.data.libraries.load(path) as (src, dst):
                if "Smooth by Angle" in src.node_groups:
                    dst.node_groups = ["Smooth by Angle"]
            ng = bpy.data.node_groups.get("Smooth by Angle")
            if ng:
                return ng
    raise RuntimeError("Smooth by Angle node group not found under " + root)


def smooth_by_angle(ob, angle=40.0, keep_sharp=True, pin_to_last=True):
    """Adds the Smooth by Angle node group as a modifier (bpy.ops.object.shade_auto_smooth cancels headless). Angle in
    degrees. keep_sharp False ignores existing sharp edges. Returns the modifier (apply it with shapes.apply_modifiers)."""
    ng = _append_smooth_by_angle()
    m = ob.modifiers.new("Smooth by Angle", "NODES")
    m.node_group = ng
    set_gn_input(m, "Angle", math.radians(angle))
    set_gn_input(m, "Ignore Sharpness", not keep_sharp)
    if pin_to_last and hasattr(m, "use_pin_to_last"):
        m.use_pin_to_last = True
    return m


def set_sharp_from_angle(ob, angle=40.0):
    """Without a modifier: shades the base mesh smooth and marks edges sharper than angle (degrees) as sharp."""
    me = ob.data
    me.shade_smooth()
    me.set_sharp_from_angle(angle=math.radians(angle))


# ---------------------------------------------------------------- UVs

def uv_select_all(ob):
    """Selects every UV of a mesh that's in edit mode. bpy.ops.uv.select_all works on both versions headless; on 5.0+
    the per-loop bmesh flags (BMLoopUV.select) are gone, so don't use those directly."""
    if ob.mode != "EDIT":
        raise RuntimeError("uv_select_all needs edit mode")
    bpy.ops.uv.select_all(action="SELECT")


def bm_uv_select_all(bm, ob=None, value=True):
    """Selects all UVs in a bmesh, whichever API this version has."""
    uv = bm.loops.layers.uv.verify()
    if hasattr(bm, "uv_select_sync_valid"):  # 5.0+
        for f in bm.faces:
            f.uv_select_set(value)
        bm.uv_select_sync_valid = True
    else:
        for f in bm.faces:
            for lp in f.loops:
                lp[uv].select = value
                lp[uv].select_edge = value


def active_uv_data(ob, name=None):
    """The (loops * 2) UV array of a mesh as a numpy copy, and its layer."""
    import numpy as np
    me = ob.data
    layer = me.uv_layers.get(name) if name else me.uv_layers.active
    if layer is None:
        layer = me.uv_layers.new(name=name or "UVMap")
    a = np.empty(len(me.loops) * 2, np.float32)
    layer.data.foreach_get("uv", a) if not hasattr(layer, "uv") else layer.uv.foreach_get("vector", a)
    return a.reshape(-1, 2), layer


def set_uv_data(ob, uv, name=None):
    """Writes a (loops, 2) numpy array into a UV layer of the object's mesh (created if missing)."""
    return set_uv_data_mesh(ob.data, uv, name)


def set_uv_data_mesh(me, uv, name=None):
    """Writes a (loops, 2) numpy array into a UV layer of a mesh (created if missing)."""
    layer = me.uv_layers.get(name) if name else me.uv_layers.active
    if layer is None:
        layer = me.uv_layers.new(name=name or "UVMap")
    flat = uv.astype("float32").ravel()
    if hasattr(layer, "uv"):
        layer.uv.foreach_set("vector", flat)
    else:
        layer.data.foreach_set("uv", flat)
    return layer


# ---------------------------------------------------------------- context

def select_only(ob_or_list, active=None):
    """Deselects everything, selects the object(s), makes one active. Safe headless."""
    obs = ob_or_list if isinstance(ob_or_list, (list, tuple, set)) else [ob_or_list]
    bpy.context.view_layer.update()  # (objects removed since the last update would come through as None)
    for o in bpy.context.view_layer.objects:
        if o:
            o.select_set(False)
    for o in obs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = active or (list(obs)[0] if obs else None)


def apply_modifier(ob, name):
    """Applies one modifier by name in object mode."""
    select_only(ob)
    bpy.ops.object.modifier_apply(modifier=name)
