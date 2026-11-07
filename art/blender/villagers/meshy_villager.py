"""Meshy villagers: a Meshy model (Meshy: image-to-3D from art/inbox/chars/<name>/<name>.png, then its
auto-rig) on the villager skeleton (vrig.py) with every villager clip (vanims.py), drawn by the crowd shader.

  1. The model's arms come down from Meshy's A-pose to the villager rest pose (Meshy's own skin weights bend them).
  2. The villager skeleton is fitted to it: every body joint is Meshy's (made symmetric), the proportions the clips use
     (vbody.BASE keys) are measured on the mesh, and the fingers are laid out on its hands.
  3. Meshy's skin weights move over to the villager bones by name. Its hands are mittens (no finger bones): the four
     fingers go to one finger chain and curl together (vrig.Skeleton.mitten), the thumb to the thumb chain. Skirts
     and robes get weights blended across the legs (no tearing between the knees), and cloth that hangs from the arms
     follows the arms.
  4. Each crowd variant using the model (VARIANTS) bakes its clips into bone columns: a small VAT with two texels
     per bone and frame (translation + visible, rotation). The shader skins every vertex with up to four bones
     (CUSTOM0 = bone columns, CUSTOM1 = weights), so a 20k-triangle person costs no more VAT memory than a stick.
  5. The textures are padded at full size (meshy_tex.py); the colour map gets recoloured layers for variety (a 2D
     texture array: layer 0 is Meshy's) and the material class in alpha (1 skin, 0.5 hair, 0 cloth).
  6. Two far versions (Blender's decimate: a fifth of the triangles, and about 1k triangles) share the textures and the
     VAT; the crowd draws them by distance, and the farthest casts every shadow.

blender -b --python art/blender/villagers/meshy_villager.py -- <model> [--variants=man] [--no-export]
        [--preview=clip:t,clip:t --preview-out=build/chars/p.png [--preview-yaw=35] [--preview-cam=...]]

Outputs (game/assets/models/villagers/): villager_<variant>.glb and _far.glb (TEXCOORD_0 = texture UV, TEXCOORD_1 =
(0, code), TEXCOORD_2..5 = bone columns and weights), villager_<variant>_vat.exr (RGBA32F bone columns), the model's
textures in tex/, and its entry in villagers.json.
"""
import colorsys
import json
import math
import os
import sys

import bpy
import numpy as np
from mathutils import Matrix, Vector  # noqa: F401
from scipy import ndimage

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import meshy_tex  # noqa: E402
import vanims  # noqa: E402
import vbake  # noqa: E402
import vbody  # noqa: E402
from vrig import IDX, NAMES, PROPS, Skeleton, solve  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
OUT = os.path.join(ROOT, "game", "assets", "models", "villagers")
TEX = os.path.join(OUT, "tex")
SRC = os.path.join(ROOT, "build", "meshy")
DBG = os.path.join(ROOT, "build", "chars")
NB = len(NAMES)

# Models: the Meshy source (build/meshy/<src>/rigged_*.glb), the height it's scaled to (top of the head, hair
# included), the arm angle of the rest pose, the cloth that needs care, and the recoloured layers (garment colour
# shifts: see recolour()). Layer 0 is always Meshy's own texture.
# Garment windows (hue centre, half width, minimum saturation, minimum value): "olive" is the Bloom green (hue 0.15, well
# away from skin at 0.07), "rust" dark saturated red-brown (trousers, shorts), "orange" the elder's scarf, "yellow" the
# girl's dress. Skin (from the hands) is always kept.
WINDOWS = {"olive": (0.155, 0.045, 0.28, 0.12), "rust": (0.03, 0.035, 0.74, 0.12), "orange": (0.075, 0.025, 0.72, 0.3),
           "yellow": (0.095, 0.03, 0.66, 0.55)}
MODELS = {
    "man": dict(height=1.76, arm_out=10.0, layers=[{"olive": "ochre", "rust": "moss"}, {"olive": "teal", "rust": "bark"}]),
    "woman": dict(height=1.66, arm_out=11.0, skirt=True, layers=[{"olive": "ochre"}, {"olive": "clay"}, {"olive": "teal"}]),
    "elder_man": dict(height=1.71, arm_out=11.0, robe=True, layers=[{"orange": "moss", "olive": "ochre"}, {"orange": "clay"}]),
    "elder_woman": dict(height=1.58, arm_out=13.0, robe=True, shawl=True,
                        layers=[{"olive": "clay"}, {"olive": "ochre"}, {"olive": "cream"}]),
    "girl": dict(height=1.27, arm_out=11.0, skirt=True, layers=[{"yellow": "leaf"}, {"yellow": "rose"}, {"yellow": "tide"}]),
    "boy": dict(height=1.33, arm_out=10.0, layers=[{"rust": "ochre", "olive": "clay"}, {"rust": "moss"},
                                                   {"rust": "tide", "olive": "tide_light"}]),
    "toddler": dict(src="boy", tex="boy", height=0.86, arm_out=12.0),
    "ilu": dict(height=1.63, arm_out=14.0, robe=True, sleeves=True),
    "oru": dict(height=1.73, arm_out=12.0, robe=True, mantle=True),
    "mimi": dict(height=1.19, arm_out=11.0, skirt=True),
    "sela": dict(height=1.66, arm_out=11.0, skirt=True),
    "nahla": dict(height=1.67, arm_out=12.0, skirt=True, shawl=True),
}
# Crowd variants: (model, the vanims variant whose clips it plays, staff prop, texture layers it may wear).
VARIANTS = {
    "woman": ("woman", "woman", None, [0, 1, 2]),
    "man": ("man", "man", None, [0, 1, 2]),
    "elder_woman": ("elder_woman", "elder_woman", "staff", [0, 1, 2]),
    "elder_man": ("elder_man", "elder_man", None, [0, 1, 2]),
    "girl": ("girl", "girl", None, [0, 1, 2]),
    "boy": ("boy", "boy", None, [0, 1, 2]),
    "keeper": ("elder_woman", "keeper", "keeper", [3]),
    "gatherer": ("woman", "gatherer", None, [1, 3, 0]),
    "mother": ("woman", "woman", None, [2, 0, 3]),
    "toddler": ("toddler", "toddler", None, [0, 1, 2]),
    "ilu": ("ilu", "ilu", "keeper", [0]),
    "oru": ("oru", "oru", "oru", [0]),
    "mimi": ("mimi", "mimi", None, [0]),
    "sela": ("sela", "sela", None, [0]),
    "nahla": ("nahla", "nahla", None, [0]),
}
ORDER = ["woman", "man", "elder_woman", "elder_man", "girl", "boy", "keeper", "gatherer", "mother", "toddler",
         "ilu", "oru", "mimi", "sela", "nahla"]
# Garment colours for the recoloured layers (linear-ish sRGB 0..1). "tide" is the Tide tribe's faded indigo (Nahla's
# children); "cream" undyed linen.
PALETTE = {
    "moss": (0.36, 0.45, 0.25), "rust": (0.6, 0.3, 0.18), "ochre": (0.78, 0.56, 0.25), "clay": (0.64, 0.38, 0.27),
    "teal": (0.2, 0.42, 0.44), "sage": (0.55, 0.6, 0.45), "cream": (0.88, 0.84, 0.72), "leaf": (0.5, 0.62, 0.3),
    "rose": (0.76, 0.44, 0.44), "tide": (0.3, 0.38, 0.6), "tide_light": (0.55, 0.62, 0.78), "bark": (0.36, 0.26, 0.18),
}

# Meshy's bones -> the villager's (vrig.NAMES)
MAP = {"Hips": "pelvis", "Spine02": "spine", "Spine01": "chest", "Spine": "chest", "neck": "neck", "Head": "head",
       "head_end": "head", "headfront": "head"}
for _S, _s in (("Left", "L"), ("Right", "R")):
    MAP.update({_S + "Shoulder": "clav_" + _s, _S + "Arm": "arm_" + _s, _S + "ForeArm": "fore_" + _s,
                _S + "Hand": "hand_" + _s, _S + "UpLeg": "thigh_" + _s, _S + "Leg": "shin_" + _s,
                _S + "Foot": "foot_" + _s, _S + "ToeBase": "foot_" + _s})
# villager joints <- Meshy joints
JOINTS = {"pelvis": "Hips", "spine": "Spine02", "chest": "Spine01", "neck": "neck", "head": "Head"}
for _S, _s in (("Left", "L"), ("Right", "R")):
    JOINTS.update({"clav_" + _s: _S + "Shoulder", "arm_" + _s: _S + "Arm", "fore_" + _s: _S + "ForeArm",
                   "hand_" + _s: _S + "Hand", "thigh_" + _s: _S + "UpLeg", "shin_" + _s: _S + "Leg",
                   "foot_" + _s: _S + "Foot"})

C_GODOT = np.array([[1.0, 0, 0], [0, 0, 1.0], [0, -1.0, 0]])  # Blender axes -> Godot axes
FLAG_MESHY = 2048
FLAG_FAR = 4096  # the far version: smooth normals, no normal map


def log(*a):
    print(*a, flush=True)


def args():
    a = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = {"model": a[0]}
    for x in a[1:]:
        k, _, v = x[2:].partition("=")
        out[k] = v
    return out


# --------------------------------------------------------------------------------------------- loading and rest pose

def load(path):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=path)
    arm = next(o for o in bpy.data.objects if o.type == "ARMATURE")
    mesh = max((o for o in bpy.data.objects if o.type == "MESH" and o.vertex_groups), key=lambda o: len(o.data.vertices))
    for o in list(bpy.data.objects):
        if o.type == "MESH" and o is not mesh:
            bpy.data.objects.remove(o)
    for act in list(bpy.data.actions):
        bpy.data.actions.remove(act)
    if arm.animation_data:
        arm.animation_data_clear()
    for pb in arm.pose.bones:
        pb.matrix_basis = Matrix.Identity(4)
    bpy.context.view_layer.update()
    return arm, mesh


def head_w(arm, b):
    return arm.matrix_world @ arm.pose.bones[b].head


def turn_bone(arm, b, q_world):
    """Rotates a pose bone about its head by a world-space rotation (its children follow)."""
    pb = arm.pose.bones[b]
    R = arm.matrix_world.to_quaternion()
    q = R.inverted() @ q_world @ R
    h = pb.head.copy()
    pb.matrix = Matrix.Translation(h) @ q.to_matrix().to_4x4() @ Matrix.Translation(-h) @ pb.matrix
    bpy.context.view_layer.update()


def rest_arms(arm, out_deg):
    """The arms down to the villager rest pose: upper arms out_deg from vertical (a touch back), forearms a little
    forward of them (vrig.Skeleton lays the rest arm out the same way)."""
    out = math.radians(out_deg)
    for S, sx in (("Left", 1.0), ("Right", -1.0)):
        d1 = Vector((sx * math.sin(out), 0.045, -math.cos(out))).normalized()
        d2 = Vector((sx * math.sin(out) * 1.05, -0.09, -math.cos(out))).normalized()
        cur = (head_w(arm, S + "ForeArm") - head_w(arm, S + "Arm")).normalized()
        turn_bone(arm, S + "Arm", cur.rotation_difference(d1))
        cur = (head_w(arm, S + "Hand") - head_w(arm, S + "ForeArm")).normalized()
        turn_bone(arm, S + "ForeArm", cur.rotation_difference(d2))


def extract(arm, mesh):
    """The posed mesh: positions, normals, UVs, triangles, Meshy weights (N x groups) and group names."""
    dg = bpy.context.evaluated_depsgraph_get()
    ev = mesh.evaluated_get(dg)
    me = ev.to_mesh()
    M = np.array(mesh.matrix_world)
    n = len(me.vertices)
    co = np.zeros(n * 3, np.float32)
    me.vertices.foreach_get("co", co)
    X = co.reshape(-1, 3).astype(np.float64) @ M[:3, :3].T + M[:3, 3]
    nl = len(me.loops)
    lv = np.zeros(nl, np.int64)
    me.loops.foreach_get("vertex_index", lv)
    cn = np.zeros(nl * 3, np.float32)
    me.corner_normals.foreach_get("vector", cn)
    N = np.zeros((n, 3))
    np.add.at(N, lv, cn.reshape(-1, 3))
    N = N @ M[:3, :3].T
    N /= np.maximum(np.linalg.norm(N, axis=1, keepdims=True), 1e-9)
    uvl = np.zeros(nl * 2, np.float32)
    me.uv_layers.active.data.foreach_get("uv", uvl)
    UV = np.zeros((n, 2))
    UV[lv] = uvl.reshape(-1, 2)
    tris = []
    for p in me.polygons:
        vs = list(p.vertices)
        for k in range(1, len(vs) - 1):
            tris.append((vs[0], vs[k], vs[k + 1]))
    T = np.array(tris, np.int64)
    names = [g.name for g in mesh.vertex_groups]
    W = np.zeros((n, len(names)), np.float32)
    for v in mesh.data.vertices:
        for g in v.groups:
            W[v.index, g.group] = g.weight
    ev.to_mesh_clear()
    J = {pb.name: np.array(arm.matrix_world @ pb.head, np.float64) for pb in arm.pose.bones}
    return X, N, UV, T, W, names, J


def weld(X, tol=1e-5):
    """Canonical index per vertex (UV seams split Meshy's vertices; they share position, normal and weights)."""
    keys = np.round(X / tol).astype(np.int64)
    _, first, inv = np.unique(keys, axis=0, return_index=True, return_inverse=True)
    return first[inv.ravel()]


def smooth_normals(X, N, T, canon, max_angle=70.0):
    """Meshy's normals are split by angle: its low-poly limbs (an eight-sided forearm) come out flat-shaded, and the
    normal map doesn't hide those facets. Each vertex gets the area-weighted normal of the faces round its position
    that face within max_angle of its own (so the two sides of thin cloth never cancel out)."""
    fn = np.cross(X[T[:, 1]] - X[T[:, 0]], X[T[:, 2]] - X[T[:, 0]])  # area-weighted
    corner_c = canon[T.reshape(-1)]
    corner_n = np.repeat(fn, 3, axis=0)
    order = np.argsort(corner_c, kind="stable")
    cc, cn = corner_c[order], corner_n[order]
    starts = np.searchsorted(cc, np.arange(len(X)))
    ends = np.searchsorted(cc, np.arange(len(X)), side="right")
    unit = cn / np.maximum(np.linalg.norm(cn, axis=1, keepdims=True), 1e-12)
    cos_max = math.cos(math.radians(max_angle))
    out = N.copy()
    for v in range(len(X)):
        c = canon[v]
        a, b = starts[c], ends[c]
        if b <= a:
            continue
        keep = unit[a:b] @ N[v] > cos_max
        if keep.any():
            s = cn[a:b][keep].sum(0)
            ln = np.linalg.norm(s)
            if ln > 1e-12:
                out[v] = s / ln
    return out


def symmetric(J):
    out = dict(J)
    for k in J:
        if k.startswith("Left"):
            r = "Right" + k[4:]
            if r in J:
                lf, rt = J[k], J[r]
                avg = (np.array([-rt[0], rt[1], rt[2]]) + lf) * 0.5
                out[k] = avg
                out[r] = np.array([-avg[0], avg[1], avg[2]])
        elif k in ("Hips", "Spine02", "Spine01", "Spine", "neck", "Head", "head_end", "headfront"):
            out[k] = np.array([0.0, J[k][1], J[k][2]])
    return out


# --------------------------------------------------------------------------------------------- the fitted skeleton

def villager_weights(W, names):
    """Meshy's weights summed onto the villager bones: (N, NB)."""
    V = np.zeros((W.shape[0], NB), np.float64)
    for i, nm in enumerate(names):
        b = MAP.get(nm)
        if b is not None:
            V[:, IDX[b]] += W[:, i]
    s = V.sum(1, keepdims=True)
    return V / np.maximum(s, 1e-9)


def measure(J, X, V, cfg):
    """The proportions dict the skeleton and clips read (vbody.BASE keys), measured on the model."""
    P = dict(vbody.BASE)
    w = lambda *bones: sum(V[:, IDX[b]] for b in bones)  # noqa: E731
    top = float(X[:, 2].max())
    hip_z = float(J["LeftUpLeg"][2])
    pel_z = float(J["Hips"][2])
    sh_z = float(J["LeftArm"][2]) + 0.045
    head_z = float(J["Head"][2])
    P["leg"] = hip_z
    P["pelvis_up"] = pel_z - hip_z
    P["torso"] = sh_z - pel_z
    P["neck"] = max(0.02, head_z - sh_z - 0.02)
    # the crown: highest point near the head's axis (hair puffs and flower crowns beside it don't count)
    head_v = w("head") > 0.5
    Hd = X[head_v]
    axis = np.array([0.0, J["Head"][1]])
    near = np.linalg.norm(Hd[:, :2] - axis, axis=1) < 0.05
    crown = float(Hd[near, 2].max()) if near.any() else top
    P["head"] = (crown - head_z) / 0.86
    band = Hd[np.abs(Hd[:, 2] - (head_z + 0.4 * (crown - head_z))) < 0.02]
    P["head_w"] = float(np.ptp(band[:, 0])) if len(band) > 10 else 0.15
    P["head_d"] = float(np.ptp(band[:, 1])) if len(band) > 10 else 0.18
    P["shoulder_w"] = abs(float(J["LeftArm"][0]))
    P["hip_w"] = abs(float(J["LeftUpLeg"][0]))
    P["upper_arm"] = float(np.linalg.norm(J["LeftForeArm"] - J["LeftArm"]))
    P["forearm"] = float(np.linalg.norm(J["LeftHand"] - J["LeftForeArm"]))
    d = J["LeftHand"] - J["LeftForeArm"]
    d /= np.linalg.norm(d)
    hand = w("hand_L") > 0.5
    P["hand"] = float(((X[hand] - J["LeftHand"]) @ d).max()) if hand.any() else 0.17
    P["ankle_h"] = float(J["LeftFoot"][2])
    foot = (w("foot_L") > 0.5) & (X[:, 0] > 0)
    P["foot"] = float(np.ptp(X[foot, 1])) if foot.any() else 0.24
    P["arm_out"] = cfg["arm_out"]

    def radius(bone, a, b):
        sel = w(bone) > 0.7
        if not sel.any():
            return None
        p = X[sel]
        q = vbake.closest_on_segment(p, a, b)
        return float(np.median(np.linalg.norm(p - q, axis=1)))
    ar = radius("arm_L", J["LeftArm"], J["LeftForeArm"])
    tr = radius("thigh_L", J["LeftUpLeg"], J["LeftLeg"])
    k = top / 1.75
    P["arm_r"] = min(ar, 0.05 * k) if ar else 0.04 * k
    P["thigh_r"] = min(tr, 0.085 * k) if tr else 0.072 * k
    # the chest's front, the waist and the hips (hands on the chest and hips, cloth, ground clearance)
    ch = J["Spine01"]
    body = w("spine", "chest", "pelvis") > 0.5
    sel = body & (np.abs(X[:, 2] - ch[2]) < 0.03) & (np.abs(X[:, 0]) < 0.06)
    P["chest_d"] = float(ch[1] - X[sel, 1].min()) if sel.any() else 0.1 * k
    sel = body & (np.abs(X[:, 2] - ch[2]) < 0.03)
    P["chest_w"] = float(np.abs(X[sel, 0]).max()) if sel.any() else 0.15 * k
    sel = body & (np.abs(X[:, 2] - J["Spine02"][2]) < 0.03)
    P["waist_w"] = float(np.abs(X[sel, 0]).max()) if sel.any() else 0.13 * k
    sel = (w("pelvis", "thigh_L", "thigh_R") > 0.5) & (np.abs(X[:, 2] - hip_z) < 0.03)
    # (wide sleeves and shawls hang beside the hips: keep the hands-on-hips reach human)
    P["hip_r"] = min(float(np.abs(X[sel, 0]).max()) if sel.any() else 0.16 * k, 0.115 * top)
    P["head_w"] = min(P["head_w"], 0.095 * top)
    P["bust"] = 0.0
    P["braid_len"] = 0.3 * k
    return P


def finger_weights(V, X, sk, P):
    """Meshy's mitten hands: the four fingers move onto the middle finger chain (they curl together), the thumb onto
    the thumb chain. Blends across the knuckles are by distance along the hand, never smoothed over Meshy's edges."""
    L = P["hand"]
    for s in "LR":
        hb = IDX["hand_" + s]
        wr = sk.r("hand_" + s)
        d, f, n = sk.hand_d[s], sk.hand_f[s], sk.hand_n[s]
        hw = V[:, hb]
        sel = hw > 1e-3
        rel = X - wr
        t = rel @ d / L
        u = rel @ f / L
        # the thumb: on the thumb side of the palm, short of the knuckles (where the hand's width bulges out)
        thumb = sel & (u > 0.18) & (t > 0.08) & (t < 0.62)
        k1 = np.clip((t - 0.40) / 0.12, 0.0, 1.0)
        k1 = k1 * k1 * (3 - 2 * k1)
        k2 = np.clip((t - 0.66) / 0.12, 0.0, 1.0)
        k2 = k2 * k2 * (3 - 2 * k2)
        tk = np.clip((u - 0.18) / 0.08, 0.0, 1.0) * np.clip((t - 0.08) / 0.1, 0.0, 1.0)
        tk = tk * tk * (3 - 2 * tk)
        tk2 = np.clip((t - 0.4) / 0.12, 0.0, 1.0)
        for i in np.nonzero(sel)[0]:
            h = hw[i]
            if thumb[i]:
                a = h * tk[i]
                V[i, hb] -= a
                V[i, IDX["thumb2_" + s]] += a * tk2[i]
                V[i, IDX["thumb1_" + s]] += a * (1 - tk2[i])
            else:
                a = h * k1[i]
                V[i, hb] -= a
                V[i, IDX["mid2_" + s]] += a * k2[i]
                V[i, IDX["mid1_" + s]] += a * (1 - k2[i])
    return V


def cloth_weights(V, X, J, P, cfg, canon, cloth_mask=None):
    """Skirts and robes: below the hips the cloth is one tube round both legs. Meshy weights it to the nearer leg, so
    it would tear between the knees in a stride; here each vertex blends both thighs by its side (half and half at
    the middle) with the pelvis near the waist, and the shins come in toward the hem so it follows the feet."""
    if not (cfg.get("skirt") or cfg.get("robe")):
        return V
    hip_z = float(J["LeftUpLeg"][2])
    knee_z = float(J["LeftLeg"][2])
    ank_z = float(J["LeftFoot"][2])
    hx = abs(float(J["LeftUpLeg"][0]))
    legs = V[:, [IDX[b] for b in ("thigh_L", "thigh_R", "shin_L", "shin_R")]].sum(1)
    feet = V[:, [IDX["foot_L"], IDX["foot_R"]]].sum(1)
    # cloth: hangs between the legs or wide of them (bare legs and trousers hug the leg axis)
    xa = np.abs(X[:, 0])
    out = np.zeros(len(X), bool)
    leg_r = P["thigh_r"]
    for s, sx in (("L", 1), ("R", -1)):
        a, b = J[("Left" if s == "L" else "Right") + "UpLeg"], J[("Left" if s == "L" else "Right") + "Foot"]
        q = vbake.closest_on_segment(X, a, b)
        dist = np.linalg.norm((X - q)[:, :2], axis=1)
        out |= (X[:, 0] * sx > 0) & (dist > leg_r * 1.35)
    z = X[:, 2]
    cloth = (legs > 0.2) & (feet < 0.3) & (z < hip_z) & (z > ank_z + 0.02) & (out | (xa < hx * 0.55))
    # the hem: the lowest cloth; skirts that end above the knee keep their legs out of it
    if not cloth.any():
        return V
    # only cloth that hangs as one tube: drop thin bits that are really the inner legs
    hem = float(np.percentile(z[cloth], 1.0))
    sel = (z < hip_z) & (z > hem - 0.005) & (legs > 0.2) & (feet < 0.3)
    if cfg.get("skirt") and not cfg.get("robe"):
        # a skirt: everything inside its hem height is skirt only where it is out from the legs
        sel &= cloth | (xa < hx * 0.55)
    idx = np.nonzero(sel)[0]
    if cloth_mask is not None:
        cloth_mask[idx] = True
    log("  cloth: %d vertices from %.2f m down to the hem at %.2f m" % (len(idx), hip_z, hem))
    span = max(hip_z - hem, 0.05)
    for i in idx:
        p = X[i]
        depth = np.clip((hip_z - p[2]) / span, 0.0, 1.0)  # 0 at the hips, 1 at the hem
        side = np.clip(0.5 + p[0] / (3.4 * hx), 0.0, 1.0)
        side = side * side * (3 - 2 * side)
        pel = 0.55 * (1 - depth) ** 1.5
        shin = 0.0 if p[2] > knee_z else 0.75 * np.clip((knee_z - p[2]) / max(knee_z - hem, 0.05), 0, 1) ** 1.2
        legw = 1.0 - pel
        row = np.zeros(NB)
        row[IDX["pelvis"]] = pel
        row[IDX["thigh_L"]] = legw * side * (1 - shin)
        row[IDX["thigh_R"]] = legw * (1 - side) * (1 - shin)
        row[IDX["shin_L"]] = legw * side * shin
        row[IDX["shin_R"]] = legw * (1 - side) * shin
        V[i] = row
    return V


def arm_cloth_weights(V, X, J, cfg):
    """Wide sleeves, shawls and mantles hang from the arms down past the body: Meshy weights their low parts to the
    hips and legs, so a raised arm would pull them into long strands. Cloth out from the body's side that the arm
    bones already hold mostly follows the arm instead."""
    if not (cfg.get("sleeves") or cfg.get("shawl") or cfg.get("mantle")):
        return V
    arm_bones = {s: [IDX[b + s] for b in ("clav_", "arm_", "fore_", "hand_")] for s in "LR"}
    body = [IDX[b] for b in ("pelvis", "spine", "chest", "thigh_L", "thigh_R", "shin_L", "shin_R")]
    n = 0
    for s in "LR":
        a = V[:, arm_bones[s]].sum(1)
        sel = (a > 0.25) & (a < 0.98)
        for i in np.nonzero(sel)[0]:
            row = V[i]
            moved = row[body].sum() * 0.7
            if moved <= 0:
                continue
            row[body] *= 0.3
            ab = row[arm_bones[s]]
            row[arm_bones[s]] = ab + moved * ab / max(ab.sum(), 1e-9)
            n += 1
    log("  arm cloth: %d vertices follow the arms more" % n)
    return V


def top4(V):
    """Up to four bones per vertex, normalised: (N, 4) bone indices and weights."""
    order = np.argsort(-V, axis=1)[:, :4]
    w = np.take_along_axis(V, order, 1)
    w[w < 0.01] = 0.0
    w /= np.maximum(w.sum(1, keepdims=True), 1e-9)
    return order, w


# --------------------------------------------------------------------------------------------- props

def props_mesh(sk, P, variant, clip_variant, staff):
    """The villager props (tools, loads, the stake and pole, a staff) on the fitted skeleton (vbody's builders)."""
    b = vbody.Builder.__new__(vbody.Builder)
    b.variant, b.P, b.sk, b.m = variant, P, sk, vbody.VMesh()
    b.part_tris, b.layers, b.under_mantle = {}, [], False
    m = b.m
    if staff == "staff":
        vbody.build_staff(b, height=P["leg"] * 1.18)
    elif staff == "keeper":
        vbody.build_keeper_staff(b, height=P["leg"] * 1.45)
    elif staff == "oru":
        vbody.build_oru_staff(b, height=P["leg"] * 1.3)
    if clip_variant != "toddler":
        k = vbody.prop_scale(P)
        thatch = vanims.ALIAS.get(clip_variant, clip_variant) in vanims.THATCH
        for fn in (vbody.build_axe, vbody.build_hoe, vbody.build_loads, vbody.build_mallet, vbody.build_stake,
                   lambda b_: vbody.build_pole(b_, thatch=thatch)):
            start = len(m.co)
            fn(b)
            if k < 1.0:
                for i in range(start, len(m.co)):
                    bone = m.w[i][0][0]
                    anchor = sk.rest[bone]
                    m.co[i] = anchor + (m.co[i] - anchor) * k
    return m


# --------------------------------------------------------------------------------------------- baking

# Clips whose body rests on the ground (kneeling, sitting, lying): each frame is raised or lowered so the lowest point of
# the body (not of skirts and robes, which fold out on the ground in the shader) touches it. vanims places them with
# sphere stand-ins sized for the old bodies; Meshy's bodies and clothes fill them differently.
GROUNDED = {"lie", "pray", "sit", "weary"}


def bake_bones(sk, clip_variant, fps=vbake.FPS, body=None):
    """Every clip's bone transforms: (frames, NB, 3, 3) rotations, (frames, NB, 3) heads, (frames, NB) visible, and
    the clip table. body = (positions, bones, weights) of a sample of the mesh: GROUNDED clips touch the ground.

    The shader blends two frames bone by bone (world rotations and translations), which tears joints when a bone turns
    far between frames (a mallet strike swings 60 degrees in one): fast clips get more frames, doubled until no bone
    turns more than MAX_STEP degrees from one frame to the next (the VAT holds bones, not vertices: frames are cheap)."""
    ctx = vanims.Ctx(clip_variant, sk)
    Ws, Hs, Vs, table = [], [], [], []
    start = 0
    for clip in vanims.clips_for(clip_variant):
        base = vbake.CLIP_FRAMES.get(clip) or max(2, int(round(ctx.duration(clip) * fps)))
        frames = base
        while True:
            max_step.flips = None
            cw, ch, cv = bake_clip(sk, ctx, clip, frames, body)
            step = max_step(cw, cv, clip in vanims.ONCE)
            if step <= MAX_STEP or frames >= base * 4:
                break
            frames *= 2
        if frames != base:
            log("  %s: %d frames (a bone turned %.0f degrees between frames at %d)" % (clip, frames, step, frames // 2))
        if max_step.flips:
            log("  %s: flip: %s" % (clip, max_step.flips))
        Ws += cw
        Hs += ch
        Vs += cv
        table.append(dict(name=clip, start=start, frames=frames, duration=ctx.duration(clip), speed=ctx.speed(clip),
                          side=ctx.side_speed(clip), once=clip in vanims.ONCE))
        start += frames
    return np.array(Ws), np.array(Hs), np.array(Vs), table, ctx


MAX_STEP = 15.0
BODY_BONES = [IDX[n] for n in NAMES if n not in PROPS and not n.startswith("braid")]


def max_step(Ws, Vs, once):
    """The largest turn (degrees) of any body bone between consecutive frames (and from the last back to the first)."""
    W = np.array(Ws)[:, BODY_BONES]
    nxt = np.roll(W, -1, axis=0)
    if once:
        W, nxt = W[:-1], nxt[:-1]
    rel = np.einsum("fbji,fbjk->fbik", W, nxt)
    cos = np.clip((np.trace(rel, axis1=2, axis2=3) - 1.0) * 0.5, -1.0, 1.0)
    deg = np.degrees(np.arccos(cos))
    # (a turn of more than FLIP degrees in one frame is a flip, not fast motion: more frames don't help; logged)
    flips = deg > FLIP
    if flips.any():
        f, b = np.argwhere(flips)[0]
        max_step.flips = "%s turns %.0f degrees at frame %d" % (NAMES[BODY_BONES[b]], deg[f, b], f)
    return float(np.where(flips, 0.0, deg).max())


max_step.flips = None
FLIP = 100.0


def bake_clip(sk, ctx, clip, frames, body):
    fn = vanims.FUNCS[clip]
    once = clip in vanims.ONCE
    prev = None
    Ws, Hs, Vs = [], [], []
    for f, t, kept in vbake.clip_times(frames, once, 1):
        S = solve(sk, fn(ctx, t), prev)
        prev = S
        if not kept:
            continue
        H = S.H.copy()
        if body is not None and (clip in GROUNDED or "--ground-report" in sys.argv):
            low = float(skin_cpu(body[0], body[1], body[2], S.W, S.H, sk.rest)[:, 2].min())
            if clip in GROUNDED:
                H[:, 2] -= low
            ground_log.setdefault(clip, []).append(low)
        Ws.append(S.W.copy())
        Hs.append(H)
        Vs.append(np.array([0.0 if (NAMES[b] in PROPS and not S.vis[NAMES[b]]) else 1.0 for b in range(NB)]))
    return Ws, Hs, Vs


ground_log = {}


def skin_cpu(X, bones, wts, W, H, rest):
    """Linear blend skinning of rest positions X for one frame (the shader does the same)."""
    out = np.zeros_like(X)
    for k in range(4):
        b = bones[:, k]
        out += wts[:, k:k + 1] * (np.einsum("nij,nj->ni", W[b], X - rest[b]) + H[b])
    return out


def write_vat(W, H, Vis, rest, path):
    """Bone columns: bone b at columns 2b (translation, visible) and 2b + 1 (rotation quaternion), Godot axes, row f =
    frame f: a rest point p moves to q * p + translation. RGBA32F EXR."""
    F = len(W)
    img = np.zeros((F, 2 * NB, 4), np.float32)
    for b in range(NB):
        Rb = np.einsum("ij,fjk,lk->fil", C_GODOT, W[:, b], C_GODOT)
        v = Vis[:, b]
        # a hidden prop's matrix is scaled to nothing: any rotation will do, the shader collapses it
        Rb = np.where((v > 0.5)[:, None, None], Rb, np.eye(3))
        # the translation with the rest head folded in: p' = q * p + (head - q * rest)
        rg = C_GODOT @ rest[b]
        img[:, 2 * b, :3] = H[:, b] @ C_GODOT.T - np.einsum("fij,j->fi", Rb, rg)
        img[:, 2 * b, 3] = v
        img[:, 2 * b + 1] = vbake.quat_from_matrices(Rb)
    flipped = img[::-1].copy()
    im = bpy.data.images.new("vat", width=2 * NB, height=F, alpha=True, float_buffer=True)
    im.colorspace_settings.name = "Non-Color"
    im.pixels.foreach_set(flipped.reshape(-1))
    s = bpy.context.scene.render.image_settings
    s.file_format = "OPEN_EXR"
    s.color_mode = "RGBA"
    s.color_depth = "32"
    s.exr_codec = "ZIP"
    im.filepath_raw = path
    im.file_format = "OPEN_EXR"
    im.save_render(path, scene=bpy.context.scene)
    bpy.data.images.remove(im)
    if not os.path.exists(path + ".import"):
        # float data, not colours: never compressed, no mipmaps
        with open(path + ".import", "w") as f:
            f.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=3\n'
                    'mipmaps/generate=false\nprocess/fix_alpha_border=false\ndetect_3d/compress_to=0\n')


# --------------------------------------------------------------------------------------------- textures

def image_px(img):
    _ = img.pixels[0]
    w, h = img.size
    return np.array(img.pixels[:], np.float32).reshape(h, w, 4)


def save_png(px, path, colorspace="sRGB", fmt="PNG", quality=95):
    h, w = px.shape[:2]
    rgba = np.concatenate([px[..., :3], px[..., 3:4] if px.shape[2] == 4 else np.ones((h, w, 1), np.float32)], -1)
    im = bpy.data.images.new(os.path.basename(path), w, h, alpha=fmt == "PNG", float_buffer=False)
    im.colorspace_settings.name = colorspace
    im.pixels.foreach_set(np.clip(rgba, 0, 1).astype(np.float32).ravel())
    im.filepath_raw = path
    im.file_format = fmt
    if fmt == "PNG":
        s = bpy.context.scene.render.image_settings
        s.color_mode = "RGBA"
        s.color_depth = "8"
        s.compression = 90
    if fmt == "JPEG":
        im.save(quality=quality)
    else:
        im.save()
    bpy.data.images.remove(im)


def texel_labels(UV, T, V, w, h):
    """Which part each texel is painted on: 0 none, 1 torso, 2 hips and legs, 3 head, 4 arms, 5 hands, 6 feet."""
    groups = {1: ("spine", "chest", "clav_L", "clav_R"), 2: ("pelvis", "thigh_L", "thigh_R", "shin_L", "shin_R"),
              3: ("head", "neck"), 4: ("arm_L", "arm_R", "fore_L", "fore_R"),
              5: tuple(n for n in NAMES if n.startswith(("hand_", "thumb", "index", "mid", "ring", "pinky"))),
              6: ("foot_L", "foot_R")}
    S = np.stack([V[:, [IDX[b] for b in bs]].sum(1) for _, bs in sorted(groups.items())], 1)
    part = np.argmax(S, 1) + 1
    lab = np.zeros((h, w), np.int8)
    pts = UV * np.array([w, h])
    for t in T:
        votes = np.bincount(part[t], minlength=7)
        label = int(np.argmax(votes))
        a, b, c = pts[t[0]], pts[t[1]], pts[t[2]]
        x0, y0 = np.floor(np.minimum(np.minimum(a, b), c)).astype(int)
        x1, y1 = np.ceil(np.maximum(np.maximum(a, b), c)).astype(int)
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, w - 1), min(y1, h - 1)
        if x1 < x0 or y1 < y0:
            continue
        d = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(d) < 1e-12:
            continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        w1 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / d
        w2 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / d
        inside = (w1 >= -0.02) & (w2 >= -0.02) & (w1 + w2 <= 1.02)
        lab[y0:y1 + 1, x0:x1 + 1][inside] = label
    return lab


def hsv(px):
    mx = px.max(-1)
    mn = px.min(-1)
    d = mx - mn
    s = np.where(mx > 1e-4, d / np.maximum(mx, 1e-4), 0)
    r, g, b = px[..., 0], px[..., 1], px[..., 2]
    h = np.zeros_like(mx)
    safe = d > 1e-5
    rm = safe & (mx == r)
    gm = safe & (mx == g) & ~rm
    bm = safe & ~rm & ~gm
    h[rm] = ((g - b)[rm] / d[rm]) % 6
    h[gm] = (b - r)[gm] / d[gm] + 2
    h[bm] = (r - g)[bm] / d[bm] + 4
    return h / 6.0, s, mx


def skin_weight(base, lab):
    """How much each texel looks like the hands' bare skin (0..1), and that skin colour."""
    h_, s_, v_ = hsv(base)
    sel = base[(lab == 5) & (s_ > 0.15) & (v_ > 0.12)]
    if len(sel) < 100:
        return np.zeros(base.shape[:2]), None
    sk = np.median(sel, 0)
    sh, ss, sv = (float(x[0, 0]) for x in hsv(sk[None, None, :]))
    dh = np.abs(((h_ - sh) + 0.5) % 1.0 - 0.5)
    lv = np.log(np.maximum(v_, 1e-3) / max(sv, 1e-3))
    w = np.exp(-(dh / 0.03) ** 2) * np.exp(-((s_ - ss) / 0.14) ** 2) * np.exp(-(lv / 0.55) ** 2)
    return np.clip(w * 1.6, 0.0, 1.0) * (lab > 0), sk


def window(base, name):
    """Soft membership of a garment colour window (WINDOWS)."""
    hc, hw, smin, vmin = WINDOWS[name]
    h_, s_, v_ = hsv(base)
    dh = np.abs(((h_ - hc) + 0.5) % 1.0 - 0.5)
    w = np.clip((hw - dh) / (0.35 * hw), 0, 1) * np.clip((s_ - smin) / 0.08 + 0.5, 0, 1) * np.clip((v_ - vmin) / 0.05 + 0.5, 0, 1)
    return w


def recolour(base, wmask, target):
    """The texels in the (soft) mask moved to the target colour, their light, shade and pattern kept: hue taken to the
    target's, saturation and value scaled by the ratio of the target's to the masked texels' median."""
    sel = wmask > 0.3
    if sel.sum() < 50:
        return base
    med = np.median(base[sel], 0)
    mh, ms, mv = colorsys.rgb_to_hsv(*med)
    th, ts, tv = colorsys.rgb_to_hsv(*target)
    h_, s_, v_ = hsv(base)
    if ts < 0.18:
        # undyed: the texel's light in the target colour
        lum = base @ np.array([0.3, 0.59, 0.11])
        new = np.clip(lum[..., None] / max(float(np.dot(med, (0.3, 0.59, 0.11))), 0.05) * np.array(target), 0, 1)
    else:
        hh = (th + (h_ - mh) * 0.6) % 1.0
        ss = np.clip(s_ * ts / max(ms, 0.05), 0, 1)
        vv = np.clip(v_ * tv / max(mv, 0.05), 0, 1)
        i = np.floor(hh * 6.0).astype(int) % 6
        f = hh * 6.0 - np.floor(hh * 6.0)
        p, q, t = vv * (1 - ss), vv * (1 - f * ss), vv * (1 - (1 - f) * ss)
        r = np.choose(i, [vv, q, p, p, t, vv])
        g = np.choose(i, [t, vv, vv, q, p, p])
        b = np.choose(i, [p, p, t, vv, vv, q])
        new = np.stack([r, g, b], -1)
    return base + (new - base) * wmask[..., None]


def textures(model, mat, UV, T, V, cfg):
    """Padded colour layers (Meshy's plus the recolours, a vertical strip for a Texture2DArray) with the material class
    in alpha, and the padded normal map."""
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    base_img = bsdf.inputs["Base Color"].links[0].from_node.image
    nrm_node = bsdf.inputs["Normal"].links[0].from_node
    nrm_img = nrm_node.inputs["Color"].links[0].from_node.image
    base = image_px(base_img)[..., :3]
    nrm = image_px(nrm_img)[..., :3]
    h, w = base.shape[:2]
    mask = meshy_tex.used_mask(UV, T, w, h)
    lab = texel_labels(UV, T, V, w, h)
    lab = meshy_tex.fill(lab, lab > 0)
    base = meshy_tex.fill(base, mask)
    nrm = meshy_tex.fill(nrm, mask)
    skin_w, skin_col = skin_weight(base, lab)
    log("  skin %s, %.0f%% of the body's texels" % (None if skin_col is None else np.round(skin_col, 2), 100 * (skin_w > 0.5)[lab > 0].mean()))
    _, s_, v_ = hsv(base)
    # hair: dark or grey texels on the head that aren't skin
    hair = (lab == 3) & (skin_w < 0.3) & ((v_ < 0.25) | (s_ < 0.12))
    cls = np.where(skin_w > 0.5, 1.0, np.where(hair, 0.5, 0.0)).astype(np.float32)
    cls = ndimage.uniform_filter(cls, 3)
    layers = [base]
    cloth = np.isin(lab, (1, 2, 4, 6)).astype(np.float32)
    cloth = ndimage.uniform_filter(cloth, 5) * (1.0 - skin_w)
    for rules in cfg.get("layers", []):
        px = base
        for win, tgt in rules.items():
            wm = window(base, win) * cloth
            px = recolour(px, wm, np.array(PALETTE[tgt], np.float32))
            log("  layer %d: %s -> %s (%.1f%% of the texels)" % (len(layers), win, tgt, 100 * (wm > 0.5).mean()))
        layers.append(px)
    os.makedirs(TEX, exist_ok=True)
    strip = np.concatenate(layers[::-1], 0)
    save_png(strip, os.path.join(TEX, "%s_albedo.jpg" % model), fmt="JPEG", quality=94)
    # the material class rides in the normal map's alpha (the colour layers stay JPEG)
    from PIL import Image
    rgba = np.clip(np.round(np.concatenate([nrm, cls[..., None]], -1)[::-1] * 255.0), 0, 255).astype(np.uint8)
    Image.fromarray(rgba, "RGBA").save(os.path.join(TEX, "%s_normal.webp" % model), lossless=True, quality=100, method=4,
                                       exact=True)
    write_imports(model, len(layers))
    textures.layers = layers
    dbg = np.concatenate([np.concatenate([px, np.ones_like(cls[..., None])], -1) for px in layers], 1)
    os.makedirs(DBG, exist_ok=True)
    save_png(dbg[::4, ::4], os.path.join(DBG, "%s_layers.png" % model))
    save_png(np.stack([cls, cls, cls, np.ones_like(cls)], -1)[::2, ::2], os.path.join(DBG, "%s_class.png" % model))
    return len(layers)


def write_imports(model, n_layers):
    if os.path.exists(os.path.join(TEX, "%s_albedo.jpg.import" % model)):
        return  # (Godot completes them on import; those versions are committed)
    with open(os.path.join(TEX, "%s_albedo.jpg.import" % model), "w") as f:
        f.write('[remap]\n\nimporter="2d_array_texture"\ntype="CompressedTexture2DArray"\n\n[params]\n\n'
                'compress/mode=2\ncompress/high_quality=true\ncompress/lossy_quality=0.7\ncompress/hdr_compression=1\n'
                'compress/channel_pack=0\nmipmaps/generate=true\nmipmaps/limit=-1\nslices/horizontal=1\n'
                'slices/vertical=%d\n' % n_layers)
    with open(os.path.join(TEX, "%s_normal.webp.import" % model), "w") as f:
        f.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\ncompress/mode=2\n'
                'compress/high_quality=true\ncompress/normal_map=2\nmipmaps/generate=true\nroughness/mode=0\n'
                'process/fix_alpha_border=false\ndetect_3d/compress_to=0\n')


# --------------------------------------------------------------------------------------------- ambient occlusion

def vertex_ao(X, N, T, canon, samples=40, max_d=0.25):
    """Ambient occlusion per welded vertex at the rest pose (short rays against the body)."""
    from mathutils.bvhtree import BVHTree
    uniq = np.unique(canon)
    tc = canon[T]
    tree = BVHTree.FromPolygons([Vector(p) for p in X], [tuple(int(x) for x in t) for t in tc], epsilon=0.0)
    rng = np.random.default_rng(7)
    u1, u2 = rng.random(samples), rng.random(samples)
    r = np.sqrt(u1)
    dirs = np.stack([r * np.cos(2 * np.pi * u2), r * np.sin(2 * np.pi * u2), np.sqrt(1 - u1)], axis=1)
    ao = np.ones(len(X))
    for i in uniq:
        n = N[i]
        t1 = np.cross(n, [0, 0, 1.0]) if abs(n[2]) < 0.9 else np.cross(n, [1.0, 0, 0])
        t1 /= np.linalg.norm(t1)
        t2 = np.cross(n, t1)
        o = Vector(X[i] + n * 0.002)
        hit = 0.0
        for d in dirs:
            loc, _, _, dist = tree.ray_cast(o, Vector(t1 * d[0] + t2 * d[1] + n * d[2]), max_d)
            if loc is not None:
                hit += min(max((dist - 0.003) / 0.02, 0.0), 1.0) * (1.0 - dist / max_d) ** 0.6
        ao[i] = 1.0 - hit / samples
    return np.clip(ao[canon], 0.0, 1.0) ** 1.3


# --------------------------------------------------------------------------------------------- export

def build_object(name, X, N, UV, faces, code, bones, wts):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in X], [], [tuple(int(i) for i in f) for f in faces])
    me.validate(clean_customdata=False)
    mat = bpy.data.materials.get("villager") or bpy.data.materials.new("villager")
    me.materials.append(mat)
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    vidx = np.array([lp.vertex_index for lp in me.loops])
    col = 2.0 * bones.astype(np.float64)
    layers = [("UVMap", UV), ("VAT", np.stack([np.zeros(len(X)), 1.0 - code], 1)),
              ("B01", np.stack([col[:, 0], 1.0 - col[:, 1]], 1)), ("B23", np.stack([col[:, 2], 1.0 - col[:, 3]], 1)),
              ("W01", np.stack([wts[:, 0], 1.0 - wts[:, 1]], 1)), ("W23", np.stack([wts[:, 2], 1.0 - wts[:, 3]], 1))]
    for nm, arr in layers:
        uv = me.uv_layers.new(name=nm)
        uv.data.foreach_set("uv", np.asarray(arr, np.float64)[vidx].reshape(-1))
    me.normals_split_custom_set_from_vertices([tuple(n) for n in N])
    me.update()
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


def export_glb(ob, path):
    for o in bpy.context.scene.objects:
        o.select_set(o == ob)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_apply=True,
                              export_yup=True, export_normals=True, export_tangents=True, export_texcoords=True,
                              export_vertex_color="NONE", export_materials="PLACEHOLDER", export_image_format="NONE",
                              export_attributes=False, export_skins=False, export_animations=False)
    # (tangents: Blender's MikkTSpace on the texture UVs, as Meshy baked the normal map; the shader skins them)
    imp = path + ".import"
    if os.path.exists(imp):
        return  # (Godot completes it on import; that version is committed)
    with open(imp, "w") as f:
            f.write('[remap]\n\nimporter="scene"\nimporter_version=1\ntype="PackedScene"\n\n[params]\n\n'
                    'meshes/ensure_tangents=true\nmeshes/generate_lods=false\nmeshes/create_shadow_meshes=false\n'
                    'meshes/light_baking=0\nmeshes/force_disable_compression=true\nanimation/import=false\n')


def far_version(X, UV, T, V, canon, ao, ratio):
    """A decimated copy for people far from the camera (Blender's collapse decimation on the welded mesh; UVs and the
    bone weights are interpolated by the modifier)."""
    uniq, inv = np.unique(canon, return_inverse=True)
    Xw = X[uniq]
    Tw = inv[T]
    me = bpy.data.meshes.new("far")
    me.from_pydata([tuple(v) for v in Xw], [], [tuple(int(i) for i in t) for t in Tw])
    me.validate()
    uvl = me.uv_layers.new(name="UVMap")
    lv = np.array([lp.vertex_index for lp in me.loops])
    # each loop's UV: the face's original vertex (split at seams)
    corner_uv = UV[T.reshape(-1)]
    uvl.data.foreach_set("uv", corner_uv.reshape(-1))
    ob = bpy.data.objects.new("far", me)
    bpy.context.scene.collection.objects.link(ob)
    Vw = V[uniq]
    used = [b for b in range(NB) if Vw[:, b].max() > 1e-4]
    for b in used:
        g = ob.vertex_groups.new(name=NAMES[b])
        for i in np.nonzero(Vw[:, b] > 1e-4)[0]:
            g.add([int(i)], float(Vw[i, b]), "REPLACE")
    ga = ob.vertex_groups.new(name="_ao")
    for i in range(len(uniq)):
        ga.add([i], float(ao[uniq[i]]), "REPLACE")
    mod = ob.modifiers.new("dec", "DECIMATE")
    mod.decimate_type = "COLLAPSE"
    mod.ratio = ratio
    mod.use_collapse_triangulate = True
    dg = bpy.context.evaluated_depsgraph_get()
    em = ob.evaluated_get(dg).to_mesh()
    n = len(em.vertices)
    Xf = np.array([v.co[:] for v in em.vertices])
    gi = {g.index: g.name for g in ob.vertex_groups}
    Vf = np.zeros((n, NB))
    aof = np.ones(n)
    for v in em.vertices:
        for g in v.groups:
            nm = gi[g.group]
            if nm == "_ao":
                aof[v.index] = g.weight
            else:
                Vf[v.index, IDX[nm]] = g.weight
    # split vertices per distinct UV (the exporter would too; we need per-vertex arrays)
    lvf = np.array([lp.vertex_index for lp in em.loops])
    uvf = np.zeros(len(em.loops) * 2)
    em.uv_layers.active.data.foreach_get("uv", uvf)
    uvf = uvf.reshape(-1, 2)
    keys = {}
    outX, outUV, outV, outAO, faces = [], [], [], [], []
    for p in em.polygons:
        f = []
        for li in p.loop_indices:
            vi = lvf[li]
            k = (vi, round(uvf[li, 0] * 8192), round(uvf[li, 1] * 8192))
            if k not in keys:
                keys[k] = len(outX)
                outX.append(Xf[vi])
                outUV.append(uvf[li])
                outV.append(Vf[vi])
                outAO.append(aof[vi])
            f.append(keys[k])
        faces.append(f)
    ob.evaluated_get(dg).to_mesh_clear()
    bpy.data.objects.remove(ob)
    Xo = np.array(outX)
    Fo = np.array(faces)
    Vo = np.array(outV)
    Vo /= np.maximum(Vo.sum(1, keepdims=True), 1e-9)
    canon_o = weld(Xo)
    No = vbake.normals(Xo, Fo, canon_o)
    return Xo, No, np.array(outUV), Fo, Vo, np.array(outAO)


# --------------------------------------------------------------------------------------------- preview

def preview(model, objs_spec, out, A):
    """Renders posed copies (Cycles, CPU) with the Meshy material: a quick look at poses and weights."""
    scene = bpy.context.scene
    x = 0.0
    for ob, label in objs_spec:
        if label is None:  # the props of the figure before
            x -= float(A.get("preview-step", "0.9"))
        ob.location.x = x
        ob.rotation_euler.z = math.radians(float(A.get("preview-yaw", "0")))
        x += float(A.get("preview-step", "0.9"))
    bpy.ops.mesh.primitive_plane_add(size=60)
    ground = bpy.context.object
    gm = bpy.data.materials.new("ground")
    gm.use_nodes = True
    gm.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.35, 0.33, 0.28, 1)
    ground.data.materials.append(gm)
    scene.world = bpy.data.worlds.new("w")
    scene.world.use_nodes = True
    scene.world.node_tree.nodes["Background"].inputs["Color"].default_value = (0.55, 0.65, 0.8, 1)
    scene.world.node_tree.nodes["Background"].inputs["Strength"].default_value = 0.7
    bpy.ops.object.light_add(type="SUN", rotation=(math.radians(45), 0, math.radians(-30)))
    bpy.context.object.data.energy = 3.5
    cx = (x - float(A.get("preview-step", "0.9"))) / 2
    W_, H_ = int(A.get("preview-w", "1600")), int(A.get("preview-h", "700"))
    half_w = max(cx + 0.6, 1.2 * W_ / H_)
    dist = half_w / math.tan(math.atan(18 / 50))
    loc = (cx, -dist, 0.9 + dist * 0.05)
    look = Vector((cx, 0, 0.85))
    if "preview-cam" in A:
        loc = tuple(float(v) for v in A["preview-cam"].split(","))
        look = Vector(tuple(float(v) for v in A.get("preview-look", "0,0,1").split(",")))
    bpy.ops.object.camera_add(location=loc)
    cam = bpy.context.object
    cam.rotation_euler = (look - cam.location).to_track_quat("-Z", "Y").to_euler()
    cam.data.lens = float(A.get("preview-lens", "50"))
    scene.camera = cam
    scene.render.engine = "CYCLES"
    scene.cycles.samples = int(A.get("preview-samples", "16"))
    scene.cycles.use_denoising = True
    scene.render.resolution_x = W_
    scene.render.resolution_y = H_
    scene.render.filepath = out
    scene.render.image_settings.file_format = "PNG"
    scene.render.image_settings.color_depth = "8"
    scene.render.image_settings.color_mode = "RGB"
    bpy.ops.render.render(write_still=True)
    log("preview: %s" % out)


def posed_object(name, X, faces, UV, mat):
    me = bpy.data.meshes.new(name)
    me.from_pydata([tuple(v) for v in X], [], [tuple(int(i) for i in f) for f in faces])
    uv = me.uv_layers.new(name="UVMap")
    vidx = np.array([lp.vertex_index for lp in me.loops])
    uv.data.foreach_set("uv", UV[vidx].reshape(-1))
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    me.materials.append(mat)
    ob = bpy.data.objects.new(name, me)
    bpy.context.scene.collection.objects.link(ob)
    return ob


# --------------------------------------------------------------------------------------------- main

def main():
    A = args()
    model = A["model"]
    cfg = MODELS[model]
    src = cfg.get("src", model)
    import glob
    path = sorted(glob.glob(os.path.join(SRC, src, "rigged_*.glb")))[-1]
    log("meshy villager %s: %s" % (model, os.path.relpath(path, ROOT)))
    marm, mesh = load(path)
    # the height: Meshy scaled the rig to the asked height; toddlers are the boy made small
    zt = max((mesh.matrix_world @ v.co).z for v in mesh.data.vertices)
    k = cfg["height"] / zt
    if abs(k - 1.0) > 0.005:
        marm.scale = marm.scale * k
        bpy.context.view_layer.update()
        log("  scaled %.3f (top %.3f -> %.3f)" % (k, zt, cfg["height"]))
    rest_arms(marm, cfg["arm_out"])
    X, N, UV, T, W, gnames, Jm = extract(marm, mesh)
    mat = mesh.data.materials[0]
    J = symmetric(Jm)
    canon = weld(X)
    log("  %d vertices (%d positions), %d triangles, height %.3f" % (len(X), len(np.unique(canon)), len(T), X[:, 2].max()))
    if "flat-normals" not in A:
        N = smooth_normals(X, N, T, canon)
    V = villager_weights(W, gnames)
    P = measure(J, X, V, cfg)
    joints = {vb: J[mb] for vb, mb in JOINTS.items()}
    joints["root"] = np.zeros(3)
    sk = Skeleton(P, joints=joints, mitten=True)
    log("  P: " + ", ".join("%s %.3f" % (kk, P[kk]) for kk in ("leg", "torso", "neck", "head", "head_w", "shoulder_w",
                                                                "upper_arm", "forearm", "hand", "ankle_h", "foot",
                                                                "arm_r", "thigh_r", "chest_d", "hip_r")))
    V = finger_weights(V, X, sk, P)
    cloth_mask = np.zeros(len(X), bool)
    V = cloth_weights(V, X, J, P, cfg, canon, cloth_mask)
    V = arm_cloth_weights(V, X, J, cfg)
    # welded copies share their weights exactly (a seam must never open)
    V = V[canon]
    bones, wts = top4(V)
    variants = [v for v, spec in VARIANTS.items() if spec[0] == model]
    if A.get("variants"):
        variants = [v for v in variants if v in A["variants"].split(",")]
    meta_path = os.path.join(OUT, "villagers.json")
    meta = json.load(open(meta_path)) if os.path.exists(meta_path) else {}
    export = "no-export" not in A and "preview" not in A and "preview-layers" not in A
    n_layers = None
    ao = None
    if export and cfg.get("tex"):
        n_layers = len(MODELS[cfg["tex"]].get("layers", [])) + 1  # another model's textures (the same UVs)
    elif export:
        n_layers = textures(model, mat, UV, T, V, cfg)
    if export:
        ao = vertex_ao(X, N, T, canon)
        Xf, Nf, UVf, Ff, Vf, AOf = far_version(X, UV, T, V, canon, ao, float(A.get("far", "0.18")))
        bf, wf = top4(Vf)
        far2 = far_version(X, UV, T, V, canon, ao, float(A.get("far2", "0.07")))
        b2, w2 = top4(far2[4])
        log("  farthest version: %d vertices, %d triangles" % (len(far2[0]), len(far2[3])))
        log("  far version: %d vertices, %d triangles" % (len(Xf), len(Ff)))
    previews = []
    if "preview-layers" in A:
        # each colour layer on the model in its rest pose
        textures(model, mat, UV, T, V, cfg)
        for k, px in enumerate(textures.layers):
            img = bpy.data.images.new("layer%d" % k, px.shape[1], px.shape[0], alpha=False)
            img.pixels.foreach_set(np.concatenate([px, np.ones(px.shape[:2] + (1,), np.float32)], -1).ravel())
            m2 = mat.copy()
            bsdf = next(n for n in m2.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
            bsdf.inputs["Base Color"].links[0].from_node.image = img
            previews.append((posed_object("layer%d" % k, X, T, UV, m2), "layer%d" % k))
        variants = []
    for variant in variants:
        _, clip_variant, staff, layer_ids = VARIANTS[variant]
        sample = np.unique(canon)
        sample = sample[~cloth_mask[sample]][::2]
        Wb, Hb, Vb, table, ctx = bake_bones(sk, clip_variant, body=(X[sample], bones[sample], wts[sample]))
        for clip, lows in ground_log.items():
            log("  ground %s: lowest point %.3f .. %.3f m" % (clip, min(lows), max(lows)))
        ground_log.clear()
        pm = props_mesh(sk, P, variant, clip_variant, staff)
        pX = np.array(pm.co) if pm.co else np.zeros((0, 3))
        pF = [list(f) for f in pm.faces]
        pdense = np.zeros((len(pX), NB))
        for i, wl in enumerate(pm.w):
            for b, x in wl:
                pdense[i, b] += x
        pb, pw = top4(pdense) if len(pX) else (np.zeros((0, 4), int), np.zeros((0, 4)))
        log("  %s: clips of %s, %d frames, props %d vertices" % (variant, clip_variant, len(Wb), len(pX)))
        if "preview" in A:
            pmat = bpy.data.materials.new("prop")
            pmat.use_nodes = True
            pmat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.4, 0.28, 0.17, 1)
            names = [c["name"] for c in table]
            for spec in A["preview"].split(","):
                clip, _, ph = spec.partition(":")
                c = table[names.index(clip)]
                f = c["start"] + min(int(float(ph or 0) * c["frames"]), c["frames"] - 1)
                Xp = skin_cpu(X, bones, wts, Wb[f], Hb[f], sk.rest)
                previews.append((posed_object("%s_%s" % (variant, spec), Xp, T, UV, mat), spec))
                if len(pX):
                    vis = Vb[f][pb[:, 0]] > 0.5
                    Pp = skin_cpu(pX, pb, pw, Wb[f], Hb[f], sk.rest)
                    shown = int(A.get("preview-load", "2"))
                    keep = [fc for fc in pF if vis[fc].all() and pm.load[fc[0]] in (0, shown)]
                    if keep:
                        ob = posed_object("p_%s_%s" % (variant, spec), Pp, keep, np.zeros((len(Pp), 2)), pmat)
                        previews.append((ob, None))
            continue
        if not export:
            continue
        # the body (Meshy texture) and the props (villager atlas) in one mesh
        code_b = FLAG_MESHY + 0.05 + 0.9 * ao
        pN = vbake.normals(pX, vbake.triangles(pm), vbake.weld_map(pm)) if len(pX) else np.zeros((0, 3))
        pcode = (np.array(pm.mat) + 8 * np.array(pm.load) + 32 * np.array(pm.part)).astype(float) + 0.95 if len(pX) else np.zeros(0)
        pUV = np.array(pm.uv) if len(pX) else np.zeros((0, 2))
        n0 = len(X)
        allX = np.concatenate([X, pX])
        allN = np.concatenate([N, pN])
        allUV = np.concatenate([UV, pUV])
        allF = [list(t) for t in T] + [[i + n0 for i in f] for f in pF]
        allC = np.concatenate([code_b, pcode])
        allB = np.concatenate([bones, pb])
        allW = np.concatenate([wts, pw])
        ob = build_object("villager_" + variant, allX, allN, allUV, allF, allC, allB, allW)
        export_glb(ob, os.path.join(OUT, "villager_%s.glb" % variant))
        bpy.data.objects.remove(ob)
        nf = len(Xf)
        ob = build_object("villager_%s_far" % variant, np.concatenate([Xf, pX]), np.concatenate([Nf, pN]),
                          np.concatenate([UVf, pUV]), [list(t) for t in Ff] + [[i + nf for i in f] for f in pF],
                          np.concatenate([FLAG_MESHY + FLAG_FAR + 0.05 + 0.9 * AOf, pcode]), np.concatenate([bf, pb]),
                          np.concatenate([wf, pw]))
        export_glb(ob, os.path.join(OUT, "villager_%s_far.glb" % variant))
        bpy.data.objects.remove(ob)
        n2 = len(far2[0])
        ob = build_object("villager_%s_far2" % variant, np.concatenate([far2[0], pX]), np.concatenate([far2[1], pN]),
                          np.concatenate([far2[2], pUV]), [list(t) for t in far2[3]] + [[i + n2 for i in f] for f in pF],
                          np.concatenate([FLAG_MESHY + FLAG_FAR + 0.05 + 0.9 * far2[5], pcode]), np.concatenate([b2, pb]),
                          np.concatenate([w2, pw]))
        export_glb(ob, os.path.join(OUT, "villager_%s_far2.glb" % variant))
        bpy.data.objects.remove(ob)
        write_vat(Wb, Hb, Vb, sk.rest, os.path.join(OUT, "villager_%s_vat.exr" % variant))
        # the rest pose round trip: CPU skinning at frame 0 must stay on the body
        height = float(X[:, 2].max())
        extra = {}
        if "build" in [c["name"] for c in table]:
            top = vanims._build_geom(ctx)["top"]
            extra["stake"] = [round(float(x), 3) for x in C_GODOT @ np.array(top)]
        meta.setdefault("variants", {})[variant] = dict(
            model=model, tex=cfg.get("tex", model), layers=layer_ids, n_layers=n_layers, vertices=int(len(allX)), triangles=int(len(allF)),
            far_vertices=int(nf + len(pX)), far_triangles=int(len(Ff) + len(pF)), frames=int(len(Wb)), columns=2 * NB,
            height=round(height, 3), parts=[], groups=[], **extra,
            clips={c["name"]: dict(start=c["start"], frames=c["frames"], duration=round(c["duration"], 4),
                                   speed=round(c["speed"], 4), side=round(c["side"], 4),
                                   **({"once": True} if c.get("once") else {})) for c in table})
        log("  %s: %d vertices, %d triangles (far %d, %d)" % (variant, len(allX), len(allF), nf + len(pX), len(Ff) + len(pF)))
    if "preview" in A or "preview-layers" in A:
        for o in (mesh, marm):
            o.hide_render = True
        out = A.get("preview-out", os.path.join(DBG, "%s_preview.png" % model))
        os.makedirs(os.path.dirname(out), exist_ok=True)
        preview(model, previews, out, A)
        return
    if export:
        meta["fps"] = vbake.FPS
        meta["clips"] = vanims.CLIPS
        meta["order"] = [v for v in ORDER if v in meta.get("variants", {})]
        meta["format"] = "meshy"
        with open(meta_path, "w") as f:
            json.dump(meta, f, indent=1)


if __name__ == "__main__":
    main()
