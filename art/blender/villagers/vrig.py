"""Villager skeleton, forward kinematics and two-bone IK (plain numpy, no bpy).

Blender coordinates: Z up, the character faces -Y, its left is +X. Every bone's rest orientation is the
identity (world aligned), so a bone's local rotation is a rotation about its head in the parent's posed
frame, and skinning is  v' = W[b] @ (v - rest[b]) + H[b].

Rotation helper R(pitch, roll, yaw), degrees:
  pitch (about X)  positive tips +Z toward the front (-Y): bend forward. For a limb hanging down
                   (pointing -Z) positive pitch swings it BACK, so forward swings are negative.
  roll  (about Y)  positive tips +Z toward +X (the character's left).
  yaw   (about Z)  positive turns the front toward +X: a turn to the left.

Hands have two-segment fingers and a thumb (HAND_POSES, set per frame through Pose.hands).
"""
import math

import numpy as np

I3 = np.eye(3)


def rx(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[1, 0, 0], [0, c, -s], [0, s, c]])


def ry(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, 0, s], [0, 1, 0], [-s, 0, c]])


def rz(a):
    c, s = math.cos(a), math.sin(a)
    return np.array([[c, -s, 0], [s, c, 0], [0, 0, 1]])


def R(pitch=0.0, roll=0.0, yaw=0.0):
    r = math.radians
    return rz(r(yaw)) @ ry(r(roll)) @ rx(r(pitch))


def axis_angle(axis, ang):
    a = np.asarray(axis, float)
    n = np.linalg.norm(a)
    if n < 1e-12 or abs(ang) < 1e-12:
        return I3.copy()
    x, y, z = a / n
    c, s = math.cos(ang), math.sin(ang)
    C = 1 - c
    return np.array([[c + x * x * C, x * y * C - z * s, x * z * C + y * s],
                     [y * x * C + z * s, c + y * y * C, y * z * C - x * s],
                     [z * x * C - y * s, z * y * C + x * s, c + z * z * C]])


def norm(v):
    v = np.asarray(v, float)
    n = np.linalg.norm(v)
    return v / n if n > 1e-12 else v


def frame(d, pole):
    """Orthonormal basis with x = d and y = pole made perpendicular to d (columns)."""
    x = norm(d)
    y = np.asarray(pole, float) - np.dot(pole, x) * x
    if np.linalg.norm(y) < 1e-8:
        y = np.cross(x, [0.0, 0.0, 1.0]) if abs(x[2]) < 0.9 else np.cross(x, [1.0, 0.0, 0.0])
    y = norm(y)
    z = np.cross(x, y)
    return np.stack([x, y, z], axis=1)


def aim(rest_dir, rest_pole, new_dir, new_pole):
    """World rotation that turns a bone from (rest_dir, rest_pole) to (new_dir, new_pole)."""
    return frame(new_dir, new_pole) @ frame(rest_dir, rest_pole).T


def arc(a, b):
    """The smallest rotation taking unit vector a to unit vector b."""
    v = np.cross(a, b)
    c = float(np.dot(a, b))
    if c < -0.9999:
        return axis_angle(np.cross(a, [1.0, 0.0, 0.0]) if abs(a[0]) < 0.9 else np.cross(a, [0.0, 1.0, 0.0]), math.pi)
    vx = np.array([[0, -v[2], v[1]], [v[2], 0, -v[0]], [-v[1], v[0], 0]])
    return I3 + vx + vx @ vx / (1.0 + c)


def lerp(a, b, t):
    return a + (b - a) * t


def smooth(x):
    x = min(max(x, 0.0), 1.0)
    return x * x * (3 - 2 * x)


def smoothstep(e0, e1, x):
    return smooth((x - e0) / (e1 - e0)) if e1 != e0 else float(x >= e0)


# ------------------------------------------------------------------------------------- skeleton

BONES = [
    # name, parent
    ("root", None),
    ("pelvis", "root"),
    ("spine", "pelvis"),
    ("chest", "spine"),
    ("neck", "chest"),
    ("head", "neck"),
    ("clav_L", "chest"), ("arm_L", "clav_L"), ("fore_L", "arm_L"), ("hand_L", "fore_L"),
    ("clav_R", "chest"), ("arm_R", "clav_R"), ("fore_R", "arm_R"), ("hand_R", "fore_R"),
    ("thigh_L", "pelvis"), ("shin_L", "thigh_L"), ("foot_L", "shin_L"),
    ("thigh_R", "pelvis"), ("shin_R", "thigh_R"), ("foot_R", "shin_R"),
    ("braid1", "head"), ("braid2", "braid1"), ("braid3", "braid2"),
]
# fingers: thumb, index, middle, ring, pinky, two segments each (the second covers both outer phalanges)
FINGERS = ("thumb", "index", "mid", "ring", "pinky")
for _s in "LR":
    for _f in FINGERS:
        BONES += [(f"{_f}1_{_s}", "hand_" + _s), (f"{_f}2_{_s}", f"{_f}1_{_s}")]
BONES += [
    # props: free bones whose world transform the clip sets directly
    ("axe", None), ("hoe", None), ("load", None), ("staff", None),
    # Milestone 6: the builder's mallet and the stake it drives (build), a pole or thatch bundle (carry_pole)
    ("mallet", None), ("stake", None), ("pole", None),
]
NAMES = [b[0] for b in BONES]
IDX = {n: i for i, n in enumerate(NAMES)}
PARENT = [IDX[p] if p else -1 for _, p in BONES]
PROPS = ("axe", "hoe", "load", "staff", "mallet", "stake", "pole")

LIMBS = {
    "arm_L": ("arm_L", "fore_L", "hand_L"),
    "arm_R": ("arm_R", "fore_R", "hand_R"),
    "leg_L": ("thigh_L", "shin_L", "foot_L"),
    "leg_R": ("thigh_R", "shin_R", "foot_R"),
}


class Skeleton:
    """Rest joint positions from a proportions dict (see vbody.VARIANTS).

    joints (Meshy villagers, meshy_villager.py): body joint positions measured on a model ({bone name: xyz}) that
    replace the ones the proportions give; the hands, braid and props are laid out from them. mitten: the model's
    four fingers are one piece (Meshy), so they curl together (apply_hands)."""

    def __init__(self, P, joints=None, mitten=False):
        self.P = P
        self.mitten = mitten
        rest = {}
        hip_z = P["leg"]
        pel_z = hip_z + P["pelvis_up"]
        sh_z = pel_z + P["torso"]
        rest["root"] = (0, 0, 0)
        rest["pelvis"] = (0, 0, pel_z)
        rest["spine"] = (0, 0.005, pel_z + P["torso"] * 0.26)
        rest["chest"] = (0, 0.005, pel_z + P["torso"] * 0.62)
        rest["neck"] = (0, 0.012, sh_z + 0.01)
        rest["head"] = (0, 0.005, sh_z + P["neck"] + 0.02)
        for s, sx in (("L", 1), ("R", -1)):
            sw = P["shoulder_w"]
            rest["clav_" + s] = (sx * 0.035, 0.0, sh_z - 0.03)
            sh = np.array([sx * sw, 0.008, sh_z - 0.045])
            out = math.radians(P.get("arm_out", 9.0))
            d = np.array([sx * math.sin(out), 0.0, -math.cos(out)])
            el = sh + d * P["upper_arm"] + np.array([0, 0.012, 0])
            wr = el + d * P["forearm"] + np.array([0, -0.022, 0])
            rest["arm_" + s] = tuple(sh)
            rest["fore_" + s] = tuple(el)
            rest["hand_" + s] = tuple(wr)
            hx = sx * P["hip_w"]
            ankle_z = P["ankle_h"]
            rest["thigh_" + s] = (hx, 0.0, hip_z)
            rest["shin_" + s] = (hx * 1.04, -0.012, ankle_z + (hip_z - ankle_z) * 0.47)
            rest["foot_" + s] = (hx * 1.08, 0.012, ankle_z)
        for name, pos in (joints or {}).items():
            rest[name] = tuple(float(x) for x in pos)
        # hands: d runs from the wrist to the knuckles, f toward the thumb (front), n out of the palm
        # (toward the body when the arm hangs); fingers fan along f, curl toward n
        self.hand_d, self.hand_f, self.hand_n, self.grip_off, self.finger_len = {}, {}, {}, {}, {}
        L = P["hand"]
        pw = L * 0.5  # palm width
        self.palm_w = pw
        for s, sx in (("L", 1), ("R", -1)):
            wr = np.array(rest["hand_" + s])
            d = norm(wr - np.array(rest["fore_" + s]))
            f = np.array([0.0, -1.0, 0.0])
            f = norm(f - np.dot(f, d) * d)
            n = np.cross(d, f) * sx
            if np.dot(n, [-sx, 0, 0]) < 0:
                n = -n
            self.hand_d[s], self.hand_f[s], self.hand_n[s] = d, f, n
            knuck = wr + d * L * 0.47
            for name, across, back, ln in (("index", 0.37, 0.0, 0.43), ("mid", 0.12, -0.02, 0.47),
                                           ("ring", -0.13, 0.0, 0.44), ("pinky", -0.36, 0.05, 0.35)):
                base = knuck + f * pw * across - d * L * back + n * pw * 0.02
                rest[f"{name}1_{s}"] = tuple(base)
                rest[f"{name}2_{s}"] = tuple(base + d * L * ln * 0.52)
                self.finger_len[(name, s)] = (L * ln * 0.52, L * ln * 0.48)
            td = norm(d * 0.72 + f * 0.6 + n * 0.3)
            tb = wr + d * L * 0.12 + f * pw * 0.3 + n * pw * 0.12
            rest["thumb1_" + s] = tuple(tb)
            rest["thumb2_" + s] = tuple(tb + td * L * 0.27)
            self.finger_len[("thumb", s)] = (L * 0.27, L * 0.22)
            self.thumb_d = getattr(self, "thumb_d", {})
            self.thumb_d[s] = td
            # centre of a closed grip (where a tool haft passes through the curled fingers)
            self.grip_off[s] = d * L * 0.46 + n * L * 0.19
        hd = np.array(rest["head"])
        rest["braid1"] = tuple(hd + np.array([0, P["head_d"] * 0.52, P["head"] * 0.18]))
        rest["braid2"] = tuple(np.array(rest["braid1"]) + np.array([0, 0.03, -P["braid_len"] / 3]))
        rest["braid3"] = tuple(np.array(rest["braid2"]) + np.array([0, 0.0, -P["braid_len"] / 3]))
        rest["axe"] = rest["hand_R"]
        rest["hoe"] = rest["hand_R"]
        rest["load"] = (0, 0, sh_z + P["neck"] + P["head"] + 0.03)
        rest["staff"] = rest["hand_R"]
        rest["mallet"] = rest["hand_R"]
        rest["stake"] = (0.0, -0.5, 0.0)
        rest["pole"] = tuple(np.array(rest["arm_R"]) + np.array([0.03, 0.0, 0.06]))
        self.rest = np.array([rest[n] for n in NAMES], float)
        self.len = {}
        for limb, (a, b, c) in LIMBS.items():
            self.len[limb] = (np.linalg.norm(self.rest[IDX[b]] - self.rest[IDX[a]]),
                              np.linalg.norm(self.rest[IDX[c]] - self.rest[IDX[b]]))

    def r(self, name):
        return self.rest[IDX[name]]

    def baby_anchor(self):
        """Rest position of a baby carried in a sling on the chest (vbody builds it, vanims supports it)."""
        P = self.P
        sp, ch = self.r("spine"), self.r("chest")
        return np.array([0.035, sp[1] - P["chest_d"] - 0.085, sp[2] + (ch[2] - sp[2]) * 0.62])


# ------------------------------------------------------------------------------------- hand poses
# Per finger (index, mid, ring, pinky): curl of the first and second segment and spread (degrees);
# thumb: opposition (across the palm), curl 1, curl 2.
HAND_POSES = {
    "relaxed": dict(c1=(14, 20, 26, 30), c2=(16, 22, 28, 32), sp=(4, 1, -2, -6), th=(18, 6, 10)),
    "grip": dict(c1=(72, 80, 84, 86), c2=(78, 86, 88, 90), sp=(0, 0, -1, -3), th=(58, 22, 30)),
    "fist": dict(c1=(90, 92, 94, 95), c2=(100, 100, 100, 100), sp=(0, 0, 0, -2), th=(62, 34, 44)),
    "open": dict(c1=(2, 0, 2, 4), c2=(2, 2, 4, 6), sp=(11, 3, -5, -15), th=(-18, 0, 4)),
    "flat": dict(c1=(4, 4, 4, 5), c2=(4, 4, 4, 5), sp=(3, 1, -1, -3), th=(4, 0, 2)),
    "cup": dict(c1=(26, 28, 30, 32), c2=(22, 24, 26, 28), sp=(3, 1, -1, -3), th=(26, 8, 10)),
    "point": dict(c1=(2, 84, 88, 90), c2=(2, 94, 96, 98), sp=(4, 0, -1, -3), th=(50, 26, 36)),
    "hold": dict(c1=(42, 48, 52, 56), c2=(38, 44, 48, 52), sp=(2, 0, -2, -4), th=(36, 12, 18)),
    "hook": dict(c1=(10, 14, 18, 22), c2=(62, 66, 70, 72), sp=(0, 0, -1, -2), th=(-10, 4, 6)),
}


def hand_vec(name):
    h = HAND_POSES[name]
    return np.array(list(h["c1"]) + list(h["c2"]) + list(h["sp"]) + list(h["th"]), float)


def hand_mix(a, b, t):
    """Blend between two hand poses (names or vectors)."""
    va = hand_vec(a) if isinstance(a, str) else np.asarray(a, float)
    vb = hand_vec(b) if isinstance(b, str) else np.asarray(b, float)
    return va + (vb - va) * min(max(t, 0.0), 1.0)


def apply_hands(skel, pose):
    """Turns pose.hands (side -> pose name or vector) into finger bone rotations."""
    for s in "LR":
        spec = pose.hands.get(s, "relaxed")
        v = hand_vec(spec) if isinstance(spec, str) else np.asarray(spec, float)
        c1, c2, sp, th = v[0:4], v[4:8], v[8:12], v[12:15]
        if getattr(skel, "mitten", False):
            # one piece: the four fingers bend together at the knuckle, never spread (webbing would show), and only
            # to a hook round a haft: Meshy's low-poly mittens folded into a fist crumple like paper (2026-11-07)
            c1, c2, sp = np.full(4, min(c1.mean() * 0.45, 40.0)), np.full(4, min(c2.mean() * 0.35, 32.0)), np.zeros(4)
            th = np.array([th[0] * 0.5, th[1] * 0.4, th[2] * 0.4])
        d, f, n = skel.hand_d[s], skel.hand_f[s], skel.hand_n[s]
        curl_ax = norm(np.cross(d, n))
        for k, name in enumerate(("index", "mid", "ring", "pinky")):
            pose.local.setdefault(f"{name}1_{s}", axis_angle(n, math.radians(sp[k])) @ axis_angle(curl_ax, math.radians(c1[k])))
            pose.local.setdefault(f"{name}2_{s}", axis_angle(curl_ax, math.radians(c2[k])))
        td = skel.thumb_d[s]
        t_ax = norm(np.cross(td, n))
        opp_ax = norm(np.cross(f, n))
        pose.local.setdefault("thumb1_" + s, axis_angle(opp_ax, math.radians(th[0])) @ axis_angle(t_ax, math.radians(th[1])))
        pose.local.setdefault("thumb2_" + s, axis_angle(t_ax, math.radians(th[2])))


class Pose:
    """What a clip returns for one frame.

    root_t / root_yaw: whole-body offset (in place animation; yaw in degrees).
    local[bone]: local rotation (3x3). ik[limb]: (target, pole) world points/vectors, or a callable
    taking the partially solved skeleton (world rotations W, heads H) and returning them.
    world[bone]: world rotation override (3x3 or callable). props[name]: (R, p, visible) or callable.
    """

    def __init__(self):
        self.root_t = np.zeros(3)
        self.root_yaw = 0.0
        self.local = {}
        self.ik = {}
        self.world = {}
        self.props = {}
        self.hands = {}  # side -> HAND_POSES name or hand_vec (default relaxed)


class Solved:
    def __init__(self, n):
        self.W = np.tile(I3, (n, 1, 1))
        self.H = np.zeros((n, 3))
        self.vis = {p: False for p in PROPS}

    def pt(self, bone, offset):
        """World position of a point given in the bone's rest-aligned frame relative to its head."""
        b = IDX[bone]
        return self.H[b] + self.W[b] @ np.asarray(offset, float)


def two_bone(A, T, l1, l2, pole):
    """Knee / elbow position for a chain from A toward T, bending toward `pole`."""
    d_vec = T - A
    d = np.linalg.norm(d_vec)
    d = min(max(d, abs(l1 - l2) + 1e-4), l1 + l2 - 1e-4)
    u = norm(d_vec)
    ca = (l1 * l1 + d * d - l2 * l2) / (2 * l1 * d)
    sa = math.sqrt(max(0.0, 1 - ca * ca))
    v = np.asarray(pole, float) - np.dot(pole, u) * u
    v = norm(v) if np.linalg.norm(v) > 1e-8 else norm(np.cross(u, [1.0, 0, 0]))
    K = A + l1 * (ca * u + sa * v)
    E = A + u * d
    return K, E


def solve(skel, pose, prev=None):
    """Forward and inverse kinematics of one frame. prev (the previous frame's Solved, M8) keeps the upper limb bones
    from flipping their twist when the limb passes its pole: tubes would collapse between two VAT frames."""
    apply_hands(skel, pose)
    n = len(NAMES)
    S = Solved(n)
    rest = skel.rest
    W, H = S.W, S.H
    lower, end = set(), set()
    for b, name in enumerate(NAMES):
        if name in PROPS:
            continue
        p = PARENT[b]
        loc = pose.local.get(name, I3)
        if name in lower:
            continue
        if name in end:
            spec = pose.world.get(name)
            W[b] = (spec(S) if callable(spec) else spec) if spec is not None else W[p] @ loc
            continue
        if p < 0:
            W[b] = rz(math.radians(pose.root_yaw)) @ loc
            H[b] = pose.root_t + rest[b]
        else:
            H[b] = H[p] + W[p] @ (rest[b] - rest[p])
            W[b] = W[p] @ loc
        spec = pose.world.get(name)
        if spec is not None:
            W[b] = spec(S) if callable(spec) else spec
        limb = next((l for l, chain in LIMBS.items() if chain[0] == name), None)
        if limb and limb in pose.ik:
            spec = pose.ik[limb]
            target, pole = spec(S) if callable(spec) else spec
            a, bb, c = (IDX[x] for x in LIMBS[limb])
            l1, l2 = skel.len[limb]
            K, E = two_bone(H[a], np.asarray(target, float), l1, l2, pole)
            rest_pole = np.array([0, -1.0, 0]) if limb.startswith("leg") else np.array([0, 1.0, 0])
            W[a] = aim(rest[bb] - rest[a], rest_pole, K - H[a], pole)
            if prev is not None:
                Wt = arc(prev.W[a] @ norm(rest[bb] - rest[a]), norm(K - H[a])) @ prev.W[a]
                if np.trace(W[a].T @ Wt) < 2.2:  # more than about 50 degrees of twist in one frame
                    W[a] = Wt
            H[bb] = K
            # M8: the lower bone is the upper one turned about the hinge: aiming it at the pole on its own flipped its
            # twist 180 degrees when the limb folded (a tube collapsing to nothing between two VAT frames)
            lo_now = W[a] @ norm(rest[c] - rest[bb])
            W[bb] = arc(lo_now, norm(E - K)) @ W[a]
            H[c] = E
            lower.add(LIMBS[limb][1])
            end.add(LIMBS[limb][2])
    for name in PROPS:
        b = IDX[name]
        spec = pose.props.get(name)
        if spec is None:
            # hidden: collapse into the right hand
            W[b] = W[IDX["hand_R"]] * 1e-4
            H[b] = H[IDX["hand_R"]]
            continue
        Rm, pt, vis = spec(S) if callable(spec) else spec
        W[b] = Rm if vis else Rm * 1e-4
        H[b] = pt
        S.vis[name] = bool(vis)
    return S
