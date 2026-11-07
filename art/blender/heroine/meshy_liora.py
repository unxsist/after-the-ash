"""Liora from Meshy (2026-11-07): the Meshy model made from her concept sheet (art/inbox/chars/liora/liora.png; Meshy
make liora --polycount 30000 --height 1.70) on her own skeleton, with her own clips (hero_rig.py: idle, look, walk, run,
cast, channel, wake, with the simulated skirt, braids and staff charm), and a new staff (liora_staff.py).

  blender -b --python art/blender/heroine/meshy_liora.py [-- --preview=walk:0.25,cast:0.55 --preview-out=build/liora/p.png]

  1. Meshy's model faces -Y; she faces +Y (X = her right), so it turns half round. Her arms come down from Meshy's A-pose
     to the rest pose of her left arm in hero_dims (both hang; Meshy's own weights bend them).
  2. The skeleton's joints are Meshy's (made symmetric), with a spine of four bones spread between the hips and the neck,
     two mitten fingers and a thumb on each hand (the fingers curl only to a hook: a fist crumples Meshy's mitten).
  3. hero_dims is refitted to the body (hero_rig's clips read it): the left arm's rest is the hanging arm, the right
     arm's `HAND[1]`, `WRIST[1]` and `GRIP` describe a virtual "holding" pose (the staff upright at her side). Her right
     arm also hangs at rest, so every hand rotation of the clips is carried over by HOLD_FIX (hold frame -> rest frame),
     and the staff is built in the holding pose and moved onto the resting hand.
  4. Weights: Meshy's by bone, the trunk spread over the four spine bones by height, the hands split into palm, fingers
     and thumb by distance along the hand, everything below the waist that isn't leg (skirts, the tunic's tails, the sash
     end) on 16 simulated skirt chains (angle and height), the fused braids on short stiff chains, and the cowl's sides
     partly on the upper arms.
  5. Normals are smoothed (Meshy splits them by angle: flat-shaded facets). Textures stay 2k and lossless, padded
     (meshy_tex.py): game/assets/textures/heroine/liora_*.png. The face (meshy_face) is found for the blink.

  6. (polish) The two Meshy triangles that showed through her throat as a dark sliver are dropped (drop_slivers), and
     her hair gets alpha cards over its ribbon strips (meshy_hair_liora.py: "liora_hair").

Outputs: game/assets/models/heroine/heroine.glb (rig, body "liora", hair cards "liora_hair", staff), the textures, and
liora.json (the eye point).
"""
import glob
import json
import math
import os
import sys
import time

import bpy
import numpy as np
from mathutils import Matrix, Vector
from mathutils.bvhtree import BVHTree

sys.dont_write_bytecode = True
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
sys.path.insert(0, os.path.join(HERE, "..", "villagers"))
import meshy_villager as MV  # noqa: E402
import meshy_tex  # noqa: E402
import hero_dims as D  # noqa: E402
import hero_mesh as M  # noqa: E402
import hero_rig as R  # noqa: E402
import sdf_body as S  # noqa: E402

ROOT = os.path.abspath(os.path.join(HERE, "..", "..", ".."))
SRC = os.path.join(ROOT, "build", "meshy", "liora")
OUT = os.path.join(ROOT, "game", "assets", "models", "heroine", "heroine.glb")
TEX = os.path.join(ROOT, "game", "assets", "textures", "heroine")
DBG = os.path.join(ROOT, "build", "liora")

# Meshy bones -> hers (the trunk is spread by height, see trunk_weights)
MAP = {"neck": "Neck", "Head": "Head", "head_end": "Head", "headfront": "Head"}
for _S in ("Left", "Right"):
    MAP.update({_S + "Shoulder": _S + "Shoulder", _S + "Arm": _S + "UpperArm", _S + "ForeArm": _S + "LowerArm",
                _S + "Hand": _S + "Hand", _S + "UpLeg": _S + "UpperLeg", _S + "Leg": _S + "LowerLeg",
                _S + "Foot": _S + "Foot", _S + "ToeBase": _S + "Toes"})
TRUNK = ("Hips", "Spine02", "Spine01", "Spine")
SPINE = ("Hips", "Spine", "Chest", "UpperChest")
SIDES = ((1, "Right"), (-1, "Left"))
SKIRT_CHAINS = 16
BRAID_BONES = 3
# The mitten's rest curl (a relaxed hand) and the right hand's hook round the staff (degrees, knuckle and middle).
RELAX = (10.0, 14.0)
HOOK = (58.0, 44.0)
THUMB_HOOK = 26.0
STAFF_R = 0.0175
# Her legs are ~4 cm shorter than hero_dims' (the gaits' strides stay: the game moves her at their speeds): lower hips
HIP_DROP = {"walk": 0.055, "run": 0.045}


def log(*a):
    print(*a, flush=True)


def args():
    a = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
    out = {}
    for x in a:
        k, _, v = x[2:].partition("=")
        out[k] = v
    return out


# --------------------------------------------------------------------------------------------- load and rest pose

def head_w(arm, b):
    return arm.matrix_world @ arm.pose.bones[b].head


def lower_arms(arm):
    """Both arms down to the rest of her left arm in hero_dims (hanging, a little away from the body, the elbow soft)."""
    for s, P in SIDES:
        up = Vector(D.norm((s * 0.20, 0.035, -0.979)))
        fore = Vector(D.norm((s * 0.13, 0.22, -0.966)))
        cur = (head_w(arm, P + "ForeArm") - head_w(arm, P + "Arm")).normalized()
        MV.turn_bone(arm, P + "Arm", cur.rotation_difference(up))
        cur = (head_w(arm, P + "Hand") - head_w(arm, P + "ForeArm")).normalized()
        MV.turn_bone(arm, P + "ForeArm", cur.rotation_difference(fore))


def weld_normals(N, canon, max_angle=50.0):
    """The copies of a vertex split at a UV seam got slightly different smoothed normals (Meshy's own normals, which pick
    the faces each copy smooths over, differ there): a crease that a point light (her ember, at night) drew down her
    cheek. Copies within max_angle of their average take the average."""
    acc = np.zeros_like(N)
    np.add.at(acc, canon, N)
    avg = acc[canon]
    avg /= np.maximum(np.linalg.norm(avg, axis=1, keepdims=True), 1e-9)
    same = np.einsum("ij,ij->i", N, avg) > math.cos(math.radians(max_angle))
    return np.where(same[:, None], avg, N)


def ss(e0, e1, x):
    t = np.clip((np.asarray(x, float) - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


# --------------------------------------------------------------------------------------------- fitting

class Fit:
    """Everything measured on the posed Meshy body."""


def along_spine(J, z):
    """A point on Meshy's spine polyline (Hips .. neck) at height z."""
    pts = np.array([J[b] for b in ("Hips", "Spine02", "Spine01", "Spine", "neck")])
    return np.array([np.interp(z, pts[:, 2], pts[:, k]) for k in range(3)])


def hand_frame(X, Wm, names, J, side, P):
    """The hand's frame at rest: f (wrist -> fingertips), n (out of the palm), t (toward the thumb), its length, the
    palm's half thickness, and its vertices."""
    wr = J[P + "Hand"]
    sel = Wm[:, names.index(P + "Hand")] > 0.5
    H = X[sel] - wr
    c = H.mean(0)
    _, _, vt = np.linalg.svd(H - c, full_matrices=False)
    f = vt[0] * np.sign(np.dot(vt[0], c))
    n = vt[2]
    n = n - f * np.dot(n, f)
    n /= np.linalg.norm(n)
    if np.dot(n, (-side, 0.0, 0.0)) < 0:  # the palm faces the thigh
        n = -n
    t = np.cross(n, f) if side < 0 else np.cross(f, n)
    L = float((H @ f).max())
    half = float(np.percentile(np.abs((H - c) @ n), 90))
    return dict(f=f, n=n, t=t, L=L, half=half, sel=np.nonzero(sel)[0], wrist=wr)


def frame_m(h):
    return np.stack([h["f"], h["n"], h["t"]], 1)


def fit(J, X, Wm, names):
    F = Fit()
    hips, neck, head = J["Hips"], J["neck"], J["Head"]
    clav = J["LeftShoulder"]
    F.axis_y = float(hips[1])
    F.eye_guess_z = 1.585
    D.HIPS = hips.copy()
    zs = np.linspace(hips[2], clav[2] - 0.09, 4)
    D.SPINE = along_spine(J, zs[1])
    D.CHEST = along_spine(J, zs[2])
    D.UPPER_CHEST = along_spine(J, zs[3])
    D.NECK_BASE = neck.copy()
    D.HEAD_PIVOT = head.copy()
    D.CLAVICLE = {s: J[P + "Shoulder"].copy() for s, P in SIDES}
    D.SHOULDER = {s: J[P + "Arm"].copy() for s, P in SIDES}
    D.UPPER_ARM_LEN = float(np.linalg.norm(J["LeftForeArm"] - J["LeftArm"]))
    D.FOREARM_LEN = float(np.linalg.norm(J["LeftHand"] - J["LeftForeArm"]))
    D.ELBOW = {s: J[P + "ForeArm"].copy() for s, P in SIDES}
    D.WRIST = {s: J[P + "Hand"].copy() for s, P in SIDES}
    D.HIP_JOINT = {s: J[P + "UpLeg"].copy() for s, P in SIDES}
    D.KNEE = {s: J[P + "Leg"].copy() for s, P in SIDES}
    D.ANKLE = {s: J[P + "Foot"].copy() for s, P in SIDES}
    D.BALL = {s: J[P + "ToeBase"].copy() for s, P in SIDES}
    D.TOE_TIP = {}
    for s, P in SIDES:
        foot = (Wm[:, names.index(P + "ToeBase")] + Wm[:, names.index(P + "Foot")] > 0.5) & (X[:, 0] * s > 0)
        tip = X[foot][np.argmax(X[foot, 1])]
        D.TOE_TIP[s] = np.array([D.BALL[s][0], tip[1], D.BALL[s][2]])
    # the hands at rest
    F.hand = {s: hand_frame(X, Wm, names, J, s, P) for s, P in SIDES}
    D.HAND = {s: {k: F.hand[s][k] for k in ("f", "n", "t")} for s in (1, -1)}
    # the right arm's virtual holding pose (hero_dims' staff arm, with her lengths)
    s = 1
    up = D.norm((0.24, -0.06, -0.969))
    fore = D.norm((0.42, 0.80, -0.30))
    F.elbow_hold = D.SHOULDER[1] + up * D.UPPER_ARM_LEN
    F.wrist_hold = F.elbow_hold + fore * D.FOREARM_LEN
    rf = D.norm((0.45, 0.89, 0.0))
    rn = D.norm((-0.89, 0.45, 0.0))
    rn = D.norm(rn - rf * np.dot(rn, rf))
    hold = dict(f=rf, n=rn, t=np.cross(rf, rn))
    F.hold = hold
    h = F.hand[1]
    F.knuckle = 0.46 * h["L"]
    D.WRIST[1] = F.wrist_hold.copy()
    D.HAND[1] = dict(hold)
    D.STAFF_R = STAFF_R
    D.GRIP = F.wrist_hold + rf * (F.knuckle - 0.016) + rn * (h["half"] + STAFF_R * 0.85)
    D.STAFF_BOTTOM = np.array([D.GRIP[0] + 0.012, D.GRIP[1] - 0.004, 0.0])
    D.STAFF_AXIS = D.norm(D.GRIP - D.STAFF_BOTTOM)
    D.STAFF_LEN = 1.92
    D.STAFF_TOP = D.STAFF_BOTTOM + D.STAFF_AXIS * D.STAFF_LEN
    # hold -> rest: hand rotations of the clips (relative to the holding frame) onto the resting hand, and the staff
    F.hold_fix = frame_m(hold) @ frame_m(h).T

    def to_rest(p):
        p = np.asarray(p, float)
        return (p - F.wrist_hold) @ (frame_m(h) @ frame_m(hold).T).T + h["wrist"]
    F.to_rest = to_rest
    S.AXIS_Y = F.axis_y
    return F


# --------------------------------------------------------------------------------------------- the skeleton

def finger_layout(X, h, side):
    """The mitten's joints: the knuckle line, the middle of the fingers, the tip; the thumb's base, middle and tip;
    and the thumb's vertices (on the thumb side of the palm, short of the knuckles)."""
    f, n, t, L, wr = h["f"], h["n"], h["t"], h["L"], h["wrist"]
    idx = h["sel"]
    rel = X[idx] - wr
    a = rel @ f / L
    u = rel @ t / L
    thumb = (u > 0.18) & (a > 0.08) & (a < 0.62)

    def mid(m):
        return X[idx][m].mean(0) if m.any() else wr + f * L * 0.5
    fing = ~thumb
    k1 = mid(fing & (np.abs(a - 0.46) < 0.04))
    k2 = mid(fing & (np.abs(a - 0.72) < 0.04))
    tip = mid(fing & (a > 0.94))
    th = X[idx][thumb]
    if len(th):
        ta = (th - wr) @ f
        order = np.argsort(ta)
        t0 = th[order[: max(3, len(order) // 6)]].mean(0)
        t1 = th[order[len(order) // 2 - 3: len(order) // 2 + 3]].mean(0)
        t2 = th[order[-max(3, len(order) // 10):]].mean(0)
    else:
        t0, t1, t2 = wr + t * 0.02, wr + t * 0.03 + f * 0.04, wr + t * 0.04 + f * 0.08
    return dict(k1=k1, k2=k2, tip=tip, t0=t0, t1=t1, t2=t2, thumb=idx[thumb], a=a, u=u)


def specs(F, skirt_pts, braid_paths):
    B = [("Root", (0, 0, 0), (0, 0.12, 0), None),
         ("Hips", D.HIPS, D.SPINE, "Root"),
         ("Spine", D.SPINE, D.CHEST, "Hips"),
         ("Chest", D.CHEST, D.UPPER_CHEST, "Spine"),
         ("UpperChest", D.UPPER_CHEST, D.NECK_BASE, "Chest"),
         ("Neck", D.NECK_BASE, D.HEAD_PIVOT, "UpperChest"),
         ("Head", D.HEAD_PIVOT, (0, D.HEAD_PIVOT[1], 1.70), "Neck")]
    for s, P in SIDES:
        h = F.hand[s]
        fl = F.fingers[s]
        B += [(P + "Shoulder", D.CLAVICLE[s], D.SHOULDER[s], "UpperChest"),
              (P + "UpperArm", D.SHOULDER[s], D.ELBOW[s], P + "Shoulder"),
              (P + "LowerArm", D.ELBOW[s], h["wrist"], P + "UpperArm"),
              (P + "Hand", h["wrist"], fl["k1"], P + "LowerArm"),
              (P + "UpperLeg", D.HIP_JOINT[s], D.KNEE[s], "Hips"),
              (P + "LowerLeg", D.KNEE[s], D.ANKLE[s], P + "UpperLeg"),
              (P + "Foot", D.ANKLE[s], D.BALL[s], P + "LowerLeg"),
              (P + "Toes", D.BALL[s], D.TOE_TIP[s], P + "Foot"),
              (P + "Fingers1", fl["k1"], fl["k2"], P + "Hand"),
              (P + "Fingers2", fl["k2"], fl["tip"], P + "Fingers1"),
              (P + "Thumb1", fl["t0"], fl["t1"], P + "Hand"),
              (P + "Thumb2", fl["t1"], fl["t2"], P + "Thumb1")]
    import liora_staff as LS
    A = D.STAFF_AXIS
    tr = F.to_rest
    B += [("Staff", tr(D.GRIP), tr(D.GRIP + A * 0.3), "RightHand")]
    tip = D.STAFF_BOTTOM + A * LS.CRYSTAL_S
    B += [("StaffTip", tr(tip), tr(tip + A * 0.08), "Staff")]
    top = LS.charm_top()
    B += [("StaffCharm", tr(top), tr(top - np.array([0, 0, 0.15])), "Staff")]
    for tag, path in braid_paths.items():
        for j in range(BRAID_BONES):
            B.append((f"Braid{tag}{j + 1}", path[j], path[j + 1], "UpperChest" if j == 0 else f"Braid{tag}{j}"))
    return [(n, np.asarray(h, float), np.asarray(t, float), p) for n, h, t, p in B]


def build_armature(sp):
    arm = bpy.data.armatures.new("rig")
    ob = bpy.data.objects.new("rig", arm)
    bpy.context.scene.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.mode_set(mode="EDIT")
    for name, h, t, p in sp:
        eb = arm.edit_bones.new(name)
        eb.head = h.tolist()
        eb.tail = t.tolist()
        d = D.norm(t - h)
        ref = np.array([0, 1.0, 0]) if abs(d[1]) < 0.8 else np.array([0, 0, 1.0])
        eb.align_roll(ref.tolist())
        eb.use_deform = name not in ("Root", "StaffTip")
    for name, h, t, p in sp:
        if p:
            arm.edit_bones[name].parent = arm.edit_bones[p]
            arm.edit_bones[name].use_connect = False
    bpy.ops.object.mode_set(mode="OBJECT")
    R.SKEL = R.Skeleton(sp)
    for b in arm.bones:
        R.SKEL.rest[b.name] = np.array(b.matrix_local.to_3x3())
    for pb in ob.pose.bones:
        pb.rotation_mode = "QUATERNION"
    return ob


# --------------------------------------------------------------------------------------------- cloth geometry

def outer_point(tree, axis_y, phi_deg, z, inset=0.004):
    """The outermost surface point at an azimuth (0 = front, 90 = her right) and height (a ray from outside in)."""
    phi = math.radians(phi_deg)
    d = Vector((math.sin(phi), math.cos(phi), 0.0))
    o = Vector((0.0, axis_y, z))
    hit = tree.ray_cast(o + d * 0.8, -d, 0.8)
    if hit[0] is None:
        return np.array(o + d * 0.12)
    return np.array(hit[0] - d * inset)


def skirt_layout(X, Wm, names, J, tree, F):
    """The skirt's height span (waist to hem) and its 16 chains on the outer cloth."""
    legs = sum(Wm[:, names.index(b)] for b in ("LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg"))
    feet = sum(Wm[:, names.index(b)] for b in ("LeftFoot", "RightFoot", "LeftToeBase", "RightToeBase"))
    arms = sum(Wm[:, names.index(P + b)] for P in ("Left", "Right") for b in ("Arm", "ForeArm", "Hand"))
    hip_z = float(J["LeftUpLeg"][2])
    # the hem: the lowest cloth well away from both legs (sandal straps and bare shins hug them)
    far = ~leg_core(X, J, 1.45)
    cloth = (legs > 0.2) & (arms < 0.2) & far & (X[:, 2] < hip_z) & (X[:, 2] > 0.15)
    hem = float(np.percentile(X[cloth, 2], 0.3))
    top = float(D.HIPS[2]) - 0.02
    F.hem = hem
    F.skirt_z = (top, top + (hem - top) * 0.36, top + (hem - top) * 0.70, hem)
    log("  skirt: waist %.3f, hem %.3f, chain joints %s" % (top, hem, np.round(F.skirt_z, 3)))
    pts = []
    for k in range(SKIRT_CHAINS):
        phi = 360.0 * k / SKIRT_CHAINS
        p = [outer_point(tree, F.axis_y, phi, z) for z in F.skirt_z]
        p[0] = np.array([p[0][0] * 0.85, F.axis_y + (p[0][1] - F.axis_y) * 0.85, p[0][2]])
        pts.append(p)
    return pts


def leg_core(X, J, scale):
    """Vertices on the legs themselves (bare shins, feet): close to a leg's axis."""
    out = np.zeros(len(X), bool)
    for P in ("Left", "Right"):
        for a, b, r in (("UpLeg", "Leg", 0.075), ("Leg", "Foot", 0.06), ("Foot", "ToeBase", 0.07)):
            A, B = J[P + a], J[P + b]
            q = closest_on_segment(X, A, B)
            out |= np.linalg.norm(X - q, axis=1) < r * scale
    return out


def closest_on_segment(p, a, b):
    ab = b - a
    t = np.clip(((p - a) @ ab) / max(ab @ ab, 1e-12), 0.0, 1.0)
    return a + np.outer(t, ab)


def braid_paths(X, C, F):
    """The two braids' centre lines over her chest (dark hair texels in front of the shoulders), shoulder to tip."""
    lum = C @ np.array([0.3, 0.59, 0.11])
    out = {}
    for tag, s in (("L", -1), ("R", 1)):
        pts = []
        for z in np.arange(1.36, 1.0, -0.015):
            sel = (np.abs(X[:, 2] - z) < 0.008) & (X[:, 0] * s > 0.02) & (X[:, 0] * s < 0.2) & (X[:, 1] > 0.05) & (lum < 0.12)
            if sel.sum() < 4:
                continue
            pts.append(np.median(X[sel], 0))
        pts = np.array(pts)
        # keep a smooth line: drop strays far from their neighbours
        keep = [0]
        for i in range(1, len(pts)):
            if np.linalg.norm(pts[i, :2] - pts[keep[-1], :2]) < 0.04:
                keep.append(i)
        pts = pts[keep]
        seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(pts, axis=0), axis=1))])
        u = np.linspace(0, seg[-1], BRAID_BONES + 1)
        path = np.array([[np.interp(x, seg, pts[:, k]) for k in range(3)] for x in u])
        path[:, 1] -= 0.012  # the chain runs inside the braid
        out[tag] = path
        log("  braid %s: %.2f m, %s .. %s" % (tag, seg[-1], np.round(path[0], 3), np.round(path[-1], 3)))
    return out


# --------------------------------------------------------------------------------------------- weights

def base_weights(W, names, X, bone_names):
    """Meshy's weights on her bones: by name, the trunk spread over Hips/Spine/Chest/UpperChest by height."""
    idx = {b: i for i, b in enumerate(bone_names)}
    V = np.zeros((len(X), len(bone_names)))
    for i, nm in enumerate(names):
        b = MAP.get(nm)
        if b is not None:
            V[:, idx[b]] += W[:, i]
    trunk = sum(W[:, names.index(b)] for b in TRUNK)
    z = X[:, 2]
    mids = np.array([D.HIPS[2] - 0.03, D.SPINE[2] + 0.03, D.CHEST[2] + 0.04, D.UPPER_CHEST[2] + 0.05])
    zc = np.clip(z, mids[0], mids[-1])
    for i, n in enumerate(SPINE):
        w = np.zeros_like(z)
        if i > 0:
            seg = (zc >= mids[i - 1]) & (zc <= mids[i])
            w = np.where(seg, (zc - mids[i - 1]) / (mids[i] - mids[i - 1]), w)
        if i < 3:
            seg = (zc >= mids[i]) & (zc <= mids[i + 1])
            w = np.where(seg, 1 - (zc - mids[i]) / (mids[i + 1] - mids[i]), w)
        V[:, idx[n]] += trunk * w
    return V


def finger_weights(V, X, F, idx):
    """The mitten: the palm stays on the hand, the four fingers go to Fingers1/2 by distance along the hand (never
    smoothed over Meshy's long thin triangles), the thumb to Thumb1/2."""
    for s, P in SIDES:
        h, fl = F.hand[s], F.fingers[s]
        hb = idx[P + "Hand"]
        hw = V[:, hb].copy()
        sel = np.nonzero(hw > 1e-3)[0]
        rel = X[sel] - h["wrist"]
        a = rel @ h["f"] / h["L"]
        u = rel @ h["t"] / h["L"]
        thumb = (u > 0.18) & (a > 0.08) & (a < 0.62)
        k1 = ss(0.40, 0.52, a)
        k2 = ss(0.66, 0.78, a)
        tk = np.clip((u - 0.18) / 0.08, 0, 1) * np.clip((a - 0.08) / 0.1, 0, 1)
        tk = tk * tk * (3 - 2 * tk)
        tk2 = ss(0.40, 0.52, a)
        for j, i in enumerate(sel):
            w = hw[i]
            if thumb[j]:
                m = w * tk[j]
                V[i, hb] -= m
                V[i, idx[P + "Thumb2"]] += m * tk2[j]
                V[i, idx[P + "Thumb1"]] += m * (1 - tk2[j])
            else:
                m = w * k1[j]
                V[i, hb] -= m
                V[i, idx[P + "Fingers2"]] += m * k2[j]
                V[i, idx[P + "Fingers1"]] += m * (1 - k2[j])
    return V


def skirt_weights(V, X, Wm, names, J, F, idx):
    """Everything below the hips that isn't arm or bare leg (the skirts, the tunic's tails, the sash's end) is one tube
    round both legs: each vertex blends both thighs by its side (half and half at the middle), the pelvis near the waist,
    and the shins toward the hem, so it follows the feet (meshy_villager.cloth_weights). (Simulated chains, as on the old
    robe, tore the layered Meshy skirts apart in the run: the inner layer came through the outer.)"""
    legs = sum(Wm[:, names.index(b)] for b in ("LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg", "Hips"))
    arms = sum(Wm[:, names.index(P + b)] for P in ("Left", "Right") for b in ("Arm", "ForeArm", "Hand"))
    z = X[:, 2]
    hip_z = float(D.HIP_JOINT[1][2])
    knee_z = float(D.KNEE[1][2])
    hx = abs(float(D.HIP_JOINT[1][0]))
    core = leg_core(X, J, 1.0) & (z < F.hem + 0.015)
    sel = (z < hip_z) & (z > F.hem - 0.01) & (arms < 0.15) & (legs > 0.25) & ~core
    ii = np.nonzero(sel)[0]
    span = max(hip_z - F.hem, 0.05)
    p = X[ii]
    depth = np.clip((hip_z - p[:, 2]) / span, 0.0, 1.0)
    side = np.clip(0.5 + p[:, 0] / (3.4 * hx), 0.0, 1.0)
    side = side * side * (3 - 2 * side)
    pel = 0.55 * (1 - depth) ** 1.5
    shin = np.where(p[:, 2] > knee_z, 0.0, 0.75 * np.clip((knee_z - p[:, 2]) / max(knee_z - F.hem, 0.05), 0, 1) ** 1.2)
    legw = 1.0 - pel
    # (blend in over the top 4 cm under the hip joints: the cloth above keeps Meshy's hips)
    keep = ss(hip_z, hip_z - 0.04, p[:, 2])
    new = np.zeros((len(ii), V.shape[1]))
    new[:, idx["Hips"]] = pel
    new[:, idx["RightUpperLeg"]] = legw * side * (1 - shin)
    new[:, idx["LeftUpperLeg"]] = legw * (1 - side) * (1 - shin)
    new[:, idx["RightLowerLeg"]] = legw * side * shin
    new[:, idx["LeftLowerLeg"]] = legw * (1 - side) * shin
    V[ii] = V[ii] * (1 - keep[:, None]) + new * keep[:, None]
    log("  skirt: %d vertices from %.2f m down to the hem at %.2f m" % (len(ii), hip_z, F.hem))
    return V, sel


def braid_weights(V, X, F, idx, skirt):
    """The braids lie on her chest, fused with the cowl: vertices near each centre line follow its chain (fully within
    2 cm, none past 4 cm), fading back to the body near the shoulder."""
    for tag, path in F.braids.items():
        seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
        best_d = np.full(len(X), 9.0)
        best_s = np.zeros(len(X))
        for j in range(len(path) - 1):
            a, b = path[j], path[j + 1]
            ab = b - a
            tt = np.clip(((X - a) @ ab) / (ab @ ab), 0, 1)
            # the braid is a tube round the line, in front of the body (the line is pushed 1.2 cm in)
            d = np.linalg.norm(X - (a + np.outer(tt, ab)), axis=1)
            better = d < best_d
            best_d[better] = d[better]
            best_s[better] = (seg[j] + tt[better] * np.linalg.norm(ab)) / seg[-1]
        w = ss(0.042, 0.024, best_d) * ss(-0.02, 0.12, best_s) * ~skirt
        w *= X[:, 1] > path[:, 1].min() - 0.02
        sel = np.nonzero(w > 1e-3)[0]
        mids = (np.arange(BRAID_BONES) + 0.5) / BRAID_BONES
        for i in sel:
            s_ = best_s[i]
            row = np.zeros(V.shape[1])
            # along the chain: tent weights round each bone's middle
            wb = np.clip(1.0 - np.abs(s_ - mids) * BRAID_BONES, 0, 1)
            if s_ <= mids[0]:
                wb[0] = 1.0
            if s_ >= mids[-1]:
                wb[-1] = 1.0
            wb /= wb.sum()
            for j in range(BRAID_BONES):
                row[idx[f"Braid{tag}{j + 1}"]] = wb[j]
            V[i] = V[i] * (1 - w[i]) + row * w[i]
        log("  braid %s: %d vertices" % (tag, len(sel)))
    return V


def cowl_weights(V, X, idx):
    """The cowl's sides hang over the upper arms: part of their weight rides on the arm, so a raised arm lifts the
    cloth instead of passing through it."""
    n = 0
    for s, P in SIDES:
        a, b = D.SHOULDER[s], D.ELBOW[s]
        q = closest_on_segment(X, a, b)
        dist = np.linalg.norm(X - q, axis=1)
        out = (X[:, 0] * s) > abs(a[0]) - 0.02
        w = ss(0.12, 0.07, dist) * out * ss(D.ELBOW[s][2] - 0.02, D.ELBOW[s][2] + 0.06, X[:, 2]) * 0.35
        body = [idx[b] for b in ("UpperChest", "Chest", "Spine", P + "Shoulder")]
        sel = np.nonzero(w > 1e-3)[0]
        for i in sel:
            bw = V[i, body].sum()
            if bw < 0.2:
                continue
            m = bw * w[i]
            V[i, body] *= 1 - w[i]
            V[i, idx[P + "UpperArm"]] += m
            n += 1
    log("  cowl: %d vertices lean on the upper arms" % n)
    return V


def top4(V):
    order = np.argsort(-V, axis=1)[:, :4]
    w = np.take_along_axis(V, order, 1)
    w[w < 0.01] = 0.0
    w /= np.maximum(w.sum(1, keepdims=True), 1e-9)
    return order, w


# --------------------------------------------------------------------------------------------- clips

def install_rig_hooks(F):
    """hero_rig's clips on this body: her right hand's rotations come relative to the holding frame (HOLD_FIX turns them
    onto the resting hand), the chains are hers, the braids keep in front of her chest."""
    arm_ik0 = R.arm_ik

    def arm_ik(pose, side, wrist, hand_world, pole):
        if side > 0:
            hand_world = hand_world @ F.hold_fix
        arm_ik0(pose, side, wrist, hand_world, pole)
    R.arm_ik = arm_ik

    def chains():
        out = []
        for tag in "LR":
            out.append(R.Chain([f"Braid{tag}{j}" for j in range(1, BRAID_BONES + 1)], "UpperChest", 110.0, 14.0,
                               drag=0.04, collide="braid"))
        out.append(R.Chain(["StaffCharm"], "Staff", 18.0, 2.2, drag=0.1))
        return out
    R.chains = chains
    R._skirt_ring = lambda *a, **k: None  # (no skirt chains)
    R.HIP_DROP.update(HIP_DROP)
    collide0 = R._collide

    def collide(kind, x, pose):
        if kind != "braid":
            return collide0(kind, x, pose)
        # never behind its rest place in the chest's frame (it lies on the cloth), at most 3 cm in front of it
        Dw = pose.world["UpperChest"]
        o = pose.pos["UpperChest"]
        o0 = R.SKEL.head["UpperChest"]
        local = (x - o) @ Dw + o0
        rest = collide.rest
        n = min(len(local), len(rest))
        dy = local[:n, 1] - rest[:n, 1]
        local[:n, 1] = rest[:n, 1] + np.clip(dy, -0.002, 0.03)
        return (local - o0) @ Dw.T + o
    collide.rest = None
    R._collide = collide
    return collide


def with_hands(fn):
    """A clip with her mittens: the left relaxed, the right hooked round the staff."""
    def posed(t):
        p = fn(t)
        for s, P in SIDES:
            axis = D.norm(np.cross(F_GLOBAL.hand[s]["f"], F_GLOBAL.hand[s]["n"]))
            a1, a2 = (HOOK if s > 0 else RELAX)
            # (the clips' own finger moves are about -t for the left: curl = + about f x n)
            p.d[P + "Fingers1"] = D.rot(axis, a1) @ p.d.get(P + "Fingers1", np.eye(3))
            p.d[P + "Fingers2"] = D.rot(axis, a2) @ p.d.get(P + "Fingers2", np.eye(3))
            if s > 0:
                p.d[P + "Thumb1"] = D.rot(axis, THUMB_HOOK) @ p.d.get(P + "Thumb1", np.eye(3))
        R.fk(p)
        return p
    return posed


F_GLOBAL = None


def animate(rig, collide, braid_rest):
    import bpy as _b
    sc = _b.context.scene
    sc.render.fps = R.FPS
    rig.animation_data_create()
    sp = {
        "idle": (lambda t: R.pose_idle(t), 3, R.gusts(R.CLIPS["idle"], 2)),
        "look": (lambda t: R.pose_idle(t, look=True), 3, R.gusts(R.CLIPS["look"], 3)),
        "walk": (R.pose_walk, 5, np.array([0.0, -1.0, 0.0]) * 1.3),
        "run": (R.pose_run, 7, np.array([0.0, -1.0, 0.05]) * 2.6),
        "cast": (R.pose_cast, 1, None),
        "channel": (R.pose_channel, 4, np.array([0.0, -0.3, 0.2])),
        "wake": (R.pose_wake, 1, None),
    }
    out = {}
    for name, (fn, loops, wind) in sp.items():
        if ONLY and name not in ONLY:
            continue
        t0 = time.time()
        poses = simulate(with_hands(fn), R.CLIPS[name], loops, wind, collide, braid_rest)
        R.write_action(rig, name, poses)
        out[name] = poses
        log("  anim %s: %d frames (%.1f s)" % (name, len(poses), time.time() - t0))
    first = next(iter(out))
    rig.animation_data.action = _b.data.actions[first]
    rig.animation_data.action_slot = _b.data.actions[first].slots[0]
    return out


def simulate(fn, duration, loops, wind, collide, braid_rest):
    return R.simulate(fn, duration, loops, wind_dir=wind)


ONLY = None


# --------------------------------------------------------------------------------------------- objects and export

def body_object(X, N, UV, T, bones, wts, ao, bone_names, rig, UV2=None):
    me = bpy.data.meshes.new("liora")
    me.from_pydata([tuple(v) for v in X], [], [tuple(int(i) for i in t) for t in T])
    me.validate(clean_customdata=False)
    mat = bpy.data.materials.get("liora") or bpy.data.materials.new("liora")
    me.materials.append(mat)
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    lv = np.array([lp.vertex_index for lp in me.loops])
    uv = me.uv_layers.new(name="UVMap")
    uv.data.foreach_set("uv", UV[lv].reshape(-1))
    uv2 = me.uv_layers.new(name="UV2")
    uv2.data.foreach_set("uv", (np.zeros((len(X), 2)) if UV2 is None else UV2)[lv].reshape(-1))
    col = np.zeros((len(X), 4))
    col[:, 1] = ao
    col[:, 3] = 1.0
    ca = me.color_attributes.new("Col", "FLOAT_COLOR", "CORNER")
    ca.data.foreach_set("color", col[lv].ravel())
    me.color_attributes.active_color = ca
    me.normals_split_custom_set_from_vertices([tuple(n) for n in N])
    me.update()
    ob = bpy.data.objects.new("liora", me)
    bpy.context.scene.collection.objects.link(ob)
    groups = [ob.vertex_groups.new(name=b) for b in bone_names]
    for i in range(len(X)):
        for k in range(4):
            if wts[i, k] > 0:
                groups[bones[i, k]].add([i], float(wts[i, k]), "REPLACE")
    ob.parent = rig
    mod = ob.modifiers.new("rig", "ARMATURE")
    mod.object = rig
    return ob


def staff_object(F, rig):
    import liora_staff as LS
    parts = LS.staff_parts()
    for p in parts:
        p.verts = F.to_rest(p.verts)
    R.weight_parts(parts)
    objs = [M.to_object(p) for p in parts]
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    st = bpy.context.view_layer.objects.active
    st.name = "liora_staff"
    st.data.name = "liora_staff"
    st.parent = rig
    mod = st.modifiers.new("rig", "ARMATURE")
    mod.object = rig
    log("  staff: %d triangles" % sum(len(p.vertices) - 2 for p in st.data.polygons))
    return st


def export(rig, objs):
    os.makedirs(os.path.dirname(OUT), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = rig
    rig.animation_data.action = bpy.data.actions["idle"]
    rig.animation_data.action_slot = bpy.data.actions["idle"].slots[0]
    bpy.context.scene.frame_set(1)
    bpy.ops.export_scene.gltf(
        filepath=OUT, export_format="GLB", use_selection=True, export_yup=True, export_apply=False,
        export_skins=True, export_animations=True, export_animation_mode="ACTIONS", export_def_bones=False,
        export_texcoords=True, export_normals=True, export_tangents=True, export_vertex_color="ACTIVE",
        export_all_vertex_colors=False, export_force_sampling=True, export_frame_range=False,
        export_optimize_animation_size=False, export_materials="EXPORT", export_image_format="NONE",
        export_reset_pose_bones=True, export_rest_position_armature=True, export_extras=False,
        export_anim_slide_to_zero=True)
    log("exported %s" % os.path.relpath(OUT, ROOT))


# --------------------------------------------------------------------------------------------- textures

def textures(mesh, UV, T, X, V, idx):
    """Her maps at full size, padded: liora_albedo.png, liora_normal.png (lossless), liora_mask.png (R skin, G Meshy's
    roughness, B Meshy's metalness, A hair)."""
    from PIL import Image
    mat = mesh.data.materials[0]
    nt = mat.node_tree
    bsdf = next(n for n in nt.nodes if n.type == "BSDF_PRINCIPLED")
    base = MV.image_px(bsdf.inputs["Base Color"].links[0].from_node.image)[..., :3]
    nrm_node = bsdf.inputs["Normal"].links[0].from_node
    nrm = MV.image_px(nrm_node.inputs["Color"].links[0].from_node.image)[..., :3]
    rough_img = None
    for n in nt.nodes:
        if n.type == "TEX_IMAGE" and n.image is not None and any(l.to_node.type == "SEPARATE_COLOR" for l in n.outputs[0].links):
            rough_img = n.image
    mr = MV.image_px(rough_img)[..., :3] if rough_img is not None else np.zeros_like(base) + (0, 0.8, 0)
    h, w = base.shape[:2]
    mask = meshy_tex.used_mask(UV, T, w, h)
    # skin: like the villagers', the hands' colour (texels the hands are painted on)
    hand_v = (V[:, idx["LeftHand"]] + V[:, idx["RightHand"]] + V[:, idx["LeftFingers1"]] + V[:, idx["RightFingers1"]]) > 0.5
    head_v = V[:, idx["Head"]] > 0.6
    lab = np.zeros((h, w), np.int8)
    braid_v = sum(V[:, idx[b]] for b in idx if b.startswith("Braid")) > 0.4
    neck_v = (X[:, 2] > 1.38) & (X[:, 2] < 1.52) & (X[:, 1] > -0.02) & (np.abs(X[:, 0]) < 0.065) & ~braid_v
    vlab = np.where(hand_v, 5, np.where(neck_v, 4, np.where(head_v, 3, np.where(braid_v, 6, 1)))).astype(np.int8)
    lab = raster_labels(UV, T, vlab, w, h)
    nrm = untilt(nrm, UV, T, w, h)
    base = meshy_tex.fill(base, mask)
    nrm = meshy_tex.fill(nrm, mask)
    mr = meshy_tex.fill(mr, mask)
    lab = meshy_tex.fill(lab, lab > 0)
    skin_w, skin_col = MV.skin_weight(base, lab)
    from scipy import ndimage
    h_, s_, v_ = MV.hsv(base)
    # hair: dark texels on the head, and the braids' very dark brown down her front (not the leather or the wool)
    # (on the head everything that isn't skin, the white flower or the green leaves: Meshy painted copper streaks into the
    # hair, and they caught the cloth's sheen)
    leafy = (h_ > 0.13) & (h_ < 0.45) & (s_ > 0.2)
    beads = (s_ > 0.5) & (v_ > 0.35)
    hair = (skin_w < 0.3) & ((((lab == 3) | (lab == 6)) & ~leafy & ~(beads & (lab == 6)) & ((v_ < 0.62) | (s_ > 0.25)))
                             | ((lab == 1) & (v_ < 0.16)))
    base = clean_throat(base, UV, T, X, skin_w)
    skin_w = ndimage.uniform_filter(skin_w.astype(np.float32), 3)
    hair_w = ndimage.uniform_filter(hair.astype(np.float32), 3)
    log("  skin %s, %.0f%% skin texels, %.0f%% hair" % (np.round(skin_col, 2), 100 * (skin_w > 0.5)[mask].mean(),
                                                        100 * (hair_w > 0.5)[mask].mean()))
    os.makedirs(TEX, exist_ok=True)

    def save(arr, name):
        a = np.clip(np.round(arr[::-1] * 255.0), 0, 255).astype(np.uint8)
        Image.fromarray(a, "RGBA" if a.shape[2] == 4 else "RGB").save(os.path.join(TEX, name), optimize=True)
    save(base, "liora_albedo.png")
    save(nrm, "liora_normal.png")
    # metal only on the gold thread and the bead caps: Meshy's metalness also lies on her hair and leather, where it read
    # as copper; keep it where the texel is bright, saturated gold
    h_, s_, v_ = MV.hsv(base)
    gold = np.clip((s_ - 0.35) / 0.2, 0, 1) * np.clip((v_ - 0.4) / 0.2, 0, 1) * np.exp(-((((h_ - 0.11) + 0.5) % 1.0 - 0.5) / 0.05) ** 2)
    metal = np.clip(mr[..., 2], 0, 1) * gold * (1 - hair_w) * (1 - skin_w)
    log("  metal: %.1f%% of the texels" % (100 * (metal > 0.3)[mask].mean()))
    save(np.stack([skin_w, mr[..., 1], metal, hair_w], -1), "liora_mask.png")
    return base, skin_w, hair_w


def clean_throat(base, UV, T, X, skin_w):
    """Meshy painted a small dark mark on her throat (under the two hair triangles that also showed there, see
    drop_slivers). Only inside the throat's own skin triangles (their exact texels: a median over a box of texels used
    to smear the lips' line and the nostrils, which lie next to them on the texture), texels much darker than the
    throat's skin round them take that skin's colour."""
    from scipy import ndimage
    h, w = base.shape[:2]
    cent = X[T].mean(1)
    throat = (cent[:, 2] > 1.385) & (cent[:, 2] < 1.47) & (np.abs(cent[:, 0]) < 0.06) & (cent[:, 1] > -0.04)  # (the lips start at 1.49)
    throat &= tri_means(UV, T, skin_w) > 0.5
    m = np.zeros((h, w), bool)
    pts = UV * np.array([w, h])
    for t in np.nonzero(throat)[0]:
        a, b, c = pts[T[t]]
        x0, y0 = np.floor(np.minimum(np.minimum(a, b), c)).astype(int)
        x1, y1 = np.ceil(np.maximum(np.maximum(a, b), c)).astype(int)
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, w - 1), min(y1, h - 1)
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        d = (b[1] - c[1]) * (a[0] - c[0]) + (c[0] - b[0]) * (a[1] - c[1])
        if abs(d) < 1e-9:
            continue
        w1 = ((b[1] - c[1]) * (gx - c[0]) + (c[0] - b[0]) * (gy - c[1])) / d
        w2 = ((c[1] - a[1]) * (gx - c[0]) + (a[0] - c[0]) * (gy - c[1])) / d
        m[y0:y1 + 1, x0:x1 + 1] |= (w1 >= -0.02) & (w2 >= -0.02) & (1 - w1 - w2 >= -0.02)
    lum = base @ np.array([0.3, 0.59, 0.11])
    # the skin round each texel: a blur over the throat's texels only, leaving out the dark ones (the mark itself)
    ok = m & (lum > np.percentile(lum[m], 25) * 0.8)
    den = ndimage.gaussian_filter(ok.astype(float), 9)
    skin = np.stack([ndimage.gaussian_filter(np.where(ok, base[..., k], 0.0), 9) for k in range(3)], -1)
    skin = np.where(den[..., None] > 1e-3, skin / np.maximum(den[..., None], 1e-6), base)
    dark = m & (lum < 0.85 * (skin @ np.array([0.3, 0.59, 0.11])))
    dark = ndimage.binary_dilation(dark, iterations=2) & m
    log("  throat: %d triangles, %d dark texels cleaned" % (int(throat.sum()), int(dark.sum())))
    return np.where(dark[..., None], skin, base)


def untilt(nrm, UV, T, w, h):
    """Meshy's normal map leans a little differently on each of its hundreds of small UV islands (a constant tilt per
    island); on smooth normals that draws every island's edge, which runs along triangle edges: facets on her face. Each
    island's mean tilt is taken out (the fine detail, the weave and the folds, stays)."""
    from scipy import ndimage
    tight = meshy_tex.used_mask(UV, T, w, h, grow=0)
    lab, n = ndimage.label(tight)
    m = nrm * 2.0 - 1.0
    idx = np.arange(1, n + 1)
    mx = np.asarray(ndimage.mean(m[..., 0], lab, idx))
    my = np.asarray(ndimage.mean(m[..., 1], lab, idx))
    tilt = np.zeros((n + 1, 2))
    tilt[1:, 0], tilt[1:, 1] = mx, my
    xy = m[..., :2] - tilt[lab]
    xy *= (lab > 0)[..., None]
    z = np.sqrt(np.clip(1.0 - (xy ** 2).sum(-1), 0.0, 1.0))
    log("  normal map: %d islands, mean tilt %.3f (max %.3f) taken out" % (n, float(np.hypot(mx, my).mean()), float(np.hypot(mx, my).max())))
    out = np.concatenate([xy, z[..., None]], -1) * 0.5 + 0.5
    return np.where(tight[..., None], out, nrm)


def raster_labels(UV, T, vlab, w, h):
    lab = np.zeros((h, w), np.int8)
    pts = UV * np.array([w, h])
    for t in T:
        votes = np.bincount(vlab[t], minlength=8)
        label = int(np.argmax(votes))
        a, b, c = pts[t[0]], pts[t[1]], pts[t[2]]
        x0, y0 = np.floor(np.minimum(np.minimum(a, b), c)).astype(int)
        x1, y1 = np.ceil(np.maximum(np.maximum(a, b), c)).astype(int)
        x0, y0, x1, y1 = max(x0, 0), max(y0, 0), min(x1, w - 1), min(y1, h - 1)
        if x1 < x0 or y1 < y0:
            continue
        lab[y0:y1 + 1, x0:x1 + 1] = np.maximum(lab[y0:y1 + 1, x0:x1 + 1], label)
    return lab


# --------------------------------------------------------------------------------------------- the neck's sliver

def tri_means(UV, T, tex, n=6):
    """A texture's mean over each triangle (a few barycentric samples)."""
    h, w = tex.shape[:2]
    bs = np.array([((i + 0.33) / n, (j + 0.33) / n) for i in range(n) for j in range(n - i)])
    A, B, C = UV[T[:, 0]], UV[T[:, 1]], UV[T[:, 2]]
    pts = A[:, None] + (B - A)[:, None] * bs[None, :, :1] + (C - A)[:, None] * bs[None, :, 1:]
    ix = np.clip((pts[..., 0] * w).astype(int), 0, w - 1)
    iy = np.clip((pts[..., 1] * h).astype(int), 0, h - 1)
    return tex[iy, ix].mean(1)


def raster_ids(X, T, R, centre, size, res, sel):
    """The nearest triangle per pixel, seen along -R[1] (R's rows: screen right, toward the camera, up)."""
    P = (X - centre) @ R.T
    k = res / size
    px, py, dep = P[:, 0] * k + res / 2, -P[:, 2] * k + res / 2, P[:, 1]
    ids = np.full((res, res), -1, np.int64)
    depth = np.full((res, res), -9.0)
    for t in sel:
        xs, ys, ds = px[T[t]], py[T[t]], dep[T[t]]
        x0, x1 = int(max(np.floor(xs.min()), 0)), int(min(np.ceil(xs.max()), res - 1))
        y0, y1 = int(max(np.floor(ys.min()), 0)), int(min(np.ceil(ys.max()), res - 1))
        if x1 < x0 or y1 < y0:
            continue
        d = (ys[1] - ys[2]) * (xs[0] - xs[2]) + (xs[2] - xs[1]) * (ys[0] - ys[2])
        if abs(d) < 1e-12:
            continue
        gx, gy = np.meshgrid(np.arange(x0, x1 + 1) + 0.5, np.arange(y0, y1 + 1) + 0.5)
        w1 = ((ys[1] - ys[2]) * (gx - xs[2]) + (xs[2] - xs[1]) * (gy - ys[2])) / d
        w2 = ((ys[2] - ys[0]) * (gx - xs[2]) + (xs[0] - xs[2]) * (gy - ys[2])) / d
        ins = (w1 >= -1e-4) & (w2 >= -1e-4) & (1 - w1 - w2 >= -1e-4)
        z = w1 * ds[0] + w2 * ds[1] + (1 - w1 - w2) * ds[2]
        sub = depth[y0:y1 + 1, x0:x1 + 1]
        win = ins & (z > sub)
        sub[win] = z[win]
        ids[y0:y1 + 1, x0:x1 + 1][win] = t
    return ids


def drop_slivers(X, T, skin_t, lum_t):
    """Meshy left a sheet of dark hair triangles inside her neck; two long ones lie right on the skin of her throat and
    show through it as a dark sliver under the chin. Seen from in front, round her (yaw -60..60) and from below and
    above, any dark triangle the throat's skin closes round (a hole in the skin at neck height) is dropped."""
    from scipy import ndimage
    cent = X[T].mean(1)
    sel = np.nonzero((cent[:, 2] > 1.33) & (cent[:, 2] < 1.56) & (np.abs(cent[:, 0]) < 0.11))[0]
    dropped = set()
    for _ in range(3):
        new = set()
        live = np.array([t for t in sel if t not in dropped])
        for yaw in range(-60, 61, 15):
            for pitch in (-25, -5, 15):
                y, p = math.radians(yaw), math.radians(pitch)
                fwd = np.array([math.sin(y) * math.cos(p), math.cos(y) * math.cos(p), math.sin(p)])
                right = np.array([math.cos(y), -math.sin(y), 0.0])
                R = np.stack([-right, fwd, np.cross(right, fwd)])
                ids = raster_ids(X, T, R, np.array([0.0, 0.0, 1.45]), 0.16, 480, live)
                vis = ids >= 0
                t = np.maximum(ids, 0)
                skin = vis & (skin_t[t] > 0.6)
                hole = ndimage.binary_fill_holes(skin) & vis & ~skin & (lum_t[t] < 0.35) & (skin_t[t] < 0.3)
                # the throat only: in front of the neck's axis, between the collar and the chin
                hole &= (cent[t, 2] > 1.385) & (cent[t, 2] < 1.50) & (np.abs(cent[t, 0]) < 0.06) & (cent[t, 1] > -0.04)
                new |= set(int(i) for i in np.unique(ids[hole]))
        new -= dropped
        if not new:
            break
        dropped |= new
    for t in sorted(dropped):
        log("  neck: dropped triangle %d at %s (%.1f cm long)" % (t, np.round(cent[t], 3), 100 * np.ptp(X[T[t], 2])))
    keep = np.ones(len(T), bool)
    keep[list(dropped)] = False
    return T[keep]


# --------------------------------------------------------------------------------------------- the braids

BRAID_REPEAT = 1.14  # the plait texture's height over the braid's width (liora_braid.png: two lobes a side, with margins)


def braid_uv2(X, V, idx):
    """Where each braid vertex lies on its plait, for liora_braid.png (heroine_meshy.gdshader): U across the braid's
    front (0.1 at its left edge, 0.9 at its right, as seen from in front), V down the braid in texture repeats. Blender's
    V is negated past -1 (glTF then gives 2 + repeats; everything else reads 1, no braid)."""
    UV2 = np.zeros((len(X), 2))
    for tag in "LR":
        w = sum(V[:, idx[f"Braid{tag}{j}"]] for j in range(1, BRAID_BONES + 1))
        sel = np.nonzero(w > 0.4)[0]
        P = X[sel]
        zs = np.arange(P[:, 2].max(), P[:, 2].min(), -0.01)
        line = []
        for z in zs:
            m = np.abs(P[:, 2] - z) < 0.008
            if m.sum() >= 6:
                line.append([np.median(P[m, 0]), np.median(P[m, 1]), z])
        line = np.array(line)
        k = np.ones(5) / 5
        for j in (0, 1):
            line[2:-2, j] = np.convolve(line[:, j], k, "valid")
        seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(line, axis=0), axis=1))])
        tang = np.gradient(line, axis=0)
        tang /= np.linalg.norm(tang, axis=1, keepdims=True)
        # the nearest centre-line point of each vertex
        d = np.linalg.norm(P[:, None, :] - line[None, :, :], axis=2)
        j = np.argmin(d, 1)
        rel = P - line[j]
        t = tang[j]
        rel -= t * np.einsum("ij,ij->i", rel, t)[:, None]
        fwd = np.array([0.0, 1.0, 0.0]) - t * t[:, 1:2]
        fwd /= np.linalg.norm(fwd, axis=1, keepdims=True)
        side = np.cross(t, fwd)  # (t points down: this is her left, the viewer's right)
        ang = np.arctan2(np.einsum("ij,ij->i", rel, side), np.einsum("ij,ij->i", rel, fwd))
        width = 2.0 * np.percentile(np.linalg.norm(rel, axis=1), 70)
        u = 0.5 + 0.4 * np.clip(ang / (0.5 * math.pi), -1.0, 1.0)
        v = seg[j] / (width * BRAID_REPEAT)
        UV2[sel, 0] = u
        UV2[sel, 1] = -1.0 - v
        log("  braid %s: %d vertices on the plait, %.1f cm wide, %.1f repeats" % (tag, len(sel), 100 * width, v.max()))
    return UV2


# --------------------------------------------------------------------------------------------- the hair cards

def hair_object(X, T, UV, hair_w, skin_w, V, idx, bones, wts, bone_names, rig):
    """Alpha cards over the strips (meshy_hair_liora.py): the object "liora_hair", material "liora_hair"."""
    import meshy_hair_liora as MH
    braid_w = sum(V[:, idx[b]] for b in idx if b.startswith("Braid"))
    top = X[:, 2] > 1.62
    c = np.array([0.0, float(np.median(X[top, 1])), 1.555])
    res = MH.cards(X, T, UV, hair_w, braid_w, c, skin_tex=skin_w)
    hair_t = tri_means(UV, T, hair_w)
    hv = np.unique(T[(hair_t > 0.5) & (X[T].mean(1)[:, 2] > MH.Z_MIN)])
    cb, cw = MH.card_weights(res["src"], X, bones, wts, hv, len(bone_names))
    me = bpy.data.meshes.new("liora_hair")
    CX, CT = res["X"], res["T"]
    me.from_pydata([tuple(v) for v in CX], [], [tuple(int(i) for i in t) for t in CT])
    me.validate(clean_customdata=False)
    mat = bpy.data.materials.get("liora_hair") or bpy.data.materials.new("liora_hair")
    me.materials.append(mat)
    me.polygons.foreach_set("use_smooth", [True] * len(me.polygons))
    lv = np.array([lp.vertex_index for lp in me.loops])
    uv = me.uv_layers.new(name="UVMap")
    uv.data.foreach_set("uv", res["UV"][lv].reshape(-1))
    ca = me.color_attributes.new("Col", "FLOAT_COLOR", "CORNER")
    ca.data.foreach_set("color", res["C"][lv].ravel())
    me.color_attributes.active_color = ca
    me.normals_split_custom_set_from_vertices([tuple(n) for n in res["N"]])
    me.update()
    ob = bpy.data.objects.new("liora_hair", me)
    bpy.context.scene.collection.objects.link(ob)
    groups = [ob.vertex_groups.new(name=b) for b in bone_names]
    for i in range(len(CX)):
        for k in range(4):
            if cw[i, k] > 0:
                groups[cb[i, k]].add([i], float(cw[i, k]), "REPLACE")
    ob.parent = rig
    mod = ob.modifiers.new("rig", "ARMATURE")
    mod.object = rig
    log("  hair cards: %d triangles" % len(CT))
    return ob


# --------------------------------------------------------------------------------------------- main

def main():
    global F_GLOBAL, ONLY
    A = args()
    t0 = time.time()
    if A.get("only"):
        ONLY = A["only"].split(",")
    path = sorted(glob.glob(os.path.join(SRC, "rigged_*.glb")))[-1]
    log("meshy liora: %s" % os.path.relpath(path, ROOT))
    marm, mesh = MV.load(path)
    marm.matrix_world = Matrix.Rotation(math.pi, 4, "Z") @ marm.matrix_world  # Meshy faces -Y; she faces +Y, X her right
    bpy.context.view_layer.update()
    lower_arms(marm)
    X, N, UV, T, Wm, names, Jm = MV.extract(marm, mesh)
    J = MV.symmetric(Jm)
    canon = MV.weld(X)
    log("  %d vertices (%d positions), %d triangles, top %.3f" % (len(X), len(np.unique(canon)), len(T), X[:, 2].max()))
    N = MV.smooth_normals(X, N, T, canon)
    N = weld_normals(N, canon)
    F = fit(J, X, Wm, names)
    F_GLOBAL = F
    F.fingers = {s: finger_layout(X, F.hand[s], s) for s, _ in SIDES}
    for s, P in SIDES:
        h = F.hand[s]
        log("  %s hand: f %s n %s t %s, %.3f m long, palm %.3f, %d thumb vertices" % (
            P, np.round(h["f"], 2), np.round(h["n"], 2), np.round(h["t"], 2), h["L"], h["half"], len(F.fingers[s]["thumb"])))
    tree = BVHTree.FromPolygons([Vector(p) for p in X], [tuple(int(i) for i in canon[t]) for t in T], epsilon=0.0)
    skirt_pts = skirt_layout(X, Wm, names, J, tree, F)
    C = vertex_colours(mesh, UV)
    F.braids = braid_paths(X, C, F)
    sp = specs(F, skirt_pts, F.braids)
    bone_names = [s[0] for s in sp]
    idx = {b: i for i, b in enumerate(bone_names)}
    rig = build_armature(sp)
    V = base_weights(Wm, names, X, bone_names)
    V = finger_weights(V, X, F, idx)
    V, skirt = skirt_weights(V, X, Wm, names, J, F, idx)
    V = braid_weights(V, X, F, idx, skirt)
    V = cowl_weights(V, X, idx)
    V = V[canon]  # welded copies share their weights exactly
    bones, wts = top4(V)
    collide = install_rig_hooks(F)
    collide.rest = None
    # the braids' rest joints in the chest's rest frame (for the collision rule)
    rest_j = np.concatenate([[R.SKEL.head[f"BraidL{j}"] for j in range(1, BRAID_BONES + 1)] + [R.SKEL.tail[f"BraidL{BRAID_BONES}"]]])
    rest_j = rest_j.reshape(-1, 3)
    collide.rest = np.stack([rest_j[1:, 0], rest_j[1:, 1], rest_j[1:, 2]], 1)
    meta = dict(eye=[0.0, 0.0, 0.0])
    if "preview" in A:
        preview(A, X, T, UV, bones, wts, mesh, rig, F, collide)
        return
    ao = MV.vertex_ao(X, N, T, canon) if "face-only" not in A else None
    base, skin_w, hair_w = textures(mesh, UV, T, X, V, idx)
    import meshy_face_liora as MF
    face = MF.find(X, T, UV, base, F, canon)
    meta.update(face)
    if "face-only" in A:
        return
    T = drop_slivers(X, T, tri_means(UV, T, skin_w), tri_means(UV, T, base @ np.array([0.3, 0.59, 0.11])))
    body = body_object(X, N, UV, T, bones, wts, ao, bone_names, rig, braid_uv2(X, V, idx))
    hair = hair_object(X, T, UV, hair_w, skin_w, V, idx, bones, wts, bone_names, rig)
    staff = staff_object(F, rig)
    animate(rig, collide, None)
    export(rig, [body, hair, staff])
    meta["eye_godot"] = [float(meta["eye"][0]), float(meta["eye"][2]), float(-meta["eye"][1])]
    with open(os.path.join(os.path.dirname(OUT), "liora.json"), "w") as f:
        json.dump({k: v for k, v in meta.items() if k != "map"}, f, indent=1)
    log("done in %.0f s" % (time.time() - t0))


def rig_only():
    """Her fitted skeleton with the clips' hooks, without weights or textures (gait_check.py)."""
    global F_GLOBAL
    path = sorted(glob.glob(os.path.join(SRC, "rigged_*.glb")))[-1]
    marm, mesh = MV.load(path)
    marm.matrix_world = Matrix.Rotation(math.pi, 4, "Z") @ marm.matrix_world
    bpy.context.view_layer.update()
    lower_arms(marm)
    X, N, UV, T, Wm, names, Jm = MV.extract(marm, mesh)
    J = MV.symmetric(Jm)
    F = fit(J, X, Wm, names)
    F_GLOBAL = F
    F.fingers = {s: finger_layout(X, F.hand[s], s) for s, _ in SIDES}
    F.braids = braid_paths(X, vertex_colours(mesh, UV), F)
    rig = build_armature(specs(F, None, F.braids))
    collide = install_rig_hooks(F)
    rest_j = np.array([R.SKEL.head[f"BraidL{j}"] for j in range(1, BRAID_BONES + 1)] + [R.SKEL.tail[f"BraidL{BRAID_BONES}"]])
    collide.rest = rest_j[1:]
    return F, rig


def vertex_colours(mesh, UV):
    mat = mesh.data.materials[0]
    bsdf = next(n for n in mat.node_tree.nodes if n.type == "BSDF_PRINCIPLED")
    px = MV.image_px(bsdf.inputs["Base Color"].links[0].from_node.image)[..., :3]
    h, w = px.shape[:2]
    return px[np.clip((UV[:, 1] * h).astype(int), 0, h - 1), np.clip((UV[:, 0] * w).astype(int), 0, w - 1)]


# --------------------------------------------------------------------------------------------- preview

def preview(A, X, T, UV, bones, wts, mesh, rig, F, collide):
    """Posed copies with Meshy's material (Cycles): clip:phase,... (phase 0..1 of the clip)."""
    mat = mesh.data.materials[0]
    mesh.hide_render = True
    for o in bpy.data.objects:
        if o.type == "ARMATURE":
            o.hide_render = True
    import liora_staff as LS
    parts = LS.staff_parts()
    sX = np.concatenate([F.to_rest(p.verts) for p in parts])
    sF = []
    base = 0
    for p in parts:
        sF += [tuple(i + base for i in f) for f in p.faces]
        base += p.n
    sb = np.full((len(sX), 4), 0)
    sw = np.zeros((len(sX), 4))
    staff_i = [s[0] for s in R.SKEL.specs].index("Staff")
    sb[:, 0] = staff_i
    sw[:, 0] = 1.0
    smat = bpy.data.materials.new("staffprev")
    smat.use_nodes = True
    smat.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.42, 0.27, 0.14, 1)
    specs_ = [s for s in A["preview"].split(",") if s]
    clips = sorted({s.partition(":")[0] for s in specs_} - {"rest"})
    global ONLY
    ONLY = clips
    poses = animate(rig, collide, None) if clips else {}
    names = R.SKEL.names
    rest_h = np.array([R.SKEL.head[n] for n in names])
    objs = []
    for spec in specs_:
        clip, _, ph = spec.partition(":")
        if clip == "rest":
            Wb = np.tile(np.eye(3), (len(names), 1, 1))
            Hb = rest_h
        else:
            ps = poses[clip]
            p = ps[min(int(float(ph or 0) * (len(ps) - 1)), len(ps) - 1)]
            R.fk(p)
            Wb = np.array([p.world[n] for n in names])
            Hb = np.array([p.pos[n] for n in names])
        Xp = MV.skin_cpu(X, bones, wts, Wb, Hb, rest_h)
        objs.append((MV.posed_object("p_" + spec, Xp, T, UV, mat), spec))
        Sp = MV.skin_cpu(sX, sb, sw, Wb, Hb, rest_h)
        objs.append((MV.posed_object("s_" + spec, Sp, sF, np.zeros((len(Sp), 2)), smat), None))
    # (MV.preview rotates by preview-yaw about z: Meshy's previews faced -Y; ours face +Y, so turn them round)
    A.setdefault("preview-yaw", "180")
    A["preview-yaw"] = str(float(A["preview-yaw"]))
    out = A.get("preview-out", os.path.join(DBG, "preview.png"))
    os.makedirs(os.path.dirname(out), exist_ok=True)
    MV.preview("liora", objs, out, A)


if __name__ == "__main__":
    main()
