"""Mesh helpers for the heroine build (Blender side): numpy parts -> bmesh/objects, decimation,
per-loop UVs, colours and vertex groups."""
import bmesh
import bpy
import numpy as np


class Part:
    """A piece of the heroine as plain arrays: verts (N,3), faces (list of index tuples), per-vertex
    uv0/uv1 (N,2), col (N,4) and bone weights {bone: (N,)}. `wrap_u` lists UV layers whose U wraps
    (cylindrical maps): faces that straddle the wrap get their small U values lifted per loop."""

    def __init__(self, name, material):
        self.name = name
        self.material = material
        self.verts = np.zeros((0, 3))
        self.faces = []
        self.uv0 = np.zeros((0, 2))
        self.uv1 = np.zeros((0, 2))
        self.col = np.zeros((0, 4))
        self.weights = {}
        self.wrap_u = {}  # layer index -> period
        self.flat = False

    @property
    def n(self):
        return len(self.verts)

    def add(self, verts, faces, uv0=None, uv1=None, col=None, weights=None):
        verts = np.asarray(verts, dtype=np.float64).reshape(-1, 3)
        k = len(verts)
        base = self.n
        self.verts = np.vstack([self.verts, verts])
        self.faces += [tuple(int(i) + base for i in f) for f in faces]
        self.uv0 = np.vstack([self.uv0, np.zeros((k, 2)) if uv0 is None else np.asarray(uv0, float).reshape(-1, 2)])
        self.uv1 = np.vstack([self.uv1, np.full((k, 2), -4.0) if uv1 is None else np.asarray(uv1, float).reshape(-1, 2)])
        c = np.tile([0.0, 1.0, 0.0, 0.0], (k, 1)) if col is None else np.asarray(col, float).reshape(-1, 4)
        self.col = np.vstack([self.col, c])
        for b in list(self.weights):
            self.weights[b] = np.concatenate([self.weights[b], np.zeros(k)])
        if weights:
            for b, w in weights.items():
                if b not in self.weights:
                    self.weights[b] = np.zeros(self.n)
                self.weights[b][base:] += np.broadcast_to(np.asarray(w, float), (k,))
        return base

    def extend(self, other):
        base = self.add(other.verts, other.faces, other.uv0, other.uv1, other.col)
        for b, w in other.weights.items():
            if b not in self.weights:
                self.weights[b] = np.zeros(self.n)
            self.weights[b][base:base + other.n] += w
        return base


def grid_faces(rows, cols, base=0):
    """Quads of a rows x cols vertex grid (row-major), ordered (r,c) (r,c+1) (r+1,c+1) (r+1,c)."""
    out = []
    for r in range(rows - 1):
        for c in range(cols - 1):
            i = base + r * cols + c
            out.append((i, i + 1, i + cols + 1, i + cols))
    return out


def frames_along(path, up_hint=(0, 0, 1)):
    """Parallel-transport frames (t, n1, n2) along a polyline, n1 x n2 = t."""
    path = np.asarray(path, float)
    t = np.gradient(path, axis=0)
    ln = np.linalg.norm(t, axis=1)
    for i in range(len(t)):
        if ln[i] < 1e-9:
            t[i] = t[i - 1] if i > 0 else np.array([0.0, 0.0, 1.0])
            ln[i] = 1.0
    t /= ln[:, None]
    n1 = np.zeros_like(path)
    h = np.asarray(up_hint, float)
    a = np.cross(t[0], h)
    if np.linalg.norm(a) < 1e-6:
        a = np.cross(t[0], (1, 0, 0))
    n1[0] = a / np.linalg.norm(a)
    for i in range(1, len(path)):
        v = n1[i - 1] - t[i] * np.dot(n1[i - 1], t[i])
        n1[i] = v / np.linalg.norm(v)
    n2 = np.cross(t, n1)
    return t, n1, n2


def tube(path, radii, sides, cap0=False, cap1=False, scale_xy=None, twist=None, v_scale=1.0, n1_hint=(0, 0, 1)):
    """A tube along `path`: returns verts (N*(sides+1),3), faces, uv (u around 0..1, v = length * v_scale)."""
    path = np.asarray(path, float)
    radii = np.broadcast_to(np.asarray(radii, float), (len(path),))
    t, n1, n2 = frames_along(path, n1_hint)
    ang = np.linspace(0.0, 2 * np.pi, sides + 1)
    if twist is not None:
        ang = ang[None, :] + np.asarray(twist, float)[:, None]
    else:
        ang = np.broadcast_to(ang, (len(path), sides + 1))
    sx = np.ones(len(path)) if scale_xy is None else np.asarray(scale_xy, float)[:, 0]
    sy = np.ones(len(path)) if scale_xy is None else np.asarray(scale_xy, float)[:, 1]
    ring = (np.cos(ang)[..., None] * (n1 * (radii * sx)[:, None])[:, None, :]
            + np.sin(ang)[..., None] * (n2 * (radii * sy)[:, None])[:, None, :])
    verts = (path[:, None, :] + ring).reshape(-1, 3)
    seg = np.concatenate([[0.0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
    uv = np.stack(np.meshgrid(np.linspace(0, 1, sides + 1), seg * v_scale), -1).reshape(-1, 2)
    # grid_faces orders around then along: normal = around x along, outward for this ring orientation (n1 x n2 = t).
    # (M8: this used to flip them, leaving every tube inside-out: invisible on two-sided cloth apart from its darker lining,
    # but the old braids, the only tubes with back-face culling, showed their insides.)
    faces = grid_faces(len(path), sides + 1)
    extra_v = []
    if cap0 or cap1:
        nv = len(verts)
        verts = list(verts)
        uv = list(uv)
        for end, flag in ((0, cap0), (len(path) - 1, cap1)):
            if not flag:
                continue
            c = len(verts)
            verts.append(path[end] + t[end] * radii[end] * (0.6 if end else -0.6))
            uv.append((0.5, seg[end] * v_scale))
            row = end * (sides + 1)
            for k in range(sides):
                f = (row + k, row + k + 1, c) if end else (row + k + 1, row + k, c)
                faces.append(f)
        verts = np.array(verts)
        uv = np.array(uv)
    return np.asarray(verts), faces, np.asarray(uv)


# --- Blender objects ------------------------------------------------------------------------------

def to_object(part, collection=None, weld=True):
    me = bpy.data.meshes.new(part.name)
    verts = part.verts
    me.from_pydata(verts.tolist(), [], [list(f) for f in part.faces])
    me.update()
    ob = bpy.data.objects.new(part.name, me)
    (collection or bpy.context.scene.collection).objects.link(ob)
    # Per-loop attributes.
    loops_v = np.zeros(len(me.loops), dtype=np.int64)
    me.loops.foreach_get("vertex_index", loops_v)
    for li, (name, arr) in enumerate((("UVMap", part.uv0), ("UV2", part.uv1))):
        uvl = me.uv_layers.new(name=name)
        uv = arr[loops_v].copy()
        if li in part.wrap_u:
            period = part.wrap_u[li]
            for poly in me.polygons:
                ls = range(poly.loop_start, poly.loop_start + poly.loop_total)
                us = uv[list(ls), 0]
                if us.max() - us.min() > period * 0.5:
                    for l in ls:
                        if uv[l, 0] < period * 0.5:
                            uv[l, 0] += period
        uvl.data.foreach_set("uv", uv.ravel())
    ca = me.color_attributes.new("Col", "FLOAT_COLOR", "CORNER")
    ca.data.foreach_set("color", part.col[loops_v].ravel())
    me.color_attributes.active_color = ca
    for b, w in part.weights.items():
        vg = ob.vertex_groups.new(name=b)
        nz = np.nonzero(w > 1e-4)[0]
        for i in nz:
            vg.add([int(i)], float(w[i]), "REPLACE")
    mat = bpy.data.materials.get(part.material) or bpy.data.materials.new(part.material)
    me.materials.append(mat)
    me.shade_smooth() if not part.flat else me.shade_flat()
    if weld:
        bm = bmesh.new()
        bm.from_mesh(me)
        bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=1e-6)
        bm.to_mesh(me)
        bm.free()
    return ob


def load_npz(path):
    d = np.load(path)
    return d["verts"].astype(np.float64), d["faces"].astype(np.int64)


def keep_faces(verts, faces, keep_vert):
    """Faces whose vertices are all kept, re-indexed (unused vertices dropped)."""
    keep = keep_vert[faces].all(axis=1)
    faces = faces[keep]
    used = np.unique(faces)
    remap = -np.ones(len(verts), dtype=np.int64)
    remap[used] = np.arange(len(used))
    return verts[used], remap[faces]


def largest_components(verts, faces, min_share=0.02):
    """Drop tiny disconnected islands (marching-cubes crumbs at clip corners)."""
    n = len(verts)
    parent = np.arange(n)

    def find(a):
        while parent[a] != a:
            parent[a] = parent[parent[a]]
            a = parent[a]
        return a
    for f in faces:
        ra, rb, rc = find(f[0]), find(f[1]), find(f[2])
        parent[rb] = ra
        parent[find(rc)] = ra
    roots = np.array([find(i) for i in range(n)])
    labels, counts = np.unique(roots, return_counts=True)
    big = set(labels[counts >= counts.max() * min_share])
    keep = np.array([r in big for r in roots])
    return keep_faces(verts, faces, keep)


def decimate(verts, faces, target_tris, name="tmp", symmetric=False, keep_boundary=False):
    """Collapse-decimates a triangle mesh in Blender to about `target_tris`; returns arrays. keep_boundary: open
    edges (a garment's cut lines) keep their vertices, weighted through a vertex group."""
    me = bpy.data.meshes.new(name)
    me.from_pydata(verts.tolist(), [], faces.tolist())
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    m = ob.modifiers.new("dec", "DECIMATE")
    m.ratio = min(1.0, target_tris / max(len(faces), 1))
    m.use_collapse_triangulate = True
    if keep_boundary:
        # Cloth well inside the garment collapses first; a band along the edges collapses last.
        bm = boundary_mask(verts, faces)
        vg = ob.vertex_groups.new(name="inner")
        vg.add([int(i) for i in np.nonzero(~bm)[0]], 1.0, "REPLACE")
        vg.add([int(i) for i in np.nonzero(bm)[0]], 0.12, "REPLACE")
        m.vertex_group = "inner"
        m.vertex_group_factor = 2.0
    if symmetric:
        m.use_symmetry = True
        m.symmetry_axis = "X"
    dg = bpy.context.evaluated_depsgraph_get()
    ev = ob.evaluated_get(dg)
    me2 = bpy.data.meshes.new_from_object(ev)
    v = np.zeros(len(me2.vertices) * 3)
    me2.vertices.foreach_get("co", v)
    me2.calc_loop_triangles()
    f = np.zeros(len(me2.loop_triangles) * 3, dtype=np.int64)
    me2.loop_triangles.foreach_get("vertices", f)
    bpy.data.objects.remove(ob)
    bpy.data.meshes.remove(me)
    bpy.data.meshes.remove(me2)
    return v.reshape(-1, 3), f.reshape(-1, 3)


def split_faces(verts, faces, face_label):
    """Gives every face its own copy of its vertices per label, so a label can carry different UVs where its faces
    meet another's (the copies are welded back in to_object; per-corner UVs and colours survive that).
    Returns verts, faces, the source index of each new vertex and each new vertex's label."""
    key = {}
    src, lab = [], []
    out = np.zeros_like(faces)
    for fi, tri in enumerate(faces):
        L = int(face_label[fi])
        for c in range(3):
            k = (int(tri[c]), L)
            i = key.get(k)
            if i is None:
                i = len(src)
                key[k] = i
                src.append(k[0])
                lab.append(L)
            out[fi, c] = i
    src = np.array(src)
    return verts[src], out, src, np.array(lab)


def smooth_verts(verts, faces, iters=1, factor=0.5, pin=None):
    """Laplacian smoothing (umbrella) on a triangle mesh; `pin` = boolean mask of fixed vertices."""
    n = len(verts)
    for _ in range(iters):
        acc = np.zeros_like(verts)
        cnt = np.zeros(n)
        for a, b in ((0, 1), (1, 2), (2, 0)):
            np.add.at(acc, faces[:, a], verts[faces[:, b]])
            np.add.at(cnt, faces[:, a], 1)
            np.add.at(acc, faces[:, b], verts[faces[:, a]])
            np.add.at(cnt, faces[:, b], 1)
        avg = acc / np.maximum(cnt, 1)[:, None]
        delta = (avg - verts) * factor
        if pin is not None:
            delta[pin] = 0
        verts = verts + delta
    return verts


def vertex_normals(verts, faces):
    fn = np.cross(verts[faces[:, 1]] - verts[faces[:, 0]], verts[faces[:, 2]] - verts[faces[:, 0]])
    vn = np.zeros_like(verts)
    for k in range(3):
        np.add.at(vn, faces[:, k], fn)
    return vn / np.maximum(np.linalg.norm(vn, axis=1, keepdims=True), 1e-12)


def boundary_mask(verts, faces):
    """Vertices on open edges."""
    e = np.sort(np.concatenate([faces[:, [0, 1]], faces[:, [1, 2]], faces[:, [2, 0]]]), axis=1)
    u, c = np.unique(e, axis=0, return_counts=True)
    m = np.zeros(len(verts), dtype=bool)
    m[u[c == 1].ravel()] = True
    return m
