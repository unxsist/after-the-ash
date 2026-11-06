"""Procedural animation clips for the villagers (TribeDefs.ANIMS plus idle variants). Plain numpy.

Each clip is a function (ctx, t) -> vrig.Pose for a looping phase t in [0, 1). Gaits plant the feet
with IK (no sliding at the speed in Ctx.speed), tools are gripped (the knuckle line follows the haft),
every clip poses the fingers (vrig.HAND_POSES), and every variant has its own temperament: elders are
stooped and slow, children bouncy and quick, toddlers waddle.

The ring dance travels sideways, to the dancer's right, at SIDE_SPEED: the ring of dancers turns around
the fire, and Tribe sets the playback rate so the planted feet never slide. "talk" and "stretch" are idle
variants (Crowd swaps them in for "idle").
"""
import math

import numpy as np

from vrig import IDX, I3, Pose, R, aim, hand_mix, lerp, norm, rx, rz, smooth, smoothstep

TAU = 2 * math.pi
CLIPS = ["idle", "walk", "carry", "chop", "farm", "pray", "dance", "sit", "talk", "stretch",
         # Milestone 6 (villagers v3, TribeDefs.ANIMS_M6)
         "build", "carry_pole", "cheer", "run", "look_up", "weary", "lie"]
# base durations (s); multiplied by the variant's tempo
DURATION = {"idle": 3.6, "walk": 1.0, "carry": 1.08, "chop": 1.5, "farm": 2.0, "pray": 5.2, "dance": 4.8,
            "sit": 4.8, "talk": 6.0, "stretch": 7.2,
            "build": 2.4, "carry_pole": 1.08, "cheer": 1.6, "run": 0.66, "look_up": 6.0, "weary": 7.2, "lie": 3.0}
# Clips that play once and hold their last pose (the shader clamps their phase).
ONCE = {"lie"}
# Clips a variant does without (Crowd falls back through TribeDefs.CLIP_FALLBACK): toddlers don't build.
SKIP = {"toddler": {"build", "carry_pole"}}
# Who carries a bundle of thatch rather than a pole (carry_pole; vbody.THATCH builds the matching prop).
THATCH = {"woman", "elder_woman", "girl", "keeper", "mother", "gatherer"}
SIDE_SPEED = 0.33  # m/s the dance travels to the dancer's right (Tribe's ring: 0.11 rad/s at ~3 m)

# M8: the named villagers move like a crowd variant; Elder Oru like an elder man who leans on his staff.
ALIAS = {"ilu": "keeper", "oru": "elder_staff", "mimi": "girl", "sela": "gatherer"}
ELDERS = {"elder_woman", "elder_man", "keeper", "elder_staff"}
CHILDREN = {"girl", "boy", "toddler"}
FEMALE = {"woman", "elder_woman", "girl", "keeper", "mother", "gatherer"}
STAFF = {"elder_woman", "keeper", "elder_staff"}
# stride per walk cycle (m)
STRIDE = {"woman": 1.0, "man": 1.08, "elder_woman": 0.7, "elder_man": 0.76, "girl": 0.74, "boy": 0.8,
          "keeper": 0.78, "gatherer": 1.12, "mother": 0.94, "toddler": 0.34, "elder_staff": 0.76}


class Ctx:
    def __init__(self, variant, skel):
        variant = ALIAS.get(variant, variant)
        self.v = variant
        self.sk = skel
        self.P = skel.P
        self.elder = variant in ELDERS
        self.toddler = variant == "toddler"
        self.child = variant in CHILDREN
        self.female = variant in FEMALE
        self.stoop = {"elder_woman": 1.0, "elder_man": 1.0, "keeper": 0.4, "elder_staff": 0.6}.get(variant, 0.0)
        if variant == "keeper":
            self.tempo = 1.15
        else:
            self.tempo = 1.28 if self.elder else (0.7 if self.toddler else (0.82 if self.child else 1.0))
        self.amp = 0.65 if self.elder else (1.3 if self.child else 1.0)
        self.scale = self.P["leg"] / 0.9
        self.stride = STRIDE[variant]
        self._dance = None

    def duration(self, clip):
        return DURATION[clip] * self.tempo

    def speed(self, clip):
        """Ground speed (m/s) that matches the clip at playback rate 1 (0 for clips in place)."""
        if clip == "walk":
            return self.stride / self.duration("walk")
        if clip in ("carry", "carry_pole"):
            return self.stride * (0.88 if not self.toddler else 1.0) / self.duration(clip)
        if clip == "run":
            return self.run_stride() / self.duration("run")
        return 0.0

    def run_stride(self):
        return self.stride * (1.6 if self.elder else 1.7 if self.toddler else 1.9)

    def side_speed(self, clip):
        """Sideways speed (m/s, toward the character's right) of clips that travel sideways."""
        return SIDE_SPEED if clip == "dance" and not self.toddler else 0.0


def clips_for(variant):
    variant = ALIAS.get(variant, variant)
    return [c for c in CLIPS if c not in SKIP.get(variant, ())]


def bump(t, c, w):
    """Smooth window around phase c (wrapping) with half width w."""
    d = (t - c + 0.5) % 1.0 - 0.5
    x = 1.0 - min(abs(d) / w, 1.0)
    return x * x * (3 - 2 * x)


def ease_seq(t, keys):
    """Piecewise smooth interpolation through (t, value) keys (values may be arrays)."""
    if t <= keys[0][0]:
        return np.asarray(keys[0][1], float)
    for (t0, v0), (t1, v1) in zip(keys, keys[1:]):
        if t <= t1:
            u = smooth((t - t0) / max(t1 - t0, 1e-6))
            return np.asarray(v0, float) + (np.asarray(v1, float) - np.asarray(v0, float)) * u
    return np.asarray(keys[-1][1], float)


def _v(x, S):
    return np.asarray(x(S) if callable(x) else x, float)


# ------------------------------------------------------------------------------------- building blocks

def posture(p, ctx, extra_pitch=0.0):
    """Stance offsets every clip starts from: elders stoop, children stand tall, toddlers lead with the belly."""
    k = ctx.stoop
    if k > 0:
        p.local["spine"] = R(pitch=10 * k + extra_pitch * 0.5)
        p.local["chest"] = R(pitch=13 * k + extra_pitch * 0.5)
        p.local["neck"] = R(pitch=-6 * k)
        p.local["head"] = R(pitch=-10 * k)
        p.root_t = p.root_t + np.array([0, 0.02, -0.03]) * k
    elif ctx.toddler:
        p.local["spine"] = R(pitch=-5 + extra_pitch * 0.5)
        p.local["chest"] = R(pitch=-2 + extra_pitch * 0.5)
        p.local["neck"] = R(pitch=4)
        p.local["head"] = R(pitch=2)
    else:
        p.local["spine"] = R(pitch=2 + extra_pitch * 0.5)
        p.local["chest"] = R(pitch=-1 + extra_pitch * 0.5)
        p.local["neck"] = R(pitch=2)
        p.local["head"] = R(pitch=-2)


def mul(p, bone, Rm):
    p.local[bone] = p.local.get(bone, I3) @ Rm


def plant_feet(p, ctx, spread=1.0, fwd_L=0.0, fwd_R=0.0, toe_out=8.0, yaw=0.0):
    """IK both ankles to the ground at the rest stance (feet flat)."""
    sk = ctx.sk
    for s, fw in (("L", fwd_L), ("R", fwd_R)):
        a = sk.r("foot_" + s).copy()
        a[0] *= spread
        a[1] -= fw
        sx = 1 if s == "L" else -1
        pole = norm(np.array([sx * 0.12, -1.0, 0.0]))
        p.ik["leg_" + s] = (a, pole)
        p.world["foot_" + s] = R(yaw=sx * toe_out + yaw)


def relaxed_arms(p, ctx, swing=0.0, bend=14.0, inward=3.0, phase_l=0.0, phase_r=0.0):
    for s, sx, ph in (("L", 1, phase_l), ("R", -1, phase_r)):
        p.local["arm_" + s] = R(pitch=ph, roll=sx * inward)
        p.local["fore_" + s] = R(pitch=-bend - max(0.0, -ph) * 0.4, yaw=sx * 6)
        p.local["hand_" + s] = R(pitch=-6, roll=sx * 4)


def palm_point(S, sk, side):
    """Centre of the closed grip (where a tool haft passes through the curled fingers)."""
    b = IDX["hand_" + side]
    return S.H[b] + S.W[b] @ sk.grip_off[side]


def hand_target(S, sk, side, point):
    """Wrist target that puts the grip roughly at `point` with the hand continuing the arm."""
    sh = S.H[IDX["arm_" + side]]
    d = norm(np.asarray(point) - sh)
    return np.asarray(point) - d * np.linalg.norm(sk.grip_off[side])


def arm_pole(side, out=1.0, back=0.6, down=-0.4):
    sx = 1 if side == "L" else -1
    return norm(np.array([sx * out, back, down]))


def palm_offset(sk, side):
    """Wrist to the middle of the palm's skin."""
    return sk.hand_d[side] * sk.P["hand"] * 0.3 + sk.hand_n[side] * sk.palm_w * 0.2


def place_hand(p, sk, side, point, d_dir, n_dir, pole, pose=None):
    """Puts the middle of the palm at `point`, the fingers along `d_dir` and the palm facing `n_dir`
    (each a vector or callable(S)): an IK target for the wrist plus a world rotation for the hand."""
    def W(S):
        return aim(sk.hand_d[side], sk.hand_n[side], _v(d_dir, S), _v(n_dir, S))

    def target(S):
        return _v(point, S) - W(S) @ palm_offset(sk, side), _v(pole, S)
    p.ik["arm_" + side] = target
    p.world["hand_" + side] = W
    if pose is not None:
        p.hands[side] = pose


def grip(p, sk, side, point, haft, pole, pose="grip"):
    """Closes the hand around a haft through `point` running along `haft` (toward the tool's head): the
    knuckle line follows the haft and the fingers point away from the shoulder."""
    def W(S):
        h = norm(_v(haft, S))
        fwd = _v(point, S) - S.H[IDX["arm_" + side]]
        return aim(sk.hand_f[side], sk.hand_d[side], h, fwd)

    def target(S):
        return _v(point, S) - W(S) @ sk.grip_off[side], _v(pole, S)
    p.ik["arm_" + side] = target
    p.world["hand_" + side] = W
    p.hands[side] = pose


def orient_hand(p, sk, side, palm, pose=None, bend=0.0):
    """The fingers continue the forearm (bent `bend` degrees toward the palm) and the palm turns toward
    `palm` (a vector or callable(S))."""
    def W(S):
        dw = S.W[IDX["fore_" + side]] @ sk.hand_d[side]
        pv = _v(palm, S)
        pv = pv - np.dot(pv, dw) * dw
        if np.linalg.norm(pv) < 1e-6:
            return S.W[IDX["fore_" + side]]
        pv = norm(pv)
        if bend:
            b = math.radians(bend)
            dw, pv = norm(dw * math.cos(b) + pv * math.sin(b)), norm(pv * math.cos(b) - dw * math.sin(b))
        return aim(sk.hand_d[side], sk.hand_n[side], dw, pv)
    p.world["hand_" + side] = W
    if pose is not None:
        p.hands[side] = pose


def gait(p, ctx, t, stride, lift, duty=0.6, bob=0.018, sway=0.02, width=0.85):
    """Walking legs and pelvis: feet planted with IK while the ground moves backward under them."""
    sk = ctx.sk
    feet = {}
    for s, ph in (("L", 0.0), ("R", 0.5)):
        u = (t - ph) % 1.0
        sx = 1 if s == "L" else -1
        a_rest = sk.r("foot_" + s)
        x = a_rest[0] * width
        half = stride * duty / 2
        toe_len = 0.135 * ctx.scale
        heel_len = 0.05 * ctx.scale
        az = sk.P["ankle_h"]
        if u < duty:
            s01 = u / duty
            y = -half + stride * duty * s01 + a_rest[1]
            pitch = 0.0
            if s01 < 0.12:
                pitch = -14.0 * (1 - s01 / 0.12) ** 2
            if s01 > 0.62:
                pitch = 30.0 * ((s01 - 0.62) / 0.38) ** 1.6
            z = 0.0
        else:
            s01 = (u - duty) / (1 - duty)
            e = smooth(s01)
            y = half - stride * duty * e + a_rest[1]
            z = lift * math.sin(math.pi * min(1.0, s01 ** 0.85)) ** 1.2
            pitch = lerp(30.0, -14.0, smoothstep(0.0, 0.85, s01))
        if ctx.toddler:
            pitch *= 0.35  # flat-footed
        ankle = np.array([x, y, az + z])
        if pitch > 0:  # heel off: pivot on the ball of the foot
            ball = np.array([x, y - toe_len, 0.0])
            ankle = ball + rx(math.radians(pitch)) @ (np.array([x, y, az]) - ball) + np.array([0, 0, z])
        elif pitch < 0:  # toe up: pivot on the heel
            heel = np.array([x, y + heel_len, 0.0])
            ankle = heel + rx(math.radians(pitch)) @ (np.array([x, y, az]) - heel) + np.array([0, 0, z])
        feet[s] = (ankle, pitch)
        pole = norm(np.array([sx * (0.1 if not ctx.toddler else 0.35), -1.0, 0.0]))
        p.ik["leg_" + s] = (ankle, pole)
        p.world["foot_" + s] = R(pitch=pitch, yaw=sx * (5 if not ctx.toddler else 14))
    # pelvis: highest at mid stance, lowest after each heel strike; sways over the stance foot
    c = math.cos(TAU * 2 * (t - 0.22))
    z = -0.022 * ctx.scale + bob * c
    # never overstretch a leg
    hip_rest = sk.r("thigh_L")[2]
    l1, l2 = sk.len["leg_L"]
    reach = (l1 + l2) * 0.985
    for s in "LR":
        ankle = feet[s][0]
        hip = sk.r("thigh_" + s) + np.array([0, 0, z])
        dxy = np.hypot(hip[0] - ankle[0], hip[1] - ankle[1])
        zmax = ankle[2] + math.sqrt(max(reach * reach - dxy * dxy, 0.01)) - hip_rest
        z = min(z, zmax)
    p.root_t = p.root_t + np.array([sway * math.sin(TAU * t), 0.0, z])
    roll = -3.5 * ctx.amp * (2.2 if ctx.toddler else 1.0)
    p.local["pelvis"] = R(roll=roll * math.sin(TAU * t), yaw=-5.0 * ctx.amp * math.cos(TAU * t))
    return feet


def chest_pt(S, sk, local):
    return S.pt("chest", np.asarray(local, float))


def hang_point(sk, side):
    """Where the palm hangs at rest, relative to the chest joint."""
    return sk.r("hand_" + side) + palm_offset(sk, side) - sk.r("chest")


def toward_body(S, side):
    sx = 1 if side == "L" else -1
    return S.W[IDX["chest"]] @ np.array([-sx, 0.15, 0.0])


# ------------------------------------------------------------------------------------- per-variant arms

def baby_hold(p, ctx, t, both=True, rock=0.0):
    """Mother: the left forearm under the baby in its sling, the right hand on its back."""
    sk = ctx.sk
    a = sk.baby_anchor() - sk.r("chest")
    place_hand(p, sk, "L", lambda S: chest_pt(S, sk, a + np.array([0.0, 0.01, -0.1 + 0.01 * rock])),
               lambda S: S.W[IDX["chest"]] @ norm(np.array([-1.0, -0.25, 0.1])),
               lambda S: S.W[IDX["chest"]] @ np.array([0.0, 0.25, 1.0]),
               arm_pole("L", 1.0, 0.2, -0.8), pose="cup")
    if both:
        place_hand(p, sk, "R", lambda S: chest_pt(S, sk, a + np.array([-0.02, -0.07, 0.03 + 0.015 * rock])),
                   lambda S: S.W[IDX["chest"]] @ norm(np.array([0.7, 0.0, 0.7])),
                   lambda S: S.W[IDX["chest"]] @ np.array([0.0, 1.0, 0.1]),
                   arm_pole("R", 1.0, 0.3, -0.6), pose="flat")


def strap_hold(p, ctx, side="R"):
    """Gatherer: a hand on the satchel strap across the chest."""
    sk = ctx.sk
    P = sk.P
    place_hand(p, sk, side, lambda S: chest_pt(S, sk, [0.03, -P["chest_d"] - 0.035, 0.02]),
               lambda S: S.W[IDX["chest"]] @ norm(np.array([0.55, 0.0, 0.85])),
               lambda S: S.W[IDX["chest"]] @ np.array([0.0, 1.0, 0.0]),
               arm_pole(side, 1.0, 0.4, -0.5), pose="hold")


def hips_hand(p, ctx, side="L"):
    sk = ctx.sk
    sx = 1 if side == "L" else -1
    r = sk.P["hip_r"] + 0.035
    place_hand(p, sk, side, lambda S: S.pt("pelvis", [sx * r, -0.015, 0.075]),
               lambda S: S.W[IDX["pelvis"]] @ norm(np.array([sx * 0.1, -0.75, -0.65])),
               lambda S: S.W[IDX["pelvis"]] @ np.array([-sx, 0.15, 0.0]),
               arm_pole(side, 1.0, 0.5, -0.1), pose="flat")


def thumbs_in_sash(p, ctx):
    sk = ctx.sk
    for s, sx in (("L", 1), ("R", -1)):
        place_hand(p, sk, s, lambda S, sx=sx: S.pt("spine", [sx * 0.1, -sk.P["chest_d"] - 0.04, -0.075]),
                   lambda S: S.W[IDX["spine"]] @ norm(np.array([0.0, -0.3, -1.0])),
                   lambda S: S.W[IDX["spine"]] @ np.array([0.0, 1.0, 0.0]),
                   arm_pole(s, 1.0, 0.7, -0.2), pose="hook")


def hands_behind(p, ctx):
    sk = ctx.sk
    for s, sx, dz in (("L", 1, 0.0), ("R", -1, 0.03)):
        place_hand(p, sk, s, lambda S, sx=sx, dz=dz: S.pt("pelvis", [sx * 0.035, sk.P["chest_d"] + 0.11, 0.06 + dz]),
                   lambda S, sx=sx: S.W[IDX["pelvis"]] @ norm(np.array([-sx * 0.8, 0.2, -0.5])),
                   lambda S: S.W[IDX["pelvis"]] @ np.array([0.0, -1.0, 0.0]),
                   arm_pole(s, 1.0, 0.3, -0.6), pose="hold")


def arms_for(p, ctx, t, clip="idle"):
    """Variant habits while standing or walking (return True when both arms are taken)."""
    v = ctx.v
    if v == "mother":
        baby_hold(p, ctx, t, both=clip == "idle", rock=math.sin(TAU * 2 * t))
        return clip == "idle"
    if clip != "idle":
        return False
    if v == "woman":
        hips_hand(p, ctx, "L")
    elif v == "man":
        # M8: hands on the hips, a proud stance that reads from above (thumbs in the sash looked stiff)
        hips_hand(p, ctx, "L")
        hips_hand(p, ctx, "R")
        return True
    elif v == "gatherer":
        strap_hold(p, ctx, "R")
    elif v == "elder_man":
        hands_behind(p, ctx)
        return True
    return False


# ------------------------------------------------------------------------------------- clips

def idle(ctx, t):
    p = Pose()
    sk = ctx.sk
    posture(p, ctx)
    w = math.sin(TAU * t)
    breath = math.sin(TAU * 2 * t)
    if ctx.toddler:
        return toddler_idle(p, ctx, t)
    p.root_t = p.root_t + np.array([0.022 * w, 0.0, -0.012 - 0.008 * abs(w)]) * (0.6 if ctx.elder else 1.0)
    p.local["pelvis"] = R(roll=-3.0 * w, yaw=2.0 * math.sin(TAU * t + 1.0))
    mul(p, "spine", R(roll=2.0 * w))
    mul(p, "chest", R(pitch=-1.2 * breath, roll=1.2 * w))
    # glances: left, then right, a nod
    look = 32 * bump(t, 0.28, 0.16) - 38 * bump(t, 0.7, 0.14)
    if ctx.child:
        look += 25 * bump(t, 0.5, 0.08) - 20 * bump(t, 0.05, 0.08)
    mul(p, "neck", R(yaw=look * 0.4))
    mul(p, "head", R(yaw=look * 0.6, pitch=4 * bump(t, 0.5, 0.1) - 3 * breath * 0.3, roll=3 * w))
    plant_feet(p, ctx, spread=1.05 if not ctx.child else 1.0)
    relaxed_arms(p, ctx, bend=16, phase_l=2.0 * w, phase_r=-2.0 * w)
    if ctx.child:
        # fidgety: up on the toes now and then, arms swinging
        k = bump(t, 0.5, 0.12)
        p.root_t = p.root_t + np.array([0, 0, 0.02 * k])
        relaxed_arms(p, ctx, bend=20, phase_l=-14 * math.sin(TAU * 2 * t), phase_r=14 * math.sin(TAU * 2 * t))
        p.hands["L"] = p.hands["R"] = hand_mix("relaxed", "open", 0.3 + 0.3 * k)
    if ctx.v in STAFF:
        staff_stand(p, ctx, t)
    else:
        arms_for(p, ctx, t, "idle")
    return p


def toddler_idle(p, ctx, t):
    sk = ctx.sk
    w = math.sin(TAU * t)
    p.root_t = p.root_t + np.array([0.025 * w, 0.0, -0.008 + 0.012 * bump(t, 0.5, 0.1)])
    p.local["pelvis"] = R(roll=-6.0 * w)
    mul(p, "spine", R(roll=4.0 * w))
    look = 40 * bump(t, 0.25, 0.15) - 40 * bump(t, 0.72, 0.15)
    mul(p, "neck", R(yaw=look * 0.4))
    mul(p, "head", R(yaw=look * 0.6, roll=-6 * w, pitch=-6 * bump(t, 0.5, 0.12)))
    plant_feet(p, ctx, spread=1.25, toe_out=16)
    for s, sx in (("L", 1), ("R", -1)):
        p.local["arm_" + s] = R(pitch=-10 - 6 * math.sin(TAU * t + sx), roll=-sx * 22)
        p.local["fore_" + s] = R(pitch=-30, yaw=sx * 10)
        p.local["hand_" + s] = R(pitch=-10)
    p.hands["L"] = p.hands["R"] = "relaxed"
    return p


def staff_stand(p, ctx, t):
    sk = ctx.sk
    tip = np.array([-0.3 * ctx.scale, -0.22, 0.0])
    top = np.array([-0.24, -0.12, sk.P["leg"] * 1.18])
    d = norm(top - tip)

    def staff(S):
        return aim([0, 0, 1], [0, -1, 0], d, [0, -1, 0]), tip, True
    p.props["staff"] = staff
    g = tip + d * sk.P["leg"] * 1.0
    grip(p, sk, "R", g, d, arm_pole("R", 1.0, 0.4, -0.5))
    # the other hand rests over it
    place_hand(p, sk, "L", g + np.array([0.0, -0.01, 0.075]) + d * 0.02,
               lambda S: norm(np.array([-0.6, -0.5, -0.4])), np.array([0.0, 0.0, -1.0]),
               arm_pole("L", 0.6, 0.2, -0.9), pose="hold")


def walk(ctx, t, carrying=False, pole=False):
    p = Pose()
    carrying = carrying or pole
    sk = ctx.sk
    a = ctx.amp
    posture(p, ctx, extra_pitch=4 if not carrying else -2)
    stride = ctx.stride * (0.88 if carrying and not ctx.toddler else 1.0)
    lift = (0.07 if not ctx.elder else 0.045) * ctx.scale * (1.4 if ctx.child else 1.0)
    bob = 0.016 * (1.8 if ctx.child else 0.7 if ctx.elder else 1.0) * ctx.scale
    if ctx.toddler:
        gait(p, ctx, t, stride, lift * 0.9, duty=0.62, bob=bob * 0.8, sway=0.03, width=1.3)
    else:
        gait(p, ctx, t, stride, lift, bob=bob, sway=0.016 if ctx.female else 0.011)
    twist = 6.0 * a * (0.3 if carrying else 1.0)
    mul(p, "spine", R(yaw=twist * 0.4 * math.cos(TAU * t)))
    mul(p, "chest", R(yaw=twist * math.cos(TAU * t), roll=1.5 * math.sin(TAU * t)))
    # head steady in the world
    pel_yaw = -5.0 * a * math.cos(TAU * t)
    mul(p, "head", R(yaw=-(pel_yaw + twist * 1.4 * math.cos(TAU * t)) * 0.8,
                     pitch=1.5 * math.cos(TAU * 2 * (t - 0.25))))
    lag = 0.04
    sw = (22.0 if not ctx.elder else 12.0) * a
    relaxed_arms(p, ctx, bend=18, phase_l=sw * math.cos(TAU * (t - lag)), phase_r=-sw * math.cos(TAU * (t - lag)))
    p.hands["L"] = p.hands["R"] = hand_mix("relaxed", "hold", 0.25)
    if ctx.toddler:
        # arms out for balance
        for s, sx in (("L", 1), ("R", -1)):
            p.local["arm_" + s] = R(pitch=-12 + 8 * sx * math.cos(TAU * t), roll=-sx * 28)
            p.local["fore_" + s] = R(pitch=-35, yaw=sx * 8)
        mul(p, "head", R(roll=5 * math.sin(TAU * t)))
        return p
    if ctx.child:
        mul(p, "head", R(roll=4 * math.sin(TAU * t)))
    if pole:
        pole_upper(p, ctx, t)
    elif carrying:
        carry_upper(p, ctx, t, sw)
    elif ctx.v == "elder_man":
        hands_behind(p, ctx)
    elif ctx.v in STAFF:
        staff_walk(p, ctx, t, stride)
    else:
        arms_for(p, ctx, t, "walk")
    return p


def staff_walk(p, ctx, t, stride):
    """The stick moves with the left foot (diagonal gait): planted while that foot is down."""
    sk = ctx.sk
    duty = 0.6
    u = t % 1.0
    half = stride * duty / 2
    if u < duty:
        y = -half + stride * duty * (u / duty) - 0.1
        z = 0.0
    else:
        s01 = (u - duty) / (1 - duty)
        y = half - stride * duty * smooth(s01) - 0.1
        z = 0.06 * math.sin(math.pi * s01)
    tip = np.array([-0.3 * ctx.scale, y, z])
    hand = np.array([-0.25 * ctx.scale, -0.12 + 0.25 * (y + 0.1), sk.P["leg"] * 1.0])
    d = norm(hand - tip)

    def staff(S):
        g = palm_point(S, sk, "R")
        dd = norm(g - tip)
        return aim([0, 0, 1], [0, -1, 0], dd, [0, -1, 0]), g - dd * sk.P["leg"] * 1.0, True
    p.props["staff"] = staff
    grip(p, sk, "R", hand, d, arm_pole("R", 1.0, 0.5, -0.4))


def carry_upper(p, ctx, t, sw):
    sk = ctx.sk
    on_head = ctx.female
    if on_head:
        def load(S):
            hb = IDX["head"]
            # follow the head's position but only a damped share of its rotation
            top = S.H[hb] + S.W[hb] @ np.array([0, -0.01, sk.P["head"] * 0.86])
            return rz(math.radians(10)), top, True
        p.props["load"] = load
        ps = min(1.0, max(0.72, ctx.scale))  # vbody.prop_scale
        side = "R" if ctx.v == "mother" else "L"
        sx = 1 if side == "L" else -1
        place_hand(p, sk, side, lambda S: load(S)[1] + np.array([sx * 0.15, -0.02, 0.07]) * ps,
                   np.array([sx * 0.15, -0.1, 1.0]), np.array([-sx, 0.0, 0.1]),
                   arm_pole(side, 1.0, 0.2, 0.6), pose="hold")
        if ctx.v == "mother":
            baby_hold(p, ctx, t, both=False)
        mul(p, "head", R(pitch=-2))
        mul(p, "neck", R(pitch=-2))
    else:
        def load(S):
            cb = IDX["clav_R"]
            sh = S.H[IDX["arm_R"]] + S.W[cb] @ np.array([0.03, 0.0, 0.06])
            return S.W[cb] @ rz(math.radians(90)) @ R(roll=-8), sh, True
        p.props["load"] = load
        place_hand(p, sk, "R", lambda S: load(S)[1] + S.W[IDX["chest"]] @ np.array([-0.02, -0.14, 0.11]),
                   lambda S: S.W[IDX["chest"]] @ norm(np.array([0.2, 0.3, 1.0])),
                   lambda S: S.W[IDX["chest"]] @ np.array([0.2, 0.0, -1.0]) + np.array([0, 0, 0.4]),
                   arm_pole("R", 1.0, -0.2, -0.6), pose="hold")
        mul(p, "head", R(yaw=8, roll=6))


def carry(ctx, t):
    return walk(ctx, t, carrying=not ctx.toddler)


def chop(ctx, t):
    """Two-handed overhead chop onto a block in front: lift, hang, strike, bounce."""
    if ctx.toddler:
        return dig(ctx, t)
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    # swing angle of the arms above forward-horizontal (degrees)
    alpha = float(ease_seq(t, [(0.0, -58), (0.08, -50), (0.42, 112), (0.6, 118), (0.74, -62), (0.79, -56),
                               (0.84, -60), (1.0, -58)]))
    strike = bump(t, 0.76, 0.12)
    wind = smoothstep(0.1, 0.42, t) * (1 - smoothstep(0.6, 0.74, t))
    posture(p, ctx)
    p.root_t = p.root_t + np.array([0.0, 0.02 + 0.03 * strike, -0.06 * sc - 0.05 * strike * sc + 0.02 * wind])
    mul(p, "spine", R(pitch=14 * strike + 8 - 10 * wind))
    mul(p, "chest", R(pitch=12 * strike + 6 - 8 * wind))
    mul(p, "head", R(pitch=6 * strike - 10 * wind))
    p.local["pelvis"] = R(pitch=6 * strike, yaw=-6)
    skirted = ctx.female or ctx.elder
    plant_feet(p, ctx, spread=1.4 if skirted else 1.9, fwd_L=0.14 * sc, fwd_R=-0.1 * sc, toe_out=14)
    reach = (sk.P["upper_arm"] + sk.P["forearm"]) * 0.78

    def haft_dir():
        beta = alpha + lerp(4.0, 72.0, smoothstep(-60, 112, alpha))
        b = math.radians(beta)
        return np.array([0.0, -math.cos(b), math.sin(b)])

    mid = (sk.r("arm_L") + sk.r("arm_R")) / 2 - sk.r("chest")

    def grip_pt(S):
        # shoulder midpoint from the chest (the right arm isn't solved yet when the left one is)
        c = S.pt("chest", mid)
        a_ = math.radians(alpha)
        return c + np.array([0.0, -math.cos(a_) * reach, math.sin(a_) * reach])

    grip(p, sk, "R", grip_pt, lambda S: haft_dir(), arm_pole("R", 1.0, 0.2, -0.6))
    grip(p, sk, "L", lambda S: grip_pt(S) + haft_dir() * 0.11 * sc, lambda S: haft_dir(), arm_pole("L", 1.0, 0.2, -0.6))

    def tool(S):
        g = palm_point(S, sk, "R")
        d = haft_dir()
        return aim([0, 0, 1], [0, -1, 0], d, np.array([0, 0, 1.0]) if abs(d[2]) < 0.9 else np.array([0, -1.0, 0])), g, True
    p.props["axe"] = tool
    return p


def farm(ctx, t):
    """Hoeing: raise, strike into the soil ahead, drag it back."""
    if ctx.toddler:
        return dig(ctx, (t + 0.37) % 1.0)
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    # haft angle above horizontal (pointing forward from the hands) and grip height/forward offset
    gam = float(ease_seq(t, [(0.0, -36), (0.12, -30), (0.42, 32), (0.52, 36), (0.62, -40), (0.68, -36),
                             (0.92, -34), (1.0, -36)]))
    gz = float(ease_seq(t, [(0.0, 0.84), (0.42, 1.12), (0.52, 1.14), (0.62, 0.86), (0.92, 0.82), (1.0, 0.84)]))
    gy = float(ease_seq(t, [(0.0, -0.12), (0.42, -0.26), (0.62, -0.3), (0.92, -0.1), (1.0, -0.12)]))
    strike = bump(t, 0.64, 0.1)
    drag = smoothstep(0.66, 0.92, t) * (1 - smoothstep(0.92, 1.0, t))
    posture(p, ctx)
    p.root_t = p.root_t + np.array([0.0, 0.03, -0.05 * sc - 0.04 * strike * sc])
    mul(p, "spine", R(pitch=16 + 10 * strike - 6 * (gz - 0.84) / 0.3 + 4 * drag))
    mul(p, "chest", R(pitch=8 + 8 * strike, yaw=-4))
    mul(p, "head", R(pitch=8))
    p.local["pelvis"] = R(yaw=-8)
    plant_feet(p, ctx, spread=1.3 if (ctx.female or ctx.elder) else 1.6, fwd_L=0.18 * sc, fwd_R=-0.12 * sc, toe_out=12)
    g_rel = np.array([-0.05, gy, gz]) * np.array([1, sc, sc])

    def haft():
        g_ = math.radians(gam)
        return np.array([0.0, -math.cos(g_), math.sin(g_)])

    grip(p, sk, "R", g_rel, lambda S: haft(), arm_pole("R", 1.0, 0.4, -0.5))
    grip(p, sk, "L", lambda S: g_rel + haft() * 0.34 * sc, lambda S: haft(), arm_pole("L", 1.0, 0.1, -0.7))

    def tool(S):
        g = palm_point(S, sk, "R")
        d = haft()
        return aim([0, 0, 1], [0, -1, 0], d, [0, 0, -1.0]), g, True
    p.props["hoe"] = tool
    return p


def dig(ctx, t):
    """Toddler at play: squatting, patting and scooping the earth with both hands."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    l1, l2 = sk.len["leg_L"]
    hip_z = sk.P["ankle_h"] + 0.1 * sc
    p.root_t = np.array([0.0, 0.05 * sc, hip_z - sk.r("thigh_L")[2]])
    p.local["pelvis"] = R(pitch=-20)
    p.local["spine"] = R(pitch=34 + 6 * math.sin(TAU * 2 * t))
    p.local["chest"] = R(pitch=16)
    p.local["neck"] = R(pitch=-12)
    p.local["head"] = R(pitch=-14 + 8 * bump(t, 0.6, 0.1), roll=6 * math.sin(TAU * t))
    for s, sx in (("L", 1), ("R", -1)):
        hx = sk.r("thigh_" + s)[0]
        ankle = np.array([hx * 2.2, 0.02 * sc, sk.P["ankle_h"]])
        p.ik["leg_" + s] = (ankle, norm(np.array([sx * 0.7, -1.0, 0.4])))
        p.world["foot_" + s] = R(yaw=sx * 22)
    for s, sx, ph in (("L", 1, 0.0), ("R", -1, 0.5)):
        pat = max(0.0, math.sin(TAU * 2 * (t + ph)))
        g = np.array([sx * 0.08 * sc, -0.2 * sc, 0.02 + 0.08 * sc * pat])
        place_hand(p, sk, s, g, np.array([-sx * 0.2, -1.0, -0.2]), np.array([0.0, 0.0, -1.0]),
                   arm_pole(s, 1.0, 0.4, -0.2), pose=hand_mix("flat", "cup", pat))
    return p


def leg_to(p, ctx, side, knee, ankle, foot_dir, foot_up=(0, 0, 1)):
    """Places a leg by aiming the thigh at a knee point and the shin at an ankle point (world, after
    the pelvis is posed); the foot points along foot_dir."""
    sk = ctx.sk
    rest_k = sk.r("shin_" + side) - sk.r("thigh_" + side)
    rest_a = sk.r("foot_" + side) - sk.r("shin_" + side)
    pole_rest = np.array([0, -1.0, 0])

    def thigh(S):
        h = S.H[IDX["thigh_" + side]]
        return aim(rest_k, pole_rest, np.asarray(knee) - h, _knee_pole(h, knee, ankle))

    def shin(S):
        k = S.H[IDX["shin_" + side]]
        d = np.asarray(ankle) - k
        h = S.H[IDX["thigh_" + side]]
        return aim(rest_a, pole_rest, d, _knee_pole(h, knee, ankle))
    p.world["thigh_" + side] = thigh
    p.world["shin_" + side] = shin
    p.world["foot_" + side] = aim([0, -1.0, 0], [0, 0, 1.0], foot_dir, foot_up)


def _knee_pole(h, k, a):
    """Direction the knee points (away from the hip-ankle line)."""
    h, k, a = (np.asarray(x, float) for x in (h, k, a))
    ha = a - h
    t = np.dot(k - h, ha) / max(np.dot(ha, ha), 1e-9)
    v = k - (h + ha * t)
    return norm(v) if np.linalg.norm(v) > 1e-6 else np.array([0, -1.0, 0])


def kneel_legs(p, ctx, sit_back):
    """Knees on the ground ahead of the hips, shins flat behind, feet pointing back."""
    sk = ctx.sk
    l1, l2 = sk.len["leg_L"]
    th = math.radians(lerp(4.0, 48.0, sit_back))
    knee_y = -0.08 * ctx.scale
    knee_z = 0.055 * ctx.scale
    hip_z = knee_z + l1 * math.cos(th)
    hip_y = knee_y + l1 * math.sin(th)
    p.root_t = p.root_t + np.array([0, hip_y, hip_z - sk.r("thigh_L")[2]])
    for s, sx in (("L", 1), ("R", -1)):
        hx = sk.r("thigh_" + s)[0]
        knee = np.array([hx * 1.25, knee_y, knee_z])
        ankle = knee + np.array([sx * -0.01, l2 * 0.985, sk.P["ankle_h"] * 0.55 - knee_z])
        leg_to(p, ctx, s, knee, ankle, np.array([sx * -0.1, 1.0, -0.25]), foot_up=(0, 0, 1))


def pray(ctx, t):
    """Kneeling: arms rise to the sky, a deep bow with hands to the earth, rise again. The shrine keeper
    holds her arms up longer."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    keeper = ctx.v == "keeper"
    up_end = 0.5 if keeper else 0.44
    up = ease_seq(t, [(0.0, 0.0), (0.2, 1.0), (up_end, 1.0), (up_end + 0.12, 0.0), (1.0, 0.0)])[()]
    bow = ease_seq(t, [(0.0, 0.0), (up_end, 0.0), (up_end + 0.18, 1.0), (0.84, 1.0), (0.97, 0.0), (1.0, 0.0)])[()]
    if ctx.v == "mother":
        bow *= 0.55  # the baby in its sling
    sit_back = 0.25 + 0.6 * bow
    kneel_legs(p, ctx, sit_back)
    sway = math.sin(TAU * 2 * t) * up
    raise_k = 1.12 if keeper else 1.0
    p.local["pelvis"] = R(pitch=-4 * up + 26 * bow)
    p.local["spine"] = R(pitch=-6 * up * raise_k + 26 * bow + 8 * ctx.stoop, roll=2 * sway)
    p.local["chest"] = R(pitch=-8 * up * raise_k + 22 * bow + 8 * ctx.stoop, roll=2 * sway)
    p.local["neck"] = R(pitch=-10 * up + 10 * bow)
    p.local["head"] = R(pitch=-18 * up * raise_k + 12 * bow + 6 * (1 - up) * (1 - bow))
    for s, sx in (("L", 1), ("R", -1)):
        # arms: from hanging at the sides, up into a wide V (palms to the sky), then forward to the ground
        raise_ = up
        p.local["arm_" + s] = R(pitch=-40 * bow - 30 * raise_ * (1 - bow),
                                roll=-sx * (150 * raise_ * raise_k * (1 - bow)) + sx * 4)
        p.local["fore_" + s] = R(pitch=-10 - 12 * raise_ - 30 * bow, yaw=sx * 10)
        p.local["hand_" + s] = R(pitch=-20 * raise_ + 30 * bow, roll=sx * 10 * raise_)
        if bow > 0.5:
            ground = np.array([sx * 0.16 * sc, -0.44 * sc, 0.012])
            place_hand(p, sk, s, ground, np.array([-sx * 0.25, -1.0, 0.0]), np.array([0.0, 0.0, -1.0]),
                       arm_pole(s, 1.0, 0.4, 0.3), pose="flat")
        else:
            # palms open to the sky as the arms rise
            orient_hand(p, sk, s, lambda S, sx=sx: np.array([-sx * 0.3, -0.5, 1.0]),
                        pose=hand_mix("relaxed", "open", up), bend=-10 * up)
    return p


# ---- the ring dance

class _DancePlan:
    pass


def _dance_plan(ctx):
    """Footsteps of the travelling ring dance: the body moves to its right at the side speed, each foot
    stays planted in the world between steps, and spinners turn a full circle on beats 4-6."""
    if ctx._dance is not None:
        return ctx._dance
    pl = _DancePlan()
    D = ctx.duration("dance")
    b = D / 8
    v = ctx.side_speed("dance")
    sc = ctx.scale
    pl.D, pl.b, pl.v = D, b, v
    pl.spin = not (ctx.elder or ctx.toddler)
    hi, mid, lo = 0.13 * sc, 0.09 * sc, 0.05 * sc
    k = 0.4 if ctx.elder else (1.2 if ctx.child else 1.0)
    if pl.spin:
        swings = {"R": [(0, .5, hi), (2, .5, hi), (4.0, .32, lo), (5.0, .32, lo), (6, .5, mid)],
                  "L": [(1, .5, hi), (3, .5, hi), (4.5, .32, lo), (5.5, .32, lo), (7, .5, mid)]}
    else:
        swings = {"R": [(0, .5, hi), (2, .5, hi), (4, .5, mid), (6, .5, mid)],
                  "L": [(1, .5, hi), (3, .5, hi), (5, .5, mid), (7, .5, mid)]}
    wide = (0.2 if not ctx.elder else 0.15) * sc
    narrow = 0.12 * sc
    pl.events = {}
    for s, sx in (("L", 1), ("R", -1)):
        evs = []
        lst = swings[s]
        n = len(lst)
        for cyc in (-1, 0, 1):
            for i, (land, dur, lift) in enumerate(lst):
                t1 = (land * b) + cyc * D
                t0 = t1 - dur * b
                nxt = lst[(i + 1) % n]
                t2 = nxt[0] * b - nxt[1] * b + cyc * D + (D if i == n - 1 else 0.0)
                tm = 0.5 * (t1 + t2)
                yaw = pl_yaw(pl, tm)
                spin_part = pl.spin and 3.6 * b < (tm % D) < 6.4 * b
                off = np.array([sx * (narrow if spin_part else wide), 0.0, 0.0])
                pos = np.array([-v * tm, 0.0, 0.0]) + rz(math.radians(yaw)) @ off
                evs.append(dict(t0=t0, t1=t1, t2=t2, pos=pos, yaw=yaw + sx * 12, lift=lift * k, spin=spin_part))
        evs.sort(key=lambda e: e["t1"])
        pl.events[s] = evs
    ctx._dance = pl
    return pl


def pl_yaw(pl, tau):
    if not pl.spin:
        return 0.0
    u = tau % pl.D
    cyc = math.floor(tau / pl.D)
    return 360.0 * smoothstep(4 * pl.b, 6 * pl.b, u) + 360.0 * cyc


def _foot_state(pl, s, tau):
    """Clip-space ankle offset (ground point), foot yaw, lift and swing amount at time tau."""
    evs = pl.events[s]
    body = np.array([-pl.v * tau, 0.0, 0.0])
    for i, e in enumerate(evs):
        if e["t0"] <= tau < e["t1"] and i > 0:
            prev = evs[i - 1]
            u = (tau - e["t0"]) / (e["t1"] - e["t0"])
            pos = prev["pos"] + (e["pos"] - prev["pos"]) * smooth(u)
            yaw = prev["yaw"] + (e["yaw"] - prev["yaw"]) * smooth(u)
            z = e["lift"] * math.sin(math.pi * u) ** 1.3
            return pos - body, yaw, z, math.sin(math.pi * u)
    last = max((e for e in evs if e["t1"] <= tau), key=lambda e: e["t1"])
    yaw = last["yaw"]
    if last["spin"]:
        # pivot on the planted foot as the body turns
        yaw += 0.6 * (pl_yaw(pl, tau) - pl_yaw(pl, last["t1"]))
    return last["pos"] - body, yaw, 0.0, 0.0


def dance(ctx, t):
    """Ring dance, 8 beats, travelling to the right: stomp-steps with hands up and claps, a full spin,
    waving steps."""
    if ctx.toddler:
        return toddler_dance(ctx, t)
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    a = ctx.amp
    pl = _dance_plan(ctx)
    tau = t * pl.D
    beat = t * 8.0
    bi = int(beat) % 8
    bf = beat - int(beat)
    posture(p, ctx)
    yaw = pl_yaw(pl, tau)
    p.root_yaw = yaw
    az = sk.P["ankle_h"]
    feet = {}
    for s, sx in (("L", 1), ("R", -1)):
        g, fy, z, sw = _foot_state(pl, s, tau)
        ankle = g + np.array([0.0, 0.0, az + z])
        feet[s] = (ankle, sw)
        pole_yaw = 0.5 * (fy - sx * 12) + 0.5 * yaw
        p.ik["leg_" + s] = (ankle, rz(math.radians(pole_yaw)) @ norm(np.array([sx * 0.3, -1.0, 0.0])))
        p.world["foot_" + s] = R(pitch=-12 * sw, yaw=fy)
    # pelvis over the planted foot, dipping as a foot stamps down
    wl = 1.0 - feet["L"][1]
    wr = 1.0 - feet["R"][1]
    cx = (feet["L"][0][0] * wl + feet["R"][0][0] * wr) / max(wl + wr, 1e-3)
    cy = (feet["L"][0][1] * wl + feet["R"][0][1] * wr) / max(wl + wr, 1e-3)
    hop = (0.04 if not ctx.elder else 0.012) * sc * (1.5 if ctx.child else 1.0)
    stamp = max(bump(bf, 0.0, 0.18), 0.0)
    z = -0.055 * sc + hop * math.sin(math.pi * bf) ** 2 - 0.02 * sc * stamp
    hip_rest = sk.r("thigh_L")[2]
    l1, l2 = sk.len["leg_L"]
    reach = (l1 + l2) * 0.985
    for s, sx in (("L", 1), ("R", -1)):
        ankle = feet[s][0]
        hip = rz(math.radians(yaw)) @ sk.r("thigh_" + s) + np.array([cx * 0.4, cy * 0.4, z])
        dxy = np.hypot(hip[0] - ankle[0], hip[1] - ankle[1])
        zmax = ankle[2] + math.sqrt(max(reach * reach - dxy * dxy, 0.01)) - hip_rest
        z = min(z, zmax)
    p.root_t = p.root_t + np.array([cx * 0.4, cy * 0.4, z])
    side = 1 if bi % 2 == 0 else -1
    sway = math.sin(math.pi * beat)
    p.local["pelvis"] = R(roll=6 * a * sway * side)
    mul(p, "spine", R(roll=-4 * a * sway * side, pitch=-4))
    mul(p, "chest", R(roll=-3 * a * sway * side))
    mul(p, "head", R(roll=8 * math.sin(math.pi * beat * 0.5), pitch=-8))
    arms_up = 1.0 if not ctx.elder else 0.45
    clap = 0.0
    if bi < 4:
        clap = max(0.0, math.cos(math.pi * 2 * bf)) ** 8 if bi % 2 == 1 else 0.0
    wave = math.sin(TAU * beat / 2)
    for s, sx in (("L", 1), ("R", -1)):
        if bi < 4:
            # hands up in a V, clapping overhead on beats 2 and 4
            v_open = 1.0 - clap
            p.local["arm_" + s] = R(pitch=-20, roll=-sx * (125 * arms_up + 25 * v_open * arms_up - 10))
            p.local["fore_" + s] = R(pitch=-25 - 40 * clap, yaw=sx * (10 + 20 * clap))
            orient_hand(p, sk, s, lambda S, sx=sx, c=clap: S.W[IDX["chest"]] @ np.array([-sx * (0.3 + c), -1.0 + c, 0.2]),
                        pose=hand_mix("open", "flat", clap))
        elif bi < 6:
            # arms out for the spin
            p.local["arm_" + s] = R(pitch=-5, roll=-sx * 80 * arms_up)
            p.local["fore_" + s] = R(pitch=-20, yaw=sx * 5)
            orient_hand(p, sk, s, lambda S: S.W[IDX["chest"]] @ np.array([0.0, -0.3, -1.0]), pose="relaxed")
        else:
            p.local["arm_" + s] = R(pitch=-25 + 18 * wave * sx, roll=-sx * (115 + 20 * wave * sx) * arms_up)
            p.local["fore_" + s] = R(pitch=-30 - 15 * wave * sx, yaw=sx * 10)
            orient_hand(p, sk, s, lambda S, sx=sx: S.W[IDX["chest"]] @ np.array([-sx * 0.2, -1.0, 0.3]), pose="open")
        p.local["hand_" + s] = R(pitch=-10, roll=sx * 20 * math.sin(TAU * beat))
    return p


def toddler_dance(ctx, t):
    """Bouncing in place, arms going up and down, a little turn of the head."""
    p = Pose()
    sk = ctx.sk
    beat = t * 8.0
    bf = beat % 1.0
    posture(p, ctx)
    plant_feet(p, ctx, spread=1.3, toe_out=18)
    p.root_t = p.root_t + np.array([0.0, 0.0, -0.05 * ctx.scale + 0.035 * ctx.scale * math.sin(math.pi * bf) ** 2])
    p.local["pelvis"] = R(roll=8 * math.sin(math.pi * beat))
    mul(p, "head", R(roll=10 * math.sin(math.pi * beat * 0.5), pitch=-10))
    up = 0.5 + 0.5 * math.sin(TAU * beat / 2)
    for s, sx in (("L", 1), ("R", -1)):
        p.local["arm_" + s] = R(pitch=-20, roll=-sx * (40 + 110 * up))
        p.local["fore_" + s] = R(pitch=-30, yaw=sx * 10)
    p.hands["L"] = p.hands["R"] = "open"
    return p


def sit(ctx, t):
    """Cross-legged on the ground: hands on the knees, clapping along, turning to talk and laugh."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    l1, l2 = sk.len["leg_L"]
    hip_z = 0.11 * sc
    p.root_t = np.array([0, 0.04, hip_z - sk.r("thigh_L")[2]])
    lean = 8 if not ctx.elder else 18
    clapping = smoothstep(0.28, 0.32, t) * (1 - smoothstep(0.54, 0.58, t))
    laugh = bump(t, 0.68, 0.06)
    look = 30 * bump(t, 0.15, 0.1) - 36 * bump(t, 0.8, 0.1) + 15 * bump(t, 0.45, 0.15)
    p.local["pelvis"] = R(pitch=-14)
    p.local["spine"] = R(pitch=lean * 0.6 + 5 * clapping - 8 * laugh, yaw=look * 0.15)
    p.local["chest"] = R(pitch=lean * 0.6 - 6 * laugh + 1.5 * math.sin(TAU * 2 * t), yaw=look * 0.2)
    p.local["neck"] = R(pitch=-4, yaw=look * 0.3)
    p.local["head"] = R(pitch=-8 - 14 * laugh + 3 * clapping, yaw=look * 0.4, roll=4 * math.sin(TAU * t))
    knees = {}
    for s, sx in (("L", 1), ("R", -1)):
        hx = sk.r("thigh_" + s)[0]
        hip = np.array([hx, 0.04, hip_z])
        if ctx.toddler:
            # legs out in front in a V
            kd = norm(np.array([sx * 0.45, -0.9, -0.05]))
            knee = hip + kd * l1
            knee[2] = max(knee[2], 0.05 * sc)
            ankle = knee + norm(np.array([sx * 0.4, -0.9, -0.1])) * l2 * 0.98
            ankle[2] = sk.P["ankle_h"]
            leg_to(p, ctx, s, knee, ankle, norm(np.array([sx * 0.3, -0.4, 0.9])), foot_up=(0.0, 1.0, 0.3))
        else:
            # knee out to the side and forward, resting low; the ankle tucked under the other knee
            kd = norm(np.array([sx * 0.78, -0.6, 0.02]))
            knee = hip + kd * l1
            knee[2] = max(knee[2], 0.1 * sc)
            ad = norm(np.array([-sx * 0.95, -0.22, -0.05]))
            ankle = knee + ad * l2 * 0.98
            ankle[2] = sk.P["ankle_h"] * 0.6
            if s == "R":
                ankle[1] -= 0.05 * sc
                ankle[2] += 0.03 * sc
            leg_to(p, ctx, s, knee, ankle, norm(np.array([-sx * 0.6, -0.5, -0.3])), foot_up=(sx * 0.4, 0.0, 1.0))
        knees[s] = knee
    claps = math.cos(TAU * 12 * t) if clapping > 0.01 else 1.0
    if ctx.v == "mother":
        baby_hold(p, ctx, t, rock=math.sin(TAU * 2 * t))
        return p
    for s, sx in (("L", 1), ("R", -1)):
        rest_on_knee = knees[s] + np.array([-sx * 0.04, 0.0, 0.075 * sc])
        if ctx.toddler:
            rest_on_knee = knees[s] + np.array([-sx * 0.03, 0.04, 0.06 * sc])

        def pt(S, s=s, sx=sx, rk=rest_on_knee):
            mid = S.pt("chest", [sx * (0.03 + 0.06 * (0.5 + 0.5 * claps)), -0.3 * sc, -0.1 * sc])
            return lerp(rk, mid, clapping)
        place_hand(p, sk, s, pt,
                   lambda S, sx=sx: norm(lerp(np.array([-sx * 0.3, -1.0, -0.2]), np.array([0.0, -0.6, 0.8]), clapping)),
                   lambda S, sx=sx: norm(lerp(np.array([0.0, 0.0, -1.0]), np.array([-sx, 0.0, 0.0]), clapping)),
                   arm_pole(s, 1.0, 0.5, -0.4), pose=hand_mix("relaxed", "flat", clapping))
    return p


# ---- idle variants

def talk(ctx, t):
    """Chatting with someone to the right: weight shifts, nods, the hands explain and point."""
    if ctx.toddler:
        return toddler_point(ctx, t)
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    posture(p, ctx)
    shift = math.sin(TAU * 2 * t)
    p.root_t = p.root_t + np.array([0.018 * shift, 0.0, -0.012])
    p.local["pelvis"] = R(roll=-3.0 * shift, yaw=-4)
    look = -24 + 34 * bump(t, 0.56, 0.12)
    nod = 6 * (bump(t, 0.2, 0.05) + bump(t, 0.38, 0.05) + bump(t, 0.84, 0.05))
    laugh = bump(t, 0.66, 0.05)
    mul(p, "chest", R(yaw=look * 0.15, pitch=-4 * laugh))
    mul(p, "neck", R(yaw=look * 0.35))
    mul(p, "head", R(yaw=look * 0.5, pitch=nod - 10 * laugh, roll=3 * shift))
    plant_feet(p, ctx, spread=1.05 if not ctx.child else 1.0, toe_out=10)
    relaxed_arms(p, ctx, bend=18)
    if ctx.v in STAFF:
        staff_stand(p, ctx, t)
        free = ["L"]
        p.ik.pop("arm_L", None)
        p.world.pop("hand_L", None)
    elif ctx.v == "mother":
        baby_hold(p, ctx, t, both=False)
        free = ["R"]
    else:
        free = ["L", "R"]
    hang = {s: hang_point(sk, s) for s in "LR"}
    ex = {"R": np.array([-0.12, -0.33, -0.04]) * sc, "L": np.array([0.12, -0.33, -0.04]) * sc}
    lo = {s: ex[s] + np.array([0.0, 0.02, -0.06]) * sc for s in "LR"}
    pt_out = np.array([-0.36, -0.28, 0.04]) * sc
    keys = {
        "R": [(0.0, hang["R"], 0.0), (0.1, ex["R"], 1.0), (0.18, lo["R"], 1.0), (0.26, ex["R"], 1.0),
              (0.34, hang["R"] * 0.6 + ex["R"] * 0.4, 0.4), (0.44, pt_out, 2.0), (0.52, pt_out, 2.0),
              (0.62, hang["R"], 0.0), (0.72, ex["R"], 1.0), (0.8, lo["R"], 1.0), (0.88, ex["R"], 1.0),
              (1.0, hang["R"], 0.0)],
        "L": [(0.0, hang["L"], 0.0), (0.62, hang["L"], 0.0), (0.72, ex["L"], 1.0), (0.8, lo["L"], 1.0),
              (0.88, ex["L"], 1.0), (1.0, hang["L"], 0.0)],
    }
    for s in free:
        sx = 1 if s == "L" else -1
        k = keys[s]
        pos = ease_seq(t, [(kt, kp) for kt, kp, _ in k])
        g = float(ease_seq(t, [(kt, min(kg, 1.0)) for kt, _, kg in k]))
        pointing = float(ease_seq(t, [(kt, 1.0 if kg > 1.5 else 0.0) for kt, _, kg in k]))
        def d_fn(S, sx=sx, g=g, pointing=pointing):
            hangd = S.W[IDX["chest"]] @ np.array([0.0, -0.1, -1.0])
            fwd = S.W[IDX["chest"]] @ norm(np.array([-sx * 0.15, -1.0, 0.1]))
            outd = S.W[IDX["chest"]] @ norm(np.array([sx * -0.9, -0.5, 0.15]))
            return norm(lerp(lerp(hangd, fwd, g), outd, pointing))

        def n_fn(S, sx=sx, g=g, pointing=pointing):
            inward = S.W[IDX["chest"]] @ np.array([-sx, 0.1, 0.0])
            upw = S.W[IDX["chest"]] @ norm(np.array([sx * 0.25, 0.0, 1.0]))
            down = S.W[IDX["chest"]] @ np.array([0.0, 0.0, -1.0])
            return norm(lerp(lerp(inward, upw, g), down, pointing))
        place_hand(p, sk, s, lambda S, pos=pos: chest_pt(S, sk, pos), d_fn, n_fn,
                   arm_pole(s, 1.0, 0.45, -0.7),
                   pose=hand_mix(hand_mix("relaxed", "open", g), "point", pointing))
    return p


def toddler_point(ctx, t):
    """Toddler: points at something, bounces, looks back."""
    p = Pose()
    posture(p, ctx)
    toddler_idle(p, ctx, t)
    k = smoothstep(0.15, 0.3, t) * (1 - smoothstep(0.62, 0.78, t))
    p.local["arm_R"] = R(pitch=-80 * k - 10, roll=22 * (1 - k) + 10 * k)
    p.local["fore_R"] = R(pitch=-30 * (1 - k) - 5 * k)
    p.hands["R"] = hand_mix("relaxed", "point", k)
    mul(p, "head", R(yaw=-20 * k, pitch=-8 * k))
    p.root_t = p.root_t + np.array([0.0, 0.0, 0.015 * ctx.scale * k * max(0.0, math.sin(TAU * 4 * t))])
    return p


def stretch(ctx, t):
    """A long idle with one big stretch: arms overhead, lean back, arms down wide, a shoulder roll.
    Elders rub their lower back; children hop."""
    if ctx.toddler:
        return toddler_reach(ctx, t)
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    posture(p, ctx)
    w = math.sin(TAU * 2 * t)
    up = ease_seq(t, [(0.0, 0.0), (0.24, 0.0), (0.38, 1.0), (0.5, 1.0), (0.6, 0.0), (1.0, 0.0)])[()]
    wide = bump(t, 0.58, 0.07)
    roll_sh = smoothstep(0.66, 0.72, t) * (1 - smoothstep(0.86, 0.92, t))
    p.root_t = p.root_t + np.array([0.015 * w * (1 - up), 0.0, -0.012 + 0.02 * up * sc])
    p.local["pelvis"] = R(roll=-2.5 * w * (1 - up), pitch=-4 * up)
    plant_feet(p, ctx, spread=1.05)
    relaxed_arms(p, ctx, bend=16, phase_l=2.0 * w, phase_r=-2.0 * w)
    if ctx.elder:
        # hands on the lower back, lean back
        lb = ease_seq(t, [(0.0, 0.0), (0.24, 0.0), (0.34, 1.0), (0.6, 1.0), (0.7, 0.0), (1.0, 0.0)])[()]
        mul(p, "spine", R(pitch=-12 * lb))
        mul(p, "chest", R(pitch=-6 * lb))
        mul(p, "head", R(pitch=-12 * lb + 6 * bump(t, 0.8, 0.08)))
        if lb > 0.05:
            for s, sx in (("L", 1), ("R", -1)):
                place_hand(p, sk, s, lambda S, sx=sx, lb=lb: lerp(S.pt("pelvis", [sx * 0.2, 0.0, -0.25]),
                                                                   S.pt("pelvis", [sx * 0.08, sk.P["chest_d"] + 0.08, 0.1]), lb),
                           lambda S, sx=sx: S.W[IDX["pelvis"]] @ norm(np.array([-sx * 0.6, 0.0, -0.8])),
                           lambda S: S.W[IDX["pelvis"]] @ np.array([0.0, -1.0, 0.0]),
                           arm_pole(s, 1.0, 0.0, -0.4), pose="flat")
        elif ctx.v in STAFF:
            staff_stand(p, ctx, t)
        return p
    if ctx.child:
        hop = max(0.0, math.sin(TAU * 2 * (t - 0.28))) * up
        p.root_t = p.root_t + np.array([0.0, 0.0, 0.07 * sc * hop])
    mul(p, "spine", R(pitch=-10 * up))
    mul(p, "chest", R(pitch=-6 * up, roll=6 * roll_sh * math.sin(TAU * 6 * t)))
    mul(p, "neck", R(pitch=-6 * up))
    mul(p, "head", R(pitch=-16 * up + 10 * roll_sh * math.sin(TAU * 3 * t), roll=8 * roll_sh * math.cos(TAU * 3 * t)))
    for s, sx in (("L", 1), ("R", -1)):
        p.local["clav_" + s] = R(pitch=-14 * roll_sh * math.sin(TAU * 6 * t + sx), roll=-sx * 8 * up)
    if ctx.v == "mother":
        baby_hold(p, ctx, t, both=False)
        sides = ["R"]
    else:
        sides = ["L", "R"]
    for s in sides:
        sx = 1 if s == "L" else -1
        top = np.array([sx * 0.03, -0.04, 0.68]) * sc
        out = np.array([sx * 0.55, -0.05, 0.05]) * sc
        hang = hang_point(sk, s)
        rest_k = max(0.0, 1.0 - up - wide)
        pos = top * up + out * wide + hang * rest_k

        def d_fn(S, sx=sx, up=up, wide=wide, rest_k=rest_k):
            v = np.array([-sx * 0.8, 0.0, 0.6]) * up + np.array([sx, -0.2, 0.0]) * wide + np.array([0.0, -0.1, -1.0]) * rest_k
            return S.W[IDX["chest"]] @ norm(v)

        def n_fn(S, sx=sx, up=up, wide=wide, rest_k=rest_k):
            v = np.array([0.0, 0.0, 1.0]) * up + np.array([0.0, -1.0, 0.0]) * wide + np.array([-sx, 0.1, 0.0]) * rest_k
            return S.W[IDX["chest"]] @ norm(v)
        place_hand(p, sk, s, lambda S, pos=pos: chest_pt(S, sk, pos), d_fn, n_fn,
                   arm_pole(s, 1.0, 0.2 + 0.3 * rest_k, -0.2 - 0.5 * rest_k),
                   pose=hand_mix(hand_mix("relaxed", "open", up + wide), "fist", 0.3 * up))
    return p


def toddler_reach(ctx, t):
    """Toddler: reaching up with both arms (pick me up!), bouncing on the toes."""
    p = Pose()
    posture(p, ctx)
    toddler_idle(p, ctx, t)
    k = smoothstep(0.2, 0.32, t) * (1 - smoothstep(0.7, 0.82, t))
    bounce = max(0.0, math.sin(TAU * 5 * t)) * k
    p.root_t = p.root_t + np.array([0.0, 0.0, 0.02 * ctx.scale * bounce])
    for s, sx in (("L", 1), ("R", -1)):
        p.local["arm_" + s] = R(pitch=-150 * k - 10 * (1 - k), roll=-sx * (22 * (1 - k) + 12 * k))
        p.local["fore_" + s] = R(pitch=-30 * (1 - k) - 10 * k)
    p.hands["L"] = p.hands["R"] = hand_mix("relaxed", "open", k)
    mul(p, "head", R(pitch=-22 * k))
    return p


# ------------------------------------------------------------------------------------- Milestone 6 clips
# build, carry_pole, cheer, run, look_up, weary, lie (TribeDefs.ANIMS_M6). lie plays once (ONCE).

def ease_in(x):
    x = min(max(x, 0.0), 1.0)
    return x * x


def foot_on_ball(sk, s, ankle, pitch, toe_len):
    """Ankle position when the foot pitches up onto its ball (pitch > 0) about a ball fixed on the ground."""
    if pitch <= 0:
        return ankle
    ball = np.array([ankle[0], ankle[1] - toe_len, 0.0])
    return ball + rx(math.radians(pitch)) @ (np.array([ankle[0], ankle[1], sk.P["ankle_h"]]) - ball) + \
        np.array([0.0, 0.0, ankle[2] - sk.P["ankle_h"]])


def no_overstretch(p, ctx, ankles, z, yaw=0.0, xy=(0.0, 0.0)):
    """Lowest of z and the pelvis heights at which a leg would straighten past 98.5% of its reach."""
    sk = ctx.sk
    hip_rest = sk.r("thigh_L")[2]
    l1, l2 = sk.len["leg_L"]
    reach = (l1 + l2) * 0.985
    for s in "LR":
        a = ankles[s]
        hip = rz(math.radians(yaw)) @ sk.r("thigh_" + s) + np.array([xy[0], xy[1], z])
        dxy = np.hypot(hip[0] - a[0], hip[1] - a[1])
        z = min(z, a[2] + math.sqrt(max(reach * reach - dxy * dxy, 0.01)) - hip_rest)
    return z


# ---- build: driving a stake with a mallet

BUILD_STRIKES = 3
BUILD_CHECK = 0.72  # the strikes take the loop up to here; then the builder shakes the stake and looks it over


MALLET_FACE = np.array([0.0, -0.105, 0.315])  # the striking face in the mallet's frame (vbody.build_mallet)


def _build_swing(ctx, t):
    """Mallet swing state: haft angle above forward-horizontal (deg), lift 0..1 (0 = on the stake top, 1 = wound
    up), strike (a bump at each impact), check 0..1 (testing the stake)."""
    tc, tt = -34.0, (68.0 if ctx.elder else 96.0)
    if t >= BUILD_CHECK:
        u = (t - BUILD_CHECK) / (1 - BUILD_CHECK)
        lift = 0.2 * math.sin(math.pi * smoothstep(0.0, 0.9, u))
        return tc + (tt - tc) * lift, lift, 0.0, math.sin(math.pi * u)
    w = BUILD_CHECK / BUILD_STRIKES
    s = (t % w) / w
    if s < 0.1:
        th = tc + 12 * math.sin(math.pi * s / 0.1 * 0.5)  # bounce off the stake
    elif s < 0.52:
        th = float(ease_seq(s, [(0.1, tc + 12), (0.52, tt)]))
    elif s < 0.64:
        th = float(ease_seq(s, [(0.52, tt), (0.64, tt + 5)]))
    elif s < 0.86:
        th = tt + 5 + (tc - tt - 5) * ease_in((s - 0.64) / 0.22)
    else:
        th = tc
    strike = bump(s, 0.88, 0.1)
    return th, (th - tc) / (tt - tc), strike, 0.0


def _haft(b_deg, inward):
    """Haft direction (grip toward the head) and the leading face direction for a swing angle."""
    b = math.radians(b_deg)
    h = norm(np.array([inward, -math.cos(b), math.sin(b)]))
    f = np.array([0.0, -math.sin(b), -math.cos(b)])
    return h, norm(f - np.dot(f, h) * h)


def _build_body(p, ctx, t):
    sc = ctx.scale
    _, lift, strike, check = _build_swing(ctx, t)
    posture(p, ctx)
    p.root_t = p.root_t + np.array([0.0, 0.0, -0.09 * sc - 0.02 * strike * sc])
    p.local["pelvis"] = R(pitch=5 + 3 * strike, yaw=-8 + 4 * strike - 3 * lift)
    mul(p, "spine", R(pitch=22 + 4 * strike - 2 * lift + 3 * check, yaw=-2 + 5 * strike - 4 * lift))
    mul(p, "chest", R(pitch=15 + 4 * strike - 1.5 * lift, yaw=-1 + 4 * strike - 4 * lift))
    mul(p, "neck", R(pitch=6))
    mul(p, "head", R(pitch=16 + 4 * strike - 6 * lift + 4 * check, yaw=10 * check, roll=-6 * check))
    skirted = ctx.female or ctx.elder
    plant_feet(p, ctx, spread=1.35 if skirted else 1.7, fwd_L=0.16 * sc, fwd_R=-0.08 * sc, toe_out=13)


def _build_geom(ctx):
    """Where the stake stands (its top, struck by the mallet face) and the contact grip, fixed per variant."""
    if getattr(ctx, "_stake", None) is not None:
        return ctx._stake
    from vrig import solve
    sc = ctx.scale
    k = min(1.0, max(0.72, ctx.P["leg"] / 0.9))  # vbody.prop_scale
    top = np.array([0.06 * sc, -(0.44 if ctx.elder else 0.46) * sc, (0.74 if ctx.elder else 0.8) * sc])
    tc = _build_swing(ctx, 0.0)[0]
    inward = 0.3
    h, f = _haft(tc, inward)
    # face = grip + Rm @ (k * MALLET_FACE), with Rm taking +Z to h and -Y to f
    g_c = top - h * MALLET_FACE[2] * k - f * (-MALLET_FACE[1]) * k
    p = Pose()
    _build_body(p, ctx, 0.0)
    S = solve(ctx.sk, p)
    sh = S.H[IDX["arm_R"]].copy()
    ctx._stake = dict(top=top, k=k, g_c=g_c, sh=sh, inward=inward)
    return ctx._stake


def build(ctx, t):
    """Driving a stake at waist height: the left hand steadies it, the right swings a mallet down onto its top
    three times; then the builder shakes the stake to test it and looks it over. Elders swing lower."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    G = _build_geom(ctx)
    th, lift, strike, check = _build_swing(ctx, t)
    _build_body(p, ctx, t)
    # the grip swings on an arc round the shoulder from the contact point up to above the shoulder
    v_c = G["g_c"] - G["sh"]
    v_t = np.array([0.03, -0.1, 0.24]) * sc
    v = lerp(v_c, v_t, lift) + np.array([0.0, -0.08 * sc, 0.0]) * math.sin(math.pi * lift)
    v = norm(v) * lerp(np.linalg.norm(v_c), np.linalg.norm(v_t), lift)
    g = G["sh"] + v
    h, f = _haft(th, G["inward"] * (1 - lift))
    grip(p, sk, "R", g, h, arm_pole("R", 1.0, 0.6, -0.4))

    def mallet(S):
        return aim([0, 0, 1], [0, -1, 0], h, f), palm_point(S, sk, "R"), True
    p.props["mallet"] = mallet
    top, k = G["top"], G["k"]
    # the stake shakes a little at each strike and when tested
    uc = (t - BUILD_CHECK) / (1 - BUILD_CHECK) if t >= BUILD_CHECK else 0.0
    wob = R(pitch=1.0 * strike + 3.0 * check * math.sin(TAU * 2 * uc), roll=1.5 * check * math.sin(TAU * uc))
    base = np.array([top[0], top[1], 0.0])
    Rs = wob @ np.diag([1.0, 1.0, top[2] / (0.9 * k)])
    p.props["stake"] = (Rs, base, True)
    up = wob @ np.array([0.0, 0.0, 1.0])
    hold = base + up * (top[2] - 0.09 * sc)
    grip(p, sk, "L", hold, up, arm_pole("L", 1.0, 0.3, -0.6), pose="grip")
    return p


# ---- carry_pole: a pole or a bundle of thatch on the right shoulder

def pole_upper(p, ctx, t):
    sk = ctx.sk
    thatch = ctx.v in THATCH
    up_off = 0.075 if thatch else 0.028
    tilt = 7.0 if thatch else 9.0

    def frame(S):
        cb = IDX["clav_R"]
        top = S.H[IDX["arm_R"]] + S.W[cb] @ np.array([0.03, 0.0, 0.05 + up_off])
        # front to back over the shoulder, the front end a little raised and away from the head; it turns with
        # half the chest's heading but never pitches with a stoop
        fw = S.W[IDX["chest"]] @ np.array([0.0, -1.0, 0.0])
        yaw = math.atan2(-fw[0], -fw[1]) * 0.5
        turn = rz(-yaw)
        d = turn @ norm(np.array([-0.05, -1.0, math.tan(math.radians(tilt))]))
        side = turn @ np.array([1.0, 0.0, 0.0])
        return d, side, top

    def pole(S):
        d, side, top = frame(S)
        return aim([0, 0, 1], [1, 0, 0], d, side), top, True
    p.props["pole"] = pole

    def hold(S):
        d, side, top = frame(S)
        down = norm(np.cross(d, side))
        return top + d * (0.3 if thatch else 0.26) + down * (0.07 if thatch else 0.035) - side * 0.02

    def haft(S):
        return frame(S)[0]
    grip(p, sk, "R", hold, haft, arm_pole("R", 0.7, -0.2, -1.0), pose="hold" if thatch else "grip")
    if ctx.v == "mother":
        baby_hold(p, ctx, t, both=False)
    mul(p, "head", R(roll=5, yaw=-4))


def carry_pole(ctx, t):
    """Walking with a long frame pole (men, boys, the gatherer) or a bundle of thatch (women, girls, the elders'
    wives and the keeper) on the right shoulder, steadied by the right hand while the left arm swings."""
    return walk(ctx, t, pole=True)


# ---- cheer

def cheer(ctx, t):
    """Delight: arms flung up, a hop, then a happy bounce with the arms still up and the hands shaking.
    Elders rise on their toes; the mother waves one arm, the other round the baby; toddlers bounce."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    posture(p, ctx)
    big = t < 0.5
    u = (t * 2.0) % 1.0
    hop = 0.0 if ctx.elder else (0.11 if ctx.child else 0.07) * sc * (1.0 if big else 0.45)
    if ctx.toddler:
        hop = 0.05 * sc * (1.0 if big else 0.6)
    keys = [(0.0, -0.045), (0.18, -0.075), (0.3, 0.0), (0.45, 0.0), (0.6, 0.0), (0.73, -0.08), (1.0, -0.045)]
    z = float(ease_seq(u, keys)) * sc
    air = math.sin(math.pi * smoothstep(0.3, 0.6, u)) if 0.3 < u < 0.6 else 0.0
    feet_z = hop * air
    z += feet_z * 0.96
    heel = 30.0 * smoothstep(0.16, 0.3, u) * (1 - smoothstep(0.5, 0.6, u))
    if ctx.elder:
        heel = 22.0 * math.sin(math.pi * smoothstep(0.12, 0.62, u))
        z = -0.02 * sc + 0.03 * sc * math.sin(math.pi * smoothstep(0.12, 0.62, u))
    toe_len = 0.135 * ctx.scale
    ankles = {}
    for s, sx in (("L", 1), ("R", -1)):
        a = sk.r("foot_" + s).copy()
        a[0] *= 1.15 if not ctx.toddler else 1.3
        a[2] += feet_z
        pitch = heel + 18.0 * air
        a = foot_on_ball(sk, s, a, pitch if not ctx.toddler else pitch * 0.4, toe_len)
        ankles[s] = a
        p.ik["leg_" + s] = (a, norm(np.array([sx * 0.15, -1.0, 0.0])))
        p.world["foot_" + s] = R(pitch=pitch, yaw=sx * 10)
    z = no_overstretch(p, ctx, ankles, z)
    p.root_t = p.root_t + np.array([0.0, 0.0, z])
    land = bump(u, 0.7, 0.12)
    mul(p, "spine", R(pitch=-4 + 6 * land))
    mul(p, "chest", R(pitch=-5 + 4 * land))
    mul(p, "neck", R(pitch=-6))
    mul(p, "head", R(pitch=-12 + 8 * land, roll=6 * math.sin(TAU * t)))
    ext = smoothstep(0.15, 0.4, u) * (1 - 0.6 * smoothstep(0.62, 0.85, u))  # arms reach up with the hop
    shake = math.sin(TAU * 6 * t)
    sides = ("L", "R")
    if ctx.v == "mother":
        baby_hold(p, ctx, t, both=False)
        sides = ("R",)
    elif ctx.toddler:
        for s, sx in (("L", 1), ("R", -1)):
            p.local["arm_" + s] = R(pitch=-20 - 20 * ext, roll=-sx * (120 + 30 * ext))
            p.local["fore_" + s] = R(pitch=-30 + 15 * ext, yaw=sx * 10)
        p.hands["L"] = p.hands["R"] = "open"
        return p
    up = 0.86 if ctx.elder else 1.0
    for s in sides:
        sx = 1 if s == "L" else -1
        p.local["clav_" + s] = R(roll=-sx * 8 * ext * up)
        p.local["arm_" + s] = R(pitch=-18 - 6 * shake * sx, roll=-sx * ((118 + 32 * ext) * up + 6 * shake))
        p.local["fore_" + s] = R(pitch=-48 + 30 * ext + 8 * shake, yaw=sx * (14 - 6 * ext))
        orient_hand(p, sk, s, lambda S, sx=sx: S.W[IDX["chest"]] @ np.array([-sx * 0.35, -1.0, 0.25]),
                    pose=hand_mix("open", "fist", 0.25 * (1 - ext)))
        p.local["hand_" + s] = R(roll=sx * 18 * shake)
    return p


# ---- run

def run(ctx, t):
    """A quick, light run, a little panicked: a flight phase between steps, the body leaning in, shoulders up,
    arms pumping high with open hands. Elders hurry without leaving the ground; the mother clutches the baby;
    toddlers totter with their arms up."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    a = ctx.amp
    posture(p, ctx, extra_pitch=10 if not ctx.elder else 6)
    stride = ctx.run_stride()
    duty = 0.5 if ctx.elder else (0.42 if ctx.toddler else 0.36)
    lift = (0.075 if ctx.elder else 0.2) * sc
    bob = (0.012 if ctx.elder else 0.03) * sc
    toe_len = 0.135 * sc
    heel_len = 0.05 * sc
    ankles = {}
    for s, ph in (("L", 0.0), ("R", 0.5)):
        u = (t - ph) % 1.0
        sx = 1 if s == "L" else -1
        a_rest = sk.r("foot_" + s)
        x = a_rest[0] * (1.25 if ctx.toddler else 0.7)
        half = stride * duty / 2
        az = sk.P["ankle_h"]
        if u < duty:
            s01 = u / duty
            y = -half + stride * duty * s01 + a_rest[1]
            z = 0.0
            pitch = -8.0 * (1 - smoothstep(0.0, 0.18, s01)) + 38.0 * smoothstep(0.55, 1.0, s01) ** 1.4
        else:
            s01 = (u - duty) / (1 - duty)
            e = smoothstep(0.12, 0.92, s01)
            y = half - stride * duty * e + a_rest[1]
            # the heel kicks up behind, then the foot reaches forward low
            z = lift * math.sin(math.pi * min(1.0, s01 ** 0.7)) ** 1.3
            y += 0.12 * sc * math.sin(math.pi * min(1.0, s01 * 1.4)) * (0.0 if ctx.elder else 1.0)
            pitch = lerp(38.0, -8.0, smoothstep(0.1, 0.9, s01))
        if ctx.toddler:
            pitch *= 0.35
        ankle = np.array([x, y, az + z])
        if pitch > 0:
            ankle = foot_on_ball(sk, s, ankle, pitch, toe_len)
        elif pitch < 0:
            heel = np.array([x, y + heel_len, 0.0])
            ankle = heel + rx(math.radians(pitch)) @ (np.array([x, y, az]) - heel) + np.array([0, 0, z])
        ankles[s] = ankle
        p.ik["leg_" + s] = (ankle, norm(np.array([sx * 0.08, -1.0, 0.0])))
        p.world["foot_" + s] = R(pitch=pitch, yaw=sx * 4)
    # lowest at mid stance, highest in flight
    z = -0.05 * sc - bob * math.cos(TAU * 2 * (t - duty / 2))
    z = no_overstretch(p, ctx, ankles, z)
    p.root_t = p.root_t + np.array([0.012 * math.sin(TAU * t), -0.04 * sc, z])
    p.local["pelvis"] = R(roll=-3.0 * math.sin(TAU * t), yaw=-9.0 * a * math.cos(TAU * t))
    mul(p, "spine", R(pitch=4, yaw=4 * a * math.cos(TAU * t)))
    mul(p, "chest", R(pitch=2, yaw=10 * a * math.cos(TAU * t), roll=2 * math.sin(TAU * t)))
    mul(p, "neck", R(pitch=-6))
    mul(p, "head", R(pitch=-4 + 2 * math.cos(TAU * 2 * t), yaw=-6 * a * math.cos(TAU * t)))
    if ctx.v == "mother":
        baby_hold(p, ctx, t)
        return p
    if ctx.toddler:
        for s, sx in (("L", 1), ("R", -1)):
            p.local["arm_" + s] = R(pitch=-30 + 10 * sx * math.cos(TAU * t), roll=-sx * 60)
            p.local["fore_" + s] = R(pitch=-40, yaw=sx * 8)
        p.hands["L"] = p.hands["R"] = "open"
        return p
    sw = (32.0 if ctx.elder else 55.0) * a ** 0.5
    for s, sx in (("L", 1), ("R", -1)):
        ph = sx * math.cos(TAU * (t - 0.03))  # the arm opposite the forward foot swings forward
        p.local["clav_" + s] = R(roll=-sx * 6, pitch=-4 * ph)
        p.local["arm_" + s] = R(pitch=sw * ph - 12, roll=-sx * (16 + 6 * max(0.0, -ph)))
        p.local["fore_" + s] = R(pitch=-78 - 22 * max(0.0, -ph) + 12 * max(0.0, ph), yaw=sx * 14)
        p.local["hand_" + s] = R(pitch=-8, roll=sx * 8)
    p.hands["L"] = p.hands["R"] = hand_mix("open", "relaxed", 0.4)
    return p


# ---- look_up: rain

def look_up(ctx, t):
    """Rain: the face tipped up to the sky, palms turned up and out to feel the drops, slow turns of the head,
    a gentle sway and a little rise on the toes. Children lift their hands higher and bounce; the mother holds
    out one hand, the other on the baby; toddlers reach up."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    posture(p, ctx)
    w = math.sin(TAU * t)
    w2 = math.sin(TAU * 2 * t + 0.6)
    toes = bump(t, 0.55, 0.12)
    if ctx.toddler:
        toddler_idle(p, ctx, t)
        for s, sx in (("L", 1), ("R", -1)):
            p.local["arm_" + s] = R(pitch=-110 - 10 * w * sx, roll=-sx * 30)
            p.local["fore_" + s] = R(pitch=-15)
        p.hands["L"] = p.hands["R"] = "open"
        mul(p, "head", R(pitch=-30 + 4 * w2))
        return p
    p.root_t = p.root_t + np.array([0.012 * w, 0.0, -0.012 + 0.02 * sc * toes])
    p.local["pelvis"] = R(roll=-2.0 * w, pitch=-3)
    mul(p, "spine", R(pitch=-5 - 2 * toes, roll=1.5 * w))
    mul(p, "chest", R(pitch=-7 - 2 * toes + 1.2 * w2))
    mul(p, "neck", R(pitch=-14 + 3 * w2, yaw=7 * w))
    mul(p, "head", R(pitch=-24 + 5 * w2 - 4 * toes, yaw=12 * w, roll=-4 * w))
    for s, sx in (("L", 1), ("R", -1)):
        a_ = sk.r("foot_" + s).copy()
        a_[0] *= 1.08
        a_ = foot_on_ball(sk, s, a_, 18.0 * toes, 0.135 * sc)
        p.ik["leg_" + s] = (a_, norm(np.array([sx * 0.12, -1.0, 0.0])))
        p.world["foot_" + s] = R(pitch=18.0 * toes, yaw=sx * 9)
    if ctx.child:
        bounce = max(0.0, math.sin(TAU * 4 * t)) * 0.02 * sc
        p.root_t = p.root_t + np.array([0.0, 0.0, bounce])
    sides = ("L", "R")
    if ctx.v == "mother":
        baby_hold(p, ctx, t, both=False)
        sides = ("R",)
    hi = 0.18 if ctx.child else (-0.06 if ctx.elder else 0.02)
    for s in sides:
        sx = 1 if s == "L" else -1
        lift = 0.025 * math.sin(TAU * 2 * t + sx)
        pos = np.array([sx * 0.5, -0.2, -0.05 + hi + lift]) * sc

        def d_fn(S, sx=sx):
            return S.W[IDX["chest"]] @ norm(np.array([sx * 0.8, -0.5, 0.35]))

        def n_fn(S, sx=sx):
            return S.W[IDX["chest"]] @ norm(np.array([-sx * 0.15, 0.05, 1.0]))
        place_hand(p, sk, s, lambda S, pos=pos: chest_pt(S, sk, pos), d_fn, n_fn, arm_pole(s, 1.0, 0.5, -0.6),
                   pose=hand_mix("open", "cup", 0.35 + 0.15 * math.sin(TAU * 3 * t + sx)))
    return p


# ---- weary: thirst or hunger

def weary(ctx, t):
    """Thirsty or hungry: sitting slumped with the knees drawn up, forearms on the knees, hands hanging, head
    low; slow heavy breaths, once a tired look up. Toddlers sit with their legs out; the mother holds the baby."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    l1, l2 = sk.len["leg_L"]
    hip_z = 0.11 * sc
    p.root_t = np.array([0, 0.04, hip_z - sk.r("thigh_L")[2]])
    breath = math.sin(TAU * 3 * t)  # three slow breaths per loop
    sigh = max(0.0, breath) ** 2
    look = ease_seq(t, [(0.0, 0.0), (0.48, 0.0), (0.58, 1.0), (0.7, 1.0), (0.82, 0.0), (1.0, 0.0)])[()]
    p.local["pelvis"] = R(pitch=-16)
    p.local["spine"] = R(pitch=30 + 1.5 * breath - 6 * look)
    p.local["chest"] = R(pitch=20 - 2.5 * breath - 4 * look)
    p.local["neck"] = R(pitch=18 - 8 * look)
    p.local["head"] = R(pitch=24 - 22 * look + 2 * breath, yaw=10 * look - 4, roll=5 - 3 * look)
    for s, sx in (("L", 1), ("R", -1)):
        p.local["clav_" + s] = R(pitch=3 * sigh, roll=sx * 2 * sigh)
    knees = {}
    for s, sx in (("L", 1), ("R", -1)):
        hx = sk.r("thigh_" + s)[0]
        hip = np.array([hx, 0.04, hip_z])
        if ctx.toddler:
            kd = norm(np.array([sx * 0.42, -0.9, -0.05]))
            knee = hip + kd * l1
            knee[2] = max(knee[2], 0.05 * sc)
            ankle = knee + norm(np.array([sx * 0.35, -0.9, -0.1])) * l2 * 0.98
            ankle[2] = sk.P["ankle_h"]
            leg_to(p, ctx, s, knee, ankle, norm(np.array([sx * 0.3, -0.4, 0.9])), foot_up=(0.0, 1.0, 0.3))
        else:
            kd = norm(np.array([sx * 0.22, -0.62, 0.75]))
            knee = hip + kd * l1
            drop = knee[2] - sk.P["ankle_h"]
            span = l2 * 0.98
            fwd = math.sqrt(max(span * span - drop * drop, 0.0))
            ankle = knee + np.array([sx * 0.03 * sc, -fwd, -drop])
            leg_to(p, ctx, s, knee, ankle, norm(np.array([sx * 0.15, -1.0, 0.0])), foot_up=(0, 0, 1))
        knees[s] = knee
    if ctx.v == "mother":
        baby_hold(p, ctx, t, rock=0.3 * breath)
        return p
    for s, sx in (("L", 1), ("R", -1)):
        if ctx.toddler:
            rest = np.array([sx * 0.04 * sc, -0.12 * sc, 0.06 * sc])
            place_hand(p, sk, s, rest, np.array([-sx * 0.3, -1.0, -0.2]), np.array([0.0, 0.0, -1.0]),
                       arm_pole(s, 1.0, 0.4, -0.4), pose="relaxed")
            continue
        sway = 0.008 * sc * math.sin(TAU * 3 * t + sx)
        hang = knees[s] + np.array([-sx * 0.035 * sc, -0.075 * sc, -0.07 * sc + sway])
        place_hand(p, sk, s, hang, np.array([sx * 0.1, -0.25, -1.0]), np.array([0.0, 1.0, 0.0]),
                   arm_pole(s, 1.0, 0.2, -0.6), pose="relaxed")
    return p


# ---- lie: lying down on the side, once, then still (key poses blended)

def _quat(m):
    m = np.asarray(m, float)
    tr = m[0, 0] + m[1, 1] + m[2, 2]
    if tr > 0:
        s = math.sqrt(tr + 1.0) * 2
        q = [0.25 * s, (m[2, 1] - m[1, 2]) / s, (m[0, 2] - m[2, 0]) / s, (m[1, 0] - m[0, 1]) / s]
    elif m[0, 0] > m[1, 1] and m[0, 0] > m[2, 2]:
        s = math.sqrt(1.0 + m[0, 0] - m[1, 1] - m[2, 2]) * 2
        q = [(m[2, 1] - m[1, 2]) / s, 0.25 * s, (m[0, 1] + m[1, 0]) / s, (m[0, 2] + m[2, 0]) / s]
    elif m[1, 1] > m[2, 2]:
        s = math.sqrt(1.0 + m[1, 1] - m[0, 0] - m[2, 2]) * 2
        q = [(m[0, 2] - m[2, 0]) / s, (m[0, 1] + m[1, 0]) / s, 0.25 * s, (m[1, 2] + m[2, 1]) / s]
    else:
        s = math.sqrt(1.0 + m[2, 2] - m[0, 0] - m[1, 1]) * 2
        q = [(m[1, 0] - m[0, 1]) / s, (m[0, 2] + m[2, 0]) / s, (m[1, 2] + m[2, 1]) / s, 0.25 * s]
    q = np.array(q)
    return q / np.linalg.norm(q)


def _qmat(q):
    w, x, y, z = q
    return np.array([[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
                     [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
                     [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]])


def _slerp(a, b, t):
    d = float(np.dot(a, b))
    if d < 0:
        b, d = -b, -d
    if d > 0.9995:
        q = a + (b - a) * t
        return q / np.linalg.norm(q)
    th = math.acos(min(d, 1.0))
    return (a * math.sin((1 - t) * th) + b * math.sin(t * th)) / math.sin(th)


class KeyPose:
    """A solved pose stored as local rotations (quaternions) and the root offset, for blending."""

    def __init__(self, sk, pose):
        from vrig import NAMES, PARENT, PROPS, solve
        S = solve(sk, pose)
        self.q = {}
        for b, name in enumerate(NAMES):
            if name in PROPS:
                continue
            par = PARENT[b]
            self.q[name] = _quat(S.W[b] if par < 0 else S.W[par].T @ S.W[b])
        self.root_t = S.H[0] - sk.rest[0]


def blend_keys(ctx, keys, t):
    """Pose at t between (t, KeyPose) keys (smooth in and out of each key), lifted so nothing sinks into the ground."""
    from vrig import solve
    if t <= keys[0][0]:
        ka, kb, u = keys[0][1], keys[0][1], 0.0
    else:
        ka, kb, u = keys[-1][1], keys[-1][1], 0.0
        for (t0, a), (t1, b) in zip(keys, keys[1:]):
            if t <= t1:
                ka, kb, u = a, b, smooth((t - t0) / max(t1 - t0, 1e-6))
                break
    p = Pose()
    for name, qa in ka.q.items():
        p.local[name] = _qmat(_slerp(qa, kb.q[name], u))
    p.root_t = ka.root_t + (kb.root_t - ka.root_t) * u
    # every bone's local rotation is set, so the hands keep the blended finger poses
    S = solve(ctx.sk, p)
    low = ground_clearance(ctx, S)
    if low < 0:
        p.root_t = p.root_t + np.array([0.0, 0.0, -low])
    return p


def ground_clearance(ctx, S):
    """Lowest surface point above the ground (negative when something sinks in), from the joints and their
    approximate thickness."""
    P = ctx.P
    sc = ctx.scale
    pts = []
    for s in "LR":
        pts += [(S.H[IDX["shin_" + s]], P["thigh_r"] * 0.9), (S.H[IDX["foot_" + s]], P["ankle_h"] * 0.8),
                (S.pt("foot_" + s, [0, -P["foot"] * 0.6, -P["ankle_h"] * 0.6]), 0.015),
                (S.H[IDX["arm_" + s]], P["arm_r"] * 1.1), (S.H[IDX["fore_" + s]], P["arm_r"] * 0.9),
                (S.H[IDX["hand_" + s]], P["arm_r"] * 0.6), (S.H[IDX["thigh_" + s]], P["thigh_r"] * 1.1)]
    pts += [(S.H[IDX["pelvis"]], P["hip_r"] * 0.8), (S.H[IDX["chest"]], P["chest_d"] * 0.9),
            (S.pt("head", [0, 0, P["head"] * 0.45]), P["head_w"] * 0.62)]
    return min(float(p[2]) - r for p, r in pts) + 0.004 * sc


def _lie_keys(ctx):
    if getattr(ctx, "_lie", None) is not None:
        return ctx._lie
    sk = ctx.sk
    sc = ctx.scale
    P = ctx.P
    l1, l2 = sk.len["leg_L"]

    # standing, quiet
    k0 = Pose()
    posture(k0, ctx)
    plant_feet(k0, ctx, spread=1.05)
    relaxed_arms(k0, ctx, bend=14)
    if ctx.v == "mother":
        baby_hold(k0, ctx, 0.0)
    # kneeling, sitting back on the heels, hands on the thighs, head bowed
    k1 = Pose()
    kneel_legs(k1, ctx, 0.8)
    k1.local["pelvis"] = R(pitch=6)
    k1.local["spine"] = R(pitch=10 + 6 * ctx.stoop)
    k1.local["chest"] = R(pitch=8 + 6 * ctx.stoop)
    k1.local["neck"] = R(pitch=8)
    k1.local["head"] = R(pitch=16)
    th = math.radians(lerp(4.0, 48.0, 0.8))
    knee_y, knee_z = -0.08 * sc, 0.055 * sc
    hip_y, hip_z = knee_y + l1 * math.sin(th), knee_z + l1 * math.cos(th)
    for s, sx in (("L", 1), ("R", -1)):
        hx = sk.r("thigh_" + s)[0]
        thigh = np.array([hx * 1.1, lerp(hip_y, knee_y, 0.62), lerp(hip_z, knee_z, 0.62) + P["thigh_r"] * 1.1])
        if ctx.v == "mother":
            continue
        place_hand(k1, sk, s, thigh, np.array([-sx * 0.15, -1.0, -0.15]), np.array([0.0, 0.0, -1.0]),
                   arm_pole(s, 1.0, 0.4, -0.3), pose="relaxed")
    if ctx.v == "mother":
        baby_hold(k1, ctx, 0.0)
    # still kneeling, leaning over to the left onto the left hand
    k2 = Pose()
    kneel_legs(k2, ctx, 0.9)
    k2.local["pelvis"] = R(pitch=8, roll=10)
    k2.local["spine"] = R(pitch=12 + 6 * ctx.stoop, roll=14)
    k2.local["chest"] = R(pitch=10 + 6 * ctx.stoop, roll=10)
    k2.local["neck"] = R(pitch=10, roll=6)
    k2.local["head"] = R(pitch=14, roll=8)
    sup = np.array([0.44 * sc, -0.12 * sc, 0.012])
    place_hand(k2, sk, "L", sup, np.array([0.2, -1.0, 0.0]), np.array([0.0, 0.0, -1.0]),
               arm_pole("L", 1.0, 0.5, -0.2), pose="flat")
    if ctx.v == "mother":
        baby_hold(k2, ctx, 0.0, both=False)
    else:
        hx = sk.r("thigh_R")[0]
        th = math.radians(lerp(4.0, 48.0, 0.9))
        hip_y, hip_z = knee_y + l1 * math.sin(th), knee_z + l1 * math.cos(th)
        thigh = np.array([hx * 1.1, lerp(hip_y, knee_y, 0.6), lerp(hip_z, knee_z, 0.6) + P["thigh_r"] * 1.1])
        place_hand(k2, sk, "R", thigh, np.array([0.15, -1.0, -0.15]), np.array([0.0, 0.0, -1.0]),
                   arm_pole("R", 1.0, 0.4, -0.3), pose="relaxed")
    # down on the left hip, legs drawn up, propped on the left forearm, the head hanging low
    k2b = Pose()
    hip_c = np.array([0.16 * sc, -0.02 * sc, P["hip_r"] * 0.95])
    k2b.root_t = hip_c - sk.r("pelvis")
    k2b.local["pelvis"] = R(roll=66, pitch=-2)
    k2b.local["spine"] = R(roll=-12, pitch=12)
    k2b.local["chest"] = R(roll=-10, pitch=10)
    k2b.local["neck"] = R(roll=6, pitch=12)
    k2b.local["head"] = R(roll=8, pitch=16)
    k2b.local["thigh_L"] = R(pitch=-50, roll=4)
    k2b.local["shin_L"] = R(pitch=84)
    k2b.local["thigh_R"] = R(pitch=-70, roll=-6)
    k2b.local["shin_R"] = R(pitch=100)
    for s in "LR":
        k2b.local["foot_" + s] = R(pitch=24)

    def elbow_rest(S):
        sh = S.H[IDX["arm_L"]]
        return np.array([sh[0] + 0.05 * sc, sh[1] - 0.24 * sc, 0.03 * sc])
    place_hand(k2b, sk, "L", elbow_rest, np.array([0.1, -1.0, 0.0]), np.array([0.0, 0.0, -1.0]),
               arm_pole("L", 0.3, 0.2, -1.0), pose="relaxed")
    if ctx.v == "mother":
        baby_hold(k2b, ctx, 0.0, both=False)
    else:
        k2b.local["arm_R"] = R(pitch=-30, roll=10)
        k2b.local["fore_R"] = R(pitch=-40, yaw=-10)
        k2b.hands["R"] = "relaxed"
    # lying on the left side, knees drawn up (the upper leg further), the cheek on the lower hand, the upper
    # hand resting in front of the chest
    k3 = Pose()
    hip_c = np.array([0.22 * sc, -0.04 * sc, P["hip_r"] * 0.9])
    k3.root_t = hip_c - sk.r("pelvis")
    k3.local["pelvis"] = R(roll=84, pitch=-4)
    k3.local["spine"] = R(roll=-5, pitch=12)
    k3.local["chest"] = R(roll=-4, pitch=8)
    k3.local["neck"] = R(roll=10, pitch=12)
    k3.local["head"] = R(roll=12, pitch=10)
    k3.local["thigh_L"] = R(pitch=-48, roll=2)
    k3.local["shin_L"] = R(pitch=70)
    k3.local["thigh_R"] = R(pitch=-78, roll=-4)
    k3.local["shin_R"] = R(pitch=92)
    for s in "LR":
        k3.local["foot_" + s] = R(pitch=24)
    k3.local["arm_L"] = R(pitch=-86, roll=-14)
    k3.local["fore_L"] = R(pitch=-118, yaw=14)
    k3.local["hand_L"] = R(pitch=-20, roll=10)
    k3.hands["L"] = "relaxed"
    if ctx.v == "mother":
        k3.local["arm_R"] = R(pitch=-40, roll=10)
        k3.local["fore_R"] = R(pitch=-82, yaw=-20)
    else:
        k3.local["arm_R"] = R(pitch=-46, roll=14)
        k3.local["fore_R"] = R(pitch=-46, yaw=-10)
    k3.local["hand_R"] = R(pitch=-14)
    k3.hands["R"] = "relaxed"
    # settled: the last breath out, the head a little lower, everything soft
    k4 = Pose()
    k4.root_t = k3.root_t.copy()
    k4.local = dict(k3.local)
    k4.hands = dict(k3.hands)
    k4.local["chest"] = R(roll=-4, pitch=10)
    k4.local["neck"] = R(roll=12, pitch=14)
    k4.local["head"] = R(roll=14, pitch=12)
    k4.local["fore_R"] = R(pitch=-42, yaw=-10) if ctx.v != "mother" else k3.local["fore_R"]
    keys = [(0.0, KeyPose(sk, k0)), (0.28, KeyPose(sk, k1)), (0.46, KeyPose(sk, k2)), (0.66, KeyPose(sk, k2b)),
            (0.86, KeyPose(sk, k3)), (1.0, KeyPose(sk, k4))]
    ctx._lie = keys
    return keys


def lie(ctx, t):
    """Lying down on the left side, slowly: kneel, lean over onto the left hand, then down onto the side with the
    knees drawn up and the cheek on the lower hand. Plays once and stays still."""
    return blend_keys(ctx, _lie_keys(ctx), t)


FUNCS = {"idle": idle, "walk": walk, "carry": carry, "chop": chop, "farm": farm, "pray": pray, "dance": dance,
         "sit": sit, "talk": talk, "stretch": stretch,
         "build": build, "carry_pole": carry_pole, "cheer": cheer, "run": run, "look_up": look_up,
         "weary": weary, "lie": lie}
