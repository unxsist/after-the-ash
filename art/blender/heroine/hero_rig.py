"""The heroine's skeleton, skin weights, procedural animations and glTF export.

Bones use Godot's humanoid names (Hips, Spine, Chest, UpperChest, Neck, Head, Left/Right Shoulder,
UpperArm, LowerArm, Hand, UpperLeg, LowerLeg, Foot, Toes) plus extras: LeftFingers1/2, LeftThumb1/2,
Staff, StaffTip (the ember: attach the light here), StaffCharm, Skirt<k>_<j> (12 chains around the
robes), SashEnd1/2, Mantle<k>_<j> (7 chains), Hood, BraidL1..5, BraidR1..5.

Animations are posed procedurally: each bone gets a rotation `d` in armature axes relative to its
parent at rest; legs and the right arm (holding the staff) are solved with two-bone IK. Cloth and
hair chains are simulated (spring to their rest pose, inertia, damping, collisions with the legs),
looped clips run several cycles and keep the last one, so they loop seamlessly.
"""
import math

import numpy as np

import hero_dims as D
import sdf_body as S

FPS = 30
TAU = 2 * math.pi
SKIRT_CHAINS = 16
SKIRT_Z = (0.98, 0.70, 0.42, 0.10)
MANTLE_PHI = (105.0, 130.0, 155.0, 180.0, -155.0, -130.0, -105.0)
MANTLE_Z = (1.28, 1.00, 0.68, 0.33)
BRAID_S = (0.0, 0.16, 0.34, 0.52, 0.72, 1.0)

# Clip lengths (seconds) and the gaits' speeds (m/s): Godot moves her at WALK_SPEED and RUN_SPEED
# (src/heroine/heroine.gd). Milestone 7: a brisk walk (two 0.70 m steps in 28 frames, 1.5 m/s, twice
# M6's 0.73 m/s) and a run (two 1.25 m steps in 18 frames, 4.17 m/s, with a flight phase).
CLIPS = {"idle": 4.0, "look": 6.0, "walk": 28 / 30, "run": 18 / 30, "cast": 1.6, "channel": 2.0, "wake": 17.0}
WALK_STEP = 0.70
WALK_SPEED = 2 * WALK_STEP / CLIPS["walk"]
RUN_STEP = 1.25
RUN_SPEED = 2 * RUN_STEP / CLIPS["run"]
CAST_RELEASE = 0.86
# How much lower the gaits carry the hips (m): a body with shorter legs than hero_dims' (the Meshy Liora, 2026-11-07)
# reaches the same strides with more bent knees (meshy_liora.py sets these; gait_check.py measures the slide).
HIP_DROP = {"walk": 0.0, "run": 0.0}


def ss(e0, e1, x):
    t = np.clip((np.asarray(x, float) - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3 - 2 * t)


def rotm(axis, deg):
    return D.rot(axis, deg)


def rot_between(a, b):
    a = D.norm(a)
    b = D.norm(b)
    v = np.cross(a, b)
    c = float(np.dot(a, b))
    s = np.linalg.norm(v)
    if s < 1e-9:
        if c > 0:
            return np.eye(3)
        p = D.norm(np.cross(a, (1, 0, 0) if abs(a[0]) < 0.9 else (0, 1, 0)))
        return D.rot(p, 180.0)
    return D.rot(v / s, math.degrees(math.atan2(s, c)))


def frame(r, q):
    """Orthonormal frame with columns (q', r, q' x r): r = bone direction, q = side reference."""
    r = D.norm(r)
    q = D.norm(np.asarray(q, float) - r * np.dot(q, r))
    return np.stack([q, r, np.cross(q, r)], 1)


# --- The skeleton ------------------------------------------------------------------------------

def _surface(fn, phi_deg, z, clearance=0.0):
    phi = math.radians(phi_deg)
    d = np.array([math.sin(phi), math.cos(phi), 0.0])
    o = np.array([0.0, S.AXIS_Y, z])
    r = 0.04
    for _ in range(80):
        val = fn((o + d * r)[None, :])[0]
        if val >= clearance:
            break
        r += max(clearance - val, 0.002)
    return o + d * r


def left_finger_dirs():
    H = D.HAND[-1]
    f, n, t = H["f"], H["n"], H["t"]
    d1 = D.rot(t, -14) @ f
    d2 = D.rot(t, -34) @ f
    return d1, d2


def bone_specs(braid_paths):
    B = [("Root", (0, 0, 0), (0, 0.12, 0), None),
         ("Hips", D.HIPS, D.SPINE, "Root"),
         ("Spine", D.SPINE, D.CHEST, "Hips"),
         ("Chest", D.CHEST, D.UPPER_CHEST, "Spine"),
         ("UpperChest", D.UPPER_CHEST, D.NECK_BASE, "Chest"),
         ("Neck", D.NECK_BASE, D.HEAD_PIVOT, "UpperChest"),
         ("Head", D.HEAD_PIVOT, (0, -0.012, 1.70), "Neck")]
    for s, P in ((1, "Right"), (-1, "Left")):
        H = D.HAND[s]
        kn = D.WRIST[s] + H["f"] * 0.086
        B += [(P + "Shoulder", D.CLAVICLE[s], D.SHOULDER[s], "UpperChest"),
              (P + "UpperArm", D.SHOULDER[s], D.ELBOW[s], P + "Shoulder"),
              (P + "LowerArm", D.ELBOW[s], D.WRIST[s], P + "UpperArm"),
              (P + "Hand", D.WRIST[s], kn, P + "LowerArm"),
              (P + "UpperLeg", D.HIP_JOINT[s], D.KNEE[s], "Hips"),
              (P + "LowerLeg", D.KNEE[s], D.ANKLE[s], P + "UpperLeg"),
              (P + "Foot", D.ANKLE[s], D.BALL[s], P + "LowerLeg"),
              (P + "Toes", D.BALL[s], D.TOE_TIP[s], P + "Foot")]
    H = D.HAND[-1]
    kn = D.WRIST[-1] + H["f"] * 0.086
    d1, d2 = left_finger_dirs()
    B += [("LeftFingers1", kn, kn + d1 * 0.045, "LeftHand"),
          ("LeftFingers2", kn + d1 * 0.045, kn + d1 * 0.045 + d2 * 0.04, "LeftFingers1")]
    tb = D.WRIST[-1] + H["f"] * 0.018 + H["t"] * 0.020 + H["n"] * 0.006
    td = D.norm(H["f"] * 0.75 + H["t"] * 0.55 + H["n"] * 0.35)
    B += [("LeftThumb1", tb, tb + td * 0.040, "LeftHand"),
          ("LeftThumb2", tb + td * 0.040, tb + td * 0.040 + D.norm(H["f"] * 0.9 + H["t"] * 0.25 + H["n"] * 0.45) * 0.05, "LeftThumb1")]
    import hero_geo as G
    A = D.STAFF_AXIS
    B += [("Staff", D.GRIP, D.GRIP + A * 0.3, "RightHand")]
    tip = D.STAFF_BOTTOM + A * G.CRYSTAL_S
    B += [("StaffTip", tip, tip + A * 0.08, "Staff")]
    _, e1, e2 = G.staff_frame()
    top = D.STAFF_BOTTOM + A * (G.STAFF_SHAFT - 0.03) + e2 * 0.02
    B += [("StaffCharm", top, top - np.array([0, 0, 0.15]), "Staff")]
    for k in range(SKIRT_CHAINS):
        phi = 360.0 * k / SKIRT_CHAINS
        pts = [_surface(S.u_raw, phi, z) for z in SKIRT_Z]
        for j in range(3):
            B.append((f"Skirt{k}_{j + 1}", pts[j], pts[j + 1], "Hips" if j == 0 else f"Skirt{k}_{j}"))
    knot = _surface(S.s_raw, math.degrees(G.SASH_KNOT_PHI), 1.045, 0.010)
    B += [("SashEnd1", knot, knot + np.array([0.0, 0.004, -0.18]), "Hips"),
          ("SashEnd2", knot + np.array([0.0, 0.004, -0.18]), knot + np.array([0.0, 0.008, -0.36]), "SashEnd1")]
    for k, phi in enumerate(MANTLE_PHI):
        pts = [_surface(S.m_raw, phi, z) for z in MANTLE_Z]
        for j in range(3):
            B.append((f"Mantle{k}_{j + 1}", pts[j], pts[j + 1], "UpperChest" if j == 0 else f"Mantle{k}_{j}"))
    B += [("Hood", (0, -0.128, 1.43), S.HOOD_TIP + np.array([0, 0.004, 0.02]), "UpperChest")]
    B += [("HoodCharm", S.HOOD_TIP + np.array([0, -0.006, -0.004]), S.HOOD_TIP + np.array([0, -0.010, -0.11]), "Hood")]
    for tag, path in braid_paths.items():
        seg = np.concatenate([[0], np.cumsum(np.linalg.norm(np.diff(path, axis=0), axis=1))])
        s = seg / seg[-1]
        pts = [np.array([np.interp(u, s, path[:, k]) for k in range(3)]) for u in BRAID_S]
        for j in range(5):
            B.append((f"Braid{tag}{j + 1}", pts[j], pts[j + 1], "Head" if j == 0 else f"Braid{tag}{j}"))
    return [(n, np.asarray(h, float), np.asarray(t, float), p) for n, h, t, p in B]


class Skeleton:
    def __init__(self, specs):
        self.specs = specs
        self.names = [s[0] for s in specs]
        self.head = {s[0]: s[1] for s in specs}
        self.tail = {s[0]: s[2] for s in specs}
        self.parent = {s[0]: s[3] for s in specs}
        self.rest = {}  # filled from Blender (bone.matrix_local 3x3)
        self.children = {n: [] for n in self.names}
        for n, p in self.parent.items():
            if p:
                self.children[p].append(n)


SKEL = None


def build_armature():
    import bpy
    import hero_geo as G
    global SKEL
    paths = {"R": G.braid_path(1), "L": G.braid_path(-1)}
    specs = bone_specs(paths)
    arm = bpy.data.armatures.new("rig")
    ob = bpy.data.objects.new("rig", arm)
    bpy.context.scene.collection.objects.link(ob)
    bpy.context.view_layer.objects.active = ob
    bpy.ops.object.mode_set(mode="EDIT")
    for name, h, t, p in specs:
        eb = arm.edit_bones.new(name)
        eb.head = h.tolist()
        eb.tail = t.tolist()
        d = D.norm(t - h)
        ref = np.array([0, 1.0, 0]) if abs(d[1]) < 0.8 else np.array([0, 0, 1.0])
        eb.align_roll(ref.tolist())
        eb.use_deform = name not in ("Root", "StaffTip")
    for name, h, t, p in specs:
        if p:
            arm.edit_bones[name].parent = arm.edit_bones[p]
            arm.edit_bones[name].use_connect = False
    bpy.ops.object.mode_set(mode="OBJECT")
    SKEL = Skeleton(specs)
    for b in arm.bones:
        SKEL.rest[b.name] = np.array(b.matrix_local.to_3x3())
    for pb in ob.pose.bones:
        pb.rotation_mode = "QUATERNION"
    return ob


# --- Weights ---------------------------------------------------------------------------------------

def _add(p, bone, w, mask=None):
    w = np.asarray(w, float)
    if mask is not None:
        w = w * mask
    if bone not in p.weights:
        p.weights[bone] = np.zeros(p.n)
    p.weights[bone] += np.broadcast_to(w, (p.n,))


def _spine_split(z):
    """Weights of Hips, Spine, Chest, UpperChest by height."""
    mids = np.array([0.92, 1.115, 1.23, 1.34])
    names = ["Hips", "Spine", "Chest", "UpperChest"]
    out = {}
    zc = np.clip(z, mids[0], mids[-1])
    for i, n in enumerate(names):
        w = np.zeros_like(z)
        if i > 0:
            seg = (zc >= mids[i - 1]) & (zc <= mids[i])
            w = np.where(seg, (zc - mids[i - 1]) / (mids[i] - mids[i - 1]), w)
        if i < len(names) - 1:
            seg = (zc >= mids[i]) & (zc <= mids[i + 1])
            w = np.where(seg, 1 - (zc - mids[i]) / (mids[i + 1] - mids[i]), w)
        out[n] = w
    return out


def _upper_body(p, mask, v, arm_x=0.135):
    """Spine weights, with the shoulders' share going to the clavicles and upper arms."""
    z = v[:, 2]
    sp = _spine_split(z)
    ax = np.abs(v[:, 0])
    top = ss(1.28, 1.38, z)
    to_sh = ss(0.05, 0.12, ax) * top * 0.7
    to_arm = ss(arm_x, arm_x + 0.04, ax) * ss(1.25, 1.33, z)
    for n, w in sp.items():
        if n == "UpperChest":
            _add(p, n, w * (1 - to_sh) * mask)
            for s, P in ((1, "Right"), (-1, "Left")):
                side = (np.sign(v[:, 0]) == s).astype(float)
                _add(p, P + "Shoulder", w * to_sh * (1 - to_arm) * side * mask)
                _add(p, P + "UpperArm", w * to_sh * to_arm * side * mask)
        else:
            _add(p, n, w * mask)


def weights_head(p):
    v = p.verts
    z = v[:, 2]
    zb = np.interp(v[:, 1], (-0.08, 0.0, 0.08), (1.535, 1.512, 1.472))
    w_head = ss(zb - 0.012, zb + 0.014, z)
    w_neck = ss(1.395, 1.445, z) * (1 - w_head)
    rest = 1 - w_head - w_neck
    _add(p, "Head", w_head)
    _add(p, "Neck", w_neck)
    _upper_body(p, rest, v, arm_x=0.14)


def weights_arm(p, side):
    P = "Right" if side > 0 else "Left"
    v = p.verts
    s, e, w = D.SHOULDER[side], D.ELBOW[side], D.WRIST[side]
    du, df = D.norm(e - s), D.norm(w - e)
    H = D.HAND[side]
    ne = D.norm(du + df)
    nw = D.norm(df + H["f"])
    b_el = ss(-0.028, 0.028, (v - e) @ ne)
    b_wr = ss(-0.014, 0.014, (v - w) @ nw)
    b_sh = ss(0.015, -0.04, (v - s) @ du) * 0.5
    upper = (1 - b_el) * (1 - b_sh)
    _add(p, P + "Shoulder", (1 - b_el) * b_sh)
    _add(p, P + "UpperArm", upper)
    hand = b_el * b_wr
    _add(p, P + "LowerArm", b_el * (1 - b_wr))
    if side > 0:
        _add(p, "RightHand", hand)
        return
    kn = w + H["f"] * 0.086
    sk = (v - kn) @ H["f"]
    tb = w + H["f"] * 0.018 + H["t"] * 0.020 + H["n"] * 0.006
    thumb = ss(0.016, 0.026, (v - w) @ H["t"]) * ss(0.03, -0.0, sk) * ss(0.0, 0.015, (v - w) @ H["f"])
    fing = ss(-0.012, 0.006, sk) * (1 - thumb)
    f2 = ss(0.036, 0.05, sk)
    th2 = ss(0.03, 0.045, np.linalg.norm(v - tb, axis=1))
    _add(p, "LeftHand", hand * (1 - fing - thumb))
    _add(p, "LeftFingers1", hand * fing * (1 - f2))
    _add(p, "LeftFingers2", hand * fing * f2)
    _add(p, "LeftThumb1", hand * thumb * (1 - th2))
    _add(p, "LeftThumb2", hand * thumb * th2)


def weights_foot(p, side):
    P = "Right" if side > 0 else "Left"
    v = p.verts
    a = D.ANKLE[side]
    yaw = D.rot((0, 0, 1), -side * D.FOOT_YAW)
    fw = yaw @ np.array([0, 1.0, 0])
    leg = ss(a[2] + 0.005, a[2] + 0.04, v[:, 2])
    toes = ss(-0.012, 0.01, (v - D.BALL[side]) @ fw) * (1 - leg)
    _add(p, P + "LowerLeg", leg)
    _add(p, P + "Foot", (1 - leg) * (1 - toes))
    _add(p, P + "Toes", toes)


def _ring_weights(p, mask, phis_deg, zs, prefix, top_bone_fn=None):
    """Chains around the body: angular interpolation between neighbouring chains, and along each
    chain by height (joints at zs). Above zs[0] the weight goes to top_bone_fn."""
    v = p.verts
    phi = np.degrees(S.azim(v))
    z = v[:, 2]
    phis = np.array(phis_deg, float)
    nc = len(phis)
    closed = abs((phis[-1] - phis[0]) % 360 - 360.0 / nc) < 1e-3 or nc == SKIRT_CHAINS
    # Angular weights.
    aw = np.zeros((len(v), nc))
    for i in range(len(v)):
        f = phi[i]
        dif = (f - phis + 540.0) % 360.0 - 180.0  # signed angle from each chain
        order = np.argsort(np.abs(dif))
        a, b = order[0], order[1]
        da, db = abs(dif[a]), abs(dif[b])
        if np.sign(dif[a]) == np.sign(dif[b]) and da > 1e-6:
            aw[i, a] = 1.0  # outside the fan (mantle edges): nearest chain only
        else:
            aw[i, a] = db / (da + db)
            aw[i, b] = da / (da + db)
    top = ss(zs[0] - 0.05, zs[0] + 0.04, z)
    j1 = ss(zs[1] - 0.06, zs[1] + 0.06, z)
    j2 = ss(zs[2] - 0.06, zs[2] + 0.06, z)
    along = [(1 - top) * j1, (1 - j1) * j2, (1 - j2)]
    for k in range(nc):
        for j in range(3):
            _add(p, f"{prefix}{k}_{j + 1}", aw[:, k] * along[j] * mask)
    if top_bone_fn:
        top_bone_fn(top * mask)


def weights_garment(p, kind):
    v = p.verts
    z = v[:, 2]
    if kind == "sash":
        sp = _spine_split(z)
        for n, w in sp.items():
            _add(p, n, w)
        return
    if kind in ("robe", "over"):
        upper = ss(0.95, 1.06, z)
        _upper_body(p, upper, v, arm_x=0.13)
        phis = [360.0 * k / SKIRT_CHAINS for k in range(SKIRT_CHAINS)]
        _ring_weights(p, 1 - upper, phis, SKIRT_Z, "Skirt", lambda w: _add(p, "Hips", w))
        return
    if kind == "mantle":
        hood = ss(0.16, 0.12, np.abs(v[:, 0])) * ss(-0.12, -0.15, v[:, 1]) * ss(1.10, 1.22, z) * ss(1.46, 1.40, z)
        upper = ss(1.22, 1.32, z) * (1 - hood)
        _upper_body(p, upper, v, arm_x=0.13)
        _add(p, "Hood", hood * 0.75)
        _add(p, "UpperChest", hood * 0.25)
        _ring_weights(p, (1 - upper) * (1 - hood), MANTLE_PHI, MANTLE_Z, "Mantle",
                      lambda w: _add(p, "UpperChest", w))
        # Near the arms, part of the mantle's edge rides on the upper arm, so it lifts with the staff
        # arm instead of the arm passing through it.
        for s, P in ((1, "Right"), (-1, "Left")):
            a, b = D.SHOULDER[s], D.ELBOW[s]
            ab = b - a
            t = np.clip(((v - a) @ ab) / (ab @ ab), 0, 1)
            dist = np.linalg.norm(v - (a + np.outer(t, ab)), axis=1)
            w_arm = ss(0.11, 0.06, dist) * 0.55 * (np.sign(v[:, 0]) == s)
            for bname in list(p.weights):
                p.weights[bname] = p.weights[bname] * (1 - w_arm)
            _add(p, P + "UpperArm", w_arm)


def weights_rigid(p, bones):
    for b, w in bones.items():
        _add(p, b, w)


def weights_chain(p, chain, s):
    """Interpolates along a chain [(bone, s_mid), ...] by a per-vertex coordinate s."""
    s = np.asarray(s, float)
    names = [c[0] for c in chain]
    mids = np.array([c[1] for c in chain])
    sc = np.clip(s, mids[0], mids[-1])
    for i, n in enumerate(names):
        w = np.zeros(p.n)
        if i > 0:
            seg = (sc >= mids[i - 1]) & (sc <= mids[i])
            w = np.where(seg, (sc - mids[i - 1]) / max(mids[i] - mids[i - 1], 1e-6), w)
        if i < len(names) - 1:
            seg = (sc >= mids[i]) & (sc <= mids[i + 1])
            w = np.where(seg, 1 - (sc - mids[i]) / max(mids[i + 1] - mids[i], 1e-6), w)
        if i == len(names) - 1:
            w = np.where(sc >= mids[i], 1.0, w)
        _add(p, n, w)


def weights_chain_tail(p, count, chain, s):
    """weights_chain for the last `count` vertices only."""
    full = np.zeros(p.n)
    full[p.n - count:] = s
    mask = np.zeros(p.n)
    mask[p.n - count:] = 1.0
    before = {b: w.copy() for b, w in p.weights.items()}
    weights_chain(p, chain, full)
    for b in p.weights:
        old = before.get(b, np.zeros(p.n))
        p.weights[b] = old + (p.weights[b] - old) * mask


def weight_parts(parts, max_influences=4):
    for p in parts:
        if not p.weights:
            p.weights["Hips"] = np.ones(p.n)
        names = list(p.weights)
        W = np.stack([p.weights[n] for n in names], 1)
        W = np.maximum(W, 0.0)
        if W.shape[1] > max_influences:
            idx = np.argsort(-W, axis=1)[:, max_influences:]
            np.put_along_axis(W, idx, 0.0, axis=1)
        tot = W.sum(1, keepdims=True)
        bad = tot[:, 0] < 1e-6
        if bad.any():
            print(f"  warning: {p.name}: {bad.sum()} unweighted vertices -> Hips")
            W[bad, names.index("Hips") if "Hips" in names else 0] = 1.0
            tot = W.sum(1, keepdims=True)
        W /= tot
        p.weights = {n: W[:, i] for i, n in enumerate(names) if W[:, i].max() > 1e-4}


def join_and_bind(objs, rig):
    import bpy
    bpy.ops.object.select_all(action="DESELECT")
    for o in objs:
        o.select_set(True)
    bpy.context.view_layer.objects.active = objs[0]
    bpy.ops.object.join()
    body = bpy.context.view_layer.objects.active
    body.name = "heroine"
    body.data.name = "heroine"
    body.parent = rig
    mod = body.modifiers.new("rig", "ARMATURE")
    mod.object = rig
    return body


# --- Posing --------------------------------------------------------------------------------------

class Pose:
    def __init__(self):
        self.d = {}            # bone -> 3x3 rotation (armature axes, relative to the parent at rest)
        self.hips = np.zeros(3)  # translation of the hips (armature space)
        self.world = {}        # bone -> 3x3 accumulated rotation
        self.pos = {}          # bone -> posed head position

    def rot(self, bone, axis, deg):
        self.d[bone] = D.rot(axis, deg) @ self.d.get(bone, np.eye(3))


def fk(pose, upto=None):
    """Accumulates world rotations and head positions down the hierarchy (all bones)."""
    sk = SKEL
    pose.world = {}
    pose.pos = {}
    for n in sk.names:
        p = sk.parent[n]
        d = pose.d.get(n, np.eye(3))
        if p is None:
            pose.world[n] = d
            pose.pos[n] = sk.head[n].copy()
            continue
        pw = pose.world[p]
        pose.world[n] = pw @ d
        if n == "Hips":
            pose.pos[n] = sk.head[n] + pose.hips
        else:
            pose.pos[n] = pose.pos[p] + pw @ (sk.head[n] - sk.head[p])


def tail_pos(pose, n):
    return pose.pos[n] + pose.world[n] @ (SKEL.tail[n] - SKEL.head[n])


def set_world(pose, n, Dw):
    """Sets bone n's d so that its accumulated world rotation becomes Dw (parents already final)."""
    p = SKEL.parent[n]
    pose.d[n] = pose.world[p].T @ Dw
    pose.world[n] = Dw


def two_bone(a, l1, l2, target, pole):
    d = target - a
    dist = np.clip(np.linalg.norm(d), abs(l1 - l2) + 1e-4, l1 + l2 - 1e-4)
    u = D.norm(d)
    v = D.norm(pole - u * np.dot(pole, u))
    ca = (l1 * l1 + dist * dist - l2 * l2) / (2 * l1 * dist)
    sa = math.sqrt(max(1 - ca * ca, 0.0))
    knee = a + l1 * (ca * u + sa * v)
    return knee, a + u * dist


def leg_ik(pose, side, ankle, foot_world, pole=None):
    P = "Right" if side > 0 else "Left"
    sk = SKEL
    fk(pose)
    hip = pose.pos[P + "UpperLeg"]
    l1 = np.linalg.norm(sk.head[P + "LowerLeg"] - sk.head[P + "UpperLeg"])
    l2 = np.linalg.norm(sk.head[P + "Foot"] - sk.head[P + "LowerLeg"])
    hips_w = pose.world["Hips"]
    if pole is None:
        pole = hips_w @ np.array([side * 0.08, 1.0, 0.0])
    knee, ank = two_bone(hip, l1, l2, ankle, pole)
    r_th0 = sk.head[P + "LowerLeg"] - sk.head[P + "UpperLeg"]
    r_sh0 = sk.head[P + "Foot"] - sk.head[P + "LowerLeg"]
    hinge0 = D.norm(np.cross(r_th0, r_sh0)) if np.linalg.norm(np.cross(D.norm(r_th0), D.norm(r_sh0))) > 1e-3 else np.array([1.0, 0, 0])
    if np.dot(hinge0, (1, 0, 0)) < 0:
        hinge0 = -hinge0
    th, sh = knee - hip, ank - knee
    c = np.cross(D.norm(th), D.norm(sh))
    hinge = D.norm(c) if np.linalg.norm(c) > 1e-3 else hips_w @ np.array([1.0, 0, 0])
    if np.dot(hinge, hips_w @ np.array([1.0, 0, 0])) < 0:
        hinge = -hinge
    Dth = frame(th, hinge) @ frame(r_th0, hinge0).T
    set_world(pose, P + "UpperLeg", Dth)
    Dsh = frame(sh, hinge) @ frame(r_sh0, hinge0).T
    set_world(pose, P + "LowerLeg", Dsh)
    set_world(pose, P + "Foot", foot_world)
    fk(pose)


def arm_ik(pose, side, wrist, hand_world, pole):
    P = "Right" if side > 0 else "Left"
    sk = SKEL
    fk(pose)
    sh = pose.pos[P + "UpperArm"]
    l1 = np.linalg.norm(sk.head[P + "LowerArm"] - sk.head[P + "UpperArm"])
    l2 = np.linalg.norm(sk.head[P + "Hand"] - sk.head[P + "LowerArm"])
    elbow, wr = two_bone(sh, l1, l2, wrist, pole)
    r_u0 = sk.head[P + "LowerArm"] - sk.head[P + "UpperArm"]
    r_f0 = sk.head[P + "Hand"] - sk.head[P + "LowerArm"]
    hinge0 = D.norm(np.cross(r_u0, r_f0))
    u, f = elbow - sh, wr - elbow
    c = np.cross(D.norm(u), D.norm(f))
    hinge = D.norm(c) if np.linalg.norm(c) > 1e-3 else hinge0
    set_world(pose, P + "UpperArm", frame(u, hinge) @ frame(r_u0, hinge0).T)
    set_world(pose, P + "LowerArm", frame(f, hinge) @ frame(r_f0, hinge0).T)
    set_world(pose, P + "Hand", hand_world)
    fk(pose)


# --- Motion design -------------------------------------------------------------------------------

X = np.array([1.0, 0, 0])
Y = np.array([0, 1.0, 0])
Z = np.array([0, 0, 1.0])


def _breath(pose, t, period, amount=1.0):
    b = math.sin(TAU * t / period)
    pose.rot("UpperChest", X, 0.9 * b * amount)
    pose.rot("Chest", X, 0.4 * b * amount)
    pose.rot("Neck", X, -0.8 * b * amount)
    for s, P in ((1, "Right"), (-1, "Left")):
        pose.rot(P + "Shoulder", Y, -s * 0.8 * (0.5 + 0.5 * b) * amount)
    return b


def _plant_feet(pose, lift=None):
    for s, P in ((1, "Right"), (-1, "Left")):
        leg_ik(pose, s, SKEL.head[P + "Foot"].copy(), np.eye(3))


def _staff_rest(pose):
    """Right hand back at its rest grip, given the current upper body (for idle-like clips)."""
    pass


def pose_idle(t, look=False):
    T = CLIPS["look"] if look else CLIPS["idle"]
    pose = Pose()
    w = math.sin(TAU * t / T)            # weight shift, once per clip
    w2 = math.sin(TAU * 2 * t / T + 0.6)
    pose.hips = np.array([0.011 * w, 0.0, -0.004 - 0.002 * abs(w)])
    pose.rot("Hips", Y, 1.6 * w)
    pose.rot("Hips", Z, 1.2 * w2)
    pose.rot("Spine", Y, -1.1 * w)
    pose.rot("Chest", Y, -0.5 * w)
    pose.rot("Spine", Z, -0.8 * w2)
    _breath(pose, t, T / (2 if look else 1))
    yaw = 2.2 * math.sin(TAU * t / T + 1.1) + 1.0 * math.sin(TAU * 3 * t / T)
    pitch = 1.5 * math.sin(TAU * 2 * t / T + 0.3)
    tilt = -1.2 * w
    if look:
        # Looks over her right shoulder, then across to the left, and back.
        kk = np.interp(t, (0.0, 0.5, 1.5, 2.6, 3.2, 4.3, 5.3, 6.0), (0, 0, 1, 1, 0, -0.8, -0.8, 0))
        sgn = np.sign(kk)
        mag = (0.5 - 0.5 * math.cos(math.pi * abs(kk)))
        yaw += 38.0 * sgn * mag
        pitch += 6.0 * mag
        tilt += 4.0 * sgn * mag
        pose.rot("UpperChest", Z, -0.25 * 38.0 * sgn * mag * 0.6)
        pose.rot("Chest", Z, -0.12 * 38.0 * sgn * mag)
    pose.rot("Neck", Z, -0.35 * yaw)
    pose.rot("Head", Z, -0.65 * yaw)
    pose.rot("Head", X, -pitch)
    pose.rot("Head", Y, tilt)
    # Left arm swings softly; fingers breathe.
    pose.rot("LeftUpperArm", X, 1.8 * math.sin(TAU * t / T + 0.4))
    pose.rot("LeftUpperArm", Y, 1.2 * w)
    pose.rot("LeftLowerArm", X, 2.0 * math.sin(TAU * t / T + 0.9))
    pose.rot("LeftFingers1", X, 3.0 * math.sin(TAU * 2 * t / T))
    fk(pose)
    _plant_feet(pose)
    _right_hand_hold(pose, lift=0.0, sway=0.8 * math.sin(TAU * t / T + 2.0))
    return pose


def _right_hand_hold(pose, lift=0.0, sway=0.0, fwd=0.0):
    """Keeps the staff upright on the ground (or lifted by `lift`), the hand where the chest carries it."""
    fk(pose)
    grip0 = D.GRIP
    sh0 = SKEL.head["RightUpperArm"]
    sh = pose.pos["RightUpperArm"]
    grip = grip0 + (sh - sh0) * 0.5 + np.array([0.0, fwd, lift])
    hand_w = D.rot(Y, sway) @ D.rot(X, 0.0)
    wrist = grip - hand_w @ (D.GRIP - D.WRIST[1])
    pole = np.array([0.6, -0.4, -0.7])
    arm_ik(pose, 1, wrist, hand_w, pole)


def _gait_feet(ph, T, v, g):
    """Foot targets for a gait at phase ph (0..1; right foot strikes at 0, left at 0.5). Each foot is
    planted for g["stance"] of the cycle and slides back under the moving body at the ground speed v
    (so it stays put on the ground), then swings forward. g: stance, center (the middle of the planted
    stretch, m ahead of the rest pose), lift (swing height), kick (how long the swing foot lingers behind:
    1 = an even swing, >1 = the run's heel kick), stance_pitch / swing_pitch (foot pitch keys, degrees:
    + = toes up, - = heel up). Returns {side: (ankle position, foot rotation, planted)}."""
    feet = {}
    S = g["stance"]
    travel = v * S * T
    front = g["center"] + travel * 0.5
    back = g["center"] - travel * 0.5
    for s, P, off in ((1, "Right", 0.0), (-1, "Left", 0.5)):
        q = (ph - off) % 1.0
        rest = SKEL.head[P + "Foot"].copy()
        if q < S:
            k = q / S
            y = front - k * travel
            lift = 0.0
            pitch = float(np.interp(k, *g["stance_pitch"]))
        else:
            k = (q - S) / (1 - S)
            e = 0.5 - 0.5 * math.cos(math.pi * k ** g["kick"])
            y = back + (front - back) * e
            lift = g["lift"] * math.sin(math.pi * k ** g.get("lift_skew", 1.0)) ** 1.2
            pitch = float(np.interp(k, *g["swing_pitch"]))
        pos = rest + np.array([0.0, y, lift])
        pos[0] = rest[0] * g.get("narrow", 0.82)
        if pitch < 0:  # heel off: rotate the foot about the ball of the foot
            ball = pos + (SKEL.head[P + "Toes"] - SKEL.head[P + "Foot"])
            R = D.rot(X, pitch)
            pos = ball + R @ (pos - ball)
        else:  # toes up: rotate about the heel
            heel = pos + np.array([0, -0.045, -0.06])
            R = D.rot(X, pitch)
            pos = heel + R @ (pos - heel)
        feet[s] = (pos, D.rot(X, pitch), q < S)
    return feet


WALK_GAIT = {
    "stance": 0.60, "center": -0.045, "lift": 0.095, "kick": 1.0,
    "stance_pitch": ((0.0, 0.14, 0.62, 1.0), (16.0, 0.0, 0.0, -38.0)),
    "swing_pitch": ((0.0, 0.3, 0.75, 1.0), (-38.0, -12.0, 8.0, 16.0)),
}
RUN_GAIT = {
    "stance": 0.29, "center": -0.085, "lift": 0.36, "kick": 1.35, "lift_skew": 0.75, "narrow": 0.7,
    "stance_pitch": ((0.0, 0.2, 0.45, 1.0), (6.0, 0.0, -6.0, -48.0)),
    "swing_pitch": ((0.0, 0.25, 0.6, 0.85, 1.0), (-48.0, -55.0, -10.0, 8.0, 6.0)),
}


def pose_walk(t):
    """Milestone 7's brisk walk: a longer stride and a quicker cadence than M6's stroll (1.5 m/s), the
    body a little lower and more forward, the arms swinging wider, the staff carried clear of the ground."""
    T = CLIPS["walk"]
    ph = (t / T) % 1.0
    pose = Pose()
    feet = _gait_feet(ph, T, WALK_SPEED, WALK_GAIT)
    # Body: lowest at double support (a longer stride needs the hips lower to reach), highest over the
    # planted foot; sway over the stance foot, hips turn with the legs.
    bob = -0.030 - 0.016 * math.cos(TAU * 2 * (ph - 0.03))
    sway = 0.014 * math.sin(TAU * ph + 0.35)
    pose.hips = np.array([sway, 0.018, bob - HIP_DROP["walk"]])
    pose.rot("Hips", Z, 6.5 * math.sin(TAU * ph + math.pi / 2))
    pose.rot("Hips", Y, -2.5 * math.sin(TAU * ph))
    pose.rot("Hips", X, -3.0)
    pose.rot("Spine", Z, -4.0 * math.sin(TAU * ph + math.pi / 2))
    pose.rot("Chest", Z, -3.0 * math.sin(TAU * ph + math.pi / 2))
    pose.rot("Spine", X, -2.5)
    pose.rot("Spine", Y, 1.5 * math.sin(TAU * ph))
    _breath(pose, t, T, 0.4)
    pose.rot("Neck", Z, 0.8 * math.sin(TAU * ph + math.pi / 2))
    pose.rot("Head", Z, 0.6 * math.sin(TAU * ph + math.pi / 2))
    pose.rot("Head", X, 2.5 - 1.4 * math.cos(TAU * 2 * ph))
    # Left arm swings against the left leg.
    sw = math.sin(TAU * ph)
    pose.rot("LeftUpperArm", X, -19.0 * sw + 2.0)
    pose.rot("LeftUpperArm", Y, 3.0)
    pose.rot("LeftLowerArm", X, 4.0 + 10.0 * max(-sw, 0.0))
    fk(pose)
    for s in (1, -1):
        pos, R, _ = feet[s]
        leg_ik(pose, s, pos, R)
    # The staff swings forward with the right arm, lifted clear of the ground.
    _right_hand_hold(pose, lift=0.065, sway=0.0, fwd=0.075 * -sw)
    return pose


def _right_hand_carry(pose, lift=0.0, fwd=0.0, tilt=0.0, out=0.0):
    """The run: the staff carried in the fist like a spear, its crown tilted forward by `tilt` degrees,
    the grip moved by (out, fwd, lift) from its rest place (following half the shoulder's motion)."""
    fk(pose)
    sh0 = SKEL.head["RightUpperArm"]
    sh = pose.pos["RightUpperArm"]
    grip = D.GRIP + (sh - sh0) * 0.5 + np.array([out, fwd, lift])
    hand_w = D.rot(Y, -4.0) @ D.rot(X, -tilt)
    wrist = grip - hand_w @ (D.GRIP - D.WRIST[1])
    arm_ik(pose, 1, wrist, hand_w, np.array([0.6, -0.5, -0.6]))


def pose_run(t):
    """Milestone 7's run (4.17 m/s): a flight phase between the steps, the heel kicked up behind, the knee
    driven forward, the body leaning into it, the left arm pumping at a right angle and the staff carried
    tilted forward. Her mantle and braids stream back in the run's headwind (simulate)."""
    T = CLIPS["run"]
    ph = (t / T) % 1.0
    pose = Pose()
    feet = _gait_feet(ph, T, RUN_SPEED, RUN_GAIT)
    S = RUN_GAIT["stance"]
    # Body: lowest at mid-stance (the knee gives), highest in mid-flight; a little sway, the pelvis turns
    # with the legs, the shoulders against it.
    bob = -0.042 - 0.022 * math.cos(TAU * 2 * (ph - S * 0.5))
    sway = 0.010 * math.sin(TAU * (ph - S * 0.5))
    pose.hips = np.array([sway, 0.03, bob - HIP_DROP["run"]])
    c = math.cos(TAU * ph)
    sw = math.sin(TAU * ph)
    pose.rot("Hips", Z, 7.0 * c)
    pose.rot("Hips", Y, -3.0 * math.sin(TAU * (ph - S * 0.5)))
    pose.rot("Hips", X, -7.0)
    pose.rot("Spine", X, -4.0)
    pose.rot("Chest", X, -2.0)
    pose.rot("Spine", Z, -5.0 * c)
    pose.rot("Chest", Z, -5.0 * c)
    pose.rot("UpperChest", Z, -3.0 * c)
    _breath(pose, t, T, 0.6)
    pose.rot("Neck", X, 4.0)
    pose.rot("Head", X, 4.5 - 2.0 * math.cos(TAU * 2 * ph))
    pose.rot("Neck", Z, 3.0 * c)
    pose.rot("Head", Z, 3.5 * c)
    # Left arm: bent near a right angle, pumping against the left leg.
    pose.rot("LeftShoulder", X, -3.0 * sw)
    pose.rot("LeftUpperArm", X, -34.0 * sw + 8.0)
    pose.rot("LeftUpperArm", Y, 6.0)
    pose.rot("LeftLowerArm", X, 72.0 - 10.0 * sw)
    pose.rot("LeftHand", X, 8.0)
    pose.rot("LeftFingers1", D.HAND[-1]["t"], -18.0)
    pose.rot("LeftFingers2", D.HAND[-1]["t"], -22.0)
    fk(pose)
    for s in (1, -1):
        pos, R, _ = feet[s]
        leg_ik(pose, s, pos, R)
    # The staff swings with the right arm (forward when the left arm goes back).
    _right_hand_carry(pose, lift=0.15 + 0.02 * math.cos(TAU * 2 * ph), fwd=-0.04 + 0.10 * sw, tilt=30.0 + 4.0 * sw, out=0.04)
    return pose


def pose_cast(t):
    p = Pose()
    T = CLIPS["cast"]
    # Keys: 0 rest, 0.32 gather (staff lowered, hand drawn in), 0.62 raise, 0.86 release (thrust toward
    # the target), 1.05 follow-through, 1.6 rest.
    key_t = (0.0, 0.32, 0.62, 0.86, 1.05, 1.6)

    def k(vals):
        return float(np.interp(t, key_t, vals))
    lean = k((0, -3, 4, -7, -4, 0))
    p.hips = np.array([0.0, k((0, -0.015, -0.01, 0.025, 0.02, 0.0)), k((0, -0.012, 0.004, -0.006, -0.004, 0.0))])
    p.rot("Hips", X, lean * 0.3)
    p.rot("Spine", X, lean * 0.4)
    p.rot("Chest", X, lean * 0.4)
    p.rot("UpperChest", X, k((0, 2, 5, -3, -1, 0)))
    p.rot("Chest", Z, k((0, 6, -4, -10, -6, 0)))
    p.rot("Head", X, k((0, 4, 12, -2, 0, 0)))
    p.rot("Head", Z, k((0, -4, 4, 6, 3, 0)))
    _breath(p, t, T, 0.5)
    fk(p)
    for s, P in ((1, "Right"), (-1, "Left")):
        leg_ik(p, s, SKEL.head[P + "Foot"].copy(), np.eye(3))
    # Right arm: lower the staff a touch, then lift it high and thrust the ember toward the target.
    grip0 = D.GRIP
    grip = np.array([k((grip0[0], 0.34, 0.27, 0.23, 0.25, grip0[0])),
                     k((grip0[1], 0.19, 0.22, 0.40, 0.33, grip0[1])),
                     k((grip0[2], 0.97, 1.50, 1.38, 1.25, grip0[2]))])
    tilt_fwd = k((0, -6, 6, 52, 28, 0))
    tilt_in = k((0, 0, -4, -2, -1, 0))
    hand_w = D.rot(Z, k((0, 10, 25, 20, 12, 0))) @ D.rot(Y, tilt_in) @ D.rot(X, -tilt_fwd)
    wrist = grip - hand_w @ (D.GRIP - D.WRIST[1])
    arm_ik(p, 1, wrist, hand_w, np.array([0.8, -0.3, -0.5]))
    # Left hand: drawn in to the chest, then sweeps out and forward, palm toward the target.
    w0 = D.WRIST[-1]
    wrist_l = np.array([k((w0[0], -0.12, -0.32, -0.20, -0.24, w0[0])),
                        k((w0[1], 0.13, 0.22, 0.40, 0.33, w0[1])),
                        k((w0[2], 1.17, 1.22, 1.24, 1.13, w0[2]))])
    open_ = k((0, -0.2, 0.6, 1.0, 0.7, 0))
    H = D.HAND[-1]
    bl = k((0, 0.7, 1.0, 1.0, 0.8, 0))
    tgt_f = D.norm(np.array([-0.45, 0.85, 0.25]))
    tgt_n = D.norm(np.array([0.15, 0.55, -0.25]))
    R_open = frame(tgt_f, tgt_n) @ frame(H["f"], H["n"]).T
    Rl = _slerp(np.eye(3), R_open, bl)
    arm_ik(p, -1, wrist_l, Rl, np.array([-0.7, -0.4, -0.6]))
    p.rot("LeftFingers1", D.HAND[-1]["t"], 14.0 * open_)
    p.rot("LeftFingers2", D.HAND[-1]["t"], 16.0 * open_)
    p.rot("LeftThumb1", D.HAND[-1]["n"], -10.0 * open_)
    return p


def pose_channel(t):
    T = CLIPS["channel"]
    p = Pose()
    b = math.sin(TAU * t / T)
    p.hips = np.array([0.0, 0.01, -0.012 + 0.003 * b])
    p.rot("Spine", X, 2.0)
    p.rot("UpperChest", X, 3.0 + 1.0 * b)
    p.rot("Head", X, 6.0 + 1.5 * math.sin(TAU * t / T + 0.5))
    p.rot("Chest", Z, -4.0)
    _breath(p, t, T, 0.8)
    fk(p)
    for s, P in ((1, "Right"), (-1, "Left")):
        leg_ik(p, s, SKEL.head[P + "Foot"].copy(), np.eye(3))
    grip = np.array([0.22, 0.33 + 0.01 * b, 1.33 + 0.012 * math.sin(TAU * t / T + 1.0)])
    hand_w = D.rot(Z, 18) @ D.rot(Y, -6) @ D.rot(X, -(18 + 3 * b))
    wrist = grip - hand_w @ (D.GRIP - D.WRIST[1])
    arm_ik(p, 1, wrist, hand_w, np.array([0.8, -0.3, -0.5]))
    H = D.HAND[-1]
    wrist_l = np.array([-0.21 + 0.01 * b, 0.36, 1.20 + 0.01 * math.sin(TAU * t / T + 2.0)])
    R_open = frame(D.norm(np.array([-0.35, 0.85, 0.3])), D.norm(np.array([0.1, 0.6, -0.3]))) @ frame(H["f"], H["n"]).T
    arm_ik(p, -1, wrist_l, R_open, np.array([-0.7, -0.4, -0.6]))
    p.rot("LeftFingers1", H["t"], 12.0 + 3 * b)
    p.rot("LeftFingers2", H["t"], 14.0)
    return p


def pose_wake(t):
    """M8 integration, the opening's close-up (src/intro/opening.gd plays it by the opening's clock, 66 s + t): she
    stands asleep on her staff with her head bowed and her left hand hanging; she lifts her head (1.2 s), raises her
    left hand to chest height, palm up (3.8 s), looks down into it while the leaf falls and the bud opens (6.2 s), and
    looks up (15.6 s). No looping. It ends close to idle, which takes over with a soft blend."""
    p = Pose()
    lift = ss(1.2, 4.2, t)
    rise = ss(3.8, 6.4, t)
    into_palm = ss(6.2, 7.8, t) * (1.0 - ss(15.2, 16.2, t))
    up = ss(15.6, 16.8, t)
    asleep = 1.0 - lift
    b = math.sin(TAU * t / 4.6)
    # One deep breath as she wakes.
    gasp = ss(1.4, 2.8, t) * (1.0 - ss(2.8, 5.0, t))
    # (+X tips a bone back: forward and down is negative.)
    p.hips = np.array([0.0, 0.0, -0.004 - 0.02 * asleep + 0.002 * b])
    p.rot("Spine", X, -1.0 - 4.0 * asleep)
    p.rot("Chest", X, -1.0 * asleep)
    p.rot("UpperChest", X, -0.8 - 5.0 * asleep + 3.5 * gasp - 2.0 * into_palm)
    p.rot("Neck", X, -9.0 * asleep - 3.0 * into_palm + 5.0 * up)
    p.rot("Head", X, -19.0 * asleep - 16.0 * into_palm + 14.0 * up + 0.8 * math.sin(TAU * t / 6.1))
    p.rot("Head", Z, 7.0 * into_palm + 1.2 * asleep)
    p.rot("Head", Y, 3.0 * asleep - 2.0 * into_palm)
    p.rot("Chest", Z, 3.0 * rise - 3.0 * up)
    _breath(p, t, 4.6, 0.9 + 0.8 * gasp)
    fk(p)
    _plant_feet(p)
    _right_hand_hold(p, lift=0.0, sway=0.6 * b)
    # The left hand: up from her side to before her chest, palm up, fingers forward and a little in.
    H = D.HAND[-1]
    w0 = D.WRIST[-1]
    w1 = np.array([-0.135, 0.275, 1.235 + 0.004 * b - 0.04 * up])
    bow = np.array([-0.05, 0.03, 0.0]) * math.sin(math.pi * rise)  # the hand comes up in a soft curve
    wrist_l = w0 + (w1 - w0) * rise + bow
    R_up = frame(D.norm(np.array([0.3, 0.95, 0.1])), np.array([0.0, 0.0, 1.0])) @ frame(H["f"], H["n"]).T
    arm_ik(p, -1, wrist_l, _slerp(np.eye(3), R_up, rise), np.array([-0.75, -0.45, -0.5]))
    p.rot("LeftFingers1", H["t"], 6.0 * asleep + 13.0 * rise + 1.0 * b)
    p.rot("LeftFingers2", H["t"], 14.0 * rise)
    p.rot("LeftThumb1", H["n"], -8.0 * rise)
    return p


def _slerp(Ra, Rb, t):
    Rrel = Ra.T @ Rb
    ang = math.acos(np.clip((np.trace(Rrel) - 1) / 2, -1, 1))
    if ang < 1e-6:
        return Ra
    axis = np.array([Rrel[2, 1] - Rrel[1, 2], Rrel[0, 2] - Rrel[2, 0], Rrel[1, 0] - Rrel[0, 1]])
    axis /= 2 * math.sin(ang)
    return Ra @ D.rot(axis, math.degrees(ang * t))


# --- Secondary motion -------------------------------------------------------------------------

class Chain:
    def __init__(self, bones, ref, k, c, drag=0.0, collide=None, ref_split=None):
        self.bones = bones            # chain bones, root first
        self.ref = ref                # bone whose motion the chain's rest shape follows
        self.k, self.c = k, c
        self.drag = drag
        self.collide = collide
        self.ref_split = ref_split    # (index, bone): joints from index on follow another bone


def chains():
    out = []
    for k in range(SKIRT_CHAINS):
        out.append(Chain([f"Skirt{k}_{j}" for j in (1, 2, 3)], "Hips", 70.0, 11.0, drag=0.25, collide="legs"))
    for k in range(len(MANTLE_PHI)):
        out.append(Chain([f"Mantle{k}_{j}" for j in (1, 2, 3)], "UpperChest", 26.0, 5.0, drag=0.6, collide="back"))
    out.append(Chain(["Hood"], "UpperChest", 50.0, 7.0, drag=0.3))
    out.append(Chain(["HoodCharm"], "Hood", 20.0, 2.4, drag=0.15, collide="back"))
    out.append(Chain(["SashEnd1", "SashEnd2"], "Hips", 30.0, 5.0, drag=0.3, collide="legs"))
    for tag in "LR":
        out.append(Chain([f"Braid{tag}{j}" for j in range(1, 6)], "Head", 45.0, 7.5, drag=0.15, collide="chest",
                         ref_split=(2, "UpperChest")))
    out.append(Chain(["StaffCharm"], "Staff", 18.0, 2.2, drag=0.1))
    return out


def _collide(kind, x, pose):
    if kind == "legs":
        for s, P in ((1, "Right"), (-1, "Left")):
            # M8: the thigh close to the real leg (the old 0.125 m blew the robes up into a balloon at the knees); the shin
            # wider, so a leg swinging forward stays under the cloth.
            for a_b, b_b, r in ((P + "UpperLeg", P + "LowerLeg", 0.098), (P + "LowerLeg", P + "Foot", 0.098)):
                a = pose.pos[a_b]
                b = pose.pos[b_b]
                ab = b - a
                t = np.clip(((x - a) @ ab) / (ab @ ab), 0, 1)
                c = a + np.outer(t, ab)
                d = x - c
                dist = np.linalg.norm(d, axis=1)
                push = np.maximum(r - dist, 0.0)
                x = x + d / np.maximum(dist, 1e-6)[:, None] * push[:, None]
    elif kind in ("back", "chest"):
        # Against the body volume (a voxel grid of the field), in the chest's rest frame.
        Dw = pose.world["UpperChest"]
        o = pose.pos["UpperChest"]
        o0 = SKEL.head["UpperChest"]
        local = (x - o) @ Dw + o0
        clearance = 0.022 if kind == "back" else 0.019
        grid = _field(kind)
        val, g = grid.sample(local)
        need = clearance - val
        if (need > 0).any():
            g /= np.maximum(np.linalg.norm(g, axis=1, keepdims=True), 1e-9)
            local = local + g * np.maximum(need, 0)[:, None]
            x = (local - o0) @ Dw.T + o
    return x


def _seg_closest(p1, q1, p2, q2):
    """Parameters (s, t) of the closest points between segments p1-q1 and p2-q2."""
    d1, d2, r = q1 - p1, q2 - p2, p1 - p2
    a, e, f = d1 @ d1, d2 @ d2, d2 @ r
    c, b = d1 @ r, d1 @ d2
    den = a * e - b * b
    s = float(np.clip((b * f - c * e) / den, 0, 1)) if den > 1e-12 else 0.0
    t = (b * s + f) / e
    if t < 0:
        t, s = 0.0, float(np.clip(-c / a, 0, 1))
    elif t > 1:
        t, s = 1.0, float(np.clip((b - c) / a, 0, 1))
    return s, t


def _collide_segments(x, pose):
    """Pushes a skirt chain's segments (not only its joints) out of the legs, so a knee swinging
    forward between two joints can't cut through the cloth. x[0] (the root) stays put."""
    for P in ("Right", "Left"):
        for a_b, b_b, r in ((P + "UpperLeg", P + "LowerLeg", 0.094), (P + "LowerLeg", P + "Foot", 0.094)):
            A, B = pose.pos[a_b], pose.pos[b_b]
            for j in range(len(x) - 1):
                s, t = _seg_closest(x[j], x[j + 1], A, B)
                pc = x[j] + (x[j + 1] - x[j]) * s
                d = pc - (A + (B - A) * t)
                dist = np.linalg.norm(d)
                if dist >= r or dist < 1e-9:
                    continue
                push = d / dist * (r - dist)
                wa = (1.0 - s) if j > 0 else 0.0
                wb = s
                norm = max(wa * wa + wb * wb, 0.09)
                if j > 0:
                    x[j] = x[j] + push * wa / norm
                x[j + 1] = x[j + 1] + push * wb / norm
    return x


class Field:
    """A signed distance field sampled on a grid, with trilinear lookups and gradients."""

    def __init__(self, fn, lo, hi, h):
        self.lo = np.asarray(lo, float)
        self.h = h
        n = np.ceil((np.asarray(hi) - self.lo) / h).astype(int) + 1
        self.n = n
        axes = [self.lo[i] + np.arange(n[i]) * h for i in range(3)]
        g = np.stack(np.meshgrid(*axes, indexing="ij"), -1).reshape(-1, 3)
        self.d = np.concatenate([fn(g[i:i + 100000]) for i in range(0, len(g), 100000)]).reshape(n)
        self.grad = np.stack(np.gradient(self.d, h), -1)

    def sample(self, p):
        f = (p - self.lo) / self.h
        f = np.clip(f, 0, self.n - 1.001)
        i = np.floor(f).astype(int)
        t = f - i
        val = np.zeros(len(p))
        gr = np.zeros((len(p), 3))
        for dx in (0, 1):
            for dy in (0, 1):
                for dz in (0, 1):
                    w = (t[:, 0] if dx else 1 - t[:, 0]) * (t[:, 1] if dy else 1 - t[:, 1]) * (t[:, 2] if dz else 1 - t[:, 2])
                    ix, iy, iz = i[:, 0] + dx, i[:, 1] + dy, i[:, 2] + dz
                    val += w * self.d[ix, iy, iz]
                    gr += w[:, None] * self.grad[ix, iy, iz]
        return val, gr


_FIELDS = {}


def _field(kind):
    if kind not in _FIELDS:
        if kind == "back":
            _FIELDS[kind] = Field(S.o_raw, (-0.36, -0.36, 0.25), (0.36, 0.30, 1.55), 0.012)
        else:
            _FIELDS[kind] = Field(lambda q: np.minimum(S.o_raw(q), S.sd_head(q)), (-0.25, -0.2, 0.85), (0.25, 0.26, 1.75), 0.008)
    return _FIELDS[kind]


def _leg_samples(pose):
    """Points along both legs and feet (posed): the thigh's lower half, the shin, the ankle and the toes."""
    pts = []
    for P in ("Right", "Left"):
        hip, knee, ankle, ball = (pose.pos[P + b] for b in ("UpperLeg", "LowerLeg", "Foot", "Toes"))
        for a, b, n in ((hip, knee, 6), (knee, ankle, 10), (ankle, ball, 3)):
            for t in np.linspace(0.0, 1.0, n, endpoint=False):
                pts.append(a + (b - a) * t)
        pts.append(ball)
    return np.array(pts)


def _write_chain_bones(ch, x, pose):
    """Bone rotations from a chain's joints (the bones keep their lengths)."""
    sk = SKEL
    for j, b in enumerate(ch.bones):
        par = sk.parent[b]
        pw = pose.world[par]
        rest_dir = sk.tail[b] - sk.head[b]
        cur = pw @ rest_dir
        want = x[j + 1] - x[j]
        Dw = rot_between(cur, want) @ pw
        pose.d[b] = pw.T @ Dw
        pose.world[b] = Dw
        pose.pos[b] = x[j]


def _skirt_ring(state, chs, pose, margin=0.062):
    """M8: the skirt's chains collide one by one, but the cloth is the surface BETWEEN them, and a shin slips between two
    chains 10 cm apart. So at each height the chains are also treated as a ring around the body, and the ring is opened
    wherever a leg would leave it: every leg point near that height must stay inside it by `margin`."""
    skirt = [ch for ch in chs if ch.bones[0].startswith("Skirt")]
    n = len(skirt)
    legs = _leg_samples(pose)
    c = pose.pos["Hips"][:2] + np.array([0.0, S.AXIS_Y])
    step = TAU / n
    X = [state[ch.bones[0]][0] for ch in skirt]
    changed = False
    for level in (1, 2, 3):
        P = np.array([x[level] for x in X])
        rel = P[:, :2] - c
        rho = np.linalg.norm(rel, axis=1)
        unit = rel / np.maximum(rho, 1e-6)[:, None]
        rho2 = rho.copy()
        z = P[:, 2].mean()
        near = legs[np.abs(legs[:, 2] - z) < 0.12]
        for q in near:
            r_ = q[:2] - c
            rl = np.linalg.norm(r_)
            ph = math.atan2(r_[0], r_[1]) % TAU
            k0 = int(ph / step) % n
            k1 = (k0 + 1) % n
            t = ph / step - int(ph / step)
            need = rl + margin - (rho2[k0] * (1 - t) + rho2[k1] * t)
            if need > 0.0:
                rho2[k0] += need
                rho2[k1] += need
                rho2[(k0 - 1) % n] += need * 0.45
                rho2[(k1 + 1) % n] += need * 0.45
        if (rho2 > rho + 1e-5).any():
            changed = True
            P[:, :2] = c + unit * rho2[:, None]
            for k in range(n):
                X[k][level] = P[k]
    if not changed:
        return
    for ch, x in zip(skirt, X):
        # Keep the chain's lengths, top to bottom.
        rest = np.array([SKEL.head[b] for b in ch.bones] + [SKEL.tail[ch.bones[-1]]])
        lens = np.linalg.norm(np.diff(rest, axis=0), axis=1)
        for j in range(1, len(x)):
            d = x[j] - x[j - 1]
            x[j] = x[j - 1] + d / max(np.linalg.norm(d), 1e-9) * lens[j - 1]
        _write_chain_bones(ch, x, pose)


def simulate(clip_fn, duration, loops, fps=FPS, substeps=8, wind_dir=None):
    """Runs the base clip `loops` times with simulated chains; returns the poses of the last run."""
    nframes = int(round(duration * fps))
    chs = chains()
    sk = SKEL
    # Rest joint positions per chain (heads then the last tail).
    rest_j = {}
    for ch in chs:
        rest_j[ch.bones[0]] = np.array([sk.head[b] for b in ch.bones] + [sk.tail[ch.bones[-1]]])
    state = {}
    out = []
    dt = 1.0 / (fps * substeps)
    total = nframes * loops
    prev_pose = None
    for fi in range(total if loops > 1 else nframes + 1):
        t = (fi % nframes) / fps if loops > 1 else fi / fps
        pose = clip_fn(min(t, duration))
        fk(pose)
        for ch in chs:
            key = ch.bones[0]
            rj = rest_j[key]

            def target_of(ps):
                ref = ps.world[ch.ref]
                o = ps.pos[ch.ref]
                o0 = sk.head[ch.ref]
                tg = (rj - o0) @ ref.T + o
                if ch.ref_split:
                    i0, b2 = ch.ref_split
                    r2, p2, q2 = ps.world[b2], ps.pos[b2], sk.head[b2]
                    tg2 = (rj - q2) @ r2.T + p2
                    w = np.clip((np.arange(len(rj)) - (i0 - 1)) / 1.5, 0, 1)[:, None]
                    tg = tg * (1 - w) + tg2 * w
                return tg
            tgt = target_of(pose)
            root = pose.pos[ch.bones[0]]
            if key not in state:
                state[key] = [tgt.copy(), np.zeros_like(tgt)]
            x, vel = state[key]
            prev_tgt = target_of(prev_pose) if prev_pose is not None else tgt
            lens = np.linalg.norm(np.diff(rj, axis=0), axis=1)
            for sub in range(substeps):
                a = (sub + 1) / substeps
                tg = prev_tgt * (1 - a) + tgt * a
                acc = ch.k * (tg - x) - ch.c * vel
                if wind_dir is not None:
                    acc += (wind_dir(t) if callable(wind_dir) else wind_dir) * ch.drag * 4.0
                vel = vel + acc * dt
                x = x + vel * dt
                x[0] = root
                # Keep the segment lengths.
                for j in range(1, len(x)):
                    d = x[j] - x[j - 1]
                    x[j] = x[j - 1] + d / max(np.linalg.norm(d), 1e-9) * lens[j - 1]
                if ch.collide:
                    x[1:] = _collide(ch.collide, x[1:], pose)
                    if ch.collide == "legs":
                        x = _collide_segments(x, pose)
            vel[0] = 0
            state[key] = [x, vel]
            # Bone rotations from the simulated joints.
            _write_chain_bones(ch, x, pose)
        _skirt_ring(state, chs, pose)
        prev_pose = pose
        out.append(pose)
    if loops > 1:
        # The last cycle, closed with a copy of its first frame (Godot loops linearly).
        last = out[-nframes:]
        return last + [last[0]]
    return out[:nframes + 1]


def gusts(period, n):
    """A breeze from her front left that rises and falls n times per clip (so the loop closes)."""
    base = np.array([0.30, -0.55, 0.04])

    def wind(t):
        u = TAU * t / period
        return base * (0.45 + 0.35 * math.sin(u * n) + 0.2 * math.sin(u * n * 2 + 1.3))
    return wind


def animate(rig):
    import bpy
    scene = bpy.context.scene
    scene.render.fps = FPS
    rig.animation_data_create()
    specs = {
        "idle": (lambda t: pose_idle(t), 3, gusts(CLIPS["idle"], 2)),
        "look": (lambda t: pose_idle(t, look=True), 3, gusts(CLIPS["look"], 3)),
        "walk": (pose_walk, 5, np.array([0.0, -1.0, 0.0]) * 1.3),
        "run": (pose_run, 7, np.array([0.0, -1.0, 0.05]) * 2.6),
        "cast": (pose_cast, 1, None),
        "channel": (pose_channel, 4, np.array([0.0, -0.3, 0.2])),
        "wake": (pose_wake, 1, None),
    }
    for name, (fn, loops, wind) in specs.items():
        poses = simulate(fn, CLIPS[name], loops, wind_dir=wind)
        write_action(rig, name, poses)
        print(f"  anim {name}: {len(poses)} frames")
    rig.animation_data.action = bpy.data.actions["idle"]
    rig.animation_data.action_slot = bpy.data.actions["idle"].slots[0]


def write_action(rig, name, poses):
    import bpy
    act = bpy.data.actions.get(name) or bpy.data.actions.new(name)
    act.use_fake_user = True
    # Blender 4.4+ keeps F-curves in a slot's channel bag (Action.fcurves is gone in 5.x).
    slot = act.slots[0] if len(act.slots) else act.slots.new("OBJECT", rig.name)
    layer = act.layers[0] if len(act.layers) else act.layers.new("Layer")
    strip = layer.strips[0] if len(layer.strips) else layer.strips.new(type="KEYFRAME")
    bag = strip.channelbag(slot, ensure=True)
    rig.animation_data.action = act
    rig.animation_data.action_slot = slot
    sk = SKEL
    n = len(poses)
    frames = np.arange(n, dtype=float) + 1.0
    for b in sk.names:
        R0 = sk.rest[b]
        qs = np.zeros((n, 4))
        prev = None
        for i, pose in enumerate(poses):
            d = pose.d.get(b, np.eye(3))
            L = R0.T @ d @ R0
            q = _quat(L)
            if prev is not None and np.dot(q, prev) < 0:
                q = -q
            qs[i] = q
            prev = q
        path = f'pose.bones["{b}"].rotation_quaternion'
        for k in range(4):
            fc = _new_fcurve(bag, path, k, b)
            fc.keyframe_points.add(n)
            fc.keyframe_points.foreach_set("co", np.stack([frames, qs[:, k]], 1).ravel())
            for kp in fc.keyframe_points:
                kp.interpolation = "LINEAR"
        if b == "Hips":
            locs = np.array([R0.T @ pose.hips for pose in poses])
            path = f'pose.bones["{b}"].location'
            for k in range(3):
                fc = _new_fcurve(bag, path, k, b)
                fc.keyframe_points.add(n)
                fc.keyframe_points.foreach_set("co", np.stack([frames, locs[:, k]], 1).ravel())
                for kp in fc.keyframe_points:
                    kp.interpolation = "LINEAR"
    act.use_frame_range = True
    act.frame_start = 1
    act.frame_end = n


def _new_fcurve(bag, path, index, group):
    """An F-curve in a channel bag (Blender 5.x takes the group's name; 4.5 wants the group set afterwards)."""
    try:
        return bag.fcurves.new(path, index=index, group_name=group)
    except TypeError:
        fc = bag.fcurves.new(path, index=index)
        grp = bag.groups.get(group) or bag.groups.new(group)
        fc.group = grp
        return fc


def _quat(m):
    tr = m[0, 0] + m[1, 1] + m[2, 2]
    if tr > 0:
        s = math.sqrt(tr + 1.0) * 2
        return np.array([0.25 * s, (m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s])
    if m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = math.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2
        return np.array([(m[2, 1] - m[1, 2]) / s, 0.25 * s, (m[0, 1] + m[1, 0]) / s, (m[0, 2] + m[2, 0]) / s])
    if m[1, 1] > m[2, 2]:
        s = math.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2
        return np.array([(m[0, 2] - m[2, 0]) / s, (m[0, 1] + m[1, 0]) / s, 0.25 * s, (m[1, 2] + m[2, 1]) / s])
    s = math.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2
    return np.array([(m[1, 0] - m[0, 1]) / s, (m[0, 2] + m[2, 0]) / s, (m[1, 2] + m[2, 1]) / s, 0.25 * s])


def export(path, rig, body):
    import os

    import bpy
    os.makedirs(os.path.dirname(path), exist_ok=True)
    bpy.ops.object.select_all(action="DESELECT")
    rig.select_set(True)
    body.select_set(True)
    bpy.context.view_layer.objects.active = rig
    rig.animation_data.action = bpy.data.actions["idle"]
    rig.animation_data.action_slot = bpy.data.actions["idle"].slots[0]
    bpy.context.scene.frame_set(1)
    bpy.ops.export_scene.gltf(
        filepath=path, export_format="GLB", use_selection=True, export_yup=True, export_apply=False,
        export_skins=True, export_animations=True, export_animation_mode="ACTIONS", export_def_bones=False,
        export_texcoords=True, export_normals=True, export_tangents=True, export_vertex_color="ACTIVE",
        export_all_vertex_colors=False, export_force_sampling=True, export_frame_range=False,
        export_optimize_animation_size=False, export_materials="EXPORT", export_image_format="NONE",
        export_reset_pose_bones=True, export_rest_position_armature=True, export_extras=False,
        export_anim_slide_to_zero=True)
    print("exported", path)
