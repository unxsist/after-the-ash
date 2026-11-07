"""glTF export for Godot, the checks that catch silent failures, LODs, and materials the exporter understands.

    from lib import export
    export.check_asset(ob, "jar")                              # name, origin at the base centre, scale applied
    info = export.export_glb(ob, "game/assets/models/x/jar.glb", vertex_color="NONE")      # also verifies the file it wrote
    far = export.make_lod(ob, 200, "jar_far")                  # a decimated copy

Kit pieces (the village's shared materials, by slot name; no textures in the glb):
    meta = export.kit_piece([ob...], "jar", out_dir=...)       # one mesh, slots in use order, meta["surfaces"] for kit.json
    export.write_kit_meta({"jar": meta}, out_dir)

Settings that silently break assets (report.md): the exporter drops vertex colours unless told; COLOR_0 multiplies base colour in glTF, so a stray
AO layer darkens everything; Godot reads no Draco. verify_glb() reads the file back and says what's really in it.
"""
import json
import os
import re
import struct

import bmesh
import bpy
import numpy as np

from . import compat, shapes


# ---------------------------------------------------------------- checks

NAME_RE = re.compile(r"^[a-z][a-z0-9_]*$")


def check_asset(objects, asset_id=None, origin_tol=0.05, sink_max=0.6):
    """Naming and origin rules before export. Prints and returns a list of problems (empty when fine):
    asset_id lowercase with underscores, scale and rotation applied, no negative scale, origin at the base centre (bounding box XY centre within origin_tol x size, lowest point at
    most sink_max under z = 0 and not above it), every face with a material, every slot used."""
    objects = objects if isinstance(objects, (list, tuple)) else [objects]
    problems = []
    if asset_id is not None and not NAME_RE.match(asset_id):
        problems.append(f"name '{asset_id}': use lowercase letters, digits and underscores")
    for o in objects:
        sc = o.matrix_world.to_scale()
        if min(sc) < 0:
            problems.append(f"{o.name}: negative scale flips normals: shapes.apply_transform()")
        elif max(abs(sc.x - 1), abs(sc.y - 1), abs(sc.z - 1)) > 1e-4:
            problems.append(f"{o.name}: scale {tuple(round(x, 3) for x in sc)} isn't applied: shapes.apply_transform()")
        eul = o.matrix_world.to_euler()
        if max(abs(eul.x), abs(eul.y), abs(eul.z)) > 1e-4:
            problems.append(f"{o.name}: rotation isn't applied: shapes.apply_transform()")
        if not o.data.materials:
            problems.append(f"{o.name}: no material slot: shapes.set_material()")
        else:
            used = set(p.material_index for p in o.data.polygons)
            unused = [o.data.materials[i].name for i in range(len(o.data.materials)) if i not in used and o.data.materials[i]]
            if unused:
                problems.append(f"{o.name}: unused material slots {unused}")
    lo, hi = shapes.bounds(objects)
    ext = hi - lo
    size = max(ext)
    cx, cy = (lo.x + hi.x) / 2, (lo.y + hi.y) / 2
    if abs(cx) > origin_tol * size or abs(cy) > origin_tol * size:
        problems.append(f"origin: the bounding box's centre is at ({cx:.3f}, {cy:.3f}), expected (0, 0): shapes.center_origin_base()")
    if lo.z > 0.01:
        problems.append(f"origin: the lowest point is {lo.z:.3f} m above the ground: shapes.snap_to_ground()")
    if lo.z < -sink_max:
        problems.append(f"origin: the lowest point is {lo.z:.3f} m, deeper than {sink_max} m: is the origin at the base?")
    for p in problems:
        print("check_asset:", p)
    return problems


def read_glb(path):
    """The glTF JSON of a .glb, as a dict."""
    with open(path, "rb") as f:
        magic, version, length = struct.unpack("<III", f.read(12))
        if magic != 0x46546C67:
            raise ValueError(path + " isn't a glb")
        size, kind = struct.unpack("<II", f.read(8))
        return json.loads(f.read(size).decode("utf-8"))


def verify_glb(path):
    """Reads back what's really in a glb: triangles, primitives per mesh, material names, which attributes (TANGENT, COLOR_0, TEXCOORD_0), bounds in Godot's Y-up, whether Draco sneaked in, textures, and
    the material features (normal, occlusion, ORM). Returns a dict."""
    g = read_glb(path)
    acc = g.get("accessors", [])
    info = {"path": path, "bytes": os.path.getsize(path), "tris": 0, "primitives": 0, "attributes": [], "materials": [m.get("name", "?") for m in g.get("materials", [])],
            "textures": len(g.get("textures", [])), "images": len(g.get("images", [])),
            "draco": "KHR_draco_mesh_compression" in g.get("extensionsUsed", []), "meshes": len(g.get("meshes", []))}
    lo = np.array([1e9, 1e9, 1e9])
    hi = -lo
    attrs = set()
    for m in g.get("meshes", []):
        for p in m.get("primitives", []):
            info["primitives"] += 1
            attrs.update(p.get("attributes", {}).keys())
            pos = acc[p["attributes"]["POSITION"]]
            lo = np.minimum(lo, pos.get("min", lo))
            hi = np.maximum(hi, pos.get("max", hi))
            if "indices" in p:
                info["tris"] += acc[p["indices"]]["count"] // 3
            else:
                info["tris"] += pos["count"] // 3
    info["attributes"] = sorted(attrs)
    info["bounds_yup"] = {"min": np.round(lo, 3).tolist(), "max": np.round(hi, 3).tolist()}
    feats = {}
    for m in g.get("materials", []):
        feats[m.get("name", "?")] = {"normal": "normalTexture" in m, "occlusion": "occlusionTexture" in m,
                                     "base_color": "baseColorTexture" in m.get("pbrMetallicRoughness", {}),
                                     "metal_rough": "metallicRoughnessTexture" in m.get("pbrMetallicRoughness", {})}
    info["material_features"] = feats
    return info


# ---------------------------------------------------------------- export

def export_glb(objects, path, vertex_color="NONE", tangents=True, materials="EXPORT", images="AUTO", yup=True):
    """Exports objects as one .glb for Godot and verifies it. Modifiers applied, normals and tangents on, no Draco, no animation.
      vertex_color  "NONE" (default: COLOR_0 multiplies base colour, so nothing stray darkens everything) or "ACTIVE" (for shaders that read COLOR, like the kit's: then check it arrived)
      materials     "EXPORT", or "PLACEHOLDER" for kit pieces (Godot assigns materials by slot order, faster at load)
      images        "AUTO" embeds PNGs, "NONE" leaves them out (kit and site pieces use shared textures)
    Returns verify_glb's dict. Raises if the file doesn't have what was asked for."""
    objects = objects if isinstance(objects, (list, tuple)) else [objects]
    os.makedirs(os.path.dirname(os.path.abspath(path)), exist_ok=True)
    if tangents:
        for o in objects:
            if any(len(p.vertices) > 4 for p in o.data.polygons):
                print(f"export: {o.name} has n-gons, so glTF can't write tangents: triangulating now (triangulate before baking, or the normal map's tangents will differ)")
                shapes.triangulate(o)
    compat.select_only(objects)
    res = bpy.ops.export_scene.gltf(
        filepath=os.path.abspath(path), export_format="GLB", use_selection=True, export_apply=True, export_yup=yup,
        export_normals=True, export_tangents=tangents, export_texcoords=True, export_materials=materials, export_image_format=images,
        export_vertex_color=vertex_color if vertex_color != "NAME" else "NAME", export_all_vertex_colors=False, export_attributes=False, export_animations=False, export_lights=False,
        export_cameras=False, export_draco_mesh_compression_enable=False, export_extras=False)
    if res != {"FINISHED"}:
        raise RuntimeError(f"glTF export returned {res}")
    info = verify_glb(path)
    if info["draco"]:
        raise RuntimeError("Draco in the glb: Godot can't read it")
    if tangents and "TANGENT" not in info["attributes"]:
        print(f"export: {path}: no TANGENT written (no UVs?)")
    if vertex_color == "ACTIVE" and "COLOR_0" not in info["attributes"]:
        raise RuntimeError(f"{path}: vertex colours were asked for but no COLOR_0 was written: is there an active colour attribute?")
    if vertex_color == "NONE" and "COLOR_0" in info["attributes"]:
        print(f"export: {path}: COLOR_0 present though NONE was asked")
    print(f"export: {path}: {info['tris']} tris, {info['primitives']} primitives, attributes {info['attributes']}, {info['bytes'] / 1e3:.0f} kB")
    return info


def pbr_material(name, albedo=None, normal=None, orm=None, roughness=0.85):
    """A Principled material the glTF exporter reads properly: Base Color from an sRGB image, Normal through a Normal Map node, Metallic and Roughness from the ORM's B and G, and Occlusion from its R
    through a "glTF Material Output" node group. Arguments are PNG paths. Returns the material."""
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    m.use_backface_culling = True  # (else glTF says doubleSided: two-sided lighting and no culling in Godot)
    nt = m.node_tree
    bsdf = nt.nodes.get("Principled BSDF")
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = 0.0
    if albedo:
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = bpy.data.images.load(os.path.abspath(albedo), check_existing=True)
        n.image.colorspace_settings.name = "sRGB"
        nt.links.new(n.outputs["Color"], bsdf.inputs["Base Color"])
    if normal:
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = bpy.data.images.load(os.path.abspath(normal), check_existing=True)
        n.image.colorspace_settings.name = "Non-Color"
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(n.outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs["Normal"], bsdf.inputs["Normal"])
    if orm:
        n = nt.nodes.new("ShaderNodeTexImage")
        n.image = bpy.data.images.load(os.path.abspath(orm), check_existing=True)
        n.image.colorspace_settings.name = "Non-Color"
        sp = nt.nodes.new("ShaderNodeSeparateColor")
        nt.links.new(n.outputs["Color"], sp.inputs["Color"])
        nt.links.new(sp.outputs["Green"], bsdf.inputs["Roughness"])
        nt.links.new(sp.outputs["Blue"], bsdf.inputs["Metallic"])
        grp = _gltf_output_group()
        g = nt.nodes.new("ShaderNodeGroup")
        g.node_tree = grp
        nt.links.new(sp.outputs["Red"], g.inputs["Occlusion"])
    return m


def _gltf_output_group():
    """The custom node group the glTF exporter looks for by name, for the Occlusion channel."""
    ng = bpy.data.node_groups.get("glTF Material Output")
    if ng:
        return ng
    ng = bpy.data.node_groups.new("glTF Material Output", "ShaderNodeTree")
    ng.interface.new_socket("Occlusion", in_out="INPUT", socket_type="NodeSocketFloat")
    ng.nodes.new("NodeGroupInput")
    return ng


def texture_import_settings(png, normal=False, high_quality=False):
    """Writes the .import next to a new texture: VRAM compressed with mipmaps, normal maps as RG. Godot's default for a new PNG has no mipmaps, and still screenshots don't show it. Run before godot_console --headless --import; kept if one with these
    settings exists."""
    imp = str(png) + ".import"
    if os.path.exists(imp):
        with open(imp) as f:
            if "compress/mode=2" in f.read():
                return imp
    with open(imp, "w", newline="\n") as f:
        f.write(f"""[remap]

importer="texture"
type="CompressedTexture2D"

[params]

compress/mode=2
compress/high_quality={"true" if high_quality else "false"}
compress/lossy_quality=0.7
compress/normal_map={1 if normal else 0}
mipmaps/generate=true
mipmaps/limit=-1
process/fix_alpha_border=true
detect_3d/compress_to=0
""")
    return imp


# ---------------------------------------------------------------- LODs

def make_lod(ob, tris, name=None, planar=0.0):
    """A decimated copy of the object (modifiers applied) to a triangle target, UVs kept. planar: first dissolve faces within this many degrees (for architecture).
    MultiMesh instances all use one LOD, so far versions go in separate meshes with visibility ranges. Returns the new object."""
    from . import sdf
    low = shapes.duplicate(ob, name or (ob.name + "_lod"))
    shapes.apply_modifiers(low)
    if planar:
        sdf.decimate_planar(low, planar)
    sdf.decimate(low, tris)
    return low


def make_far(ob, tris=None, name=None):
    """The far LOD, named <id>_far by the project's rule. Default target: a sixth of the triangles."""
    return make_lod(ob, tris or max(24, shapes.tri_count(ob) // 6), name or (ob.name + "_far"))


# ---------------------------------------------------------------- the kit's shared-material pieces

def kit_piece(objects, asset_id, out_dir, sway=0.0):
    """Exports objects as one village kit piece: joined into one mesh named `mesh`, material slots reduced to those in use, placeholder materials, vertex colours as they are. Like vk.Kit.export, for meshes built with
    lib; the objects may also come from vk and vc.to_object (join keeps both: parts without colours come out white). Slot names must be names in vk.SURFACES. If no Color attribute exists, a white one is added (the kit's shaders read COLOR). Returns the meta dict for kit.json: {"surfaces": [...], "tris": N}."""
    objs = objects if isinstance(objects, (list, tuple)) else [objects]
    piece = shapes.join(objs, "mesh")
    me = piece.data
    used = sorted(set(p.material_index for p in me.polygons))
    names = [me.materials[i].name for i in used]
    remap = {old: new for new, old in enumerate(used)}
    idx = [remap[p.material_index] for p in me.polygons]
    mats = [me.materials[i] for i in used]
    me.materials.clear()
    for m in mats:
        me.materials.append(m)
    me.polygons.foreach_set("material_index", idx)
    if "Color" not in me.color_attributes:
        col = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
        data = np.ones(len(me.vertices) * 4, np.float32)
        data[3::4] = sway
        col.data.foreach_set("color", data)
    me.color_attributes.active_color = me.color_attributes["Color"]
    me.color_attributes.render_color_index = list(me.color_attributes).index(me.color_attributes["Color"])
    path = os.path.join(out_dir, asset_id + ".glb")
    info = export_glb(piece, path, vertex_color="ACTIVE", tangents=True, materials="PLACEHOLDER", images="NONE")
    return {"surfaces": names, "tris": info["tris"]}


def contact_card(spots, name="contact", mat="pa_contact", dark=0.9, spread=2.4, z=0.009, segments=12):
    """premium props: contact darkening for a kit piece. spots: [(x, y, foot radius)]. A low ring per foot on the slot pa_contact (game/shaders/village/contact_shadow.gdshader multiplies it over the ground): vertex alpha is the darkness, fading to 0 at spread x the radius. 4 x segments triangles a foot; pass it to kit_piece with the other objects, after the report."""
    import math
    verts, faces, alpha = [], [], []
    for x, y, r in spots:
        i0 = len(verts)
        rings = [(r * 0.8, dark, z), (r * 1.22, dark * 0.62, z), (r * spread, 0.0, z * 0.6)]
        for rr, a, zz in rings:
            for k in range(segments):
                t = 2 * math.pi * k / segments
                verts.append((x + rr * math.cos(t), y + rr * math.sin(t), zz))
                alpha.append(a)
        for q in range(len(rings) - 1):
            for k in range(segments):
                k1 = (k + 1) % segments
                faces.append((i0 + q * segments + k, i0 + (q + 1) * segments + k, i0 + (q + 1) * segments + k1, i0 + q * segments + k1))
    ob = shapes.from_arrays(name, verts, faces, loop_uv=np.zeros((len(faces) * 4, 2), np.float32), mat=mat, part=name)
    col = ob.data.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
    data = np.ones(len(verts) * 4, np.float32)
    data[3::4] = np.array(alpha, np.float32)
    col.data.foreach_set("color", data)
    return ob


def write_kit_meta(meta, out_dir):
    """Merges per-asset entries into out_dir/kit.json (as vk.write_meta does)."""
    path = os.path.join(out_dir, "kit.json")
    old = {}
    if os.path.exists(path):
        with open(path) as f:
            old = json.load(f)
    old.update(meta)
    with open(path, "w", newline="\n") as f:
        json.dump(old, f, indent=1, sort_keys=True)
    return path


def to_godot(v):
    """Blender (x, y, z) Z-up to glTF and Godot (x, z, -y): for anchors in kit.json."""
    return [round(float(v[0]), 4), round(float(v[2]), 4), round(float(-v[1]), 4)]
