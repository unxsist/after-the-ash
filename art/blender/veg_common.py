"""Shared helpers for the vegetation / rock / crystal build scripts.

Geometry is built in plain Python into a `Geo` (vertices with per-vertex normal, UV and colour,
faces with a material slot) and turned into one Blender object per asset, then exported as glb.
Blender is Z-up; the glTF exporter converts to Godot's Y-up. Origins sit at the base centre.

Vertex colour channels (read by the game shaders):
  R  wind bend weight: 0 at the trunk base, 1 at the branch tips
  G  flutter phase 0..1 (per leaf card / per branch)
  B  ambient occlusion (1 = open, 0 = deep inside the crown / crevice)
  A  leaf-card flutter weight (0 where the card is attached, 1 at its free edge); rocks: edge wear
"""
import math
import os
import random

import bpy
import bmesh
from mathutils import Matrix, Vector, noise

# mathutils.noise is seeded from the clock otherwise; a fixed seed keeps every build identical.
noise.seed_set(1)

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
MODELS = os.path.join(ROOT, "game", "assets", "models")


class Geo:
    def __init__(self, materials):
        self.materials = list(materials)
        self.co = []
        self.no = []
        self.uv = []
        self.col = []
        self.faces = []
        self.fmat = []

    def vert(self, co, no=(0, 0, 1), uv=(0, 0), col=(0, 0, 1, 1)):
        self.co.append(Vector(co))
        n = Vector(no)
        self.no.append(n.normalized() if n.length > 1e-9 else Vector((0, 0, 1)))
        self.uv.append(tuple(uv))
        self.col.append(tuple(col))
        return len(self.co) - 1

    def face(self, idx, mat=0):
        self.faces.append(tuple(idx))
        self.fmat.append(mat)

    def tri_count(self, mat=None):
        return sum(len(f) - 2 for f, m in zip(self.faces, self.fmat) if mat is None or m == mat)

    def extend(self, other, mat_map=None):
        base = len(self.co)
        self.co += other.co
        self.no += other.no
        self.uv += other.uv
        self.col += other.col
        for f, m in zip(other.faces, other.fmat):
            self.faces.append(tuple(i + base for i in f))
            self.fmat.append(mat_map[m] if mat_map else m)


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)


def make_material(name):
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    return m


def to_object(geo, name, flat=False):
    """Creates a mesh object from a Geo with custom normals, UVs and a float colour attribute."""
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in geo.co], [], geo.faces)
    me.validate(clean_customdata=False)
    for mname in geo.materials:
        me.materials.append(make_material(mname))
    me.polygons.foreach_set("material_index", geo.fmat)
    me.polygons.foreach_set("use_smooth", [not flat] * len(me.polygons))
    uvl = me.uv_layers.new(name="UVMap")
    col = me.color_attributes.new("Color", "FLOAT_COLOR", "POINT")
    for i, c in enumerate(geo.col):
        col.data[i].color = c
    me.color_attributes.active_color = col
    me.color_attributes.render_color_index = 0
    loops = me.loops
    for li, lp in enumerate(loops):
        uvl.data[li].uv = geo.uv[lp.vertex_index]
    if not flat:
        me.normals_split_custom_set_from_vertices([tuple(n) for n in geo.no])
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def export(ob, category, asset_id):
    out_dir = os.path.join(MODELS, category)
    os.makedirs(out_dir, exist_ok=True)
    for o in bpy.context.scene.objects:
        o.select_set(o == ob)
    bpy.context.view_layer.objects.active = ob
    path = os.path.join(out_dir, asset_id + ".glb")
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
    print(f"exported {path}: {sum(len(p.vertices) - 2 for p in ob.data.polygons)} tris")
    return path


# ---------------------------------------------------------------- math helpers

def lerp(a, b, t):
    return a + (b - a) * t


def smoothstep(e0, e1, x):
    t = max(0.0, min(1.0, (x - e0) / (e1 - e0)))
    return t * t * (3 - 2 * t)


def any_perp(v):
    a = Vector((0, 0, 1)) if abs(v.z) < 0.9 else Vector((1, 0, 0))
    return v.cross(a).normalized()


def rand_unit(rng):
    while True:
        v = Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), rng.uniform(-1, 1)))
        if 0.01 < v.length <= 1:
            return v.normalized()


def rot_about(v, axis, ang):
    return Matrix.Rotation(ang, 3, axis) @ v


# ---------------------------------------------------------------- tubes

def tube(geo, pts, radii, sides, mat, col_fn, uv_scale_v=1.0, u_tiles=1.0, v0=0.0,
         cap_end=False, frame0=None, radius_fn=None):
    """A generalized cylinder along `pts` with parallel-transported frames.
    col_fn(i, t) -> RGBA for ring i (t = 0..1 along the tube). radius_fn(i, angle, point) scales
    the radius around the ring (root buttresses, ridges). Returns the end frame."""
    n = len(pts)
    if n < 2:
        return None
    tangents = []
    for i in range(n):
        a = pts[max(i - 1, 0)]
        b = pts[min(i + 1, n - 1)]
        tangents.append((b - a).normalized())
    side = frame0 if frame0 is not None else any_perp(tangents[0])
    side = (side - tangents[0] * side.dot(tangents[0])).normalized()
    rings = []
    v = v0
    for i in range(n):
        t = tangents[i]
        if i > 0:
            # parallel transport
            prev = tangents[i - 1]
            axis = prev.cross(t)
            if axis.length > 1e-6:
                ang = prev.angle(t)
                side = rot_about(side, axis.normalized(), ang)
            side = (side - t * side.dot(t)).normalized()
            v += (pts[i] - pts[i - 1]).length / uv_scale_v
        up = t.cross(side)
        ring = []
        col = col_fn(i, i / (n - 1))
        for s in range(sides + 1):
            a = 2 * math.pi * s / sides
            d = side * math.cos(a) + up * math.sin(a)
            r = radii[i] * (radius_fn(i, a, pts[i]) if radius_fn else 1.0)
            # normals lean along the taper
            dr = (radii[max(i - 1, 0)] - radii[min(i + 1, n - 1)])
            seg = (pts[min(i + 1, n - 1)] - pts[max(i - 1, 0)]).length + 1e-6
            nrm = d + t * (dr / seg)
            ring.append(geo.vert(pts[i] + d * r, nrm, (s / sides * u_tiles, v), col))
        rings.append(ring)
    for i in range(n - 1):
        for s in range(sides):
            a, b = rings[i][s], rings[i][s + 1]
            c, d = rings[i + 1][s + 1], rings[i + 1][s]
            geo.face((a, b, c, d), mat)
    geo.last_ring = rings[-1]
    if cap_end:
        last = rings[-1]
        tip = geo.vert(pts[-1] + tangents[-1] * radii[-1] * 0.6, tangents[-1],
                       (0.5, v + radii[-1] / uv_scale_v), col_fn(n - 1, 1.0))
        for s in range(sides):
            geo.face((last[s], last[s + 1], tip), mat)
    return side


def buttress(lobes, strength, height, seed=0.0, ridges=0.0):
    """radius_fn for trunks: root lobes that fade out with height, plus optional bark ridges."""
    def f(i, a, p):
        h = max(p.z, 0.0)
        k = math.exp(-h / height)
        lobe = max(0.0, math.cos(lobes * a + seed)) ** 2 * 0.7 + max(0.0, math.cos((lobes - 1) * a + seed * 2.3)) ** 3 * 0.3
        r = 1.0 + strength * k * lobe
        if ridges:
            r *= 1.0 + ridges * math.sin(a * 7 + p.z * 0.8 + seed) * (0.4 + 0.6 * k)
        return r
    return f


def resample(pts, radii, step, min_pts=2):
    """Resamples a polyline to roughly `step` spacing (keeps the ends)."""
    total = sum((pts[i + 1] - pts[i]).length for i in range(len(pts) - 1))
    count = max(min_pts, int(math.ceil(total / step)) + 1)
    out_p, out_r = [], []
    acc = [0.0]
    for i in range(len(pts) - 1):
        acc.append(acc[-1] + (pts[i + 1] - pts[i]).length)
    j = 0
    for k in range(count):
        d = total * k / (count - 1)
        while j < len(pts) - 2 and acc[j + 1] < d:
            j += 1
        seg = acc[j + 1] - acc[j]
        t = 0 if seg < 1e-9 else (d - acc[j]) / seg
        out_p.append(pts[j].lerp(pts[j + 1], t))
        out_r.append(lerp(radii[j], radii[j + 1], t))
    return out_p, out_r
