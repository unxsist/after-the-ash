"""Expressive modelling helpers: build from profiles, sweeps, planes and units, never from raw primitives.

Every builder returns a Blender mesh object linked to the scene, in metres, with UVs in METRES (the kit convention: the
village shaders scale them per material; uv.to_trim() maps them into a trim strip), and takes:
    name    object name
    mat     material slot name (a kit slot like "clay", or your own), see set_material()
    part    part name for the geometry report (stored as ob["part"]; default: the object name)
    seed    deterministic per-instance randomness; the same seed always gives the same mesh

Conventions: Blender Z-up, 1 unit = 1 m, the asset's origin at its base centre, fronts face +Y for village pieces.
Order of operations for a hard part (report.md): shape (taper, bend, lattice_jitter) -> cut (chip_edges, planar_slice) ->
bevel_stack -> snap_to_ground. Variation comes from the seed; one deliberate asymmetry per asset.
"""
import math
import random

import bmesh
import bpy
import numpy as np
from mathutils import Matrix, Vector

from . import compat, uv
from .sdf import Noise, voronoi

AXES = {"X": 0, "Y": 1, "Z": 2}


# ---------------------------------------------------------------- objects and materials

def set_material(ob, name, color=None):
    """Puts one material slot named `name` on the object and assigns every face to it (kit slots are matched by name).
    color: an optional viewport/preview base colour (linear RGB)."""
    m = bpy.data.materials.get(name) or bpy.data.materials.new(name)
    if color is not None:
        m.diffuse_color = (*color, 1.0)
    me = ob.data
    me.materials.clear()
    me.materials.append(m)
    if len(me.polygons):
        me.polygons.foreach_set("material_index", [0] * len(me.polygons))
    return m


def from_arrays(name, verts, faces, loop_uv=None, mat=None, part=None, smooth=True):
    """A mesh object from vertices and faces (mixed sizes allowed). loop_uv: one (u, v) per face corner, in face order."""
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(map(float, v)) for v in verts], [], [tuple(int(i) for i in f) for f in faces])
    me.update()
    if loop_uv is not None and len(loop_uv):
        compat.set_uv_data_mesh(me, np.asarray(loop_uv, np.float32))
    if smooth:
        me.shade_smooth()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob["part"] = part or name
    if mat:
        set_material(ob, mat)
    return ob


def apply_transform(ob):
    """Bakes location, rotation and scale into the mesh (bevel widths are anisotropic otherwise). Keeps the object at the origin."""
    if ob.data.users > 1:
        ob.data = ob.data.copy()
    ob.data.transform(ob.matrix_world)
    ob.matrix_world = Matrix.Identity(4)
    ob.data.update()
    return ob


def apply_modifiers(ob):
    """Applies all modifiers, in order."""
    for m in list(ob.modifiers):
        compat.apply_modifier(ob, m.name)
    return ob


def join(objects, name=None, part=None):
    """Joins objects into one (modifiers applied, world transforms baked, material slots merged). The first is kept. A part without a colour attribute that another part has comes out white with alpha 0 (Blender's join would make it black)."""
    objects = [o for o in objects if o]
    for o in objects:
        apply_modifiers(o)
        apply_transform(o)
    colours = {}
    for o in objects:
        for ca in o.data.color_attributes:
            colours.setdefault(ca.name, (ca.data_type, ca.domain))
    for cname, (dtype, domain) in colours.items():
        for o in objects:
            if cname not in o.data.color_attributes:
                ca = o.data.color_attributes.new(cname, dtype, domain)
                fill = np.ones(len(ca.data) * 4, np.float32)
                fill[3::4] = 0.0
                ca.data.foreach_set("color", fill)
    base = objects[0]
    if len(objects) > 1:
        compat.select_only(objects, active=base)
        bpy.ops.object.join()
    if name:
        base.name = name
        base.data.name = name
    if part or name:
        base["part"] = part or name
    return base


def duplicate(ob, name=None):
    """A linked-to-scene deep copy of a mesh object. Given a name, it's also its own part for the report."""
    d = ob.copy()
    d.data = ob.data.copy()
    d.name = name or (ob.name + "_copy")
    if name:
        d["part"] = name
    bpy.context.scene.collection.objects.link(d)
    return d


def remove(ob):
    """Deletes the object, and its mesh if nothing else uses it."""
    me = ob.data
    bpy.data.objects.remove(ob)
    if me.users == 0:
        bpy.data.meshes.remove(me)


def tri_count(ob):
    """Triangles in the evaluated mesh (with modifiers)."""
    dg = bpy.context.evaluated_depsgraph_get()
    e = ob.evaluated_get(dg)
    me = e.to_mesh()
    me.calc_loop_triangles()
    n = len(me.loop_triangles)
    e.to_mesh_clear()
    return n


def bounds(objs):
    """World-space (min, max) Vectors over objects' evaluated meshes."""
    objs = objs if isinstance(objs, (list, tuple)) else [objs]
    lo = np.array([1e9] * 3)
    hi = -lo
    dg = bpy.context.evaluated_depsgraph_get()
    for o in objs:
        e = o.evaluated_get(dg)
        me = e.to_mesh()
        if len(me.vertices):
            a = np.empty(len(me.vertices) * 3, np.float64)
            me.vertices.foreach_get("co", a)
            a = a.reshape(-1, 3)
            m = np.array(o.matrix_world)
            a = a @ m[:3, :3].T + m[:3, 3]
            lo = np.minimum(lo, a.min(0))
            hi = np.maximum(hi, a.max(0))
        e.to_mesh_clear()
    return Vector(lo), Vector(hi)


def verts_of(ob):
    """The base mesh's vertices as an (N, 3) float64 array, object space."""
    a = np.empty(len(ob.data.vertices) * 3, np.float64)
    ob.data.vertices.foreach_get("co", a)
    return a.reshape(-1, 3)


def set_verts(ob, a):
    """Writes an (N, 3) array back to the base mesh."""
    ob.data.vertices.foreach_set("co", np.asarray(a, np.float32).ravel())
    ob.data.update()


# ---------------------------------------------------------------- profiles

def smooth_polyline(points, subdiv=3, closed=False):
    """Catmull-Rom resampling of a 2D or 3D polyline through its points. Duplicate a point in the list to keep a corner."""
    p = [np.asarray(q, np.float64) for q in points]
    n = len(p)
    if n < 3 or subdiv <= 0:
        return [tuple(q) for q in p]
    out = []
    count = n if closed else n - 1
    for i in range(count):
        p1, p2 = p[i], p[(i + 1) % n]
        p0 = p[(i - 1) % n] if (closed or i > 0) else p1
        p3 = p[(i + 2) % n] if (closed or i + 2 < n) else p2
        if np.allclose(p1, p2):
            continue
        for k in range(subdiv):
            t = k / subdiv
            t2, t3 = t * t, t * t * t
            q = 0.5 * ((2 * p1) + (-p0 + p2) * t + (2 * p0 - 5 * p1 + 4 * p2 - p3) * t2 + (-p0 + 3 * p1 - 3 * p2 + p3) * t3)
            out.append(tuple(q))
    if not closed:
        out.append(tuple(p[-1]))
    return out


def circle_section(r, n=8, wobble=0.0, seed=0):
    """A CCW circular section [(x, y)] for sweep()."""
    rng = random.Random(seed)
    return [(r * (1 + rng.uniform(-wobble, wobble)) * math.cos(2 * math.pi * i / n),
             r * (1 + rng.uniform(-wobble, wobble)) * math.sin(2 * math.pi * i / n)) for i in range(n)]


def rect_section(w, h, chamfer=0.0):
    """A CCW rectangular section, with chamfered corners when chamfer > 0."""
    x, y = w / 2, h / 2
    c = min(chamfer, min(x, y) * 0.95)
    if c <= 0:
        return [(-x, -y), (x, -y), (x, y), (-x, y)]
    return [(-x + c, -y), (x - c, -y), (x, -y + c), (x, y - c), (x - c, y), (-x + c, y), (-x, y - c), (-x, -y + c)]


# ---------------------------------------------------------------- lathe

def lathe(profile, segments=32, name="lathe", mat=None, part=None, seed=0, subdiv=0, wobble=0.0, wobble_freq=1.0,
          lean=0.0, lean_dir=0.0, rim=0.0, rim_band=0.08, close_bottom=True, close_top=False, center=(0, 0, 0)):
    """Surface of revolution around Z from a 2D profile [(r, z)] that runs bottom to top on the outside (and may fold back
    down the inside for a lip). Rings with r = 0 become a pole.
      wobble       radial wobble as a fraction of the radius (0.02-0.04 for hand-thrown): low-frequency noise around and up
      wobble_freq  how many wobbles per revolution, roughly
      lean         degrees of lean toward lean_dir (degrees around Z)
      rim          height variation (m) of the top rim_band metres (an uneven lip)
      subdiv       Catmull-Rom subdivisions of the profile
    UVs: u = metres around at the widest radius, v = metres along the profile. Faces point outward."""
    pts = smooth_polyline(profile, subdiv) if subdiv else [tuple(p) for p in profile]
    pts = [(max(r, 0.0), z) for r, z in pts]
    n = len(pts)
    seg = max(3, int(segments))
    nz = Noise(seed)
    rmax = max(r for r, _ in pts)
    zmax = max(z for _, z in pts)
    arc = np.zeros(n)
    for i in range(1, n):
        arc[i] = arc[i - 1] + math.hypot(pts[i][0] - pts[i - 1][0], pts[i][1] - pts[i - 1][1])
    verts, ring_ids = [], []
    ang = np.linspace(0, 2 * math.pi, seg, endpoint=False)
    for i, (r, z) in enumerate(pts):
        if r < 1e-6:
            ring_ids.append([len(verts)])
            verts.append((0.0, 0.0, z))
            continue
        P = np.stack([np.cos(ang) * wobble_freq * 0.8, np.sin(ang) * wobble_freq * 0.8, np.full(seg, z * 2.0 + 0.3)], 1)
        rr = r * (1.0 + wobble * nz.fbm(P, 2))
        zz = np.full(seg, z, np.float64)
        if rim > 0.0:
            w = max(0.0, min(1.0, (z - (zmax - rim_band)) / max(rim_band, 1e-6)))
            Q = np.stack([np.cos(ang) * 1.1 + 7.0, np.sin(ang) * 1.1, np.zeros(seg)], 1)
            zz = zz + rim * w * nz.fbm(Q, 2) * 1.6
        ids = []
        for j in range(seg):
            ids.append(len(verts))
            verts.append((rr[j] * math.cos(ang[j]), rr[j] * math.sin(ang[j]), float(zz[j])))
        ring_ids.append(ids)
    faces, luv = [], []
    circ = 2 * math.pi * rmax

    def uv(i, j):
        return (circ * j / seg, float(arc[i]))

    for i in range(n - 1):
        a, b = ring_ids[i], ring_ids[i + 1]
        if len(a) == 1 and len(b) == 1:
            continue
        for j in range(seg):
            j1 = (j + 1) % seg
            if len(a) == 1:  # bottom pole
                faces.append((a[0], b[j], b[j1]))
                luv += [uv(i, j + 0.5), uv(i + 1, j), uv(i + 1, j + 1)]
            elif len(b) == 1:  # top pole
                faces.append((a[j], a[j1], b[0]))
                luv += [uv(i, j), uv(i, j + 1), uv(i + 1, j + 0.5)]
            else:
                faces.append((a[j], a[j1], b[j1], b[j]))
                luv += [uv(i, j), uv(i, j + 1), uv(i + 1, j + 1), uv(i + 1, j)]
    if close_bottom and len(ring_ids[0]) > 1:
        c = len(verts)
        verts.append((0.0, 0.0, pts[0][1]))
        for j in range(seg):
            j1 = (j + 1) % seg
            faces.append((c, ring_ids[0][j1], ring_ids[0][j]))
            luv += [(0.0, 0.0), (pts[0][0] * math.cos(ang[j1]), pts[0][0] * math.sin(ang[j1])),
                    (pts[0][0] * math.cos(ang[j]), pts[0][0] * math.sin(ang[j]))]
    if close_top and len(ring_ids[-1]) > 1:
        c = len(verts)
        verts.append((0.0, 0.0, pts[-1][1]))
        for j in range(seg):
            j1 = (j + 1) % seg
            faces.append((c, ring_ids[-1][j], ring_ids[-1][j1]))
            luv += [(0.0, 0.0), (pts[-1][0] * math.cos(ang[j]), pts[-1][0] * math.sin(ang[j])),
                    (pts[-1][0] * math.cos(ang[j1]), pts[-1][0] * math.sin(ang[j1]))]
    v = np.array(verts, np.float64)
    if lean:
        k = math.tan(math.radians(lean))
        d = math.radians(lean_dir)
        v[:, 0] += k * math.cos(d) * v[:, 2]
        v[:, 1] += k * math.sin(d) * v[:, 2]
    v += np.asarray(center, np.float64)
    return from_arrays(name, v, faces, luv, mat, part)


# ---------------------------------------------------------------- sweep and bridges

def _frames(path, closed=False, up=None):
    """Parallel-transported frames along a polyline: (tangent, side, up) per point."""
    p = np.asarray(path, np.float64)
    n = len(p)
    tan = np.zeros_like(p)
    for i in range(n):
        a = p[(i - 1) % n] if (closed or i > 0) else p[i]
        b = p[(i + 1) % n] if (closed or i < n - 1) else p[i]
        d = b - a
        tan[i] = d / max(np.linalg.norm(d), 1e-9)
    ref = np.asarray(up if up is not None else ((0, 0, 1) if abs(tan[0][2]) < 0.9 else (1, 0, 0)), np.float64)
    side = np.cross(ref, tan[0])  # (tan, side, up) is right-handed and up stays near ref
    side /= max(np.linalg.norm(side), 1e-9)
    sides = [side]
    for i in range(1, n):
        s = sides[-1] - tan[i] * np.dot(sides[-1], tan[i])
        l = np.linalg.norm(s)
        s = s / l if l > 1e-9 else sides[-1]
        sides.append(s)
    sides = np.array(sides)
    ups = np.cross(tan, sides)
    return tan, sides, ups


def sweep(section, path, scale=None, twist=None, name="sweep", mat=None, part=None, closed_path=False, cap_start=True,
          cap_end=True, up=None, path_subdiv=0):
    """Sweeps a closed CCW 2D section [(x, y)] along a 3D path. scale(t) -> number or (sx, sy), twist(t) -> radians, t = 0..1
    by arc length. UVs: u = metres around the section, v = metres along the path (the kit's wood grain runs along v; use
    uv.to_trim(along="v") for a trim strip). Returns a closed, outward-facing mesh object when capped."""
    pts = smooth_polyline(path, path_subdiv, closed_path) if path_subdiv else [tuple(p) for p in path]
    P = np.asarray(pts, np.float64)
    n, m = len(P), len(section)
    tan, side, upv = _frames(P, closed_path, up)
    seg_len = np.linalg.norm(np.diff(P, axis=0), axis=1) if n > 1 else np.zeros(0)
    arc = np.concatenate([[0.0], np.cumsum(seg_len)])
    total = max(arc[-1], 1e-9)
    if closed_path:
        total += np.linalg.norm(P[0] - P[-1])
    S = np.asarray(section, np.float64)
    perim = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.roll(S, -1, 0) - S, axis=1))])
    verts = []
    for i in range(n):
        t = arc[i] / total
        q = S.copy()
        if twist is not None:
            a = twist(t)
            c, s = math.cos(a), math.sin(a)
            q = np.stack([q[:, 0] * c - q[:, 1] * s, q[:, 0] * s + q[:, 1] * c], 1)
        if scale is not None:
            k = scale(t)
            k = (k, k) if not hasattr(k, "__len__") else k
            q = q * np.asarray(k, np.float64)
        verts.append(P[i] + q[:, 0:1] * side[i] + q[:, 1:2] * upv[i])
    V = np.concatenate(verts, 0)
    faces, luv = [], []
    rows = n if closed_path else n - 1
    for i in range(rows):
        i1 = (i + 1) % n
        vb = arc[i1] if i1 else total
        for j in range(m):
            j1 = (j + 1) % m
            faces.append((i * m + j, i * m + j1, i1 * m + j1, i1 * m + j))
            luv += [(perim[j], arc[i]), (perim[j + 1], arc[i]), (perim[j + 1], vb), (perim[j], vb)]
    extra = []
    if not closed_path:
        for which, ring, on in ((0, 0, cap_start), (1, n - 1, cap_end)):
            if not on:
                continue
            c = len(V) + len(extra)
            extra.append(V[ring * m:(ring + 1) * m].mean(0))
            for j in range(m):
                j1 = (j + 1) % m
                f = (c, ring * m + j1, ring * m + j) if which == 0 else (c, ring * m + j, ring * m + j1)
                faces.append(f)
                a, b = S[f[1] - ring * m], S[f[2] - ring * m]
                luv += [(0.0, 0.0), tuple(a), tuple(b)]
    if extra:
        V = np.concatenate([V, np.array(extra)], 0)
    return from_arrays(name, V, faces, luv, mat, part)


def bridge_loops(loops, name="bridge", mat=None, part=None, closed_loops=True, cap_start=False, cap_end=False):
    """A skin through a list of vertex loops of equal length (3D points). Loops run CCW seen from the loop-to-next-loop
    direction's end. UVs: u = metres along the loop, v = metres from loop to loop. Use it to loft shapes that are neither a
    lathe nor a sweep (a stone that changes section, a carved neck)."""
    L = [np.asarray(l, np.float64) for l in loops]
    m = len(L[0])
    if any(len(l) != m for l in L):
        raise ValueError("bridge_loops: loops must have the same number of points")
    V = np.concatenate(L, 0)
    faces, luv = [], []
    last = m if closed_loops else m - 1
    vcum = [0.0]
    for i in range(1, len(L)):
        vcum.append(vcum[-1] + float(np.linalg.norm(L[i] - L[i - 1], axis=1).mean()))
    for i in range(len(L) - 1):
        ucum = 0.0
        for j in range(last):
            j1 = (j + 1) % m
            du = float(np.linalg.norm(L[i][j1] - L[i][j]))
            faces.append((i * m + j, i * m + j1, (i + 1) * m + j1, (i + 1) * m + j))
            luv += [(ucum, vcum[i]), (ucum + du, vcum[i]), (ucum + du, vcum[i + 1]), (ucum, vcum[i + 1])]
            ucum += du
    if cap_start and closed_loops:
        faces.append(tuple(reversed(range(m))))
        luv += [(0.0, 0.0)] * m
    if cap_end and closed_loops:
        k = (len(L) - 1) * m
        faces.append(tuple(k + j for j in range(m)))
        luv += [(0.0, 0.0)] * m
    return from_arrays(name, V, faces, luv, mat, part)


# ---------------------------------------------------------------- planar cuts and hull rocks

def planar_slice(ob, planes, fill=True):
    """Cuts the mesh with planes [(point, normal)]: removes what lies on the normal's side and caps the hole. The chiseled
    alternative to noise. Works on the base mesh in local coordinates; returns ob."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    for co, no in planes:
        geom = list(bm.verts) + list(bm.edges) + list(bm.faces)
        res = bmesh.ops.bisect_plane(bm, geom=geom, plane_co=tuple(co), plane_no=tuple(no), clear_outer=True, dist=1e-5)
        if fill:
            cut = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
            if cut:
                bmesh.ops.holes_fill(bm, edges=cut, sides=0)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return ob


def random_planes(size, count, seed=0, depth=(0.08, 0.28), up_bias=0.0, center=(0, 0, 0)):
    """Random cutting planes for planar_slice on something of half-size `size`. depth: how far in from the bounding
    ellipsoid each plane sits, as a fraction. up_bias > 0 favours upward-facing cuts (leaves the base alone)."""
    rng = random.Random(seed)
    out = []
    s = np.asarray(size, np.float64)
    c = np.asarray(center, np.float64)
    for _ in range(count):
        v = np.array([rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1) + up_bias])
        v /= max(np.linalg.norm(v), 1e-9)
        d = 1.0 - rng.uniform(*depth)
        co = c + v * s * d
        no = v / np.maximum(s, 1e-6)  # normal of the ellipsoid at that point
        no /= np.linalg.norm(no)
        out.append((co, no))
    return out


def hull_rock(size=(1.0, 1.0, 1.0), points=24, cuts=6, seed=0, name="rock", mat=None, part=None, flat_base=True,
              cut_depth=(0.08, 0.25)):
    """A chiseled rock (Infinigen's boulder idea): the convex hull of random points, then planar cuts. size = full extents in
    metres, base at z = 0 when flat_base. Comes out faceted with hard planes: bevel_stack() it, or displace() lightly."""
    rng = random.Random(seed)
    hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
    bm = bmesh.new()
    for _ in range(points):
        v = np.array([rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1)])
        v /= max(np.linalg.norm(v), 1e-9)
        k = rng.uniform(0.82, 1.0)
        bm.verts.new((v[0] * hx * k, v[1] * hy * k, v[2] * hz * k + hz))
    res = bmesh.ops.convex_hull(bm, input=bm.verts)
    bmesh.ops.delete(bm, geom=list(set(res["geom_unused"] + res["geom_interior"])), context="VERTS")
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob["part"] = part or name
    planes = random_planes((hx, hy, hz), cuts, seed + 1, cut_depth, center=(0, 0, hz))
    if flat_base:
        planes.append(((0, 0, hz * 0.08), (0, 0, -1)))
    planar_slice(ob, planes)
    if flat_base:
        v = verts_of(ob)
        v[:, 2] -= v[:, 2].min()
        set_verts(ob, v)
    if mat:
        set_material(ob, mat)
    me.shade_flat()
    uv.box_metres(ob)
    return ob


# ---------------------------------------------------------------- chips

def _cutter(center, size, rng, flat=0.5, count=10):
    """A small hull-shaped flake: its verts as a list. Planar faces, so the bite looks like a conchoidal break."""
    pts = []
    rot = Matrix.Rotation(rng.uniform(0, 6.28), 3, Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1) + 1e-3)).normalized())
    for _ in range(count):
        v = Vector((rng.gauss(0, 1), rng.gauss(0, 1), rng.gauss(0, 1) * flat)).normalized() * size * rng.uniform(0.75, 1.1)
        pts.append(Vector(center) + rot @ v)
    return pts


def _is_closed(me):
    bm = bmesh.new()
    bm.from_mesh(me)
    ok = all(len(e.link_faces) == 2 for e in bm.edges) and len(bm.faces) > 0
    bm.free()
    return ok


def _absorb_chip_faces(ob, chip_mat):
    """The Boolean transferred the cutter's material onto the broken faces: note them in a face attribute "chipped" and give them the neighbouring slot."""
    me = ob.data
    idx = next((i for i, m in enumerate(me.materials) if m == chip_mat), None)
    n = len(me.polygons)
    if "chipped" in me.attributes:
        flags = np.empty(n, np.float32)
        me.attributes["chipped"].data.foreach_get("value", flags)
    else:
        flags = np.zeros(n, np.float32)
        me.attributes.new("chipped", "FLOAT", "FACE")
    if idx is not None:
        mi = np.empty(n, np.int32)
        me.polygons.foreach_get("material_index", mi)
        flags = np.where(mi == idx, 1.0, flags).astype(np.float32)
        mi = np.where(mi == idx, 0, np.where(mi > idx, mi - 1, mi))
        me.materials.pop(index=idx)
        me.polygons.foreach_set("material_index", mi)
    me.attributes["chipped"].data.foreach_set("value", flags)
    me.update()


def chip_at(ob, centers, sizes=0.02, seed=0, solver="EXACT", flat=0.5, normals=None):
    """Bites hull-shaped flakes out of the mesh at the given points (object space) with Booleans, one at a time: overlapping
    cutters in one Boolean can wipe the whole mesh. For story chips: a chip on the rim you decided on. sizes: one radius or a list.
    A cut that would leave the mesh open or empty is undone and doesn't count. The broken faces are flagged in a float face attribute "chipped"
    (1 = broken), for bake.attr_mask: paint them with pale raw clay or fresh stone. Returns the number of chips made. The mesh has to be closed. Keep them few: 1-10.
    normals: one outward direction per chip: the bite then comes from outside, a wide shallow scoop across the edge (a spall), instead of a flake centred on the point."""
    rng = random.Random(seed)
    centers = list(centers)
    sizes = sizes if hasattr(sizes, "__len__") else [sizes] * len(centers)
    made = 0
    was_closed = _is_closed(ob.data)
    for i, (c, s) in enumerate(zip(centers, sizes)):
        bm = bmesh.new()
        if normals is not None:
            r = s * 1.7
            pts = _cutter(Vector(c) + Vector(normals[i]) * s * 0.75, r, rng, 1.0, 20)  # (a hull of random points reaches about 0.75 of their radius)
        else:
            pts = _cutter(c, s, rng, flat)
        vs = [bm.verts.new(p) for p in pts]
        res = bmesh.ops.convex_hull(bm, input=vs)
        bmesh.ops.delete(bm, geom=list(set(res["geom_unused"] + res["geom_interior"])), context="VERTS")
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        me = bpy.data.meshes.new("_cutter")
        bm.to_mesh(me)
        bm.free()
        cutter = bpy.data.objects.new("_cutter", me)
        bpy.context.scene.collection.objects.link(cutter)
        cutter.matrix_world = ob.matrix_world
        keep = ob.data.copy()
        chip_mat = bpy.data.materials.get("_chip") or bpy.data.materials.new("_chip")
        me.materials.append(chip_mat)
        if not ob.data.materials:
            ob.data.materials.append(bpy.data.materials.get("_part") or bpy.data.materials.new("_part"))
        mod = ob.modifiers.new("chip", "BOOLEAN")
        mod.operation = "DIFFERENCE"
        mod.solver = compat.bool_solver(solver)
        mod.object = cutter
        mod.material_mode = "TRANSFER"
        compat.apply_modifier(ob, mod.name)
        bpy.data.objects.remove(cutter)
        bpy.data.meshes.remove(me)
        _absorb_chip_faces(ob, chip_mat)
        cleanup(ob)
        bad = len(ob.data.polygons) == 0 or len(ob.data.polygons) < len(keep.polygons) * 0.5 or (was_closed and not _is_closed(ob.data))
        if bad:
            old = ob.data
            ob.data = keep
            bpy.data.meshes.remove(old)
            print(f"shapes.chip_at: a cut at {tuple(round(x, 3) for x in c)} broke the mesh; undone")
        else:
            bpy.data.meshes.remove(keep)
            made += 1
    return made


def convex_edges(ob, min_angle=25.0):
    """Convex edges of a mesh sharper than min_angle degrees: [(midpoint Vector, length, angle in degrees, outward direction Vector)]."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    out = []
    lim = math.radians(min_angle)
    for e in bm.edges:
        if len(e.link_faces) == 2:
            a = e.calc_face_angle_signed(0.0)
            if a > lim:
                n = (e.link_faces[0].normal + e.link_faces[1].normal).normalized()
                out.append(((e.verts[0].co + e.verts[1].co) / 2, e.calc_length(), math.degrees(a), n.copy()))
    bm.free()
    return out


def chip_edges(ob, count=5, size=0.02, seed=0, min_angle=25.0, where=None, size_jitter=0.5, solver="EXACT"):
    """Chips along convex edges: picks `count` random spots on edges sharper than min_angle (longer edges likelier), optionally
    filtered by where(point) -> bool, and scoops them out from outside. size is about half the chip's width. Cluster the chips: pass `where` to keep them in 1-3 places instead of
    everywhere. Returns the number of chips made."""
    rng = random.Random(seed)
    edges = convex_edges(ob, min_angle)
    if where:
        edges = [e for e in edges if where(e[0])]
    if not edges:
        return 0
    centers, sizes = [], []
    tries = 0
    weights = [e[1] for e in edges]
    normals = []
    while len(centers) < count and tries < count * 20:
        tries += 1
        e = rng.choices(edges, weights=weights, k=1)[0]
        # somewhere along the edge, not only at its middle
        c = e[0]
        s = size * (1 + rng.uniform(-size_jitter, size_jitter))
        if all((c - o).length > (s + t) * 1.2 for o, t in zip(centers, sizes)):  # no two bites overlap
            centers.append(c)
            sizes.append(s)
            normals.append(e[3])
    return chip_at(ob, centers, sizes, seed + 1, solver, normals=normals)


def cleanup(ob, merge=1e-4, dissolve=True):
    """After a Boolean: merges doubles, dissolves degenerate faces, recomputes normals."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=merge)
    if dissolve:
        bmesh.ops.dissolve_degenerate(bm, edges=bm.edges, dist=merge)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return ob


# ---------------------------------------------------------------- the bevel stack

def bevel_stack(ob, frac=0.05, width=None, segments=2, angle=35.0, profile=0.6, harden=True, weighted=True, smooth=40.0,
                apply=False, clamp=True):
    """The hard-surface finish, in the order that matters: apply scale, Bevel (limit by angle, width = frac x the smallest
    dimension, or `width` metres), harden normals, Weighted Normal last, smooth by angle. frac 0.03-0.08 is chunky stylized,
    0.005-0.01 realistic. apply=True bakes the stack into the mesh. Returns ob."""
    apply_transform(ob)
    lo, hi = bounds(ob)
    smallest = max(min(hi - lo), 1e-3)
    w = width if width is not None else smallest * frac
    me = ob.data
    me.shade_smooth()
    if smooth:
        me.set_sharp_from_angle(angle=math.radians(smooth))
    b = ob.modifiers.new("bevel", "BEVEL")
    b.limit_method = "ANGLE"
    b.angle_limit = math.radians(angle)
    b.width = w
    b.segments = segments
    b.profile = profile
    b.use_clamp_overlap = clamp
    b.miter_outer = "MITER_ARC"
    b.harden_normals = harden
    b.face_strength_mode = "FSTR_AFFECTED" if harden else "FSTR_NONE"
    if weighted:
        wn = ob.modifiers.new("weighted_normal", "WEIGHTED_NORMAL")
        wn.mode = "FACE_AREA"
        wn.weight = 50
        wn.keep_sharp = True
        wn.use_face_influence = True
    if apply:
        apply_modifiers(ob)
    return ob


def smooth_shade(ob, angle=40.0):
    """Shades smooth with hard edges above angle degrees, on the base mesh (no modifier needed)."""
    compat.set_sharp_from_angle(ob, angle)
    return ob


# ---------------------------------------------------------------- deformers (numpy, on the base mesh, deterministic)

def _axis_t(v, axis):
    a = AXES[axis]
    lo, hi = v[:, a].min(), v[:, a].max()
    return a, lo, hi, (v[:, a] - lo) / max(hi - lo, 1e-9)


def taper(ob, factor=0.2, axis="Z", power=1.0):
    """Narrows the mesh along an axis: scale 1 at the low end, 1 - factor at the high end (factor 0.1-0.35 for posts, stones)."""
    v = verts_of(ob)
    a, lo, hi, t = _axis_t(v, axis)
    others = [i for i in range(3) if i != a]
    c = v[:, others].mean(0)
    k = 1.0 - factor * t ** power
    v[:, others[0]] = c[0] + (v[:, others[0]] - c[0]) * k
    v[:, others[1]] = c[1] + (v[:, others[1]] - c[1]) * k
    set_verts(ob, v)
    return ob


def bend(ob, angle=8.0, axis="X", direction="Z"):
    """Bends the mesh along its length (`axis`) toward `direction` by a total of `angle` degrees on a circular arc, keeping
    the low end fixed (0.05-0.2 rad for a sagging beam: angle 3-12, direction Z with a negative angle sags)."""
    v = verts_of(ob)
    a, lo, hi, t = _axis_t(v, axis)
    d = AXES[direction]
    L = hi - lo
    theta = math.radians(angle)
    if abs(theta) < 1e-6 or L < 1e-9:
        return ob
    R = L / theta
    u = v[:, a] - lo
    h = v[:, d]
    phi = u / R
    v[:, a] = lo + (R - h) * np.sin(phi)
    v[:, d] = R - (R - h) * np.cos(phi)
    set_verts(ob, v)
    return ob


def twist(ob, angle=20.0, axis="Z"):
    """Twists around an axis through the mesh's centre by `angle` degrees from one end to the other."""
    v = verts_of(ob)
    a, lo, hi, t = _axis_t(v, axis)
    o = [i for i in range(3) if i != a]
    c = v[:, o].mean(0)
    th = t * math.radians(angle)
    x, y = v[:, o[0]] - c[0], v[:, o[1]] - c[1]
    v[:, o[0]] = c[0] + x * np.cos(th) - y * np.sin(th)
    v[:, o[1]] = c[1] + x * np.sin(th) + y * np.cos(th)
    set_verts(ob, v)
    return ob


def lattice_jitter(ob, amount=0.03, res=3, seed=0, keep_base=True):
    """Free-form deformation: a res x res x res lattice whose points move by up to `amount` x the object's size (2-6%): the
    cheap way to make something realistically wonky. keep_base holds the bottom layer's height, so it still stands flat."""
    v = verts_of(ob)
    lo, hi = v.min(0), v.max(0)
    size = np.maximum(hi - lo, 1e-6)
    rs = np.random.RandomState(seed)
    off = rs.uniform(-1, 1, (res, res, res, 3)) * amount * size
    if keep_base:
        off[:, :, 0, 2] = 0.0
    t = (v - lo) / size * (res - 1)
    i = np.clip(np.floor(t).astype(int), 0, res - 2)
    f = t - i
    f = f * f * (3 - 2 * f)
    out = v.copy()
    for dx in (0, 1):
        wx = f[:, 0] if dx else 1 - f[:, 0]
        for dy in (0, 1):
            wy = f[:, 1] if dy else 1 - f[:, 1]
            for dz in (0, 1):
                wz = f[:, 2] if dz else 1 - f[:, 2]
                out += (wx * wy * wz)[:, None] * off[i[:, 0] + dx, i[:, 1] + dy, i[:, 2] + dz]
    set_verts(ob, out)
    return ob


def shear(ob, lean=2.0, direction=0.0):
    """Leans the whole mesh by `lean` degrees toward `direction` (degrees around Z), keeping the base where it is: x and y shift with height. Apply the same shear to every part of an asset."""
    v = verts_of(ob)
    k = math.tan(math.radians(lean))
    d = math.radians(direction)
    v[:, 0] += k * math.cos(d) * v[:, 2]
    v[:, 1] += k * math.sin(d) * v[:, 2]
    set_verts(ob, v)
    return ob


def subsurf(ob, levels=2):
    """Catmull-Clark subdivision, applied: rounds edges and makes the density displacement needs (the usual way to a high poly from a low poly: subsurf + displace, then bake)."""
    m = ob.modifiers.new("subsurf", "SUBSURF")
    m.levels = levels
    m.render_levels = levels
    m.subdivision_type = "CATMULL_CLARK"
    compat.apply_modifier(ob, m.name)
    return ob


def jitter_verts(ob, amount=0.01, seed=0):
    """Random per-vertex offsets in metres (welded verts move together). 1-3% of size on stone blocks, before bevelling."""
    v = verts_of(ob)
    rs = np.random.RandomState(seed)
    set_verts(ob, v + rs.uniform(-amount, amount, v.shape))
    return ob


def smooth_verts(ob, iterations=2, factor=0.5, mask=None):
    """Laplacian smoothing (massages noisy displaced areas), optionally only where mask(points (N, 3)) -> weights 0..1."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    verts = bm.verts
    if mask is not None:
        P = np.array([tuple(v.co) for v in verts])
        w = np.asarray(mask(P), np.float64)
        verts = [v for v, k in zip(bm.verts, w) if k > 0.5]
    for _ in range(iterations):
        bmesh.ops.smooth_vert(bm, verts=verts, factor=factor, use_axis_x=True, use_axis_y=True, use_axis_z=True)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return ob


def displace(ob, layers, seed=0, mask=None):
    """Multi-scale displacement along vertex normals. layers: dicts of
        freq   features per metre
        amp    amplitude in metres (the first layer: 3-6% of size; later ones much smaller)
        kind   "fbm" (default), "ridged" (creases), "voronoi" (fractured facets), "cracks" (thin lines pushed in), "strata"
               (bedding: z-driven steps), "rings" (throwing lines)
        octaves
    mask(points (N, 3)) -> weights in 0..1. Don't use this alone on a sphere: it makes blobs. Planar cuts first, small amplitudes
    after. Needs a dense enough mesh: subdivide first if necessary."""
    me = ob.data
    n = len(me.vertices)
    nor = np.empty(n * 3, np.float32)
    me.vertex_normals.foreach_get("vector", nor)
    nor = nor.reshape(-1, 3).astype(np.float64)
    v = verts_of(ob)
    nz = Noise(seed)
    d = np.zeros(n)
    P32 = v.astype(np.float32)
    for k, lay in enumerate(layers):
        kind = lay.get("kind", "fbm")
        f = lay.get("freq", 1.0)
        amp = lay.get("amp", 0.01)
        oct_ = lay.get("octaves", 3)
        Q = P32 * f + k * 7.3
        if kind == "fbm":
            d += amp * nz.fbm(Q, oct_)
        elif kind == "ridged":
            d += amp * (nz.ridged(Q, oct_) - 1.0)
        elif kind == "voronoi":
            f1, f2, cell = voronoi(Q, seed + k)
            d += amp * (cell - 0.5) * 2.0
        elif kind == "cracks":
            f1, f2, cell = voronoi(Q, seed + k)
            d -= amp * np.clip(1.0 - (f2 - f1) / lay.get("width", 0.06), 0.0, 1.0)
        elif kind == "rings":
            # horizontal throwing lines on pottery: freq is lines per metre of height, wandering a little
            z = P32[:, 2] * f * 2 * math.pi + 1.5 * nz.fbm(P32 * lay.get("wander", 2.0), 2)
            d += amp * np.sin(z)
        elif kind == "strata":
            z = P32[:, 2] * f + 0.5 * nz.fbm(P32 * f * 0.3, 2)
            d += amp * (np.floor(z) % 2 - 0.5 + 0.5 * (z - np.floor(z)))
        else:
            raise ValueError("displace: unknown kind " + kind)
    if mask is not None:
        d *= np.asarray(mask(v), np.float64)
    set_verts(ob, v + nor * d[:, None])
    return ob


def triangulate(ob, quad="BEAUTY", ngon="BEAUTY"):
    """Triangulates the base mesh. Do it before UVs and bakes when a Boolean left n-gons: then the bake's tangents and the export's agree, and glTF can write tangents at all."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.triangulate(bm, faces=bm.faces, quad_method=quad, ngon_method=ngon)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return ob


def subdivide(ob, cuts=1):
    """Plain linear subdivision of all edges, to give displacement something to move."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bmesh.ops.subdivide_edges(bm, edges=bm.edges, cuts=cuts, use_grid_fill=True)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return ob


# ---------------------------------------------------------------- arrays along curves

def array_along_curve(unit, path, count=None, spacing=None, jitter_pos=0.0, jitter_rot=0.0, jitter_scale=0.0, seed=0,
                      up=None, follow=True, name="array", mat=None, part=None, path_subdiv=0, join_result=True):
    """Places copies of a unit along a 3D path, each with its own jitter (Array modifier copies would be identical).
      unit          a mesh object (copied; deleted at the end), or unit(i, rng) -> a new mesh object per element
      count/spacing how many, or metres between them
      jitter_pos    metres, jitter_rot degrees around each axis, jitter_scale +- fraction
      follow        the unit's +X follows the path and its +Z stays near the up direction
    Returns one joined object (or the list with join_result=False)."""
    pts = smooth_polyline(path, path_subdiv) if path_subdiv else [tuple(p) for p in path]
    P = np.asarray(pts, np.float64)
    seg = np.linalg.norm(np.diff(P, axis=0), axis=1)
    arc = np.concatenate([[0.0], np.cumsum(seg)])
    L = arc[-1]
    if count is None:
        count = max(1, int(L / max(spacing, 1e-6)) + 1)
    rng = random.Random(seed)
    tan, side, upv = _frames(P, False, up)
    out = []
    for i in range(count):
        s = L * (i + 0.5) / count if spacing is None else min(i * spacing, L)
        k = min(int(np.searchsorted(arc, s, side="right")) - 1, len(P) - 2)
        t = (s - arc[k]) / max(seg[k], 1e-9)
        p = P[k] * (1 - t) + P[k + 1] * t
        if callable(unit):
            o = unit(i, rng)
        else:
            o = duplicate(unit, f"{name}_{i}")
        rot = Matrix.Identity(3)
        if follow:
            x, y, z = Vector(tan[k]), Vector(side[k]), Vector(upv[k])
            rot = Matrix((x, y, z)).transposed()
        if jitter_rot:
            for axis in ("X", "Y", "Z"):
                rot = rot @ Matrix.Rotation(math.radians(rng.uniform(-jitter_rot, jitter_rot)), 3, axis)
        sc = 1.0 + (rng.uniform(-jitter_scale, jitter_scale) if jitter_scale else 0.0)
        off = Vector((rng.uniform(-jitter_pos, jitter_pos), rng.uniform(-jitter_pos, jitter_pos),
                      rng.uniform(-jitter_pos, jitter_pos))) if jitter_pos else Vector((0, 0, 0))
        o.matrix_world = Matrix.Translation(Vector(p) + off) @ rot.to_4x4() @ Matrix.Scale(sc, 4)
        out.append(o)
    if not callable(unit):
        remove(unit)
    if not join_result:
        return out
    res = join(out, name, part)
    if mat:
        set_material(res, mat)
    return res


# ---------------------------------------------------------------- units

def chamfered_box(size=(1, 1, 1), chamfer=0.02, jitter=0.0, seed=0, name="block", mat=None, part=None):
    """A box with real chamfers as the convex hull of 24 corner points, optionally with its corners moved by +- jitter metres.
    Planar faces, chiseled edges; closed. Origin at the centre. The building block of stones and timber ends."""
    rng = random.Random(seed)
    hx, hy, hz = size[0] / 2, size[1] / 2, size[2] / 2
    c = min(chamfer, hx * 0.9, hy * 0.9, hz * 0.9)
    bm = bmesh.new()
    for sx in (-1, 1):
        for sy in (-1, 1):
            for sz in (-1, 1):
                j = [rng.uniform(-jitter, jitter) for _ in range(3)]
                for dx, dy, dz in ((c, 0, 0), (0, c, 0), (0, 0, c)):
                    bm.verts.new((sx * (hx - dx) + j[0], sy * (hy - dy) + j[1], sz * (hz - dz) + j[2]))
    res = bmesh.ops.convex_hull(bm, input=bm.verts)
    bmesh.ops.delete(bm, geom=list(set(res["geom_unused"] + res["geom_interior"])), context="VERTS")
    me = bpy.data.meshes.new(name)
    bm.to_mesh(me)
    bm.free()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    ob["part"] = part or name
    if mat:
        set_material(ob, mat)
    me.shade_flat()
    uv.box_metres(ob)
    return ob


def stacked_stones(length=3.0, height=1.0, depth=0.4, courses=4, seed=0, stone=0.4, mortar=0.015, proud=0.03, bow=0.02,
                   lean=0.0, jitter=0.015, name="wall", mat=None, part=None):
    """A dry-stone wall along +X, centred on x = 0, base at z = 0, from individual stones in uneven courses: big ones low and at
    the ends, staggered joints, stones proud of the plane, a bowed face. `stone` is the typical stone length. Every stone is
    its own island, so report.py can measure their variance. UVs: run uv.box_metres() or uv.unwrap() on the result."""
    rng = random.Random(seed)
    objs = []
    # uneven course heights, thicker at the bottom
    hs = [rng.uniform(0.85, 1.15) * (1.25 - 0.5 * k / max(courses - 1, 1)) for k in range(courses)]
    scale = height / sum(hs)
    hs = [h * scale for h in hs]
    z = 0.0
    for k, h in enumerate(hs):
        x = -length / 2 + rng.uniform(-0.2, 0.0) * stone * (k % 2)
        big = 1.25 - 0.45 * k / max(courses - 1, 1)
        idx = 0
        while x < length / 2 - 0.02:
            ln = stone * big * rng.uniform(0.65, 1.3)
            ln = min(ln, length / 2 - x)
            if ln < stone * 0.25:
                break
            sz = h - mortar + rng.uniform(-0.1, 0.1) * h
            dp = depth * rng.uniform(0.8, 1.0)
            cx = x + ln / 2
            sy = rng.uniform(-proud, proud) + bow * (1 - (cx / (length / 2)) ** 2)
            o = chamfered_box((ln - mortar, dp, sz), chamfer=min(sz, ln) * rng.uniform(0.06, 0.16), jitter=jitter,
                              seed=rng.randrange(1 << 30), name=f"{name}_{k}_{idx}")
            lz = lean * (z + h / 2)
            o.matrix_world = Matrix.Translation((cx, sy + lz, z + sz / 2)) @ Matrix.Rotation(
                math.radians(rng.uniform(-1.5, 1.5)), 4, Vector((rng.uniform(-1, 1), rng.uniform(-1, 1), 1)).normalized())
            objs.append(o)
            x += ln
            idx += 1
        z += h
    res = join(objs, name, part)
    if mat:
        set_material(res, mat)
    res.data.shade_flat()
    return res


def plank(length=2.0, width=0.18, thick=0.04, chamfer=0.006, taper_w=0.1, segments=4, seed=0, sag=0.0, name="plank", mat=None,
          part=None):
    """One board along +X from x = 0: non-parallel edges, a chamfered section, end cuts not quite square, optional sag. Closed.
    UVs (from bridge_loops): u = metres around the section, v = metres along the grain (the kit's wood runs along v)."""
    rng = random.Random(seed)
    w0, w1 = width * (1 + rng.uniform(-taper_w, taper_w) / 2), width * (1 + rng.uniform(-taper_w, taper_w) / 2)
    slant0, slant1 = rng.uniform(-0.08, 0.08), rng.uniform(-0.08, 0.08)  # the saw didn't cut square
    loops = []
    c = chamfer
    for i in range(segments + 1):
        f = i / segments
        w = w0 + (w1 - w0) * f
        x = f * length
        z = -sag * 4 * f * (1 - f)
        slant = slant0 if i == 0 else slant1 if i == segments else 0.0
        # the section, CCW seen from +X (looking back along the board)
        sec = [(-w / 2 + c, -thick / 2), (w / 2 - c, -thick / 2), (w / 2, -thick / 2 + c), (w / 2, thick / 2 - c),
               (w / 2 - c, thick / 2), (-w / 2 + c, thick / 2), (-w / 2, thick / 2 - c), (-w / 2, -thick / 2 + c)]
        loops.append([(x + sy * slant, sy, sz + z) for sy, sz in sec])
    ob = bridge_loops(loops, name, mat, part, cap_start=True, cap_end=True)
    return ob


def plank_row(length=2.0, width=0.18, thick=0.04, count=6, gap=0.012, seed=0, rot=2.0, sag=0.0, end_jitter=0.04,
              name="planks", mat=None, part=None, chamfer=0.006):
    """A row of boards side by side along +X, spread along +Y, centred, top at z = thick/2: each with its own width, taper,
    length, a 1-3 degree yaw and a little height offset. Each board is an island (report.py measures their variance)."""
    rng = random.Random(seed)
    objs = []
    y = 0.0
    widths = [width * rng.uniform(0.8, 1.2) for _ in range(count)]
    total = sum(widths) + gap * (count - 1)
    y = -total / 2
    for i, w in enumerate(widths):
        ln = length * (1 + rng.uniform(-end_jitter, end_jitter))
        o = plank(ln, w, thick * rng.uniform(0.92, 1.08), chamfer, seed=rng.randrange(1 << 30), sag=sag * rng.uniform(0.7, 1.3),
                  name=f"{name}_{i}")
        cy = y + w / 2
        o.matrix_world = Matrix.Translation((-ln / 2 + rng.uniform(-end_jitter, end_jitter) * length * 0.3, cy, rng.uniform(-0.002, 0.002))) @ Matrix.Rotation(
            math.radians(rng.uniform(-rot, rot)), 4, "Z") @ Matrix.Rotation(math.radians(rng.uniform(-rot, rot) * 0.4), 4, "X")
        objs.append(o)
        y += w + gap
    res = join(objs, name, part)
    if mat:
        set_material(res, mat)
    return res


def thatch_courses(radius=3.0, height=2.2, courses=5, sides=48, thick=0.1, overhang=0.15, shag=0.06, belly=0.08, seed=0, sag=0.03,
                   apex_offset=(0.0, 0.0), bundles=0.28, topknot=True, name="thatch", mat=None, part=None):
    """A round thatched roof as overlapping courses: each is a closed ring whose ragged butt end stands proud over the course below and casts a shadow line, on a profile with a slight belly, an offset apex, sagging eaves between rafters, and bundles
    of about `bundles` metres as scallops along each butt end (keep sides high enough to resolve them: 3-4 per bundle). Older low courses are thicker. Base of the roof at z = 0; each course is its own island, plus a topknot binding over the apex.
    UVs: u around, v down the slope, in metres. Budget: sides x courses x 12 triangles."""
    rng = random.Random(seed)
    nz = Noise(seed)
    objs = []
    ang = np.linspace(0, 2 * math.pi, sides, endpoint=False)
    ax, ay = apex_offset

    def surf(f, a):
        # f = 0 at the eave, 1 at the apex; a slight belly
        r = radius * max(1 - f, 0.0) ** (1.0 - belly * 2.0) * (1 + overhang * (1 - f) / max(radius, 1e-6))
        z = height * f
        z -= sag * (1 - f) * (0.5 + 0.5 * math.cos(a * 8.0 + seed))
        return (r * math.cos(a) + ax * f, r * math.sin(a) + ay * f, z)

    for k in range(courses):
        f0 = k / courses
        f1 = min((k + 1.4) / courses, 0.97)
        r_here = max(radius * (1 - f0), 0.3)
        lobes = max(3, int(round(2 * math.pi * r_here / max(bundles, 1e-3))))
        lift = thick * (1.0 + 0.3 * (courses - k - 1) / max(courses - 1, 1))
        phase = rng.uniform(0, 6.28)
        rings = []
        for j in range(sides):
            a = float(ang[j])
            lobe = abs(math.sin(a * lobes * 0.5 + phase))  # one bundle per half wave
            rag = shag * (0.5 + 0.9 * lobe + 0.7 * float(nz.fbm(np.array([[math.cos(a) * 3.3, math.sin(a) * 3.3, k * 2.1]], np.float32), 2)[0]) + rng.uniform(-0.3, 0.3))
            b = max(f0 - rag / max(height, 1e-6), -0.06)
            p_under = np.array(surf(b + 0.012, a))
            p_butt = np.array(surf(b, a))
            p_top = np.array(surf(f0 + (f1 - f0) * 0.4, a))
            p_tuck = np.array(surf(f1, a))
            n = np.array([math.cos(a), math.sin(a), radius / max(height, 1e-6)])
            n /= np.linalg.norm(n)
            bulge = lift * (0.75 + 0.35 * lobe)
            rings.append((p_under - n * lift * 0.2, p_butt + n * bulge * 0.25, p_butt + n * bulge + (p_top - p_butt) * 0.04,
                          p_top + n * bulge * 0.62, p_tuck + n * lift * 0.2, p_tuck - n * lift * 0.12))
        m = 6
        verts = [q for row in rings for q in row]
        faces, luv = [], []
        for j in range(sides):
            j1 = (j + 1) % sides
            for s_ in range(m):
                s1 = (s_ + 1) % m
                faces.append((j * m + s_, j1 * m + s_, j1 * m + s1, j * m + s1))
                u0, u1 = 2 * math.pi * radius * j / sides, 2 * math.pi * radius * (j + 1) / sides
                v0, v1 = (s_ * 0.25 + k * 0.41), ((s_ + 1) * 0.25 + k * 0.41)
                luv += [(u0, v0), (u1, v0), (u1, v1), (u0, v1)]
        objs.append(from_arrays(f"{name}_{k}", verts, faces, luv))
    if topknot:
        cx, cy = ax * 0.97, ay * 0.97
        zt = height * 0.97
        r0 = radius * 0.03 ** (1.0 - belly * 2.0) * 1.35 + thick * 0.4
        knot = lathe([(0.0, zt - thick * 1.2), (r0 * 1.1, zt - thick * 0.9), (r0 * 1.2, zt - thick * 0.1), (r0 * 0.75, zt + thick * 0.5), (r0 * 0.9, zt + thick * 1.3), (r0 * 0.55, zt + thick * 1.8), (0.0, zt + thick * 2.0)],
                     max(8, sides // 4), name=f"{name}_knot", seed=seed + 3, wobble=0.05, center=(cx, cy, 0))
        objs.append(knot)
    res = join(objs, name, part)
    bm = bmesh.new()
    bm.from_mesh(res.data)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(res.data)
    bm.free()
    res.data.shade_smooth()
    if mat:
        set_material(res, mat)
    return res


def rope_lashing(center=(0, 0, 0), axis=(0, 0, 1), radius=0.08, wraps=5, rope_r=0.01, pitch=None, sides=6, seed=0, tails=0.04,
                 name="lashing", mat=None, part=None, steps=14):
    """A rope wound round a post of `radius` at `center` around `axis`: a helix with each wrap slightly different, and two loose
    tails. Closed tube. UVs: u around, v along the rope. For joints, lash twice with crossed axes."""
    rng = random.Random(seed)
    ax = Vector(axis).normalized()
    side = ax.cross(Vector((0, 0, 1)) if abs(ax.z) < 0.9 else Vector((1, 0, 0))).normalized()
    fwd = ax.cross(side)
    pitch = pitch if pitch is not None else rope_r * 2.15
    n = int(wraps * steps)
    total = pitch * wraps
    pts = []
    start = rng.uniform(0, 6.28)
    wob = [rng.uniform(-0.25, 0.25) * rope_r for _ in range(wraps + 2)]
    for i in range(n + 1):
        f = i / n
        a = start + f * wraps * 2 * math.pi
        w = wob[int(f * wraps)]
        r = radius + rope_r * 0.7 + w
        pts.append(Vector(center) + side * (r * math.cos(a)) + fwd * (r * math.sin(a)) + ax * (f * total - total / 2 + w * 0.5))
    if tails:
        t0 = (pts[0] - pts[1]).normalized()
        t1 = (pts[-1] - pts[-2]).normalized()
        pts = [pts[0] + t0 * tails - ax * tails * 0.4] + pts + [pts[-1] + t1 * tails + ax * tails * 0.3]
    ob = sweep(circle_section(rope_r, sides, 0.05, seed), [tuple(p) for p in pts], name=name, mat=mat, part=part)
    return ob


def rope_collar(center=(0, 0, 0), axis=(0, 0, 1), radius=0.08, wraps=5, rope_r=0.01, pitch=None, seg=10, seed=0, name="collar", mat=None, part=None):
    """premium props: the game mesh of a rope_lashing with the same arguments: a low closed barrel over the wraps, for baking the real rope onto (normal, AO, colour). A bump in the silhouette for 60-80 triangles, where the rope itself costs 500 and looks like a spring."""
    pitch = pitch if pitch is not None else rope_r * 2.15
    h = pitch * wraps * 0.5 + rope_r * 0.9
    R = radius + rope_r * 1.45
    prof = [(0.0, -h - rope_r), (radius * 0.96, -h - rope_r), (R, -h + rope_r * 0.7), (R, h - rope_r * 0.7), (radius * 0.96, h + rope_r), (0.0, h + rope_r)]
    ob = lathe(prof, seg, name=name, mat=mat, part=part, seed=seed, wobble=0.02)
    ax = Vector(axis).normalized()
    q = Vector((0, 0, 1)).rotation_difference(ax)
    v = verts_of(ob)
    me = np.array(q.to_matrix(), np.float64)
    set_verts(ob, v @ me.T + np.array(center, np.float64))
    return ob


# ---------------------------------------------------------------- grounding

def snap_to_ground(ob_or_list, z=0.0, sink=0.03):
    """Moves the object(s) so their lowest point is `sink` metres below z (2-5 cm for props; the village's walls reach 0.3-0.4 m
    down). The base is left in place: nothing floats, nothing sits exactly on the plane."""
    objs = ob_or_list if isinstance(ob_or_list, (list, tuple)) else [ob_or_list]
    lo, _ = bounds(objs)
    dz = (z - sink) - lo.z
    for o in objs:
        o.matrix_world = Matrix.Translation((0, 0, dz)) @ o.matrix_world
    bpy.context.view_layer.update()
    return dz


def center_origin_base(ob):
    """Moves the mesh so the bounding box's XY centre and z = 0 are at the object's origin (the kit's origin rule)."""
    apply_transform(ob)
    v = verts_of(ob)
    lo, hi = v.min(0), v.max(0)
    v[:, 0] -= (lo[0] + hi[0]) / 2
    v[:, 1] -= (lo[1] + hi[1]) / 2
    set_verts(ob, v)
    return ob
