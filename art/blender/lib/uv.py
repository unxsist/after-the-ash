"""UVs by script: metres for tiling materials, trim strips computed analytically, unwrap and pack with normalized texel density for baked ones.

Builders in shapes.py already write UVs in metres (the kit's shaders scale them per material). Three more routes:
  to_trim()       map metre UVs into one strip of a trim sheet (trim.json from art/tools/asset_textures.py trim): u from arc length, v inside the strip.
                  No unwrap, no pack, uniform texel density by construction.
  cylindrical()   a lathed part's UVs around an axis (handles the seam)
  box_metres()    per-face planar metres, grain along the long axis (planks, blocks)
  unwrap()        seams by angle + unwrap + average island scale + pack: for anything baked uniquely
  stats()         texel density, coverage, stretch: the numbers for the gate
"""
import json
import math

import bmesh
import bpy
import numpy as np

from . import compat


def _loops(ob):
    me = ob.data
    n = len(me.loops)
    vi = np.empty(n, np.int32)
    me.loops.foreach_get("vertex_index", vi)
    co = np.empty(len(me.vertices) * 3, np.float64)
    me.vertices.foreach_get("co", co)
    return co.reshape(-1, 3)[vi], vi


def _polys(me):
    n = len(me.polygons)
    start = np.empty(n, np.int32)
    total = np.empty(n, np.int32)
    me.polygons.foreach_get("loop_start", start)
    me.polygons.foreach_get("loop_total", total)
    return start, total


# ---------------------------------------------------------------- analytic

def cylindrical(ob, axis="Z", center=None, metres=True, radius=None, name=None):
    """UVs around an axis: u = angle (metres at the widest radius, or 0..1 with metres=False), v = height (metres or 0..1). Faces that straddle the seam
    get their angles unwrapped, so nothing smears across. Top and bottom caps get squeezed: fine under a rim, not for a visible lid. name: write to this UV layer (created if missing)."""
    a = "XYZ".index(axis)
    others = [i for i in range(3) if i != a]
    P, _ = _loops(ob)
    c = np.asarray(center if center is not None else P.mean(0), np.float64)
    q = P - c
    ang = np.arctan2(q[:, others[1]], q[:, others[0]])
    rmax = radius if radius else float(np.sqrt(q[:, others[0]] ** 2 + q[:, others[1]] ** 2).max())
    h = P[:, a]
    lo, hi = h.min(), h.max()
    start, total = _polys(ob.data)
    for s, t in zip(start.tolist(), total.tolist()):
        f = ang[s:s + t]
        ref = f[0]
        ang[s:s + t] = ref + (f - ref + math.pi) % (2 * math.pi) - math.pi
    if metres:
        uv = np.stack([ang * rmax, h - lo], 1)
    else:
        uv = np.stack([ang / (2 * math.pi) + 0.5, (h - lo) / max(hi - lo, 1e-9)], 1)
    compat.set_uv_data(ob, uv, name)
    return uv


def drop_layer(ob, name):
    """Removes a helper UV layer before export (glTF writes every layer)."""
    lay = ob.data.uv_layers.get(name)
    if lay:
        ob.data.uv_layers.remove(lay)


def box_metres(ob, along=None):
    """Per-face planar UVs in metres: each face projects along its dominant axis. v runs along `along` ("X", "Y", "Z"; default the object's longest axis) when the
    face contains that direction, so wood grain runs the length of a plank (the kit's timber has its grain along v)."""
    me = ob.data
    P, _ = _loops(ob)
    ext = P.max(0) - P.min(0)
    long_axis = "XYZ".index(along) if along else int(np.argmax(ext))
    start, total = _polys(me)
    nor = np.empty(len(me.polygons) * 3, np.float32)
    me.polygons.foreach_get("normal", nor)
    nor = nor.reshape(-1, 3)
    uv = np.zeros((len(P), 2), np.float64)
    for s, t, n in zip(start.tolist(), total.tolist(), nor):
        dom = int(np.argmax(np.abs(n)))
        axes = [i for i in range(3) if i != dom]
        if long_axis in axes:
            v_ax = long_axis
            u_ax = axes[0] if axes[1] == long_axis else axes[1]
        else:
            u_ax, v_ax = axes
        uv[s:s + t, 0] = P[s:s + t, u_ax]
        uv[s:s + t, 1] = P[s:s + t, v_ax]
    compat.set_uv_data(ob, uv)
    return uv


def load_trim(path):
    """A trim.json as a dict."""
    with open(path) as f:
        return json.load(f)


def to_trim(ob, trim, strip, along="u", across="fit", offset=0.0, u_scale=1.0):
    """Maps the object's metre UVs into one strip of a trim sheet.
      trim    a trim.json path or dict (art/tools/asset_textures.py trim): {"strips": {name: {"v0", "v1", "tile_m", "height_m", ...}}}
      along   which existing UV axis runs along the strip: "u" or "v" (sweep and plank UVs have their length along v, lathes along u)
      across  "fit": the whole across-range of the mesh fills the strip's height; "metres": real scale, mirrored back and forth so it never jumps at the strip's edge
      offset  metres, to slide the pattern along the strip (give each unit its own: no two the same)
    u = arc length / the strip's tile length (the strip tiles along u), v = lerp(v0, v1, across). Returns the UV array."""
    t = load_trim(trim) if isinstance(trim, str) else trim
    s = t["strips"][strip]
    uv, _ = compat.active_uv_data(ob)
    uv = uv.astype(np.float64)
    a = uv[:, 0] if along == "u" else uv[:, 1]
    b = uv[:, 1] if along == "u" else uv[:, 0]
    v0, v1 = s["v0"], s["v1"]
    if across == "fit":
        f = (b - b.min()) / max(b.max() - b.min(), 1e-9)
    else:
        k = b / max(s["height_m"], 1e-9)
        f = np.abs(((k + 1.0) % 2.0) - 1.0)
    out = np.stack([(a + offset) / max(s["tile_m"], 1e-9) * u_scale, v0 + (v1 - v0) * f], 1)
    compat.set_uv_data(ob, out)
    return out


# ---------------------------------------------------------------- unwrap and pack

def _seam_closed_islands(ob):
    """Every closed piece without a seam can't unroll (Blender says "Unwrap failed to solve"). Its hard edges (over 40 degrees) become seams if it has any, else it's cut along the shortest edge path from its lowest to its highest vertex. Sphere-like pieces become a disk; a ring needs a second cut by hand (unwrap falls back to Smart UV if something stays unsolved)."""
    import heapq
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.verts.ensure_lookup_table()
    seen = set()
    cuts = 0
    for v0 in bm.verts:
        if v0.index in seen:
            continue
        stack = [v0]
        group = []
        seen.add(v0.index)
        open_or_cut = False
        while stack:
            v = stack.pop()
            group.append(v)
            for e in v.link_edges:
                if e.seam or len(e.link_faces) != 2:
                    open_or_cut = True
                o = e.other_vert(v)
                if o.index not in seen:
                    seen.add(o.index)
                    stack.append(o)
        if open_or_cut or len(group) < 3:
            continue
        hard = {e for v in group for e in v.link_edges if len(e.link_faces) == 2 and e.calc_face_angle(0.0) > math.radians(40.0)}
        if len(hard) >= 3:
            for e in hard:
                e.seam = True
            cuts += 1
            continue
        lo = min(group, key=lambda v: v.co.z)
        hi = max(group, key=lambda v: v.co.z)
        dist = {lo.index: 0.0}
        back = {}
        heap = [(0.0, lo.index)]
        while heap:
            d, i = heapq.heappop(heap)
            if i == hi.index:
                break
            if d > dist.get(i, 1e18):
                continue
            for e in bm.verts[i].link_edges:
                o = e.other_vert(bm.verts[i])
                nd = d + e.calc_length()
                if nd < dist.get(o.index, 1e18):
                    dist[o.index] = nd
                    back[o.index] = (i, e)
                    heapq.heappush(heap, (nd, o.index))
        i = hi.index
        while i in back:
            i, e = back[i]
            e.seam = True
        cuts += 1
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return cuts


def unwrap(ob, angle=50.0, margin=0.008, method="MINIMUM_STRETCH", seams=True, pack=True, rotate=True):
    """Seams by angle (seams=False keeps only the ones you marked), a cut on every closed piece that still has none, unwrap, average island scale, pack (Blender's concave packer). margin is a fraction of the texture (0.008 is about 8 px at 1K).
    For everything baked uniquely. Returns stats(ob)."""
    compat.select_only(ob)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="EDGE")
    bpy.ops.mesh.select_all(action="DESELECT")
    if seams:
        bpy.ops.mesh.edges_select_sharp(sharpness=math.radians(angle))
        bpy.ops.mesh.mark_seam(clear=False)
    bpy.ops.object.mode_set(mode="OBJECT")
    _seam_closed_islands(ob)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="FACE")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.unwrap(method=method, margin=margin)
    compat.uv_select_all(ob)
    bpy.ops.uv.average_islands_scale()
    if pack:
        bpy.ops.uv.pack_islands(rotate=rotate, margin_method="FRACTION", margin=margin, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")
    st = stats(ob)
    if st["unsolved"] > 0.02:
        print(f"uv.unwrap: {ob.name}: {st['unsolved'] * 100:.0f}% of the triangles stayed unsolved (a ring needs a second seam): falling back to Smart UV")
        return smart(ob, 66.0, margin)
    return st


def seam_on_lathe(ob, angle_deg=0.0):
    """Marks one vertical seam on a lathed part (at the given angle around Z, on its hidden side) and the rim of its bottom: unwrap(seams=False) then unrolls it cleanly
    instead of cutting by angle. Call before unwrap(ob, seams=False)."""
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    a0 = math.radians(angle_deg)
    d0 = (math.cos(a0), math.sin(a0))
    for e in bm.edges:
        p, q = e.verts[0].co, e.verts[1].co
        rp, rq = math.hypot(p.x, p.y), math.hypot(q.x, q.y)
        if rp < 1e-6 or rq < 1e-6:
            continue
        # an edge along the profile lying on the seam's half plane
        cp = (p.x * d0[0] + p.y * d0[1]) / rp
        cq = (q.x * d0[0] + q.y * d0[1]) / rq
        if cp > 0.9999 and cq > 0.9999:
            e.seam = True
    for f in bm.faces:
        if len(f.verts) == 3:  # the fans at the poles: free the caps
            for e in f.edges:
                rp = [math.hypot(v.co.x, v.co.y) for v in e.verts]
                if min(rp) > 1e-6 and abs(rp[0] - rp[1]) < 1e-4:
                    e.seam = True
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    return ob


def smart(ob, angle=60.0, margin=0.004):
    """Smart UV Project plus pack: the fallback for rocks and chipped props."""
    compat.select_only(ob)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_all(action="SELECT")
    bpy.ops.uv.smart_project(angle_limit=math.radians(angle), island_margin=margin, area_weight=0.6)
    compat.uv_select_all(ob)
    bpy.ops.uv.pack_islands(rotate=True, margin=margin, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")
    return stats(ob)


def stats(ob, tex_size=1024):
    """Texel density and quality of the object's UVs:
       px_per_m (at tex_size), uv_coverage (share of 0..1 used, packed UVs only), stretch_p95 (how uneven the density is across faces: 1 = uniform; over 1.5 shows on a checker),
       flipped (share of faces mirrored in UV), in_unit_square, unsolved (share of triangles with no UV area: failed unwraps)."""
    me = ob.data
    me.calc_loop_triangles()
    uv, _ = compat.active_uv_data(ob)
    co = np.empty(len(me.vertices) * 3, np.float64)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    n = len(me.loop_triangles)
    lt = np.empty(n * 3, np.int32)
    me.loop_triangles.foreach_get("loops", lt)
    vt = np.empty(n * 3, np.int32)
    me.loop_triangles.foreach_get("vertices", vt)
    lt, vt = lt.reshape(-1, 3), vt.reshape(-1, 3)
    a3 = 0.5 * np.linalg.norm(np.cross(co[vt[:, 1]] - co[vt[:, 0]], co[vt[:, 2]] - co[vt[:, 0]]), axis=1)
    u0, u1, u2 = uv[lt[:, 0]], uv[lt[:, 1]], uv[lt[:, 2]]
    cross = (u1[:, 0] - u0[:, 0]) * (u2[:, 1] - u0[:, 1]) - (u1[:, 1] - u0[:, 1]) * (u2[:, 0] - u0[:, 0])
    au = 0.5 * np.abs(cross)
    ok = (a3 > 1e-10) & (au > 1e-12)
    if not ok.any():
        return {"px_per_m": 0.0, "uv_coverage": 0.0, "stretch_p95": 99.0, "flipped": 0.0, "in_unit_square": False, "unsolved": 1.0}
    density = np.sqrt(au[ok] / a3[ok])  # uv units per metre
    mean_density = float(np.sqrt(au[ok].sum() / a3[ok].sum()))
    ratio = density / max(mean_density, 1e-9)
    p95 = float(np.percentile(np.maximum(ratio, 1 / np.maximum(ratio, 1e-6)), 95))
    return {"px_per_m": round(mean_density * tex_size, 1), "uv_coverage": round(float(au.sum()), 3), "stretch_p95": round(p95, 2),
            "flipped": round(float((cross < 0).mean()), 3), "in_unit_square": bool(uv.min() >= -1e-4 and uv.max() <= 1 + 1e-4),
            "unsolved": round(float((au[a3 > 1e-10] <= 1e-12).mean()), 3)}


def normalize_density(objects, px_per_m, tex_size=1024):
    """Scales each object's UVs (around the origin) so they all have the same texel density: a kit sharing tiling or trim textures stays consistent. For tiling UVs only: packed
    atlases have their own limits. Returns {name: scale}."""
    out = {}
    for ob in objects:
        s = stats(ob, tex_size)
        k = px_per_m / max(s["px_per_m"], 1e-6)
        uv, _ = compat.active_uv_data(ob)
        compat.set_uv_data(ob, uv * k)
        out[ob.name] = round(k, 3)
    return out
