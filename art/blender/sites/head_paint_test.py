"""The projection-paint experiment on the stone head (premium pass, stone pilot): does a GPT-image painted version of orthographic clay renders
register well enough to project back onto the head? The recipe is the research report's ("Projection painting is worth its risk only on hero pieces").

    blender -b --factory-startup --python-exit-code 1 --python art/blender/sites/head_paint_test.py -- --stage=clay
        renders art/imagegen/refs/stone_head_clay_<view>.png , and its mask and camera in art/work/head_paint/
    (the relay paints them: art/inbox/stone_*_head_paint_<view>/head_paint_<view>.png)
    blender -b --factory-startup --python-exit-code 1 --python art/blender/sites/head_paint_test.py -- --stage=project
        aligns each painting's silhouette to the render (scale and shift, then a small dense flow), measures IoU before and after, projects the views
        that pass (IoU >= 0.95) into the head's own UVs, blends by facing^3 with a depth test, renders a before/after and writes the numbers.

Doesn't touch the shipped head: everything goes to art/work/head_paint/ and docs/progress/2026-11-07-premium/stone_head_paint_*.jpg.
"""
import json
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
sys.path.insert(0, HERE)

import bpy  # noqa: E402
import numpy as np  # noqa: E402
from mathutils import Matrix, Vector  # noqa: E402
from mathutils.bvhtree import BVHTree  # noqa: E402

import lib  # noqa: E402
from lib import compat, img  # noqa: E402

ARGS = dict(a[2:].split("=", 1) if "=" in a else (a[2:], "1") for a in (sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []))
STAGE = ARGS.get("stage", "clay")
ROOT = lib.ROOT
GLB = os.path.join(ROOT, "game", "assets", "models", "sites", "site_head.glb")
NORMAL = os.path.join(ROOT, "game", "assets", "models", "sites", "site_head_n.png")
WORK = os.path.join(ROOT, "art", "work", "head_paint")
REFS = os.path.join(ROOT, "art", "imagegen", "refs")
RES = 1024
# (name, azimuth around Z from -Y (the face's side), elevation): the face looks up at about 40 degrees, so the front camera sits 35 degrees up.
VIEWS = {"front": (0.0, 35.0), "three": (42.0, 28.0)}
# Rollout wave 2: the sides and the back (two views left 45.8% of the texels unseen). --views=three_l,side_l,side_r,back renders only those and merges cameras.json.
MORE_VIEWS = {"three_l": (-42.0, 28.0), "side_l": (-90.0, 18.0), "side_r": (90.0, 18.0), "back": (180.0, 25.0)}


def load_head():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=GLB)
    ob = [o for o in bpy.context.scene.objects if o.type == "MESH"][0]
    ob.select_set(False)
    # flatten the import's hierarchy
    mw = ob.matrix_world.copy()
    ob.parent = None
    ob.matrix_world = mw
    compat.select_only([ob], ob)
    bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    return ob


def clay_material(ob, use_normal=True):
    m = bpy.data.materials.new("clay")
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    b.inputs["Base Color"].default_value = (0.5, 0.5, 0.5, 1)
    b.inputs["Roughness"].default_value = 0.9
    if use_normal:
        t = nt.nodes.new("ShaderNodeTexImage")
        t.image = bpy.data.images.load(NORMAL)
        t.image.colorspace_settings.name = "Non-Color"
        nm = nt.nodes.new("ShaderNodeNormalMap")
        nt.links.new(t.outputs["Color"], nm.inputs["Color"])
        nt.links.new(nm.outputs["Normal"], b.inputs["Normal"])
    ob.data.materials.clear()
    ob.data.materials.append(m)


def camera_for(ob, az, el):
    """An orthographic camera framing the whole mesh, square, with 6% of air: returns the camera object and its world-to-pixel function."""
    v = np.empty(len(ob.data.vertices) * 3, np.float32)
    ob.data.vertices.foreach_get("co", v)
    v = v.reshape(-1, 3)
    a, e = math.radians(az), math.radians(el)
    d = Vector((math.sin(a) * math.cos(e), -math.cos(a) * math.cos(e), math.sin(e)))  # towards the camera
    rot = d.to_track_quat("Z", "Y")
    R = np.array(rot.to_matrix(), np.float32)
    local = v @ R  # world to camera axes
    lo, hi = local.min(0), local.max(0)
    centre_local = (lo + hi) * 0.5
    span = float(max(hi[0] - lo[0], hi[1] - lo[1])) * 1.12
    centre = R @ centre_local
    cam = bpy.data.objects.new("cam", bpy.data.cameras.new("cam"))
    bpy.context.scene.collection.objects.link(cam)
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = span
    cam.data.clip_end = 1000
    cam.rotation_euler = rot.to_euler()
    cam.location = Vector(centre.tolist()) + d * (float(hi[2] - lo[2]) + 30.0)
    bpy.context.scene.camera = cam
    return cam, R, centre_local, span


def setup_clay_scene():
    s = bpy.context.scene
    s.render.engine = "CYCLES"
    compat.setup_hip(s, True)
    s.cycles.samples = 48
    s.cycles.use_denoising = False
    s.render.resolution_x = s.render.resolution_y = RES
    s.render.film_transparent = True
    s.view_settings.view_transform = "Standard"
    s.view_settings.look = "None"
    w = bpy.data.worlds.new("w")
    w.use_nodes = True
    w.node_tree.nodes["Background"].inputs[0].default_value = (1, 1, 1, 1)
    w.node_tree.nodes["Background"].inputs[1].default_value = 0.72
    s.world = w
    sun = bpy.data.objects.new("sun", bpy.data.lights.new("sun", "SUN"))
    sun.data.energy = 0.9
    sun.data.angle = math.radians(40)
    sun.rotation_euler = (math.radians(50), 0, math.radians(20))
    s.collection.objects.link(sun)


def render_png(path):
    s = bpy.context.scene
    compat.set_image_format(s.render.image_settings, "PNG", "RGBA", "8")
    s.render.filepath = path
    bpy.ops.render.render(write_still=True)


def stage_clay():
    os.makedirs(WORK, exist_ok=True)
    os.makedirs(REFS, exist_ok=True)
    ob = load_head()
    clay_material(ob)
    setup_clay_scene()
    cams = {}
    views = VIEWS
    if "views" in ARGS:
        allv = dict(VIEWS, **MORE_VIEWS)
        views = {n: allv[n] for n in ARGS["views"].split(",")}
        cp = os.path.join(WORK, "cameras.json")
        if os.path.exists(cp):
            with open(cp) as f:
                cams = json.load(f)
    for name, (az, el) in views.items():
        cam, R, c, span = camera_for(ob, az, el)
        raw = os.path.join(WORK, f"clay_{name}_rgba.png")
        render_png(raw)
        a = img.load(raw)
        rgb, alpha = a[..., :3], a[..., 3]
        # on the plan's plain mid-grey
        out = rgb * alpha[..., None] + (0.2158 ** (1 / 2.2)) * (1 - alpha[..., None])
        grey = np.array((128 / 255,) * 3, np.float32)
        out = rgb * alpha[..., None] + grey * (1 - alpha[..., None])
        img.save(os.path.join(REFS, f"stone_head_clay_{name}.png"), out)
        img.save(os.path.join(WORK, f"mask_{name}.png"), np.repeat((alpha > 0.5)[..., None].astype(np.float32), 3, 2))
        cams[name] = {"az": az, "el": el, "R": R.tolist(), "centre": c.tolist(), "span": span}
        print(f"clay {name}: coverage {float((alpha > 0.5).mean()):.3f}")
    with open(os.path.join(WORK, "cameras.json"), "w") as f:
        json.dump(cams, f, indent=1)


# ---------------------------------------------------------------- registration

def concept_mask(rgb):
    """The painting's silhouette: everything that isn't the plain mid-grey background, with the holes filled and only the largest piece kept."""
    bg = np.median(np.concatenate([rgb[:12].reshape(-1, 3), rgb[-12:].reshape(-1, 3), rgb[:, :12].reshape(-1, 3), rgb[:, -12:].reshape(-1, 3)]), axis=0)
    d = np.sqrt(((rgb - bg) ** 2).sum(-1))
    m = d > 0.06
    m = img.fill_holes(m)
    labels, _count = img.label(m)
    if labels.max() > 0:
        counts = np.bincount(labels.ravel())
        counts[0] = 0
        m = labels == counts.argmax()
    return m


def iou(a, b):
    return float((a & b).sum()) / max(1.0, float((a | b).sum()))


def moments(m):
    ys, xs = np.nonzero(m)
    return np.array((xs.mean(), ys.mean()), np.float32), float(np.sqrt(xs.var() + ys.var())), len(xs)


def warp_affine(a, sx, sy, tx, ty):
    """Resamples (H, W, ...) bilinearly: output(x, y) = a((x - tx) / sx, (y - ty) / sy)."""
    h, w = a.shape[:2]
    X, Y = np.meshgrid(np.arange(w, dtype=np.float32), np.arange(h, dtype=np.float32))
    return sample(a, (X - tx) / sx, (Y - ty) / sy)


def sample(a, u, v):
    h, w = a.shape[:2]
    u = np.clip(u, 0, w - 1.001)
    v = np.clip(v, 0, h - 1.001)
    x0 = u.astype(np.int32)
    y0 = v.astype(np.int32)
    fx = u - x0
    fy = v - y0
    if a.ndim == 3:
        fx = fx[..., None]
        fy = fy[..., None]
    return (a[y0, x0] * (1 - fx) + a[y0, x0 + 1] * fx) * (1 - fy) + (a[y0 + 1, x0] * (1 - fx) + a[y0 + 1, x0 + 1] * fx) * fy


def register(paint, target):
    """Aligns the painting to the render by silhouette: moments, then a search over anisotropic scale and shift (coarse to fine). Returns the warped painting, its mask, the numbers."""
    pm = concept_mask(paint)
    before = iou(pm, target)
    c_p, s_p, _ = moments(pm)
    c_t, s_t, _ = moments(target)
    best = (-1.0, 1.0, 1.0, 0.0, 0.0)
    scale0 = s_t / max(s_p, 1e-3)
    pmf = pm.astype(np.float32)
    # a quarter-size search
    q = 4
    t4 = target[::q, ::q]
    p4 = pmf[::q, ::q]
    for sx in np.linspace(scale0 * 0.9, scale0 * 1.1, 11):
        for sy in np.linspace(scale0 * 0.9, scale0 * 1.1, 11):
            for dx in np.linspace(-24, 24, 13):
                for dy in np.linspace(-24, 24, 13):
                    tx = (c_t[0] - sx * c_p[0] + dx) / q
                    ty = (c_t[1] - sy * c_p[1] + dy) / q
                    w = warp_affine(p4, sx, sy, tx, ty) > 0.5
                    v = iou(w, t4)
                    if v > best[0]:
                        best = (v, sx, sy, tx * q, ty * q)
    # a full-size refinement
    v0, sx0, sy0, tx0, ty0 = best
    for sx in np.linspace(sx0 * 0.985, sx0 * 1.015, 7):
        for sy in np.linspace(sy0 * 0.985, sy0 * 1.015, 7):
            for dx in (-4, -2, 0, 2, 4):
                for dy in (-4, -2, 0, 2, 4):
                    w = warp_affine(pmf, sx, sy, tx0 + dx, ty0 + dy) > 0.5
                    v = iou(w, target)
                    if v > best[0]:
                        best = (v, sx, sy, tx0 + dx, ty0 + dy)
    v, sx, sy, tx, ty = best
    warped = warp_affine(paint, sx, sy, tx, ty)
    wm = warp_affine(pmf, sx, sy, tx, ty) > 0.5
    return warped, wm, {"iou_raw": round(before, 4), "iou_affine": round(v, 4), "scale": [round(float(sx), 4), round(float(sy), 4)], "shift_px": [round(float(tx), 1), round(float(ty), 1)]}


def flow_refine(warped, wm, target, clay):
    """A small dense refinement: a coarse grid of local shifts chosen by normalized correlation of the painting's luminance against the clay render's, smoothed.
    Fixes features that drifted inside the silhouette, which the mask can't see. Returns the refined painting and the mean and max shift in pixels."""
    h, w = target.shape
    g_p = img.luma(warped)
    g_c = img.luma(clay)
    step = 48
    rad = 32
    search = 28
    xs = np.arange(step // 2, w, step)
    ys = np.arange(step // 2, h, step)
    fx = np.zeros((len(ys), len(xs)), np.float32)
    fy = np.zeros((len(ys), len(xs)), np.float32)
    conf = np.zeros((len(ys), len(xs)), np.float32)
    for j, y in enumerate(ys):
        for i, x in enumerate(xs):
            if not target[y, x]:
                continue
            y0, y1, x0, x1 = max(y - rad, 0), min(y + rad, h), max(x - rad, 0), min(x + rad, w)
            t = g_c[y0:y1, x0:x1]
            if t.std() < 0.012:
                continue
            tn = (t - t.mean()) / (t.std() + 1e-5)
            best = (-2.0, 0, 0)
            for dy in range(-search, search + 1, 4):
                for dx in range(-search, search + 1, 4):
                    yy0, yy1, xx0, xx1 = y0 + dy, y1 + dy, x0 + dx, x1 + dx
                    if yy0 < 0 or xx0 < 0 or yy1 > h or xx1 > w:
                        continue
                    p = g_p[yy0:yy1, xx0:xx1]
                    c = float(((p - p.mean()) / (p.std() + 1e-5) * tn).mean())
                    # a light pull towards no motion
                    c -= 0.0006 * (dx * dx + dy * dy) ** 0.5
                    if c > best[0]:
                        best = (c, dx, dy)
            fx[j, i], fy[j, i], conf[j, i] = best[1], best[2], max(best[0], 0.0)
    # smooth by confidence
    wgt = conf ** 2
    def smooth(a):
        n = (a * wgt)
        d = wgt.copy()
        for _ in range(3):
            n = (n + np.roll(n, 1, 0) + np.roll(n, -1, 0) + np.roll(n, 1, 1) + np.roll(n, -1, 1)) / 5
            d = (d + np.roll(d, 1, 0) + np.roll(d, -1, 0) + np.roll(d, 1, 1) + np.roll(d, -1, 1)) / 5
        return n / np.maximum(d, 1e-4)
    fx2, fy2 = smooth(fx), smooth(fy)
    X, Y = np.meshgrid(np.arange(w, dtype=np.float32), np.arange(h, dtype=np.float32))
    gx = (X - xs[0]) / step
    gy = (Y - ys[0]) / step
    ufx = sample(fx2, gx, gy)
    ufy = sample(fy2, gx, gy)
    out = sample(warped, X + ufx, Y + ufy)
    mag = np.sqrt(ufx ** 2 + ufy ** 2)[target]
    c0 = ncc(g_p, g_c, target)
    c1 = ncc(img.luma(out), g_c, target)
    return out, {"flow_mean_px": round(float(mag.mean()), 2), "flow_max_px": round(float(mag.max()), 2), "ncc_before": round(c0, 3), "ncc_after": round(c1, 3)}


def ncc(a, b, m):
    x, y = a[m], b[m]
    return float((((x - x.mean()) / (x.std() + 1e-5)) * ((y - y.mean()) / (y.std() + 1e-5))).mean())


def edges(a):
    g = img.luma(a) if a.ndim == 3 else a
    gx = np.abs(np.roll(g, 1, 1) - np.roll(g, -1, 1))
    gy = np.abs(np.roll(g, 1, 0) - np.roll(g, -1, 0))
    return np.sqrt(gx * gx + gy * gy)


def stage_project():
    with open(os.path.join(WORK, "cameras.json")) as f:
        cams = json.load(f)
    results = {}
    painted = {}
    for name in dict(VIEWS, **MORE_VIEWS):
        job = ARGS.get(f"job_{name}") or {"front": "stone_04_head_paint_front", "three": "stone_05_head_paint_three"}.get(name, f"stone_r2_head_paint_{name}")
        path = os.path.join(ROOT, "art", "inbox", job, f"head_paint_{name}.png")
        if not os.path.exists(path):
            print("missing", path)
            continue
        paint = img.load(path)[..., :3]
        if paint.shape[0] != RES or paint.shape[1] != RES:
            print(f"{name}: painting is {paint.shape[1]}x{paint.shape[0]}, resizing onto the render's square")
            paint = img.resize(paint, RES, RES, "lanczos") if paint.shape[0] == paint.shape[1] else img.fit(paint, RES, RES)
        target = img.load(os.path.join(WORK, f"mask_{name}.png"))[..., 0] > 0.5
        clay = img.load(os.path.join(REFS, f"stone_head_clay_{name}.png"))[..., :3]
        warped, wm, nums = register(paint, target)
        refined, fl = flow_refine(warped, wm, target, clay)
        nums.update(fl)
        nums["passes_095"] = nums["iou_affine"] >= 0.95
        results[name] = nums
        painted[name] = refined
        print(name, nums)
        # the diagnostic: clay edges over the painting
        e = np.clip(edges(clay) * 6.0, 0, 1)[..., None]
        over_before = paint * (1 - e) + np.array((1, 0.2, 0.1), np.float32) * e
        over_after = refined * (1 - e) + np.array((1, 0.2, 0.1), np.float32) * e
        row = np.concatenate([clay, paint, refined, over_before, over_after], 1)
        img.save_jpg(os.path.join(WORK, f"registration_{name}.jpg"), row, 90)
        img.save(os.path.join(WORK, f"registered_{name}.png"), refined)
    with open(os.path.join(WORK, "registration.json"), "w") as f:
        json.dump(results, f, indent=1)
    if not painted:
        return
    # the projection: a head render with the paint against the clay, whatever the IoU said (the point is to look at it)
    ob = load_head()
    size = int(ARGS.get("size", "1024"))
    uv_tex = project(ob, painted, cams, size)
    img.save(os.path.join(WORK, "head_paint_albedo.png"), uv_tex)
    detail_map(uv_tex)
    render_compare(ob, uv_tex, results)


def detail_map(uv_tex):
    """Rollout wave 2, the port: the paint as a delighted value map (its luminance over a wide blur of itself, 0.5 = no change), so the game keeps the head's own keyed colour and gets the painted stains, rain tracks and cavity dirt. Writes site_head_paint.png (R) next to the head when --ship."""
    lum = uv_tex @ np.array((0.3, 0.59, 0.11), np.float32)
    k = 41
    pad = np.pad(lum, k, mode="edge")
    cs = np.cumsum(np.cumsum(pad, 0), 1)
    box = (cs[2 * k:, 2 * k:] - cs[:-2 * k, 2 * k:] - cs[2 * k:, :-2 * k] + cs[:-2 * k, :-2 * k]) / float((2 * k) ** 2)
    box = box[:lum.shape[0], :lum.shape[1]]
    d = np.clip(0.5 + 0.5 * (lum / np.maximum(box, 1e-3) - 1.0) * 1.6, 0.0, 1.0)
    out = np.repeat(d[..., None], 3, 2).astype(np.float32)
    img.save(os.path.join(WORK, "head_paint_detail.png"), out)
    if "ship" in ARGS:
        img.save(os.path.join(ROOT, "game", "assets", "models", "sites", "site_head_paint.png"), out)
        print("shipped site_head_paint.png")


def project(ob, painted, cams, size):
    """Bakes by rasterising: for each texel of the head's UV layout, its world position and normal; each view contributes by facing^3 with a depth test; a histogram match to the first view."""
    me = ob.data
    me.calc_loop_triangles()
    tris = np.empty(len(me.loop_triangles) * 3, np.int32)
    me.loop_triangles.foreach_get("loops", tris)
    tris = tris.reshape(-1, 3)
    vi = np.empty(len(me.loops), np.int32)
    me.loops.foreach_get("vertex_index", vi)
    co = np.empty(len(me.vertices) * 3, np.float32)
    me.vertices.foreach_get("co", co)
    co = co.reshape(-1, 3)
    nor = np.empty(len(me.vertices) * 3, np.float32)
    me.vertices.foreach_get("normal", nor)
    nor = nor.reshape(-1, 3)
    uv, _layer = compat.active_uv_data(ob)
    # rasterise position and normal into UV space
    pos_tex = np.zeros((size, size, 3), np.float32)
    nor_tex = np.zeros((size, size, 3), np.float32)
    cov = np.zeros((size, size), bool)
    for t in tris:
        a, b, c = uv[t] * size
        lo = np.floor(np.minimum(np.minimum(a, b), c)).astype(int)
        hi = np.ceil(np.maximum(np.maximum(a, b), c)).astype(int)
        lo = np.clip(lo, 0, size - 1)
        hi = np.clip(hi, 0, size - 1)
        if hi[0] < lo[0] or hi[1] < lo[1]:
            continue
        X, Y = np.meshgrid(np.arange(lo[0], hi[0] + 1), np.arange(lo[1], hi[1] + 1))
        px = X + 0.5
        py = Y + 0.5
        d = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(d) < 1e-9:
            continue
        w0 = ((b[1] - c[1]) * (px - c[0]) + (c[0] - b[0]) * (py - c[1])) / d
        w1 = ((c[1] - a[1]) * (px - c[0]) + (a[0] - c[0]) * (py - c[1])) / d
        w2 = 1 - w0 - w1
        ins = (w0 >= -0.01) & (w1 >= -0.01) & (w2 >= -0.01)
        if not ins.any():
            continue
        vs = vi[t]
        P = co[vs[0]] * w0[ins, None] + co[vs[1]] * w1[ins, None] + co[vs[2]] * w2[ins, None]
        N = nor[vs[0]] * w0[ins, None] + nor[vs[1]] * w1[ins, None] + nor[vs[2]] * w2[ins, None]
        yy, xx = Y[ins], X[ins]
        pos_tex[yy, xx] = P
        nor_tex[yy, xx] = N
        cov[yy, xx] = True
    nor_tex /= np.maximum(np.linalg.norm(nor_tex, axis=-1, keepdims=True), 1e-5)
    bvh = BVHTree.FromPolygons(co.tolist(), [tuple(p.vertices) for p in me.polygons], all_triangles=False, epsilon=0.0)
    acc = np.zeros((size, size, 3), np.float32)
    wsum = np.zeros((size, size), np.float32)
    idx = np.nonzero(cov)
    Ps = pos_tex[idx]
    Ns = nor_tex[idx]
    first_mean, first_std = None, None
    for name, paint in painted.items():
        c = cams[name]
        R = np.array(c["R"], np.float32)
        centre = np.array(c["centre"], np.float32)
        span = c["span"]
        local = Ps @ R
        u = (local[:, 0] - centre[0]) / span + 0.5
        v = 0.5 - (local[:, 1] - centre[1]) / span
        fwd = R[:, 2]  # towards the camera
        facing = np.clip(Ns @ fwd, 0, 1)
        vis = np.zeros(len(Ps), bool)
        fv = Vector(fwd.tolist())
        for i in range(0, len(Ps), 1):
            if facing[i] <= 0.05:
                continue
            p = Vector(Ps[i].tolist()) + fv * 0.05
            hit = bvh.ray_cast(p, fv, 200.0)
            vis[i] = hit[0] is None
        col = sample(paint, u * (RES - 1), v * (RES - 1))
        # histogram match (mean, std) to the first view
        seen = vis & (facing > 0.3)
        if first_mean is None:
            first_mean, first_std = col[seen].mean(0), col[seen].std(0)
        else:
            col = (col - col[seen].mean(0)) / (col[seen].std(0) + 1e-4) * first_std + first_mean
        # zero weight near the silhouette
        wt = (facing ** 3) * vis * np.clip((facing - 0.12) / 0.2, 0, 1)
        acc[idx[0], idx[1]] += col * wt[..., None]
        wsum[idx[0], idx[1]] += wt
        print(f"projected {name}: {int(vis.sum())} texels visible of {len(Ps)}")
    out = acc / np.maximum(wsum[..., None], 1e-4)
    fill = wsum < 1e-3
    print(f"unseen texels: {float(fill[cov].mean()):.3f}")
    # the fill (wave 2): what no view saw takes the seen texels' mean, so it reads as no detail
    out[fill] = out[cov & ~fill].mean(0) if (cov & ~fill).any() else np.array((0.42, 0.4, 0.36), np.float32)
    # our rows run with v up; img works top row first
    return np.clip(out[::-1], 0, 1)


def render_compare(ob, uv_tex, results):
    setup_clay_scene()
    s = bpy.context.scene
    s.render.film_transparent = False
    s.world.node_tree.nodes["Background"].inputs[1].default_value = 0.5
    path = os.path.join(WORK, "head_paint_albedo.png")
    m = bpy.data.materials.new("painted")
    m.use_nodes = True
    nt = m.node_tree
    b = nt.nodes["Principled BSDF"]
    t = nt.nodes.new("ShaderNodeTexImage")
    t.image = bpy.data.images.load(path)
    nt.links.new(t.outputs["Color"], b.inputs["Base Color"])
    tn = nt.nodes.new("ShaderNodeTexImage")
    tn.image = bpy.data.images.load(NORMAL)
    tn.image.colorspace_settings.name = "Non-Color"
    nm = nt.nodes.new("ShaderNodeNormalMap")
    nt.links.new(tn.outputs["Color"], nm.inputs["Color"])
    nt.links.new(nm.outputs["Normal"], b.inputs["Normal"])
    b.inputs["Roughness"].default_value = 0.9
    ob.data.materials.clear()
    ob.data.materials.append(m)
    rows = []
    for az, el in ((0, 35), (42, 28), (-90, 20), (180, 25)):
        camera_for(ob, az, el)
        p = os.path.join(WORK, f"painted_{az}.png")
        render_png(p)
        rows.append(img.load(p)[..., :3])
    sheet = np.concatenate(rows, 1)
    img.save_jpg(os.path.join(WORK, "stone_head_paint_result.jpg"), sheet, 90)
    print("wrote the result sheet;", json.dumps(results))


if STAGE == "clay":
    stage_clay()
else:
    stage_project()
