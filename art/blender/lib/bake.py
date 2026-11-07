"""Baking: real geometry into maps. Cycles on the RX card (HIP), checked with numpy after every bake.

    from lib import bake
    maps = bake.bake_maps(low, [high], size=1024, maps=("normal", "ao", "curvature"), out_dir="art/work/jar", prefix="jar")
    # maps["normal"] = {"path": ..., "array": [row, col, 4] top row first, "check": {"ok": ..., "issues": [...]}}
    orm = bake.pack_orm(maps["ao"]["array"], roughness=0.85, metallic=0.0, path="art/work/jar/jar_orm.png")

`bpy.ops.object.bake` runs headless only in Cycles, and silently leaves results in memory unless saved: bake_maps handles that (a target image,
an active image node in every slot of the low poly, Non-Color data, explicit save) and restores the materials afterwards.

There's no bake type for curvature or masks: they go through Emission (bake_emit). Normal maps are tangent space OpenGL (+Y), as Godot
and glTF expect, MikkTSpace tangents.
"""
import math
import os

import bpy
import numpy as np

from . import compat, img, shapes

SOLID_MAP_KINDS = ("normal", "ao", "curvature", "edge", "cavity")


# ---------------------------------------------------------------- sanity checks

def check_map(kind, a, coverage_mask=None):
    """Numpy sanity of one bake ([row, col, 4]): catches the empty, flat and wrong ones. Returns {"ok", "issues", "mean", "std"}."""
    rgb = a[..., :3]
    mean = rgb.reshape(-1, 3).mean(0)
    std = rgb.reshape(-1, 3).std(0)
    issues = []
    if not np.isfinite(rgb).all():
        issues.append("contains NaN or infinity")
    if rgb.max() - rgb.min() < 1e-3:
        issues.append(f"flat image: every pixel is {mean.round(3).tolist()} (an empty bake? check ray distance and UVs)")
    if kind == "normal":
        # The background of an unfilled normal bake is black: judge the covered pixels
        cov = np.abs(rgb - np.array([0.5, 0.5, 1.0])).sum(-1) < 1.6
        m = rgb[cov].mean(0) if cov.any() else mean
        if abs(m[0] - 0.5) > 0.07 or abs(m[1] - 0.5) > 0.07 or m[2] < 0.75:
            issues.append(f"mean normal {m.round(3).tolist()}, expected about (0.5, 0.5, 1): wrong tangents, flipped faces or a ray distance problem")
        mean = m
    elif kind == "ao":
        cov = rgb[..., 0] > 0.002  # what's outside the UV islands stays black: judge the covered pixels
        m = float(rgb[cov, 0].mean()) if cov.any() else 0.0
        if m < 0.2:
            issues.append(f"mean AO {m:.2f}: mostly black, the low poly may be inside the high poly or the cage is too small")
        if m > 0.995:
            issues.append("AO is all white")
        mean = np.array([m, m, m])
    elif kind in ("curvature", "edge", "cavity"):
        if rgb.std() < 0.002:
            issues.append(f"{kind} has almost no variation")
    return {"ok": not issues, "issues": issues, "mean": mean.round(3).tolist(), "std": std.round(3).tolist()}


# ---------------------------------------------------------------- curvature

def curvature_attribute(ob, name="curvature", gain=4.0, smooth=1):
    """A per-vertex curvature colour attribute (grey): 0.5 is flat, above is convex (edges wear here), below is concave (dirt
    collects here). Computed from the mesh in numpy, so it needs a dense enough mesh or real bevels: bake it from the high poly. Returns the array."""
    me = ob.data
    n = len(me.vertices)
    co = np.empty(n * 3, np.float64)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    nor = np.empty(n * 3, np.float32)
    me.vertex_normals.foreach_get("vector", nor)
    nor = nor.reshape(-1, 3).astype(np.float64)
    ed = np.empty(len(me.edges) * 2, np.int32)
    me.edges.foreach_get("vertices", ed)
    ed = ed.reshape(-1, 2)
    a, b = ed[:, 0], ed[:, 1]
    d = co[a] - co[b]
    ln = np.maximum(np.linalg.norm(d, axis=1), 1e-9)
    ka = (nor[a] * d).sum(1) / ln   # convex: the neighbour lies below the tangent plane
    kb = (nor[b] * -d).sum(1) / ln
    acc = np.bincount(a, ka, n) + np.bincount(b, kb, n)
    cnt = np.maximum(np.bincount(a, minlength=n) + np.bincount(b, minlength=n), 1)
    k = acc / cnt
    for _ in range(smooth):
        s = np.bincount(a, k[b], n) + np.bincount(b, k[a], n)
        k = 0.5 * k + 0.5 * s / cnt
    v = np.clip(0.5 + 0.5 * k * gain, 0.0, 1.0)
    rgba = np.stack([v, v, v, np.ones(n)], 1).astype(np.float32)
    if name in me.color_attributes:
        me.color_attributes.remove(me.color_attributes[name])
    attr = me.color_attributes.new(name, "FLOAT_COLOR", "POINT")
    attr.data.foreach_set("color", rgba.ravel())
    return v


def masks_from_curvature(curv):
    """Edge wear and cavity masks from a curvature array in 0..1 ([row, col] or the first channel): returns (wear, cavity), both 0..1."""
    c = curv[..., 0] if curv.ndim == 3 else curv

    def ss(e0, e1, x):
        t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
        return t * t * (3 - 2 * t)

    return ss(0.55, 0.85, c), 1.0 - ss(0.15, 0.45, c)


# ---------------------------------------------------------------- shaders for Emission bakes

def emit_attribute_material(attr_name, name=None):
    """A material that emits a colour attribute (for EMIT bakes of masks stored on the high poly)."""
    m = bpy.data.materials.new(name or ("_emit_" + attr_name))
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    ca = nt.nodes.new("ShaderNodeVertexColor")
    ca.layer_name = attr_name
    nt.links.new(ca.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return m


def emit_bevel_edge_material(radius=0.01, gain=3.0, samples=8):
    """An edge mask without dense geometry: how much the Bevel shader node's rounded normal differs from the true normal, through Emission.
    White on edges (convex and concave alike). radius in metres. Cycles only."""
    m = bpy.data.materials.new("_emit_bevel")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    bv = nt.nodes.new("ShaderNodeBevel")
    bv.samples = samples
    bv.inputs["Radius"].default_value = radius
    geo = nt.nodes.new("ShaderNodeNewGeometry")
    dot = nt.nodes.new("ShaderNodeVectorMath")
    dot.operation = "DOT_PRODUCT"
    nt.links.new(bv.outputs["Normal"], dot.inputs[0])
    nt.links.new(geo.outputs["Normal"], dot.inputs[1])
    inv = nt.nodes.new("ShaderNodeMath")
    inv.operation = "SUBTRACT"
    inv.inputs[0].default_value = 1.0
    nt.links.new(dot.outputs["Value"], inv.inputs[1])
    mul = nt.nodes.new("ShaderNodeMath")
    mul.operation = "MULTIPLY"
    mul.use_clamp = True
    mul.inputs[1].default_value = gain
    nt.links.new(inv.outputs["Value"], mul.inputs[0])
    nt.links.new(mul.outputs["Value"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    return m


# ---------------------------------------------------------------- the bake engine

def _prepare_scene(gpu=True):
    sc = bpy.context.scene
    device = compat.setup_hip(sc, gpu)
    sc.cycles.use_denoising = False
    sc.world = sc.world or bpy.data.worlds.new("_bake_world")
    bk = sc.render.bake
    bk.target = "IMAGE_TEXTURES"
    return sc, device


def _target(low, name, size):
    """A float target image, hooked up as the active image node in every slot of the low poly. Returns (image, undo list)."""
    im = bpy.data.images.get(name)
    if im:
        bpy.data.images.remove(im)
    im = bpy.data.images.new(name, size, size, alpha=True, float_buffer=True)
    im.colorspace_settings.name = "Non-Color"
    me = low.data
    if not me.materials:
        me.materials.append(bpy.data.materials.new("_bake_low"))
    undo = []
    for slot in range(len(me.materials)):
        m = me.materials[slot]
        if m is None:
            m = bpy.data.materials.new("_bake_low")
            me.materials[slot] = m
        m.use_nodes = True
        node = m.node_tree.nodes.new("ShaderNodeTexImage")
        node.image = im
        prev = m.node_tree.nodes.active
        m.node_tree.nodes.active = node
        undo.append((m, node, prev))
    return im, undo


def _undo_target(undo):
    for m, node, prev in undo:
        m.node_tree.nodes.remove(node)
        if prev:
            m.node_tree.nodes.active = prev


def _read(im):
    w, h = im.size
    a = np.empty(w * h * 4, np.float32)
    im.pixels.foreach_get(a)
    return a.reshape(h, w, 4)[::-1].copy()


def bake_one(low, highs, kind, size, samples, extrusion, ray, margin=16, cage=None, pass_filter=None, high_materials=None, normal_space="TANGENT"):
    """One Cycles bake onto `low` from `highs` (or from itself when highs is empty). kind is a Blender bake type: NORMAL, AO, EMIT,
    ROUGHNESS, DIFFUSE... high_materials temporarily replaces the materials on the sources (for EMIT). Returns [row, col, 4], top row first."""
    sc = bpy.context.scene
    sc.cycles.samples = samples
    im, undo = _target(low, f"_bake_{kind.lower()}_{size}", size)
    highs = highs or []
    srcs = highs if highs else [low]
    saved = []
    if high_materials is not None:
        for o in srcs:
            saved.append((o.data, list(o.data.materials), [p.material_index for p in o.data.polygons]))
            o.data.materials.clear()
            o.data.materials.append(high_materials)
    # With the low poly baking from itself under an emit material, its target nodes must live on that material too
    extra = None
    if high_materials is not None and not highs:
        node = high_materials.node_tree.nodes.new("ShaderNodeTexImage")
        node.image = im
        high_materials.node_tree.nodes.active = node
        extra = node
    compat.select_only(list(highs) + [low], active=low)
    kw = {"type": kind, "use_selected_to_active": bool(highs), "margin": margin, "margin_type": "EXTEND", "use_clear": True, "target": "IMAGE_TEXTURES"}
    if highs:
        kw.update(cage_extrusion=extrusion, max_ray_distance=ray)
        if cage:
            kw.update(use_cage=True, cage_object=cage.name)
    if kind == "NORMAL":
        kw.update(normal_space=normal_space, normal_r="POS_X", normal_g="POS_Y", normal_b="POS_Z")
    if pass_filter:
        kw["pass_filter"] = pass_filter
    res = bpy.ops.object.bake(**kw)
    if res != {"FINISHED"}:
        raise RuntimeError(f"bake {kind} returned {res}")
    a = _read(im)
    if extra:
        high_materials.node_tree.nodes.remove(extra)
    for me, mats, idx in saved:
        me.materials.clear()
        for m in mats:
            me.materials.append(m)
        me.polygons.foreach_set("material_index", idx)
    _undo_target(undo)
    bpy.data.images.remove(im)
    return a


def make_cage(low, extrusion, name=None):
    """A copy of the low poly pushed out along its smooth normals: for hard edges, a cage avoids seams in the normal bake. Hide it from the render;
    pass it as cage= to bake_maps and delete it after."""
    c = shapes.duplicate(low, name or (low.name + "_cage"))
    shapes.apply_modifiers(c)
    me = c.data
    n = np.empty(len(me.vertices) * 3, np.float32)
    me.vertex_normals.foreach_get("vector", n)
    v = shapes.verts_of(c) + n.reshape(-1, 3).astype(np.float64) * extrusion
    shapes.set_verts(c, v)
    c.hide_render = True
    return c


def bake_maps(low, highs=None, size=1024, maps=("normal", "ao"), out_dir=None, prefix=None, ao_samples=64, extrusion=None, ray=None, margin=16, cage=None, gpu=True,
              bevel_radius=None, ground_ao=True):
    """Bakes high-to-low maps and saves them as 8-bit PNGs. Returns {map: {"path", "array", "check"}}. Maps:
       normal     tangent-space OpenGL (needs highs)
       ao         ambient occlusion from the high poly (and a ground plane when ground_ao)
       curvature  signed: 0.5 flat, above convex, below concave, from the high poly's vertices through Emission
       edge       edge mask from the Bevel shader node, through Emission (no dense mesh needed; set bevel_radius in metres)
       cavity     concave part of the curvature (white in crevices)
    extrusion (cage extrusion, default 1.5% of the size) and ray (max ray distance, default 3 x extrusion) in metres; margin in pixels (EXTEND).
    Every bake is checked (check_map); a failed check is printed with what to look at."""
    sc, device = _prepare_scene(gpu)
    highs = [o for o in (highs or []) if o]
    prefix = prefix or low.name
    lo, hi = shapes.bounds(low)
    size_m = max(hi - lo)
    extrusion = extrusion if extrusion is not None else size_m * 0.015
    ray = ray if ray is not None else extrusion * 3.0
    out = {}
    ground = None
    if ground_ao and "ao" in maps:
        ground = shapes.from_arrays("_bake_ground", [(-1e3, -1e3, 0), (1e3, -1e3, 0), (1e3, 1e3, 0), (-1e3, 1e3, 0)], [(0, 1, 2, 3)], smooth=False)
        ground.data.materials.append(bpy.data.materials.new("_bake_ground_m"))

    def keep(name, a):
        chk = check_map(name, a)
        path = None
        if out_dir:
            path = os.path.join(out_dir, f"{prefix}_{name}.png")
            img.save(path, a[..., :3])
        out[name] = {"path": path, "array": a, "check": chk}
        print(f"bake {prefix} {name}: {'ok' if chk['ok'] else 'PROBLEM ' + '; '.join(chk['issues'])}  mean {chk['mean']} ({device})")

    try:
        srcs = highs or [low]
        if "normal" in maps:
            if not highs:
                raise ValueError("a normal bake needs a high poly")
            keep("normal", bake_one(low, highs, "NORMAL", size, 1, extrusion, ray, margin, cage))
        if "ao" in maps:
            keep("ao", bake_one(low, highs, "AO", size, ao_samples, extrusion, ray, margin, cage))
        if "curvature" in maps or "cavity" in maps:
            for o in srcs:
                curvature_attribute(o, "curvature")
            em = emit_attribute_material("curvature")
            c = bake_one(low, highs, "EMIT", size, 1, extrusion, ray, margin, cage, high_materials=em)
            bpy.data.materials.remove(em)
            if "curvature" in maps:
                keep("curvature", c)
            if "cavity" in maps:
                _, cav = masks_from_curvature(c)
                keep("cavity", np.stack([cav, cav, cav, np.ones_like(cav)], -1).astype(np.float32))
        if "edge" in maps:
            em = emit_bevel_edge_material(bevel_radius if bevel_radius else size_m * 0.01)
            keep("edge", bake_one(low, highs, "EMIT", size, 16, extrusion, ray, margin, cage, high_materials=em))
            bpy.data.materials.remove(em)
    finally:
        if ground:
            shapes.remove(ground)
    return out


# ---------------------------------------------------------------- projecting tiling textures into a unique map

def uv_coords(low, source_uv, size=1024, margin=16, gpu=True):
    """For every texel of the low poly's active UVs, its coordinates in another UV layer (say metres). A float map [row, col, 2]: with sample_tiled it projects a tiling swatch or a band into the unique
    albedo, with no second UV in the export."""
    _prepare_scene(gpu)
    m = bpy.data.materials.new("_emit_uv")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    uvn = nt.nodes.new("ShaderNodeUVMap")
    uvn.uv_map = source_uv
    nt.links.new(uvn.outputs["UV"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    a = bake_one(low, None, "EMIT", size, 1, 0.0, 0.0, margin, high_materials=m)
    bpy.data.materials.remove(m)
    return a[..., :2].copy()


def sample_tiled(tex, coords, tile=(1.0, 1.0), offset=(0.0, 0.0)):
    """Bilinear lookup of a tiling image ([row, col, c], top row first) at UV-like coordinates in metres (v up): tile = metres per image repeat, one number or (u, v). Returns [row, col, c]."""
    h, w = tex.shape[:2]
    tu, tv = (tile, tile) if not hasattr(tile, "__len__") else tile
    x = ((coords[..., 0] + offset[0]) / tu % 1.0) * w
    y = ((1.0 - (coords[..., 1] + offset[1]) / tv) % 1.0) * h
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    fx = (x - x0)[..., None]
    fy = (y - y0)[..., None]
    x0, x1 = x0 % w, (x0 + 1) % w
    y0, y1 = y0 % h, (y0 + 1) % h
    t = tex if tex.ndim == 3 else tex[..., None]
    out = (t[y0, x0] * (1 - fx) * (1 - fy) + t[y0, x1] * fx * (1 - fy) + t[y1, x0] * (1 - fx) * fy + t[y1, x1] * fx * fy)
    return out.astype(np.float32)


def attr_mask(low, attr, size=1024, margin=16, gpu=True, blur=1.0):
    """A float attribute on the low poly (a face or point attribute, like the "chipped" flag of shapes.chip_at) baked into a mask [row, col] in 0..1."""
    _prepare_scene(gpu)
    m = bpy.data.materials.new("_emit_attr")
    m.use_nodes = True
    nt = m.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    at = nt.nodes.new("ShaderNodeAttribute")
    at.attribute_name = attr
    nt.links.new(at.outputs["Fac"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    a = bake_one(low, None, "EMIT", size, 4, 0.0, 0.0, margin, high_materials=m)
    bpy.data.materials.remove(m)
    g = a[..., 0]
    return img.blur(g, blur, wrap=False) if blur else g


# ---------------------------------------------------------------- packing and vertex colours

def pack_orm(ao, roughness=0.85, metallic=0.0, path=None):
    """ORM: R = AO, G = roughness, B = metallic (glTF reads occlusion from R, metallic-roughness from B and G, so one image serves both).
    Each is an array ([row, col] or [row, col, n]) or a constant; everything on this asset list is dielectric, so metallic is 0. Returns [row, col, 3]."""
    arrays = [a for a in (ao, roughness, metallic) if hasattr(a, "shape")]
    if not arrays:
        raise ValueError("pack_orm needs at least one array")
    h, w = arrays[0].shape[:2]

    def chan(x):
        if hasattr(x, "shape"):
            return x[..., 0] if x.ndim == 3 else x
        return np.full((h, w), float(x), np.float32)

    orm = np.stack([chan(ao), chan(roughness), chan(metallic)], -1).astype(np.float32)
    if path:
        img.save(path, orm)
    return orm


def vertex_ao(ob, samples=64, name="Color", tint=(1.0, 1.0, 1.0), sway=0.0, ground=True, gpu=True, strength=1.0, floor=0.35):
    """Bakes AO into a vertex colour attribute, the kit's convention (RGB = tint x AO, A = sway): cheap and resolution-independent. ground adds a
    temporary ground plane at z = 0, so the base darkens where it meets the earth. tint: one colour, or an (N, 3) array per vertex for parts of different tints; sway: a number or an array. floor: no vertex goes darker: a corner buried in a neighbouring stone would otherwise paint its whole face black (vertex colours are interpolated across faces, and the village shader multiplies its sky light by them). Returns the AO per vertex in 0..1."""
    sc, device = _prepare_scene(gpu)
    sc.cycles.samples = samples
    me = ob.data
    if "_ao" in me.color_attributes:
        me.color_attributes.remove(me.color_attributes["_ao"])
    attr = me.color_attributes.new("_ao", "FLOAT_COLOR", "POINT")
    me.color_attributes.active_color = attr
    if not me.materials:
        me.materials.append(bpy.data.materials.new("_bake_low"))
    for m in me.materials:
        if m:
            m.use_nodes = True
    g = None
    if ground:
        g = shapes.from_arrays("_bake_ground", [(-1e3, -1e3, 0), (1e3, -1e3, 0), (1e3, 1e3, 0), (-1e3, 1e3, 0)], [(0, 1, 2, 3)], smooth=False)
        g.data.materials.append(bpy.data.materials.new("_bake_ground_m"))
    compat.select_only(ob)
    sc.render.bake.target = "VERTEX_COLORS"
    try:
        res = bpy.ops.object.bake(type="AO", use_selected_to_active=False, target="VERTEX_COLORS", margin=0)
    finally:
        sc.render.bake.target = "IMAGE_TEXTURES"
        if g:
            shapes.remove(g)
    if res != {"FINISHED"}:
        raise RuntimeError(f"vertex AO bake returned {res}")
    n = len(me.vertices)
    rgba = np.empty(n * 4, np.float32)
    attr = me.color_attributes["_ao"]
    attr.data.foreach_get("color", rgba)
    ao = rgba.reshape(-1, 4)[:, 0].astype(np.float32)
    ao = np.maximum(1.0 - np.clip((1.0 - ao) * strength, 0.0, 1.0), floor)
    me.color_attributes.remove(attr)
    if name in me.color_attributes:
        me.color_attributes.remove(me.color_attributes[name])
    col = me.color_attributes.new(name, "FLOAT_COLOR", "POINT")
    t = np.broadcast_to(np.asarray(tint, np.float32), (n, 3))
    out = np.concatenate([t * ao[:, None], np.broadcast_to(np.asarray(sway, np.float32), (n,))[:, None]], 1).astype(np.float32)
    col.data.foreach_set("color", out.ravel())
    me.color_attributes.active_color = col
    me.color_attributes.render_color_index = list(me.color_attributes).index(col)
    return ao
