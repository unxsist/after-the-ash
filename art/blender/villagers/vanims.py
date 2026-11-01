"""Procedural animation clips for the villagers (TribeDefs.ANIMS). Plain numpy.

Each clip is a function (ctx, t) -> vrig.Pose for a looping phase t in [0, 1). Gaits plant the feet
with IK (no sliding at the speed in CLIP_INFO), tools lead and the hands follow them, and every
variant has its own temperament: elders are stooped and slow, children bouncy and quick.
"""
import math

import numpy as np

from vrig import IDX, I3, Pose, R, aim, axis_angle, lerp, norm, rx, rz, smooth, smoothstep

TAU = 2 * math.pi
CLIPS = ["idle", "walk", "carry", "chop", "farm", "pray", "dance", "sit"]
# base durations (s); multiplied by the variant's tempo
DURATION = {"idle": 3.6, "walk": 1.0, "carry": 1.08, "chop": 1.5, "farm": 2.0, "pray": 5.2, "dance": 4.8,
            "sit": 4.8}


class Ctx:
    def __init__(self, variant, skel):
        self.v = variant
        self.sk = skel
        self.P = skel.P
        self.elder = variant.startswith("elder")
        self.child = variant in ("girl", "boy")
        self.female = variant in ("woman", "elder_woman", "girl")
        self.tempo = 1.28 if self.elder else (0.82 if self.child else 1.0)
        self.amp = 0.65 if self.elder else (1.3 if self.child else 1.0)
        self.scale = self.P["leg"] / 0.9
        # stride per walk cycle (m)
        self.stride = {"woman": 1.0, "man": 1.08, "elder_woman": 0.7, "elder_man": 0.76, "girl": 0.74,
                       "boy": 0.8}[variant]

    def duration(self, clip):
        return DURATION[clip] * self.tempo

    def speed(self, clip):
        """Ground speed (m/s) that matches the clip at playback rate 1 (0 for clips in place)."""
        if clip == "walk":
            return self.stride / self.duration("walk")
        if clip == "carry":
            return self.stride * 0.88 / self.duration("carry")
        return 0.0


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


# ------------------------------------------------------------------------------------- building blocks

def posture(p, ctx, extra_pitch=0.0):
    """Stance offsets every clip starts from: elders stoop, children stand tall."""
    if ctx.elder:
        p.local["spine"] = R(pitch=10 + extra_pitch * 0.5)
        p.local["chest"] = R(pitch=13 + extra_pitch * 0.5)
        p.local["neck"] = R(pitch=-6)
        p.local["head"] = R(pitch=-10)
        p.root_t = p.root_t + np.array([0, 0.02, -0.03])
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


def hand_target(S, sk, side, point):
    """Wrist target that puts the palm (half a hand from the wrist) at `point`."""
    sh = S.H[IDX["arm_" + side]]
    d = norm(np.asarray(point) - sh)
    return np.asarray(point) - d * sk.P["hand"] * 0.45


def arm_pole(side, out=1.0, back=0.6, down=-0.4):
    sx = 1 if side == "L" else -1
    return norm(np.array([sx * out, back, down]))


def palm_point(S, sk, side):
    b = IDX["hand_" + side]
    return S.H[b] + S.W[b] @ (sk.r("hand_" + side) - sk.r("fore_" + side)) / np.linalg.norm(
        sk.r("hand_" + side) - sk.r("fore_" + side)) * sk.P["hand"] * 0.45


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
        ankle = np.array([x, y, az + z])
        if pitch > 0:  # heel off: pivot on the ball of the foot
            ball = np.array([x, y - toe_len, 0.0])
            ankle = ball + rx(math.radians(pitch)) @ (np.array([x, y, az]) - ball) + np.array([0, 0, z])
        elif pitch < 0:  # toe up: pivot on the heel
            heel = np.array([x, y + heel_len, 0.0])
            ankle = heel + rx(math.radians(pitch)) @ (np.array([x, y, az]) - heel) + np.array([0, 0, z])
        feet[s] = (ankle, pitch)
        pole = norm(np.array([sx * 0.1, -1.0, 0.0]))
        p.ik["leg_" + s] = (ankle, pole)
        p.world["foot_" + s] = R(pitch=pitch, yaw=sx * 5)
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
    p.local["pelvis"] = R(roll=-3.5 * ctx.amp * math.sin(TAU * t), yaw=-5.0 * ctx.amp * math.cos(TAU * t))
    return feet


# ------------------------------------------------------------------------------------- clips

def idle(ctx, t):
    p = Pose()
    sk = ctx.sk
    posture(p, ctx)
    a = ctx.amp
    w = math.sin(TAU * t)
    breath = math.sin(TAU * 2 * t)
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
    if ctx.v == "woman":
        # left hand on the hip
        p.ik["arm_L"] = (lambda S: (hand_target(S, sk, "L", S.pt("pelvis", [0.16, 0.0, 0.06])),
                                    arm_pole("L", 1.0, 0.5, -0.1)))
    elif ctx.v == "man":
        # thumbs in the sash
        for s, sx in (("L", 1), ("R", -1)):
            p.ik["arm_" + s] = (lambda S, s=s, sx=sx: (hand_target(S, sk, s, S.pt("spine", [sx * 0.1, -0.13, -0.08])),
                                                       arm_pole(s, 1.0, 0.7, -0.2)))
    elif ctx.v == "elder_man":
        # hands clasped behind the back
        for s, sx in (("L", 1), ("R", -1)):
            p.ik["arm_" + s] = (lambda S, s=s, sx=sx: (hand_target(S, sk, s, S.pt("pelvis", [sx * 0.02, 0.2, 0.08])),
                                                       arm_pole(s, 1.0, 0.3, -0.6)))
    elif ctx.v == "elder_woman":
        staff_stand(p, ctx, t)
    return p


def staff_stand(p, ctx, t):
    sk = ctx.sk
    tip = np.array([-0.3 * ctx.scale, -0.22, 0.0])
    top = np.array([-0.24, -0.12, sk.P["leg"] * 1.18])

    def staff(S):
        d = norm(top - tip)
        return aim([0, 0, 1], [0, -1, 0], d, [0, -1, 0]), tip, True
    p.props["staff"] = staff
    grip = tip + norm(top - tip) * sk.P["leg"] * 1.0
    p.ik["arm_R"] = (lambda S: (hand_target(S, sk, "R", grip), arm_pole("R", 1.0, 0.4, -0.5)))
    # the other hand rests over it
    p.ik["arm_L"] = (lambda S: (hand_target(S, sk, "L", grip + np.array([0.0, -0.03, 0.06])),
                                arm_pole("L", 0.6, 0.2, -0.9)))


def walk(ctx, t, carrying=False):
    p = Pose()
    sk = ctx.sk
    a = ctx.amp
    posture(p, ctx, extra_pitch=4 if not carrying else -2)
    stride = ctx.stride * (0.88 if carrying else 1.0)
    lift = (0.07 if not ctx.elder else 0.045) * ctx.scale * (1.4 if ctx.child else 1.0)
    bob = 0.016 * (1.8 if ctx.child else 0.7 if ctx.elder else 1.0) * ctx.scale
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
    if ctx.child:
        mul(p, "head", R(roll=4 * math.sin(TAU * t)))
    if carrying:
        carry_upper(p, ctx, t, sw)
    elif ctx.v == "elder_man":
        for s, sx in (("L", 1), ("R", -1)):
            p.ik["arm_" + s] = (lambda S, s=s, sx=sx: (hand_target(S, sk, s, S.pt("pelvis", [sx * 0.02, 0.2, 0.08])),
                                                       arm_pole(s, 1.0, 0.3, -0.6)))
    elif ctx.v == "elder_woman":
        staff_walk(p, ctx, t, stride)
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
    L = sk.P["leg"] * 1.18

    def staff(S):
        g = palm_point(S, sk, "R")
        d = norm(g - tip)
        return aim([0, 0, 1], [0, -1, 0], d, [0, -1, 0]), g - d * sk.P["leg"] * 1.0, True
    p.props["staff"] = staff
    p.ik["arm_R"] = (lambda S: (hand_target(S, sk, "R", hand), arm_pole("R", 1.0, 0.5, -0.4)))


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
        p.ik["arm_L"] = (lambda S: (hand_target(S, sk, "L", load(S)[1] + np.array([0.125, -0.02, 0.06]) * ps),
                                    arm_pole("L", 1.0, 0.2, 0.6)))
        mul(p, "head", R(pitch=-2))
        mul(p, "neck", R(pitch=-2))
    else:
        def load(S):
            cb = IDX["clav_R"]
            sh = S.H[IDX["arm_R"]] + S.W[cb] @ np.array([0.03, 0.0, 0.06])
            return S.W[cb] @ rz(math.radians(90)) @ R(roll=-8), sh, True
        p.props["load"] = load
        p.ik["arm_R"] = (lambda S: (hand_target(S, sk, "R", load(S)[1] + S.W[IDX["chest"]] @ np.array([-0.02, -0.16, 0.08])),
                                    arm_pole("R", 1.0, -0.2, -0.6)))
        mul(p, "head", R(yaw=8, roll=6))


def carry(ctx, t):
    return walk(ctx, t, carrying=True)


def chop(ctx, t):
    """Two-handed overhead chop onto a block in front: lift, hang, strike, bounce."""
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
    hb = 0.0 if not ctx.child else 0.0

    def haft_dir():
        beta = alpha + lerp(4.0, 72.0, smoothstep(-60, 112, alpha))
        b = math.radians(beta)
        return np.array([0.0, -math.cos(b), math.sin(b)])

    mid = (sk.r("arm_L") + sk.r("arm_R")) / 2 - sk.r("chest")

    def grip(S):
        # shoulder midpoint from the chest (the right arm isn't solved yet when the left one is)
        c = S.pt("chest", mid)
        a_ = math.radians(alpha)
        return c + np.array([0.0, -math.cos(a_) * reach, math.sin(a_) * reach])

    p.ik["arm_R"] = (lambda S: (hand_target(S, sk, "R", grip(S)), arm_pole("R", 1.0, 0.2, -0.6)))
    p.ik["arm_L"] = (lambda S: (hand_target(S, sk, "L", grip(S) + haft_dir() * 0.1 * sc), arm_pole("L", 1.0, 0.2, -0.6)))

    def tool(S):
        g = palm_point(S, sk, "R")
        d = haft_dir()
        return aim([0, 0, 1], [0, -1, 0], d, np.array([0, 0, 1.0]) if abs(d[2]) < 0.9 else np.array([0, -1.0, 0])), g, True
    p.props["axe"] = tool
    return p


def farm(ctx, t):
    """Hoeing: raise, strike into the soil ahead, drag it back."""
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

    p.ik["arm_R"] = (lambda S: (hand_target(S, sk, "R", g_rel), arm_pole("R", 1.0, 0.4, -0.5)))
    p.ik["arm_L"] = (lambda S: (hand_target(S, sk, "L", g_rel + haft() * 0.34 * sc), arm_pole("L", 1.0, 0.1, -0.7)))

    def tool(S):
        g = palm_point(S, sk, "R")
        d = haft()
        return aim([0, 0, 1], [0, -1, 0], d, [0, 0, -1.0]), g, True
    p.props["hoe"] = tool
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
    """Kneeling: arms rise to the sky, a deep bow with hands to the earth, rise again."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    up = ease_seq(t, [(0.0, 0.0), (0.22, 1.0), (0.44, 1.0), (0.56, 0.0), (1.0, 0.0)])[()]
    bow = ease_seq(t, [(0.0, 0.0), (0.44, 0.0), (0.62, 1.0), (0.8, 1.0), (0.96, 0.0), (1.0, 0.0)])[()]
    sit_back = 0.25 + 0.6 * bow
    kneel_legs(p, ctx, sit_back)
    sway = math.sin(TAU * 2 * t) * up
    p.local["pelvis"] = R(pitch=-4 * up + 26 * bow)
    p.local["spine"] = R(pitch=-6 * up + 26 * bow + (8 if ctx.elder else 0), roll=2 * sway)
    p.local["chest"] = R(pitch=-8 * up + 22 * bow + (8 if ctx.elder else 0), roll=2 * sway)
    p.local["neck"] = R(pitch=-10 * up + 10 * bow)
    p.local["head"] = R(pitch=-18 * up + 12 * bow + 6 * (1 - up) * (1 - bow))
    for s, sx in (("L", 1), ("R", -1)):
        # arms: from hanging at the sides, up into a wide V (palms to the sky), then forward to the ground
        raise_ = up
        p.local["arm_" + s] = R(pitch=-40 * bow - 30 * raise_ * (1 - bow), roll=-sx * (150 * raise_ * (1 - bow)) + sx * 4)
        p.local["fore_" + s] = R(pitch=-10 - 12 * raise_ - 30 * bow, yaw=sx * 10)
        p.local["hand_" + s] = R(pitch=-20 * raise_ + 30 * bow, roll=sx * 10 * raise_)
        if bow > 0.02:
            ground = np.array([sx * 0.16 * sc, -0.42 * sc, 0.03])
            # blend from the FK arm into an IK reach for the ground
            if bow > 0.5:
                p.ik["arm_" + s] = (lambda S, s=s, g=ground: (hand_target(S, sk, s, g), arm_pole(s, 1.0, 0.4, 0.3)))
    return p


def dance(ctx, t):
    """Ring dance, 8 beats: stomp-steps with hands up and claps, a full spin, waving steps."""
    p = Pose()
    sk = ctx.sk
    sc = ctx.scale
    a = ctx.amp
    beat = t * 8.0
    bi = int(beat) % 8
    bf = beat - int(beat)
    posture(p, ctx)
    # stomp step: lift one foot per beat, alternating
    hop = (0.05 if not ctx.elder else 0.015) * sc * (1.6 if ctx.child else 1.0)
    for s, sx, odd in (("L", 1, 0), ("R", -1, 1)):
        lift = math.sin(math.pi * bf) if (bi % 2) == odd else 0.0
        lift = max(lift, 0.0) ** 1.3
        a_rest = sk.r("foot_" + s).copy()
        a_rest[0] *= 1.25
        a_rest[1] += -0.04 * lift
        a_rest[2] += 0.16 * sc * lift * (0.5 if ctx.elder else 1.0)
        p.ik["leg_" + s] = (a_rest, norm(np.array([sx * 0.25, -1.0, 0.0])))
        p.world["foot_" + s] = R(pitch=-10 * lift, yaw=sx * 12)
    bounce = abs(math.sin(math.pi * beat))
    p.root_t = p.root_t + np.array([0.025 * math.sin(math.pi * beat) * (1 if bi % 2 == 0 else -1) * 0,
                                    0.0, -0.05 * sc + hop * bounce - 0.02 * sc])
    sway = math.sin(math.pi * beat)
    p.local["pelvis"] = R(roll=6 * a * sway * (1 if bi % 2 == 0 else -1))
    mul(p, "spine", R(roll=-4 * a * sway * (1 if bi % 2 == 0 else -1), pitch=-4))
    mul(p, "chest", R(roll=-3 * a * sway * (1 if bi % 2 == 0 else -1)))
    mul(p, "head", R(roll=8 * math.sin(math.pi * beat * 0.5), pitch=-8))
    # spin on beats 4..6
    spin = smoothstep(4.0, 6.0, beat) * 360.0 if not ctx.elder else 0.0
    p.root_yaw = spin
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
        elif bi < 6:
            # arms out for the spin
            p.local["arm_" + s] = R(pitch=-5, roll=-sx * 80 * arms_up)
            p.local["fore_" + s] = R(pitch=-20, yaw=sx * 5)
        else:
            p.local["arm_" + s] = R(pitch=-25 + 18 * wave * sx, roll=-sx * (115 + 20 * wave * sx) * arms_up)
            p.local["fore_" + s] = R(pitch=-30 - 15 * wave * sx, yaw=sx * 10)
        p.local["hand_" + s] = R(pitch=-10, roll=sx * 20 * math.sin(TAU * beat))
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
    for s, sx in (("L", 1), ("R", -1)):
        hx = sk.r("thigh_" + s)[0]
        hip = np.array([hx, 0.04, hip_z])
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
    claps = math.cos(TAU * 12 * t) if clapping > 0.01 else 1.0
    for s, sx in (("L", 1), ("R", -1)):
        def target(S, s=s, sx=sx):
            hx = sk.r("thigh_" + s)[0]
            knee = np.array([hx, 0.04, hip_z]) + norm(np.array([sx * 0.78, -0.6, 0.02])) * l1
            rest_on_knee = knee + np.array([-sx * 0.04, 0.02, 0.07 * sc])
            mid = S.pt("chest", [sx * (0.025 + 0.06 * (0.5 + 0.5 * claps)), -0.3 * sc, -0.1 * sc])
            return hand_target(S, sk, s, lerp(rest_on_knee, mid, clapping)), arm_pole(s, 1.0, 0.5, -0.4)
        p.ik["arm_" + s] = target
    return p


FUNCS = {"idle": idle, "walk": walk, "carry": carry, "chop": chop, "farm": farm, "pray": pray, "dance": dance,
         "sit": sit}
