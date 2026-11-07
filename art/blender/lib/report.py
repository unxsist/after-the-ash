"""The geometry report: Python measures what a vision model can't be trusted with.

    from lib import report
    r = report.check(parts, plan, out="build/x/jar_report.json")      # prints a pass/fail table, writes JSON
    if not r["pass"]: ...                                              # r["failed"] lists the failed checks

`parts` is a list of objects, or {part name: object or [objects]}. In a list each object's part name is ob["part"] (shapes.py sets
it) or its name up to the first dot. Run it BEFORE joining the parts, on objects with their modifiers (they're evaluated).

The part plan (a dict, or the path of a JSON file):
    {"asset": "jar", "kind": "storage_jar", "budget_tris": 2500,
     "ground": {"sink_min": 0.0, "sink_max": 0.06},            # optional; how far the base may go below z = 0
     "parts": [{"name": "body", "center": [0, 0, 0.3], "size": [0.56, 0.56, 0.62], "attach": "ground", "material": "clay", "tol": 0.15},
               {"name": "lug_a", "center": [0.27, 0, 0.43], "size": [0.05, 0.05, 0.09], "attach": "body", "repeat": "lugs"}],
     "thresholds": {...}}                                      # any of THRESHOLDS below
Per part: tol (fraction of the size, default 0.2), attach ("ground", another part's name, or "free"), kind (a row of REAL_SIZES), islands
(expected loose pieces: a number or [min, max]; default [1, 1], use the number of stones for a wall), repeat (group name: all
islands of these parts must differ), open (true for cards or shells, excuses boundary edges), allow_primitive (true: a deliberately plain
shape), flat_ok (true: faceted on purpose). Leaf cards don't touch their twigs: {"attach": "free", "open": true, "islands": [1, 99999]}.

Everything here is deterministic. Failures name the part and say what to do.
"""
import json
import math
import os

import bmesh
import bpy
import numpy as np
from mathutils.bvhtree import BVHTree

# Real sizes in metres: (axis, min, max). axis "z" = height, "xy" = the larger horizontal extent.
REAL_SIZES = {
    "door": ("z", 1.8, 2.0),
    "person": ("z", 1.55, 1.85),
    "pot": ("z", 0.25, 0.65),
    "storage_jar": ("z", 0.45, 0.95),
    "amphora": ("z", 0.7, 1.2),  # premium props: the tall oil jars (pot_tall is 1 m)
    "basket": ("z", 0.2, 0.6),
    "hut": ("xy", 4.0, 7.5),
    "hut_wall": ("z", 1.7, 2.6),
    "stool": ("z", 0.3, 0.5),
    "bench": ("z", 0.35, 0.55),
    "fence": ("z", 0.7, 1.3),
    "fence_low": ("z", 0.3, 0.8),
    "step": ("z", 0.1, 0.25),
    "lantern_post": ("z", 1.8, 3.2),
    "standing_stone": ("z", 1.5, 6.0),
    "ring_stone": ("z", 5.0, 9.0),      # premium stone: the god's ring is oversized on purpose (and scaled 1.3 in the game)
    "boulder": ("xy", 0.6, 4.0),
    "tree_oak": ("z", 7.0, 20.0),
    "bush": ("z", 0.5, 2.5),
    "deer": ("z", 1.0, 1.7),
    "well": ("xy", 1.0, 2.2),
    "totem": ("z", 1.5, 4.0),
    "granary": ("z", 2.5, 5.0),
}

THRESHOLDS = {
    "gap_m": 0.01,            # a part further than this from its neighbours floats
    "bbox_tol": 0.2,          # default per-part tolerance (fraction of the planned size, at least 1 cm)
    "mirror_min": 0.0015,     # mean mirror distance / bbox diagonal: below this on both axes it's "too perfect"
    "repeat_cv_min": 0.03,    # coefficient of variation of the sizes of repeated units: below this they're clones
    "coplanar_area": 0.0005,  # m2 of coplanar overlap (z-fighting) between islands allowed
    "primitive_share_max": 0.15,  # share of the surface that's a raw sphere, cylinder, cone, torus or box
    "faceted_share_max": 0.25,    # share of the surface shaded flat across shallow edges
    "non_manifold_max": 0,
    "lone_verts_max": 0,
}


# ---------------------------------------------------------------- mesh extraction

class _Mesh:
    """One evaluated object as world-space arrays."""

    def __init__(self, ob):
        dg = bpy.context.evaluated_depsgraph_get()
        e = ob.evaluated_get(dg)
        me = e.to_mesh()
        me.calc_loop_triangles()
        m = np.array(ob.matrix_world)
        co = np.empty(len(me.vertices) * 3, np.float64)
        me.vertices.foreach_get("co", co)
        self.v = co.reshape(-1, 3) @ m[:3, :3].T + m[:3, 3]
        tri = np.empty(len(me.loop_triangles) * 3, np.int32)
        me.loop_triangles.foreach_get("vertices", tri)
        self.t = tri.reshape(-1, 3)
        polyidx = np.empty(len(me.loop_triangles), np.int32)
        me.loop_triangles.foreach_get("polygon_index", polyidx)
        sm = np.empty(len(me.polygons), bool)
        me.polygons.foreach_get("use_smooth", sm)
        self.tri_smooth = sm[polyidx]
        self.edges = np.empty(len(me.edges) * 2, np.int32)
        me.edges.foreach_get("vertices", self.edges)
        self.edges = self.edges.reshape(-1, 2)
        a, b, c = self.v[self.t[:, 0]], self.v[self.t[:, 1]], self.v[self.t[:, 2]]
        cr = np.cross(b - a, c - a)
        self.tri_area = 0.5 * np.linalg.norm(cr, axis=1)
        self.tri_normal = cr / np.maximum(self.tri_area[:, None] * 2, 1e-12)
        self.tri_center = (a + b + c) / 3.0
        # manifold counts
        bm = bmesh.new()
        bm.from_mesh(me)
        self.boundary = sum(1 for ed in bm.edges if len(ed.link_faces) == 1)
        self.nonmanifold = sum(1 for ed in bm.edges if len(ed.link_faces) > 2)
        self.lone = sum(1 for vt in bm.verts if not vt.link_edges)
        bm.free()
        e.to_mesh_clear()
        self.islands = self._islands()

    def _islands(self):
        """Index arrays of triangle and vertex membership per loose piece."""
        n = len(self.v)
        parent = np.arange(n)

        def find(x):
            while parent[x] != x:
                parent[x] = parent[parent[x]]
                x = parent[x]
            return x

        for a, b in self.edges.tolist():
            ra, rb = find(a), find(b)
            if ra != rb:
                parent[ra] = rb
        roots = np.array([find(i) for i in range(n)]) if n else np.zeros(0, int)
        out = []
        uniq, inv = np.unique(roots, return_inverse=True)
        tri_root = inv[self.t[:, 0]] if len(self.t) else np.zeros(0, int)
        for k in range(len(uniq)):
            vi = np.flatnonzero(inv == k)
            ti = np.flatnonzero(tri_root == k)
            if len(ti):
                out.append(_Island(self, vi, ti))
        return out


class _Island:
    def __init__(self, mesh, vi, ti):
        self.mesh = mesh
        self.vi = vi
        self.ti = ti
        self.v = mesh.v[vi]
        self.lo = self.v.min(0)
        self.hi = self.v.max(0)
        self.area = float(mesh.tri_area[ti].sum())
        remap = -np.ones(len(mesh.v), np.int64)
        remap[vi] = np.arange(len(vi))
        self.tris = remap[mesh.t[ti]]
        self.bvh = BVHTree.FromPolygons([tuple(p) for p in self.v], [tuple(int(i) for i in t) for t in self.tris], all_triangles=True)
        self.part = None


def _sample(a, n, seed=0):
    if len(a) <= n:
        return a
    rs = np.random.RandomState(seed)
    return a[rs.choice(len(a), n, replace=False)]


def _gap(a, b):
    """Distance between two islands (0 when one pokes into the other)."""
    if np.any(a.lo > b.hi + 0.5) or np.any(b.lo > a.hi + 0.5):
        return float(np.linalg.norm(np.maximum(np.maximum(a.lo - b.hi, b.lo - a.hi), 0.0)))
    best = 1e9
    for p, tree in ((a, b), (b, a)):
        pts = _sample(p.v, 400, 7)
        for q in pts:
            hit = tree.bvh.find_nearest(tuple(q))
            if hit[0] is None:
                continue
            d = hit[3]
            # inside the other island: a contact, not a gap
            if np.dot(q - np.array(hit[0]), np.array(hit[1])) < 0:
                return 0.0
            best = min(best, d)
            if best < 1e-4:
                return best
    return best


# ---------------------------------------------------------------- primitive detection

def _primitive_kind(isl, min_verts=6):
    """Which raw primitive an island is, if any: "sphere", "ellipsoid", "cylinder", "cone", "torus", "box". The test is about the
    surface being exactly that shape to within 0.6% of its size: a lathe with wobble, a beveled plank or a chipped stone isn't."""
    v = isl.v
    size = np.linalg.norm(isl.hi - isl.lo)
    if len(v) < min_verts or size < 1e-6:
        return None
    # box: a few exact face directions making right angles, covering everything
    m = isl.mesh
    n = m.tri_normal[isl.ti]
    w = m.tri_area[isl.ti]
    key = np.round(n, 2)
    uniq, inv = np.unique(key, axis=0, return_inverse=True)
    inv = np.asarray(inv).ravel()
    area = np.bincount(inv, weights=w, minlength=len(uniq))
    if len(uniq) <= 6:
        return "box"
    top = np.argsort(-area)[:6]
    if area[top].sum() > 0.97 * w.sum() and len(uniq) < 20:
        return "box"
    c = (isl.lo + isl.hi) / 2
    q = v - v.mean(0)
    cov = q.T @ q / len(q)
    vals, vecs = np.linalg.eigh(cov)
    if vals[0] < 1e-12:
        return None
    q_axes = (v - c) @ vecs
    # cylinder / cone: around a principal axis, the radius is a linear function of the axial position, except for flat caps
    band = 0.006 * size
    for ax in range(3):
        h = q_axes[:, ax]
        others = [i for i in range(3) if i != ax]
        rad = np.linalg.norm(q_axes[:, others], axis=1)
        side = rad > rad.max() * 0.25  # off the axis: the side wall (and the caps' rims)
        if side.sum() < 6:
            continue
        tol = 0.01 * rad.max()  # (relative to the section, or every long thin board would count)
        ring_ok = True
        hs = np.round(h[side] / max(band, 1e-6))
        for u in np.unique(hs):  # per height band: the radius is constant around, a surface of revolution
            sel = rad[side][hs == u]
            if len(sel) >= 3 and sel.std() > tol:
                ring_ok = False
                break
        if not ring_ok:
            continue
        A = np.stack([h[side], np.ones(side.sum())], 1)
        sol, res, *_ = np.linalg.lstsq(A, rad[side], rcond=None)
        err = np.abs(A @ sol - rad[side]).max()
        if err <= tol * 1.5:
            return "cylinder" if abs(sol[0]) < 0.01 else "cone"
    # torus: a constant distance to a circle
    for ax in range(3):
        h = q_axes[:, ax]
        others = [i for i in range(3) if i != ax]
        rad = np.linalg.norm(q_axes[:, others], axis=1)
        R = rad.mean()
        tube = np.sqrt((rad - R) ** 2 + h * h)
        if R > 0 and tube.std() / max(tube.mean(), 1e-9) < 0.012 and tube.mean() < R:
            return "torus"
    # sphere / ellipsoid: every vertex on one quadric a x^2 + b y^2 + c z^2 = 1 in the principal axes
    A = q_axes ** 2
    sol, *_ = np.linalg.lstsq(A, np.ones(len(A)), rcond=None)
    if (sol > 0).all():
        err = np.abs(A @ sol - 1.0).max()
        ext = q_axes.max(0) - q_axes.min(0)
        real_axes = (1.0 / np.sqrt(sol) < ext * 0.62).all()  # (a board's few section points also fit one, with an endless axis)
        if err < 0.015 and real_axes:
            spread = math.sqrt(sol.max() / sol.min())
            return "sphere" if spread < 1.03 else "ellipsoid"
    return None


# ---------------------------------------------------------------- the checks

def _add(rep, name, ok, detail, advice=""):
    rep["checks"].append({"check": name, "pass": bool(ok), "detail": detail, "advice": "" if ok else advice})
    return ok


def _load_plan(plan):
    if isinstance(plan, str):
        with open(plan) as f:
            return json.load(f)
    return plan


def _collect(parts):
    out = {}
    if isinstance(parts, dict):
        for k, v in parts.items():
            out[k] = list(v) if isinstance(v, (list, tuple)) else [v]
    else:
        for o in parts if isinstance(parts, (list, tuple)) else [parts]:
            name = o.get("part") or o.name.split(".")[0]
            out.setdefault(name, []).append(o)
    return out


def check(parts, plan, out=None, verbose=True):
    """Measures the built parts against a part plan (dict or JSON path). Writes JSON to `out`, prints a table, returns the
    report dict: {"pass": bool, "failed": [names], "checks": [{check, pass, detail, advice}], "parts": {...}, ...}."""
    plan = _load_plan(plan)
    th = dict(THRESHOLDS)
    th.update(plan.get("thresholds", {}))
    bypart = _collect(parts)
    plan_parts = {p["name"]: p for p in plan.get("parts", [])}
    rep = {"asset": plan.get("asset", "?"), "checks": [], "parts": {}, "thresholds": th}
    meshes = {name: [_Mesh(o) for o in obs] for name, obs in bypart.items()}
    islands = []
    for name, ms in meshes.items():
        for m in ms:
            for isl in m.islands:
                isl.part = name
                islands.append(isl)
    all_v = np.concatenate([m.v for ms in meshes.values() for m in ms]) if islands else np.zeros((1, 3))
    lo, hi = all_v.min(0), all_v.max(0)
    size = hi - lo
    diag = float(np.linalg.norm(size))
    rep["bbox"] = {"min": lo.round(4).tolist(), "max": hi.round(4).tolist(), "size": size.round(4).tolist()}

    # parts present
    missing = [n for n in plan_parts if n not in meshes]
    extra = [n for n in meshes if plan_parts and n not in plan_parts]
    _add(rep, "parts_present", not missing and not extra, f"missing {missing}, unplanned {extra}" if (missing or extra) else f"{len(meshes)} parts",
         "Build every planned part and plan every built part (ob['part'] names it).")

    # per-part bbox against the plan
    bad = []
    for name, ms in meshes.items():
        v = np.concatenate([m.v for m in ms])
        plo, phi = v.min(0), v.max(0)
        info = {"center": ((plo + phi) / 2).round(4).tolist(), "size": (phi - plo).round(4).tolist(),
                "tris": int(sum(len(m.t) for m in ms)), "islands": sum(len(m.islands) for m in ms)}
        rep["parts"][name] = info
        p = plan_parts.get(name)
        if not p or "size" not in p:
            continue
        ps = np.asarray(p["size"], np.float64)
        pc = np.asarray(p["center"], np.float64)
        tol = np.maximum(ps * p.get("tol", th["bbox_tol"]), 0.01)
        ds = (phi - plo) - ps
        dc = (plo + phi) / 2 - pc
        info["size_delta"] = ds.round(4).tolist()
        info["center_delta"] = dc.round(4).tolist()
        if np.any(np.abs(ds) > tol) or np.any(np.abs(dc) > tol):
            bad.append(f"{name}: size off by {np.round(ds, 3).tolist()}, centre by {np.round(dc, 3).tolist()} (tol {np.round(tol, 3).tolist()})")
    _add(rep, "part_bbox", not bad, "; ".join(bad) if bad else "every part within tolerance",
         "Move or resize the part, or fix the plan if the plan was wrong: say which.")

    # islands per part
    bad = []
    for name, p in plan_parts.items():
        if name not in rep["parts"]:
            continue
        want = p.get("islands", [1, 1])
        a, b = (want, want) if isinstance(want, (int, float)) else want
        got = rep["parts"][name]["islands"]
        if not (a <= got <= b):
            bad.append(f"{name}: {got} loose pieces, plan says {a}-{b}")
    _add(rep, "loose_islands", not bad, "; ".join(bad) if bad else f"{len(islands)} loose pieces in all",
         "Stray pieces: merge them into the part, or state the count in the plan (islands).")

    # floating: contact graph from the ground
    n = len(islands)
    gap = th["gap_m"]
    gaps = {}
    adj = [[] for _ in range(n)]
    lows = np.array([isl.lo for isl in islands]).reshape(-1, 3)
    highs = np.array([isl.hi for isl in islands]).reshape(-1, 3)
    for i in range(n):
        a = islands[i]
        near = ~(np.any(a.lo > highs + gap * 3, axis=1) | np.any(lows > a.hi + gap * 3, axis=1))  # (thousands of cards: test boxes in bulk)
        for j in np.flatnonzero(near).tolist():
            if j <= i:
                continue
            d = _gap(a, islands[j])
            gaps[(i, j)] = d
            if d <= gap:
                adj[i].append(j)
                adj[j].append(i)
    ground_z = 0.0
    frees = {nm for nm, p in plan_parts.items() if p.get("attach") == "free"}
    seen = set(i for i in range(n) if islands[i].lo[2] <= ground_z + gap or islands[i].part in frees)
    if not seen and n:  # nothing touches the ground: check from the largest piece so the ground check reports it, not everything
        seen = {max(range(n), key=lambda i: islands[i].area)}
    stack = list(seen)
    while stack:
        i = stack.pop()
        for j in adj[i]:
            if j not in seen:
                seen.add(j)
                stack.append(j)
    floating = []
    grounded = sorted(seen)
    left = [i for i in range(n) if i not in seen]
    done = set()
    for i0 in left:  # pieces can float together: report each connected cluster once, with its gap to whatever stands on the ground
        if i0 in done:
            continue
        cluster = []
        stack = [i0]
        done.add(i0)
        while stack:
            i = stack.pop()
            cluster.append(i)
            for j in adj[i]:
                if j not in done and j not in seen:
                    done.add(j)
                    stack.append(j)
        near = 1e9
        for i in cluster:
            a_ = islands[i]
            if grounded:
                box = np.maximum(np.maximum(a_.lo - highs[grounded], lows[grounded] - a_.hi), 0.0)
                dist = np.linalg.norm(box, axis=1)
                for k in np.argsort(dist)[:6].tolist():
                    j = grounded[k]
                    d = gaps.get((min(i, j), max(i, j)))
                    near = min(near, d if d is not None else _gap(a_, islands[j]))
        c_lo = np.min([islands[i].lo for i in cluster], axis=0)
        c_hi = np.max([islands[i].hi for i in cluster], axis=0)
        floating.append({"part": islands[cluster[0]].part, "pieces": len(cluster), "gap_m": round(float(near), 4), "center": ((c_lo + c_hi) / 2).round(3).tolist()})
    rep["floating"] = floating
    _add(rep, "floating", not floating,
         "; ".join(f"{f['part']}{' (' + str(f['pieces']) + ' pieces together)' if f['pieces'] > 1 else ''} at {f['center']} floats {f['gap_m'] * 100:.1f} cm from anything grounded" for f in floating[:6]) if floating else f"all {n} pieces connected to the ground (gaps under {gap * 100:.0f} cm)",
         "Snap the part to contact and sink it 2-5 cm into its parent, or add joinery that bridges it.")

    # attachments named in the plan
    bad = []
    for name, p in plan_parts.items():
        at = p.get("attach")
        if at in (None, "free") or name not in meshes:
            continue
        mine = [i for i in range(n) if islands[i].part == name]
        if at == "ground":
            d = min((float(islands[i].lo[2]) for i in mine), default=1e9)
            if d > gap:
                bad.append(f"{name} should touch the ground; its lowest point is {d * 100:.1f} cm up")
        elif at in meshes:
            other = [i for i in range(n) if islands[i].part == at]
            best = 1e9
            for i in mine:
                for j in other:
                    best = min(best, gaps.get((min(i, j), max(i, j)), 1e9))
            if best > gap:
                bad.append(f"{name} should attach to {at}: gap {best * 100:.1f} cm")
        else:
            bad.append(f"{name} attaches to unknown part {at}")
    _add(rep, "attachments", not bad, "; ".join(bad) if bad else "every planned attachment touches", "Fix the part's position, or its parent in the plan.")

    # overlaps (information: joinery is fine) and coplanar faces (always bad)
    overlap_pairs = []
    coplanar_area = 0.0
    coplanar_where = []
    for (i, j), d in gaps.items():
        if d > gap:
            continue
        a, b = islands[i], islands[j]
        hits = a.bvh.overlap(b.bvh)
        if hits:
            overlap_pairs.append((a.part, b.part, len(hits)))
        small, big = (a, b) if len(a.ti) < len(b.ti) else (b, a)
        m = small.mesh
        cen, nor, ar = m.tri_center[small.ti], m.tri_normal[small.ti], m.tri_area[small.ti]
        tris_v = m.v[m.t[small.ti]]
        for k in range(len(cen)):
            hit = big.bvh.find_nearest(tuple(cen[k]))
            if hit[0] is not None and hit[3] < 0.0008 and abs(float(np.dot(nor[k], np.array(hit[1])))) > 0.995:
                # the whole triangle has to lie on the other surface, not only its centre
                corners = [big.bvh.find_nearest(tuple(q)) for q in tris_v[k]]
                if all(h[0] is not None and h[3] < 0.0015 for h in corners):
                    coplanar_area += float(ar[k])
                    if len(coplanar_where) < 4:
                        coplanar_where.append(f"{a.part}/{b.part}")
    rep["overlaps"] = [{"a": a, "b": b, "triangle_pairs": c} for a, b, c in overlap_pairs][:30]
    rep["coplanar_area_m2"] = round(coplanar_area, 6)
    _add(rep, "coplanar_faces", coplanar_area <= th["coplanar_area"], f"{coplanar_area * 1e4:.1f} cm2 of coincident faces {sorted(set(coplanar_where))}" if coplanar_area else "none",
         "Z-fighting: offset the part by a centimetre, embed it, or union it.")

    # ground contact
    gr = plan.get("ground", {"sink_min": 0.0, "sink_max": 0.5})
    low = float(lo[2])
    ok = -gr.get("sink_max", 0.5) <= low <= -gr.get("sink_min", 0.0) + gap
    rep["ground"] = {"lowest_z": round(low, 4)}
    _add(rep, "ground_contact", ok, f"lowest point z = {low * 100:.1f} cm (allowed {-gr.get('sink_max', 0.5) * 100:.1f} to {-gr.get('sink_min', 0.0) * 100:.1f} cm)",
         "shapes.snap_to_ground(obs, sink=0.03): sink it, never hover. Village walls reach 0.3-0.4 m down.")

    # mirror symmetry
    scores = {}
    if islands:
        for axis in (0, 1):
            c = (lo[axis] + hi[axis]) / 2
            ds = []
            weights = []
            # (the largest 200 pieces are plenty: a tree's thousand cards won't change the verdict)
            for isl in sorted(islands, key=lambda q: -q.area)[:200]:
                pts = _sample(isl.v, 300 if n < 50 else 60, 11).copy()
                pts[:, axis] = 2 * c - pts[:, axis]
                best = np.full(len(pts), 1e9)
                near = ~(np.any(pts.min(0) > highs + 0.05, axis=1) | np.any(lows > pts.max(0) + 0.05, axis=1))
                for t in np.flatnonzero(near).tolist():
                    other = islands[t]
                    for k, q in enumerate(pts):
                        hit = other.bvh.find_nearest(tuple(q))
                        if hit[0] is not None:
                            best[k] = min(best[k], hit[3])
                best = np.where(best > 1e8, diag, best)
                ds.append(best.mean() * isl.area)
                weights.append(isl.area)
            scores["XY"[axis]] = float(sum(ds) / max(sum(weights), 1e-9) / max(diag, 1e-9))
    rep["mirror_score"] = {k: round(v, 5) for k, v in scores.items()}
    mm = max(scores.values()) if scores else 0.0
    _add(rep, "not_too_perfect", mm >= th["mirror_min"], f"mirror distance / size X {scores.get('X', 0):.4f}, Y {scores.get('Y', 0):.4f} (needs one above {th['mirror_min']})",
         "Too symmetric: wobble, lean, lattice_jitter, per-unit randomness, and one deliberate asymmetry (a chip, a repair, one odd handle).")

    # repeated units
    groups = {}
    for name, p in plan_parts.items():
        if p.get("repeat"):
            groups.setdefault(p["repeat"], []).append(name)
    bad = []
    rep["repeat_groups"] = {}
    for g, names in groups.items():
        units = [isl for isl in islands if isl.part in names]
        if len(units) < 2:
            continue
        dims = np.array([np.sort(isl.hi - isl.lo) for isl in units])
        cv = dims.std(0) / np.maximum(dims.mean(0), 1e-6)
        edges = []
        for isl in units:
            t = isl.tris
            e = np.linalg.norm(isl.v[t[:, 0]] - isl.v[t[:, 1]], axis=1)
            edges.append(e.mean())
        ecv = float(np.std(edges) / max(np.mean(edges), 1e-9))
        val = float(max(cv.max(), ecv))
        rep["repeat_groups"][g] = {"units": len(units), "size_cv": np.round(cv, 3).tolist(), "edge_cv": round(ecv, 3)}
        if val < th["repeat_cv_min"]:
            bad.append(f"{g}: {len(units)} units differ by only {val * 100:.1f}%")
    _add(rep, "repeated_units_vary", not bad, "; ".join(bad) if bad else (f"{len(rep['repeat_groups'])} groups vary" if rep["repeat_groups"] else "no repeat groups"),
         "Clones: per-unit scale +-10-25%, rotation 1-5 degrees, taper. shapes.array_along_curve takes a unit(i, rng) function for this.")

    # triangles
    total = int(sum(len(m.t) for ms in meshes.values() for m in ms))
    rep["tris"] = total
    budget = plan.get("budget_tris")
    lo_b, hi_b = (budget if isinstance(budget, (list, tuple)) else (0, budget)) if budget else (0, 10 ** 9)
    _add(rep, "triangle_budget", lo_b <= total <= hi_b, f"{total} tris (budget {lo_b}-{hi_b})", "Decimate flat areas, keep silhouette edges; or justify a higher budget in the plan.")

    # manifold
    bad = []
    for name, ms in meshes.items():
        nm = sum(m.nonmanifold for m in ms)
        bd = sum(m.boundary for m in ms)
        lone = sum(m.lone for m in ms)
        p = plan_parts.get(name, {})
        rep["parts"][name].update({"non_manifold": nm, "boundary_edges": bd, "lone_verts": lone})
        if nm > th["non_manifold_max"]:
            bad.append(f"{name}: {nm} non-manifold edges")
        if bd and not p.get("open"):
            bad.append(f"{name}: {bd} open edges")
        if lone > th["lone_verts_max"]:
            bad.append(f"{name}: {lone} lone vertices")
    _add(rep, "manifold", not bad, "; ".join(bad[:6]) if bad else "closed and manifold", "Close the mesh (shapes.cleanup, caps), or set open: true on cards and shells.")

    # scale against real sizes
    bad = []
    measured = []
    for kind, v in [(plan.get("kind"), all_v)] + [(p.get("kind"), np.concatenate([m.v for m in meshes[nm]])) for nm, p in plan_parts.items() if nm in meshes and p.get("kind")]:
        if not kind:
            continue
        if kind not in REAL_SIZES:
            bad.append(f"unknown kind {kind}: add it to report.REAL_SIZES")
            continue
        ax, a, b = REAL_SIZES[kind]
        ext = v.max(0) - v.min(0)
        val = float(max(ext[0], ext[1]) if ax == "xy" else v[:, 2].max())  # height above the ground, not counting what's buried
        measured.append(f"{kind} {val:.2f} m (real {a}-{b})")
        if not (a <= val <= b):
            bad.append(f"{kind} is {val:.2f} m; real ones are {a}-{b} m")
    _add(rep, "real_scale", not bad, "; ".join(bad) if bad else ("; ".join(measured) or "no kind given"), "Scale it: people will stand next to this.")

    # raw primitives
    area_all = sum(isl.area for isl in islands) or 1.0
    prim_area = 0.0
    prims = []
    for isl in islands:
        p = plan_parts.get(isl.part, {})
        if p.get("allow_primitive"):
            continue
        kind = _primitive_kind(isl)
        if kind:
            prim_area += isl.area
            prims.append(f"{isl.part}={kind}")
    share = prim_area / area_all
    rep["primitive_share"] = round(share, 3)
    rep["primitives"] = sorted(set(prims))
    _add(rep, "no_raw_primitives", share <= th["primitive_share_max"], f"{share * 100:.0f}% of the surface is a raw primitive: {rep['primitives'][:8]}" if prims else "none",
         "Lathe profiles, sweeps, planar cuts, chamfers: never leave a raw sphere, cylinder or cube visible.")

    # faceting
    fac_area = 0.0
    tot_area = 0.0
    for name, ms in meshes.items():
        if plan_parts.get(name, {}).get("flat_ok"):
            continue
        for m in ms:
            tot_area += float(m.tri_area.sum())
            fac_area += float(m.tri_area[~m.tri_smooth].sum()) if len(m.t) else 0.0
    fshare = fac_area / max(tot_area, 1e-9)
    rep["flat_shaded_share"] = round(fshare, 3)
    _add(rep, "shading", fshare <= th["faceted_share_max"], f"{fshare * 100:.0f}% of the surface is flat shaded", "shapes.smooth_shade(ob, 40) or bevel_stack; use flat_ok: true only for a deliberate faceted look.")

    rep["failed"] = [c["check"] for c in rep["checks"] if not c["pass"]]
    rep["pass"] = not rep["failed"]
    if out:
        os.makedirs(os.path.dirname(os.path.abspath(out)), exist_ok=True)
        with open(out, "w", encoding="utf-8", newline="\n") as f:
            json.dump(rep, f, indent=1)
    if verbose:
        print_table(rep)
    return rep


def print_table(rep):
    """Prints a report dict as a pass/fail table."""
    print(f"\nGEOMETRY REPORT: {rep['asset']}  {'PASS' if rep['pass'] else 'FAIL'}  ({rep.get('tris', '?')} tris, size {rep.get('bbox', {}).get('size')})")
    for c in rep["checks"]:
        print(f"  {'pass' if c['pass'] else 'FAIL'}  {c['check']:<22} {c['detail']}")
        if c["advice"]:
            print(f"        -> {c['advice']}")
    print()
