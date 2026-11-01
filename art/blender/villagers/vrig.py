"""Villager skeleton, forward kinematics and two-bone IK (plain numpy, no bpy).

Blender coordinates: Z up, the character faces -Y, its left is +X. Every bone's rest orientation is the
identity (world aligned), so a bone's local rotation is a rotation about its head in the parent's posed
frame, and skinning is  v' = W[b] @ (v - rest[b]) + H[b].

Rotation helper R(pitch, roll, yaw), degrees:
  pitch (about X)  positive tips +Z toward the front (-Y): bend forward. For a limb hanging down
                   (pointing -Z) positive pitch swings it BACK, so forward swings are negative.
  roll  (about Y)  positive tips +Z toward +X (the character's left).
  yaw   (about Z)  positive turns the front toward +X: a turn to the left.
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
    # props: free bones whose world transform the clip sets directly
    ("axe", None), ("hoe", None), ("load", None), ("staff", None),
]
NAMES = [b[0] for b in BONES]
IDX = {n: i for i, n in enumerate(NAMES)}
PARENT = [IDX[p] if p else -1 for _, p in BONES]
PROPS = ("axe", "hoe", "load", "staff")

LIMBS = {
    "arm_L": ("arm_L", "fore_L", "hand_L"),
    "arm_R": ("arm_R", "fore_R", "hand_R"),
    "leg_L": ("thigh_L", "shin_L", "foot_L"),
    "leg_R": ("thigh_R", "shin_R", "foot_R"),
}


class Skeleton:
    """Rest joint positions from a proportions dict (see vbody.VARIANTS)."""

    def __init__(self, P):
        self.P = P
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
        hd = np.array(rest["head"])
        rest["braid1"] = tuple(hd + np.array([0, P["head_d"] * 0.52, P["head"] * 0.18]))
        rest["braid2"] = tuple(np.array(rest["braid1"]) + np.array([0, 0.03, -P["braid_len"] / 3]))
        rest["braid3"] = tuple(np.array(rest["braid2"]) + np.array([0, 0.0, -P["braid_len"] / 3]))
        rest["axe"] = rest["hand_R"]
        rest["hoe"] = rest["hand_R"]
        rest["load"] = (0, 0, sh_z + P["neck"] + P["head"] + 0.03)
        rest["staff"] = rest["hand_R"]
        self.rest = np.array([rest[n] for n in NAMES], float)
        self.len = {}
        for limb, (a, b, c) in LIMBS.items():
            self.len[limb] = (np.linalg.norm(self.rest[IDX[b]] - self.rest[IDX[a]]),
                              np.linalg.norm(self.rest[IDX[c]] - self.rest[IDX[b]]))

    def r(self, name):
        return self.rest[IDX[name]]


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


def solve(skel, pose):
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
            H[bb] = K
            W[bb] = aim(rest[c] - rest[bb], rest_pole, E - K, pole)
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
