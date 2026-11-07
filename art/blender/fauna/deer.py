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
STAG_SIDE = os.path.join(ROOT, "art/inbox/fauna_stag_side/stag_side.png")
STAG_TURN = os.path.join(ROOT, "art/inbox/fauna_stag_turnaround/stag_turnaround.png")
FAWN_SIDE = os.path.join(ROOT, "art/inbox/fauna_fawn_side/fawn_side.png")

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
    PLAN["parts"] = [{"name": "deer", "center": [0.0, 0.234, 0.94], "size": [0.6, 1.75, 1.88], "attach": "ground", "material": "deer", "tol": 0.12, "kind": "stag"}]
if VARIANT == "fawn":
    # (rest size on the shared skeleton: the instance's 0.62 makes it a 1.06 m calf)
    report.REAL_SIZES["fawn"] = ("z", 1.2, 1.7)
    PLAN.update(asset="deer_fawn", kind="fawn")
    PLAN["parts"] = [{"name": "deer", "center": [0.0, 0.2, 0.68], "size": [0.5, 1.65, 1.36], "attach": "ground", "material": "deer", "tol": 0.1, "kind": "fawn"}]


def log(*a):
    print(*a, flush=True)


# ---------------------------------------------------------------- mesh

def build_high(voxel=VOXEL, field=S.field, lo=S.LO, hi=S.HI, name="deer_high"):
    grid = S.narrow_band(field, lo, hi, voxel)
    v, q = S.mesh_grid(grid, lo, voxel)
    ob = sdf.mesh_object(name, v, q)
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
    if S.VARIANT == "fawn":
        P = S.paint_coords(P)  # (its head isn't where the doe's is)
    return (P[:, 2] > R.Z(235)) & (P[:, 1] > R.Y(1060))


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
    is_head_c = (pt["head"] < pt["neck"] + 0.012) & (Cd[:, 1] > R.Y(1100)) & (Cd[:, 2] > R.Z(235))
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


def layout_uvs(ob, margin=0.006):
    """Texels where the eye goes: every island rescaled to its own density (the face and the ears get more), then packed. Rescaling by true 3D area also keeps scraps from blowing up (average_islands_scale made some sliver faces
    half the atlas)."""
    import bmesh
    bm = bmesh.new()
    bm.from_mesh(ob.data)
    bm.faces.ensure_lookup_table()
    uvl = bm.loops.layers.uv.active
    islands = uv_island_faces(bm, uvl)
    C = np.array([f.calc_center_median() for f in bm.faces], np.float32)
    pt = S.parts(C)
    Cd = S.paint_coords(C)
    head = (pt["head"] < pt["neck"] + 0.012) & (Cd[:, 1] > R.Y(1100)) & (Cd[:, 2] > R.Z(235))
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


def add_bone_layers(ob, far=0.0):
    """TEXCOORD_1 = (0, far flag), TEXCOORD_2..5 = two bone columns and two weights each: Godot reads them as UV2, CUSTOM0 and CUSTOM1. (glTF flips V: 1 - v here reads back as v.)"""
    me = ob.data
    V = shapes.verts_of(ob)
    bones, wts = W.weights(V)
    corner_v = np.empty(len(me.loops), np.int32)
    me.loops.foreach_get("vertex_index", corner_v)
    col = 2.0 * bones.astype(np.float64)
    layers = [("VAT", np.stack([np.zeros(len(V)), np.full(len(V), 1.0 - far)], 1)),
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
    albedo, info, panels = Paint.paint(V, N, corner_v, uvs, tris, side_view, TOP_REAR, FRONT, EARS, HEAD, SIZE, log, variant=VARIANT, stag_turn=STAG_TURN, doe_side_png=SIDE)
    summary["paint"] = info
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
    head = (P[..., 1] > R.Y(1150)).astype(np.float32)
    feet = (P[..., 2] < 0.075).astype(np.float32)
    rough = 0.82 - dark * head * 0.55 - dark * feet * 0.35
    # the eye and the nose are wet by where they are (the large head painting's eye is brown, not dark)
    PP = S.paint_coords(P.reshape(-1, 3)).reshape(P.shape)
    eye = (((np.abs(PP[..., 0]) - 0.073) / 0.019) ** 2 + ((PP[..., 1] - R.Y(1186)) / 0.024) ** 2 + ((PP[..., 2] - R.Z(125)) / 0.017) ** 2) < 1.0
    rough = np.where(eye, 0.22, rough)
    if S.ANTLER:
        # polished bone
        rough = np.where(is_antler(P.reshape(-1, 3)).reshape(rough.shape), 0.5, rough)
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

    # bones, clips
    # (the bones and clips are the doe's: the stag and the fawn share them)
    R.fit_graze(GRAZE_Z)
    Wb, Hb, table = R.bake_all()
    # (the stag shares the doe's bones; the fawn's neck is shorter, so it has its own columns and clip rows)
    vat_path = os.path.join(MODELS, ("deer_fawn" if VARIANT == "fawn" else "deer") + "_vat.exr")
    if VARIANT != "stag":
        write_vat(Wb, Hb, vat_path)
    gaits = {n: R.gait_numbers(n) for n in R.GAITS}
    summary["clips"] = table
    summary["gaits"] = gaits
    meta = {"fps_note": "per clip", "frames": len(Wb), "bones": R.NB, "bone_names": R.NAMES, "clips": {c["name"]: {k: c[k] for k in ("start", "frames", "duration", "speed", "once")} for c in table},
            "height": round(float(V[:, 2].max()), 3), "length": round(float(V[:, 1].max() - V[:, 1].min()), 3)}
    if VARIANT != "stag":
        with open(os.path.join(MODELS, ("deer_fawn" if VARIANT == "fawn" else "deer") + ".json"), "w", newline="\n") as f:
            json.dump(meta, f, indent=1)

    # export
    for ob, nm, flag in ((low, NAME, 0.0), (far, NAME + "_far", 1.0), (far2, NAME + "_far2", 1.0)):
        ob.data.materials.clear()
        ob.data.materials.append(bpy.data.materials.get("deer") or bpy.data.materials.new("deer"))
        add_bone_layers(ob, flag)
        ob.name = nm
        summary[nm] = {k: v for k, v in export_deer(ob, os.path.join(MODELS, nm + ".glb")).items() if k in ("tris", "bytes", "attributes", "bounds_yup")}
    timing["total"] = round(time.time() - t0, 1)
    summary["timing"] = timing
    with open(os.path.join(OUT, "summary.json"), "w", newline="\n") as f:
        json.dump(summary, f, indent=1, default=str)
    log("deer: done", timing)


GRAZE_Z = 0.12
main()
