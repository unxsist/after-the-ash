"""The deer: a doe modelled by silhouette matching against her concept (art/inbox/fauna_doe_*), skinned on a 31-bone quadruped skeleton, her coat projected from the concept's views.

    blender -b --factory-startup --python-exit-code 1 --python art/blender/fauna/deer.py -- [--voxel=0.005] [--tris=7000] [--fast] [--no-sheet] [--out=build/fauna/deer]

Writes to game/assets/models/fauna/: deer.glb (near, TEXCOORD_0 = texture UV, TEXCOORD_2..5 = bone columns and weights), deer_far.glb, deer_far2.glb, deer_vat.exr (RGBA32F bone columns: bone b owns
columns 2b, translation, and 2b + 1, rotation quaternion, in Godot axes; row = frame), deer.json (clip table); and to game/assets/textures/fauna/: deer_albedo.jpg, deer_normal.png, deer_orm.png.
Nose toward Godot -Z, feet at Y = 0, as before. See the working notes
"""
import json
import math
import os
import sys
import time

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, os.path.join(os.path.dirname(os.path.dirname(HERE)), "tools"))

import bpy  # noqa: E402
import numpy as np  # noqa: E402

import deer_paint as Paint  # noqa: E402
import deer_rig as R  # noqa: E402
import deer_sculpt as S  # noqa: E402
import deer_skin as W  # noqa: E402
import lib  # noqa: E402
from lib import bake, compat, export, img, report, rig, sdf, shapes, uv  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
ROOT = lib.ROOT
OUT = os.path.join(ROOT, ARGS.get("out", "build/fauna/" + {"doe": "deer", "stag": "stag", "fawn": "fawn"}[ARGS.get("variant", "doe")]))
VARIANT = ARGS.get("variant", "doe")  # premium fauna: doe, stag or fawn: other flesh and coat on the same skeleton and clips
S.set_variant(VARIANT)
S.NOSE_V2 = "old-nose" not in ARGS
NAME = {"doe": "deer", "stag": "deer_stag", "fawn": "deer_fawn"}[VARIANT]
# A test build (--out=...) writes everything under that folder; only the plain build touches the shipped assets.
MODELS = os.path.join(OUT, "assets") if "out" in ARGS else os.path.join(lib.MODELS, "fauna")
TEX = os.path.join(OUT, "assets") if "out" in ARGS else os.path.join(lib.TEXTURES, "fauna")
VOXEL = float(ARGS.get("voxel", "0.005"))
TRIS = int(ARGS.get("tris", {"doe": "7000", "stag": "8000", "fawn": "6000"}[VARIANT]))
TRIS_FAR = int(ARGS.get("far", {"doe": "1500", "stag": "2000", "fawn": "1300"}[VARIANT]))
TRIS_FAR2 = int(ARGS.get("far2", {"doe": "420", "stag": "560", "fawn": "400"}[VARIANT]))
SIZE = int(ARGS.get("size", "2048"))  # (the fawn at 1024: its normal map at 512 showed the fur strokes as a dotted grid on the cheek)

SIDE = os.path.join(ROOT, "art/inbox/fauna_doe_side/doe_side.png")
TOP_REAR = os.path.join(ROOT, "art/inbox/fauna_doe_top_rear/doe_top_rear.png")
FRONT = os.path.join(ROOT, "art/inbox/fauna_doe_front/doe_front.png")
TURN = os.path.join(ROOT, "art/inbox/fauna_doe_turnaround/doe_turnaround.png")
EARS = os.path.join(ROOT, "art/inbox/fauna_doe_ears/doe_ears.png")
HEAD = os.path.join(ROOT, "art/inbox/fauna_doe_head_side/doe_head_side.png")
# (send-back round: edits of those two on the same pixels: a dark wet eye, the nose, a shadowed inner ear)
for _name in ("HEAD", "EARS"):
    _later = os.path.join(ROOT, {"HEAD": "art/inbox/fauna_r_doe_head2/doe_head2.png", "EARS": "art/inbox/fauna_r_doe_ears2/doe_ears2.png"}[_name])
    if os.path.exists(_later) and "old-face" not in ARGS:
        globals()[_name] = _later
STAG_SIDE = os.path.join(ROOT, "art/inbox/fauna_stag_side/stag_side.png")
STAG_TURN = os.path.join(ROOT, "art/inbox/fauna_stag_turnaround/stag_turnaround.png")
FAWN_SIDE = os.path.join(ROOT, "art/inbox/fauna_fawn_side/fawn_side.png")

def paint_jobs(variant):
    """The paint-overs that exist: the relay's paintings on this deer's own silhouette (art/jobs/fauna_r/make_prompts.py)."""
    out = []
    for view, opts in (("side", {}), ("rear", {"k": 1.0, "bias": 0.06}), ("top", {"power": 3.0, "k": 0.9}), ("front", {"power": 3.0, "k": 1.0, "bias": 0.04, "front": True})):
        png = os.path.join(ROOT, f"art/inbox/fauna_r_{variant}_{view}/{variant}_{view}.png")
        for tag in ("2", "3"):
            later = os.path.join(ROOT, f"art/inbox/fauna_r_{variant}_{view}{tag}/{variant}_{view}{tag}.png")
            if os.path.exists(later):
                png = later  # (a later round of the same view, on the same under-drawing)
        cam = os.path.join(ROOT, f"art/jobs/fauna_r/{variant}_{view}.json")
        if os.path.exists(png) and "no-jobs" not in ARGS:
            # (the fawn's face is painted with its coat: the doe's large head painting is a grown animal's)
            # (send-back round: the doe's neck and hips and the stag's antlers changed after their under-drawings; the bounding-box fit then lined up the ears or the
            # antler tips and slid the rump patch. The camera alone is exact for everything that didn't move.)
            out.append(dict(name=f"{variant}_{view}", view=view, png=png, cam=cam, paint_head=variant == "fawn" and view in ("side", "front"), fit=variant == "fawn", **opts))
    return out


# Stage 2: the part plan. One watertight skin: the parts are in the field (deer_sculpt.py), so the report checks the whole animal's size and footprint, and each part's box on the separate fields in deer_fit.
PLAN = {
    "asset": "deer",
    "kind": "deer",
    "budget_tris": [3000, 8000],
    "ground": {"sink_min": 0.0, "sink_max": 0.02},
    "thresholds": {"mirror_min": 0.0},  # a deer is bilaterally symmetric at rest, on purpose; the asymmetry comes from the clips, the per-instance scale and coat. Said in the pilot doc.
    "parts": [{"name": "deer", "center": [0.0, 0.234, 0.78], "size": [0.5, 1.75, 1.555], "attach": "ground", "material": "deer", "tol": 0.1, "kind": "deer"}],
}
if VARIANT == "stag":
    # (rest size, before the instance's 1.1; to the antler tips)
    report.REAL_SIZES["stag"] = ("z", 1.6, 2.4)
    PLAN.update(asset="deer_stag", kind="stag", budget_tris=[4000, 9000])
    PLAN["parts"] = [{"name": "deer", "center": [0.0, 0.18, 1.0], "size": [0.98, 1.62, 2.0], "attach": "ground", "material": "deer", "tol": 0.12, "kind": "stag"}]  # (0.62 before the send-back round: the ten-point rack spans 0.99 m)
if VARIANT == "fawn":
    # (rest size on the shared skeleton: the instance's 0.62 makes it a 1.06 m calf)
    report.REAL_SIZES["fawn"] = ("z", 1.2, 1.7)
    PLAN.update(asset="deer_fawn", kind="fawn")
    PLAN["parts"] = [{"name": "deer", "center": [0.0, 0.175, 0.621], "size": [0.5, 1.433, 1.245], "attach": "ground", "material": "deer", "tol": 0.1, "kind": "fawn"}]


def log(*a):
    print(*a, flush=True)


# ---------------------------------------------------------------- mesh

def build_high(voxel=VOXEL, field=S.field, lo=S.LO, hi=S.HI, name="deer_high"):
    grid = S.narrow_band(field, lo, hi, voxel)
    v, q = S.mesh_grid(grid, lo, voxel)
    ob = sdf.mesh_object(name, v, q)
    # (a bubble inside the skull or where tines cross is a loose piece: only the animal stays)
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.verts.ensure_lookup_table()
    seen = np.zeros(len(bm.verts), bool)
    groups = []
    for i in range(len(bm.verts)):
        if seen[i]:
            continue
        stack = [i]
        seen[i] = True
        g = []
        while stack:
            k = stack.pop()
            g.append(k)
            for e in bm.verts[k].link_edges:
                o = e.other_vert(bm.verts[k]).index
                if not seen[o]:
                    seen[o] = True
                    stack.append(o)
        groups.append(g)
    if len(groups) > 1:
        groups.sort(key=len, reverse=True)
        doomed = [bm.verts[k] for g in groups[1:] for k in g]
        log(f"high: {len(groups) - 1} loose pieces removed ({len(doomed)} verts)")
        bmesh.ops.delete(bm, geom=doomed, context="VERTS")
        bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    ob.data.shade_smooth()
    log(f"high: {len(v)} verts")
    return ob


def _decimate_where(ob, test, target):
    """Collapse decimation of the faces whose centres pass test(points), to about `target` triangles. (The modifier's vertex group doesn't do this: it erased the legs in testing.)"""
    import bmesh
    compat.select_only(ob)
    bpy.ops.object.mode_set(mode="EDIT")
    bm = bmesh.from_edit_mesh(ob.data)
    bm.faces.ensure_lookup_table()
    centres = np.array([f.calc_center_median() for f in bm.faces], np.float32)
    keep = test(centres)
    count = 0
    for v in bm.verts:
        v.select_set(False)
    for f, k in zip(bm.faces, keep):
        f.select_set(bool(k))
        if k:
            count += sum(len(f.verts) - 2 for _ in (0,))
    bm.select_flush_mode()
    bmesh.update_edit_mesh(ob.data)
    ratio = min(1.0, target / max(count, 1))
    if ratio < 1.0:
        bpy.ops.mesh.decimate(ratio=ratio, use_vertex_group=False, use_symmetry=True, symmetry_axis="X")
    bpy.ops.object.mode_set(mode="OBJECT")


def is_head(P):
    P = S.paint_coords(P)  # (its head isn't where the sheet's doe has it)
    return (P[:, 2] > R.Zd(235)) & (P[:, 1] > R.Yd(1060))


def is_foot(P):
    return P[:, 2] < 0.13


def is_antler(P):
    if not S.ANTLER:
        return np.zeros(len(P), bool)
    pt = S.parts(np.asarray(P, np.float32))
    return pt["antler"] < np.minimum(np.minimum(pt["head"], pt["neck"]), np.minimum(pt["ear.R"], pt["ear.L"])) - 0.004


def build_low(high, tris=TRIS, name="deer"):
    """The budget goes where the eye goes: the head and ears, then the hooves, then the rest. All symmetric."""
    low = shapes.duplicate(high, name)
    shapes.triangulate(low)
    t_head, t_foot = int(tris * 0.24), int(tris * 0.08)
    t_ant = int(tris * 0.26) if S.ANTLER else 0
    if t_ant:
        t_head = int(tris * 0.2)
        _decimate_where(low, is_antler, t_ant)
    _decimate_where(low, lambda P: is_head(P) & ~is_antler(P), t_head)
    _decimate_where(low, is_foot, t_foot)
    _decimate_where(low, lambda P: ~(is_head(P) | is_foot(P) | is_antler(P)), tris - t_head - t_foot - t_ant)
    shapes.triangulate(low)
    # slivers from the collapses: they unwrap badly and bake to nonsense
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(low.data)
    bmesh.ops.dissolve_degenerate(bm, dist=1e-4, edges=bm.edges[:])
    bmesh.ops.triangulate(bm, faces=bm.faces[:])
    bm.to_mesh(low.data)
    bm.free()
    low.data.update()
    low.data.shade_smooth()
    v = shapes.verts_of(low)
    log(f"low: {shapes.tri_count(low)} tris; bounds {v.min(0).round(3)} {v.max(0).round(3)}")
    return low


def mark_chart_seams(ob, min_faces=14):
    """Seams from anatomy instead of Smart UV's 200 scraps: one big chart per flank (head, neck and thigh in one piece), the back, the belly, the chest, the rump; each lower leg in an outer and an inner
    half; each ear's two faces. Charts by the dominant direction of smoothed normals, tiny ones merged into a neighbour. The coat is projected in 3D, so seams can land anywhere; what matters is few islands (less
    bleeding at far mips) and more texels."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.verts.ensure_lookup_table()
    bm.faces.ensure_lookup_table()
    bm.edges.ensure_lookup_table()
    V = np.array([v.co for v in bm.verts], np.float32)
    N = np.array([v.normal for v in bm.verts], np.float64)
    adj = [[e.other_vert(v).index for e in v.link_edges] for v in bm.verts]
    for _ in range(10):
        N2 = N.copy()
        for i, nb in enumerate(adj):
            N2[i] = N[i] + N[nb].sum(0)
        N = N2 / np.maximum(np.linalg.norm(N2, axis=1, keepdims=True), 1e-9)
    fv = [[v.index for v in f.verts] for f in bm.faces]
    C = np.array([V[f].mean(0) for f in fv], np.float32)
    Fn = np.array([N[f].mean(0) for f in fv])
    pt = S.parts(C)
    ear = np.minimum(pt["ear.R"], pt["ear.L"]) < np.minimum(pt["head"], pt["neck"]) - 0.002
    fore = np.minimum(pt["fore.R"], pt["fore.L"])
    hind = np.minimum(pt["hind.R"], pt["hind.L"])
    lower_leg = (np.minimum(fore, hind) < pt["torso"] - 0.004) & (C[:, 2] < R.Z(590))
    Cd = S.paint_coords(C)
    is_head_c = (pt["head"] < pt["neck"] + 0.012) & (Cd[:, 1] > R.Yd(1100)) & (Cd[:, 2] > R.Zd(235))
    is_neck_c = (pt["neck"] < pt["torso"] - 0.012) & ~is_head_c
    labels = np.zeros(len(fv), np.int32)
    antler_c = is_antler(C)
    antler_g = S.antler_chart(C) if S.ANTLER else None
    for i in range(len(fv)):
        side = 0 if C[i, 0] >= 0 else 1
        lat = Fn[i, 0] * (1.0 if side == 0 else -1.0)
        if antler_c[i]:
            labels[i] = 200 + 10 * int(antler_g[i]) + side * 2 + (1 if lat > 0 else 0)
        elif ear[i]:
            _, _, n, _ = S.ear_frame(1.0 if side == 0 else -1.0)
            labels[i] = 100 + side * 2 + (1 if float(Fn[i] @ n) > 0 else 0)
        elif lower_leg[i]:
            k = 0 if fore[i] < hind[i] else 1
            labels[i] = 110 + k * 4 + side * 2 + (1 if lat > 0 else 0)
        else:
            # Head, neck and barrel are separate charts: in one piece the flattening squeezed the head to a corner of a disc. Each is cut by direction: the two sides, top, underside, ends.
            sc = (abs(Fn[i, 0]) * 1.35, Fn[i, 2], -Fn[i, 2] * 1.05, -Fn[i, 1] * 1.1, Fn[i, 1] * 1.05)
            j = int(np.argmax(sc))
            region = 0
            if is_head_c[i]:
                region = 40
            elif is_neck_c[i]:
                region = 20
            labels[i] = region + (1 + side if j == 0 else 2 + j)
    # connected charts; tiny ones go to their commonest neighbour
    nbf = [[o.index for e in f.edges for o in e.link_faces if o.index != f.index] for f in bm.faces]
    for _ in range(4):
        comp = np.full(len(fv), -1, np.int32)
        sizes = []
        for i in range(len(fv)):
            if comp[i] >= 0:
                continue
            c = len(sizes)
            comp[i] = c
            stack = [i]
            n = 0
            while stack:
                g = stack.pop()
                n += 1
                for o in nbf[g]:
                    if comp[o] < 0 and labels[o] == labels[g]:
                        comp[o] = c
                        stack.append(o)
            sizes.append(n)
        sizes = np.array(sizes)
        changed = 0
        for i in range(len(fv)):
            if sizes[comp[i]] < min_faces:
                around = [labels[o] for o in nbf[i] if comp[o] != comp[i]]
                if around:
                    vals, cnt = np.unique(around, return_counts=True)
                    labels[i] = vals[cnt.argmax()]
                    changed += 1
        if not changed:
            break
    seams = 0
    for e in bm.edges:
        lf = e.link_faces
        on = len(lf) == 2 and labels[lf[0].index] != labels[lf[1].index]
        e.seam = bool(on)
        seams += int(bool(on))
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    log(f"charts: {len(np.unique(comp))} pieces in {len(np.unique(labels))} labels, {seams} seam edges")


def uv_island_faces(bm, uvl):
    """Face index lists, one per UV island."""
    seen = set()
    out = []
    for f in bm.faces:
        if f.index in seen:
            continue
        stack = [f]
        seen.add(f.index)
        faces = []
        while stack:
            g = stack.pop()
            faces.append(g.index)
            for lp in g.loops:
                o = lp.link_loop_radial_next
                if o == lp or o.face.index in seen:
                    continue
                if (lp[uvl].uv - o.link_loop_next[uvl].uv).length < 1e-5 and (lp.link_loop_next[uvl].uv - o[uvl].uv).length < 1e-5:
                    seen.add(o.face.index)
                    stack.append(o.face)
        out.append(faces)
    return out


def weld_scraps(bm, uvl, islands, most=3):
    """Scraps of a face or two that the unwrap left alone get the UVs of the chart beside them. On their own they showed as pale diamonds down the spine: a few texels, mostly gutter. Collapsed onto the neighbour's edge they take its paint."""
    big = {}
    for n, faces in enumerate(islands):
        for i in faces:
            big[i] = n
    sizes = [len(f) for f in islands]
    welded = 0
    for faces in islands:
        if len(faces) > most:
            continue
        for i in faces:
            f = bm.faces[i]
            # the neighbour chart that shares the most with this face
            counts = {}
            for lp in f.loops:
                for o in lp.vert.link_loops:
                    if sizes[big[o.face.index]] > most:
                        counts[big[o.face.index]] = counts.get(big[o.face.index], 0) + 1
            if not counts:
                continue
            chart = max(counts, key=counts.get)
            got = []
            for lp in f.loops:
                hit = [o for o in lp.vert.link_loops if big[o.face.index] == chart]
                got.append(hit[0][uvl].uv.copy() if hit else None)
            known = [g for g in got if g is not None]
            mean = sum(known[1:], known[0].copy()) / len(known)
            for lp, g in zip(f.loops, got):
                lp[uvl].uv = g if g is not None else mean
            welded += 1
    log(f"uv: {welded} scrap faces welded to their neighbours")


def layout_uvs(ob, margin=0.006):
    """Texels where the eye goes: every island rescaled to its own density (the face and the ears get more), then packed. Rescaling by true 3D area also keeps scraps from blowing up (average_islands_scale made some sliver faces
    half the atlas)."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.faces.ensure_lookup_table()
    uvl = bm.loops.layers.uv.active
    weld_scraps(bm, uvl, uv_island_faces(bm, uvl))
    islands = uv_island_faces(bm, uvl)
    C = np.array([f.calc_center_median() for f in bm.faces], np.float32)
    pt = S.parts(C)
    Cd = S.paint_coords(C)
    head = (pt["head"] < pt["neck"] + 0.012) & (Cd[:, 1] > R.Yd(1100)) & (Cd[:, 2] > R.Zd(235))
    ear = np.minimum(pt["ear.R"], pt["ear.L"]) < np.minimum(pt["head"], pt["neck"]) - 0.002
    under = (C[:, 2] < R.Z(500)) & (np.abs(C[:, 0]) < 0.07) & (C[:, 1] > R.Y(500)) & (C[:, 1] < R.Y(900))
    antler = is_antler(C)
    for faces in islands:
        a3 = sum(bm.faces[i].calc_area() for i in faces)
        a2 = 0.0
        pts = []
        for i in faces:
            lps = bm.faces[i].loops
            uvs = [lp[uvl].uv.copy() for lp in lps]
            pts.extend(uvs)
            for k in range(1, len(uvs) - 1):
                e1 = uvs[k] - uvs[0]
                e2 = uvs[k + 1] - uvs[0]
                a2 += abs(e1.x * e2.y - e1.y * e2.x) * 0.5
        if a2 < 1e-12:
            # (a sliver with no UV area can still be long: left alone it spanned the atlas and the packer shrank every other island to a corner)
            c = pts[0]
            for i in faces:
                for lp in bm.faces[i].loops:
                    lp[uvl].uv = c
            continue
        idx = np.array(faces)
        d = 1.0
        if head[idx].mean() > 0.5:
            d = 2.1
        elif ear[idx].mean() > 0.5:
            d = 1.6
        elif under[idx].mean() > 0.5:
            d = 0.6
        elif antler[idx].mean() > 0.5:
            d = 1.3
        s = d * math.sqrt(max(a3, 1e-7) / a2)
        # (the area ratio blows up on a sliver: a thin island may be no longer in UV than it is in the world, or one sliver spans the atlas and the packer shrinks everything else to a corner)
        co = np.array([v.co for i in faces for v in bm.faces[i].verts], np.float64)
        extent = float(np.linalg.norm(co.max(0) - co.min(0)))
        bb0 = max(max(p.x for p in pts) - min(p.x for p in pts), max(p.y for p in pts) - min(p.y for p in pts))
        s = min(s, 1.5 * d * extent / max(bb0, 1e-9))
        if "uv-debug" in ARGS:
            log(f"island {len(faces)} faces, a3 {a3:.4f}, a2 {a2:.6f}, s {s:.3f}, scaled bbox {bb0 * s:.3f}")
        cx = sum(p.x for p in pts) / len(pts)
        cy = sum(p.y for p in pts) / len(pts)
        for i in faces:
            for lp in bm.faces[i].loops:
                u = lp[uvl].uv
                lp[uvl].uv = ((u.x - cx) * s + cx, (u.y - cy) * s + cy)
    count = len(islands)
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    compat.select_only(ob)
    bpy.ops.object.mode_set(mode="EDIT")
    bpy.ops.mesh.select_mode(type="FACE")
    bpy.ops.mesh.select_all(action="SELECT")
    compat.uv_select_all(ob)
    bpy.ops.uv.pack_islands(rotate=True, margin_method="FRACTION", margin=margin, shape_method="CONCAVE")
    bpy.ops.object.mode_set(mode="OBJECT")
    st = uv.stats(ob, 2048)
    if st["uv_coverage"] < 0.2:
        raise RuntimeError(f"UV pack came back tiny: {st}")  # (never ship it: the coat goes to a blur)
    # A face with no UV area sits on one texel, somewhere in the gutter: a pale speck on the coat. It takes the middle of its largest neighbour.
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.faces.ensure_lookup_table()
    uvl = bm.loops.layers.uv.active

    def uv_area(f):
        u = [lp[uvl].uv for lp in f.loops]
        return sum(abs((u[k] - u[0]).x * (u[k + 1] - u[0]).y - (u[k] - u[0]).y * (u[k + 1] - u[0]).x) * 0.5 for k in range(1, len(u) - 1))
    fixed = 0
    # (islands of a few faces too: a few texels in the gutter, whose mips take whatever island is beside them: pale diamonds on the neck and spine)
    scrap = set()
    for faces in uv_island_faces(bm, uvl):
        if len(faces) <= 4:
            scrap.update(faces)
    for f in bm.faces:
        if f.index in scrap or uv_area(f) < 1e-9:
            near = [o for v in f.verts for o in v.link_faces if o is not f and o.index not in scrap and uv_area(o) >= 1e-9]
            if near:
                g = max(near, key=uv_area)
                c = sum((lp[uvl].uv for lp in g.loops), g.loops[0][uvl].uv * 0.0) / len(g.loops)
                for lp in f.loops:
                    lp[uvl].uv = c
                fixed += 1
    bm.to_mesh(ob.data)
    bm.free()
    ob.data.update()
    log(f"uv: {fixed} faces with no UV area moved onto a neighbour")
    if "uv-debug" in ARGS:
        bm = bmesh.new()
        bm.from_mesh(ob.data)
        bm.faces.ensure_lookup_table()
        uvl = bm.loops.layers.uv.active
        for faces in uv_island_faces(bm, uvl):
            pts = np.array([[lp[uvl].uv.x, lp[uvl].uv.y] for i in faces for lp in bm.faces[i].loops])
            log("packed island", len(faces), pts.min(0).round(4), pts.max(0).round(4))
        bm.free()
    return count


def mesh_arrays(ob):
    """V, N per vertex (smooth), corner vertex indices, corner UVs, triangles as corner triples."""
    me = ob.data
    n = len(me.vertices)
    V = shapes.verts_of(ob).astype(np.float64)
    N = np.empty(n * 3, np.float32)
    me.vertices.foreach_get("normal", N)
    N = N.reshape(-1, 3).astype(np.float64)
    corner_v = np.empty(len(me.loops), np.int32)
    me.loops.foreach_get("vertex_index", corner_v)
    uvs = None
    if me.uv_layers:
        uvs = np.empty(len(me.loops) * 2, np.float64)
        me.uv_layers.active.data.foreach_get("uv", uvs)
        uvs = uvs.reshape(-1, 2)
    me.calc_loop_triangles()
    tl = np.empty(len(me.loop_triangles) * 3, np.int32)
    me.loop_triangles.foreach_get("loops", tl)
    return V, N, corner_v, uvs, tl.reshape(-1, 3)


# ---------------------------------------------------------------- surface

def fur_detail(albedo, normal_map, strength=0.55):
    """The painted strokes as relief: a little of the albedo's high-passed luma, added to the baked normal, so the fur catches the light where it's painted."""
    p = np.sqrt(np.maximum(img.luma(img.to_lin(albedo)), 0.0))
    hi = img.blur(p, 0.8, wrap=False) - img.blur(p, 7.0, wrap=False)
    s = hi / (hi.std() * 3.0 + 1e-6)
    s = np.clip(s, -1.0, 1.0)
    # (at the normal map's size)
    if s.shape[0] != normal_map.shape[0]:
        s = img.resize(s, normal_map.shape[1], normal_map.shape[0], "box")
    gx = (np.roll(s, -1, 1) - np.roll(s, 1, 1)) * 0.5 * strength
    gy = (np.roll(s, -1, 0) - np.roll(s, 1, 0)) * 0.5 * strength
    n = normal_map[..., :3] * 2.0 - 1.0
    out = np.stack([n[..., 0] - gx, n[..., 1] + gy, n[..., 2]], -1)
    out /= np.maximum(np.linalg.norm(out, axis=-1, keepdims=True), 1e-6)
    return out * 0.5 + 0.5


def write_vat(W_, H_, path):
    """Bone columns (see the module docstring): a rest vertex p moves to  sum_k w_k * (q_k * p + t_k)  in Godot axes."""
    F = len(W_)
    C = np.array(((1.0, 0, 0), (0, 0, 1.0), (0, -1.0, 0)))
    im_a = np.zeros((F, 2 * R.NB, 4), np.float32)
    for b in range(R.NB):
        Rb = np.einsum("ij,fjk,lk->fil", C, W_[:, b], C)
        rest = C @ R.HEADS[b]
        im_a[:, 2 * b, :3] = H_[:, b] @ C.T - np.einsum("fij,j->fi", Rb, rest)
        im_a[:, 2 * b, 3] = 1.0
        im_a[:, 2 * b + 1] = R.quat_from_matrices(Rb)
    flipped = im_a[::-1].copy()
    im = bpy.data.images.new("vat", width=2 * R.NB, height=F, alpha=True, float_buffer=True)
    im.colorspace_settings.name = "Non-Color"
    im.pixels.foreach_set(flipped.reshape(-1))
    s = bpy.context.scene.render.image_settings
    compat.set_image_format(s, "OPEN_EXR", "RGBA", "32")
    s.exr_codec = "ZIP"
    im.filepath_raw = path
    im.file_format = "OPEN_EXR"
    im.save_render(path, scene=bpy.context.scene)
    bpy.data.images.remove(im)
    if not os.path.exists(path + ".import"):
        with open(path + ".import", "w", newline="\n") as f:
            f.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=3\nmipmaps/generate=false\nprocess/fix_alpha_border=false\ndetect_3d/compress_to=0\n')


EYE_R = (0.0118, 0.0165, 0.0122)  # the eyeball's half axes (m, doe's head): out, along, up
EYE_OUT = 0.0055  # its centre this far out from the old eye dome's centre, so it stands proud of the lids
EYE_YAW, EYE_ROLL, EYE_PITCH = 14.0, -12.0, 8.0  # degrees: looking a little forward; the front corner lower (the almond slants down to the tear line); turned a little up


def _eye_frame(side):
    """Centre and rotation (columns: out, along, up) of one eye, in the doe's head space."""
    c = np.array((side * (0.073 + EYE_OUT), float(R.Yd(1186)), float(R.Zd(125)) + 0.001), np.float64)
    def rot(axis, deg):
        a = math.radians(deg)
        k = np.asarray(axis, np.float64)
        K = np.array(((0, -k[2], k[1]), (k[2], 0, -k[0]), (-k[1], k[0], 0)))
        return np.eye(3) + math.sin(a) * K + (1 - math.cos(a)) * K @ K
    M = rot((0, 0, 1), -side * EYE_YAW) @ rot((1, 0, 0), EYE_ROLL) @ rot((0, 1, 0), side * EYE_PITCH)
    # local axes: x out (mirrored per side), y along the head, z up
    B = M @ np.diag((side, 1.0, 1.0))
    return c, B


def _from_head_space(Pd):
    """The inverse of S.head_space: a point of the doe's head on this variant's head."""
    Pd = np.array(Pd, np.float64)
    if S.MUZZLE_K != 1.0:
        ey = float(R.Yd(1186))
        Pd[..., 1] = np.where(Pd[..., 1] > ey, ey + (Pd[..., 1] - ey) * S.MUZZLE_K, Pd[..., 1])
    if S.HEAD_SCALE == 1.0 and not S.HEAD_SHIFT.any():
        return Pd
    hj = np.array((0.0, S.DOE_JOINTS["poll"][0], S.DOE_JOINTS["poll"][1]), np.float64)
    return hj + (Pd - hj) * S.HEAD_SCALE + np.asarray(S.HEAD_SHIFT, np.float64)


def eye_mesh(uv_at):
    """Two real eyes (wave 2): a glossy almond eyeball and a ring of dark lid skin round it, as one object. Its own vertex attribute "eye":
    1 = the eyeball, 0.5 = the lid; the shader draws both by that flag (the coat texture stays the coat). UVs point at the painted eye (uv_at)."""
    verts, faces, flag = [], [], []
    for side in (1.0, -1.0):
        c, B = _eye_frame(side)
        rx, ry, rz = EYE_R
        o = len(verts)
        nu, nv = 14, 8  # eyeball: a squashed sphere, the pole pointing out
        verts.append(c + B @ np.array((rx, 0.0, 0.0)))
        flag.append(1.0)
        for i in range(1, nv):
            th = math.pi * i / nv
            for j in range(nu):
                ph = 2 * math.pi * j / nu
                verts.append(c + B @ np.array((rx * math.cos(th), ry * math.sin(th) * math.cos(ph), rz * math.sin(th) * math.sin(ph))))
                flag.append(1.0)
        verts.append(c + B @ np.array((-rx, 0.0, 0.0)))
        flag.append(1.0)
        last = len(verts) - 1
        for j in range(nu):
            faces.append((o, o + 1 + j, o + 1 + (j + 1) % nu))
        for i in range(nv - 2):
            r0 = o + 1 + i * nu
            r1 = r0 + nu
            for j in range(nu):
                faces.append((r0 + j, r1 + j, r1 + (j + 1) % nu, r0 + (j + 1) % nu))
        r0 = o + 1 + (nv - 2) * nu
        for j in range(nu):
            faces.append((r0 + (j + 1) % nu, r0 + j, last))
        # the lids: a ring that sits on the eyeball's rim, thicker above, the almond's front corner drawn down and forward
        o = len(verts)
        nm, nt = 20, 5
        for j in range(nm):
            ph = 2 * math.pi * j / nm
            up = math.sin(ph)
            # where the lid meets the ball: the opening is an almond, narrower than the ball (the upper lid covers more)
            ox = 0.42 if up > 0 else 0.5
            oy = math.cos(ph) * ry * 0.93
            oz = up * rz * (0.7 if up > 0 else 0.62)
            front = max(0.0, math.cos(ph))
            oz -= 0.0022 * front ** 3
            oy += 0.002 * front ** 4
            centre = np.array((rx * ox + 0.0005, oy, oz))
            radial = np.array((0.0, math.cos(ph), up))
            tube = (0.0034 if up > 0 else 0.0024) * (1.0 - 0.45 * front ** 6)
            for k in range(nt):
                a = 2 * math.pi * k / nt
                p = centre + tube * (math.cos(a) * np.array((1.0, 0.0, 0.0)) + math.sin(a) * radial)
                verts.append(c + B @ p)
                flag.append(0.5)
        for j in range(nm):
            for k in range(nt):
                a = o + j * nt + k
                b = o + ((j + 1) % nm) * nt + k
                faces.append((a, b, o + ((j + 1) % nm) * nt + (k + 1) % nt, o + j * nt + (k + 1) % nt))
    V = _from_head_space(np.array(verts))
    me = bpy.data.meshes.new("eyes")
    me.from_pydata([tuple(v) for v in V], [], faces)
    me.update()
    me.validate()
    ob = bpy.data.objects.new("eyes", me)
    bpy.context.scene.collection.objects.link(ob)
    # outward normals: the ring and the ball were wound the same way, so one check per side does it
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(me)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    bm.to_mesh(me)
    bm.free()
    attr = me.attributes.new("eye", "FLOAT", "POINT")
    attr.data.foreach_set("value", np.array(flag, np.float32))
    uvl = me.uv_layers.new(name="UVMap")
    corner_v = np.empty(len(me.loops), np.int32)
    me.loops.foreach_get("vertex_index", corner_v)
    uvl.data.foreach_set("uv", np.tile(np.asarray(uv_at, np.float64), (len(corner_v), 1)).reshape(-1))
    me.shade_smooth()
    log(f"eyes: {sum(len(f) - 2 for f in faces)} tris")
    return ob


def join_eyes(low):
    """Joins the eyes into the near mesh; returns its per-vertex eye flag."""
    V, N, corner_v, uvs, tris = mesh_arrays(low)
    c, _ = _eye_frame(1.0)
    c = _from_head_space(c[None])[0]
    nearest = int(np.argmin(((V - c) ** 2).sum(1)))
    uv_at = uvs[np.nonzero(corner_v == nearest)[0][0]]
    eyes = eye_mesh(uv_at)
    n_low = len(low.data.vertices)
    if "eye" not in low.data.attributes:
        low.data.attributes.new("eye", "FLOAT", "POINT")
    compat.select_only(low)
    eyes.select_set(True)
    bpy.context.view_layer.objects.active = low
    bpy.ops.object.join()
    flag = np.zeros(len(low.data.vertices), np.float32)
    low.data.attributes["eye"].data.foreach_get("value", flag)
    flag[:n_low] = 0.0
    return flag


NOSE_PAD = (0.17, 0.13, 0.11)  # the bare nose: charcoal brown (sRGB-ish, as the painted albedo)


def nose_pad_mask(PP, P):
    """Soft mask of the nose pad in texture space, from the doe-head coordinates of each texel (PP; P: 0 where no surface). The pad sculpted in
    deer_sculpt._head_detail (NOSE_V2) and a little round it, the front of the muzzle only."""
    px, pz = R.Yd, R.Zd
    d = np.sqrt((PP[..., 0] / 0.026) ** 2 + ((PP[..., 1] - px(1297)) / 0.026) ** 2 + ((PP[..., 2] - pz(141)) / 0.03) ** 2)
    m = np.clip((1.0 - d) / 0.3, 0.0, 1.0) * np.clip((PP[..., 1] - px(1280)) / 0.01, 0.0, 1.0)  # (to the top of the nose: the painted highlight sat just behind the pad)
    return (m * (np.abs(P).sum(-1) > 0)).astype(np.float32)


def soften_seam(albedo, position, sigma=3.0, keep=0.35):
    """Wave 2 (the stag): the head painting meets the neck's in a thin, jagged pale line from below the ear to the jaw's angle: blurred there."""
    P = np.asarray(position, np.float32)
    if P.shape[:2] != albedo.shape[:2]:
        P = img.resize(P, albedo.shape[1], albedo.shape[0], "box")
    d = np.sqrt(((np.abs(P[..., 0]) - 0.05) / 0.07) ** 2 + ((P[..., 1] - R.Yd(1140)) / 0.04) ** 2 + ((P[..., 2] - R.Zd(185)) / 0.09) ** 2)
    w = np.clip((1.0 - d) / 0.35, 0.0, 1.0) * (np.abs(P).sum(-1) > 0)
    soft = img.blur(albedo, sigma, wrap=False)
    log(f"seam: softened {int((w > 0.01).sum())} texels")
    return albedo * (1.0 - w[..., None] * (1.0 - keep)) + soft * (w[..., None] * (1.0 - keep))


def soften_rump(albedo, position, sigma=5.0, keep=0.25):
    """Wave 2 (the stag): the rump patch's edge, and the small pale crescent with a firm edge beside the tail (seen from a three-quarter view),
    blurred into the coat round the tail: within an ellipsoid about the tail's root, behind it, the texture is mostly its own blur (charts are
    bled, so the blur doesn't pull in background)."""
    P = np.asarray(position, np.float32)
    if P.shape[:2] != albedo.shape[:2]:
        P = img.resize(P, albedo.shape[1], albedo.shape[0], "box")
    ty, tz = S.DOE_JOINTS["tail0"]  # (the paint's positions are on the sheets' doe)
    d = np.sqrt((P[..., 0] / 0.17) ** 2 + ((P[..., 1] - ty) / 0.16) ** 2 + ((P[..., 2] - tz + 0.04) / 0.22) ** 2)
    w = np.clip((1.0 - d) / 0.35, 0.0, 1.0) * (P[..., 1] < ty + 0.12) * (np.abs(P).sum(-1) > 0)
    soft = img.blur(albedo, sigma, wrap=False)
    log(f"rump: softened {int((w > 0.01).sum())} texels")
    return albedo * (1.0 - w[..., None] * (1.0 - keep)) + soft * (w[..., None] * (1.0 - keep))


POST_NECK = {"doe": 0.88}  # wave 2: the doe's neck at this much of its painted length (0.464 to 0.41 m), squeezed after painting so the paint stays put


def squeeze_neck(obs, g):
    """Shortens the neck to g of its length on finished, painted meshes (UVs ride along) and moves the neck and head joints to match.
    Everything on the neck, head, ears and eyes beyond the neck's base slides toward it along the neck's axis by (1 - g) of its distance, the head by
    (1 - g) of the neck's length. Returns nothing; the joints are set (R.set_joints) for the bake."""
    base = np.array(R.J["neck0"], np.float64)
    poll = np.array(R.J["poll"], np.float64)
    a = poll - base
    L = float(np.linalg.norm(a))
    a /= L

    def moved(yz):
        s = (yz - base) @ a
        return yz - np.outer(np.clip(s, 0.0, L), a) * (1.0 - g)
    for ob in obs:
        V = shapes.verts_of(ob).astype(np.float64)
        pt = S.parts(V.astype(np.float32))
        front = np.minimum.reduce([pt[k] for k in pt if k.startswith(("neck", "head", "ear", "antler"))])
        back = np.minimum.reduce([pt[k] for k in pt if k.startswith(("torso", "fore", "hind", "tail"))])
        s = (V[:, 1:3] - base) @ a
        m = (front < back + 0.01) & (s > 0.0)
        V[m, 1:3] = moved(V[m, 1:3])
        ob.data.vertices.foreach_set("co", V.astype(np.float32).reshape(-1))
        ob.data.update()
        log(f"neck: {ob.name}: {int(m.sum())} verts moved, neck {L:.3f} -> {L * g:.3f} m")
    new = {k: tuple(moved(np.array([R.J[k]], np.float64))[0]) for k in ("neck1", "neck2", "poll", "nose", "jaw", "chin", "ear", "ear_tip")}
    R.set_joints({k: (float(v[0]), float(v[1])) for k, v in new.items()})


def add_bone_layers(ob, far=0.0, eye=None, skin=None):
    """TEXCOORD_1 = (eye flag, far flag), TEXCOORD_2..5 = two bone columns and two weights each: Godot reads them as UV2, CUSTOM0 and CUSTOM1. (glTF flips V: 1 - v here reads back as v.)"""
    me = ob.data
    V = shapes.verts_of(ob)
    bones, wts = W.weights(V) if skin is None else skin  # (skin: weights taken before the neck squeeze, on the shape the sculpt describes)
    corner_v = np.empty(len(me.loops), np.int32)
    me.loops.foreach_get("vertex_index", corner_v)
    col = 2.0 * bones.astype(np.float64)
    layers = [("VAT", np.stack([np.zeros(len(V)) if eye is None else eye.astype(np.float64), np.full(len(V), 1.0 - far)], 1)),
              ("B01", np.stack([col[:, 0], 1.0 - col[:, 1]], 1)), ("B23", np.stack([col[:, 2], 1.0 - col[:, 3]], 1)),
              ("W01", np.stack([wts[:, 0], 1.0 - wts[:, 1]], 1)), ("W23", np.stack([wts[:, 2], 1.0 - wts[:, 3]], 1))]
    for nm, arr in layers:
        u = me.uv_layers.new(name=nm)
        u.data.foreach_set("uv", arr[corner_v].astype(np.float64).reshape(-1))
    me.uv_layers.active = me.uv_layers[0]
    me.uv_layers[0].active_render = True


def export_deer(ob, path):
    compat.select_only(ob)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_apply=False, export_yup=True, export_normals=True, export_tangents=True, export_texcoords=True,
                              export_vertex_color="NONE", export_materials="PLACEHOLDER", export_image_format="NONE", export_attributes=False, export_skins=False, export_animations=False)
    info = export.verify_glb(path)
    log(os.path.basename(path), {k: info[k] for k in ("tris", "attributes", "bytes", "bounds_yup")})
    imp = path + ".import"
    text = ""
    if os.path.exists(imp):
        with open(imp) as f:
            text = f.read()
    # no compression of custom attributes, no generated LODs (these are the LODs), no shadow meshes (the far2 draws the shadows)
    wanted = {"meshes/ensure_tangents": "true", "meshes/generate_lods": "false", "meshes/create_shadow_meshes": "false", "meshes/light_baking": "0", "meshes/force_disable_compression": "true", "animation/import": "false"}
    if text:
        for k, v in wanted.items():
            import re
            text = re.sub(re.escape(k) + r"=.*", k + "=" + v, text)
        with open(imp, "w", newline="\n") as f:
            f.write(text)
    else:
        with open(imp, "w", newline="\n") as f:
            f.write('[remap]\n\nimporter="scene"\nimporter_version=1\ntype="PackedScene"\n\n[params]\n\n' + "\n".join(f"{k}={v}" for k, v in wanted.items()) + "\n")
    return info


# ---------------------------------------------------------------- the whole build

def main():
    t0 = time.time()
    lib.reset()
    os.makedirs(OUT, exist_ok=True)
    os.makedirs(MODELS, exist_ok=True)
    os.makedirs(TEX, exist_ok=True)
    timing = {}
    summary = {}
    high = build_high(lo=S.LO, hi=S.HI)
    vh = shapes.verts_of(high)
    log(f"high bounds {vh.min(0).round(3)} {vh.max(0).round(3)}")
    low = build_low(high)
    timing["mesh"] = round(time.time() - t0, 1)
    shapes.set_material(low, "deer")
    rep = report.check([low], PLAN, out=os.path.join(OUT, "report.json"))
    summary["report_pass"] = rep["pass"]
    summary["report_failed"] = rep["failed"]

    # UVs: islands by angle; the coat is projected in 3D, so seams land anywhere without showing
    t1 = time.time()
    mark_chart_seams(low)
    uv.unwrap(low, seams=False, margin=0.006, pack=False)
    summary["uv_islands"] = layout_uvs(low)
    st = uv.stats(low, SIZE)
    summary["uv"] = st
    log("uv:", st)
    baked = bake.bake_maps(low, [high], SIZE // 2, ("normal", "ao"), os.path.join(OUT, "maps"), NAME, ao_samples=64, extrusion=0.012, ray=0.04, ground_ao=True)
    timing["bake"] = round(time.time() - t1, 1)
    summary["bake_checks"] = {k: v["check"] for k, v in baked.items()}

    t1 = time.time()
    V, N, corner_v, uvs, tris = mesh_arrays(low)
    side_view = {"doe": SIDE, "stag": STAG_SIDE, "fawn": FAWN_SIDE}[VARIANT]
    albedo, info, panels = Paint.paint(V, N, corner_v, uvs, tris, side_view, TOP_REAR, FRONT, EARS, HEAD, SIZE, log, variant=VARIANT, stag_turn=STAG_TURN, doe_side_png=SIDE, jobs=paint_jobs(VARIANT))
    summary["paint"] = info
    if VARIANT == "stag" and "old-rump" not in ARGS:
        albedo = soften_rump(albedo, panels["position"])
        albedo = soften_seam(albedo, panels["position"])
    # wave 2: the nose pad (rhinarium) one dark, wet piece: the paintings left a pale grey blotch on top of it (a painted highlight) that read as a fleck
    size_o = baked["ao"]["array"].shape[0]
    P_o = img.resize(panels["position"], size_o, size_o, "box")
    PP_o = P_o  # (the paint's positions are already on the sheets' doe: Paint.paint maps them with S.paint_coords)
    nose = nose_pad_mask(PP_o, P_o)
    if "old-nose" not in ARGS:
        m = img.resize(nose[..., None].repeat(3, -1), albedo.shape[1], albedo.shape[0], "box")[..., 0]
        albedo = albedo * (1.0 - m[..., None] * 0.85) + np.asarray(NOSE_PAD, np.float32) * (m[..., None] * 0.85)
        log(f"nose pad: {int((m > 0.5).sum())} texels (mask max {float(nose.max()):.2f}; texels by the nose: {int(((np.abs(PP_o[..., 1] - R.Yd(1301)) < 0.02) & (np.abs(PP_o[..., 2] - R.Zd(148)) < 0.02) & (np.abs(PP_o[..., 0]) < 0.03)).sum())})")
    timing["paint"] = round(time.time() - t1, 1)
    alb_png = os.path.join(OUT, NAME + "_albedo.png")
    img.save(alb_png, albedo)
    n_map = fur_detail(albedo, baked["normal"]["array"])
    n_png = os.path.join(TEX, NAME + "_normal.png")
    img.save(n_png, n_map)
    ao = baked["ao"]["array"][..., 0]
    # Roughness: dull fur; a wet nose, a wet eye, horn on the hooves (the concept's darks on the head and feet)
    size_o = ao.shape[0]
    small = img.resize(albedo, size_o, size_o, "box")
    luma = img.luma(img.to_lin(small))
    P = img.resize(panels["position"], size_o, size_o, "box")
    dark = np.clip((0.035 - luma) / 0.02, 0.0, 1.0)
    # (wave 2: P is already on the sheets' doe. Wave 1 mapped it a second time, which slid the doe's wet eye ellipse onto her cheek as an orange spot)
    head = (P[..., 1] > R.Yd(1150)).astype(np.float32)
    feet = (P[..., 2] < 0.075).astype(np.float32)
    rough = 0.82 - dark * head * 0.55 - dark * feet * 0.35
    # the eye and the nose are wet by where they are (the large head painting's eye is brown, not dark)
    PP = P
    eye = (((np.abs(PP[..., 0]) - 0.073) / 0.019) ** 2 + ((PP[..., 1] - R.Yd(1186)) / 0.024) ** 2 + ((PP[..., 2] - R.Zd(125)) / 0.017) ** 2) < 1.0
    if "no-eyes" in ARGS:
        rough = np.where(eye, 0.22, rough)  # (wave 2: the eye is its own mesh now, and this ellipse landed as a wet orange spot on the cheek)
    if "old-nose" not in ARGS:
        rough = rough * (1.0 - nose) + 0.4 * nose  # (0.28: a pale sheen across the top of the pad read as a painted fleck)
    if S.ANTLER:
        # polished bone
        # polished bone, never wet (wave 1 tested is_antler on the paint's doe positions, which missed: the dark rack counted as a wet nose, white streaks on the tines)
        ant = img.resize(np.repeat(panels["antler"][..., None], 3, -1), size_o, size_o, "box")[..., 0]
        rough = rough * (1.0 - ant) + 0.62 * ant
    orm_png = os.path.join(TEX, NAME + "_orm.png")
    bake.pack_orm(ao, rough, 0.0, orm_png)
    alb_jpg = os.path.join(TEX, NAME + "_albedo.jpg")
    img.save_jpg(alb_jpg, albedo, 95)
    export.texture_import_settings(alb_jpg, high_quality=True)
    export.texture_import_settings(n_png, normal=True, high_quality=True)
    export.texture_import_settings(orm_png)

    # LODs (same weights rule, UVs carried by the decimation). The far ones have no normal map to lean on: their own smooth normals.
    far = export.make_lod(low, TRIS_FAR, NAME + "_far")
    far2 = export.make_lod(low, TRIS_FAR2, NAME + "_far2")
    for o in (far, far2):
        shapes.triangulate(o)
        o.data.shade_smooth()

    # The critique sheet looks through the real material, before the bone layers go in
    mat = export.pbr_material("deer", alb_png, baked["normal"]["path"], None)
    low.data.materials.clear()
    low.data.materials.append(mat)
    summary["check_asset"] = export.check_asset(low, NAME, origin_tol=0.2)
    if "no-sheet" not in ARGS:
        high.hide_render = True
        far.hide_render = True
        far2.hide_render = True
        for o in (high, far, far2):
            o.hide_viewport = True
        views = {"front": {"az": 0.0, "el": 0.0, "index": 0}, "three_quarter": {"az": 35.0, "el": 20.0, "index": 2}}
        rubric = rig.RUBRICS["fauna"]
        numbers = rig.critique_sheet([low], os.path.join(OUT, "sheet.png"), "DEER (" + VARIANT.upper() + ")", STAG_TURN if VARIANT == "stag" else TURN, views=views, report=rep, rubric=rubric, fast="fast" in ARGS, samples=48)
        summary["sheet"] = {k: numbers.get(k) for k in ("concept", "value", "silhouette", "ingame")}
        for name, az, el in (("view_q", 40, 18), ("view_side", 90, 2), ("view_rear", 215, 25), ("view_top", 40, 55), ("view_front", 0, 5)):
            rig.render_view([low], os.path.join(OUT, name + ".png"), az=az, el=el, res=960, samples=64, close=True)
        for o in (high, far, far2):
            o.hide_viewport = False

    if "views" in ARGS:
        # the under-drawings of the paint-overs: the concept stance from the side (no fit-only hock opening), rest from behind and above
        import deer_views as DV
        Vl = shapes.verts_of(low).astype(np.float64)
        bl, wl = W.weights(Vl)
        pose = R.pose_concept()
        pose["hock_L"] = np.zeros(1)
        DV.render_views(low, alb_png, orm_png, os.path.join(ROOT, ARGS["views"]), VARIANT, names=tuple(ARGS.get("view-names", "side,rear,top,front").split(",")), posed={"side": W.skin(Vl, bl, wl, R.solve(pose))})

    # wave 2: real eyes (near only), then the doe's shorter neck on the painted meshes, weights first (on the shape the sculpt describes)
    eye_flag = None if "no-eyes" in ARGS else join_eyes(low)
    g = float(ARGS.get("post-neck", POST_NECK.get(VARIANT, 1.0)))
    skins = {ob.name: W.weights(shapes.verts_of(ob)) for ob in (low, far, far2)}
    if g < 1.0:
        squeeze_neck((low, far, far2), g)
    summary["post_neck"] = g

    # bones, clips
    R.fit_graze(GRAZE_Z)
    Wb, Hb, table = R.bake_all()
    # (each variant has its own joints, so its own columns and clip rows)
    write_vat(Wb, Hb, os.path.join(MODELS, NAME + "_vat.exr"))
    gaits = {n: R.gait_numbers(n) for n in R.GAITS}
    summary["clips"] = table
    summary["gaits"] = gaits
    meta = {"fps_note": "per clip", "frames": len(Wb), "bones": R.NB, "bone_names": R.NAMES, "clips": {c["name"]: {k: c[k] for k in ("start", "frames", "duration", "speed", "once")} for c in table},
            "height": round(float(V[:, 2].max()), 3), "length": round(float(V[:, 1].max() - V[:, 1].min()), 3)}
    with open(os.path.join(MODELS, NAME + ".json"), "w", newline="\n") as f:
        json.dump(meta, f, indent=1)

    # export (wave 2: the near mesh gets real eyes; the far ones keep the painted eye)
    for ob, nm, flag in ((low, NAME, 0.0), (far, NAME + "_far", 1.0), (far2, NAME + "_far2", 1.0)):
        ob.data.materials.clear()
        ob.data.materials.append(bpy.data.materials.get("deer") or bpy.data.materials.new("deer"))
        add_bone_layers(ob, flag, eye_flag if ob is low else None, skins[ob.name])
        ob.name = nm
        summary[nm] = {k: v for k, v in export_deer(ob, os.path.join(MODELS, nm + ".glb")).items() if k in ("tris", "bytes", "attributes", "bounds_yup")}
    timing["total"] = round(time.time() - t0, 1)
    summary["timing"] = timing
    with open(os.path.join(OUT, "summary.json"), "w", newline="\n") as f:
        json.dump(summary, f, indent=1, default=str)
    log("deer: done", timing)


GRAZE_Z = 0.12
main()
