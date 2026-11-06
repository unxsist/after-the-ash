"""Builds the villager crowd assets: one mesh per TribeDefs.VARIANTS entry plus its vertex animation
texture (VAT) holding every clip in TribeDefs.ANIMS and ANIMS_M6 (vanims.CLIPS; toddlers skip vanims.SKIP).

blender -b --python art/blender/villagers/build_villagers.py -- [--only=woman,man] [--preview=clip:t[,clip:t]]
    [--preview-out=art/work/villagers/preview.png] [--no-export]

Outputs (game/assets/models/villagers/):
  villager_<variant>.glb      rest mesh; TEXCOORD_0 = atlas UV, TEXCOORD_1 = (VAT column,
                              tint slot + 8 * load + 32 * optional part + 0.05 + 0.9 * ambient occlusion)
  villager_<variant>_vat.exr  half float, one column per distinct vertex motion, row f = frame f's positions
                              (Godot axes, A = visible)
  villager_<variant>_nrm.png  RGBA8, the same layout: frame f's normals (xyz * 0.5 + 0.5)
  villagers.json              fps, variant order, per variant: vertex/triangle counts, VAT columns, frames,
                              clip table (start, frames, duration, ground speed and sideways speed at playback
                              rate 1, once for clips that play once and hold), optional parts
"""
import json
import math
import os
import struct
import sys
import zlib

import bpy  # noqa: E402
sys.dont_write_bytecode = True
import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)

import vanims  # noqa: E402
import vbake  # noqa: E402
import vbody  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(ROOT, "game", "assets", "models", "villagers")

argv = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
args = {}
for a in argv:
    if a.startswith("--"):
        k, _, v = a[2:].partition("=")
        args[k] = v
VARIANTS = ["woman", "man", "elder_woman", "elder_man", "girl", "boy", "keeper", "gatherer", "mother", "toddler",
            # M8: the named villagers (Keeper Ilu, Elder Oru, Mimi, Sela) have their own meshes
            "ilu", "oru", "mimi", "sela"]
only = args.get("only")
variants = only.split(",") if only else VARIANTS


def to_godot(v):
    """Blender (x, y, z) -> glTF / Godot (x, z, -y)."""
    return np.stack([v[..., 0], v[..., 2], -v[..., 1]], axis=-1)


def make_object(b, baked=None, frame=None, cols=None, ao=None, rigid=None):
    m = b.m
    co = np.array(m.co) if frame is None else baked.pos[frame]
    me = bpy.data.meshes.new("villager_" + b.variant)
    me.from_pydata([tuple(v) for v in co], [], [tuple(int(i) for i in f) for f in m.faces])
    me.validate(clean_customdata=False)
    mat = bpy.data.materials.get("villager") or bpy.data.materials.new("villager")
    me.materials.append(mat)
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    uv = me.uv_layers.new(name="UVMap")
    vat = me.uv_layers.new(name="VAT")
    vidx = np.array([lp.vertex_index for lp in me.loops])
    uvs = np.array(m.uv)[vidx]
    uv.data.foreach_set("uv", uvs.reshape(-1))
    slot = np.array(m.mat) + 8 * np.array(m.load) + 32 * np.array(m.part)
    # M8: + 512 for rigid vertices (they follow a bone column), + 1024 for fine detail dropped at a distance
    extra = 1024 * np.array(m.detail)
    if rigid is not None:
        extra = extra + 512 * (rigid >= 0).astype(int)
    occ = (np.ones(len(slot)) if ao is None else ao) * np.array(m.shade)
    code = (slot + extra).astype(float) + 0.05 + 0.9 * occ
    column = vidx if cols is None else cols[vidx]
    # glTF stores V flipped (v -> 1 - v); pre-flip so Godot reads the slot value as is
    vat_uv = np.stack([column.astype(float), 1.0 - code[vidx]], axis=1)
    vat.data.foreach_set("uv", vat_uv.reshape(-1))
    if baked is not None:
        nrm = baked.nrm[frame if frame is not None else 0]
    else:
        nrm = vbake.normals(co, vbake.triangles(m), vbake.weld_map(m))
    me.normals_split_custom_set_from_vertices([tuple(n) for n in nrm])
    col = me.color_attributes.new("Slot", "FLOAT_COLOR", "POINT")
    pal = {0: (0.45, 0.28, 0.18), 1: (0.06, 0.045, 0.04), 2: (0.33, 0.45, 0.22), 3: (0.85, 0.8, 0.68),
           4: (0.78, 0.55, 0.24), 5: (0.4, 0.28, 0.18), 6: (0.95, 0.6, 0.7), 7: (0.62, 0.36, 0.24)}
    vcol = np.array([pal.get(s % 8, (1, 0, 1)) + (1.0,) for s in slot])
    if ao is not None:
        vcol[:, :3] *= (0.35 + 0.65 * ao)[:, None]
    if baked is not None and frame is not None:
        vcol[baked.vis[frame] < 0.5] = (1, 0, 1, 0)
        show = 2 if b.variant in ("woman", "girl", "elder_woman", "keeper", "mother") else 3
        loads = np.array(m.load)
        vcol[(loads > 0) & (loads != show)] = (1, 0, 1, 0)
        hide = set(int(x) for x in args.get("preview-hide", "").split(",") if x)
        parts = np.array(m.part)
        for k in hide:
            vcol[parts == k] = (1, 0, 1, 0)
    col.data.foreach_set("color", vcol.reshape(-1))
    me.update()
    ob = bpy.data.objects.new("villager_" + b.variant, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def export_glb(ob, path):
    for o in bpy.context.scene.objects:
        o.select_set(o == ob)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_normals=True, export_tangents=False, export_texcoords=True,
                              export_vertex_color="NONE", export_materials="PLACEHOLDER", export_image_format="NONE",
                              export_attributes=False, export_skins=False, export_animations=False)


def write_png_rgba8(path, img):
    """Minimal PNG writer (RGBA8, no colour management): img (H, W, 4) uint8."""
    h, w, _ = img.shape
    raw = b"".join(b"\x00" + img[y].tobytes() for y in range(h))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    with open(path, "wb") as f:
        f.write(b"\x89PNG\r\n\x1a\n")
        f.write(chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)))
        f.write(chunk(b"IDAT", zlib.compress(raw, 9)))
        f.write(chunk(b"IEND", b""))


C_GODOT = np.array([[1.0, 0, 0], [0, 0, 1.0], [0, -1.0, 0]])  # Blender axes -> Godot axes


def write_vat(baked, path, nrm_path, reps, bones=(), rest=None):
    pos = to_godot(np.array(baked.pos)[:, reps])  # (F, N, 3)
    nrm = to_godot(np.array(baked.nrm)[:, reps])
    vis = np.array(baked.vis)[:, reps][..., None]
    F, N0, _ = pos.shape
    N = N0 + 3 * len(bones)
    img = np.zeros((F, N, 4), np.float32)
    img[:, :N0, :3] = pos
    img[:, :N0, 3:] = vis
    # M8: rigid bones, three texels each: (head, visible), (rotation quaternion), (rest head), Godot axes.
    # A rest vertex p moves to  q * (p - rest head) + head.
    W, H, BV = np.array(baked.W), np.array(baked.H), np.array(baked.bvis)
    for k, b in enumerate(bones):
        col = N0 + 3 * k
        Rb = np.einsum("ij,fjk,lk->fil", C_GODOT, W[:, b], C_GODOT)
        v = BV[:, b]
        # a hidden prop's matrix is scaled to nothing: any rotation will do, the shader collapses it
        Rb = np.where((v > 0.5)[:, None, None], Rb, np.eye(3))
        img[:, col, :3] = to_godot(H[:, b])
        img[:, col, 3] = v
        img[:, col + 1, :4] = vbake.quat_from_matrices(Rb)
        img[:, col + 2, :3] = C_GODOT @ rest[b]
        img[:, col + 2, 3] = 1.0
    # Blender images start at the bottom row; Godot reads the file top-down: flip so row r = frame r
    flipped = img[::-1].copy()
    im = bpy.data.images.new("vat", width=N, height=F, alpha=True, float_buffer=True)
    im.colorspace_settings.name = "Non-Color"
    im.pixels.foreach_set(flipped.reshape(-1))
    scene = bpy.context.scene
    s = scene.render.image_settings
    s.file_format = "OPEN_EXR"
    s.color_mode = "RGBA"
    s.color_depth = "16"
    s.exr_codec = "ZIP"
    im.filepath_raw = path
    im.file_format = "OPEN_EXR"
    im.save_render(path, scene=scene)
    bpy.data.images.remove(im)
    n8 = np.clip(np.round((nrm * 0.5 + 0.5) * 255.0), 0, 255).astype(np.uint8)
    out = np.zeros((F, N, 4), np.uint8)
    out[:, :N0, :3] = n8
    out[:, :, 3] = 255
    write_png_rgba8(nrm_path, out)
    # read back to verify the round trip
    chk = bpy.data.images.load(path)
    px = np.array(chk.pixels[:]).reshape(F, N, 4)[::-1]
    err = np.abs(px[:, :N0, :3] - pos).max()
    bpy.data.images.remove(chk)
    return err


def vertex_ao(b, samples=40, max_d=0.3):
    """Ambient occlusion per vertex at the rest pose (short rays against the always-present body and
    clothes; props, loads and optional garments don't occlude)."""
    from mathutils import Vector
    from mathutils.bvhtree import BVHTree
    m = b.m
    co = np.array(m.co)
    tris = vbake.triangles(m)
    nrm = vbake.normals(co, tris, vbake.weld_map(m))
    from vrig import NAMES, PROPS
    prop_ids = {i for i, n in enumerate(NAMES) if n in PROPS}
    is_prop = np.array([any(bb in prop_ids for bb, _ in wl) for wl in m.w])
    occ = (~is_prop) & (np.array(m.load) == 0) & (np.array(m.part) == 0) & (np.array(m.mat) != vbody.MAT_FLOWER)
    occ &= (np.array(m.detail) == 0)
    keep = [t for t in tris if occ[t].all()]
    tree = BVHTree.FromPolygons([Vector(p) for p in co], [tuple(int(x) for x in t) for t in keep], epsilon=0.0)
    rng = np.random.default_rng(7)
    # cosine-weighted hemisphere directions around +Z
    u1, u2 = rng.random(samples), rng.random(samples)
    r = np.sqrt(u1)
    dirs = np.stack([r * np.cos(2 * np.pi * u2), r * np.sin(2 * np.pi * u2), np.sqrt(1 - u1)], axis=1)
    scale = b.P["leg"] / 0.9
    md = max_d * max(scale, 0.5)
    ao = np.ones(len(co))
    for i in range(len(co)):
        if is_prop[i]:
            continue
        n = nrm[i]
        t1 = np.cross(n, [0, 0, 1.0]) if abs(n[2]) < 0.9 else np.cross(n, [1.0, 0, 0])
        t1 /= np.linalg.norm(t1)
        t2 = np.cross(n, t1)
        o = Vector(co[i] + n * 0.0015)
        hit = 0.0
        for d in dirs:
            w = t1 * d[0] + t2 * d[1] + n * d[2]
            loc, _, _, dist = tree.ray_cast(o, Vector(w), md)
            if loc is not None:
                k = min(max((dist - 0.003) / 0.02, 0.0), 1.0)
                hit += k * (1.0 - dist / md) ** 0.6
        ao[i] = 1.0 - hit / samples
    # skirts' and robes' insides, under the hems: never brighter than the ground occlusion suggests
    return np.clip(ao, 0.0, 1.0) ** 1.4


def preview(builds, specs, out):
    """Clay-ish lineup of the variants at clip:phase poses (Cycles, small)."""
    scene = bpy.context.scene
    x = 0.0
    for spec in specs:
        clip, _, ph = spec.partition(":")
        ph = float(ph or 0)
        for b, baked, ao in builds:
            c = next(c for c in baked.clips if c["name"] == clip)
            f = c["start"] + int(ph * c["frames"]) % c["frames"]
            ob = make_object(b, baked, f, ao=ao)
            ob.location.x = x
            ob.rotation_euler.z = math.radians(float(args.get("preview-yaw", "0")))
            x += 0.9
        x += 0.6
    mat = bpy.data.materials["villager"]
    mat.use_nodes = True
    nt = mat.node_tree
    bsdf = nt.nodes["Principled BSDF"]
    attr = nt.nodes.new("ShaderNodeAttribute")
    attr.attribute_name = "Slot"
    nt.links.new(attr.outputs["Color"], bsdf.inputs["Base Color"])
    nt.links.new(attr.outputs["Alpha"], bsdf.inputs["Alpha"])
    bsdf.inputs["Roughness"].default_value = 0.8
    bpy.ops.mesh.primitive_plane_add(size=60)
    ground = bpy.context.object
    gm = bpy.data.materials.new("ground")
    gm.use_nodes = True
    gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.35, 0.33, 0.28, 1)
    ground.data.materials.append(gm)
    scene.world = bpy.data.worlds.new("w")
    scene.world.use_nodes = True
    scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.55, 0.65, 0.8, 1)
    scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.6
    bpy.ops.object.light_add(type="SUN", rotation=(math.radians(45), 0, math.radians(-30)))
    bpy.context.object.data.energy = 3.0
    cx = (x - 1.5) / 2
    aspect = int(args.get("preview-w", "1280")) / int(args.get("preview-h", "520"))
    half_w = max((x - 0.6) / 2 + 0.5, 1.4 * aspect)
    dist = half_w / math.tan(math.atan(18 / 50)) * 1.0
    from mathutils import Vector
    loc = (cx, -dist, 1.0 + dist * 0.12)
    look = Vector((cx, 0, 0.8))
    if "preview-cam" in args:  # x,y,z relative to the first figure
        loc = tuple(float(v) for v in args["preview-cam"].split(","))
        look = Vector(tuple(float(v) for v in args.get("preview-look", "0,0,1").split(",")))
    bpy.ops.object.camera_add(location=loc)
    cam = bpy.context.object
    d = look - cam.location
    cam.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = float(args.get("preview-lens", "50"))
    scene.camera = cam
    scene.render.engine = "CYCLES"
    scene.cycles.samples = 12
    scene.cycles.use_denoising = False
    scene.render.resolution_x = int(args.get("preview-w", "1280"))
    scene.render.resolution_y = int(args.get("preview-h", "520"))
    scene.render.filepath = out
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_depth = "8"
    bpy.ops.render.render(write_still=True)


def main():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    os.makedirs(OUT, exist_ok=True)
    meta_path = os.path.join(OUT, "villagers.json")
    meta = json.load(open(meta_path)) if os.path.exists(meta_path) else {"fps": vbake.FPS, "variants": {}}
    meta["fps"] = vbake.FPS
    meta["clips"] = vanims.CLIPS
    builds = []
    clips = args.get("clips")
    clips = clips.split(",") if clips else None
    meta["order"] = VARIANTS
    for v in variants:
        b = vbody.build(v)
        baked = vbake.bake(b, clips=clips)
        n, t = len(b.m.co), b.m.tri_count()
        ao = vertex_ao(b) if "no-ao" not in args else None
        builds.append((b, baked, ao))
        print(f"villager {v}: {n} vertices, {t} triangles, {len(baked.pos)} frames, parts {b.part_tris}")
        if "preview" in args or "no-export" in args:
            continue
        cols, reps, rigid, bones = vbake.shared_columns(baked, b.m, b.sk)
        ob = make_object(b, cols=cols, ao=ao, rigid=rigid)
        export_glb(ob, os.path.join(OUT, f"villager_{v}.glb"))
        bpy.data.objects.remove(ob)
        err = write_vat(baked, os.path.join(OUT, f"villager_{v}_vat.exr"), os.path.join(OUT, f"villager_{v}_nrm.png"),
                        reps, bones, b.sk.rest)
        # the rigid columns must agree with the bake
        W_, H_ = np.array(baked.W), np.array(baked.H)
        R_ = np.nonzero(rigid >= 0)[0]
        co_ = np.array(b.m.co)
        pos_ = np.array(baked.pos)
        vis_ = np.array(baked.vis)
        d_ = np.einsum("fbij,bj->fbi", W_[:, rigid[R_]], co_[R_] - b.sk.rest[rigid[R_]]) + H_[:, rigid[R_]] - pos_[:, R_]
        d_ = np.linalg.norm(d_, axis=2) * (vis_[:, R_] > 0.5)
        print(f"villager {v}: rigid max error {d_.max():.4f} m")
        print(f"villager {v}: {len(reps)} VAT columns + {len(bones)} rigid bones ({int((rigid >= 0).sum())} of {n} "
              f"vertices rigid), round trip max error {err:.5f} m")
        height = float(np.array(b.m.co)[:, 2].max())
        extra = {}
        if "build" in vanims.clips_for(v):
            # where the build clip's stake stands (its top, Godot axes, villager space): line builders up with posts
            top = vanims._build_geom(vanims.Ctx(v, b.sk))["top"]
            extra["stake"] = [round(float(x), 3) for x in to_godot(np.array(top))]
        meta["variants"][v] = dict(vertices=n, triangles=t, columns=int(len(reps)) + 3 * len(bones),
                                   rigid_bones=len(bones), frames=len(baked.pos),
                                   height=round(height, 3), parts=[dict(name=nm, p=pr) for nm, pr in vbody.PARTS.get(v, [])],
                                   groups=[list(x) for x in vbody.GROUPS.get(v, [])],
                                   tris_by_part=b.part_tris, **extra,
                                   clips={c["name"]: dict(start=c["start"], frames=c["frames"],
                                                          duration=round(c["duration"], 4),
                                                          speed=round(c["speed"], 4), side=round(c["side"], 4),
                                                          **({"once": True} if c.get("once") else {}))
                                          for c in baked.clips})
    if "preview" in args:
        out = args.get("preview-out", os.path.join(ROOT, "art", "work", "villagers", "preview.png"))
        os.makedirs(os.path.dirname(out), exist_ok=True)
        preview(builds, args["preview"].split(","), out)
        return
    if "no-export" not in args:
        with open(meta_path, "w") as f:
            json.dump(meta, f, indent=1)


main()
