"""The deer's skeleton and clips, numpy only (no bpy): joints read off the concept, FK, leg IK, the gait and every clip as a pose
function of time. deer.py skins the mesh with it and writes the bone columns; gait_check.py measures foot slide from the same data.

Axes: Blender, metres. X = the animal's right, Y = forward (nose), Z = up, the toes on z = 0. The clips move in place: the game moves
the instance, the ground runs back under the feet at the clip's `speed`.

Legs. Fore: scapula (rides on the chest), humerus, radius, cannon, hoof; the chain ends at the toe, the contact point.
Hind: femur, tibia, metatarsus, hoof, with the femur and metatarsus kept at their rest angle to each other: the reciprocal apparatus that
really ties an ungulate's stifle to its hock, and it makes the three-bone hind leg a plain triangle solve.
The toe is planted exactly while it's on the ground, so foot slide can only come from a leg that can't reach: gait_check.py reports both.
"""
import math

import numpy as np

# ---------------------------------------------------------------- joints, read off the concept's side view (art/inbox/fauna_doe_side/doe_side.png)
# Pixels of that image to metres: 971 px from the ear tips to the hooves is 1.69 m; y = 0 halfway between the fore and hind toes (at rest, square).
# A "frame" is one concept's pixels to the model. Each variant reads its own sheet through its own frame (set_frame), and the tables in deer_sculpt.py are in the frame's pixels. Yd and Zd are always the doe's.
DOE_FRAME = dict(K=1.69 / 971.0, PX0=680.0, PY0=991.0, LEG_A=610.0, LEG_B=905.0, LEG_KEEP=0.74, LEN=1.0)
K = DOE_FRAME["K"]
LEN = 1.0  # (the body's length against the sheet's)
PX0, PY0 = DOE_FRAME["PX0"], DOE_FRAME["PY0"]
# premium fauna: legs shortened from the concept's (the game-camera concept is more compact than the side sheet): everything between these concept rows is squeezed. Z maps a concept row to the model; PY back; Zu is the height on the unsqueezed concept.
LEG_A, LEG_B, LEG_KEEP = DOE_FRAME["LEG_A"], DOE_FRAME["LEG_B"], DOE_FRAME["LEG_KEEP"]


def set_frame(fr):
    """Switches Y, Z, PY and Zu to another concept's pixels. (The joints are the caller's: load_joints.)"""
    global K, PX0, PY0, LEG_A, LEG_B, LEG_KEEP, LEN
    K, PX0, PY0, LEG_A, LEG_B, LEG_KEEP = fr["K"], fr["PX0"], fr["PY0"], fr["LEG_A"], fr["LEG_B"], fr["LEG_KEEP"]
    LEN = fr.get("LEN", 1.0)


def frame():
    return dict(K=K, PX0=PX0, PY0=PY0, LEG_A=LEG_A, LEG_B=LEG_B, LEG_KEEP=LEG_KEEP, LEN=LEN)


def Y(px):
    return (px - PX0) * K * LEN


def Z(py):
    return (PY0 - np.maximum(py, LEG_B)) * K + (LEG_B - np.clip(py, LEG_A, LEG_B)) * K * LEG_KEEP + np.maximum(LEG_A - py, 0.0) * K


def PY(z):
    za, zb = Z(LEG_A), Z(LEG_B)
    return np.where(z <= zb, PY0 - z / K, np.where(z <= za, LEG_B - (z - zb) / (K * LEG_KEEP), LEG_A - (z - za) / K))


def Zu(z):
    return (PY0 - PY(z)) * K


def Yd(px):
    """The doe's frame, whatever the current one: the head is always evaluated on the doe's."""
    return (px - DOE_FRAME["PX0"]) * DOE_FRAME["K"]


def Zd(py):
    f = DOE_FRAME
    return (f["PY0"] - np.maximum(py, f["LEG_B"])) * f["K"] + (f["LEG_B"] - np.clip(py, f["LEG_A"], f["LEG_B"])) * f["K"] * f["LEG_KEEP"] + np.maximum(f["LEG_A"] - py, 0.0) * f["K"]


def _j(px, py):
    return (Y(px), Z(py))


DOE_JOINTS_PX = dict(
    root=(680, 440),
    loin=(500, 400),
    mid=(720, 430),
    chest=(900, 440),
    neck0=(985, 395),
    neck1=(1040, 305),
    neck2=(1085, 215),
    poll=(1118, 130),
    nose=(1305, 158),
    jaw=(1150, 170),
    chin=(1255, 180),
    ear=(1118, 105),
    ear_tip=(1100, 34),
    tail0=(372, 345),
    tail1=(335, 385),
    tail2=(320, 440),
    scap=(855, 320),
    shoulder=(975, 470),
    elbow=(880, 530),
    carpus=(885, 715),
    ffet=(878, 930),
    ftoe=(932, 991),
    hip=(470, 420),
    stifle=(450, 580),
    hock=(360, 690),
    hfet=(372, 930),
    htoe=(428, 991),
)
J = {k: _j(*v) for k, v in DOE_JOINTS_PX.items()}
# (lateral positions from the rear view and the turnaround's front view)
X_SCAP, X_SHOULDER, X_ELBOW, X_FORE = 0.075, 0.1, 0.08, 0.055
X_HIP, X_STIFLE, X_HOCK, X_HIND = 0.105, 0.125, 0.1, 0.112
X_EAR, X_EAR_TIP = 0.06, 0.165  # (the tip: more upright than the sideways rabbit ears before)

SIDES = {"R": 1.0, "L": -1.0}


def _p(name, x=0.0):
    y, z = J[name]
    return np.array((x, y, z), np.float64)


def bone_table():
    """[(name, parent, head, tail)] at the rest pose."""
    t = [("root", None, _p("root"), _p("mid")),
         ("pelvis", "root", _p("loin"), _p("tail0")),
         ("spine1", "root", _p("loin"), _p("mid")),
         ("spine2", "spine1", _p("mid"), _p("chest")),
         ("neck1", "spine2", _p("neck0"), _p("neck1")),
         ("neck2", "neck1", _p("neck1"), _p("neck2")),
         ("neck3", "neck2", _p("neck2"), _p("poll")),
         ("head", "neck3", _p("poll"), _p("nose")),
         ("jaw", "head", _p("jaw"), _p("chin")),
         ("tail1", "pelvis", _p("tail0"), _p("tail1")),
         ("tail2", "tail1", _p("tail1"), _p("tail2"))]
    for s, k in SIDES.items():
        t += [("ear." + s, "head", _p("ear", k * X_EAR), _p("ear_tip", k * X_EAR_TIP)),
              ("scap." + s, "spine2", _p("scap", k * X_SCAP), _p("shoulder", k * X_SHOULDER)),
              ("hum." + s, "scap." + s, _p("shoulder", k * X_SHOULDER), _p("elbow", k * X_ELBOW)),
              ("rad." + s, "hum." + s, _p("elbow", k * X_ELBOW), _p("carpus", k * X_FORE)),
              ("can." + s, "rad." + s, _p("carpus", k * X_FORE), _p("ffet", k * X_FORE)),
              ("fhoof." + s, "can." + s, _p("ffet", k * X_FORE), _p("ftoe", k * X_FORE)),
              ("fem." + s, "pelvis", _p("hip", k * X_HIP), _p("stifle", k * X_STIFLE)),
              ("tib." + s, "fem." + s, _p("stifle", k * X_STIFLE), _p("hock", k * X_HOCK)),
              ("met." + s, "tib." + s, _p("hock", k * X_HOCK), _p("hfet", k * X_HIND)),
              ("hhoof." + s, "met." + s, _p("hfet", k * X_HIND), _p("htoe", k * X_HIND))]
    return t


BONES = bone_table()
NAMES = [b[0] for b in BONES]
IDX = {n: i for i, n in enumerate(NAMES)}
NB = len(NAMES)
HEADS = np.array([b[2] for b in BONES])
TAILS = np.array([b[3] for b in BONES])
PARENT = [IDX[b[1]] if b[1] else -1 for b in BONES]


def set_joints(new):
    """Replaces joints (deer.py's fit) and rebuilds the tables."""
    global BONES, NAMES, IDX, NB, HEADS, TAILS, PARENT
    J.update(new)
    BONES = bone_table()
    NAMES = [b[0] for b in BONES]
    IDX = {n: i for i, n in enumerate(NAMES)}
    NB = len(NAMES)
    HEADS = np.array([b[2] for b in BONES])
    TAILS = np.array([b[3] for b in BONES])
    PARENT = [IDX[b[1]] if b[1] else -1 for b in BONES]


# ---------------------------------------------------------------- rotations

def rx(a):
    c, s = math.cos(a), math.sin(a)
    return np.array(((1, 0, 0), (0, c, -s), (0, s, c)))


def ry(a):
    c, s = math.cos(a), math.sin(a)
    return np.array(((c, 0, s), (0, 1, 0), (-s, 0, c)))


def rz(a):
    c, s = math.cos(a), math.sin(a)
    return np.array(((c, -s, 0), (s, c, 0), (0, 0, 1)))


def rot_between(a, b):
    """The smallest rotation taking direction a to direction b."""
    a = a / np.linalg.norm(a)
    b = b / np.linalg.norm(b)
    v = np.cross(a, b)
    c = float(np.dot(a, b))
    s2 = float(np.dot(v, v))
    if s2 < 1e-14:
        return np.eye(3)
    K = np.array(((0, -v[2], v[1]), (v[2], 0, -v[0]), (-v[1], v[0], 0)))
    return np.eye(3) + K + K @ K * ((1 - c) / s2)


def euler(p):
    """(pitch, yaw, roll) in radians, order yaw * pitch * roll: nose up, nose to the animal's left, right side down."""
    return rz(p[1]) @ rx(p[0]) @ ry(p[2])


# ---------------------------------------------------------------- the pose

def rest_toes():
    """foot -> toe position at rest."""
    return {"FR": _p("ftoe", X_FORE), "FL": _p("ftoe", -X_FORE), "HR": _p("htoe", X_HIND), "HL": _p("htoe", -X_HIND)}


def base_pose():
    """Everything a clip can set, as float arrays (they interpolate, for the head_down and head_up clips). All zero is the rest pose."""
    p = dict(
        body=np.zeros(3),       # root translation
        rot=np.zeros(3),        # root (pitch, yaw, roll)
        pelvis=np.zeros(3),     # relative to the root; a flex of the loin
        spine1=np.zeros(3),
        spine2=np.zeros(3),
        neck1=np.zeros(3), neck2=np.zeros(3), neck3=np.zeros(3),
        head=np.zeros(3),
        jaw=np.zeros(1),
        ear_R=np.zeros(3), ear_L=np.zeros(3),
        tail1=np.zeros(3), tail2=np.zeros(3),
    )
    for foot, toe in rest_toes().items():
        p["toe_" + foot] = toe.copy()
        p["hoof_" + foot] = np.zeros(1)   # the hoof's world pitch: 0 flat, negative toe down (rolled onto the toe, or hanging in the swing)
    p["hock_R"] = np.zeros(1)   # extra opening of the hock against the femur (a stance's variety; the clips leave it 0)
    p["hock_L"] = np.zeros(1)
    return p


def lerp_pose(a, b, t):
    return {k: a[k] + (b[k] - a[k]) * t for k in a}


class Solved:
    __slots__ = ("W", "H", "short")

    def __init__(self):
        self.W = np.zeros((NB, 3, 3))
        self.H = np.zeros((NB, 3))
        self.short = {}  # foot -> how far the leg fell short of its target (m)


def _fk(S, name, R_local):
    i = IDX[name]
    pa = PARENT[i]
    R_p = S.W[pa]
    S.W[i] = R_p @ R_local
    S.H[i] = S.H[pa] + R_p @ (HEADS[i] - HEADS[pa])


def _aim(S, name, parent_rot, head, tail_world):
    """The bone from head toward tail_world: the parent's rotation, then the smallest turn that aims it."""
    i = IDX[name]
    rest_dir = TAILS[i] - HEADS[i]
    cur = parent_rot @ rest_dir
    S.W[i] = rot_between(cur, tail_world - head) @ parent_rot
    S.H[i] = head


def _two_bone(a, target, l1, l2, pole):
    """The joint between two bones from a toward target, on the pole's side. Returns (joint, shortfall)."""
    d = target - a
    n = float(np.linalg.norm(d))
    short = max(0.0, n - (l1 + l2) * 0.9995)
    n = min(n, (l1 + l2) * 0.9995)
    n = max(n, abs(l1 - l2) + 1e-4)
    e1 = d / max(np.linalg.norm(d), 1e-9)
    e2 = pole - e1 * float(np.dot(pole, e1))
    e2 = e2 / max(np.linalg.norm(e2), 1e-9)
    x = (l1 * l1 - l2 * l2 + n * n) / (2.0 * n)
    h = math.sqrt(max(l1 * l1 - x * x, 0.0))
    return a + e1 * x + e2 * h, short


def _fore_leg(S, s, toe, pitch):
    k = SIDES[s]
    n = lambda b: b + "." + s
    R_c = S.W[IDX["spine2"]]
    H_c = S.H[IDX["spine2"]]
    C0 = HEADS[IDX["spine2"]]
    i_sc, i_hu, i_ra, i_ca, i_ho = (IDX[n(b)] for b in ("scap", "hum", "rad", "can", "fhoof"))
    top = H_c + R_c @ (HEADS[i_sc] - C0)
    # the fetlock from the toe and the hoof's pitch (the hoof pivots on its toe)
    toe_rest = TAILS[i_ho]
    fet = toe + rx(pitch) @ (HEADS[i_ho] - toe_rest)
    # The whole leg swings about the top of the scapula: that is what the concept's stance measures (the knee and fetlock move in proportion to their distance below it).
    # The scapula takes part of the swing, the humerus follows the rest of the way; the knee only folds when the fetlock comes closer than the straight leg.
    v = fet - top
    v0 = HEADS[i_ho] - HEADS[i_sc]
    theta = math.atan2(v[1], -v[2]) - math.atan2(v0[1], -v0[2])
    a_sc = 0.6 * theta
    R_sc = R_c @ rx(a_sc)
    sh = top + R_sc @ (HEADS[i_hu] - HEADS[i_sc])
    l_h = np.linalg.norm(HEADS[i_ra] - HEADS[i_hu])
    l_r = np.linalg.norm(HEADS[i_ca] - HEADS[i_ra])
    l_c = np.linalg.norm(HEADS[i_ho] - HEADS[i_ca])
    # The humerus: with the toe planted the knee stays as straight as it is at rest (the slightest slack would otherwise push the knee forward), so the humerus opens until
    # the fetlock is at the rest's distance; in the swing it just follows and the knee folds.
    l_full = l_r + l_c
    rest_d = np.linalg.norm(HEADS[i_ho] - HEADS[i_ra])
    reach = l_full * 0.9998
    planted = toe[2] < 1e-3
    goal = min(rest_d, reach) if planted else reach
    a_h = theta
    dist = lambda a: float(np.linalg.norm(fet - (sh + R_c @ rx(a) @ (HEADS[i_ra] - HEADS[i_hu]))))
    d0 = dist(a_h)
    if d0 > reach or (planted and d0 < goal - 1e-5):
        # walk toward whichever way brings it to the goal
        best, best_e = a_h, abs(d0 - goal)
        for k in range(1, 41):
            for sgn in (1.0, -1.0):
                try_a = theta + sgn * k * 0.02
                e = abs(dist(try_a) - goal)
                if e < best_e:
                    best, best_e = try_a, e
        # refine
        lo, hi = best - 0.02, best + 0.02
        for k in range(12):
            m1, m2 = lo + (hi - lo) / 3.0, hi - (hi - lo) / 3.0
            if abs(dist(m1) - goal) < abs(dist(m2) - goal):
                hi = m2
            else:
                lo = m1
        a_h = (lo + hi) * 0.5
    R_sc_h = R_c @ rx(a_h)
    R_h = R_sc_h
    el = sh + R_h @ (HEADS[i_ra] - HEADS[i_hu])
    forward = R_c @ np.array((0.0, 1.0, 0.0))
    ka, short = _two_bone(el, fet, l_r, l_c, forward)
    S.short["F" + s] = short
    # (a leg that can't reach ends short of the target: the toe really slides, and gait_check sees it)
    end = ka + (fet - ka) / max(np.linalg.norm(fet - ka), 1e-9) * l_c
    # the joint's rest offset out of the chain's plane
    t = (HEADS[i_ca][1] - HEADS[i_ra][1]) * 0.0
    lat = (HEADS[i_ca][0] - (HEADS[i_ra][0] + (HEADS[i_ho][0] - HEADS[i_ra][0]) * l_r / (l_r + l_c)))
    ka = ka + R_c @ np.array((lat, 0.0, 0.0))
    # write the chain
    S.W[i_sc] = R_sc
    S.H[i_sc] = top
    S.W[i_hu] = R_h
    S.H[i_hu] = sh
    _aim(S, n("rad"), R_h, el, ka)
    _aim(S, n("can"), S.W[i_ra], ka, end)
    S.W[i_ho] = rx(pitch)
    S.H[i_ho] = end




def _hind_leg(S, s, toe, pitch, extra=0.0):
    n = lambda b: b + "." + s
    R_p = S.W[IDX["pelvis"]]
    H_p = S.H[IDX["pelvis"]]
    P0 = HEADS[IDX["pelvis"]]
    i_f, i_t, i_m, i_h = (IDX[n(b)] for b in ("fem", "tib", "met", "hhoof"))
    hip = H_p + R_p @ (HEADS[i_f] - P0)
    toe_rest = TAILS[i_h]
    fet = toe + rx(pitch) @ (HEADS[i_h] - toe_rest)
    l_f = np.linalg.norm(HEADS[i_t] - HEADS[i_f])
    l_t = np.linalg.norm(HEADS[i_m] - HEADS[i_t])
    l_m = np.linalg.norm(HEADS[i_h] - HEADS[i_m])
    # the rest angle from femur to metatarsus (toward forward = positive), both measured from straight down, in the sagittal plane
    ang = lambda v: math.atan2(v[1], -v[2])
    psi_f = ang(HEADS[i_t] - HEADS[i_f])
    psi_m = ang(HEADS[i_h] - HEADS[i_m])
    delta = psi_m - psi_f + extra
    # femur + metatarsus as one rigid vector
    cx, cy = l_f + l_m * math.cos(delta), l_m * math.sin(delta)
    A = math.hypot(cx, cy)
    phi = math.atan2(cy, cx)
    d = fet - hip
    forward = R_p @ np.array((0.0, 1.0, 0.0))
    # the stifle goes forward: the composite vector leans forward of the line hip-fetlock
    knee, short = _two_bone(hip, fet, A, l_t, forward)
    S.short["H" + s] = short
    cdir = (knee - hip) / np.linalg.norm(knee - hip)
    # turn cdir by -phi in the plane (toward forward = positive) to get the femur, by delta further for the metatarsus
    dn = d / max(np.linalg.norm(d), 1e-9)
    e2 = forward - dn * float(np.dot(forward, dn))
    e2 /= max(np.linalg.norm(e2), 1e-9)
    # the plane's normal, oriented so a positive turn goes from down toward forward
    plane_n = np.cross(dn, e2)
    plane_n /= np.linalg.norm(plane_n)

    def turn(v, a):
        return v * math.cos(a) + np.cross(plane_n, v) * math.sin(a)

    u = turn(cdir, -phi)
    w = turn(u, delta)
    # (a leg that can't reach ends short of the target: the toe really slides, and gait_check sees it)
    end = knee + (fet - knee) / max(np.linalg.norm(fet - knee), 1e-9) * l_t
    stifle = hip + u * l_f
    hock = end - w * l_m
    # the joints' rest offsets out of the chain's plane (the stifle stands wide of the hip and the hock)
    x0, x1 = HEADS[i_f][0], HEADS[i_h][0]
    total = l_f + l_t + l_m
    side = R_p @ np.array((1.0, 0.0, 0.0))
    stifle = stifle + side * (HEADS[i_t][0] - (x0 + (x1 - x0) * l_f / total))
    hock = hock + side * (HEADS[i_m][0] - (x0 + (x1 - x0) * (l_f + l_t) / total))
    S.W[i_f] = rot_between(R_p @ (HEADS[i_t] - HEADS[i_f]), stifle - hip) @ R_p
    S.H[i_f] = hip
    _aim(S, n("tib"), S.W[i_f], stifle, hock)
    _aim(S, n("met"), S.W[i_t], hock, end)
    S.W[i_h] = rx(pitch)
    S.H[i_h] = end


def solve(p):
    """A pose dict (base_pose) -> world rotations and heads of every bone."""
    S = Solved()
    i = IDX["root"]
    S.W[i] = euler(p["rot"])
    S.H[i] = HEADS[i] + p["body"]
    _fk(S, "pelvis", euler(p["pelvis"]))
    _fk(S, "spine1", euler(p["spine1"]))
    _fk(S, "spine2", euler(p["spine2"]))
    _fk(S, "neck1", euler(p["neck1"]))
    _fk(S, "neck2", euler(p["neck2"]))
    _fk(S, "neck3", euler(p["neck3"]))
    _fk(S, "head", euler(p["head"]))
    _fk(S, "jaw", rx(float(p["jaw"][0])))
    _fk(S, "ear.R", euler(p["ear_R"]))
    _fk(S, "ear.L", euler(p["ear_L"]))
    _fk(S, "tail1", euler(p["tail1"]))
    _fk(S, "tail2", euler(p["tail2"]))
    for s in SIDES:
        _fore_leg(S, s, p["toe_F" + s], float(p["hoof_F" + s][0]))
        _hind_leg(S, s, p["toe_H" + s], float(p["hoof_H" + s][0]), float(p["hock_" + s][0]))
    return S


def bone_point(S, name, rest_point):
    """A rest-pose point carried by a bone."""
    i = IDX[name]
    return S.W[i] @ (np.asarray(rest_point) - HEADS[i]) + S.H[i]


def muzzle(S):
    return bone_point(S, "head", _p("nose"))


# ---------------------------------------------------------------- timing helpers

def smooth(t):
    t = min(max(t, 0.0), 1.0)
    return t * t * (3.0 - 2.0 * t)


def bump(t, at, width):
    """A smooth 0-1-0 pulse centred on `at` (wraps over 0..1)."""
    d = abs(((t - at + 0.5) % 1.0) - 0.5) / width
    return 0.0 if d >= 1.0 else (1.0 + math.cos(math.pi * d)) * 0.5


def wave(t, cycles, phase=0.0):
    return math.sin(2.0 * math.pi * (t * cycles + phase))


def hermite(p0, p1, m0, m1, s):
    s2 = s * s
    s3 = s2 * s
    return (2 * s3 - 3 * s2 + 1) * p0 + (s3 - 2 * s2 + s) * m0 + (-2 * s3 + 3 * s2) * p1 + (s3 - s2) * m1


def keyed(keys, s):
    """Smooth interpolation through [(s, value)], s rising."""
    if s <= keys[0][0]:
        return keys[0][1]
    for (a, va), (b, vb) in zip(keys, keys[1:]):
        if s <= b:
            return va + (vb - va) * smooth((s - a) / max(b - a, 1e-6))
    return keys[-1][1]


# ---------------------------------------------------------------- the gait

class Gait:
    """One leg set's timing: duty (stance share of the cycle), stride (m per cycle), and per foot: touchdown phase, stance centre (m from its
    rest toe, along Y), lift (m), the hoof's hang in mid-swing (radians, positive) and its push-off."""

    def __init__(self, duration, stride, duty, offsets, centre, lift, hang, push, duty_fore=None, swing_tan=1.0):
        self.T = duration
        self.stride = stride
        self.duty = duty
        self.duty_fore = duty_fore or duty
        self.offsets = offsets
        self.centre = centre
        self.lift = lift
        self.hang = hang
        self.push = push
        self.swing_tan = swing_tan  # how much of the ground's speed the toe carries into the swing (fast gaits: little, or it overshoots far behind the hip)

    @property
    def speed(self):
        return self.stride / self.T

    def foot(self, foot, ph, rest_y):
        """(toe y in the body frame, toe z, hoof pitch, planted?) at clip phase ph."""
        duty = self.duty_fore if foot[0] == "F" else self.duty
        f = (ph - self.offsets[foot]) % 1.0
        st = self.stride * duty
        c = rest_y + self.centre[foot[0]]
        push = self.push[foot[0]]
        hang = self.hang[foot[0]]
        lift = self.lift[foot[0]]
        if f < duty:
            s = f / duty
            y = c + st * (0.5 - s)
            pitch = -push * max(0.0, (s - 0.62) / 0.38) ** 2
            return y, 0.0, pitch, True
        s = (f - duty) / (1.0 - duty)
        m = -self.stride * (1.0 - duty) * self.swing_tan  # the toe leaves and lands moving with the ground
        y = hermite(c - st * 0.5, c + st * 0.5, m, m, s)
        z = lift * math.sin(math.pi * s) ** 1.2  # (exactly to touchdown: an earlier landing had the toe on the ground and still swinging for the last 7% of the swing, a visible skid in the flee)
        pitch = keyed([(0.0, -push), (0.33, -hang), (0.75, -hang * 0.35), (0.97, 0.03), (1.0, 0.0)], s)
        return y, z, pitch, False


WALK = Gait(1.15, 1.18, 0.63, {"HL": 0.0, "FL": 0.25, "HR": 0.5, "FR": 0.75},
            {"F": 0.02, "H": 0.06}, {"F": 0.075, "H": 0.06}, {"F": 1.15, "H": 0.95}, {"F": 0.75, "H": 0.75})
# A transverse gallop: the hinds land close together under the body, then the fores, then a flight with everything gathered.
FLEE = Gait(0.66, 3.5, 0.2, {"HL": 0.0, "HR": 0.09, "FL": 0.36, "FR": 0.46},
            {"F": 0.04, "H": 0.17}, {"F": 0.3, "H": 0.26}, {"F": 1.9, "H": 1.5}, {"F": 1.0, "H": 1.05}, duty_fore=0.19, swing_tan=0.22)


def _feet(p, g, ph):
    rest = rest_toes()
    planted = {}
    for foot, toe in rest.items():
        y, z, pitch, on = g.foot(foot, ph, toe[1])
        p["toe_" + foot] = np.array((toe[0], y, z))
        p["hoof_" + foot] = np.array((pitch,))
        planted[foot] = on
    return planted


def _neck(p, a, base=(0.5, 0.3, 0.2), yaw=0.0, roll=0.0):
    """Bends the neck by a radians (positive: nose down) along its three bones; yaw shared out the same way."""
    p["neck1"] = np.array((-a * base[0], yaw * base[0], 0.0))
    p["neck2"] = np.array((-a * base[1], yaw * base[1], 0.0))
    p["neck3"] = np.array((-a * base[2], yaw * base[2], roll))


# ---------------------------------------------------------------- clips

ALERT_NECK = 0.0
GRAZE = dict(bend=1.7, head=0.5, body_z=-0.045, pitch=-0.2)


def pose_idle(t):
    """8 s: standing easy, looks around, ears and tail alive, chews a little, shifts its weight."""
    T = CLIPS["idle"]["duration"]
    s = (t / T) % 1.0
    p = base_pose()
    breath = wave(s, 3)
    p["spine2"] = np.array((0.004 * breath, 0.0, 0.0))
    p["body"] = np.array((0.008 * wave(s, 1, 0.1), 0.0, 0.003 * breath))
    p["rot"] = np.array((0.0, 0.0, 0.006 * wave(s, 1, 0.1)))
    look = keyed([(0.0, 0.0), (0.14, 0.0), (0.27, 0.42), (0.47, 0.42), (0.6, -0.12), (0.72, -0.34), (0.86, -0.34), (1.0, 0.0)], s)
    lift = keyed([(0.0, 0.0), (0.2, 0.05), (0.5, 0.0), (0.72, 0.06), (1.0, 0.0)], s)
    _neck(p, -lift, yaw=look * 0.8)
    p["head"] = np.array((0.02 * wave(s, 2), look * 0.3, look * -0.1))
    p["jaw"] = np.array((0.028 * (0.5 + 0.5 * wave(s, 14)) * bump(s, 0.5, 0.4),))
    flick_r = bump(s, 0.16, 0.022) + bump(s, 0.62, 0.02)
    flick_l = bump(s, 0.36, 0.02) + bump(s, 0.9, 0.024)
    p["ear_R"] = np.array((-0.34 * flick_r, -0.1 + look * 0.5 - 0.5 * flick_r, 0.0))
    p["ear_L"] = np.array((-0.34 * flick_l, 0.1 + look * 0.5 + 0.5 * flick_l, 0.0))
    fl = bump(s, 0.42, 0.018) - bump(s, 0.46, 0.018)
    p["tail1"] = np.array((0.05, 0.5 * fl, 0.0))
    p["tail2"] = np.array((0.0, 0.5 * fl, 0.0))
    # one hind leg eases: a small step forward and back
    ease = keyed([(0.0, 0.0), (0.74, 0.0), (0.79, 1.0), (0.93, 1.0), (0.98, 0.0), (1.0, 0.0)], s)
    p["toe_HR"] = p["toe_HR"] + np.array((0.0, 0.045 * ease, 0.012 * bump(s, 0.765, 0.03) + 0.012 * bump(s, 0.955, 0.03)))
    p["hoof_HR"] = np.array((-0.14 * ease,))
    return p


def _graze_body():
    p = base_pose()
    p["body"] = np.array((0.0, 0.015, GRAZE["body_z"]))
    p["rot"] = np.array((GRAZE["pitch"], 0.0, 0.0))
    p["toe_FR"] = p["toe_FR"] + np.array((0.0, 0.1, 0.0))
    p["toe_FL"] = p["toe_FL"] + np.array((0.0, -0.03, 0.0))
    p["toe_HL"] = p["toe_HL"] + np.array((0.0, 0.05, 0.0))
    return p


def pose_graze(t):
    """6 s: muzzle in the grass, tugs and sweeps, chews, ears turn, tail flicks."""
    T = CLIPS["graze"]["duration"]
    s = (t / T) % 1.0
    p = _graze_body()
    sweep = 0.5 * wave(s, 1, 0.0) + 0.5 * wave(s, 2, 0.15)
    tug = 0.5 + 0.5 * wave(s, 9)
    gather = bump(s, 0.3, 0.12) + bump(s, 0.8, 0.1)
    _neck(p, GRAZE["bend"] - 0.03 * gather, yaw=0.16 * sweep)
    p["head"] = np.array((GRAZE["head"] + 0.035 * tug + 0.08 * gather, 0.07 * sweep, 0.05 * sweep))
    p["jaw"] = np.array((0.05 * tug,))
    flick_r = bump(s, 0.24, 0.03)
    flick_l = bump(s, 0.68, 0.03)
    p["ear_R"] = np.array((-0.25 - 0.2 * flick_r, -0.28 - 0.35 * flick_r, 0.0))
    p["ear_L"] = np.array((-0.25 - 0.2 * flick_l, 0.28 + 0.35 * flick_l, 0.0))
    fl = bump(s, 0.55, 0.025) - bump(s, 0.6, 0.025)
    p["tail1"] = np.array((0.04, 0.5 * fl, 0.0))
    p["tail2"] = np.array((0.0, 0.5 * fl, 0.0))
    return p


def pose_head_down(t):
    """Once: alert to grazing. The feet settle as the head goes down."""
    s = smooth(t / CLIPS["head_down"]["duration"])
    return lerp_pose(pose_idle(0.0), pose_graze(0.0), s)


def pose_head_up(t):
    s = smooth(t / CLIPS["head_up"]["duration"])
    # the head comes up ahead of the body
    return lerp_pose(pose_graze(0.0), pose_idle(0.0), s)


def pose_walk(t):
    """A deer's four-beat walk: the head nods with it, the back sways over the planted feet."""
    g = WALK
    s = (t / g.T) % 1.0
    p = base_pose()
    _feet(p, g, s)
    two = wave(s, 2, 0.05)
    one = wave(s, 1, 0.1)
    p["body"] = np.array((0.012 * one, 0.0, -0.012 + 0.008 * two))
    p["rot"] = np.array((0.008 * wave(s, 2, 0.3), 0.012 * wave(s, 1, 0.3), 0.012 * one))
    p["pelvis"] = np.array((0.012 * two, 0.0, 0.012 * wave(s, 1, 0.6)))
    p["spine1"] = np.array((0.0, 0.012 * wave(s, 1, 0.45), 0.0))
    p["spine2"] = np.array((-0.006 * two, 0.012 * wave(s, 1, 0.45), 0.0))
    _neck(p, 0.34 + 0.035 * wave(s, 2, 0.55), yaw=0.03 * wave(s, 1, 0.8))
    p["head"] = np.array((0.14 + 0.035 * wave(s, 2, 0.45), 0.02 * wave(s, 1, 0.9), 0.0))
    p["ear_R"] = np.array((-0.1 + 0.03 * two, -0.1, 0.0))
    p["ear_L"] = np.array((-0.1 - 0.03 * two, 0.1, 0.0))
    p["tail1"] = np.array((0.03, 0.1 * one, 0.0))
    p["tail2"] = np.array((0.0, 0.15 * wave(s, 1, 0.9), 0.0))
    return p


def pose_flee(t):
    """A flat-out gallop: the neck reaches, the ears lie back, the tail flags up to show the white rump, the back coils and stretches."""
    g = FLEE
    s = (t / g.T) % 1.0
    p = base_pose()
    _feet(p, g, s)
    # phase 0: first hind lands. The back is coiled as the hinds reach under, stretched as the fores reach out.
    coil = wave(s, 1, 0.22)  # + = stretched
    rise = keyed([(0.0, -0.035), (0.14, -0.015), (0.34, 0.015), (0.5, -0.03), (0.68, -0.015), (0.84, 0.05), (1.0, -0.035)], s)
    p["body"] = np.array((0.0, 0.04 * wave(s, 1, 0.6), -0.03 + rise))
    p["rot"] = np.array((-0.02 + 0.1 * wave(s, 1, 0.08), 0.015 * wave(s, 1, 0.3), 0.012 * wave(s, 1, 0.7)))
    p["pelvis"] = np.array((0.16 * coil, 0.0, 0.0))
    p["spine1"] = np.array((-0.05 * coil, 0.0, 0.0))
    p["spine2"] = np.array((-0.09 * coil, 0.0, 0.0))
    _neck(p, 0.72 - 0.1 * coil, yaw=0.015 * wave(s, 1, 0.2))
    p["head"] = np.array((0.34 + 0.08 * coil, 0.0, 0.0))
    p["jaw"] = np.array((0.04,))
    p["ear_R"] = np.array((-0.85 + 0.06 * coil, -0.2, 0.0))
    p["ear_L"] = np.array((-0.85 + 0.06 * coil, 0.2, 0.0))
    p["tail1"] = np.array((1.45 + 0.12 * coil, 0.0, 0.0))
    p["tail2"] = np.array((0.5 - 0.2 * coil, 0.0, 0.0))
    return p


CONCEPT_TOES = (992.0, 873.0, 515.0, 342.0)  # (near fore, far fore, near hind, far hind) toe columns of the sheet the current variant reads


def pose_concept():
    """The stance the concept was painted in: the near (right) legs forward, the far (left) legs back, one ear back, one forward. Only for fitting and for the projection."""
    p = base_pose()
    p["toe_FR"][1] = Y(CONCEPT_TOES[0])
    p["toe_FL"][1] = Y(CONCEPT_TOES[1])
    p["toe_HR"][1] = Y(CONCEPT_TOES[2])
    p["toe_HL"][1] = Y(CONCEPT_TOES[3])
    p["hock_L"] = np.array((0.16,))
    p["ear_R"] = np.array((0.36, 0.0, 0.0))
    p["ear_L"] = np.array((-0.36, 0.0, 0.0))
    return p


def pose_front():
    """The stance of the concept's front view: the hinds splayed wide of the fores."""
    p = base_pose()
    p["toe_HR"][0] = 0.128
    p["toe_HL"][0] = -0.128
    return p


# name -> how the clip is baked. once: plays once and holds. fps: base frames per second (doubled while a bone turns over 15 degrees a frame).
CLIPS = {
    "idle": dict(fn=pose_idle, duration=8.0, fps=12, speed=0.0, once=False),
    "graze": dict(fn=pose_graze, duration=6.0, fps=12, speed=0.0, once=False),
    "head_down": dict(fn=pose_head_down, duration=1.1, fps=15, speed=0.0, once=True),
    "head_up": dict(fn=pose_head_up, duration=0.9, fps=15, speed=0.0, once=True),
    "walk": dict(fn=pose_walk, duration=WALK.T, fps=24, speed=WALK.speed, once=False),
    "flee": dict(fn=pose_flee, duration=FLEE.T, fps=48, speed=FLEE.speed, once=False),
}
GAITS = {"walk": WALK, "flee": FLEE}
MAX_STEP = 15.0


def fit_graze(ground_z=0.12):
    """Finds the neck bend that puts the muzzle on the grass. Returns the bend; stored in GRAZE."""
    lo, hi = 0.8, 2.3
    for _ in range(24):
        mid = (lo + hi) * 0.5
        GRAZE["bend"] = mid
        S = solve(pose_graze(0.0))
        if muzzle(S)[2] > ground_z:
            lo = mid
        else:
            hi = mid
    return GRAZE["bend"]


def clip_frames(name):
    """(frames, times): the frame times of a clip. Loops leave the last frame out (it's the first)."""
    c = CLIPS[name]
    n = max(2, int(round(c["duration"] * c["fps"])))
    return n


def bake_clip(name, frames=None):
    """(W (f, b, 3, 3), H (f, b, 3), short (feet -> max m)) for a clip at `frames`."""
    c = CLIPS[name]
    n = frames or clip_frames(name)
    Ws, Hs = [], []
    short = {}
    for f in range(n):
        t = c["duration"] * (f / (n - 1) if c["once"] else f / n)
        S = solve(c["fn"](t))
        Ws.append(S.W.copy())
        Hs.append(S.H.copy())
        for k, v in S.short.items():
            short[k] = max(short.get(k, 0.0), v)
    return np.array(Ws), np.array(Hs), short


def max_step(W, once):
    """The largest turn of any bone between consecutive frames, in degrees."""
    nxt = np.roll(W, -1, axis=0)
    if once:
        W, nxt = W[:-1], nxt[:-1]
    rel = np.einsum("fbji,fbjk->fbik", W, nxt)
    cos = np.clip((np.trace(rel, axis1=2, axis2=3) - 1.0) * 0.5, -1.0, 1.0)
    return float(np.degrees(np.arccos(cos)).max())


def bake_all():
    """Every clip, frames doubled until no bone turns more than MAX_STEP degrees a frame: W, H, table."""
    Ws, Hs, table = [], [], []
    start = 0
    for name, c in CLIPS.items():
        frames = clip_frames(name)
        while True:
            W, H, short = bake_clip(name, frames)
            step = max_step(W, c["once"])
            if step <= MAX_STEP or frames >= 160:
                break
            frames *= 2
        Ws.append(W)
        Hs.append(H)
        table.append(dict(name=name, start=start, frames=frames, duration=c["duration"], speed=round(c["speed"], 4), once=c["once"],
                          max_step=round(step, 1), short={k: round(v, 4) for k, v in short.items()}))
        start += frames
    return np.concatenate(Ws), np.concatenate(Hs), table


FOOT_BONE = {"FR": "fhoof.R", "FL": "fhoof.L", "HR": "hhoof.R", "HL": "hhoof.L"}
TOE_REST = {"FR": "ftoe", "FL": "ftoe", "HR": "htoe", "HL": "htoe"}


def gait_numbers(name, sub=None):
    """Foot slide of a travelling clip, from the solved bones (as baked): per foot, how far the planted toe moves on the ground, with the body at
    the clip's speed. Also how far the legs fall short, the swing clearance and the planted toe's height."""
    g = GAITS[name]
    T = g.T
    n = sub or 240
    rest = rest_toes()
    tracks = {f: [] for f in rest}
    short = {}
    for i in range(n):
        t = T * i / n
        p = CLIPS[name]["fn"](t)
        S = solve(p)
        for f in rest:
            b = FOOT_BONE[f]
            ii = IDX[b]
            toe = S.W[ii] @ (TAILS[ii] - HEADS[ii]) + S.H[ii]
            heel = S.W[ii] @ (HEADS[ii] + (TAILS[ii] - HEADS[ii]) * 0.45 + np.array((0.0, -0.05, -0.05)) - HEADS[ii]) + S.H[ii]
            on = g.foot(f, i / n, rest[f][1])[3]
            tracks[f].append((t, toe[1] + g.speed * t, toe[2], on, heel[2]))
        for k, v in S.short.items():
            short[k] = max(short.get(k, 0.0), v)
    out = {"speed_m_s": round(g.speed, 3), "stride_m": g.stride, "cycle_s": T, "legs_short_m": {k: round(v, 4) for k, v in short.items()}, "feet": {}}
    worst = 0.0
    for f, tr in tracks.items():
        a = np.array(tr, np.float64)
        on = a[:, 3] > 0.5
        # one contiguous stance (it may wrap the cycle end)
        idx = np.flatnonzero(on)
        ys = a[idx, 1].copy()
        # wrap: a stance across the cycle's end: the later samples are from the previous lap
        if on[0] and on[-1]:
            k = np.flatnonzero(~on)[-1] + 1
            ys = np.where(idx >= k, ys - g.stride, ys)
        slide = float(ys.max() - ys.min())
        worst = max(worst, slide)
        out["feet"][f] = {"slide_cm": round(slide * 100.0, 2), "planted_toe_z_cm": round(float(a[on, 2].max()) * 100.0, 2),
                          "swing_clearance_cm": round(float(a[~on, 2].max()) * 100.0, 1), "lowest_toe_cm": round(float(a[:, 2].min()) * 100.0, 2),
                          "lowest_heel_cm": round(float(a[:, 4].min()) * 100.0, 2)}
    out["worst_slide_cm"] = round(worst * 100.0, 2)
    return out


def quat_from_matrices(M):
    """(N, 3, 3) -> (N, 4) xyzw quaternions, continuous sign along the first axis."""
    m00, m11, m22 = M[..., 0, 0], M[..., 1, 1], M[..., 2, 2]
    q = np.zeros(M.shape[:-2] + (4,))
    t = m00 + m11 + m22
    q[..., 3] = np.sqrt(np.maximum(0.0, 1.0 + t)) * 0.5
    q[..., 0] = np.sqrt(np.maximum(0.0, 1.0 + m00 - m11 - m22)) * 0.5 * np.sign(M[..., 2, 1] - M[..., 1, 2] + 1e-20)
    q[..., 1] = np.sqrt(np.maximum(0.0, 1.0 - m00 + m11 - m22)) * 0.5 * np.sign(M[..., 0, 2] - M[..., 2, 0] + 1e-20)
    q[..., 2] = np.sqrt(np.maximum(0.0, 1.0 - m00 - m11 + m22)) * 0.5 * np.sign(M[..., 1, 0] - M[..., 0, 1] + 1e-20)
    q /= np.linalg.norm(q, axis=-1, keepdims=True)
    for i in range(1, q.shape[0]):
        flip = np.sum(q[i] * q[i - 1], axis=-1) < 0.0
        q[i][flip] *= -1.0
    return q
