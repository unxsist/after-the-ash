"""Shared helpers for the sacred-site build scripts (art/blender/sites/).

Sculpted parts (the head, the echo bust) are signed distance fields evaluated with numpy on a dense
grid, meshed with OpenVDB (bundled with Blender) into a high-poly quad mesh, decimated into the game
mesh and baked (tangent-space normals plus a mask texture) high to low with Cycles.

Conventions follow art/blender/README.md: 1 unit = 1 m, Blender Z-up (exported as glTF Y-up), the
front of an asset faces Blender -Y (glTF / Godot +Z).

The whole site, in order (each `blender -b --python <script>`): art/tools/sacred_textures.py, site_head, site_crag,
site_stones, site_dais, site_growth, site_echo, site_roots (it walks over the head's field); then art/tools/site_godot.py
for the import settings of anything new, and `godot --headless --import`.
"""
import math
import os

import bmesh
import bpy
import numpy as np

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", "..", ".."))
MODELS = os.path.join(ROOT, "game", "assets", "models", "sites")
TEXTURES = os.path.join(ROOT, "game", "assets", "textures", "sites")
WORK = os.path.join(ROOT, "art", "work", "sites")


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


# ---------------------------------------------------------------- noise (vectorized)

class Noise:
    """Improved Perlin noise over (N, 3) float arrays, deterministic per seed."""

    GRAD = np.array([[1, 1, 0], [-1, 1, 0], [1, -1, 0], [-1, -1, 0], [1, 0, 1], [-1, 0, 1], [1, 0, -1],
                     [-1, 0, -1], [0, 1, 1], [0, -1, 1], [0, 1, -1], [0, -1, -1], [1, 1, 0], [-1, 1, 0],
                     [0, -1, 1], [0, -1, -1]], np.float32)

    def __init__(self, seed):
        p = np.random.RandomState(seed).permutation(256)
        self.perm = np.concatenate([p, p]).astype(np.int64)

    def perlin(self, p):
        p = np.asarray(p, np.float32)
        fl = np.floor(p)
        f = p - fl
        i = fl.astype(np.int64) & 255
        u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0)
        P = self.perm
        X, Y, Z = i[:, 0], i[:, 1], i[:, 2]
        A = P[X] + Y
        B = P[X + 1] + Y
        AA, AB, BA, BB = P[A] + Z, P[A + 1] + Z, P[B] + Z, P[B + 1] + Z
        x, y, z = f[:, 0], f[:, 1], f[:, 2]
        G = self.GRAD

        def g(h, dx, dy, dz):
            gv = G[P[h] & 15]
            return gv[:, 0] * dx + gv[:, 1] * dy + gv[:, 2] * dz

        ux, uy, uz = u[:, 0], u[:, 1], u[:, 2]
        x1, y1, z1 = x - 1.0, y - 1.0, z - 1.0
        a = g(AA, x, y, z)
        b = g(BA, x1, y, z)
        c = g(AB, x, y1, z)
        d = g(BB, x1, y1, z)
        e = g(AA + 1, x, y, z1)
        f_ = g(BA + 1, x1, y, z1)
        g_ = g(AB + 1, x, y1, z1)
        h = g(BB + 1, x1, y1, z1)
        l1 = a + ux * (b - a)
        l2 = c + ux * (d - c)
        l3 = e + ux * (f_ - e)
        l4 = g_ + ux * (h - g_)
        m1 = l1 + uy * (l2 - l1)
        m2 = l3 + uy * (l4 - l3)
        return m1 + uz * (m2 - m1)

    def fbm(self, p, octaves=4, lac=2.03, gain=0.5):
        p = np.asarray(p, np.float32)
        s = np.zeros(len(p), np.float32)
        amp = 1.0
        for o in range(octaves):
            s += self.perlin(p + o * 17.31) * amp
            p = p * lac
            amp *= gain
        return s

    def ridged(self, p, octaves=3, lac=2.1, gain=0.55):
        p = np.asarray(p, np.float32)
        s = np.zeros(len(p), np.float32)
        amp = 1.0
        for o in range(octaves):
            s += (1.0 - np.abs(self.perlin(p + o * 9.7))) ** 2 * amp
            p = p * lac
            amp *= gain
        return s


# ---------------------------------------------------------------- SDF primitives and operators

def length(v):
    return np.sqrt(np.einsum("ij,ij->i", v, v))


def ellipsoid(p, c, r):
    r = np.asarray(r, np.float32)
    q = (p - np.asarray(c, np.float32)) / r
    k0 = length(q)
    k1 = length(q / r)
    return k0 * (k0 - 1.0) / np.maximum(k1, 1e-6)


def sphere(p, c, r):
    return length(p - np.asarray(c, np.float32)) - r


def capsule(p, a, b, ra, rb=None):
    """Capsule from a to b with a radius going linearly from ra to rb."""
    rb = ra if rb is None else rb
    a = np.asarray(a, np.float32)
    ba = np.asarray(b, np.float32) - a
    pa = p - a
    t = np.clip(pa @ ba / float(ba @ ba), 0.0, 1.0)
    return length(pa - t[:, None] * ba) - (ra + (rb - ra) * t)


def box(p, c, half, r=0.0):
    q = np.abs(p - np.asarray(c, np.float32)) - (np.asarray(half, np.float32) - r)
    return length(np.maximum(q, 0.0)) + np.minimum(q.max(axis=1), 0.0) - r


def smin(a, b, k):
    if k <= 0:
        return np.minimum(a, b)
    h = np.clip(0.5 + 0.5 * (b - a) / k, 0.0, 1.0)
    return b + (a - b) * h - k * h * (1.0 - h)


def smax(a, b, k):
    return -smin(-a, -b, k)


def polyline2(u, v, pts):
    """Distance from 2D points (u, v) to a polyline, and the position along it (0..1)."""
    pts = np.asarray(pts, np.float32)
    seg = np.diff(pts, axis=0)
    seg_len = np.sqrt((seg ** 2).sum(axis=1))
    cum = np.concatenate([[0.0], np.cumsum(seg_len)])
    total = cum[-1]
    best = np.full(len(u), 1e9, np.float32)
    pos = np.zeros(len(u), np.float32)
    for i in range(len(seg)):
        ax, ay = pts[i]
        bx, by = seg[i]
        l2 = bx * bx + by * by
        t = np.clip(((u - ax) * bx + (v - ay) * by) / l2, 0.0, 1.0)
        dx = u - ax - t * bx
        dy = v - ay - t * by
        d = np.sqrt(dx * dx + dy * dy)
        closer = d < best
        best = np.where(closer, d, best)
        pos = np.where(closer, (cum[i] + t * seg_len[i]) / total, pos)
    return best, pos


def rot_matrix(axis, deg):
    a = math.radians(deg)
    c, s = math.cos(a), math.sin(a)
    x, y, z = axis
    return np.array([[c + x * x * (1 - c), x * y * (1 - c) - z * s, x * z * (1 - c) + y * s],
                     [y * x * (1 - c) + z * s, c + y * y * (1 - c), y * z * (1 - c) - x * s],
                     [z * x * (1 - c) - y * s, z * y * (1 - c) + x * s, c + z * z * (1 - c)]], np.float32)


# ---------------------------------------------------------------- meshing

def sdf_to_mesh(fn, lo, hi, h, slab=16):
    """Meshes the zero level of fn((N,3) world points) -> distances (m) over the box lo..hi with
    voxels of size h. Returns (verts (N,3), quads (M,4))."""
    import openvdb as vdb
    lo = np.asarray(lo, np.float32)
    n = np.ceil((np.asarray(hi, np.float32) - lo) / h).astype(int) + 1
    print(f"sdf grid {n.tolist()} = {n.prod() / 1e6:.1f} M voxels")
    grid = np.empty(n, np.float32)
    ys = lo[1] + np.arange(n[1], dtype=np.float32) * h
    zs = lo[2] + np.arange(n[2], dtype=np.float32) * h
    Y, Z = np.meshgrid(ys, zs, indexing="ij")
    for i0 in range(0, n[0], slab):
        i1 = min(i0 + slab, n[0])
        xs = lo[0] + np.arange(i0, i1, dtype=np.float32) * h
        X = np.repeat(xs[:, None, None], n[1], 1)
        X = np.repeat(X, n[2], 2)
        P = np.stack([X.ravel(), np.broadcast_to(Y, X.shape).ravel(), np.broadcast_to(Z, X.shape).ravel()], 1)
        grid[i0:i1] = fn(P).reshape(i1 - i0, n[1], n[2])
    g = vdb.FloatGrid(float(max(grid.max(), 1.0)))
    g.copyFromArray(np.clip(grid / h, -3.0, 3.0))
    del grid
    pts, quads = g.convertToQuads(0.0)
    verts = lo + pts.astype(np.float32) * h
    print(f"sdf mesh: {len(verts)} verts, {len(quads)} quads")
    return verts, quads


def mesh_object(name, verts, faces):
    me = bpy.data.meshes.new(name)
    nv = len(verts)
    faces = np.asarray(faces)
    nf = len(faces)
    per = faces.shape[1]
    me.vertices.add(nv)
    me.vertices.foreach_set("co", np.asarray(verts, np.float32).ravel())
    me.loops.add(nf * per)
    me.loops.foreach_set("vertex_index", faces.astype(np.int32).ravel())
    me.polygons.add(nf)
    me.polygons.foreach_set("loop_start", np.arange(0, nf * per, per, dtype=np.int32))
    me.update(calc_edges=True)
    me.validate()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def select_only(ob):
    for o in bpy.context.scene.objects:
        o.select_set(o == ob)
    bpy.context.view_layer.objects.active = ob


def apply_mod(ob, mod):
    select_only(ob)
    bpy.ops.object.modifier_apply(modifier=mod.name)


def tri_count(ob):
    return sum(len(p.vertices) - 2 for p in ob.data.polygons)


def decimate_copy(high, name, tris):
    low = high.copy()
    low.data = high.data.copy()
    low.name = name
    low.data.name = name
    bpy.context.scene.collection.objects.link(low)
    dec = low.modifiers.new("dec", "DECIMATE")
    dec.ratio = min(1.0, tris / max(tri_count(low), 1))
    apply_mod(low, dec)
    # The collapse ratio is approximate; trim to the budget.
    for _ in range(3):
        t = tri_count(low)
        if t <= tris:
            break
        dec = low.modifiers.new("dec", "DECIMATE")
        dec.ratio = tris / t * 0.995
        apply_mod(low, dec)
    low.data.polygons.foreach_set("use_smooth", [True] * len(low.data.polygons))
    return low


def triangulate(ob):
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.triangulate(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()


def smart_uv(ob, angle=60.0, margin=0.004, smooth_iters=0):
    """Smart UV project. With smooth_iters, the projection is done on a smoothed copy (a decimated
    sculpt has noisy face normals that shatter it into tiny islands) and copied back."""
    target = ob
    if smooth_iters:
        target = ob.copy()
        target.data = ob.data.copy()
        bpy.context.scene.collection.objects.link(target)
        mod = target.modifiers.new("smooth", "SMOOTH")
        mod.factor = 1.0
        mod.iterations = smooth_iters
        apply_mod(target, mod)
    select_only(target)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(angle), island_margin=margin, area_weight=0.6)
    bpy.ops.uv.select_all(action="SELECT")
    bpy.ops.uv.pack_islands(rotate=True, margin=margin, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")
    if target is not ob:
        uv = np.empty(len(target.data.loops) * 2, np.float32)
        target.data.uv_layers.active.data.foreach_get("uv", uv)
        layer = ob.data.uv_layers.active or ob.data.uv_layers.new(name="UVMap")
        layer.data.foreach_set("uv", uv)
        me = target.data
        bpy.data.objects.remove(target)
        bpy.data.meshes.remove(me)


def sdf_ao(fn, verts, normals, steps=(0.15, 0.4, 0.9, 1.8, 3.2), strength=1.0):
    """Ambient occlusion from a distance field: how much closer the surface is than expected when
    stepping out along the normal (1 = open, 0 = enclosed)."""
    occ = np.zeros(len(verts), np.float32)
    total = 0.0
    for i, s in enumerate(steps):
        w = 1.0 / (1.0 + i * 0.6)
        d = fn(verts + normals * s)
        occ += w * np.clip((s - d) / s, 0.0, 1.0)
        total += w
    return np.clip(1.0 - strength * occ / total, 0.0, 1.0)


def set_point_colors(ob, name, rgba):
    """Float colour attribute (per vertex) from an (N, 4) array."""
    me = ob.data
    if name in me.color_attributes:
        me.color_attributes.remove(me.color_attributes[name])
    a = me.color_attributes.new(name, "FLOAT_COLOR", "POINT")
    a.data.foreach_set("color", np.asarray(rgba, np.float32).ravel())
    return a


def vert_array(ob):
    v = np.empty(len(ob.data.vertices) * 3, np.float32)
    ob.data.vertices.foreach_get("co", v)
    return v.reshape(-1, 3)


def vert_normals(ob):
    v = np.empty(len(ob.data.vertices) * 3, np.float32)
    ob.data.vertices.foreach_get("normal", v)
    return v.reshape(-1, 3)


# ---------------------------------------------------------------- baking

def _bake_image(name, size, alpha=False):
    img = bpy.data.images.get(name)
    if img:
        bpy.data.images.remove(img)
    img = bpy.data.images.new(name, size, size, alpha=alpha, float_buffer=True)
    img.colorspace_settings.name = "Non-Color"
    return img


def _target_node(low, img):
    mat = low.data.materials[0]
    mat.use_nodes = True
    node = mat.node_tree.nodes.new("ShaderNodeTexImage")
    node.image = img
    mat.node_tree.nodes.active = node
    return mat, node


def _emit_material(high, attr):
    """High-poly material that emits a colour attribute (for EMIT bakes of masks)."""
    mat = bpy.data.materials.new("emit_" + attr)
    mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()
    out = nt.nodes.new("ShaderNodeOutputMaterial")
    em = nt.nodes.new("ShaderNodeEmission")
    ca = nt.nodes.new("ShaderNodeVertexColor")
    ca.layer_name = attr
    nt.links.new(ca.outputs["Color"], em.inputs["Color"])
    nt.links.new(em.outputs["Emission"], out.inputs["Surface"])
    high.data.materials.clear()
    high.data.materials.append(mat)


def bake_set(low, high, size, extrusion, ray, emit_attr=None, ao=True, ao_samples=48):
    """Bakes high -> low: a tangent normal map, optionally an EMIT bake of a high-poly colour
    attribute and ambient occlusion. Returns numpy float arrays (size, size, 4) per bake."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.render.bake.margin = 6
    scene.render.bake.target = "IMAGE_TEXTURES"
    scene.render.bake.use_selected_to_active = True
    scene.render.bake.cage_extrusion = extrusion
    scene.render.bake.max_ray_distance = ray
    scene.world = scene.world or bpy.data.worlds.new("w")
    if not low.data.materials:
        low.data.materials.append(bpy.data.materials.new("bake_low"))
    if not high.data.materials:
        high.data.materials.append(bpy.data.materials.new("bake_high"))
    for o in scene.objects:
        o.select_set(o in (low, high))
    bpy.context.view_layer.objects.active = low
    out = {}

    def run(kind, samples, **kw):
        img = _bake_image("bake_" + kind, size)
        mat, node = _target_node(low, img)
        scene.cycles.samples = samples
        bpy.ops.object.bake(type=kind, **kw)
        px = np.empty(size * size * 4, np.float32)
        img.pixels.foreach_get(px)
        mat.node_tree.nodes.remove(node)
        return px.reshape(size, size, 4)

    out["normal"] = run("NORMAL", 4, normal_space="TANGENT")
    if ao:
        out["ao"] = run("AO", ao_samples)
    for attr in ([emit_attr] if isinstance(emit_attr, str) else (emit_attr or [])):
        _emit_material(high, attr)
        out[attr] = run("EMIT", 1)
    return out


def save_png(path, px, mode="RGBA"):
    """Writes a float (H, W, 4) array (Blender's bottom-up row order) as an 8-bit PNG."""
    h, w = px.shape[:2]
    img = bpy.data.images.new(os.path.basename(path), w, h, alpha=(mode == "RGBA"))
    img.colorspace_settings.name = "Non-Color"
    img.pixels.foreach_set(np.clip(px, 0.0, 1.0).astype(np.float32).ravel())
    img.filepath_raw = path
    img.file_format = "PNG"
    os.makedirs(os.path.dirname(path), exist_ok=True)
    img.save()
    bpy.data.images.remove(img)
    print("wrote", path)


def dilate_unused(px, mask_alpha=None):
    """Bakes leave gaps between UV islands black; the margin covers mip levels near the islands."""
    return px


# ---------------------------------------------------------------- export

def export_glb(ob, asset_id, extra=()):
    os.makedirs(MODELS, exist_ok=True)
    for o in bpy.context.scene.objects:
        o.select_set(o == ob or o in extra)
    bpy.context.view_layer.objects.active = ob
    path = os.path.join(MODELS, asset_id + ".glb")
    bpy.ops.export_scene.gltf(
        filepath=path,
        export_format="GLB",
        use_selection=True,
        export_apply=True,
        export_yup=True,
        export_normals=True,
        export_tangents=False,
        export_texcoords=True,
        export_vertex_color="ACTIVE",
        export_all_vertex_colors=False,
        export_materials="EXPORT",
        export_image_format="NONE",
    )
    print(f"exported {path}: {tri_count(ob)} tris, dims {[round(d, 2) for d in ob.dimensions]}")
    return path


def to_godot(v):
    """Blender (x, y, z) Z-up -> glTF / Godot (x, z, -y)."""
    return [round(float(v[0]), 4), round(float(v[2]), 4), round(float(-v[1]), 4)]


# ---------------------------------------------------------------- quick looks (sculpt checks without the game)

def use_gpu():
    """Cycles on the RX card only (HIP); stays on the CPU where there is none."""
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    try:
        prefs = bpy.context.preferences.addons["cycles"].preferences
        prefs.compute_device_type = "HIP"
        prefs.get_devices()
        found = False
        for dev in prefs.devices:
            dev.use = dev.type == "HIP" and "RX" in dev.name
            found = found or dev.use
        scene.cycles.device = "GPU" if found else "CPU"
    except Exception as e:  # no HIP here: render on the CPU
        print("use_gpu:", e)
        scene.cycles.device = "CPU"


def preview_views(ob, base, views, size=(960, 720), samples=24, sun=(40.0, 0.0, 35.0)):
    """Clay renders of `ob`: views = [(name, camera position, look target, lens angle in degrees), ...]."""
    from mathutils import Vector
    scene = bpy.context.scene
    use_gpu()
    scene.cycles.samples = samples
    scene.cycles.use_denoising = True
    scene.render.resolution_x, scene.render.resolution_y = size
    scene.render.image_settings.file_format = "PNG"
    ob.data.polygons.foreach_set("use_smooth", [True] * len(ob.data.polygons))
    mat = bpy.data.materials.new("clay")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes["Principled BSDF"]
    bsdf.inputs["Base Color"].default_value = (0.52, 0.49, 0.44, 1)
    bsdf.inputs["Roughness"].default_value = 0.85
    ob.data.materials.clear()
    ob.data.materials.append(mat)
    world = bpy.data.worlds.new("w")
    world.use_nodes = True
    world.node_tree.nodes["Background"].inputs[0].default_value = (0.42, 0.5, 0.62, 1)
    world.node_tree.nodes["Background"].inputs[1].default_value = 0.55
    scene.world = world
    sun_ob = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun_ob.data.energy = 3.2
    sun_ob.data.angle = math.radians(6.0)
    sun_ob.rotation_euler = [math.radians(a) for a in sun]
    scene.collection.objects.link(sun_ob)
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    scene.collection.objects.link(cam)
    scene.camera = cam
    os.makedirs(os.path.dirname(os.path.abspath(base)), exist_ok=True)
    for name, pos, target, fov in views:
        cam.location = pos
        d = Vector(target) - Vector(pos)
        cam.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
        cam.data.angle = math.radians(fov)
        scene.render.filepath = os.path.abspath(f"{base}_{name}.png")
        bpy.ops.render.render(write_still=True)
        print("preview:", scene.render.filepath)


# ---------------------------------------------------------------- images as masks

def load_gray(path, blur_px=0):
    """A grayscale image as a float array [row, col] with row 0 at the BOTTOM (Blender's order)."""
    img = bpy.data.images.load(path)
    w, h = img.size
    px = np.empty(w * h * 4, np.float32)
    img.pixels.foreach_get(px)
    bpy.data.images.remove(img)
    g = px.reshape(h, w, 4)[..., :3].mean(-1)
    for _ in range(int(blur_px)):
        g = (g + np.roll(g, 1, 0) + np.roll(g, -1, 0) + np.roll(g, 1, 1) + np.roll(g, -1, 1)) / 5.0
    return g


def sample(img, u, v):
    """Bilinear sample of a [row, col] array at u, v in 0..1 (v = 0 at the bottom row); 0 outside."""
    h, w = img.shape
    x = u * (w - 1)
    y = v * (h - 1)
    inside = (u >= 0) & (u <= 1) & (v >= 0) & (v <= 1)
    x = np.clip(x, 0, w - 1.001)
    y = np.clip(y, 0, h - 1.001)
    x0 = np.floor(x).astype(np.int64)
    y0 = np.floor(y).astype(np.int64)
    tx = (x - x0).astype(np.float32)
    ty = (y - y0).astype(np.float32)
    a = img[y0, x0] * (1 - tx) + img[y0, x0 + 1] * tx
    b = img[y0 + 1, x0] * (1 - tx) + img[y0 + 1, x0 + 1] * tx
    return np.where(inside, a * (1 - ty) + b * ty, 0.0).astype(np.float32)


# ---------------------------------------------------------------- one sculpted asset, end to end

def build_asset(asset_id, sdf, masks, lo, hi, voxel, tris, bake, extrusion, ray, ao_steps=(0.05, 0.12, 0.3, 0.6),
                ao_strength=1.4, ground_ao=None, uv_angle=66.0, smooth_iters=25, keep_below=None, export=True):
    """sdf(P) -> metres; masks(P) -> (crack, glyph) arrays in 0..1. Writes <id>.glb, <id>_n.png and
    <id>_mask.png (R crack glow, G ambient occlusion, B cavity, A glyphs). Returns the low object."""
    import bmesh
    verts, quads = sdf_to_mesh(sdf, lo, hi, voxel)
    high = mesh_object("high", verts, quads)
    nrm = vert_normals(high)
    crack, glyph = masks(verts)
    ao = sdf_ao(sdf, verts, nrm, steps=ao_steps, strength=ao_strength)
    if ground_ao is not None:
        ao *= np.clip(ground_ao[0] + verts[:, 2] / ground_ao[1], 0.0, 1.0) ** 0.5
    e = ao_steps[1] * 1.5
    lap = np.zeros(len(verts), np.float32)
    for k in range(3):
        o = np.zeros(3, np.float32)
        o[k] = e
        lap += sdf(verts + o) + sdf(verts - o)
    cav = np.clip(lap / 6.0 / e * 2.5, 0.0, 1.0)
    one = np.ones_like(ao)
    set_point_colors(high, "mask_a", np.stack([crack, ao, cav, one], 1))
    set_point_colors(high, "mask_b", np.stack([glyph, glyph, glyph, one], 1))
    low = decimate_copy(high, "mesh", tris)
    if keep_below is not None:
        bm = bmesh.new()
        bm.from_mesh(low.data)
        bm.normal_update()
        dead = [fc for fc in bm.faces if fc.calc_center_median().z < keep_below and fc.normal.z < -0.7]
        bmesh.ops.delete(bm, geom=dead, context="FACES")
        bm.to_mesh(low.data)
        bm.free()
    triangulate(low)
    low.data.materials.append(bpy.data.materials.new("site_stone"))
    smart_uv(low, uv_angle, 0.004, smooth_iters=smooth_iters)
    baked = bake_set(low, high, bake, extrusion=extrusion, ray=ray, emit_attr=["mask_a", "mask_b"], ao=False)
    save_png(os.path.join(MODELS, asset_id + "_n.png"), baked["normal"], "RGB")
    a, b = baked["mask_a"], baked["mask_b"]
    save_png(os.path.join(MODELS, asset_id + "_mask.png"), np.stack([a[..., 0], a[..., 1], a[..., 2], b[..., 0]], -1))
    me = high.data
    bpy.data.objects.remove(high)
    bpy.data.meshes.remove(me)
    if export:
        export_glb(low, asset_id)
    return low
