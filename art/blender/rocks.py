"""Rocks: two boulders, two medium rocks and a cliff chunk.

blender -b --python art/blender/rocks.py [-- id ...]

Each rock starts as a dense icosphere that is fractured by flattening it against random planes (the
flat faces of split stone), rounded a little so the breaks read as worn bevels, then weathered with
fractal and ridged noise (pits and cracks). That high-poly shape is decimated to the game mesh, and
its detail is baked into a tangent-space normal map (<id>_n.png). Vertex colours carry baked ambient
occlusion (B) and convexity for edge wear (A).
"""
import math
import os
import random
import sys

sys.path.insert(0, os.path.dirname(__file__))
import bmesh  # noqa: E402
import bpy  # noqa: E402
from mathutils import Vector, noise  # noqa: E402

import veg_common as vc  # noqa: E402

BAKE_SIZE = 1024


def fracture(bm, rng, cuts, depth_range, up_bias=0.0, horizontal=0.0, hardness=1.0):
    planes = []
    for _ in range(cuts):
        n = vc.rand_unit(rng)
        if horizontal:
            n.z *= (1 - horizontal)
            n.normalize()
        n.z += up_bias * abs(n.z)
        n.normalize()
        planes.append((n, rng.uniform(*depth_range)))
    for v in bm.verts:
        for n, k in planes:
            d = v.co.dot(n) - k
            if d > 0:
                v.co -= n * d * hardness
    return planes


def weather(bm, rng, seed, amp, freq, crack_amp, crack_freq, strata=None):
    off = Vector((seed * 3.7, seed * 1.3, seed * 5.1))
    bm.normal_update()
    moves = []
    for v in bm.verts:
        p = v.co * freq + off
        f = noise.fractal(p, 0.6, 2.1, 5, noise_basis="PERLIN_ORIGINAL")
        r = noise.ridged_multi_fractal(v.co * crack_freq + off * 2, 0.9, 2.2, 3, 1.0, 2.0,
                                       noise_basis="VORONOI_F2F1")
        d = f * amp - max(0.0, r - 1.1) * crack_amp
        if strata:
            # sedimentary layers of uneven thickness (gently dipping), each recessed by its own
            # amount, with a notch at every bedding joint
            h, a = strata
            z = v.co.z + v.co.x * 0.12 + noise.noise(Vector((v.co.x * 0.15, v.co.y * 0.15, seed))) * h * 0.4
            layer, frac = bed(z, h, seed)
            rec = layer_recess(layer, seed) + 0.35 * smooth_edge(frac) ** 2
            horiz = Vector((v.normal.x, v.normal.y, 0)).length
            d -= rec * a * horiz ** 1.5
        moves.append(v.normal * d)
    for v, m in zip(bm.verts, moves):
        v.co += m


_beds = {}


def bed(z, h, seed):
    """Layer index and position inside it, for beds of random thickness (0.35h .. 2.2h)."""
    key = (h, seed)
    if key not in _beds:
        r = random.Random(int(seed) * 31 + 7)
        bounds = [-50.0]
        while bounds[-1] < 50:
            bounds.append(bounds[-1] + h * (0.35 + 1.85 * r.random() ** 2))
        _beds[key] = bounds
    b = _beds[key]
    lo, hi = 0, len(b) - 1
    while hi - lo > 1:
        mid = (lo + hi) // 2
        if b[mid] <= z:
            lo = mid
        else:
            hi = mid
    return lo, (z - b[lo]) / (b[hi] - b[lo])


def layer_recess(layer, seed):
    r = random.Random(layer * 7919 + int(seed) * 104729)
    return r.random() ** 1.5


def smooth_edge(f):
    """1 near a layer boundary, 0 in the middle: bevels the ledges."""
    return max(0.0, 1 - min(f, 1 - f) / 0.12)


def boxify(bm, power):
    """Superellipsoid-ish: pushes a sphere toward a box on the horizontal axes."""
    for v in bm.verts:
        x, y = v.co.x, v.co.y
        v.co.x = math.copysign(abs(x) ** power, x)
        v.co.y = math.copysign(abs(y) ** power, y)


def smooth(bm, factor, repeat):
    for _ in range(repeat):
        bmesh.ops.smooth_vert(bm, verts=bm.verts, factor=factor, use_axis_x=True, use_axis_y=True,
                              use_axis_z=True)


def make_obj(bm, name):
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def apply_mod(ob, mod):
    bpy.context.view_layer.objects.active = ob
    for o in bpy.context.scene.objects:
        o.select_set(o == ob)
    bpy.ops.object.modifier_apply(modifier=mod.name)


def convexity(me):
    bm = bmesh.new()
    bm.from_mesh(me)
    bm.normal_update()
    vals = []
    for v in bm.verts:
        acc = 0.0
        for e in v.link_edges:
            o = e.other_vert(v)
            d = v.co - o.co
            if d.length > 1e-6:
                acc += v.normal.dot(d.normalized())
        vals.append(acc / max(1, len(v.link_edges)))
    bm.free()
    return vals


def bake(low, high, asset_id, size):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = 64
    scene.render.bake.margin = 8
    # material with the bake target image
    img = bpy.data.images.new(asset_id + "_n", BAKE_SIZE, BAKE_SIZE, alpha=False, float_buffer=False)
    img.colorspace_settings.name = "Non-Color"
    mat = low.data.materials[0]
    mat.use_nodes = True
    node = mat.node_tree.nodes.new("ShaderNodeTexImage")
    node.image = img
    mat.node_tree.nodes.active = node
    for o in scene.objects:
        o.select_set(o in (low, high))
    bpy.context.view_layer.objects.active = low
    scene.render.bake.target = "IMAGE_TEXTURES"
    bpy.ops.object.bake(type="NORMAL", use_selected_to_active=True, cage_extrusion=size * 0.04,
                        max_ray_distance=size * 0.12, normal_space="TANGENT")
    out = os.path.join(vc.MODELS, "rocks", asset_id + "_n.png")
    img.filepath_raw = out
    img.file_format = "PNG"
    img.save()
    mat.node_tree.nodes.remove(node)
    # ambient occlusion into a temporary colour attribute
    ao_attr = low.data.color_attributes.new("AO", "FLOAT_COLOR", "POINT")
    low.data.color_attributes.active_color = ao_attr
    for o in scene.objects:
        o.select_set(o == low)
    high.hide_render = True
    scene.render.bake.target = "VERTEX_COLORS"
    scene.world = scene.world or bpy.data.worlds.new("w")
    bpy.ops.object.bake(type="AO", use_selected_to_active=False)
    return [c.color[0] for c in ao_attr.data]


def hull_base(rng, scale, n_pts, box=0.0, flat=0.0):
    """Convex hull of random points in an ellipsoid (or a box when box > 0): a faceted stone."""
    bm = bmesh.new()
    for _ in range(n_pts):
        v = vc.rand_unit(rng)
        if box:
            m = max(abs(v.x), abs(v.y), abs(v.z) * 0.8)
            v = v.lerp(v / m, box)
        v *= rng.uniform(0.82, 1.0)
        bm.verts.new((v.x * scale[0], v.y * scale[1], v.z * scale[2]))
    res = bmesh.ops.convex_hull(bm, input=list(bm.verts))
    bmesh.ops.delete(bm, geom=[g for g in res["geom_interior"] if isinstance(g, bmesh.types.BMVert)],
                     context="VERTS")
    if flat:
        # a flatter underside so it sits on the ground
        zmin = min(v.co.z for v in bm.verts)
        for v in bm.verts:
            if v.co.z < zmin + flat * scale[2]:
                v.co.z = zmin + flat * scale[2] - (zmin + flat * scale[2] - v.co.z) * 0.3
    return bm


def remesh(bm, voxel):
    ob = make_obj(bm, "tmp")
    bm.free()
    mod = ob.modifiers.new("remesh", "REMESH")
    mod.mode = "VOXEL"
    mod.voxel_size = voxel
    apply_mod(ob, mod)
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    me = ob.data
    bpy.data.objects.remove(ob)
    bpy.data.meshes.remove(me)
    return bm


def block(rng, half):
    """A jittered box hull: mostly flat faces with slightly skewed edges."""
    bm = bmesh.new()
    for sx in (-1, 1):
        for sy in (-1, 1):
            for sz in (-1, 1):
                j = Vector((rng.uniform(-0.18, 0.08), rng.uniform(-0.18, 0.08), rng.uniform(-0.1, 0.05)))
                bm.verts.new(((sx * (1 + j.x)) * half[0], (sy * (1 + j.y)) * half[1], (sz * (1 + j.z)) * half[2]))
    for _ in range(5):
        v = vc.rand_unit(rng)
        m = max(abs(v.x), abs(v.y), abs(v.z))
        v = v / m * rng.uniform(0.85, 1.0)
        bm.verts.new((v.x * half[0], v.y * half[1], v.z * half[2]))
    res = bmesh.ops.convex_hull(bm, input=list(bm.verts))
    bmesh.ops.delete(bm, geom=[g for g in res["geom_interior"] if isinstance(g, bmesh.types.BMVert)],
                     context="VERTS")
    return bm


def stacked_base(rng, width, depth, height, beds):
    """Faceted slabs stacked into a butte: a union of convex hulls (the voxel remesh merges them)."""
    bm = bmesh.new()
    z = 0.0
    thick = [rng.uniform(0.5, 1.6) for _ in range(beds)]
    k = height / sum(thick)
    cx = cy = 0.0
    for i, t in enumerate(thick):
        t *= k
        f = 1.0 - 0.3 * (i / beds) ** 1.5
        cx += rng.uniform(-0.3, 0.3)
        cy += rng.uniform(-0.2, 0.2)
        # one or two blocks per bed (a vertical joint splits some beds)
        parts = 2 if rng.random() < 0.45 else 1
        for p_i in range(parts):
            w = width * f * rng.uniform(0.85, 1.1) / (1.4 if parts == 2 else 1)
            d = depth * f * rng.uniform(0.85, 1.1)
            ox = cx + (0 if parts == 1 else (p_i - 0.5) * width * f * 0.32)
            slab = block(rng, (w / 2, d / 2, t / 2 + 0.3))
            for v in slab.verts:
                v.co += Vector((ox, cy, z + t / 2))
            tmp = bpy.data.meshes.new("slab")
            slab.to_mesh(tmp)
            slab.free()
            bm.from_mesh(tmp)
            bpy.data.meshes.remove(tmp)
        z += t
    for v in bm.verts:
        v.co.z -= height / 2
    return bm


def rock(asset_id, seed, scale, n_pts, tris, amp=0.05, freq=0.9, crack_amp=0.05, crack_freq=1.4,
         rounding=(0.5, 4), strata=None, bury=0.12, box=0.0, flat=0.15, warp=0.12, res=80,
         beds=0):
    rng = random.Random(seed)
    size = max(scale)
    if beds:
        bm = stacked_base(rng, scale[0] * 2, scale[1] * 2, scale[2] * 2, beds)
    else:
        bm = hull_base(rng, scale, n_pts, box=box, flat=flat)
    bm = remesh(bm, size * 2 / res)
    # large-scale warp so faces aren't perfectly planar
    off = Vector((seed * 0.37, seed * 0.11, seed * 0.53))
    for v in bm.verts:
        v.co += noise.noise_vector(v.co / size * 0.9 + off) * size * warp
    smooth(bm, rounding[0], rounding[1])
    weather(bm, rng, seed, amp * size, freq / size, crack_amp * size, crack_freq / size,
            strata=strata)
    smooth(bm, 0.2, 1)
    zmin = min(v.co.z for v in bm.verts)
    for v in bm.verts:
        v.co.z -= zmin + bury * scale[2] * 2
    high = make_obj(bm, "high")
    bm.free()
    # low poly
    low = high.copy()
    low.data = high.data.copy()
    low.name = "mesh"
    bpy.context.scene.collection.objects.link(low)
    dec = low.modifiers.new("dec", "DECIMATE")
    dec.ratio = tris / sum(len(p.vertices) - 2 for p in low.data.polygons)
    apply_mod(low, dec)
    # smooth shading, UVs
    low.data.polygons.foreach_set("use_smooth", [True] * len(low.data.polygons))
    low.data.materials.append(vc.make_material("rock"))
    bpy.context.view_layer.objects.active = low
    for o in bpy.context.scene.objects:
        o.select_set(o == low)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(55), island_margin=0.01)
    bpy.ops.object.mode_set(mode="OBJECT")
    ao = bake(low, high, asset_id, size)
    conv = convexity(low.data)
    col = low.data.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
    for i, c in enumerate(col.data):
        a = max(0.0, min(1.0, 0.5 + conv[i] * 6.0))
        c.color = (0.0, 0.0, max(0.15, min(1.0, ao[i] * 1.1)), a)
    low.data.color_attributes.active_color = col
    low.data.color_attributes.remove(low.data.color_attributes["AO"])
    low.data.color_attributes.active_color = low.data.color_attributes["Color"]
    bpy.data.objects.remove(high)
    print(f"{asset_id}: {sum(len(p.vertices) - 2 for p in low.data.polygons)} tris, size {[round(d, 2) for d in low.dimensions]}")
    vc.export(low, "rocks", asset_id)
    for o in list(bpy.data.objects):
        bpy.data.objects.remove(o)


def rock_boulder_round():
    rock("rock_boulder_round", 201, (2.5, 2.1, 1.9), n_pts=22, tris=2900, rounding=(0.5, 6),
         amp=0.04, crack_amp=0.05)


def rock_boulder_flat():
    rock("rock_boulder_flat", 211, (2.8, 2.2, 1.2), n_pts=18, tris=2900, rounding=(0.5, 4),
         strata=(0.45, 0.05), flat=0.25)


def rock_medium_a():
    rock("rock_medium_a", 223, (0.8, 0.65, 0.55), n_pts=16, tris=1600, rounding=(0.5, 4))


def rock_medium_b():
    rock("rock_medium_b", 227, (0.6, 0.5, 0.75), n_pts=12, tris=1600, rounding=(0.5, 3),
         crack_amp=0.07)


def rock_cliff():
    rock("rock_cliff", 233, (3.6, 2.6, 5.2), n_pts=0, tris=2950, beds=8, rounding=(0.45, 2),
         amp=0.025, crack_amp=0.05, strata=(0.35, 0.05), bury=0.03, warp=0.06, res=120)


# The boulders and medium rocks are now SDF sculpts (rocks_sdf.py, same ids); their old builders stay
# here for reference. Only the retired stacked-slab cliff is still built by this script.
BUILDERS = {
    "rock_cliff": rock_cliff,
}

if __name__ == "__main__":
    argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    for name in argv or BUILDERS:
        vc.reset()  # fresh data per asset, so names (and files) don't depend on build order
        BUILDERS[name]()
