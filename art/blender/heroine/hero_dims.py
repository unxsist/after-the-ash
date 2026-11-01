"""Shared proportions of the heroine (pure Python + numpy, used by the SDF body builder and Blender).

Blender space, metres: X = her right, Y = her front, Z = up, feet on Z = 0. She faces +Y in Blender,
which the glTF exporter turns into -Z: Godot's forward. Height 1.70 m to the crown.
"""
import math

import numpy as np


def v(*a):
    return np.array(a, dtype=np.float64)


def norm(a):
    a = np.asarray(a, dtype=np.float64)
    return a / np.linalg.norm(a)


def rot(axis, deg):
    """Rotation matrix about a unit axis (right-hand rule)."""
    a = norm(axis)
    t = math.radians(deg)
    c, s = math.cos(t), math.sin(t)
    x, y, z = a
    return np.array([
        [c + x * x * (1 - c), x * y * (1 - c) - z * s, x * z * (1 - c) + y * s],
        [y * x * (1 - c) + z * s, c + y * y * (1 - c), y * z * (1 - c) - x * s],
        [z * x * (1 - c) - y * s, z * y * (1 - c) + x * s, c + z * z * (1 - c)],
    ])


HEIGHT = 1.70

# --- Head ----------------------------------------------------------------------------------------
EYE_R = 0.0122                       # eyeball radius
EYE = {+1: v(0.0315, 0.0685, 1.5885), -1: v(-0.0315, 0.0685, 1.5885)}  # +1 = her right (+X)
HEAD_PIVOT = v(0.0, -0.012, 1.505)   # head bone head (top of the neck, under the skull)
NECK_BASE = v(0.0, -0.018, 1.405)
CHIN = v(0.0, 0.074, 1.474)

# --- Spine ---------------------------------------------------------------------------------------
HIPS = v(0.0, -0.005, 0.965)
SPINE = v(0.0, -0.012, 1.065)
CHEST = v(0.0, -0.020, 1.175)
UPPER_CHEST = v(0.0, -0.022, 1.290)

# --- Arms ----------------------------------------------------------------------------------------
CLAVICLE = {s: v(s * 0.022, 0.012, 1.392) for s in (1, -1)}
SHOULDER = {s: v(s * 0.168, -0.012, 1.386) for s in (1, -1)}
UPPER_ARM_LEN = 0.282
FOREARM_LEN = 0.243

# Left arm (-X): hangs relaxed, a little away from the body, elbow softly bent.
_l_up = norm(v(-0.20, 0.035, -0.979))
ELBOW = {-1: SHOULDER[-1] + _l_up * UPPER_ARM_LEN}
_l_fore = norm(v(-0.13, 0.22, -0.966))
WRIST = {-1: ELBOW[-1] + _l_fore * FOREARM_LEN}

# Right arm (+X): holds the staff upright at her side, the forearm reaching forward and out.
_r_up = norm(v(0.24, -0.06, -0.969))
ELBOW[1] = SHOULDER[1] + _r_up * UPPER_ARM_LEN
_r_fore = norm(v(0.42, 0.80, -0.30))
WRIST[1] = ELBOW[1] + _r_fore * FOREARM_LEN

# Hand frames: f = wrist -> middle knuckle, n = palm normal (out of the palm), t = toward the thumb.
# Left: fingers down, palm toward the thigh (+X), thumb forward.
_lf = norm(_l_fore + v(0.02, -0.02, 0.0))
_ln = norm(v(1, 0, 0) - _lf * np.dot(v(1, 0, 0), _lf))
HAND = {-1: {"f": _lf, "n": _ln, "t": norm(np.cross(_ln, _lf))}}
# Right: a "handshake" fist around the vertical staff; the hand points forward, palm toward the body
# (-X), thumb up. The staff runs through the fist just inside the palm.
_rf = norm(v(0.45, 0.89, 0.0))
_rn = norm(v(-0.89, 0.45, 0.0))
_rn = norm(_rn - _rf * np.dot(_rn, _rf))
HAND[1] = {"f": _rf, "n": _rn, "t": norm(np.cross(_rn, _rf))}
if HAND[1]["t"][2] < 0:  # the thumb points up
    HAND[1]["t"] = -HAND[1]["t"]

STAFF_R = 0.0175           # grip radius (leather wrap)
PALM_HALF = (0.040, 0.037, 0.0115)   # along f, along t, along n
GRIP = WRIST[1] + _rf * 0.050 + HAND[1]["n"] * (PALM_HALF[2] + STAFF_R + 0.002)
STAFF_LEN = 1.86
STAFF_BOTTOM = v(GRIP[0] + 0.012, GRIP[1] - 0.004, 0.0)
STAFF_AXIS = norm(GRIP - STAFF_BOTTOM)
STAFF_TOP = STAFF_BOTTOM + STAFF_AXIS * STAFF_LEN

# --- Legs ----------------------------------------------------------------------------------------
HIP_JOINT = {s: v(s * 0.088, -0.005, 0.895) for s in (1, -1)}
KNEE = {s: v(s * 0.096, 0.012, 0.480) for s in (1, -1)}
ANKLE = {s: v(s * 0.104, -0.012, 0.075) for s in (1, -1)}
FOOT_YAW = 7.0  # toes turned out (degrees)
BALL = {s: ANKLE[s] + rot(v(0, 0, 1), -s * FOOT_YAW) @ v(0, 0.135, -0.055) for s in (1, -1)}
TOE_TIP = {s: ANKLE[s] + rot(v(0, 0, 1), -s * FOOT_YAW) @ v(0, 0.190, -0.065) for s in (1, -1)}
